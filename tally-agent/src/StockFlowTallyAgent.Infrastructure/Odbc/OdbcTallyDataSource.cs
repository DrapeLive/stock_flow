namespace StockFlowTallyAgent.Infrastructure.Odbc;
using System.Data.Odbc;
using Microsoft.Extensions.Logging;
using StockFlowTallyAgent.Core.Interfaces;
using StockFlowTallyAgent.Core.Models;

public class OdbcTallyDataSource : ITallyDataSource
{
    private readonly ILogger<OdbcTallyDataSource> _logger;
    public OdbcTallyDataSource(ILogger<OdbcTallyDataSource> logger)
    {
        _logger = logger;
    }

    private string BuildConnection(string dsnOrConnectionString)
    {
        if (string.IsNullOrWhiteSpace(dsnOrConnectionString))
            throw new ArgumentException("Connection required", nameof(dsnOrConnectionString));
        var s = dsnOrConnectionString.Trim();
        if (s.StartsWith("Driver=", StringComparison.OrdinalIgnoreCase) || s.StartsWith("DSN=", StringComparison.OrdinalIgnoreCase))
            return s;
        return "DSN=" + s + ";";
    }

    public async Task<bool> TestConnectionAsync(string dsnOrConnectionString, CancellationToken ct = default)
    {
        try
        {
            using var conn = new OdbcConnection(BuildConnection(dsnOrConnectionString));
            await conn.OpenAsync(ct);

            var queries = new[]
            {
                "SELECT $Name FROM Company",
                "SELECT $Name FROM ODBCTables"
            };

            foreach (var query in queries)
            {
                try
                {
                    using var cmd = conn.CreateCommand();
                    cmd.CommandText = query;
                    using var rdr = await cmd.ExecuteReaderAsync(ct);
                    // Query executed successfully (even if 0 rows) — consider it a success
                    return true;
                }
                catch
                {
                    // Try next query
                }
            }

            // All queries threw exceptions — connection is truly unavailable
            return false;
        }
        catch (Exception ex)
        {
            _logger.LogError(ex, "Tally ODBC test connection failed");
            throw;
        }
    }

    public virtual async Task<CompanyInfo?> GetCompanyAsync(string dsnOrConnectionString, CancellationToken ct = default)
    {
        try
        {
            using var conn = new OdbcConnection(BuildConnection(dsnOrConnectionString));
            await conn.OpenAsync(ct);
            using var cmd = conn.CreateCommand();
            cmd.CommandText = "SELECT $Name, $Address, $PhoneNumber, $Email, $GSTIN FROM Company";
            using var rdr = await cmd.ExecuteReaderAsync(ct);
            if (await rdr.ReadAsync(ct))
            {
                return new CompanyInfo
                {
                    Name = SafeGet(rdr, "$Name"),
                    Address = SafeGet(rdr, "$Address"),
                    Phone = SafeGet(rdr, "$PhoneNumber"),
                    Email = SafeGet(rdr, "$Email"),
                    Gstin = SafeGet(rdr, "$GSTIN")
                };
            }
            return null;
        }
        catch (Exception ex)
        {
            _logger.LogError(ex, "Failed to get company info from Tally");
            throw;
        }
    }

