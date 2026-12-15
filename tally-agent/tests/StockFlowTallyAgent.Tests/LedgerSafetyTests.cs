using System.Xml;
using System.Xml.Linq;
using Moq;
using StockFlowTallyAgent.Core.Interfaces;
using StockFlowTallyAgent.Core.Models;
using StockFlowTallyAgent.Infrastructure.Data;
using StockFlowTallyAgent.Infrastructure.Http;
using StockFlowTallyAgent.Infrastructure.Sync;
using Xunit;

namespace StockFlowTallyAgent.Tests;

public partial class LedgerSafetyTests
{
    public LedgerSafetyTests() => XmlTallyDataSource.ResetTestEndpoints();
    private static OutboundLedger Ledger(bool update = false) => new()
    {
        Name = "Acme Traders",
        Group = "Sundry Debtors",
        Gstin = "27AAPFU0939F1ZV",
        Address = "1 Market Road",
        GroupGuid = GroupGuid.ToString(),
        CompanyGuid = CompanyGuid.ToString(),
        GstRegistrationType = "Regular",
        Overwrite = update,
    };

    [Fact]
    public void BuildProducesCreateOnlyMasterImportEnvelope()
    {
        var create = XDocument.Parse(new TallyLedgerXmlBuilder().Build(Ledger(), "Tally-A"));
        var ledger = create.Descendants("LEDGER").Single();
        Assert.Equal("Create", ledger.Attribute("ACTION")!.Value);
        Assert.Null(ledger.Attribute("METHOD"));
        Assert.Equal("All Masters", create.Descendants("REPORTNAME").Single().Value);
        Assert.Equal("Import Data", create.Descendants("TALLYREQUEST").Single().Value);
        Assert.Equal("Acme Traders", ledger.Element("NAME")!.Value);
        Assert.Equal("Acme Traders", ledger.Attribute("NAME")!.Value);
        Assert.Equal("Sundry Debtors", ledger.Element("PARENT")!.Value);
        Assert.Equal("27AAPFU0939F1ZV", create.Descendants("GSTIN").Single().Value);
        var addressList = Assert.Single(ledger.Elements("ADDRESS.LIST"));
        Assert.Equal("1 Market Road", addressList.Element("ADDRESS")!.Value);

        Assert.Throws<InvalidOperationException>(() => new TallyLedgerXmlBuilder().Build(Ledger(true), "Tally-A"));
        var linked = Ledger();
        linked.ExistingIdentifier = Guid.NewGuid().ToString();
        Assert.Throws<InvalidOperationException>(() => new TallyLedgerXmlBuilder().Build(linked, "Tally-A"));
    }

    [Fact]
    public void BuildEmitsStateCountryPanAndGstRegistrationType()
    {
        var ledger = Ledger();
        ledger.State = "Maharashtra";
        ledger.Country = "India";
        ledger.Pincode = "400001";
        ledger.Pan = "ABCDE1234F";
        ledger.GstRegistrationType = "Compositionable";
        var xml = XDocument.Parse(new TallyLedgerXmlBuilder().Build(ledger, "Tally-A"));
        var ledgerEl = xml.Descendants("LEDGER").Single();
        Assert.Equal("Maharashtra", ledgerEl.Element("STATE")!.Value);
        Assert.Equal("India", ledgerEl.Element("COUNTRYOFRESIDENCE")!.Value);
        Assert.Equal("400001", ledgerEl.Element("PINCODE")!.Value);
        Assert.Equal("ABCDE1234F", ledgerEl.Element("PAN")!.Value);
        Assert.Empty(ledgerEl.Descendants("PRIMARYGSTTYPE"));
        Assert.Equal("Compositionable", ledgerEl.Descendants("GSTREGISTRATIONTYPE").Single().Value);
    }

    [Theory]
    [InlineData(true, false)]
    [InlineData(false, true)]
    public void BuildRejectsIncompleteLedgerPayloads(bool noName, bool noCompany)
    {
        var ledger = Ledger();
        if (noName) ledger.Name = "";
        var builder = new TallyLedgerXmlBuilder();
        Assert.Throws<InvalidOperationException>(() =>
            builder.Build(ledger, noCompany ? "" : "Tally-A"));
    }

