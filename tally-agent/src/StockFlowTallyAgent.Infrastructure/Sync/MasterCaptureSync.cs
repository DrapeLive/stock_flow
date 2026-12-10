using System.Globalization;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using StockFlowTallyAgent.Core.Interfaces;
using StockFlowTallyAgent.Core.Models;
using StockFlowTallyAgent.Infrastructure.Http;

namespace StockFlowTallyAgent.Infrastructure.Sync;

// No installed XML or ODBC provider implements this fixture-only contract.
internal interface ISyntheticMasterSource : ITallyDataSource
{
    Task<MasterSourceWindow> ExtractMasterWindowAsync(ConnectionSettings settings, JsonElement checkpoints,
        bool requireFull, CancellationToken ct);
}

internal sealed record MasterSourceWindow(Guid Company, Guid Epoch, Guid Window, DateTimeOffset ObservedAt,
    IReadOnlyDictionary<string, MasterSourceComponent> Components, string? LedgerCensusDigest = null,
    LedgerBooksOpening? BooksOpening = null,
    Dictionary<string, Dictionary<string, JsonElement?>>? VoucherClasses = null,
    CustomerCensusEvidence? CustomerCensus = null);
internal sealed record LedgerBooksOpening(DateOnly AsOf, IReadOnlyDictionary<string, string> Amounts);
internal sealed record CustomerCensusEvidence(string GroupCensusDigest, int Groups, int Ledgers);
internal sealed record MasterSourceComponent(string Strategy, long Lower, long Upper, int RecordCount,
    string DetailDigest, IReadOnlyList<MasterSourcePage> SourcePages);
internal sealed record MasterSourcePage(int Number, bool Terminal, IReadOnlyList<JsonElement> Records);

internal static class MasterCaptureSync
{
    private static readonly string[] Components =
    [
        "ledger_groups", "stock_groups", "units", "ledgers", "stock_masters", "voucher_types", "gst_registrations",
    ];

    internal static async Task<string> PublishAsync(ISyntheticMasterSource source, TallyBackendClient backend,
        ConnectionSettings settings, CancellationToken ct, IProgress<SyncProgress>? progress = null)
    {
        if (!settings.ManagedFleet || !settings.SyncRequestId.HasValue || string.IsNullOrEmpty(settings.ProviderWindow)
            || !Guid.TryParse(settings.TallyCompanyIdentifier, out var company) || company == Guid.Empty)
            throw new InvalidOperationException("Verified master extraction requires a scoped provider window.");
        var checkpoints = await backend.SendCaptureAsync(settings, "/api/tally/sync/master-checkpoints/", new
        {
            sync_request_id = settings.SyncRequestId,
        }, ct);
        var window = await source.ExtractMasterWindowAsync(settings, checkpoints, false, ct);
        ValidateScope(window, company);
        if (window.Components.Any(entry => entry.Value.Strategy != "FULL"
            && (!checkpoints.TryGetProperty(entry.Key, out var checkpoint)
                || checkpoint.GetProperty("source").GetProperty("epoch").GetGuid() != window.Epoch
                || checkpoint.GetProperty("source").GetProperty("normalization").GetInt32() != 1
                || checkpoint.GetProperty("recovery_reason").GetString() != ""
                || checkpoint.GetProperty("cursor").GetInt64() != entry.Value.Lower)))
        {
            window = await source.ExtractMasterWindowAsync(settings, checkpoints, true, ct);
            ValidateScope(window, company);
            if (window.Components.Count != Components.Length || window.Components.Values.Any(part => part.Strategy != "FULL"))
                throw new InvalidDataException("The provider cannot supply a complete recovery baseline.");
        }
        var unchanged = new Dictionary<string, HashSet<Guid>>();
        foreach (var (component, part) in window.Components.Where(entry => entry.Value.Strategy == "FINGERPRINT"))
        {
            var checkpoint = checkpoints.GetProperty(component);
            var publication = checkpoint.GetProperty("publication").GetGuid();
            var baseline = checkpoint.GetProperty("baseline").GetGuid();
            var digest = checkpoint.GetProperty("digest").GetString();
            var matches = new HashSet<Guid>();
            unchanged.Add(component, matches);
            using var sourceRows = part.SourcePages.SelectMany(page => page.Records).GetEnumerator();
            var available = sourceRows.MoveNext();
            string? after = null;
            int? total = null;
            var received = 0;
            do
            {
                var page = await backend.SendCaptureAsync(settings, "/api/tally/sync/master-checkpoints/", new
                {
                    sync_request_id = settings.SyncRequestId, component, publication, baseline, digest, after,
                }, ct);
                if (page.GetProperty("component").GetString() != component
                    || page.GetProperty("publication").GetGuid() != publication || page.GetProperty("baseline").GetGuid() != baseline
                    || page.GetProperty("digest").GetString() != digest || page.GetProperty("after").GetString() != after)
                    throw new InvalidDataException("Master fingerprint page belongs to a different checkpoint.");
                total ??= page.GetProperty("count").GetInt32();
                if (total < 0 || total != page.GetProperty("count").GetInt32())
                    throw new InvalidDataException("Master fingerprint census changed.");
                var previous = after;
                var count = 0;
                foreach (var pair in page.GetProperty("fingerprints").EnumerateObject())
                {
                    if (++count > 500 || !Guid.TryParseExact(pair.Name, "D", out var id)
                        || string.CompareOrdinal(previous, pair.Name) >= 0)
                        throw new InvalidDataException("Master fingerprint page is duplicated or out of order.");
                    previous = pair.Name;
                    while (available && string.CompareOrdinal(sourceRows.Current.GetProperty("identity").GetString(), pair.Name) < 0)
                        available = sourceRows.MoveNext();
                    if (available && sourceRows.Current.GetProperty("identity").GetGuid() == id
                        && sourceRows.Current.GetProperty("operation").GetString() == "UPSERT"
                        && Hash(sourceRows.Current.GetProperty("data")) == pair.Value.GetString())
                        matches.Add(id);
                }
                after = page.GetProperty("next").GetString();
                received += count;
                if (after == null ? received != total : count != 500 || previous != after || received >= total)
                    throw new InvalidDataException("Master fingerprint traversal is incomplete.");
            } while (after != null);
        }
        var (manifest, pages) = Prepare(window, checkpoints, unchanged);
        await PublishWindowAsync(backend, settings, window, manifest, pages, "1", ct, progress);
        var strategies = window.Components.Values.Select(part => part.Strategy).Distinct();
        return $"Verified master synchronization complete ({pages.Count} pages). Synthetic {string.Join(", ", strategies)} checkpoint.";
    }

