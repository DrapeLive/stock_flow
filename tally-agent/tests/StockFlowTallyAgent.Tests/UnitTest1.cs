using System.Net;
using System.Diagnostics;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;
using Moq;
using StockFlowTallyAgent.Core.Interfaces;
using StockFlowTallyAgent.Core.Models;
using StockFlowTallyAgent.Infrastructure.Http;
using StockFlowTallyAgent.Infrastructure.Sync;

namespace StockFlowTallyAgent.Tests;

public class SyncServiceTests
{
    public SyncServiceTests() => XmlTallyDataSource.ResetTestEndpoints();
    [Fact]
    public async Task SyncNowRequiresTallyCompanyMapping()
    {
        var settings = new Mock<ISettingsRepository>();
        settings.Setup(r => r.GetAsync(It.IsAny<CancellationToken>()))
            .ReturnsAsync(new ConnectionSettings { Dsn = "Tally", ApiKey = "sfk_test" });
        var dataSource = new Mock<ITallyDataSource>();
        var client = new Mock<ITallySyncClient>();
        var logger = new Mock<IFileLogger>();
        var service = new TallySyncService(dataSource.Object, client.Object, settings.Object, logger.Object);

        var ex = await Assert.ThrowsAsync<InvalidOperationException>(() => service.SyncNowAsync());
        Assert.Contains("Map a Tally company", ex.Message);
    }

    [Fact]
    public async Task SyncReturnsToCallerWhileTallyDriverIsBlocked()
    {
        using var releaseDriver = new ManualResetEventSlim();
        var driverEntered = new TaskCompletionSource<bool>(TaskCreationOptions.RunContinuationsAsynchronously);
        var returnedToCaller = new TaskCompletionSource<Task<string>>(TaskCreationOptions.RunContinuationsAsynchronously);
        var dataSource = new Mock<ITallyDataSource>();
        SetupCompany(dataSource);
        dataSource.Setup(d => d.GetGroupsAsync("Tally", It.IsAny<CancellationToken>()))
            .Returns(() =>
            {
                driverEntered.TrySetResult(true);
                // Model an ODBC async method that blocks before returning its task.
                if (!releaseDriver.Wait(TimeSpan.FromSeconds(10)))
                    throw new TimeoutException("Test driver was not released.");
                return Task.FromResult<IReadOnlyList<LedgerGroup>>(new List<LedgerGroup>());
            });
        dataSource.Setup(d => d.GetLedgersAsync("Tally", It.IsAny<CancellationToken>()))
            .ReturnsAsync(new List<Ledger>());
        var service = new TallySyncService(dataSource.Object, SuccessfulClient(Guid.NewGuid()).Object,
            ValidSettings().Object, new Mock<IFileLogger>().Object);
        var caller = Task.Run(() => returnedToCaller.TrySetResult(service.SyncNowAsync()));

        try
        {
            await driverEntered.Task.WaitAsync(TimeSpan.FromSeconds(5));
            var sync = await returnedToCaller.Task.WaitAsync(TimeSpan.FromSeconds(2));
            Assert.False(sync.IsCompleted);
        }
        finally
        {
            releaseDriver.Set();
            await caller;
            if (returnedToCaller.Task.IsCompletedSuccessfully)
                await (await returnedToCaller.Task);
        }
    }

    private static Mock<ISettingsRepository> ValidSettings()
    {
        var settings = new Mock<ISettingsRepository>();
        settings.Setup(r => r.GetAsync(It.IsAny<CancellationToken>()))
            .ReturnsAsync(new ConnectionSettings
            {
                Dsn = "Tally",
                ApiKey = "sfk_test",
                TallyCompanyIdentifier = "Tally-A"
            });
        return settings;
    }

    private static void SetupCompany(Mock<ITallyDataSource> dataSource)
    {
        dataSource.Setup(d => d.GetCompanyAsync("Tally", It.IsAny<CancellationToken>()))
            .ReturnsAsync(new CompanyInfo { Name = "Tally-A" });
    }

