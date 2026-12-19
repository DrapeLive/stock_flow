using System.Diagnostics;
using System.Globalization;
using System.Net.Http;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Xml;
using System.Xml.Linq;
using StockFlowTallyAgent.Core.Interfaces;
using StockFlowTallyAgent.Core.Models;
using StockFlowTallyAgent.Infrastructure.Data;
using StockFlowTallyAgent.Infrastructure.Http;

namespace StockFlowTallyAgent.Infrastructure.Sync;

internal interface IOptionalInvoiceBackend
{
    Task<OptionalInvoiceClaim?> ClaimAsync(ConnectionSettings settings, Guid installationId, CancellationToken ct);
    Task<bool> RecheckAsync(ConnectionSettings settings, OptionalInvoiceScope scope, CancellationToken ct);
    Task<bool> ReportAsync(ConnectionSettings settings, JsonElement report, CancellationToken ct);
}

internal interface IOptionalInvoiceRehearsalBackend : IOptionalInvoiceBackend, ITallyInvoiceSyncClient;

internal sealed record OptionalInvoiceScope(long JobId, long InvoiceId, long ShipmentId, long BrandId, long DatasetId,
    long ConnectionId, long WorkspaceRevision, string Workspace, string ConnectorId, string InstallationId,
    string CompanyGuid, string ApprovalSha256, int ClaimAttempt, string ClaimExpiresAt, string Operation,
    [property: System.Text.Json.Serialization.JsonIgnore(Condition = System.Text.Json.Serialization.JsonIgnoreCondition.WhenWritingNull)]
    string? ProviderWindow = null);

internal sealed record OptionalInvoiceClaim(OptionalInvoiceScope Scope, string ApprovedPayload);

public sealed partial class TallyInvoiceSyncService
{
    internal static readonly JsonSerializerOptions RehearsalJson =
        new() { PropertyNamingPolicy = JsonNamingPolicy.SnakeCaseLower };

    private readonly IOptionalInvoiceRehearsalBackend? _rehearsal;
    private readonly Func<string, CancellationToken, Task<XDocument>>? _mockedExchange;
    private readonly Action<LedgerStage>? _rehearsalCheckpoint;
    private readonly string? _rehearsalWorkspace;

    internal TallyInvoiceSyncService(IOptionalInvoiceRehearsalBackend mockedBackend, SqliteSettingsRepository settings,
        IFileLogger logger, string workspace, Func<string, CancellationToken, Task<XDocument>> mockedExchange,
        Action<LedgerStage>? checkpoint = null) : this(mockedBackend, settings, logger)
    {
        _rehearsal = mockedBackend;
        _mockedExchange = mockedExchange;
        _rehearsalWorkspace = workspace;
        _rehearsalCheckpoint = checkpoint;
    }

    private async Task<bool> ProcessRehearsalAsync(CancellationToken ct)
        => await ProcessOptionalAsync((await _settings.GetAsync(ct)).WithCommercialWorkspace(_rehearsalWorkspace!),
            _rehearsal!, ct);

