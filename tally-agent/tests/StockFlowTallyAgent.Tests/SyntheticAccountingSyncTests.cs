using System.Diagnostics;
using System.Globalization;
using System.Net;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Xml.Linq;
using Microsoft.Extensions.Logging.Abstractions;
using Moq;
using StockFlowTallyAgent.Core.Interfaces;
using StockFlowTallyAgent.Core.Models;
using StockFlowTallyAgent.Infrastructure.Data;
using StockFlowTallyAgent.Infrastructure.Http;
using StockFlowTallyAgent.Infrastructure.Odbc;
using StockFlowTallyAgent.Infrastructure.Sync;

namespace StockFlowTallyAgent.Tests;

public class SyntheticAccountingSyncTests
{
    private static SyntheticAccountingWindow Source(Guid company, Guid epoch, string strategy, long lower, long upper,
        int count, string xml)
    {
        var data = SyntheticFinancialCapture.Parse(xml, company, incremental: true).History!;
        var digest = MasterCaptureSync.Hash(JsonSerializer.SerializeToElement(new
        {
            vouchers = data.Vouchers,
            bills = data.Bills,
        }));
        var document = XElement.Parse(xml);
        var voucherPages = document.Element("VOUCHERS")!.Elements().Chunk(500).ToArray();
        var billPages = document.Element("BILLS")!.Elements().Chunk(1000).ToArray();
        var pageCount = Math.Max(1, Math.Max(voucherPages.Length, billPages.Length));
        var pages = Enumerable.Range(0, pageCount).Select(index =>
        {
            var page = new XElement(document.Name, document.Attributes(),
                new XElement("VOUCHERS", index < voucherPages.Length ? voucherPages[index] : []),
                new XElement("BILLS", index < billPages.Length ? billPages[index] : []));
            return new SyntheticAccountingPage(index, index == pageCount - 1, page.ToString(SaveOptions.DisableFormatting));
        }).ToArray();
        return new(company, epoch, Guid.NewGuid(), strategy, lower, upper, count, data.Vouchers.Length,
            digest, pages);
    }

    [Fact]
    public void RejectsMalformedOversizedAndInconsistentAccountingSourcePages()
    {
        var company = Guid.NewGuid();
        var timestamp = DateTimeOffset.UtcNow.ToString("O", CultureInfo.InvariantCulture);
        var xml = $"""
            <STOCKFLOW_FINANCIAL_FIXTURE company_guid="{company}" as_of="{timestamp}" type="VOUCHER_HISTORY"
              completeness="COMPLETE" period_start="2026-10-01" period_end="2026-10-31" accounting_date="2026-10-31"
              voucher_categories="CREDIT_NOTE,DEBIT_NOTE,PAYMENT,RECEIPT,SALES"><VOUCHERS/><BILLS/></STOCKFLOW_FINANCIAL_FIXTURE>
            """;
        var source = Source(company, Guid.NewGuid(), "NATIVE", 1, 2, 0, xml);
        var prior = new Dictionary<string, JsonElement>();
        Assert.Equal(0, SyntheticAccountingSync.Prepare(source, prior).Count);
        Assert.Throws<InvalidDataException>(() => SyntheticAccountingSync.Prepare(
            source with { Pages = [new(1, true, xml)] }, prior));
        Assert.Throws<InvalidDataException>(() => SyntheticAccountingSync.Prepare(
            source with { Pages = [new(0, false, xml)] }, prior));
        Assert.Throws<InvalidDataException>(() => SyntheticAccountingSync.Prepare(
            source with { Pages = [new(0, true, new string('x', 8 * 1024 * 1024 + 1))] }, prior));
        Assert.Throws<System.Xml.XmlException>(() => SyntheticAccountingSync.Prepare(
            source with { Pages = [new(0, true, xml[..^8])] }, prior));
        Assert.Throws<InvalidDataException>(() => SyntheticAccountingSync.Prepare(source with { DetailCount = 1 }, prior));
    }