    private static Mock<ITallySyncClient> SuccessfulClient(Guid syncId)
    {
        var client = new Mock<ITallySyncClient>();
        client.Setup(c => c.StartSyncAsync(
                It.IsAny<ConnectionSettings>(), It.IsAny<DateTime>(),
                It.IsAny<int>(), It.IsAny<int>(), It.IsAny<CancellationToken>()))
            .ReturnsAsync(new SyncStartResult { Success = true, SyncId = syncId, Status = "RUNNING" });
        client.Setup(c => c.UploadLedgersAsync(
                It.IsAny<ConnectionSettings>(), It.IsAny<Guid>(),
                It.IsAny<int>(), It.IsAny<IReadOnlyList<Ledger>>(), It.IsAny<CancellationToken>()))
            .ReturnsAsync(new UploadBatchResult { Success = true });
        client.Setup(c => c.FinalizeAsync(
                It.IsAny<ConnectionSettings>(), It.IsAny<Guid>(), It.IsAny<CancellationToken>()))
            .ReturnsAsync(new SyncRunResult { Success = true, Status = "COMPLETED" });
        return client;
    }

    [Fact]
    public async Task MeasuresCombinedMasterExtractionWithMockedProvider()
    {
        foreach (var (ledgerCount, stockCount) in new[] { (100, 500), (500, 2500), (1000, 5000) })
        {
            var ledgers = Enumerable.Range(1, ledgerCount).Select(i => new Ledger
            {
                ExternalId = $"fixture-ledger-{i}", Name = $"Buyer {i}", Parent = "Sundry Debtors"
            }).ToList();
            var stock = "<RESPONSE>" + string.Concat(Enumerable.Range(1, stockCount).Select(i =>
                $"""<STOCKITEM NAME="Item {i}"><GUID>fixture-stock-{i}</GUID><PARENT>Products</PARENT><BASEUNITS>Nos</BASEUNITS></STOCKITEM>"""))
                + "</RESPONSE>";
            var samples = new List<object>();
            for (var sample = 0; sample < 3; sample++)
            {
                var settings = ValidSettings();
                var configuration = await settings.Object.GetAsync();
                configuration.TallyXmlUrl = "http://localhost:9000";
                settings.Setup(r => r.GetAsync(It.IsAny<CancellationToken>())).ReturnsAsync(configuration);
                var provider = new Mock<ITallyDataSource>();
                SetupCompany(provider);
                provider.Setup(d => d.GetLedgersAsync("Tally", It.IsAny<CancellationToken>())).ReturnsAsync(ledgers);
                provider.Setup(d => d.GetGroupsAsync("Tally", It.IsAny<CancellationToken>()))
                    .ReturnsAsync(Array.Empty<LedgerGroup>());
                var requests = new Dictionary<string, int>();
                var xmlRequestBytes = 0;
                var xmlResponseBytes = 0;
                using var http = new HttpClient(new XmlStubHandler(body =>
                {
                    var type = Regex.Matches(body, "<TYPE>([^<]+)</TYPE>").Last().Groups[1].Value;
                    requests[type] = requests.GetValueOrDefault(type) + 1;
                    var result = type switch
                    {
                        "Company" => "<RESPONSE><COMPANY><NAME>Tally-A</NAME></COMPANY></RESPONSE>",
                        "Group" => "<RESPONSE><GROUP><NAME>Sundry Debtors</NAME><GUID>g-party</GUID><PARENT>Primary</PARENT></GROUP></RESPONSE>",
                        "Stock Group" or "StockGroup" => "<RESPONSE><STOCKGROUP><NAME>Products</NAME><GUID>g-products</GUID></STOCKGROUP></RESPONSE>",
                        "Stock Item" or "StockItem" => stock,
                        _ => "<RESPONSE></RESPONSE>"
                    };
                    xmlRequestBytes += Encoding.UTF8.GetByteCount(body);
                    xmlResponseBytes += Encoding.UTF8.GetByteCount(result);
                    return result;
                }));
                var client = SuccessfulClient(Guid.NewGuid());
                var sent = 0;
                var uploadBytes = 0;
                var stockBatches = 0;
                var timer = new Stopwatch();
                double extractMilliseconds = 0;
                client.Setup(c => c.StartSyncAsync(It.IsAny<ConnectionSettings>(), It.IsAny<DateTime>(),
                        It.IsAny<int>(), It.IsAny<int>(), It.IsAny<CancellationToken>()))
                    .Callback(() => extractMilliseconds = timer.Elapsed.TotalMilliseconds)
                    .ReturnsAsync(new SyncStartResult { Success = true, SyncId = Guid.NewGuid(), Status = "RUNNING" });
                client.Setup(c => c.UploadStockMastersAsync(It.IsAny<ConnectionSettings>(), It.IsAny<Guid>(),
                        It.IsAny<IReadOnlyList<StockMaster>>(), It.IsAny<CancellationToken>()))
                    .Callback<ConnectionSettings, Guid, IReadOnlyList<StockMaster>, CancellationToken>((_, _, batch, _) =>
                    {
                        sent += batch.Count;
                        stockBatches++;
                        uploadBytes += JsonSerializer.SerializeToUtf8Bytes(batch).Length;
                    }).ReturnsAsync(new UploadBatchResult { Success = true });
                client.Setup(c => c.UploadMasterExtrasAsync(It.IsAny<ConnectionSettings>(), It.IsAny<Guid>(),
                        It.IsAny<IReadOnlyList<StockGroup>>(), It.IsAny<IReadOnlyList<UnitOfMeasure>>(),
                        It.IsAny<IReadOnlyList<VoucherType>>(), It.IsAny<IReadOnlyList<GstRegistration>>(),
                        It.IsAny<CancellationToken>()))
                    .ReturnsAsync(new UploadBatchResult { Success = true });
                var service = new TallySyncService(provider.Object, client.Object, settings.Object,
                    Mock.Of<IFileLogger>(), new XmlTallyDataSource(http));
                var allocated = GC.GetTotalAllocatedBytes(true);
                timer.Start();
                await service.SyncNowAsync();
                timer.Stop();
                var allocationBytes = GC.GetTotalAllocatedBytes(true) - allocated;
                Assert.Equal(stockCount, sent);
                Assert.Equal((stockCount + 499) / 500, stockBatches);
                var process = Process.GetCurrentProcess();
                samples.Add(new
                {
                    requests, xmlRequestBytes, xmlResponseBytes, stockBatches, uploadBytes,
                    extractionMs = extractMilliseconds, totalMs = timer.Elapsed.TotalMilliseconds,
                    allocatedBytes = allocationBytes, workingSetBytes = process.WorkingSet64
                });
            }
            Console.WriteLine("PHASE10C_MASTER " + JsonSerializer.Serialize(new { ledgerCount, stockCount, samples }));
        }
    }

