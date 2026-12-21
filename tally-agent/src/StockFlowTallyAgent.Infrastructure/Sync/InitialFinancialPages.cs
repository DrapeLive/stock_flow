using System.Globalization;
using System.Text;
using System.Text.Json;
using StockFlowTallyAgent.Core.Models;
using StockFlowTallyAgent.Infrastructure.Data;
using StockFlowTallyAgent.Infrastructure.Http;

namespace StockFlowTallyAgent.Infrastructure.Sync;

internal sealed class InitialFinancialPages(SqliteSettingsRepository store, ConnectionSettings settings)
{
    private const int BatchBytes = 512 * 1024;
    private const int JournalPageRows = 100;
    private int _uploadPageRows = JournalPageRows;
    private readonly List<string> _vouchers = [];
    private readonly List<string> _ledgers = [];
    private readonly List<JsonElement> _balancePage = [];
    private ReviewedLedgerBalance[]? _previousBalancePage;
    private string _companyScope = "";
    private string _scope = "";
    private string _voucherScope = "";
    private string? _previousLegacyScope;
    private int _balanceCount;
    private int _bookCount;

    internal void Bind(LiveFinancialBasis basis, string census, string companyProof, string typesProof)
    {
        _uploadPageRows = Math.Clamp(basis.InitialPageRows, 1, 250);
        _companyScope = MasterCaptureSync.Hash(JsonSerializer.SerializeToElement(new
        {
            settings.BackendUrl, settings.FleetInstallation, settings.CommercialWorkspace, basis.Company, basis.Epoch
        }));
        _scope = LegacyScope(basis.To);
        _previousLegacyScope = basis.To > basis.From ? LegacyScope(basis.To.AddDays(-1)) : null;
        _voucherScope = $"{_companyScope}:{MasterCaptureSync.Hash(JsonSerializer.SerializeToElement(new
        {
            basis.From, basis.Currency, basis.Ledgers, census, companyProof, typesProof, version = 2
        }))}";
        if (basis.DeltaPaged)
        {
            // A continuation can only reuse pages against the exact committed movement baseline.
            _voucherScope = $"{_companyScope}:{MasterCaptureSync.Hash(JsonSerializer.SerializeToElement(new
            {
                basis.Publication, basis.From, basis.Currency, basis.Ledgers, census, companyProof, typesProof, version = 3
            }))}";
            _scope = $"{_voucherScope}:{basis.To:yyyyMMdd}";
            _previousLegacyScope = null;
        }

        string LegacyScope(DateOnly cutoff) => $"{_companyScope}:{MasterCaptureSync.Hash(JsonSerializer.SerializeToElement(new
        {
            basis.From, To = cutoff, basis.Currency, basis.Ledgers, census, companyProof, typesProof, version = 1
        }))}";
    }

    // The caller rechecks any Optional vouchers omitted from the live Day Book before using the page.
    internal IReadOnlyList<JsonElement>? RestoreDay(DateTime day, string? bookDigest)
    {
        if (bookDigest is null)
            return null;
        return RestoreDay(_voucherScope, day, bookDigest)
            ?? RestoreDay(_scope, day, bookDigest)
            ?? (_previousLegacyScope is { } previous ? RestoreDay(previous, day, bookDigest) : null);
    }

    private IReadOnlyList<JsonElement>? RestoreDay(string scope, DateTime day, string bookDigest)
    {
        var key = DayKey(scope, day, bookDigest);
        var receipt = store.ReadInitialFinancePage<DayReceipt>($"{key}:receipt");
        if (receipt is null)
            return null;
        var rows = new List<JsonElement>();
        for (var index = 0; index < receipt.Pages; index++)
        {
            var pageKey = $"{key}:{index}";
            var page = store.ReadInitialFinancePage<JsonElement[]>(pageKey);
            if (page is null)
                return null;
            rows.AddRange(page);
        }
        if (scope != _voucherScope)
        {
            SaveDay(day, bookDigest, rows);
            return rows;
        }
        for (var index = 0; index < receipt.Pages; index++)
            _vouchers.Add($"{key}:{index}");
        _bookCount += rows.Count;
        return rows;
    }

    internal void SaveDay(DateTime day, string bookDigest, IReadOnlyList<JsonElement> rows)
    {
        var key = DayKey(_voucherScope, day, bookDigest);
        var index = 0;
        foreach (var page in PackUploadPages(rows, JournalPageRows))
        {
            var pageKey = $"{key}:{index++}";
            store.WriteInitialFinancePage(pageKey, page);
            _vouchers.Add(pageKey);
        }
        store.WriteInitialFinancePage($"{key}:receipt", new DayReceipt(index));
        _bookCount += rows.Count;
    }

    internal void AddBalance(ReviewedLedgerBalance balance)
    {
        _balancePage.Add(JsonSerializer.SerializeToElement(balance));
        _balanceCount++;
        if (_balancePage.Count == JournalPageRows)
            FlushBalances();
    }

    internal ReviewedLedgerBalance? PreviousBalance(string ledger)
    {
        var offset = _balancePage.Count;
        if (offset == 0)
            _previousBalancePage = store.ReadInitialFinancePage<ReviewedLedgerBalance[]>($"{_scope}:balances:{_ledgers.Count}");
        return _previousBalancePage is { } page && offset < page.Length && page[offset].ledger_guid == ledger
            ? page[offset] : null;
    }

    internal void SavePendingBalances()
    {
        // An interruption early in a retry can occur inside a page already read further on a prior run.
        if (_balancePage.Count > (_previousBalancePage?.Length ?? 0))
            store.WriteInitialFinancePage($"{_scope}:balances:{_ledgers.Count}", _balancePage);
    }

    internal void Finish(int expectedVouchers, int expectedLedgers)
    {
        FlushBalances();
        if (_bookCount != expectedVouchers || _balanceCount != expectedLedgers)
            throw new InvalidDataException("The financial journal is missing verified voucher or balance observations.");
    }

    internal IEnumerable<JsonElement[]> Vouchers() => PackUploadPages(Read(_vouchers).SelectMany(page => page), _uploadPageRows);
    internal IEnumerable<JsonElement[]> Ledgers() => PackUploadPages(Read(_ledgers).SelectMany(page => page), _uploadPageRows);
    internal int VoucherCount => _bookCount;
    internal int LedgerCount => _balanceCount;
    internal void Complete() => store.ClearInitialFinancePages(_companyScope);

    internal static IEnumerable<JsonElement[]> PackUploadPages(IEnumerable<JsonElement> rows, int maxRows)
    {
        var chunk = new List<JsonElement>(maxRows);
        var bytes = 0;
        foreach (var row in rows)
        {
            var rowBytes = Encoding.UTF8.GetByteCount(row.GetRawText()) + 1;
            if (rowBytes > BatchBytes)
                throw new InvalidDataException("A financial record exceeds the first import's upload limit.");
            if (chunk.Count == maxRows || bytes + rowBytes > BatchBytes)
            {
                yield return chunk.ToArray();
                chunk.Clear();
                bytes = 0;
            }
            chunk.Add(row);
            bytes += rowBytes;
        }
        if (chunk.Count > 0)
            yield return chunk.ToArray();
    }

    private static string DayKey(string scope, DateTime day, string digest) => $"{scope}:{day.ToString("yyyyMMdd", CultureInfo.InvariantCulture)}:{digest}";

    private void FlushBalances()
    {
        if (_balancePage.Count == 0)
            return;
        var key = $"{_scope}:balances:{_ledgers.Count}";
        store.WriteInitialFinancePage(key, _balancePage);
        _ledgers.Add(key);
        _balancePage.Clear();
    }

    private IEnumerable<JsonElement[]> Read(IEnumerable<string> keys)
    {
        foreach (var key in keys)
            yield return store.ReadInitialFinancePage<JsonElement[]>(key)
                ?? throw new InvalidDataException("A verified first-import upload page is unavailable.");
    }

    private sealed record DayReceipt(int Pages);
}