    [Fact]
    public void FingerprintCensusPreservesCommittedIdentitiesAndRevisions()
    {
        var company = Guid.NewGuid();
        var epoch = Guid.NewGuid();
        var committed = Guid.NewGuid();
        var replacement = Guid.NewGuid();
        var prior = new Dictionary<string, JsonElement>
        {
            [committed.ToString()] = JsonSerializer.SerializeToElement(new object[] { new string('a', 64), 3 }),
        };
        string Xml(Guid identity, int revision = 4) => $"""
            <STOCKFLOW_FINANCIAL_FIXTURE company_guid="{company}" as_of="2026-10-31T12:00:00.0000000+00:00"
              type="VOUCHER_HISTORY" completeness="COMPLETE" period_start="2026-10-01" period_end="2026-10-31"
              accounting_date="2026-10-31" voucher_categories="CREDIT_NOTE,DEBIT_NOTE,PAYMENT,RECEIPT,SALES">
              <VOUCHERS>
                <VOUCHER company_guid="{company}" voucher_guid="{identity}" voucher_type_guid="{Guid.NewGuid()}"
                  master_id="42" alter_id="{revision}" change_marker="0" voucher_type="Receipt" category="RECEIPT"
                  voucher_date="2026-10-15" voucher_number="REC-01" reference_number="REC-01"
                  party_ledger_guid="{Guid.NewGuid()}" currency="INR" amount="-40.00" state="DELETED">
                  <POSTING posting_guid="{Guid.NewGuid()}" ledger_guid="{Guid.NewGuid()}" amount="-40.00"
                    balance_type="CREDIT" currency="INR" allocation_coverage="COMPLETE"><ALLOCATIONS/></POSTING>
                </VOUCHER>
              </VOUCHERS><BILLS/>
            </STOCKFLOW_FINANCIAL_FIXTURE>
            """;

        var replaced = Source(company, epoch, "FINGERPRINT", 3, 4, 1, Xml(replacement));
        var error = Assert.Throws<InvalidDataException>(() => SyntheticAccountingSync.Prepare(replaced, prior));
        Assert.Contains("omitted a committed voucher", error.Message);

        var regressed = Source(company, epoch, "FINGERPRINT", 3, 4, 1, Xml(committed, 2));
        error = Assert.Throws<InvalidDataException>(() => SyntheticAccountingSync.Prepare(regressed, prior));
        Assert.Contains("revision regressed", error.Message);

        var sameRevisionXml = Xml(committed, 3);
        var sameRevision = Source(company, epoch, "FINGERPRINT", 3, 4, 1, sameRevisionXml);
        error = Assert.Throws<InvalidDataException>(() => SyntheticAccountingSync.Prepare(sameRevision, prior));
        Assert.Contains("changed without a newer source revision", error.Message);

        var sameVoucher = Assert.Single(SyntheticFinancialCapture.Parse(sameRevisionXml, company, incremental: true).History!.Vouchers);
        var currentFingerprint = SyntheticAccountingSync.Fingerprint(JsonSerializer.SerializeToElement(sameVoucher));
        prior[committed.ToString()] = JsonSerializer.SerializeToElement(new object[] { currentFingerprint, 3 });
        Assert.Equal(0, SyntheticAccountingSync.Prepare(sameRevision, prior).Count);

        var retired = Source(company, epoch, "FINGERPRINT", 3, 4, 1, Xml(committed));
        var prepared = SyntheticAccountingSync.Prepare(retired, prior);
        var row = Assert.Single(Assert.Single(prepared.Packets).GetProperty("vouchers").EnumerateArray());
        Assert.Equal(committed, row.GetProperty("voucher_guid").GetGuid());
        Assert.Equal("DELETED", row.GetProperty("state").GetString());
    }