    [Fact]
    public async Task SyncDeclaresRealCountsAndUploadsDedupedBatch()
    {
        var syncId = Guid.NewGuid();
        var settings = ValidSettings();
        var dataSource = new Mock<ITallyDataSource>();
        SetupCompany(dataSource);
        dataSource.Setup(d => d.GetGroupsAsync("Tally", It.IsAny<CancellationToken>()))
            .ReturnsAsync(new List<LedgerGroup>
            {
                new() { ExternalId = "g-root", Name = "Sundry Debtors", Path = "Sundry Debtors", Depth = 0 },
            });
        dataSource.Setup(d => d.GetLedgersAsync("Tally", It.IsAny<CancellationToken>()))
            .ReturnsAsync(new List<Ledger>
            {
                new() { ExternalId = "l-1", Name = "One", GroupName = "Sundry Debtors" },
                new() { ExternalId = "l-2", Name = "Two", GroupName = "Sundry Debtors" },
                new() { ExternalId = "l-1", Name = "One duplicate", GroupName = "Sundry Debtors" },
            });
        var client = SuccessfulClient(syncId);
        var service = new TallySyncService(dataSource.Object, client.Object, settings.Object, new Mock<IFileLogger>().Object);

        var message = await service.SyncNowAsync();

        // The declared totals must match what was extracted (2 unique ledgers)
        // so backend finalization validation can pass.
        client.Verify(c => c.StartSyncAsync(
            It.IsAny<ConnectionSettings>(), It.IsAny<DateTime>(), 1, 2, It.IsAny<CancellationToken>()), Times.Once);
        // Built-in groups are injected alongside the extracted group.
        client.Verify(c => c.UploadGroupsAsync(
            It.IsAny<ConnectionSettings>(), syncId,
            It.Is<IReadOnlyList<LedgerGroup>>(g => g.Count == 4), It.IsAny<CancellationToken>()), Times.Once);
        // Duplicate external ids collapse into one ledger entry.
        client.Verify(c => c.UploadLedgersAsync(
            It.IsAny<ConnectionSettings>(), syncId, 0,
            It.Is<IReadOnlyList<Ledger>>(batch => batch.Count == 2), It.IsAny<CancellationToken>()), Times.Once);
        client.Verify(c => c.FinalizeAsync(It.IsAny<ConnectionSettings>(), syncId, It.IsAny<CancellationToken>()), Times.Once);
        Assert.Contains("2 ledgers", message);
        settings.Verify(r => r.AddLogAsync(
            It.Is<SyncLogEntry>(e => e.Success && e.RecordCount == 2),
            It.IsAny<CancellationToken>()), Times.Once);
    }

