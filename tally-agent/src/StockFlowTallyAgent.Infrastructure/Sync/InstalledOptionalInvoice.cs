using System.Text.Json;
using StockFlowTallyAgent.Core.Models;
using StockFlowTallyAgent.Infrastructure.Data;
using StockFlowTallyAgent.Infrastructure.Http;

namespace StockFlowTallyAgent.Infrastructure.Sync;

public sealed partial class TallyInvoiceSyncService
{
    public async Task<string> SendApprovedOptionalAsync(CancellationToken ct = default, bool recoverHeld = false)
    {
        if (_client is not TallyBackendClient backend || _settings is not SqliteSettingsRepository journal)
            throw new InvalidOperationException("An enrolled XL Apparals connector is required.");
        var settings = await backend.PinWorkspaceAsync(await journal.GetAsync(ct), ct);
        if (!settings.ManagedFleet || !settings.InstalledOptionalSales || !Guid.TryParse(settings.FleetInstallation, out _)
            || string.IsNullOrEmpty(settings.FleetSecret) || settings.CommercialWorkspace is null)
            return "XL Apparals has no approved Optional Sales execution for this workspace.";

        var installed = new InstalledOptionalInvoiceBackend(backend);
        var fleet = new FleetWorker(backend, journal);
        var pending = journal.OpenLedgerAttempt(SqliteSettingsRepository.InvoiceScope(settings));
        if (pending is not null)
        {
            if (pending.Stage == LedgerStage.Review && recoverHeld && pending.InvoiceReceiptJson is not null)
                return await fleet.RunAsync(settings, scoped => RecoverInstalledReadbackAsync(scoped, backend, journal, pending, ct),
                    ct: ct) ?? installed.StatusMessage;
            using var worker = journal.TryEnterFleetWorker();
            if (worker is null) return "Another connector operation is running.";
            settings.ProviderWindow = JsonSerializer.Deserialize<OptionalInvoiceScope>(pending.InvoiceScopeJson!, RehearsalJson)?.ProviderWindow;
            if (settings.ProviderWindow is null || pending.Stage == LedgerStage.Review)
                return "An invoice outcome is held for review. Check the original voucher in Tally.";
            await ProcessOptionalAsync(settings, installed, ct, installed);
            if (!XmlTallyDataSource.IsProviderHeld(TallySyncService.ResolveXmlUrl(settings)))
                await fleet.CloseAsync(settings, ct);
            return installed.StatusMessage;
        }

        if (settings.InvoiceClaimsPaused) return "New invoice work is paused on this connector.";
        var state = await backend.FleetAsync(settings, new { action = "status" }, ct);
        if (state.TryGetProperty("unstarted_optional_window", out var unstarted))
        {
            using var worker = journal.TryEnterFleetWorker();
            if (worker is null) return "Another connector operation is running.";
            if (XmlTallyDataSource.IsProviderHeld(TallySyncService.ResolveXmlUrl(settings)))
                return XmlTallyDataSource.ProviderHeldMessage;
            settings.ProviderWindow = unstarted.GetGuid().ToString("D");
            await ProcessOptionalAsync(settings, installed, ct, installed);
            if (!XmlTallyDataSource.IsProviderHeld(TallySyncService.ResolveXmlUrl(settings)))
                await fleet.CloseAsync(settings, ct);
            return installed.StatusMessage;
        }
        return await fleet.RunAsync(settings, async scoped =>
        {
            await ProcessOptionalAsync(scoped, installed, ct, installed);
            return installed.StatusMessage;
        }, ct: ct) ?? installed.StatusMessage;
    }