    [Theory]
    [InlineData("Unregistered")]
    [InlineData("Consumer")]
    [InlineData("Others")]
    public void BuildPreservesSupportedRegistrationTypesWithoutInventingAnIdentifier(string registration)
    {
        var ledger = Ledger();
        ledger.Gstin = "";
        ledger.Name = "Acme & Partners";
        ledger.GstRegistrationType = registration;
        var xml = XDocument.Parse(new TallyLedgerXmlBuilder().Build(ledger, "Tally-A"));
        Assert.Equal(registration, xml.Descendants("GSTREGISTRATIONTYPE").Single().Value);
        Assert.Equal(ledger.Name, xml.Descendants("LEDGER").Single().Element("NAME")!.Value);
        Assert.Empty(xml.Descendants("GSTIN"));
        ledger.GstRegistrationType = "Unsupported";
        Assert.Throws<InvalidOperationException>(() => new TallyLedgerXmlBuilder().Build(ledger, "Tally-A"));
    }

    [Fact]
    public async Task DisabledWritesValidateWithoutContactingTally()
    {
        var settings = new ConnectionSettings { TallyCompanyIdentifier = "Tally-A" };
        var repo = new Mock<ISettingsRepository>();
        repo.Setup(r => r.GetAsync(It.IsAny<CancellationToken>())).ReturnsAsync(settings);
        var client = new Mock<ITallyLedgerSyncClient>();
        client.Setup(c => c.ClaimLedgerJobAsync(settings, It.IsAny<CancellationToken>()))
            .ReturnsAsync(new LedgerSyncJobResult { Found = true, JobId = 1, Operation = "CREATE", Ledger = Ledger() });
        var service = new TallyLedgerSyncService(client.Object, repo.Object);
        await service.ProcessNextAsync();
        client.Verify(c => c.ReportLedgerJobAsync(settings, 1, "VALIDATION_ONLY", It.IsAny<string>(),
            null, It.IsAny<CancellationToken>()), Times.Once);
    }

    [Fact]
    public async Task TestImportWithoutAuthorizationNeverWrites()
    {
        var settings = new ConnectionSettings { TallyXmlUrl = "http://tally", TallyCompanyIdentifier = "Tally-A" };
        var repo = new Mock<ISettingsRepository>();
        repo.Setup(r => r.GetAsync(It.IsAny<CancellationToken>())).ReturnsAsync(settings);
        var client = new Mock<ITallyLedgerSyncClient>();
        client.Setup(c => c.ClaimLedgerJobAsync(settings, It.IsAny<CancellationToken>()))
            .ReturnsAsync(new LedgerSyncJobResult
            {
                Found = true, JobId = 1, Operation = "CREATE", WritesEnabled = true, JobType = "TEST_IMPORT", Ledger = Ledger(),
            });
        var service = new TallyLedgerSyncService(client.Object, repo.Object);
        await service.ProcessNextAsync();
        client.Verify(c => c.ReportLedgerJobAsync(settings, 1, "NEEDS_REVIEW",
            It.Is<string?>(m => m != null && m.Contains("standard ledger CREATE")),
            null, It.IsAny<CancellationToken>()), Times.Once);
    }

    [Theory]
    [InlineData("CREATE", "VALIDATION_ONLY")]
    [InlineData("UPDATE", "NEEDS_REVIEW")]
    [InlineData("ALTER", "NEEDS_REVIEW")]
    public async Task WriteHoldPreventsAnyImportEvenWithLegacyWriteFlags(string operation, string expected)
    {
        var settings = new ConnectionSettings { TallyXmlUrl = "http://tally", TallyCompanyIdentifier = "Tally-A" };
        var repo = new Mock<ISettingsRepository>();
        repo.Setup(r => r.GetAsync(It.IsAny<CancellationToken>())).ReturnsAsync(settings);
        var client = new Mock<ITallyLedgerSyncClient>();
        client.Setup(c => c.ClaimLedgerJobAsync(settings, It.IsAny<CancellationToken>()))
            .ReturnsAsync(new LedgerSyncJobResult { Found = true, JobId = 1, Operation = operation,
                WritesEnabled = true, Ledger = Ledger() });
        var statuses = new List<string>();
        client.Setup(c => c.ReportLedgerJobAsync(settings, 1, It.IsAny<string>(), It.IsAny<string?>(),
                It.IsAny<string?>(), It.IsAny<CancellationToken>()))
            .Callback<ConnectionSettings, long, string, string?, string?, CancellationToken>((_, _, status, _, _, _) => statuses.Add(status))
            .ReturnsAsync(true);
        var service = new TallyLedgerSyncService(client.Object, repo.Object);
        await service.ProcessNextAsync();
        Assert.Equal(expected, Assert.Single(statuses));
    }