    public virtual async Task<IReadOnlyList<LedgerGroup>> GetGroupsAsync(string dsnOrConnectionString, CancellationToken ct = default)
    {
        var list = new List<LedgerGroup>();
        try
        {
            using var conn = new OdbcConnection(BuildConnection(dsnOrConnectionString));
            await conn.OpenAsync(ct);
            try
            {
                using var cmd = conn.CreateCommand();
                cmd.CommandText = "SELECT $Name, $Parent, $Guid FROM Group";
                using var rdr = await cmd.ExecuteReaderAsync(ct);
                var raw = new List<(string name, string parent, string guid)>();
                while (await rdr.ReadAsync(ct))
                {
                    raw.Add((SafeGet(rdr, "$Name"), SafeGet(rdr, "$Parent"), SafeGet(rdr, "$Guid")));
                }

                if (raw.Count == 0)
                    return list;
                var paths = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
                foreach (var g in raw.Where(g => string.IsNullOrWhiteSpace(g.parent) || g.parent.Equals("$PrimaryGroup", StringComparison.OrdinalIgnoreCase)))
                {
                    var id = GuidOrName(g.guid, g.name);
                    if (!paths.ContainsKey(id))
                        paths[id] = g.name;
                }

                int changed;
                do
                {
                    changed = 0;
                    foreach (var g in raw)
                    {
                        if (string.IsNullOrWhiteSpace(g.parent) || g.parent.Equals("$PrimaryGroup", StringComparison.OrdinalIgnoreCase)) continue;
                        var pid = FindId(raw, g.parent);
                        if (pid is null || !paths.TryGetValue(pid, out var pp)) continue;
                        var id = GuidOrName(g.guid, g.name);
                        var np = string.IsNullOrWhiteSpace(pp) ? g.name : pp + "/" + g.name;
                        if (!paths.ContainsKey(id) || paths[id] != np)
                        {
                            paths[id] = np;
                            changed++;
                        }
                    }
                } while (changed > 0);

                foreach (var g in raw)
                {
                    var id = GuidOrName(g.guid, g.name);
                    var path = paths.TryGetValue(id, out var p) ? p : g.name;
                    list.Add(new LedgerGroup
                    {
                        ExternalId = id,
                        Name = g.name,
                        ParentExternalId = string.IsNullOrWhiteSpace(g.parent) || g.parent.Equals("$PrimaryGroup", StringComparison.OrdinalIgnoreCase)
                            ? string.Empty
                            : FindId(raw, g.parent) ?? g.parent,
                        Path = path,
                        Depth = path.Count(c => c == '/')
                    });
                }
                return list;
            }
            catch
            {
                // Fallback: try without $ prefixes
                try
                {
                    using var cmd = conn.CreateCommand();
                    cmd.CommandText = "SELECT Name, Parent, Guid FROM Group";
                    using var rdr = await cmd.ExecuteReaderAsync(ct);
                    var raw = new List<(string name, string parent, string guid)>();
                    while (await rdr.ReadAsync(ct))
                    {
                        raw.Add((SafeGet(rdr, "Name"), SafeGet(rdr, "Parent"), SafeGet(rdr, "Guid")));
                    }
                    if (raw.Count == 0)
                        return list;
                    var paths = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
                    foreach (var g in raw.Where(g => string.IsNullOrWhiteSpace(g.parent) || g.parent.Equals("$PrimaryGroup", StringComparison.OrdinalIgnoreCase) || string.Equals(g.parent, "Primary Group", StringComparison.OrdinalIgnoreCase)))
                    {
                        var id = GuidOrName(g.guid, g.name);
                        if (!paths.ContainsKey(id))
                            paths[id] = g.name;
                    }
                    int changed;
                    do
                    {
                        changed = 0;
                        foreach (var g in raw)
                        {
                            if (string.IsNullOrWhiteSpace(g.parent) || g.parent.Equals("$PrimaryGroup", StringComparison.OrdinalIgnoreCase) || string.Equals(g.parent, "Primary Group", StringComparison.OrdinalIgnoreCase)) continue;
                            var pid = FindId(raw, g.parent);
                            if (pid is null || !paths.TryGetValue(pid, out var pp)) continue;
                            var id = GuidOrName(g.guid, g.name);
                            var np = string.IsNullOrWhiteSpace(pp) ? g.name : pp + "/" + g.name;
                            if (!paths.ContainsKey(id) || paths[id] != np)
                            {
                                paths[id] = np;
                                changed++;
                            }
                        }
                    } while (changed > 0);

                    foreach (var g in raw)
                    {
                        var id = GuidOrName(g.guid, g.name);
                        var path = paths.TryGetValue(id, out var p) ? p : g.name;
                        list.Add(new LedgerGroup
                        {
                            ExternalId = id,
                            Name = g.name,
                            ParentExternalId = string.IsNullOrWhiteSpace(g.parent) || g.parent.Equals("$PrimaryGroup", StringComparison.OrdinalIgnoreCase) || string.Equals(g.parent, "Primary Group", StringComparison.OrdinalIgnoreCase)
                                ? string.Empty
                                : FindId(raw, g.parent) ?? g.parent,
                            Path = path,
                            Depth = path.Count(c => c == '/')
                        });
                    }
                    return list;
                }
                catch (Exception ex)
                {
                    _logger.LogError(ex, "Failed to get groups from Tally");
                    throw;
                }
            }
        }
        catch (Exception ex)
        {
            _logger.LogError(ex, "Failed to get groups from Tally");
            throw;
        }
    }