    [Theory]
    [InlineData("Sundry Debtors/Chennai", true)]
    [InlineData("Sundry Debtors/South/Chennai", true)]
    [InlineData("Sundry Creditors/Chennai", false)]
    public async Task SyncClassifiesLedgerUsingResolvedGroupAncestry(string path, bool expectedCustomer)
    {
        var syncId = Guid.NewGuid();
        var settings = ValidSettings();
        var dataSource = new Mock<ITallyDataSource>();
        SetupCompany(dataSource);
        dataSource.Setup(d => d.GetGroupsAsync("Tally", It.IsAny<CancellationToken>()))
            .ReturnsAsync(new List<LedgerGroup>
            {
                new() { ExternalId = "root", Name = path.StartsWith("Sundry Creditors")
                    ? "Sundry Creditors" : "Sundry Debtors", Path = "root" },
                new() { ExternalId = "middle", Name = "South", ParentExternalId = "root" },
                new() { ExternalId = "g-city", Name = "Chennai", Path = path,
                    ParentExternalId = path.Contains("/South/") ? "middle" : "root" },
            });
        dataSource.Setup(d => d.GetLedgersAsync("Tally", It.IsAny<CancellationToken>()))
            .ReturnsAsync(new List<Ledger>
            {
                new() { ExternalId = "l-city", Name = "ABC Traders", Parent = "Chennai",
                    GroupName = "Chennai", GroupPath = "Chennai", IsCustomer = false },
            });
        var client = SuccessfulClient(syncId);
        var service = new TallySyncService(dataSource.Object, client.Object, settings.Object,
            new Mock<IFileLogger>().Object);

        await service.SyncNowAsync();

        client.Verify(c => c.UploadLedgersAsync(
            It.IsAny<ConnectionSettings>(), syncId, 0,
            It.Is<IReadOnlyList<Ledger>>(batch => batch.Count == 1
                && batch[0].ParentGroupExternalId == "g-city"
                && batch[0].GroupPath == path
                && batch[0].IsCustomer == expectedCustomer),
            It.IsAny<CancellationToken>()), Times.Once);
    }

    [Theory]
    [InlineData("Sundry Debtors", "", "CUSTOMER")]
    [InlineData("Sundry Creditors", "", "SUPPLIER")]
    [InlineData("Expenses", "", "OTHER")]
    [InlineData("Local", "g", "OTHER")]
    [InlineData("Local", "other", "OTHER")]
    public async Task SyncClassifiesExactGroupHierarchyWithCycleProtection(
        string groupName, string parent, string expectedType)
    {
        var syncId = Guid.NewGuid();
        var settings = ValidSettings();
        var dataSource = new Mock<ITallyDataSource>();
        SetupCompany(dataSource);
        dataSource.Setup(d => d.GetGroupsAsync("Tally", It.IsAny<CancellationToken>()))
            .ReturnsAsync(new List<LedgerGroup>
            {
                new() { ExternalId = "g", Name = groupName, ParentExternalId = parent,
                    Path = "Sundry Debtors/Misleading path" },
                new() { ExternalId = "other", Name = "Other", ParentExternalId = "g" },
            });
        var ledger = new Ledger { ExternalId = "ledger", Name = "Customer Debtor",
            ParentGroupExternalId = "g", Gstin = "", IsCustomer = true };
        dataSource.Setup(d => d.GetLedgersAsync("Tally", It.IsAny<CancellationToken>()))
            .ReturnsAsync(new List<Ledger> { ledger });
        var client = SuccessfulClient(syncId);
        var service = new TallySyncService(dataSource.Object, client.Object, settings.Object,
            new Mock<IFileLogger>().Object);
        await service.SyncNowAsync();
        Assert.Equal(expectedType, ledger.PartyType);
        Assert.Equal(expectedType == "CUSTOMER", ledger.IsCustomer);
        Assert.Empty(ledger.Gstin);
    }