    private async Task<bool> ProcessOptionalAsync(ConnectionSettings settings, IOptionalInvoiceBackend backend,
        CancellationToken ct, InstalledOptionalInvoiceBackend? installed = null)
    {
        var journal = (SqliteSettingsRepository)_settings;
        using var worker = journal.TryEnterLedgerWorker();
        if (worker is null) return false;
        var scopeKey = SqliteSettingsRepository.InvoiceScope(settings);
        var pending = journal.OpenLedgerAttempt(scopeKey);
        if (pending?.Stage == LedgerStage.Review) return false;
        if (pending is not null)
        {
            await ReportOptionalAsync(journal, settings, pending, backend, ct);
            return true;
        }
        if (settings.InvoiceClaimsPaused) return false;

        var installation = journal.GetAccountingInstallation();
        var claim = await backend.ClaimAsync(settings, installation, ct);
        if (claim is null) return false;
        var scope = claim.Scope;
        var company = ValidateRehearsalScope(claim, settings, installation, "OPTIONAL_SALES");
        var attempt = journal.StartAccountingAttempt(new LedgerAttempt(scopeKey, installation, scope.Workspace,
            scope.BrandId, scope.ConnectionId, scope.WorkspaceRevision, scope.JobId, scope.ClaimAttempt, scope.ApprovalSha256,
            InvoiceScopeJson: JsonSerializer.Serialize(scope, RehearsalJson)));
        if (attempt is null) return false;
        _rehearsalCheckpoint?.Invoke(LedgerStage.Claimed);

        void RequireLease()
        {
            if (!DateTimeOffset.TryParse(scope.ClaimExpiresAt, CultureInfo.InvariantCulture, DateTimeStyles.None,
                out var expires) || expires <= DateTimeOffset.UtcNow)
                throw new InvalidOperationException("The original invoice lease expired.");
        }

        try
        {
            RequireLease();
            using var payload = JsonDocument.Parse(claim.ApprovedPayload);
            var approved = payload.RootElement;
            var invoice = ApprovedRehearsalInvoice(approved, scope, settings);
            var xmlStarted = Stopwatch.GetTimestamp();
            var xml = _voucherBuilder.BuildOptionalCreate(invoice, invoice.TallyCompanyName);
            if (approved.TryGetProperty("wire_sha256", out var expectedWire))
            {
                var wire = System.Security.Cryptography.SHA256.HashData(System.Text.Encoding.UTF8.GetBytes(xml));
                if (!string.Equals(Convert.ToHexString(wire), expectedWire.GetString(), StringComparison.OrdinalIgnoreCase))
                    throw new InvalidOperationException("The generated Tally XML differs from the exact execution approval.");
            }
            if (installed is not null)
                _logger.Info($"Optional Sales job {scope.JobId} XML generation and digest: {Stopwatch.GetElapsedTime(xmlStarted).TotalMilliseconds:F1} ms.");
            using var http = installed is null ? null : XmlTallyDataSource.LocalOptionalInvoiceClient(installed.Endpoint!, () => xml);
            var source = http is null ? null : new XmlTallyDataSource(http) { QualificationLog = _logger };
            var accountingImpact = XmlTallyDataSource.UsesVerifiedAccountingProfile(approved, installed is not null);
            var reuseSetup = source is not null && (accountingImpact || invoice.TallyOptionalStockVerified
                && approved.GetProperty("grouped_lines").EnumerateArray().All(line =>
                    line.GetProperty("verified_tally_stock_identity").GetString() ==
                    approved.GetProperty("stock_allocation").GetProperty("stock_identity").GetString()));
            TallyRuntimeDirectory.Listener? listener = null;
            var phases = Stopwatch.StartNew();
            void RecordPhase(string name)
            {
                if (installed is not null)
                    _logger.Info($"Optional Sales job {scope.JobId} {name}: {phases.ElapsedMilliseconds} ms (reused setup: {reuseSetup}).");
                phases.Restart();
            }
            var exchange = source is null ? _mockedExchange! : (request, token) =>
                source.ExchangeInstalledOptionalAsync(installed!.Endpoint!, installed.Directory!, installed.Version!,
                    invoice.TallyCompanyName, company, request, token, bracketedListener: listener);
            if (reuseSetup)
            {
                var endpoint = new Uri(installed!.Endpoint!);
                listener = TallyRuntimeDirectory.ReadListener(endpoint);
                if (listener.Version != installed.Version) throw new InvalidOperationException("The enrolled Tally release changed.");
                TallyRuntimeDirectory.Verify(endpoint, installed.Directory!, listener);
                await source!.RequireInstalledOptionalCompanyAsync(installed.Endpoint!, invoice.TallyCompanyName, company, ct,
                    installed.Directory!);
            }
            await XmlTallyDataSource.CheckOptionalInvoicePreflightAsync(invoice, approved, company, exchange, ct, installed is not null,
                reuseSetup: reuseSetup);
            var stockBefore = (XmlTallyDataSource.UsesVerifiedGstProfile(approved, installed is not null) || accountingImpact)
                ? await XmlTallyDataSource.ReadOptionalImpactAsync(invoice, approved, company, exchange, ct, checkItemSettings: reuseSetup)
                : null;
            RecordPhase("preflight");
            attempt = MoveInvoice(journal, attempt, attempt with {
                Stage = LedgerStage.Preflight, InvoiceStockBefore = stockBefore,
            });
            RequireLease();
            if (!await backend.RecheckAsync(settings, scope, ct))
                throw new InvalidOperationException("The original invoice claim is no longer authorized.");
            RecordPhase("claim recheck");
            ct.ThrowIfCancellationRequested();
            RequireLease();
            attempt = MoveInvoice(journal, attempt, attempt with { Stage = LedgerStage.PossibleSend, MayHaveSent = true });
            var receipt = await XmlTallyDataSource.RehearseOptionalImportAsync(invoice, xml, company, exchange, ct, installed is not null);
            RecordPhase("import and receipt");
            attempt = MoveInvoice(journal, attempt, attempt with {
                Stage = LedgerStage.Receipt, MasterId = receipt.MasterId,
                InvoiceReceiptJson = JsonSerializer.Serialize(receipt, RehearsalJson),
            });
            var readback = await XmlTallyDataSource.ReadRehearsedOptionalInvoiceAsync(invoice, approved,
                xml, company, receipt.MasterId, exchange, ct, installed is not null,
                verifyIdentitiesWithImpact: reuseSetup || accountingImpact);
            if (stockBefore is not null && stockBefore !=
                await XmlTallyDataSource.ReadOptionalImpactAsync(invoice, approved, company, exchange, ct))
                throw new InvalidOperationException("The Optional invoice changed stock or posted balances. Check the original voucher.");
            if (reuseSetup)
            {
                await source!.RequireExactCompanyAsync(installed!.Endpoint!, invoice.TallyCompanyName, company, ct);
                TallyRuntimeDirectory.Verify(new Uri(installed!.Endpoint!), installed.Directory!, listener!);
            }
            RecordPhase("readback and impact check");
            var report = JsonSerializer.Serialize(new { scope, status = "OPTIONAL_PENDING", receipt, readback,
                impact_sha256 = ImpactDigest(approved, stockBefore) }, RehearsalJson);
            attempt = MoveInvoice(journal, attempt, attempt with {
                Stage = LedgerStage.Verified, LedgerGuid = readback.VoucherGuid, InvoiceReportJson = report,
            });
        }
        catch (OptionalInvoiceCompanyUnavailableException) when (installed is not null && attempt.Stage == LedgerStage.Claimed)
        {
            var report = JsonSerializer.Serialize(new { scope, status = "NEEDS_REVIEW", company_unavailable = true }, RehearsalJson);
            attempt = MoveInvoice(journal, attempt, attempt with {
                Stage = LedgerStage.ReportPending, ReportStatus = "NEEDS_REVIEW", InvoiceReportJson = report,
            });
        }
        catch (OptionalBillReferenceRequiredException error) when (installed is not null && attempt.Stage == LedgerStage.Claimed)
        {
            var report = JsonSerializer.Serialize(new { scope, status = "NEEDS_REVIEW", party_bill_wise = error.Proof }, RehearsalJson);
            attempt = MoveInvoice(journal, attempt, attempt with {
                Stage = LedgerStage.ReportPending, ReportStatus = "NEEDS_REVIEW", InvoiceReportJson = report,
            });
        }
        catch (OperationCanceledException) when (!ct.IsCancellationRequested)
        {
            // A transport timeout leaves the last persisted stage intact for recovery.
        }
        catch (Exception error) when (error is InvalidOperationException or FormatException or HttpRequestException
            or XmlException or JsonException or KeyNotFoundException or InvalidDataException or UnauthorizedAccessException
            or FileNotFoundException or DirectoryNotFoundException or System.ComponentModel.Win32Exception)
        {
            // Review is durable even when the provider could not identify what it did.
            if (installed is not null)
                _logger.Info($"Optional Sales job {scope.JobId} held at {attempt.Stage} ({error.GetType().Name}).");
        }
        var acknowledging = installed is not null && attempt.Stage == LedgerStage.Verified;
        var reportStarted = Stopwatch.GetTimestamp();
        await ReportOptionalAsync(journal, settings, attempt, backend, ct);
        if (acknowledging)
            _logger.Info($"Optional Sales job {scope.JobId} acknowledgment and journal commit: {Stopwatch.GetElapsedTime(reportStarted).TotalMilliseconds:F1} ms.");
        return true;
    }