    private static readonly (string Field, string Column)[] OptionalLedgerColumns =
    {
        ("Alias", "$Alias"),
        ("MailingName", "$MailingName"),
        ("Address", "$Address"),
        ("State", "$PriorStateName"),
        ("State", "$State"),
        ("State", "$StateName"),
        ("Country", "$Country"),
        ("Country", "$CountryName"),
        ("Pincode", "$Pincode"),
        ("Phone", "$PhoneNumber"),
        ("Mobile", "$MobileNumber"),
        ("Email", "$Email"),
        ("Pan", "$PAN"),
        ("Gstin", "$LedGSTIN"),
        ("Gstin", "$PartyGSTIN"),
        ("GstRegistrationType", "$LedGSTRegistrationType"),
        ("GstRegistrationType", "$GSTRegistrationType"),
        ("BillCreditPeriod", "$BillCreditPeriod"),
        ("BankName", "$BankName"),
        ("BankBranch", "$BankBranch"),
        ("BankAccountNumber", "$BankAccountNumber"),
        ("IfscCode", "$IFSC"),
        ("SwiftCode", "$SwiftCode"),
        ("BankAccountHolder", "$AccountHolder")
    };

    public virtual async Task<IReadOnlyList<Ledger>> GetLedgersAsync(string dsnOrConnectionString, CancellationToken ct = default)
    {
        var list = new List<Ledger>();
        try
        {
            using var conn = new OdbcConnection(BuildConnection(dsnOrConnectionString));
            await conn.OpenAsync(ct);
            var rows = new List<Dictionary<string, string>>();
            using (var cmd = conn.CreateCommand())
            {
                cmd.CommandText = "SELECT $Name, $Parent, $OpeningBalance, $ClosingBalance, $Guid, $MailId, $GSTIN FROM Ledger";
                using var rdr = await cmd.ExecuteReaderAsync(ct);
                while (await rdr.ReadAsync(ct))
                {
                    rows.Add(new Dictionary<string, string>
                    {
                        ["Name"] = SafeGet(rdr, "$Name"),
                        ["Parent"] = SafeGet(rdr, "$Parent"),
                        ["OpeningBalance"] = SafeGet(rdr, "$OpeningBalance"),
                        ["ClosingBalance"] = SafeGet(rdr, "$ClosingBalance"),
                        ["Guid"] = SafeGet(rdr, "$Guid"),
                        ["MailId"] = SafeGet(rdr, "$MailId"),
                        ["GSTIN"] = SafeGet(rdr, "$GSTIN")
                    });
                }
            }

            foreach (var (field, column) in OptionalLedgerColumns)
            {
                try
                {
                    using var optional = conn.CreateCommand();
                    optional.CommandText = $"SELECT $Name, {column} FROM Ledger";
                    using var optionalReader = await optional.ExecuteReaderAsync(ct);
                    while (await optionalReader.ReadAsync(ct))
                    {
                        var name = SafeGet(optionalReader, "$Name");
                        var value = SafeGet(optionalReader, column);
                        if (string.IsNullOrWhiteSpace(value)) continue;
                        var row = rows.FirstOrDefault(candidate =>
                            string.Equals(candidate["Name"], name, StringComparison.OrdinalIgnoreCase));
                        if (row is not null) row[field] = value;
                    }
                }
                catch
                {
                    // Tally versions expose different ODBC columns; missing
                    // columns are skipped rather than failing the whole sync.
                }
            }

            foreach (var row in rows)
            {
                var name = row["Name"];
                var parent = row["Parent"];
                var opening = FinancialAmount.Parse(row["OpeningBalance"]);
                var closing = FinancialAmount.Parse(row["ClosingBalance"]);
                var guid = row["Guid"];
                var email = row.TryGetValue("Email", out var optionalEmail) ? optionalEmail : row["MailId"];
                var gstin = row.TryGetValue("GSTIN", out var optionalGstin) ? optionalGstin : row["GSTIN"];
                var ledger = new Ledger
                {
                    ExternalId = GuidOrName(guid, name),
                    Name = name,
                    Parent = parent,
                    ParentGroupExternalId = string.Empty,
                    GroupName = parent,
                    GroupPath = parent,
                    IsCustomer = IsCustomerGroup(parent),
                    OpeningBalance = opening.Value,
                    ClosingBalance = closing.Value,
                    SignedClosingBalance = closing.Value,
                    OpeningBalanceStatus = opening.Status,
                    ClosingBalanceStatus = closing.Status,
                    Guid = guid,
                    MailId = email,
                    Gstin = gstin,
                    SourceTransport = "ODBC",
                    RawJson = System.Text.Json.JsonSerializer.Serialize(row)
                };
                foreach (var (field, _) in OptionalLedgerColumns)
                {
                    if (!row.TryGetValue(field, out var value)) continue;
                    switch (field)
                    {
                        case "Alias": ledger.Alias = value; break;
                        case "MailingName": ledger.MailingName = value; break;
                        case "Address": ledger.Address = value; break;
                        case "State": ledger.State = value; break;
                        case "Country": ledger.Country = value; break;
                        case "Pincode": ledger.Pincode = value; break;
                        case "Phone": ledger.Phone = value; break;
                        case "Mobile": ledger.Mobile = value; break;
                        case "Email": ledger.MailId = value; break;
                        case "Pan": ledger.Pan = value; break;
                        case "Gstin": ledger.Gstin = value; break;
                        case "GstRegistrationType": ledger.GstRegistrationType = value; break;
                        case "BillCreditPeriod": ledger.BillCreditPeriod = value; break;
                        case "BankName": ledger.BankName = value; break;
                        case "BankBranch": ledger.BankBranch = value; break;
                        case "BankAccountNumber": ledger.BankAccountNumber = value; break;
                        case "IfscCode": ledger.IfscCode = value; break;
                        case "SwiftCode": ledger.SwiftCode = value; break;
                        case "BankAccountHolder": ledger.BankAccountHolder = value; break;
                    }
                }
                list.Add(ledger);
            }
        }
        catch (Exception ex)
        {
            _logger.LogError(ex, "Failed to get ledgers from Tally");
            throw;
        }
        return list;
    }