    internal static async Task PublishWindowAsync(TallyBackendClient backend, ConnectionSettings settings,
        MasterSourceWindow window, Dictionary<string, object> manifest, List<JsonElement> pages,
        string profile, CancellationToken ct, IProgress<SyncProgress>? progress = null)
    {
        var run = Guid.NewGuid();
        var reply = await backend.SendCaptureAsync(settings, "/api/tally/sync/start/", new
        {
            sync_id = run, tally_company_identifier = window.Company,
            sync_request_id = settings.SyncRequestId, source_snapshot_at = window.ObservedAt,
            expected_batches = pages.Count, total_ledger_count = 0,
            master_capture = new { company_guid = window.Company, profile, epoch = window.Epoch, window = window.Window, components = manifest },
        }, ct);
        if (reply.GetProperty("sync_id").GetGuid() != run)
            throw new InvalidDataException("Backend returned another master run.");
        var total = pages.Sum(page => (long)page.GetProperty("records").GetArrayLength());
        long staged = 0;
        progress?.Report(new("Uploading verified masters", staged, total));
        foreach (var page in pages)
        {
            await backend.SendCaptureAsync(settings, $"/api/tally/sync/{run}/master-pages/", page, ct);
            staged += page.GetProperty("records").GetArrayLength();
            progress?.Report(new("Uploading verified masters", staged, total));
        }
        progress?.Report(new("Confirming publication…"));
        var final = await backend.FinalizeMasterSyncAsync(settings, run, ct);
        if (!final.Success || final.Status != "COMPLETED")
            throw new InvalidOperationException("Master publication is unconfirmed. The original provider window must be recovered.");
        progress?.Report(new("Publication confirmed", total, total, Published: true));
    }

    private static void ValidateScope(MasterSourceWindow window, Guid company)
    {
        if (window.Company != company || window.Epoch == Guid.Empty || window.Window == Guid.Empty
            || window.Components.Count == 0 || window.Components.Keys.Except(Components).Any())
            throw new InvalidDataException("Provider window identity or scope is inconsistent.");
    }