    internal async Task<JsonElement> ObserveOptionalInvoiceAsync(JsonElement ticket, CancellationToken ct = default)
    {
        if (_mockedExchange is null || _settings is not SqliteSettingsRepository journal)
            throw new InvalidOperationException("Invoice observation requires the isolated mocked exchange.");
        var settings = (await journal.GetAsync(ct)).WithCommercialWorkspace(_rehearsalWorkspace!);
        var claim = ticket.Deserialize<OptionalInvoiceClaim>(RehearsalJson)
            ?? throw new InvalidOperationException("The observation is missing its scoped approval.");
        var recovery = claim.Scope.Operation == "RECOVER_OPTIONAL_SALES";
        var company = ValidateRehearsalScope(claim, settings, journal.GetAccountingInstallation(),
            recovery ? "RECOVER_OPTIONAL_SALES" : "OBSERVE_OPTIONAL_SALES");
        var scope = ticket.GetProperty("scope");
        var started = DateTimeOffset.UtcNow;
        var voucherId = scope.GetProperty("voucher_guid").GetGuid();
        var masterId = scope.GetProperty("master_id").GetInt32();
        if (scope.GetProperty("observation_id").GetGuid() == Guid.Empty || voucherId == Guid.Empty || masterId <= 0
            || started < scope.GetProperty("issued_at").GetDateTimeOffset() || started >= scope.GetProperty("expires_at").GetDateTimeOffset())
            throw new InvalidOperationException("The read-only observation window is invalid or expired.");
        using var payload = JsonDocument.Parse(claim.ApprovedPayload);
        var invoice = ApprovedRehearsalInvoice(payload.RootElement, claim.Scope, settings);
        if (recovery && (scope.GetProperty("recovery_id").GetGuid() == Guid.Empty
            || !XmlTallyDataSource.IsApprovedInvoiceReference(invoice.ExternalReference, claim.Scope.InvoiceId)))
            throw new InvalidOperationException("Recovery requires the exact original voucher reference and issued scope.");
        var expected = _voucherBuilder.BuildOptionalCreate(invoice, invoice.TallyCompanyName);
        var capture = await XmlTallyDataSource.ObserveRehearsedInvoiceAsync(invoice, payload.RootElement,
            expected, company, voucherId, masterId, _mockedExchange, ct, recovery: recovery);
        return JsonSerializer.SerializeToElement(new { scope, observed_at = DateTimeOffset.UtcNow, capture }, RehearsalJson);
    }