    public virtual Task<IReadOnlyList<Voucher>> GetVouchersAsync(string dsnOrConnectionString, long fromAlterId, CancellationToken ct = default)
        => throw new NotSupportedException("ODBC voucher capture is unavailable. Use the verified XML route.");

    public virtual Task<IReadOnlyList<Voucher>> GetVouchersAsync(string dsnOrConnectionString, DateTime? fromDate, DateTime? toDate, long fromAlterId, CancellationToken ct = default)
        => throw new NotSupportedException("ODBC voucher capture is unavailable. Use the verified XML route.");

    public Task<IReadOnlyList<BillAllocation>> GetBillAllocationsAsync(string dsnOrConnectionString, long fromAlterId, CancellationToken ct = default)
        => throw new NotSupportedException("ODBC bill allocation capture is unavailable. Use the verified XML route.");

    public virtual Task<IReadOnlyList<BillAllocation>> GetBillAllocationsAsync(string dsnOrConnectionString, DateTime? fromDate, DateTime? toDate, long fromAlterId, CancellationToken ct = default)
        => throw new NotSupportedException("ODBC bill allocation capture is unavailable. Use the verified XML route.");

    private static string GuidOrName(string guid, string name)
        => string.IsNullOrWhiteSpace(guid) ? name.Trim() : guid.Trim();

    private static string? FindId(List<(string name, string parent, string guid)> raw, string parentName)
    {
        var match = raw.FirstOrDefault(g => string.Equals(g.name, parentName, StringComparison.OrdinalIgnoreCase));
        if (string.IsNullOrWhiteSpace(match.name)) return null;
        return GuidOrName(match.guid, match.name);
    }

