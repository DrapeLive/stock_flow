namespace StockFlowTallyAgent.Core.Interfaces;

using StockFlowTallyAgent.Core.Models;

public interface ITallySyncClient
{
    Task<SyncRegistrationResult> RegisterAsync(ConnectionSettings settings, CancellationToken ct = default);
    Task<SyncStartResult> StartSyncAsync(ConnectionSettings settings, DateTime sourceSnapshotAt, int expectedBatches, int totalLedgerCount, CancellationToken ct = default);
    Task<SyncStartResult> StartSyncWithVouchersAsync(ConnectionSettings settings, DateTime sourceSnapshotAt, int expectedBatches, int totalLedgerCount, int expectedVoucherBatches, int totalVoucherCount, CancellationToken ct = default);
    Task UploadGroupsAsync(ConnectionSettings settings, Guid syncId, IReadOnlyList<LedgerGroup> groups, CancellationToken ct = default);
    Task<UploadBatchResult> UploadLedgersAsync(ConnectionSettings settings, Guid syncId, int batchIndex, IReadOnlyList<Ledger> ledgers, CancellationToken ct = default);
    Task<UploadBatchResult> UploadStockMastersAsync(ConnectionSettings settings, Guid syncId, IReadOnlyList<StockMaster> stockMasters, CancellationToken ct = default);
    Task<UploadBatchResult> UploadVouchersAsync(ConnectionSettings settings, Guid syncId, int batchIndex, IReadOnlyList<Voucher> vouchers, CancellationToken ct = default);
    Task<UploadBatchResult> UploadMasterExtrasAsync(
        ConnectionSettings settings,
        Guid syncId,
        IReadOnlyList<StockGroup> stockGroups,
        IReadOnlyList<UnitOfMeasure> units,
        IReadOnlyList<VoucherType> voucherTypes,
        IReadOnlyList<GstRegistration> gstRegistrations,
        CancellationToken ct = default);
    Task<SyncRunResult> FinalizeAsync(ConnectionSettings settings, Guid syncId, CancellationToken ct = default);
    Task FailAsync(ConnectionSettings settings, Guid syncId, string error, CancellationToken ct = default);
    Task<SyncRequestResult> ClaimSyncRequestAsync(ConnectionSettings settings, CancellationToken ct = default);
    Task<bool> ReportSyncRequestAsync(ConnectionSettings settings, long requestId, bool success, string? error = null, CancellationToken ct = default);
}

public interface ITallyInvoiceSyncClient
{
    Task<InvoiceSyncJobResult> ClaimInvoiceJobAsync(ConnectionSettings settings, CancellationToken ct = default);
    Task<bool> ReportInvoiceJobAsync(
        ConnectionSettings settings,
        long jobId,
        string status,
        string? error = null,
        string? voucherIdentifier = null,
        string? tallyVoucherNumber = null,
        string? tallyVoucherDate = null,
        object? reconciliationDetails = null,
        CancellationToken ct = default,
        bool? isOptional = null,
        string? voucherState = null);
}

public interface ITallyLedgerSyncClient
{
    Task<LedgerSyncJobResult> ClaimLedgerJobAsync(ConnectionSettings settings, CancellationToken ct = default);
    Task<bool> ReportLedgerJobAsync(
        ConnectionSettings settings,
        long jobId,
        string status,
        string? error = null,
        string? ledgerIdentifier = null,
        CancellationToken ct = default);
}

public class LedgerSyncJobResult
{
    public bool Found { get; set; }
    public long JobId { get; set; }
    public long BrandId { get; set; }
    public long ConnectionId { get; set; }
    public long? WorkspaceRevision { get; set; }
    public string SnapshotDigest { get; set; } = string.Empty;
    public int ClaimAttempt { get; set; }
    public bool WritesEnabled { get; set; }
    public string Operation { get; set; } = string.Empty;
    public string CustomerName { get; set; } = string.Empty;
    public string Message { get; set; } = string.Empty;
    public OutboundLedger? Ledger { get; set; }
    public string JobType { get; set; } = "STANDARD";
    public bool TestImportEnabled { get; set; }
    public bool TestCompanyVerified { get; set; }
}

public class SyncRequestResult
{
    public bool Found { get; set; }
    public long RequestId { get; set; }
    public string? Lease { get; set; }
    public string Status { get; set; } = string.Empty;
    public string Message { get; set; } = string.Empty;
}

public class InvoiceSyncJobResult
{
    public bool ReconciliationOnly { get; set; }
    public bool Found { get; set; }
    public long JobId { get; set; }
    public int ClaimAttempt { get; set; }
    public bool WritesEnabled { get; set; }
    public string InvoiceNumber { get; set; } = string.Empty;
    public string LedgerName { get; set; } = string.Empty;
    public string Message { get; set; } = string.Empty;
    public OutboundInvoice? Invoice { get; set; }
    public string JobType { get; set; } = "STANDARD";
    public bool TestImportEnabled { get; set; }
    public bool TestCompanyVerified { get; set; }
    public bool OptionalVoucherEnabled { get; set; }
    public string SyncIntent { get; set; } = "REGULAR";
    public string VoucherState { get; set; } = "UNKNOWN";
    public string TallyVoucherIdentifier { get; set; } = string.Empty;
}

public class SyncRegistrationResult
{
    public bool Success { get; set; }
    public string Token { get; set; } = string.Empty;
    public string AgentIdentifier { get; set; } = string.Empty;
    public string Message { get; set; } = string.Empty;
}

public class SyncStartResult
{
    public bool Success { get; set; }
    public Guid SyncId { get; set; }
    public string Status { get; set; } = string.Empty;
    public string Message { get; set; } = string.Empty;
}

public class UploadBatchResult
{
    public bool Success { get; set; }
    public int Received { get; set; }
    public bool Duplicate { get; set; }
    public string Message { get; set; } = string.Empty;
}

public class SyncRunResult
{
    public bool Success { get; set; }
    public string Status { get; set; } = string.Empty;
    public string Message { get; set; } = string.Empty;
}