    private static Guid ValidateRehearsalScope(OptionalInvoiceClaim claim, ConnectionSettings settings, Guid installation, string operation)
    {
        var scope = claim.Scope;
        var digest = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(claim.ApprovedPayload))).ToLowerInvariant();
        if (scope.Operation != operation || scope.ProviderWindow != settings.ProviderWindow || scope.ClaimAttempt != 1 || scope.JobId <= 0 ||
            scope.InvoiceId <= 0 || scope.ShipmentId <= 0 || scope.BrandId <= 0 || scope.DatasetId <= 0 ||
            scope.ConnectionId <= 0 || scope.WorkspaceRevision <= 0 || scope.ApprovalSha256 != digest ||
            scope.Workspace != $"{scope.BrandId}:dataset:{scope.DatasetId}@{scope.WorkspaceRevision}" ||
            scope.Workspace != settings.CommercialWorkspace || !Guid.TryParse(scope.InstallationId, out var boundInstallation)
            || boundInstallation != installation || !Guid.TryParse(scope.ConnectorId, out var connector)
            || connector == Guid.Empty || !Guid.TryParse(settings.AgentIdentifier, out var enrolled) || connector != enrolled
            || !Guid.TryParse(scope.CompanyGuid, out var company) || company == Guid.Empty
            || !Guid.TryParse(settings.TallyCompanyIdentifier, out var selected) || company != selected)
            throw new InvalidOperationException("The operation does not match the immutable approval and local workspace.");
        return company;
    }

    internal static OutboundInvoice ApprovedRehearsalInvoice(JsonElement approved, OptionalInvoiceScope scope, ConnectionSettings settings)
    {
        if (approved.GetProperty("operation").GetString() != "OPTIONAL_SALES"
            || approved.GetProperty("sync_intent").GetString() != "OPTIONAL"
            || approved.GetProperty("company_id").GetInt64() != scope.BrandId
            || approved.GetProperty("dataset_id").GetInt64() != scope.DatasetId
            || approved.GetProperty("connection_id").GetInt64() != scope.ConnectionId
            || approved.GetProperty("workspace_revision").GetInt64() != scope.WorkspaceRevision
            || approved.GetProperty("invoice_id").GetInt64() != scope.InvoiceId
            || approved.GetProperty("dispatch_order_id").GetInt64() != scope.ShipmentId
            || approved.GetProperty("tally_company_guid").GetString() != scope.CompanyGuid)
            throw new InvalidOperationException("The approved invoice is outside the original scope.");
        var wrapper = JsonSerializer.SerializeToElement(new { invoice_snapshot = approved, sync_intent = "OPTIONAL" });
        var invoice = TallyBackendClient.ParseOutboundInvoice(wrapper)
            ?? throw new InvalidOperationException("The approved invoice is missing.");
        decimal Money(string field) => decimal.Parse(approved.GetProperty(field).GetString()!, CultureInfo.InvariantCulture);
        if (Money("discount") != 0 || Money("subtotal") != invoice.Lines.Sum(line => line.Amount)
            || Money("tax") != invoice.TaxAllocations.Sum(tax => tax.Amount))
            throw new InvalidOperationException("The approved accounting amounts cannot be represented exactly.");
        if (string.IsNullOrWhiteSpace(settings.CompanyName) || invoice.TallyCompanyName != settings.CompanyName
            || invoice.TallyCompanyIdentifier != settings.TallyCompanyIdentifier)
            throw new InvalidOperationException("The configured company differs from the immutable approval.");
        if (invoice.RoundOff is not null)
            XmlTallyDataSource.ApprovedRoundOffIdentity(invoice, approved, Guid.Parse(scope.CompanyGuid));
        if (XmlTallyDataSource.UsesVerifiedAccountingProfile(approved, native: scope.ProviderWindow is { Length: > 0 })
            && (!approved.TryGetProperty("execution_setup_check", out var accountingSetup) || !accountingSetup.TryGetInt64(out var accountingCheck) || accountingCheck <= 0
                || !approved.TryGetProperty("operation_profile", out var accountingProfile) || !accountingProfile.TryGetInt64(out var operationCheck)
                || operationCheck != accountingCheck || approved.GetProperty("expected_stock_effect").GetString() != "NONE"))
            throw new InvalidOperationException("The approved Accounting Invoice does not prove a stock-neutral execution profile.");
        if (invoice.InvoiceRepresentation == "INVENTORY")
        {
            var authorization = approved.GetProperty("approval_facts").GetProperty("stock_effect_authorization");
            invoice.TallyStockDeductionAllowed = authorization.ValueKind == JsonValueKind.Object &&
                authorization.TryGetProperty("risk_acknowledged", out var risk) && risk.ValueKind == JsonValueKind.True &&
                authorization.TryGetProperty("id", out var legacyId) && legacyId.TryGetInt64(out var legacyCheck) && legacyCheck > 0;
            invoice.TallyOptionalStockVerified = scope.ProviderWindow is { Length: > 0 }
                && approved.TryGetProperty("execution_setup_check", out var setup) && setup.TryGetInt64(out var check) && check > 0
                && approved.TryGetProperty("operation_profile", out var profile) && profile.TryGetInt64(out var profileCheck) && profileCheck == check
                && approved.TryGetProperty("expected_stock_effect", out var effect) && effect.GetString() == "NONE"
                && authorization.ValueKind == JsonValueKind.Object
                && authorization.TryGetProperty("authority", out var source) && source.GetString() == "OPTIONAL_LIVE_SETUP"
                && authorization.TryGetProperty("id", out var liveId) && liveId.TryGetInt64(out var liveCheck) && liveCheck == check
                && approved.TryGetProperty("stock_allocation", out var allocation) && allocation.ValueKind == JsonValueKind.Object
                && XmlTallyDataSource.UsesVerifiedGstProfile(approved, native: true);
        }
        return invoice;
    }

    private LedgerAttempt MoveInvoice(SqliteSettingsRepository journal, LedgerAttempt current, LedgerAttempt next)
    {
        var persisted = journal.MoveLedgerAttempt(current, next);
        _rehearsalCheckpoint?.Invoke(persisted.Stage);
        return persisted;
    }

    private async Task ReportOptionalAsync(SqliteSettingsRepository journal, ConnectionSettings settings,
        LedgerAttempt attempt, IOptionalInvoiceBackend backend, CancellationToken ct)
    {
        if (attempt.Stage != LedgerStage.ReportPending)
        {
            var verified = attempt.Stage == LedgerStage.Verified;
            var scope = JsonSerializer.Deserialize<OptionalInvoiceScope>(attempt.InvoiceScopeJson!, RehearsalJson);
            attempt = MoveInvoice(journal, attempt, attempt with {
                Stage = LedgerStage.ReportPending, ReportStatus = verified ? "OPTIONAL_PENDING" : "NEEDS_REVIEW",
                InvoiceReportJson = attempt.InvoiceReportJson ??
                    JsonSerializer.Serialize(new { scope, status = "NEEDS_REVIEW" }, RehearsalJson),
            });
        }
        using var report = JsonDocument.Parse(attempt.InvoiceReportJson!);
        if (!await backend.ReportAsync(settings.WithClaimAttempt(attempt.Attempt), report.RootElement, ct)) return;
        MoveInvoice(journal, attempt, attempt with {
            BackendAcknowledged = true,
            Stage = attempt.MayHaveSent && attempt.ReportStatus != "OPTIONAL_PENDING" ? LedgerStage.Review : LedgerStage.Acknowledged,
        });
    }
}