    private static readonly Guid CompanyGuid = Guid.Parse("0639d025-f34e-40ea-9b4f-8b2f42955fc1");
    private static readonly Guid GroupGuid = Guid.Parse("dd35fbcd-9d67-48e3-909f-65531a41ec21");
    private static readonly Guid LedgerGuid = Guid.Parse("189296d5-92b4-42a4-b118-7a82fde05548");
    private static readonly string NativeLedgerGuid = $"{CompanyGuid:D}-00000037";

    [Fact]
    public async Task CorrelatedReadbackRequiresTheCreatedMasterAndItsStableGuid()
    {
        var transport = new LedgerTransport("success");
        var result = await XmlTallyDataSource.RehearseLedgerCreateAsync(Ledger(), "Tally-A", CompanyGuid, 1, transport.Exchange);
        Assert.Equal((LedgerGuid.ToString("D"), 55), result);
        Assert.Equal(1, transport.Imports);
    }

    [Theory]
    [InlineData(true, 1)]
    [InlineData(false, 0)]
    public async Task NativeParentIdentityIsScopedAndNativeReceiptRemainsUncertain(bool bound, int imports)
    {
        var ledger = Ledger();
        ledger.GroupGuid = $"{(bound ? CompanyGuid : Guid.NewGuid()):D}-00000010";
        var transport = new LedgerTransport("native-receipt");
        var stages = new List<LedgerStage>();
        await Assert.ThrowsAsync<InvalidOperationException>(() => XmlTallyDataSource.RehearseLedgerCreateAsync(
            ledger, "Tally-A", CompanyGuid, 1, transport.Exchange, checkpoint: (stage, _, _) => stages.Add(stage)));
        Assert.Equal(imports, transport.Imports);
        Assert.Equal(bound ? new[] { LedgerStage.Preflight, LedgerStage.PossibleSend } : Array.Empty<LedgerStage>(), stages);
    }

    [Theory]
    [InlineData("success", "SYNCED")]
    [InlineData("native-ledger-guid", "SYNCED")]
    [InlineData("lost-response", "NEEDS_REVIEW")]
    public async Task MockedWorkerNeverCreatesAgainAfterAnUnacknowledgedReport(string scenario, string disposition)
    {
        var transport = new LedgerTransport(scenario);
        using var storage = new LedgerStorage();
        var repository = await storage.Initialize();
        var expectedGuid = scenario == "native-ledger-guid" ? NativeLedgerGuid : LedgerGuid.ToString("D");
        var backend = new RehearsalBackend { DropAcknowledgment = true, ExpectedLedgerGuid = expectedGuid };
        await storage.Worker(backend, repository, transport.Exchange).ProcessNextAsync();
        Assert.Equal(disposition, backend.AcceptedStatus);
        var pending = storage.Open(storage.Repository());
        Assert.Equal(LedgerStage.ReportPending, pending.Stage);
        Assert.Equal(disposition == "SYNCED" ? expectedGuid : null, pending.LedgerGuid);
        await storage.Worker(backend, storage.Repository(), transport.Exchange).ProcessNextAsync();
        Assert.Equal(1, backend.Claims);
        Assert.Equal(2, backend.Reports);
        Assert.Equal(1, backend.AcceptedReports);
        Assert.Equal(1, transport.Imports);
    }

    [Theory]
    [InlineData("multiple-companies", 0)]
    [InlineData("wrong-guid", 0)]
    [InlineData("missing-guid", 0)]
    [InlineData("wrong-group", 0)]
    [InlineData("collision-name", 0)]
    [InlineData("collision-gstin", 0)]
    [InlineData("network-before", 0)]
    [InlineData("rejected", 1)]
    [InlineData("malformed", 1)]
    [InlineData("empty", 1)]
    [InlineData("lost-response", 1)]
    [InlineData("contradictory", 1)]
    [InlineData("delayed-visibility", 1)]
    [InlineData("changed-company", 1)]
    [InlineData("wrong-master", 1)]
    [InlineData("invalid-ledger-guid", 1)]
    [InlineData("foreign-ledger-guid", 1)]
    [InlineData("wrong-address", 1)]
    [InlineData("ambiguous-readback", 1)]
    public async Task FailedEvidenceNeverAuthorizesAnotherCreate(string scenario, int imports)
    {
        var transport = new LedgerTransport(scenario);
        Assert.NotNull(await Record.ExceptionAsync(() =>
            XmlTallyDataSource.RehearseLedgerCreateAsync(Ledger(), "Tally-A", CompanyGuid, 1, transport.Exchange)));
        Assert.Equal(imports, transport.Imports);
        await Assert.ThrowsAsync<InvalidOperationException>(() =>
            XmlTallyDataSource.RehearseLedgerCreateAsync(Ledger(), "Tally-A", CompanyGuid, 2, transport.Exchange));
        Assert.Equal(imports, transport.Imports);
    }