    private async Task<string?> RecoverInstalledReadbackAsync(ConnectionSettings settings, TallyBackendClient backend,
        SqliteSettingsRepository journal, LedgerAttempt pending, CancellationToken ct)
    {
        using var worker = journal.TryEnterLedgerWorker();
        if (worker is null) return "Another connector operation is running.";
        var original = JsonSerializer.Deserialize<OptionalInvoiceScope>(pending.InvoiceScopeJson!, RehearsalJson)!;
        var receipt = JsonSerializer.Deserialize<OptionalInvoiceReceipt>(pending.InvoiceReceiptJson!, RehearsalJson)!;
        var endpoint = TallySyncService.ResolveXmlUrl(settings);
        try
        {
            var result = await backend.FleetAsync(settings, new { action = "recover_optional_readback", job = pending.JobId }, ct);
            var recovered = result.GetProperty("claim");
            if (recovered.GetProperty("scope").Deserialize<OptionalInvoiceScope>(RehearsalJson) != original
                || receipt.MasterId != pending.MasterId || receipt.CompanyGuid != original.CompanyGuid)
                throw new InvalidOperationException("Readback does not match the original receipt and claim.");

            OptionalInvoiceReadback readback;
            if (recovered.TryGetProperty("readback", out var acknowledged))
            {
                if (recovered.GetProperty("receipt").Deserialize<OptionalInvoiceReceipt>(RehearsalJson) != receipt)
                    throw new InvalidOperationException("The recovered readback refers to another receipt.");
                readback = acknowledged.Deserialize<OptionalInvoiceReadback>(RehearsalJson)!;
            }
            else
            {
                var claim = recovered.Deserialize<OptionalInvoiceClaim>(RehearsalJson)!;
                var originalSettings = settings.WithCommercialWorkspace(settings.CommercialWorkspace!);
                originalSettings.ProviderWindow = original.ProviderWindow;
                var company = ValidateRehearsalScope(claim, originalSettings, journal.GetAccountingInstallation(), "OPTIONAL_SALES");
                using var payload = JsonDocument.Parse(claim.ApprovedPayload);
                var approved = payload.RootElement;
                var invoice = ApprovedRehearsalInvoice(approved, original, originalSettings);
                var xml = _voucherBuilder.BuildOptionalCreate(invoice, invoice.TallyCompanyName);
                var installed = new InstalledOptionalInvoiceBackend(backend);
                installed.PinTransport(settings, result);
                endpoint = installed.Endpoint!;
                using var http = XmlTallyDataSource.LocalReadOnlyClient(endpoint);
                var source = new XmlTallyDataSource(http) { QualificationLog = _logger };
                Task<System.Xml.Linq.XDocument> Exchange(string request, CancellationToken token) =>
                    source.ExchangeInstalledOptionalAsync(endpoint, installed.Directory!, installed.Version!,
                        invoice.TallyCompanyName, company, request, token);
                readback = await XmlTallyDataSource.ReadRehearsedOptionalInvoiceAsync(invoice, approved,
                    xml, company, receipt.MasterId, Exchange, ct, native: true);
                var proof = JsonSerializer.SerializeToElement(new { scope = original, status = "OPTIONAL_PENDING", receipt, readback }, RehearsalJson);
                var reported = await backend.FleetAsync(settings, new { action = "recover_optional_readback", job = pending.JobId, proof }, ct);
                if (reported.GetProperty("status").GetString() != "OPTIONAL_PENDING")
                    throw new InvalidOperationException("XL Apparals did not acknowledge the recovered readback.");
            }
            if (readback.MasterId != receipt.MasterId || readback.CompanyGuid != receipt.CompanyGuid || !readback.Optional)
                throw new InvalidOperationException("The recovered voucher differs from the original receipt.");
            MoveInvoice(journal, pending, pending with { Stage = LedgerStage.Acknowledged,
                LedgerGuid = readback.VoucherGuid, ReportStatus = "OPTIONAL_PENDING", BackendAcknowledged = true });
            return "Existing Optional Sales invoice verified in Tally.";
        }
        catch (Exception error) when (!ct.IsCancellationRequested && !XmlTallyDataSource.IsProviderHeld(endpoint)
            && error is InvalidOperationException or HttpRequestException or IOException or JsonException or FormatException or KeyNotFoundException)
        {
            _logger.Info($"Optional Sales job {pending.JobId} readback held ({error.GetType().Name}).");
            return "The original Optional invoice is still held for review.";
        }
    }

    private sealed class InstalledOptionalInvoiceBackend(TallyBackendClient backend) : IOptionalInvoiceBackend
    {
        public string? Endpoint { get; private set; }
        public string? Directory { get; private set; }
        public string? Version { get; private set; }
        public string StatusMessage { get; private set; } = "No approved Optional Sales invoice is ready to send.";

        public async Task<OptionalInvoiceClaim?> ClaimAsync(ConnectionSettings settings, Guid installationId, CancellationToken ct)
        {
            var result = await backend.FleetAsync(settings, new { action = "claim_optional_invoice" }, ct);
            var claim = result.GetProperty("claim");
            if (claim.ValueKind == JsonValueKind.Null) return null;
            PinTransport(settings, result);
            return claim.Deserialize<OptionalInvoiceClaim>(RehearsalJson);
        }

        public void PinTransport(ConnectionSettings settings, JsonElement result)
        {
            var local = TallySyncService.ResolveXmlUrl(settings);
            if (!Uri.TryCreate(result.GetProperty("endpoint").GetString(), UriKind.Absolute, out var endpoint)
                || endpoint is not { Scheme: "http", Host: "127.0.0.1" or "[::1]", UserInfo: "", AbsolutePath: "/", Query: "", Fragment: "" }
                || !Uri.TryCreate(local, UriKind.Absolute, out var configured) || !configured.IsLoopback || configured.Port != endpoint.Port)
                throw new InvalidOperationException("The approved local XML endpoint differs from the enrolled provider.");
            Endpoint = endpoint.AbsoluteUri;
            Directory = result.GetProperty("data_directory").GetString();
            Version = result.GetProperty("provider_version").GetString();
        }

        public async Task<bool> RecheckAsync(ConnectionSettings settings, OptionalInvoiceScope scope, CancellationToken ct)
        {
            var result = await backend.FleetAsync(settings, new { action = "recheck_optional_invoice",
                proof = JsonSerializer.SerializeToElement(scope, RehearsalJson) }, ct);
            return result.GetProperty("authorized").GetBoolean();
        }

        public async Task<bool> ReportAsync(ConnectionSettings settings, JsonElement report, CancellationToken ct)
        {
            var result = await backend.FleetAsync(settings, new { action = "report_optional_invoice", proof = report }, ct);
            var status = result.GetProperty("status").GetString();
            if (status != report.GetProperty("status").GetString())
                throw new InvalidOperationException("XL Apparals did not acknowledge the exact invoice outcome.");
            StatusMessage = status == "OPTIONAL_PENDING" ? "Optional Sales invoice verified in Tally."
                : "Invoice held for review. Check the original outcome in Tally before sending more work.";
            return true;
        }
    }
}