    internal static (Dictionary<string, object> Manifest, List<JsonElement> Pages) Prepare(
        MasterSourceWindow window, JsonElement checkpoints, Dictionary<string, HashSet<Guid>>? unchanged = null,
        bool actualFull = false)
    {
        var pages = new List<JsonElement>();
        var manifest = new Dictionary<string, object>();
        foreach (var component in Components)
        {
            if (!window.Components.TryGetValue(component, out var info))
                continue;
            var records = ReadSourcePages(info.SourcePages);
            if (info.Strategy is not ("FULL" or "NATIVE" or "FINGERPRINT") || info.Lower < 0 || info.Upper < info.Lower
                || records.Count != info.RecordCount || Hash(JsonSerializer.SerializeToElement(records)) != info.DetailDigest)
                throw new InvalidDataException("Provider terminal metadata does not match the complete detail.");
            var committed = checkpoints.TryGetProperty(component, out var checkpoint);
            var pageRows = new List<JsonElement>();
            var coverage = new Dictionary<string, string>();
            var seen = new HashSet<string>(StringComparer.Ordinal);
            var nativeCompany = actualFull && info.Strategy == "FULL" ? window.Company : (Guid?)null;
            (long Marker, string Identity)? previous = null;
            foreach (var row in records)
            {
                var key = RecordIdentity(row.GetProperty("identity").GetString(), nativeCompany);
                var marker = row.GetProperty("marker").GetInt64();
                var operation = row.GetProperty("operation").GetString();
                if (!seen.Add(key)
                    || previous is { } prior && (marker < prior.Marker
                        || marker == prior.Marker && string.CompareOrdinal(key, prior.Identity) <= 0)
                    || (info.Strategy == "NATIVE" ? marker <= info.Lower || marker > info.Upper : marker != 0)
                    || operation is not ("UPSERT" or "DELETE" or "CANCEL"))
                    throw new InvalidDataException("Provider master metadata is unordered, duplicated or outside the window.");
                if (operation == "UPSERT")
                {
                    var data = row.GetProperty("data");
                    if (RecordIdentity(data.GetProperty("external_id").GetString(), nativeCompany) != key)
                        throw new InvalidDataException("Provider metadata and detail identify different masters.");
                    if (info.Strategy == "FINGERPRINT")
                    {
                        var fingerprint = Hash(data);
                        coverage.Add(key, fingerprint);
                        if (unchanged?.TryGetValue(component, out var matches) == true && matches.Contains(Guid.Parse(key)))
                        {
                            previous = (marker, key);
                            continue;
                        }
                    }
                }
                pageRows.Add(row);
                previous = (marker, key);
            }
            var batches = pageRows.Chunk(500).ToList();
            if (batches.Count == 0) batches.Add([]);
            var packets = batches.Select((rows, page) =>
            {
                var packet = JsonSerializer.SerializeToNode(new
                {
                    window = window.Window, component, page, lower = info.Lower, upper = info.Upper,
                    terminal = page == batches.Count - 1, records = rows,
                })!.AsObject();
                if (component == "voucher_types" && window.VoucherClasses is { } observed)
                {
                    var identities = rows.Select(row => row.GetProperty("identity").GetString()!);
                    packet["voucher_classes"] = JsonSerializer.SerializeToNode(identities.Where(observed.ContainsKey)
                        .ToDictionary(identity => identity, identity => observed[identity]));
                }
                return JsonSerializer.SerializeToElement(packet);
            }).ToList();
            if (packets.Any(packet => Encoding.UTF8.GetByteCount(packet.GetRawText()) > 8 * 1024 * 1024))
                throw new InvalidDataException("A master page exceeded the 8 MiB transport limit.");
            var declaration = new Dictionary<string, object?>
            {
                ["strategy"] = info.Strategy, ["previous"] = committed ? checkpoint.GetProperty("publication").GetString() : null,
                ["lower"] = info.Lower, ["upper"] = info.Upper, ["pages"] = packets.Count, ["records"] = pageRows.Count,
                ["digest"] = Hash(JsonSerializer.SerializeToElement(packets)),
            };
            if (info.Strategy == "FINGERPRINT")
            {
                declaration["coverage_count"] = coverage.Count;
                declaration["coverage_digest"] = Hash(JsonSerializer.SerializeToElement(coverage));
            }
            if (component == "ledgers" && window.LedgerCensusDigest is not null)
                declaration["census_digest"] = window.LedgerCensusDigest;
            if (window.CustomerCensus is { } census && component is "ledgers" or "ledger_groups")
            {
                declaration["statistics_count"] = component == "ledgers" ? census.Ledgers : census.Groups;
                if (component == "ledger_groups")
                    declaration["census_digest"] = census.GroupCensusDigest;
            }
            manifest[component] = declaration;
            pages.AddRange(packets);
        }
        return (manifest, pages);
    }