    private static bool IsCustomerGroup(string parent)
    {
        if (string.IsNullOrWhiteSpace(parent)) return false;
        var p = parent.Trim();
        return p.Equals("Sundry Debtors", StringComparison.OrdinalIgnoreCase) ||
               p.Equals("Sundry Debtor", StringComparison.OrdinalIgnoreCase);
    }

    private static string SafeGet(System.Data.Common.DbDataReader rdr, string name)
    {
        try { return rdr[name]?.ToString() ?? string.Empty; }
        catch { try { return rdr[name.Replace("$", "")]?.ToString() ?? string.Empty; } catch { return string.Empty; } }
    }

    private static decimal SafeDecimal(System.Data.Common.DbDataReader rdr, string name)
    {
        try
        {
            var v = rdr[name];
            if (v == null || v == DBNull.Value) return 0m;
            var s2 = v.ToString()?.Trim();
            if (decimal.TryParse(s2, System.Globalization.NumberStyles.Any, System.Globalization.CultureInfo.InvariantCulture, out var d)) return d;
            if (decimal.TryParse(s2, System.Globalization.NumberStyles.Any, System.Globalization.CultureInfo.CurrentCulture, out d)) return d;
            return 0m;
        }
        catch { return 0m; }
    }

    public virtual async Task<IReadOnlyList<StockMaster>> GetStockMastersAsync(
        string dsnOrConnectionString, CancellationToken ct = default)
    {
        var result = new List<StockMaster>();
        using var conn = new OdbcConnection(BuildConnection(dsnOrConnectionString));
        await conn.OpenAsync(ct);
        using var cmd = conn.CreateCommand();
        // shortcut: ODBC fallback reports no stock balances (left null/unknown); XML path is primary.
        cmd.CommandText = "SELECT $Name, $GUID, $AlterID, $GSTHSNNAME, $BASEUNITS, $PARENT FROM StockItem";
        using var reader = await cmd.ExecuteReaderAsync(ct);
        while (await reader.ReadAsync(ct))
        {
            var name = SafeGet(reader, "$Name");
            if (string.IsNullOrWhiteSpace(name)) continue;
            var guid = SafeGet(reader, "$GUID");
            result.Add(new StockMaster
            {
                ExternalId = GuidOrName(guid, name),
                Name = name,
                Hsn = SafeGet(reader, "$GSTHSNNAME"),
                Unit = SafeGet(reader, "$BASEUNITS"),
                ParentGroup = SafeGet(reader, "$PARENT"),
                Guid = guid,
                AlterId = SafeGet(reader, "$AlterID"),
            });
        }
        return result;
    }

    public virtual async Task<IReadOnlyList<StockMaster>> GetStockMastersVerifiedAsync(
        string dsnOrConnectionString, string expectedCompanyName, string expectedCompanyGuid, CancellationToken ct = default)
    {
        await VerifyCompanyAsync(dsnOrConnectionString, expectedCompanyName, expectedCompanyGuid, ct);
        return await GetStockMastersAsync(dsnOrConnectionString, ct);
    }

    public virtual Task<IReadOnlyList<VoucherType>> GetVoucherTypesAsync(string dsnOrConnectionString, CancellationToken ct = default) =>
        Task.FromResult<IReadOnlyList<VoucherType>>(Array.Empty<VoucherType>());

    public virtual async Task<IReadOnlyList<VoucherType>> GetVoucherTypesVerifiedAsync(string dsnOrConnectionString, string expectedCompanyName, string expectedCompanyGuid, CancellationToken ct = default)
    {
        await VerifyCompanyAsync(dsnOrConnectionString, expectedCompanyName, expectedCompanyGuid, ct);
        return await GetVoucherTypesAsync(dsnOrConnectionString, ct);
    }

    public virtual Task<IReadOnlyList<StockGroup>> GetStockGroupsAsync(string dsnOrConnectionString, CancellationToken ct = default) =>
        Task.FromResult<IReadOnlyList<StockGroup>>(Array.Empty<StockGroup>());

    public virtual async Task<IReadOnlyList<StockGroup>> GetStockGroupsVerifiedAsync(string dsnOrConnectionString, string expectedCompanyName, string expectedCompanyGuid, CancellationToken ct = default)
    {
        await VerifyCompanyAsync(dsnOrConnectionString, expectedCompanyName, expectedCompanyGuid, ct);
        return await GetStockGroupsAsync(dsnOrConnectionString, ct);
    }