    [Fact]
    public async Task EmptyTallyUploadsOneEmptyBatchAndStartsWithDeclaredCounts()
    {
        var syncId = Guid.NewGuid();
        var settings = ValidSettings();
        var dataSource = new Mock<ITallyDataSource>();
        SetupCompany(dataSource);
        dataSource.Setup(d => d.GetGroupsAsync("Tally", It.IsAny<CancellationToken>()))
            .ReturnsAsync(new List<LedgerGroup>());
        dataSource.Setup(d => d.GetLedgersAsync("Tally", It.IsAny<CancellationToken>()))
            .ReturnsAsync(new List<Ledger>());
        var client = SuccessfulClient(syncId);
        var service = new TallySyncService(dataSource.Object, client.Object, settings.Object, new Mock<IFileLogger>().Object);

        var message = await service.SyncNowAsync();

        client.Verify(c => c.StartSyncAsync(
            It.IsAny<ConnectionSettings>(), It.IsAny<DateTime>(), 1, 0, It.IsAny<CancellationToken>()), Times.Once);
        client.Verify(c => c.UploadLedgersAsync(
            It.IsAny<ConnectionSettings>(), syncId, 0,
            It.Is<IReadOnlyList<Ledger>>(batch => batch.Count == 0), It.IsAny<CancellationToken>()), Times.Once);
        client.Verify(c => c.FinalizeAsync(It.IsAny<ConnectionSettings>(), syncId, It.IsAny<CancellationToken>()), Times.Once);
        Assert.Contains("0 ledgers", message);
    }

    [Fact]
    public async Task XmlGroupsUsedForHierarchyWhenXmlEndpointConfigured()
    {
        var syncId = Guid.NewGuid();
        var settings = ValidSettings();
        settings.Setup(r => r.GetAsync(It.IsAny<CancellationToken>()))
            .ReturnsAsync(new ConnectionSettings
            {
                Dsn = "Tally",
                ApiKey = "sfk_test",
                TallyCompanyIdentifier = "Tally-A",
                TallyXmlUrl = "http://localhost:9000"
            });
        var dataSource = new Mock<ITallyDataSource>();
        SetupCompany(dataSource);
        dataSource.Setup(d => d.GetGroupsAsync("Tally", It.IsAny<CancellationToken>()))
            .ReturnsAsync(new List<LedgerGroup>());
        dataSource.Setup(d => d.GetLedgersAsync("Tally", It.IsAny<CancellationToken>()))
            .ReturnsAsync(new List<Ledger>
            {
                new() { ExternalId = "l-1", Name = "ABC", Parent = "Chennai", GroupName = "Chennai", GroupPath = "Chennai" }
            });
        var xml = new XmlTallyDataSource(new HttpClient(new XmlStubHandler(body =>
            body.Contains("<TYPE>Company</TYPE>", StringComparison.Ordinal)
                ? @"<RESPONSE><COMPANY><NAME>Tally-A</NAME></COMPANY></RESPONSE>"
                : body.Contains("<TYPE>Group</TYPE>", StringComparison.Ordinal)
                    ? @"<RESPONSE>
                         <GROUP><GUID>root</GUID><NAME>Sundry Debtors</NAME><PARENT>Primary</PARENT></GROUP>
                         <GROUP><GUID>middle</GUID><NAME>South</NAME><PARENT>Sundry Debtors</PARENT></GROUP>
                         <GROUP><GUID>g-city</GUID><NAME>Chennai</NAME><PARENT>South</PARENT></GROUP>
                       </RESPONSE>"
                    : "<RESPONSE></RESPONSE>")));
        var client = SuccessfulClient(syncId);
        var service = new TallySyncService(dataSource.Object, client.Object, settings.Object, new Mock<IFileLogger>().Object, xml);

        await service.SyncNowAsync();

        client.Verify(c => c.UploadLedgersAsync(
            It.IsAny<ConnectionSettings>(), syncId, 0,
            It.Is<IReadOnlyList<Ledger>>(batch => batch.Count == 1
                && batch[0].ParentGroupExternalId == "g-city"
                && batch[0].GroupPath == "Sundry Debtors/South/Chennai"
                && batch[0].IsCustomer == true),
            It.IsAny<CancellationToken>()), Times.Once);
        dataSource.Verify(d => d.GetGroupsAsync("Tally", It.IsAny<CancellationToken>()), Times.Never);
    }