    [Fact]
    public async Task ActualIncrementalAccountingLoopback()
    {
        await RunLoopback("STOCKFLOW_PHASE12D2_WINDOWS_FIXTURE", false);
    }

    [Fact]
    public async Task ActualIncrementalMasterLoopback()
    {
        await RunLoopback("STOCKFLOW_PHASE13A_WINDOWS_FIXTURE", true);
    }

    private static async Task RunLoopback(string variable, bool master)
    {
        var path = Environment.GetEnvironmentVariable(variable);
        if (path is null) return;
        var fixture = JsonSerializer.Deserialize<BridgeFixture>(await File.ReadAllTextAsync(path))!;
        Assert.True(Uri.TryCreate(fixture.Url, UriKind.Absolute, out var origin) && origin.IsLoopback && origin.Scheme == "http");
        Assert.True(OperatingSystem.IsWindows());
        var logger = Mock.Of<IFileLogger>();
        var repository = new SqliteSettingsRepository(fixture.Database, logger);
        await repository.SaveAsync(new ConnectionSettings
        {
            BackendUrl = fixture.Url, TallyCompanyIdentifier = fixture.Company.ToString(), AuthToken = fixture.Token,
            AgentIdentifier = fixture.Agent, FleetInstallation = fixture.Installation, FleetSecret = fixture.InstallationKey,
            Dsn = "synthetic fixture only",
        });
        var cursors = new List<long?>();
        ITallyDataSource provider = master ? new MasterFixtureSource(fixture, cursors) : new FixtureSource(
            Source(fixture.Company, fixture.Epoch, fixture.Strategy, fixture.Lower, fixture.Upper,
                fixture.CoverageCount, await File.ReadAllTextAsync(fixture.Xml)), cursors, fixture.Hybrid);
        using var handler = new LoopbackTransport(fixture.LoseFinalize);
        using var http = new HttpClient(handler) { Timeout = TimeSpan.FromSeconds(25) };
        var backend = new TallyBackendClient(http, NullLogger<TallyBackendClient>.Instance);
        var service = new TallySyncService(provider, backend, repository, logger);
        var clock = Stopwatch.StartNew();
        var allocated = GC.GetTotalAllocatedBytes();
        if (fixture.LoseFinalize)
        {
            var failure = await Assert.ThrowsAsync<InvalidOperationException>(() => service.SyncNowAsync());
            Assert.Contains("publication is unconfirmed", failure.Message);
            Assert.Equal(3, handler.FinalizeResponsesDropped);
        }
        else
        {
            Assert.Contains(master ? "Verified master synchronization complete" : "Verified accounting synchronization complete", await service.SyncNowAsync());
        }
        Assert.Single(cursors);
        Assert.Contains(handler.Traffic, transfer => transfer.Path.EndsWith(master ? "/master-checkpoints/" : "/financial-checkpoint/"));
        var evidenceLines = master ? await service.ReadSyncStatusAsync(await repository.GetAsync()) : [];
        if (master)
        {
            Assert.Contains(evidenceLines, line => line.Contains("Installed provider incremental capability is unverified"));
            Assert.Contains(evidenceLines, line => line.Contains("Synthetic ledgers") && line.Contains($"checkpoint {fixture.Upper}"));
        }
        using var process = Process.GetCurrentProcess();
        await File.WriteAllTextAsync(fixture.Report, JsonSerializer.Serialize(new
        {
            provider_requests = cursors.Count, previous_cursor = cursors[0], strategy = fixture.Strategy,
            hybrid = fixture.Hybrid is not null,
            completed_acknowledgments_dropped = handler.FinalizeResponsesDropped,
            elapsed_ms = clock.Elapsed.TotalMilliseconds, allocated_bytes = GC.GetTotalAllocatedBytes() - allocated,
            peak_process_working_set_bytes = process.PeakWorkingSet64, traffic = handler.Traffic,
            synchronization_status = evidenceLines, sqlite_bytes_at_end = new FileInfo(fixture.Database).Length,
            sqlite_sidecar_bytes_at_end = new[] { "-wal", "-shm", "-journal" }.ToDictionary(
                suffix => suffix, suffix => new FileInfo(fixture.Database + suffix) is { Exists: true } file ? file.Length : 0L),
        }));
    }