    public virtual Task<IReadOnlyList<UnitOfMeasure>> GetUnitsOfMeasureAsync(string dsnOrConnectionString, CancellationToken ct = default) =>
        Task.FromResult<IReadOnlyList<UnitOfMeasure>>(Array.Empty<UnitOfMeasure>());

    public virtual async Task<IReadOnlyList<UnitOfMeasure>> GetUnitsOfMeasureVerifiedAsync(string dsnOrConnectionString, string expectedCompanyName, string expectedCompanyGuid, CancellationToken ct = default)
    {
        await VerifyCompanyAsync(dsnOrConnectionString, expectedCompanyName, expectedCompanyGuid, ct);
        return await GetUnitsOfMeasureAsync(dsnOrConnectionString, ct);
    }

    public virtual async Task<IReadOnlyList<GstRegistration>> GetGstRegistrationsVerifiedAsync(string dsnOrConnectionString, string expectedCompanyName, string expectedCompanyGuid, CancellationToken ct = default)
    {
        await VerifyCompanyAsync(dsnOrConnectionString, expectedCompanyName, expectedCompanyGuid, ct);
        return Array.Empty<GstRegistration>();
    }

    public async Task<IReadOnlyList<LedgerGroup>> GetGroupsVerifiedAsync(string dsnOrConnectionString, string expectedCompanyName, string expectedCompanyGuid, CancellationToken ct = default)
    {
        await VerifyCompanyAsync(dsnOrConnectionString, expectedCompanyName, expectedCompanyGuid, ct);
        return await GetGroupsAsync(dsnOrConnectionString, ct);
    }

    public async Task<IReadOnlyList<Ledger>> GetLedgersVerifiedAsync(string dsnOrConnectionString, string expectedCompanyName, string expectedCompanyGuid, CancellationToken ct = default)
    {
        await VerifyCompanyAsync(dsnOrConnectionString, expectedCompanyName, expectedCompanyGuid, ct);
        return await GetLedgersAsync(dsnOrConnectionString, ct);
    }

    public async Task<IReadOnlyList<Voucher>> GetVouchersVerifiedAsync(string dsnOrConnectionString, DateTime? fromDate, DateTime? toDate, long fromAlterId, string expectedCompanyName, string expectedCompanyGuid, CancellationToken ct = default)
    {
        if (fromDate.HasValue && toDate.HasValue && fromDate.Value > toDate.Value)
        {
            throw new ArgumentException($"FromDate ({fromDate:yyyyMMdd}) cannot be after ToDate ({toDate:yyyyMMdd})");
        }

        await VerifyCompanyAsync(dsnOrConnectionString, expectedCompanyName, expectedCompanyGuid, ct);
        throw new NotSupportedException("ODBC voucher extraction is not implemented; use the XML Tally transport for voucher sync.");
    }

    private async Task<string> VerifyCompanyAsync(string dsnOrConnectionString, string expectedCompanyName, string expectedCompanyGuid, CancellationToken ct)
    {
        if (string.IsNullOrWhiteSpace(expectedCompanyName) && string.IsNullOrWhiteSpace(expectedCompanyGuid))
            throw new ArgumentException("A company name or GUID is required for verified ODBC extraction", nameof(expectedCompanyName));

        if (!string.IsNullOrWhiteSpace(expectedCompanyGuid))
            throw new NotSupportedException("ODBC company GUID verification is not documented; verify by company name instead.");

        var company = await GetCompanyAsync(dsnOrConnectionString, ct);
        if (company is null)
            throw new CompanyNotFoundException("No company information returned from Tally");

        if (string.IsNullOrWhiteSpace(company.Name))
            throw new CompanyMismatchException(expectedCompanyName, "Missing company name");

        if (!string.IsNullOrWhiteSpace(expectedCompanyName) &&
            !string.Equals(company.Name, expectedCompanyName, StringComparison.OrdinalIgnoreCase))
        {
            throw new CompanyMismatchException(expectedCompanyName, company.Name);
        }

        return company.Name;
    }
}