    [Fact]
    public async Task OmittedSundryDebtorsRootStillClassifiesNestedLedger()
    {
        var syncId = Guid.NewGuid();
        var settings = ValidSettings();
        settings.Setup(r => r.GetAsync(It.IsAny<CancellationToken>()))
            .ReturnsAsync(new ConnectionSettings
            {
                Dsn = "Tally",
                ApiKey = "sfk_test",
                TallyCompanyIdentifier = "Tally-A",
                TallyXmlUrl = "http://localhost:9000"
            });
        var dataSource = new Mock<ITallyDataSource>();
        SetupCompany(dataSource);
        dataSource.Setup(d => d.GetGroupsAsync("Tally", It.IsAny<CancellationToken>()))
            .ReturnsAsync(new List<LedgerGroup>());
        dataSource.Setup(d => d.GetLedgersAsync("Tally", It.IsAny<CancellationToken>()))
            .ReturnsAsync(new List<Ledger>
            {
                new() { ExternalId = "l-1", Name = "ABC", Parent = "Rasheed", GroupName = "Rasheed", GroupPath = "Rasheed" }
            });
        var xml = new XmlTallyDataSource(new HttpClient(new XmlStubHandler(body =>
            body.Contains("<TYPE>Company</TYPE>", StringComparison.Ordinal)
                ? @"<RESPONSE><COMPANY><NAME>Tally-A</NAME></COMPANY></RESPONSE>"
                : body.Contains("<TYPE>Group</TYPE>", StringComparison.Ordinal)
                    ? @"<RESPONSE>
                         <GROUP><GUID>g-rasheed</GUID><NAME>Rasheed</NAME><PARENT>Sundry Debtors</PARENT></GROUP>
                       </RESPONSE>"
                    : "<RESPONSE></RESPONSE>")));
        var client = SuccessfulClient(syncId);
        var service = new TallySyncService(dataSource.Object, client.Object, settings.Object, new Mock<IFileLogger>().Object, xml);

        await service.SyncNowAsync();

        client.Verify(c => c.UploadLedgersAsync(
            It.IsAny<ConnectionSettings>(), syncId, 0,
            It.Is<IReadOnlyList<Ledger>>(batch => batch.Count == 1
                && batch[0].IsCustomer == true),
            It.IsAny<CancellationToken>()), Times.Once);
    }

    [Fact]
    public async Task ExtractionFailureLogsHistoryAndNeverStartsSync()
    {
        var settings = ValidSettings();
        var dataSource = new Mock<ITallyDataSource>();
        SetupCompany(dataSource);
        dataSource.Setup(d => d.GetGroupsAsync("Tally", It.IsAny<CancellationToken>()))
            .ThrowsAsync(new InvalidOperationException("ODBC connection lost"));
        var client = SuccessfulClient(Guid.NewGuid());
        var service = new TallySyncService(dataSource.Object, client.Object, settings.Object, new Mock<IFileLogger>().Object);

        var ex = await Assert.ThrowsAsync<InvalidOperationException>(() => service.SyncNowAsync());
        Assert.Equal("ODBC connection lost", ex.Message);

        // No server-side run may be started when extraction fails.
        client.Verify(c => c.StartSyncAsync(
            It.IsAny<ConnectionSettings>(), It.IsAny<DateTime>(),
            It.IsAny<int>(), It.IsAny<int>(), It.IsAny<CancellationToken>()), Times.Never);
        // The failure is still recorded in the local activity history.
        settings.Verify(r => r.AddLogAsync(
            It.Is<SyncLogEntry>(e => !e.Success && e.Message == "ODBC connection lost"),
            It.IsAny<CancellationToken>()), Times.Once);
    }

    [Fact]
    public async Task FinalizeFailureProducesCleanHistoryAndReportsFailure()
    {
        var syncId = Guid.NewGuid();
        var cleanError = "HTTP 500: Backend synchronization finalization failed. Check server logs.";
        var settings = ValidSettings();
        var dataSource = new Mock<ITallyDataSource>();
        SetupCompany(dataSource);
        dataSource.Setup(d => d.GetGroupsAsync("Tally", It.IsAny<CancellationToken>()))
            .ReturnsAsync(new List<LedgerGroup>
            {
                new() { ExternalId = "g-root", Name = "Sundry Debtors", Path = "Sundry Debtors", Depth = 0 },
            });
        dataSource.Setup(d => d.GetLedgersAsync("Tally", It.IsAny<CancellationToken>()))
            .ReturnsAsync(new List<Ledger>
            {
                new() { ExternalId = "l-1", Name = "One", GroupName = "Sundry Debtors" },
            });
        var client = SuccessfulClient(syncId);
        client.Setup(c => c.FinalizeAsync(It.IsAny<ConnectionSettings>(), syncId, It.IsAny<CancellationToken>()))
            .ReturnsAsync(new SyncRunResult { Success = false, Message = cleanError });
        var service = new TallySyncService(dataSource.Object, client.Object, settings.Object, new Mock<IFileLogger>().Object);

        var ex = await Assert.ThrowsAsync<InvalidOperationException>(() => service.SyncNowAsync());

        Assert.Equal(cleanError, ex.Message);
        Assert.DoesNotContain("<", ex.Message);
        // The failure is reported to the backend and to local history, both with
        // the short, HTML-free message.
        client.Verify(c => c.FailAsync(It.IsAny<ConnectionSettings>(), syncId, "Connector synchronization failed.", It.IsAny<CancellationToken>()), Times.Once);
        settings.Verify(r => r.AddLogAsync(
            It.Is<SyncLogEntry>(e => !e.Success && e.Message == cleanError && !e.Message.Contains("<")),
            It.IsAny<CancellationToken>()), Times.Once);
    }