    private sealed class LedgerTransport(string scenario)
    {
        public int Imports;

        public Task<XDocument> Exchange(string request, CancellationToken ct)
        {
            var selector = XDocument.Parse(request).Descendants("SVCURRENTCOMPANY").Single().Value;
            Assert.Equal("Tally-A", selector);
            var guid = scenario == "wrong-guid" || (Imports > 0 && scenario == "changed-company") ? Guid.NewGuid() : CompanyGuid;
            var company = $"<COMPANY><NAME>Tally-A</NAME>{(scenario == "missing-guid" ? "" : $"<GUID>{guid}</GUID>")}</COMPANY>";
            if (scenario == "multiple-companies") company += company;
            var body = "";
            if (request.Contains("<TALLYREQUEST>Import Data</TALLYREQUEST>"))
            {
                Imports++;
                if (scenario == "native-receipt")
                    return Task.FromResult(XDocument.Parse("<RESPONSE><CREATED>1</CREATED><ALTERED>0</ALTERED>"
                        + "<DELETED>0</DELETED><ERRORS>0</ERRORS><EXCEPTIONS>0</EXCEPTIONS><LASTMID>0</LASTMID></RESPONSE>"));
                body = scenario switch
                {
                    "lost-response" => throw new HttpRequestException("Import acknowledgment lost"),
                    "malformed" => throw new XmlException("Invalid response"),
                    "empty" => "",
                    "rejected" => "<CREATED>0</CREATED><ALTERED>0</ALTERED><ERRORS>1</ERRORS><LINEERROR>Missing parent</LINEERROR>",
                    _ => $"<CREATED>1</CREATED><ALTERED>{(scenario == "contradictory" ? 1 : 0)}</ALTERED>"
                        + "<ERRORS>0</ERRORS><EXCEPTIONS>0</EXCEPTIONS><LASTMASTERID>55</LASTMASTERID>",
                };
            }
            else if (request.Contains("<TYPE>Group</TYPE>"))
            {
                if (scenario == "network-before") throw new HttpRequestException("Preflight unavailable");
                var group = scenario switch
                {
                    "wrong-group" => Guid.NewGuid().ToString("D"),
                    "native-receipt" => $"{CompanyGuid:D}-00000010",
                    _ => GroupGuid.ToString("D"),
                };
                body = $"<GROUP><NAME>Sundry Debtors</NAME><GUID>{group}</GUID></GROUP>";
            }
            else if (scenario.StartsWith("collision", StringComparison.Ordinal) || (Imports > 0 && scenario != "delayed-visibility"))
            {
                var ledgerGuid = scenario switch
                {
                    "native-ledger-guid" => NativeLedgerGuid.ToUpperInvariant(),
                    "foreign-ledger-guid" => $"{Guid.NewGuid():D}-00000037",
                    "invalid-ledger-guid" => Guid.Empty.ToString("D"),
                    _ => LedgerGuid.ToString("D"),
                };
                body = $"<LEDGER><NAME>{(scenario == "collision-gstin" ? "Other" : "Acme Traders")}</NAME><PARENT>Sundry Debtors</PARENT>"
                    + $"<GUID>{ledgerGuid}</GUID>"
                    + $"<MASTERID>{(scenario == "wrong-master" ? 99 : 55)}</MASTERID>"
                    + "<GSTIN>27AAPFU0939F1ZV</GSTIN><GSTREGISTRATIONTYPE>Regular</GSTREGISTRATIONTYPE>"
                    + $"<ADDRESS.LIST><ADDRESS>{(scenario == "wrong-address" ? "Other" : "1 Market Road")}</ADDRESS></ADDRESS.LIST></LEDGER>";
                if (scenario == "ambiguous-readback") body += body;
            }
            return Task.FromResult(XDocument.Parse($"<RESPONSE>{company}{body}</RESPONSE>"));
        }
    }
}
