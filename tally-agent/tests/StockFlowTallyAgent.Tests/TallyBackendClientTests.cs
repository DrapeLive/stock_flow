using System.Net;
using System.Text;
using System.Text.Json;
using Microsoft.Extensions.Logging.Abstractions;
using StockFlowTallyAgent.Core.Models;
using StockFlowTallyAgent.Infrastructure.Http;

namespace StockFlowTallyAgent.Tests;

public class TallyBackendClientTests
{
    private sealed class FakeHandler : HttpMessageHandler
    {
        private readonly Queue<(HttpStatusCode Status, string Body, string MediaType)> _responses = new();

        public int Calls { get; private set; }
        public string? LastRequestUri { get; private set; }
        public string? LastRequestBody { get; private set; }
        public string? LastContentType { get; private set; }
        public string? LastAuthorization { get; private set; }
        public string? LastApiKey { get; private set; }

        public void Enqueue(HttpStatusCode status, string body, string mediaType = "application/json")
            => _responses.Enqueue((status, body, mediaType));

        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken)
        {
            Calls++;
            LastRequestUri = request.RequestUri?.ToString();
            LastAuthorization = request.Headers.Authorization?.ToString();
            LastApiKey = request.Headers.TryGetValues("X-Api-Key", out var keys) ? keys.Single() : null;
            LastRequestBody = request.Content == null
                ? null
                : await request.Content.ReadAsStringAsync(cancellationToken);
            LastContentType = request.Content?.Headers.ContentType?.MediaType;
            if (_responses.Count == 0)
                throw new InvalidOperationException("No response queued for request.");
            var (status, body, mediaType) = _responses.Dequeue();
            return new HttpResponseMessage(status)
            {
                Content = new StringContent(body, Encoding.UTF8, mediaType),
            };
        }
    }

    private static readonly string HtmlPage =
        "<!DOCTYPE html><html><body>" + new string('y', 20_000) + "</body></html>";

    private static TallyBackendClient CreateClient(FakeHandler handler)
        => new(new HttpClient(handler), NullLogger<TallyBackendClient>.Instance);

    private static ConnectionSettings Settings() => new()
    {
        BackendUrl = "https://example.invalid",
        ApiKey = "sfk_testkey",
        TallyCompanyIdentifier = "Tally-A",
    };

    private static readonly Guid SyncId = Guid.NewGuid();

    [Fact]
    public async Task ActualVoucherHistoryContractRoundTrip()
    {
        var source = Environment.GetEnvironmentVariable("STOCKFLOW_PHASE9B_XML_PATH");
        var output = Environment.GetEnvironmentVariable("STOCKFLOW_PHASE9B_PAYLOAD_PATH");
        var company = source is null
            ? Guid.NewGuid()
            : Guid.Parse(System.Xml.Linq.XDocument.Load(source).Root!.Attribute("company_guid")!.Value);
        var ledger = Guid.NewGuid();
        var xml = source is not null ? await File.ReadAllTextAsync(source) : $"""
            <STOCKFLOW_FINANCIAL_FIXTURE company_guid="{company}" type="VOUCHER_HISTORY" completeness="COMPLETE"
                as_of="{DateTimeOffset.UtcNow:O}" period_start="2026-10-01" period_end="2026-10-31"
                accounting_date="2026-10-31" voucher_categories="RECEIPT">
                <VOUCHERS><VOUCHER company_guid="{company}" voucher_guid="{Guid.NewGuid()}" master_id="42" alter_id="3"
                    category="RECEIPT" voucher_type="Configured" voucher_date="2026-10-15" voucher_number="REC-01"
                    reference_number="Reference" party_ledger_guid="{ledger}" currency="INR" amount="-40.25" state="REGULAR">
                    <POSTING posting_guid="{Guid.NewGuid()}" ledger_guid="{ledger}" amount="-40.25" balance_type="CREDIT"
                        currency="INR" allocation_coverage="COMPLETE">
                        <ALLOCATIONS><ALLOCATION source_id="{Guid.NewGuid()}" classification="ADVANCE" amount="-40.25"/></ALLOCATIONS>
                    </POSTING>
                </VOUCHER></VOUCHERS><BILLS/>
            </STOCKFLOW_FINANCIAL_FIXTURE>
            """;
        var capture = SyntheticFinancialCapture.Parse(xml, company);
        var mixed = System.Xml.Linq.XDocument.Parse(xml);
        mixed.Descendants("VOUCHER").First().SetAttributeValue("company_guid", Guid.NewGuid());
        Assert.Throws<InvalidDataException>(() => SyntheticFinancialCapture.Parse(mixed.ToString(), company));
        var missing = System.Xml.Linq.XDocument.Parse(xml);
        missing.Descendants("ALLOCATIONS").First().Remove();
        Assert.Throws<InvalidDataException>(() => SyntheticFinancialCapture.Parse(missing.ToString(), company));
        var handler = new FakeHandler();
        handler.Enqueue(HttpStatusCode.Created, $"{{\"sync_id\":\"{SyncId}\"}}");
        handler.Enqueue(HttpStatusCode.OK, "{}");
        handler.Enqueue(HttpStatusCode.OK, "{\"status\":\"COMPLETED\"}");
        var client = CreateClient(handler);
        var settings = Settings();
        settings.AuthToken = "test-financial-agent";
        settings.TallyCompanyIdentifier = company.ToString();
        Assert.True((await client.StartSyntheticFinancialCaptureAsync(settings, capture)).Success);
        using var start = JsonDocument.Parse(handler.LastRequestBody!);
        Assert.Equal(capture.History!.Vouchers.Length, start.RootElement.GetProperty("total_voucher_count").GetInt32());
        Assert.True(await client.UploadSyntheticFinancialCaptureAsync(settings, SyncId, capture));
        using var batch = JsonDocument.Parse(handler.LastRequestBody!);
        Assert.EndsWith("/vouchers/", handler.LastRequestUri);
        Assert.Equal(company, batch.RootElement.GetProperty("company_guid").GetGuid());
        Assert.Equal(capture.History.Bills.Length, batch.RootElement.GetProperty("bills").GetArrayLength());
        Assert.Equal(JsonValueKind.String, batch.RootElement.GetProperty("vouchers")[0].GetProperty("amount").ValueKind);
        Assert.True((await client.FinalizeSyntheticFinancialCaptureAsync(settings, SyncId)).Success);
        Assert.EndsWith("/finalize/", handler.LastRequestUri);
        Assert.Equal("Bearer test-financial-agent", handler.LastAuthorization);
        Assert.Equal(3, handler.Calls);
        if (output is not null)
            await File.WriteAllTextAsync(output, JsonSerializer.Serialize(new { start = start.RootElement, batch = batch.RootElement }));
    }

    [Fact]
    public async Task FinalizeRetriesTransient500ThenSucceeds()
    {
        var handler = new FakeHandler();
        handler.Enqueue(HttpStatusCode.InternalServerError, HtmlPage, "text/html");
        handler.Enqueue(HttpStatusCode.OK, "{\"status\":\"COMPLETED\"}");
        var client = CreateClient(handler);

        var result = await client.FinalizeAsync(Settings(), SyncId);

        Assert.True(result.Success, result.Message);
        Assert.Equal("COMPLETED", result.Status);
        Assert.Equal(2, handler.Calls);
    }

    [Fact]
    public async Task FinalizeHtmlErrorIsCappedAndNeverSurfaced()
    {
        var handler = new FakeHandler();
        for (var i = 0; i < TallyBackendClient.MaxSendAttempts; i++)
            handler.Enqueue(HttpStatusCode.InternalServerError, HtmlPage, "text/html");
        var client = CreateClient(handler);

        var result = await client.FinalizeAsync(Settings(), SyncId);

        Assert.False(result.Success);
        Assert.Equal(TallyBackendClient.MaxSendAttempts, handler.Calls);
        Assert.Equal(
            "Backend synchronization finalization failed (HTTP 500).",
            result.Message);
        Assert.DoesNotContain("<", result.Message);
        Assert.True(result.Message.Length <= BackendErrorReader.MaxMessageChars);
    }

    [Fact]
    public async Task StartSyncIsNeverRetried()
    {
        var handler = new FakeHandler();
        handler.Enqueue(HttpStatusCode.InternalServerError, HtmlPage, "text/html");
        var client = CreateClient(handler);

        var result = await client.StartSyncAsync(Settings(), DateTime.UtcNow, 1, 10);

        Assert.False(result.Success);
        Assert.Equal(1, handler.Calls);
        Assert.DoesNotContain("<", result.Message);
        Assert.Contains("HTTP 500", result.Message);
    }

    [Fact]
    public async Task LedgerUploadRetriesTransient500WithSamePayload()
    {
        var handler = new FakeHandler();
        handler.Enqueue(HttpStatusCode.InternalServerError, HtmlPage, "text/html");
        handler.Enqueue(HttpStatusCode.OK, "{\"duplicate\":true,\"received_batches\":1}");
        var client = CreateClient(handler);

        var result = await client.UploadLedgersAsync(Settings(), SyncId, 0, new List<Ledger>());

        Assert.True(result.Success, result.Message);
        Assert.True(result.Duplicate);
        Assert.Equal(2, handler.Calls);
    }

    [Fact]
    public async Task SyntheticFinancialPayloadRetainsExactEvidenceAndAgentAuthority()
    {
        var company = Guid.NewGuid();
        var ledger = Guid.NewGuid();
        var xml = $"""
            <STOCKFLOW_FINANCIAL_FIXTURE company_guid="{company}" type="OUTSTANDING" completeness="COMPLETE" as_of="{DateTimeOffset.UtcNow:O}">
              <ROW company_guid="{company}" ledger_guid="{ledger}" amount="-50.25" currency="USD" balance_type="CREDIT"
                   base_amount="-2000.00" base_currency="INR" />
            </STOCKFLOW_FINANCIAL_FIXTURE>
            """;
        var capture = SyntheticFinancialCapture.Parse(xml, company);
        Assert.Throws<InvalidDataException>(() => SyntheticFinancialCapture.Parse(xml, Guid.NewGuid()));
        Assert.Throws<InvalidDataException>(() => SyntheticFinancialCapture.Parse(xml.Replace(
            $"<ROW company_guid=\"{company}\"", $"<ROW company_guid=\"{Guid.NewGuid()}\""), company));
        Assert.Throws<InvalidDataException>(() => SyntheticFinancialCapture.Parse(xml.Replace("amount=\"-50.25\"", "amount=\"invalid\""), company));
        var handler = new FakeHandler();
        handler.Enqueue(HttpStatusCode.Created, $"{{\"sync_id\":\"{SyncId}\"}}");
        handler.Enqueue(HttpStatusCode.OK, "{}");
        var client = CreateClient(handler);
        var settings = Settings();
        settings.AuthToken = "synthetic-agent-token";
        settings.TallyCompanyIdentifier = company.ToString();
        Assert.True((await client.StartSyntheticFinancialCaptureAsync(settings, capture)).Success);
        using var start = JsonDocument.Parse(handler.LastRequestBody!);
        var manifest = start.RootElement.GetProperty("financial_capture");
        Assert.Equal(capture.EnvelopeSha256, manifest.GetProperty("envelope_sha256").GetString());
        Assert.Equal(company, manifest.GetProperty("company_guid").GetGuid());
        Assert.True(await client.UploadSyntheticFinancialCaptureAsync(settings, SyncId, capture));
        using var upload = JsonDocument.Parse(handler.LastRequestBody!);
        var row = upload.RootElement.GetProperty("rows")[0];
        Assert.Equal("-50.25", row.GetProperty("amount").GetString());
        Assert.Equal("-2000.00", row.GetProperty("base_amount").GetString());
        Assert.Equal("USD", row.GetProperty("currency").GetString());
        Assert.Equal("INR", row.GetProperty("base_currency").GetString());
        Assert.Equal("CREDIT", row.GetProperty("balance_type").GetString());
        Assert.Equal("Bearer synthetic-agent-token", handler.LastAuthorization);

        handler.Enqueue(HttpStatusCode.OK, "{}");
        await client.UploadLedgersAsync(settings, SyncId, 0, [new() {Name = "Synthetic master", ClosingBalance = 0m}]);
        using var master = JsonDocument.Parse(handler.LastRequestBody!);
        var masterRow = master.RootElement.GetProperty("ledgers")[0];
        Assert.False(masterRow.TryGetProperty("currency", out _));
        Assert.Equal(JsonValueKind.Null, masterRow.GetProperty("opening_balance").ValueKind);
        Assert.Equal("0", masterRow.GetProperty("closing_balance").GetString());
    }

    [Theory]
    [InlineData(null, "MISSING")]
    [InlineData("", "EMPTY")]
    [InlineData("NaN", "MALFORMED")]
    [InlineData("Infinity", "MALFORMED")]
    [InlineData("1.00x", "MALFORMED")]
    [InlineData("100 USD", "UNSUPPORTED")]
    [InlineData("1.001", "OUT_OF_RANGE")]
    [InlineData("10000000000000000", "OUT_OF_RANGE")]
    [InlineData("0.00", "VALID")]
    [InlineData("+75000.01", "VALID")]
    [InlineData("-9999999999999999.99", "VALID")]
    public void FinancialAmountsKeepSourceValueOrSpecificUnavailableStatus(string? token, string state)
    {
        var parsed = FinancialAmount.Parse(token);
        Assert.Equal(state, parsed.Status);
        if (state == "VALID")
            Assert.Equal(decimal.Parse(token!, System.Globalization.CultureInfo.InvariantCulture), parsed.Value);
        else
            Assert.Null(parsed.Value);
    }

    [Fact]
    public async Task StockMasterUploadCarriesHsnSourceAndRawTallyXml()
    {
        var handler = new FakeHandler();
        handler.Enqueue(HttpStatusCode.OK, "{\"received\":1}");
        var client = CreateClient(handler);
        var item = new StockMaster
        {
            ExternalId = "stock-guid",
            Name = "Juniour Shirt",
            Hsn = "",
            HsnSource = "NONE",
            Unit = "pcs",
            GstClassification = "Taxable",
            RawXml = "<STOCKITEM><GSTHSNCODE>Not Found</GSTHSNCODE></STOCKITEM>",
        };

        var result = await client.UploadStockMastersAsync(Settings(), SyncId, new[] { item });

        Assert.True(result.Success);
        Assert.Contains("\"hsn_source\":\"NONE\"", handler.LastRequestBody);
        Assert.Contains("GSTHSNCODE", handler.LastRequestBody);
        Assert.Contains("Juniour Shirt", handler.LastRequestBody);
    }

    [Fact]
    public async Task MasterExtrasUploadCarriesStockGroupHsn()
    {
        var handler = new FakeHandler();
        handler.Enqueue(HttpStatusCode.OK, "{\"stock_groups\":1,\"units\":0,\"voucher_types\":0}");
        var client = CreateClient(handler);
        var group = new StockGroup
        {
            ExternalId = "shirts-group",
            Name = "Shirts",
            Parent = "Primary",
            Hsn = "62052000",
        };

        var result = await client.UploadMasterExtrasAsync(
            Settings(), SyncId, new[] { group }, Array.Empty<UnitOfMeasure>(), Array.Empty<VoucherType>(), Array.Empty<GstRegistration>());

        Assert.True(result.Success);
        Assert.Contains("\"hsn\":\"62052000\"", handler.LastRequestBody);
    }

    [Fact]
    public async Task FinalizeAuthenticationRejectionIsNotRetried()
    {
        var handler = new FakeHandler();
        handler.Enqueue(HttpStatusCode.Unauthorized,
            "{\"detail\":\"Authentication credentials were not provided.\"}");
        var client = CreateClient(handler);

        var result = await client.FinalizeAsync(Settings(), SyncId);

        Assert.False(result.Success);
        Assert.Equal(1, handler.Calls);
        Assert.Contains("HTTP 401", result.Message);
        Assert.DoesNotContain("credentials were not provided", result.Message);
    }

    [Fact]
    public async Task ValidationErrorBodiesAreNotExposed()
    {
        var handler = new FakeHandler();
        handler.Enqueue(HttpStatusCode.BadRequest,
            "{\"detail\":\"Ledger count does not match the declared total (3 received, 5 expected).\"}");
        var client = CreateClient(handler);

        var result = await client.UploadLedgersAsync(Settings(), SyncId, 0, new List<Ledger>());

        Assert.False(result.Success);
        Assert.Equal(1, handler.Calls);
        Assert.Contains("HTTP 400", result.Message);
        Assert.DoesNotContain("declared total", result.Message);
    }

    [Fact]
    public async Task GroupUploadHtmlFailureThrowsReadableMessage()
    {
        var handler = new FakeHandler();
        for (var i = 0; i < TallyBackendClient.MaxSendAttempts; i++)
            handler.Enqueue(HttpStatusCode.InternalServerError, HtmlPage, "text/html");
        var client = CreateClient(handler);

        var ex = await Assert.ThrowsAsync<InvalidOperationException>(() =>
            client.UploadGroupsAsync(Settings(), SyncId, new List<LedgerGroup>()));

        Assert.DoesNotContain("<", ex.Message);
        Assert.Contains("HTTP 500", ex.Message);
        Assert.Contains("group upload", ex.Message);
        Assert.Equal(TallyBackendClient.MaxSendAttempts, handler.Calls);
    }

    [Fact]
    public async Task ClaimSyncRequestSendsCompanyIdentifier()
    {
        var handler = new FakeHandler();
        handler.Enqueue(HttpStatusCode.OK, "{\"request\":null}");
        var client = CreateClient(handler);

        var result = await client.ClaimSyncRequestAsync(Settings());

        Assert.False(result.Found);
        Assert.Contains("tally_company_identifier=Tally-A", handler.LastRequestUri);
    }

    [Fact]
    public async Task ClaimInvoiceJobSendsCompanyIdentifier()
    {
        var handler = new FakeHandler();
        handler.Enqueue(HttpStatusCode.OK, "{\"job\":null}");
        var client = CreateClient(handler);

        var result = await client.ClaimInvoiceJobAsync(Settings());

        Assert.False(result.Found);
        Assert.Contains("tally_company_identifier=Tally-A", handler.LastRequestUri);
    }

    [Fact]
    public async Task ClaimLedgerJobParsesFullOutboundSnapshot()
    {
        var handler = new FakeHandler();
        handler.Enqueue(HttpStatusCode.OK, """
            {"job":{"id":9,"outbound_writes_enabled":false,"operation":"CREATE","customer_name":"Acme",
              "ledger_snapshot":{"name":"Acme","group":"Sundry Debtors","gstin":"27AAPFU0939F1Z5",
              "address":"1 Market Road","state":"Maharashtra","country":"IN","pincode":"400001",
              "pan":"AAPFU0939F","gst_registration_type":"Compositionable","existing_identifier":""}}}
            """);

        var result = await CreateClient(handler).ClaimLedgerJobAsync(Settings());

        Assert.True(result.Found);
        var ledger = Assert.IsType<OutboundLedger>(result.Ledger);
        Assert.Equal("Maharashtra", ledger.State);
        Assert.Equal("IN", ledger.Country);
        Assert.Equal("400001", ledger.Pincode);
        Assert.Equal("AAPFU0939F", ledger.Pan);
        Assert.Equal("Compositionable", ledger.GstRegistrationType);
        Assert.False(ledger.Overwrite);
    }

    [Fact]
    public async Task InvoiceJobsUseRegisteredAgentWhenBothCredentialsAreConfigured()
    {
        var handler = new FakeHandler();
        handler.Enqueue(HttpStatusCode.OK, "{\"job\":null}");
        handler.Enqueue(HttpStatusCode.OK, "{\"business\":{\"name\":\"Test\"}}");
        handler.Enqueue(HttpStatusCode.OK, "{\"status\":\"NEEDS_REVIEW\"}");
        var client = CreateClient(handler);
        var settings = Settings();
        settings.AuthToken = "sfat_agenttoken";

        await client.ClaimInvoiceJobAsync(settings);
        Assert.Equal("Bearer sfat_agenttoken", handler.LastAuthorization);
        Assert.Null(handler.LastApiKey);

        await client.GetContextAsync(settings);
        Assert.Null(handler.LastAuthorization);
        Assert.Equal("sfk_testkey", handler.LastApiKey);

        await client.ReportInvoiceJobAsync(settings, 1, "NEEDS_REVIEW");
        Assert.Equal("Bearer sfat_agenttoken", handler.LastAuthorization);
        Assert.Null(handler.LastApiKey);
        Assert.Equal("application/json", handler.LastContentType);
        using var report = System.Text.Json.JsonDocument.Parse(handler.LastRequestBody!);
        Assert.Equal("NEEDS_REVIEW", report.RootElement.GetProperty("status").GetString());
        Assert.Equal("Tally-A", report.RootElement.GetProperty("tally_company_identifier").GetString());
    }

    [Fact]
    public async Task ReportSyncRequestSendsCompanyIdentifier()
    {
        var handler = new FakeHandler();
        handler.Enqueue(HttpStatusCode.OK, "{\"status\":\"COMPLETED\"}");
        var client = CreateClient(handler);

        var result = await client.ReportSyncRequestAsync(Settings(), 1, true);

        Assert.True(result);
        Assert.Contains("tally_company_identifier", handler.LastRequestBody);
        Assert.Contains("Tally-A", handler.LastRequestBody);
    }

    [Fact]
    public async Task ReportInvoiceJobSendsCompanyIdentifier()
    {
        var handler = new FakeHandler();
        handler.Enqueue(HttpStatusCode.OK, "{\"status\":\"FAILED\"}");
        var client = CreateClient(handler);

        var result = await client.ReportInvoiceJobAsync(Settings(), 1, "FAILED", "bad mapping");

        Assert.True(result);
        Assert.Contains("tally_company_identifier", handler.LastRequestBody);
        Assert.Contains("Tally-A", handler.LastRequestBody);
    }

    [Fact]
    public async Task RejectedInvoiceReportCannotSilentlyAppearSuccessful()
    {
        var handler = new FakeHandler();
        handler.Enqueue(HttpStatusCode.BadRequest, "{\"status\":\"Invalid invoice job status.\"}");
        var error = await Assert.ThrowsAsync<InvalidOperationException>(() =>
            CreateClient(handler).ReportInvoiceJobAsync(Settings(), 1, "NEEDS_REVIEW"));
        Assert.Contains("HTTP 400", error.Message);
        Assert.DoesNotContain("Invalid invoice job status", error.Message);
    }

    [Fact]
    public async Task ClaimInvoiceJobParsesGroupedLinesAndPlaceOfSupply()
    {
        var handler = new FakeHandler();
        handler.Enqueue(HttpStatusCode.OK, """
            {"job":{"id":7,"outbound_writes_enabled":false,"invoice_snapshot":{
              "invoice_number":"INV-1","invoice_date":"2026-11-05","customer_name":"Acme",
              "ledger_name":"Acme Ltd","external_reference":"stockflow-invoice-1",
              "customer_gstin":"27ABCDE1234F1Z5","place_of_supply":"Maharashtra","total":"8250.00",
              "accounting_config":{"voucher_type":"Sales","sales_ledger":"Sales A/c","voucher_mode":"INVENTORY","unit":"NOS"},
              "grouped_lines":[{"rate":"330.00","quantity_pieces":25,"amount":"8250.00",
                "verified_tally_stock_identity":"Shirts","unit":"NOS","hsn":"6105"}]}}}
            """);
        var client = CreateClient(handler);

        var result = await client.ClaimInvoiceJobAsync(Settings());

        Assert.True(result.Found);
        Assert.NotNull(result.Invoice);
        Assert.Equal("Maharashtra", result.Invoice.PlaceOfSupply);
        Assert.Equal("Sales A/c", result.Invoice.SalesLedger);
        var line = Assert.Single(result.Invoice.Lines);
        Assert.Equal("Sales A/c", line.SalesLedger);
        Assert.Equal("Shirts", line.StockItemName);
        Assert.Equal(330m, line.Rate);
        Assert.Equal(25m, line.QuantityPieces);
    }

    [Fact]
    public async Task NonTransientServerErrorsAreNotRetried()
    {
        var handler = new FakeHandler();
        handler.Enqueue(HttpStatusCode.BadRequest, "{\"detail\":\"Bad request.\"}");
        var client = CreateClient(handler);

        var result = await client.FinalizeAsync(Settings(), SyncId);

        Assert.False(result.Success);
        Assert.Equal(1, handler.Calls);
        Assert.Contains("HTTP 400", result.Message);
    }
}
