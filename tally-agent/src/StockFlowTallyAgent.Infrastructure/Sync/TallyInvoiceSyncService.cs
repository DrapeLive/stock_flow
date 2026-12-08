using StockFlowTallyAgent.Core.Interfaces;
using StockFlowTallyAgent.Core.Models;
using StockFlowTallyAgent.Infrastructure.Data;
using StockFlowTallyAgent.Infrastructure.Http;

namespace StockFlowTallyAgent.Infrastructure.Sync;

/// <summary>
/// Processes the outbound queue without sharing inbound voucher-import code.
/// The backend is the source of truth for whether writes are authorized.
/// </summary>
public sealed partial class TallyInvoiceSyncService
{
    private readonly ITallyInvoiceSyncClient _client;
    private readonly ISettingsRepository _settings;
    private readonly IFileLogger _logger;
    private readonly TallySalesVoucherXmlBuilder _voucherBuilder;
    private readonly XmlTallyDataSource? _tally;

    public TallyInvoiceSyncService(
        ITallyInvoiceSyncClient client,
        ISettingsRepository settings,
        IFileLogger logger,
        TallySalesVoucherXmlBuilder? voucherBuilder = null,
        XmlTallyDataSource? tally = null)
    {
        _client = client;
        _settings = settings;
        _logger = logger;
        _voucherBuilder = voucherBuilder ?? new TallySalesVoucherXmlBuilder();
        _tally = tally;
    }

    public async Task<bool> ProcessNextAsync(CancellationToken ct = default, ConnectionSettings? pinnedSettings = null)
    {
        if (_rehearsal is not null)
            return await ProcessRehearsalAsync(ct);
        return await ProcessReadbackAsync(ct, pinnedSettings);
    }

    /// <summary>
    /// Builds and validates the Sales-voucher XML for a claimable invoice without importing it into Tally.
    /// Returns the generated XML when validation passes; throws on structural errors.
    /// </summary>
    public async Task<string> DryRunAsync(InvoiceSyncJobResult job, CancellationToken ct = default)
    {
        var settings = await _settings.GetAsync(ct);
        if (job.Invoice is null)
            throw new InvalidOperationException("The backend did not provide an immutable invoice payload.");

        string xml;
        try
        {
            var companyName = string.IsNullOrWhiteSpace(job.Invoice.TallyCompanyName)
                ? settings.CompanyName ?? settings.TallyCompanyIdentifier ?? ""
                : job.Invoice.TallyCompanyName;
            xml = _voucherBuilder.Build(job.Invoice, companyName);
        }
        catch (Exception ex) when (ex is InvalidOperationException or FormatException)
        {
            throw new InvalidOperationException($"XML validation failed: {ex.Message}");
        }
        _logger.Info($"Invoice job {job.JobId}: dry-run XML validated.");
        return xml;
    }