    private sealed record BridgeFixture(string Url, Guid Company, Guid Epoch, string Token, string Agent, string Installation,
        string InstallationKey, string Database, string Xml, string Report, string Strategy, long Lower, long Upper,
        int CoverageCount, bool LoseFinalize, HybridBridgeEvidence? Hybrid = null);

    private sealed record HybridBridgeEvidence(string BeforeBook, string AfterBook, string Whole);

    private sealed class MasterFixtureSource(BridgeFixture fixture, List<long?> cursors)
        : OdbcTallyDataSource(NullLogger<OdbcTallyDataSource>.Instance), ISyntheticMasterSource
    {
        public async Task<MasterSourceWindow> ExtractMasterWindowAsync(ConnectionSettings settings,
            JsonElement checkpoints, bool requireFull, CancellationToken ct)
        {
            Assert.False(requireFull);
            Assert.NotNull(settings.SyncRequestId);
            Assert.False(string.IsNullOrWhiteSpace(settings.ProviderWindow));
            cursors.Add(checkpoints.TryGetProperty("ledgers", out var ledger) ? ledger.GetProperty("cursor").GetInt64() : null);
            var source = JsonSerializer.Deserialize<Dictionary<string, JsonElement[]>>(await File.ReadAllTextAsync(fixture.Xml, ct))!;
            var parts = source.ToDictionary(entry => entry.Key, entry =>
            {
                var chunks = entry.Value.Chunk(500).ToList();
                if (chunks.Count == 0) chunks.Add([]);
                return new MasterSourceComponent(fixture.Strategy, fixture.Lower, fixture.Upper, entry.Value.Length,
                    MasterCaptureSync.Hash(JsonSerializer.SerializeToElement(entry.Value)),
                    chunks.Select((rows, index) => new MasterSourcePage(index, index == chunks.Count - 1, rows)).ToList());
            });
            return new(fixture.Company, fixture.Epoch, Guid.NewGuid(), DateTimeOffset.UtcNow, parts);
        }
    }