    internal static string RecordIdentity(string? raw, Guid? company) =>
        NormalizeRecordIdentity(raw, company)
        ?? throw new InvalidDataException("The master record lacks a stable identity for the approved company.");

    internal static string? NormalizeRecordIdentity(string? raw, Guid? company)
    {
        if (Guid.TryParse(raw, out var id) && id != Guid.Empty)
            return id.ToString("D");
        if (company is Guid scope && scope != Guid.Empty && raw is { Length: 45 })
        {
            var key = raw.ToLowerInvariant();
            if (key.StartsWith(scope.ToString("D") + "-", StringComparison.Ordinal) && key[37..].All(Uri.IsHexDigit))
                return key;
        }
        return null;
    }

    private static List<JsonElement> ReadSourcePages(IReadOnlyList<MasterSourcePage> pages)
    {
        if (pages.Count is 0 or > 1000)
            throw new InvalidDataException("The provider did not supply a bounded set of terminal pages.");
        var records = new List<JsonElement>();
        for (var index = 0; index < pages.Count; index++)
        {
            var page = pages[index];
            if (page.Number != index || page.Terminal != (index == pages.Count - 1)
                || page.Records.Count > 500 || (!page.Terminal && page.Records.Count == 0)
                || page.Records.Sum(row => (long)Encoding.UTF8.GetByteCount(row.GetRawText()) + 1) > 8 * 1024 * 1024)
                throw new InvalidDataException("A provider page is missing, unordered, incomplete or exceeds its bounds.");
            records.AddRange(page.Records);
        }
        return records;
    }

    // Fixture wire matches the server's compact sorted JSON (decimal values travel as strings).
    internal static string Hash(JsonElement value)
    {
        var json = new StringBuilder();
        Append(json, value);
        return Convert.ToHexString(SHA256.HashData(Encoding.ASCII.GetBytes(json.ToString()))).ToLowerInvariant();
    }

    private static void Append(StringBuilder json, JsonElement value)
    {
        switch (value.ValueKind)
        {
            case JsonValueKind.Object:
                json.Append('{');
                var first = true;
                foreach (var entry in value.EnumerateObject().OrderBy(field => field.Name, StringComparer.Ordinal))
                {
                    if (!first) json.Append(',');
                    first = false;
                    Quote(json, entry.Name);
                    json.Append(':');
                    Append(json, entry.Value);
                }
                json.Append('}');
                break;
            case JsonValueKind.Array:
                json.Append('[');
                for (var index = 0; index < value.GetArrayLength(); index++)
                {
                    if (index != 0) json.Append(',');
                    Append(json, value[index]);
                }
                json.Append(']');
                break;
            case JsonValueKind.String:
                Quote(json, value.GetString()!);
                break;
            case JsonValueKind.Number when value.TryGetInt64(out var integer):
                json.Append(integer.ToString(CultureInfo.InvariantCulture));
                break;
            case JsonValueKind.True:
            case JsonValueKind.False:
            case JsonValueKind.Null:
                json.Append(value.GetRawText());
                break;
            default:
                throw new InvalidDataException("Synthetic master decimal values must use canonical strings.");
        }
    }

    private static void Quote(StringBuilder json, string value)
    {
        json.Append('"');
        foreach (var ch in value)
        {
            json.Append(ch switch
            {
                '"' => "\\\"", '\\' => "\\\\", '\b' => "\\b", '\f' => "\\f",
                '\n' => "\\n", '\r' => "\\r", '\t' => "\\t",
                < ' ' or >= '\u007f' => "\\u" + ((int)ch).ToString("x4", CultureInfo.InvariantCulture),
                _ => ch.ToString(),
            });
        }
        json.Append('"');
    }
}