    private async Task<bool> ProcessReadbackAsync(CancellationToken ct, ConnectionSettings? pinnedSettings)
    {
        var settings = pinnedSettings ?? await _settings.GetAsync(ct);
        if (_client is TallyBackendClient backend)
            settings = await backend.PinWorkspaceAsync(settings, ct);
        if (settings.InvoiceClaimsPaused || (_settings is SqliteSettingsRepository sqlite &&
            settings.CommercialWorkspace is not null && sqlite.OpenLedgerAttempt(SqliteSettingsRepository.InvoiceScope(settings)) is not null))
            return false;
        var job = await _client.ClaimInvoiceJobAsync(settings, ct);
        if (!job.Found)
            return false;
        settings = settings.WithClaimAttempt(job.ClaimAttempt);

        if (job.Invoice is null)
        {
            await _client.ReportInvoiceJobAsync(settings, job.JobId, "NEEDS_REVIEW",
                "The backend did not provide an immutable invoice payload.", ct: ct);
            return true;
        }

        if (!job.ReconciliationOnly)
        {
            await _client.ReportInvoiceJobAsync(settings, job.JobId, "VALIDATION_ONLY",
                "Sales writes are held during Phase 0.", ct: ct);
            return true;
        }

        if (job.JobType == "TEST_IMPORT")
        {
            if (!job.TestImportEnabled || !job.TestCompanyVerified)
            {
                await _client.ReportInvoiceJobAsync(
                    settings,
                    job.JobId,
                    "NEEDS_REVIEW",
                    "Test import authorization or verified company identity is missing.",
                    ct: ct);
                return true;
            }
        }
        var optionalIntent = string.Equals(job.SyncIntent, "OPTIONAL", StringComparison.OrdinalIgnoreCase);
        if (optionalIntent && (job.JobType != "TEST_IMPORT" || !job.OptionalVoucherEnabled || !job.TestCompanyVerified))
        {
            await _client.ReportInvoiceJobAsync(
                settings, job.JobId, "NEEDS_REVIEW",
                "Optional voucher writes require the separately enabled local test-company authorization.", ct: ct);
            return true;
        }
        if (!optionalIntent && !string.Equals(job.SyncIntent, "REGULAR", StringComparison.OrdinalIgnoreCase))
        {
            await _client.ReportInvoiceJobAsync(
                settings, job.JobId, "NEEDS_REVIEW", "Unknown invoice synchronization intent.", ct: ct);
            return true;
        }

        var companyName = string.IsNullOrWhiteSpace(job.Invoice.TallyCompanyName)
            ? settings.CompanyName ?? settings.TallyCompanyIdentifier ?? ""
            : job.Invoice.TallyCompanyName;
        if (!string.IsNullOrWhiteSpace(job.Invoice.TallyCompanyIdentifier)
            && !string.Equals(job.Invoice.TallyCompanyIdentifier, settings.TallyCompanyIdentifier, StringComparison.OrdinalIgnoreCase))
        {
            await _client.ReportInvoiceJobAsync(settings, job.JobId, "FAILED",
                "The approved Tally company differs from the connector settings.", ct: ct);
            return true;
        }
        try
        {
            _ = _voucherBuilder.Build(job.Invoice, companyName);
        }
        catch (Exception ex) when (ex is InvalidOperationException or FormatException)
        {
            await _client.ReportInvoiceJobAsync(
                settings, job.JobId, "FAILED", "Invoice XML validation failed.", ct: ct);
            return true;
        }

        var url = TallySyncService.ResolveXmlUrl(settings);
        if (_tally is null || string.IsNullOrWhiteSpace(url))
        {
            const string message = "Tally XML URL is not configured for voucher read-back.";
            _logger.Info($"Invoice job {job.JobId}: {message}");
            await _client.ReportInvoiceJobAsync(
                settings, job.JobId, "NEEDS_REVIEW", message, ct: ct);
            return true;
        }

        try
        {
            var readBack = await _tally.FindVerifiedInvoiceAsync(url, job.Invoice, companyName, ct);
            if (readBack is null)
            {
                throw new InvalidOperationException("No matching Tally voucher was found. Review the original outcome before further action.");
            }

            if (readBack.IsOptional is null)
            {
                await _client.ReportInvoiceJobAsync(
                    settings, job.JobId, "NEEDS_REVIEW",
                    "Tally read-back did not report whether this voucher is Optional.",
                    voucherIdentifier: readBack.Identifier,
                    tallyVoucherNumber: readBack.VoucherNumber,
                    tallyVoucherDate: readBack.VoucherDate,
                    isOptional: null,
                    voucherState: "UNKNOWN",
                    ct: ct);
                return true;
            }

            if (job.ReconciliationOnly && optionalIntent && readBack.IsOptional.Value
                && string.Equals(job.VoucherState, "OPTIONAL_PENDING", StringComparison.OrdinalIgnoreCase))
            {
                await _client.ReportInvoiceJobAsync(
                    settings, job.JobId, "OPTIONAL_PENDING",
                    "Tally still reports this voucher as Optional; manual finalization is pending.",
                    voucherIdentifier: readBack.Identifier,
                    tallyVoucherNumber: readBack.VoucherNumber,
                    tallyVoucherDate: readBack.VoucherDate,
                    reconciliationDetails: new { source = "TALLY_READBACK", optional = true },
                    isOptional: true,
                    voucherState: "OPTIONAL_PENDING",
                    ct: ct);
                return true;
            }

            if (optionalIntent && job.ReconciliationOnly
                && !string.Equals(job.VoucherState, "OPTIONAL_PENDING", StringComparison.OrdinalIgnoreCase))
            {
                await _client.ReportInvoiceJobAsync(
                    settings, job.JobId, "NEEDS_REVIEW",
                    "Optional-voucher reconciliation lacks a verified OPTIONAL_PENDING state.",
                    voucherIdentifier: readBack.Identifier,
                    isOptional: readBack.IsOptional,
                    voucherState: "UNKNOWN",
                    ct: ct);
                return true;
            }

            if (!optionalIntent && readBack.IsOptional.Value)
            {
                await _client.ReportInvoiceJobAsync(
                    settings, job.JobId, "NEEDS_REVIEW",
                    "Tally read-back reports this voucher as Optional, so it cannot be marked regularly synchronized.",
                    voucherIdentifier: readBack.Identifier,
                    tallyVoucherNumber: readBack.VoucherNumber,
                    tallyVoucherDate: readBack.VoucherDate,
                    isOptional: readBack.IsOptional,
                    voucherState: readBack.IsOptional.Value ? "OPTIONAL_PENDING" : "UNKNOWN",
                    ct: ct);
                return true;
            }

            if (job.ReconciliationOnly && optionalIntent
                && (!string.IsNullOrWhiteSpace(job.TallyVoucherIdentifier)
                    && !string.Equals(job.TallyVoucherIdentifier, readBack.Identifier, StringComparison.Ordinal)))
            {
                await _client.ReportInvoiceJobAsync(
                    settings, job.JobId, "NEEDS_REVIEW",
                    "Finalized read-back returned a different voucher identity.",
                    voucherIdentifier: readBack.Identifier,
                    isOptional: false,
                    voucherState: "UNKNOWN",
                    ct: ct);
                return true;
            }

            var reconciliationDetails = new
            {
                external_reference = job.Invoice.ExternalReference,
                stockflow_invoice_number = job.Invoice.InvoiceNumber,
                source = "TALLY_READBACK",
                is_optional = readBack.IsOptional,
            };
            if (string.IsNullOrWhiteSpace(readBack.VoucherNumber))
            {
                const string message = "Tally voucher was read back without a Tally-assigned invoice number; automatic voucher numbering or manual reconciliation is required.";
                await _client.ReportInvoiceJobAsync(
                    settings,
                    job.JobId,
                    "NEEDS_REVIEW",
                    message,
                    voucherIdentifier: readBack.Identifier,
                    reconciliationDetails: reconciliationDetails,
                    isOptional: false,
                    voucherState: "UNKNOWN",
                    ct: ct);
                return true;
            }
            _logger.Info($"Invoice job {job.JobId}: Tally read-back verified.");
            await _client.ReportInvoiceJobAsync(
                settings,
                job.JobId,
                "SYNCED",
                voucherIdentifier: readBack.Identifier,
                tallyVoucherNumber: readBack.VoucherNumber,
                tallyVoucherDate: readBack.VoucherDate,
                reconciliationDetails: reconciliationDetails,
                isOptional: false,
                voucherState: "REGULAR_VERIFIED",
                ct: ct);
        }
        catch (OperationCanceledException) when (ct.IsCancellationRequested)
        {
            throw;
        }
        catch (OperationCanceledException)
        {
            await _client.ReportInvoiceJobAsync(settings, job.JobId, "NEEDS_REVIEW",
                "Tally request timed out; import outcome is unknown. Reestablish company health and reconcile the stable reference before any new import.", ct: ct);
        }
        catch (Exception ex)
        {
            _logger.Error($"Invoice job {job.JobId}: Tally operation failed", ex);
            await _client.ReportInvoiceJobAsync(
                settings, job.JobId, "NEEDS_REVIEW", "Tally read-back could not be verified.", ct: ct);
        }
        return true;
    }
}
