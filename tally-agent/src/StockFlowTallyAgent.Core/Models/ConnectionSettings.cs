using System.Text.Json.Serialization;

namespace StockFlowTallyAgent.Core.Models;
public sealed record CustomerRefreshRuntime(string DataDirectory, string ProviderVersion,
    string? ExecutableSha256 = null, string? CompatibilityEvidence = null);
public sealed record TallySuccessorRuntime(
    [property: JsonPropertyName("epoch")] Guid Epoch,
    [property: JsonPropertyName("endpoint")] string Endpoint,
    [property: JsonPropertyName("data_directory")] string DataDirectory,
    [property: JsonPropertyName("provider_version")] string ProviderVersion,
    [property: JsonPropertyName("starting_from")] DateOnly StartingFrom,
    [property: JsonPropertyName("books_from")] DateOnly BooksFrom);

public class ConnectionSettings
{
    public const int MinimumAutoSyncIntervalMinutes = 5;
    public const int MaximumAutoSyncIntervalMinutes = 7 * 24 * 60;

    public string? Dsn { get; set; }
    public string? ConnectionString { get; set; }
    public string? TallyXmlUrl { get; set; }
    public string? InitialCompanyDirectory { get; set; }
    public string? CompanyName { get; set; }
    public DateTime? LastTestedAt { get; set; }
    public string BackendUrl { get; set; } = "";
    public string? TallyCompanyIdentifier { get; set; }
    public string? PairedCompanyIdentifier { get; set; }
    public TallySuccessorRuntime? SuccessorRuntime { get; set; }
    public bool PreparationOnly { get; set; }
    public string? AgentIdentifier { get; set; }
    public string? AuthToken { get; set; }
    public string? FleetInstallation { get; set; }
    public string? FleetSecret { get; set; }
    public string? ApiKey { get; set; }
    public string? BusinessName { get; set; }
    public string? AdministratorEmail { get; set; }
    public bool SignedOut { get; set; }
    public string? MachineName { get; set; }
    public string? AppVersion { get; set; }
    public bool AutoSyncEnabled { get; set; }
    public bool LedgerClaimsPaused { get; set; }
    public bool InvoiceClaimsPaused { get; set; }
    public int AutoSyncIntervalMinutes { get; set; } = 30;
    public DateTime? LastSyncAt { get; set; }
    // Request-scoped metadata. Never persisted with the connector settings.
    [JsonIgnore] public int ClaimAttempt { get; private set; }
    [JsonIgnore] public long? SyncRequestId { get; private set; }
    [JsonIgnore] public string? WorkLease { get; private set; }
    [JsonIgnore] public string? CommercialWorkspace { get; private set; }
    [JsonIgnore] public bool ManagedFleet { get; set; }
    [JsonIgnore] public bool OperationalCompany { get; set; } = true;
    [JsonIgnore] public bool ApprovedXmlMaster { get; set; }
    [JsonIgnore] public string? MasterProfile { get; set; }
    [JsonIgnore] public string? RegisteredCompanyName { get; set; }
    [JsonIgnore] public CustomerRefreshRuntime? QueuedCustomerRefresh { get; set; }
    [JsonIgnore] public CustomerRefreshRuntime? ManualDesktopRefresh { get; set; }
    [JsonIgnore] public bool ScheduledMasterRefreshDue { get; set; }
    [JsonIgnore] public bool InstalledOptionalSales { get; set; }
    [JsonIgnore] public bool InstalledOptionalRequested { get; set; }
    [JsonIgnore] public bool InstalledOptionalUpdateRequired { get; set; }
    [JsonIgnore] public bool InstalledOptionalObservationRequested { get; set; }
    [JsonIgnore] public bool InterruptedOptionalObservation { get; set; }
    [JsonIgnore] public bool InvoiceSetupCheckRequested { get; set; }
    [JsonIgnore] public bool InvoiceSetupCheckWaiting { get; set; }
    [JsonIgnore] public string? FleetPause { get; set; }
    [JsonIgnore] public string? ProviderWindow { get; set; }
    [JsonIgnore] public IReadOnlyDictionary<string, int?> PollIntervals { get; private set; }
        = new Dictionary<string, int?>();
    [JsonIgnore] public string? LedgerSnapshotDigest { get; private set; }
    [JsonIgnore] public int? LedgerReceiptMasterId { get; private set; }

    public ConnectionSettings ForLedgerReport(int attempt, string snapshotDigest, int? verifiedMasterId)
    {
        var copy = (ConnectionSettings)MemberwiseClone();
        copy.ClaimAttempt = attempt;
        copy.LedgerSnapshotDigest = snapshotDigest;
        copy.LedgerReceiptMasterId = verifiedMasterId;
        return copy;
    }

    public ConnectionSettings WithCommercialWorkspace(string key, IReadOnlyDictionary<string, int?>? pollIntervals = null)
    {
        var copy = (ConnectionSettings)MemberwiseClone();
        copy.CommercialWorkspace = key;
        if (pollIntervals is not null) copy.PollIntervals = pollIntervals;
        return copy;
    }

    public ConnectionSettings WithClaimAttempt(int attempt)
    {
        if (attempt <= 0) return this;
        var copy = (ConnectionSettings)MemberwiseClone();
        copy.ClaimAttempt = attempt;
        return copy;
    }

    public ConnectionSettings ForSyncRequest(long requestId, string? lease = null)
    {
        var copy = (ConnectionSettings)MemberwiseClone();
        copy.SyncRequestId = requestId;
        copy.WorkLease = lease;
        return copy;
    }
}