    [Fact]
    public async Task VoucherCollectionParsesVouchersAndLedgerEntries()
    {
        var xml = new XmlTallyDataSource(new HttpClient(new XmlStubHandler(body =>
            body.Contains("<TYPE>Voucher</TYPE>", StringComparison.Ordinal)
                ? @"<RESPONSE>
                     <CMPINFO><VOUCHER>1</VOUCHER></CMPINFO>
                     <DATA><COLLECTION>
                       <VOUCHER REMOTEID=""v1"" VCHTYPE=""Sales"">
                         <DATE>20260401</DATE>
                         <GUID>v1</GUID>
                         <VOUCHERNUMBER>INV-1</VOUCHERNUMBER>
                         <VOUCHERTYPENAME>Sales</VOUCHERTYPENAME>
                         <PARTYLEDGERNAME>ABC</PARTYLEDGERNAME>
                         <ALTERID>7</ALTERID>
                         <ALLLEDGERENTRIES.LIST>
                           <LEDGERNAME>ABC</LEDGERNAME>
                           <AMOUNT>-100</AMOUNT>
                           <ISDEEMEDPOSITIVE>Yes</ISDEEMEDPOSITIVE>
                         </ALLLEDGERENTRIES.LIST>
                       </VOUCHER>
                     </COLLECTION></DATA>
                   </RESPONSE>"
                : "<RESPONSE></RESPONSE>")));

        var vouchers = await xml.GetVouchersAsync("http://tally", 0);

        var voucher = Assert.Single(vouchers);
        Assert.Equal("v1", voucher.ExternalId);
        Assert.Equal("INV-1", voucher.VoucherNumber);
        Assert.Equal("ABC", voucher.PartyLedgerName);
        var entry = Assert.Single(voucher.LedgerEntries);
        Assert.Equal("ABC", entry.LedgerName);
        Assert.Equal(-100m, entry.Amount);
    }

    [Fact]
    public async Task GroupCollectionSanitizesInvalidControlCharacters()
    {
        var xml = new XmlTallyDataSource(new HttpClient(new XmlStubHandler(_ =>
            "<RESPONSE><GROUP NAME=\"Rasheed\"><GUID>g-rasheed</GUID><PARENT>&#4; Primary</PARENT></GROUP></RESPONSE>")));

        var groups = await xml.GetGroupsAsync("http://tally");

        var group = Assert.Single(groups);
        Assert.Equal("Rasheed", group.Name);
        Assert.Equal(string.Empty, group.ParentExternalId);
    }

    private sealed class XmlStubHandler : HttpMessageHandler
    {
        private readonly Func<string, string> _getBody;

        public XmlStubHandler(Func<string, string> getBody)
        {
            _getBody = getBody;
        }

        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken)
        {
            var body = request.Content is null ? string.Empty : await request.Content.ReadAsStringAsync(cancellationToken);
            var content = _getBody(body);
            return new HttpResponseMessage(HttpStatusCode.OK)
            {
                Content = new StringContent(content, Encoding.UTF8, "text/xml")
            };
        }
    }
}