    private sealed class FixtureSource(SyntheticAccountingWindow window, List<long?> cursors, HybridBridgeEvidence? evidence)
        : OdbcTallyDataSource(NullLogger<OdbcTallyDataSource>.Instance),
        ISyntheticAccountingSource
    {
        public async Task<SyntheticAccountingWindow> ExtractAccountingWindowAsync(ConnectionSettings settings, JsonElement checkpoint,
            CancellationToken ct)
        {
            Assert.NotNull(settings.SyncRequestId);
            Assert.False(string.IsNullOrWhiteSpace(settings.ProviderWindow));
            cursors.Add(checkpoint.ValueKind == JsonValueKind.Null ? null : checkpoint.GetProperty("cursor").GetInt64());
            if (evidence is null) return window;

            const string endpoint = "http://stockflow-hybrid-provider-fixture:9000";
            const string companyName = "Disposable hybrid XML replay";
            XmlTallyDataSource.ResetTestEndpoints();
            XElement Load(string path) => new(XDocument.Load(path).Descendants("VOUCHER").Single(row =>
                row.Element("GUID") is not null && row.Element("NARRATION")?.Value == "SF13B2-S03"));
            VoucherCensusRow Observe(XElement row)
            {
                var id = row.Element("GUID")!.Value;
                return new(new((long)row.Element("ALTERID")!, $"{window.Company:D}{id[36..]}"),
                    (long)row.Element("MASTERID")!, DateTime.ParseExact(row.Element("DATE")!.Value, "yyyyMMdd", CultureInfo.InvariantCulture),
                    row.Element("ISCANCELLED")?.Value == "Yes", row.Element("ISOPTIONAL")?.Value == "Yes");
            }
            var before = Observe(Load(evidence.BeforeBook));
            var after = Observe(Load(evidence.AfterBook));
            Assert.Equal(before.Key.Marker, checkpoint.GetProperty("cursor").GetInt64());
            Assert.Equal(window.Epoch, checkpoint.GetProperty("source").GetProperty("epoch").GetGuid());
            var whole = Load(evidence.Whole);
            Assert.Equal(after, Observe(whole));
            whole.Element("GUID")!.Value = after.Key.Identity;
            var detail = whole.ToString(SaveOptions.DisableFormatting);
            var header = new XElement("VOUCHER", whole.Elements().Where(row => row.Name.LocalName is
                "DATE" or "GUID" or "MASTERID" or "ALTERID" or "ISCANCELLED" or "ISOPTIONAL"));
            string Collection(string rows) =>
                $"<ENVELOPE><HEADER><STATUS>1</STATUS></HEADER><BODY><DATA><COLLECTION>{rows}</COLLECTION></DATA></BODY></ENVELOPE>";
            var identity = $"<RESPONSE><COMPANY><NAME>{companyName}</NAME><GUID>{window.Company}</GUID></COMPANY></RESPONSE>";
            var page = Collection(header.ToString(SaveOptions.DisableFormatting));
            var empty = Collection("");
            var replies = new Queue<string>([identity, page, empty, identity, page, Collection(detail), page, identity, page, empty, identity]);
            using var http = new HttpClient(new HybridReplayTransport(replies));
            var source = new XmlTallyDataSource(http);
            var observed = new VoucherCoverageObservation(window.Company, window.Epoch, after.Key.Marker, [after]);
            var stamps = 0;
            var hybrid = await source.ReadHybridVoucherWindowAsync(endpoint, companyName, before.Date, after.Date,
                new(window.Company, window.Epoch, before.Key.Marker, [before], [before]),
                _ => { stamps++; return Task.FromResult(observed); },
                new Dictionary<string, string> { [after.Key.Identity] = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(detail))) }, ct);
            Assert.Equal(2, stamps);
            Assert.Empty(replies);
            Assert.Equal(new decimal?[] { -22, 22 }, Assert.Single(hybrid.Changes).LedgerEntries.Select(row => row.Amount));
            return window with { Hybrid = hybrid };
        }
    }

    private sealed class HybridReplayTransport(Queue<string> replies) : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
        {
            Assert.Equal("stockflow-hybrid-provider-fixture", request.RequestUri!.Host);
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent(replies.Dequeue()) });
        }
    }

    private sealed record Transfer(string Path, int RequestBytes, int ResponseBytes, int Status);

    private sealed class LoopbackTransport(bool loseFinalize) : DelegatingHandler(new HttpClientHandler
    {
        AllowAutoRedirect = false, UseProxy = false,
    })
    {
        internal List<Transfer> Traffic { get; } = [];
        internal int FinalizeResponsesDropped { get; private set; }

        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
        {
            Assert.True(request.RequestUri!.IsLoopback);
            var path = request.RequestUri.AbsolutePath;
            var size = request.Content is null ? 0 : (await request.Content.ReadAsByteArrayAsync(ct)).Length;
            var response = await base.SendAsync(request, ct);
            var responseSize = (await response.Content.ReadAsByteArrayAsync(ct)).Length;
            Traffic.Add(new(path, size, responseSize, (int)response.StatusCode));
            if (loseFinalize && path.EndsWith("/finalize/") && response.StatusCode == HttpStatusCode.OK)
            {
                FinalizeResponsesDropped++;
                response.Dispose();
                throw new HttpRequestException("Synthetic loss of acknowledged HTTP response.");
            }
            return response;
        }
    }
}