public class InvoiceSyncServiceTests
{
    [Fact]
    public async Task ReconciliationReportsExistingVoucherIdentifier()
    {
        var settings = new ConnectionSettings
        {
            TallyXmlUrl = "http://localhost:9000",
            TallyCompanyIdentifier = "Tally-A"
        };
        var settingsRepo = new Mock<ISettingsRepository>();
        settingsRepo.Setup(r => r.GetAsync(It.IsAny<CancellationToken>()))
            .ReturnsAsync(settings);
        var client = new Mock<ITallyInvoiceSyncClient>();
        client.Setup(c => c.ClaimInvoiceJobAsync(settings, It.IsAny<CancellationToken>()))
            .ReturnsAsync(new InvoiceSyncJobResult
            {
                Found = true,
                JobId = 7,
                WritesEnabled = true,
                ReconciliationOnly = true,
                InvoiceNumber = "INV-1",
                Invoice = new OutboundInvoice
                {
                    InvoiceNumber = "INV-1",
                    InvoiceDate = "2026-11-02",
                    ExternalReference = "stockflow-invoice-1",
                    LedgerName = "Customer",
                    VoucherType = "Sales",
                    InvoiceRepresentation = "INVENTORY",
                    SalesLedger = "Sales",
                    VoucherMode = "INVENTORY",
                    Unit = "pcs",
                    Total = 100,
                    Lines =
                    {
                        new OutboundInvoiceLine
                        {
                            Rate = 50,
                            QuantityPieces = 2,
                            Amount = 100,
                            StockItemName = "Shirt",
                            Unit = "pcs", Hsn = "62052000"
                        }
                    }
                }
            });
        client.Setup(c => c.ReportInvoiceJobAsync(
                settings, 7, It.IsAny<string>(), It.IsAny<string?>(),
                It.IsAny<string?>(), It.IsAny<string?>(), It.IsAny<string?>(), It.IsAny<object?>(), It.IsAny<CancellationToken>(), It.IsAny<bool?>(), It.IsAny<string?>()))
            .ReturnsAsync(true);
        var xml = new XmlTallyDataSource(new HttpClient(new VoucherStubHandler()));
        var service = new TallyInvoiceSyncService(
            client.Object, settingsRepo.Object, new Mock<IFileLogger>().Object, tally: xml);

        Assert.True(await service.ProcessNextAsync());

        client.Verify(c => c.ReportInvoiceJobAsync(
            settings, 7, "SYNCED", null, "123", "T-1", "2026-11-02", It.IsAny<object?>(), It.IsAny<CancellationToken>(), false, "REGULAR_VERIFIED"), Times.Once);
    }

    private sealed class VoucherStubHandler : HttpMessageHandler
    {

        protected override async Task<HttpResponseMessage> SendAsync(
            HttpRequestMessage request, CancellationToken cancellationToken)
        {
            var body = await request.Content!.ReadAsStringAsync(cancellationToken);
            string response;
            if (body.Contains("<TYPE>Company</TYPE>")) response = "<RESPONSE><COMPANY><NAME>Tally-A</NAME></COMPANY></RESPONSE>";
            else if (body.Contains("<TALLYREQUEST>Import")) throw new Xunit.Sdk.XunitException("Readback cannot import.");
            else response = "<RESPONSE><VOUCHER><VOUCHERTYPENAME>Sales</VOUCHERTYPENAME><MASTERID>123</MASTERID><VOUCHERNUMBER>T-1</VOUCHERNUMBER><DATE>20261102</DATE><ISOPTIONAL>No</ISOPTIONAL><REFERENCE>stockflow-invoice-1</REFERENCE><PARTYLEDGERNAME>Customer</PARTYLEDGERNAME><LEDGERENTRIES.LIST><LEDGERNAME>Customer</LEDGERNAME><AMOUNT>-100</AMOUNT></LEDGERENTRIES.LIST><ALLINVENTORYENTRIES.LIST><STOCKITEMNAME>Shirt</STOCKITEMNAME><BILLEDQTY>2 pcs</BILLEDQTY><ACTUALQTY>2 pcs</ACTUALQTY><RATE>50.00/pcs</RATE><AMOUNT>100</AMOUNT><ACCOUNTINGALLOCATIONS.LIST><LEDGERNAME>Sales</LEDGERNAME><AMOUNT>100</AMOUNT></ACCOUNTINGALLOCATIONS.LIST></ALLINVENTORYENTRIES.LIST></VOUCHER></RESPONSE>";
            return new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent(response, Encoding.UTF8, "text/xml") };
        }

    }
}

public class XmlUrlResolutionTests
{
    [Theory]
    [InlineData("http://localhost:9000", "http://localhost:9000")]
    [InlineData("http://localhost:9000/", "http://localhost:9000")]
    public void UsesExplicitTallyXmlUrl(string input, string expected)
    {
        var settings = new ConnectionSettings { TallyXmlUrl = input };
        var result = TallySyncService.ResolveXmlUrl(settings);
        Assert.Equal(expected, result);
    }
}
