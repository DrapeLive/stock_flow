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
    CustomerCensusEvidence? CustomerCensus = null,
    IReadOnlyDictionary<string, LedgerRevision>? LedgerRevisions = null,
    IReadOnlyDictionary<string, LedgerObservation>? LedgerObservations = null);
internal sealed record LedgerBooksOpening(DateOnly AsOf, IReadOnlyDictionary<string, string> Amounts);
internal sealed record CustomerCensusEvidence(string GroupCensusDigest, int Groups, int Ledgers);
internal sealed record LedgerRevision(uint MasterId, long AlterId);
internal sealed record LedgerObservation(uint master_id, long alter_id, Dictionary<string, string> fields);
internal sealed record CachedLedgerObservation(string Fingerprint, LedgerObservation Evidence);

internal sealed class LedgerVerificationContinuationException(int verified, int total) : InvalidOperationException(
    $"Verified {verified:N0} of {total:N0} changed Tally ledgers. The next refresh continues verification.");

internal sealed class MasterPublicationHeldException() : InvalidOperationException(
    "Existing Tally ledgers or groups changed. Refresh the verified master reference before publishing.");
internal sealed record MasterSourceComponent(string Strategy, long Lower, long Upper, int RecordCount,
    string DetailDigest, IReadOnlyList<MasterSourcePage> SourcePages);
internal sealed record MasterSourcePage(int Number, bool Terminal, IReadOnlyList<JsonElement> Records);

internal static class MasterCaptureSync
{
    internal const int LedgerVerificationBatchSize = 20;
    internal const int MaxLedgerVerificationRecords = 20_000;
    private static readonly string[] Components =
    [
        "ledger_groups", "stock_groups", "units", "ledgers", "stock_masters", "voucher_types", "gst_registrations",
    ];

    internal static Dictionary<string, CachedLedgerObservation> CurrentLedgerVerification(
        IReadOnlyDictionary<string, string> edits, IReadOnlyDictionary<string, LedgerRevision> revisions,
        IReadOnlyDictionary<string, CachedLedgerObservation> cached)
        => cached.Where(pair => edits.TryGetValue(pair.Key, out var fingerprint) && pair.Value.Fingerprint == fingerprint
                              && revisions.TryGetValue(pair.Key, out var revision)
                              && pair.Value.Evidence.master_id == revision.MasterId && pair.Value.Evidence.alter_id == revision.AlterId)
                 .ToDictionary(pair => pair.Key, pair => pair.Value, StringComparer.Ordinal);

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
            var committed = await ReadFingerprintsAsync(backend, settings, component, checkpoints, null, ct);
            unchanged[component] = part.SourcePages.SelectMany(page => page.Records)
                .Where(row => row.GetProperty("operation").GetString() == "UPSERT"
                    && committed.TryGetValue(row.GetProperty("identity").GetString()!, out var digest)
                    && Hash(row.GetProperty("data")) == digest)
                .Select(row => row.GetProperty("identity").GetGuid()).ToHashSet();
        }
        var (manifest, pages) = Prepare(window, checkpoints, unchanged);
        await PublishWindowAsync(backend, settings, window, manifest, pages, "1", ct, progress);
        var strategies = window.Components.Values.Select(part => part.Strategy).Distinct();
        return $"Verified master synchronization complete ({pages.Count} pages). Synthetic {string.Join(", ", strategies)} checkpoint.";
    }

    internal static async Task<Dictionary<string, string>> ReadFingerprintsAsync(TallyBackendClient backend,
        ConnectionSettings settings, string component, JsonElement checkpoints, Guid? company, CancellationToken ct,
        bool installedDelta = false)
    {
        var checkpoint = checkpoints.GetProperty(component);
        var publication = checkpoint.GetProperty("publication").GetGuid();
        var baseline = checkpoint.GetProperty("baseline").GetGuid();
        var digest = checkpoint.GetProperty("digest").GetString();
        var fingerprints = new Dictionary<string, string>(StringComparer.Ordinal);
        string? after = null;
        int? total = null;
        do
        {
            var page = await backend.SendCaptureAsync(settings, "/api/tally/sync/master-checkpoints/", new
            {
                sync_request_id = settings.SyncRequestId, component, publication, baseline, digest, after,
                installed_master_delta = installedDelta,
            }, ct);
            if (page.GetProperty("component").GetString() != component
                || page.GetProperty("publication").GetGuid() != publication
                || page.GetProperty("baseline").GetGuid() != baseline
                || page.GetProperty("digest").GetString() != digest || page.GetProperty("after").GetString() != after)
                throw new InvalidDataException("Master fingerprint page belongs to a different checkpoint.");
            total ??= page.GetProperty("count").GetInt32();
            if (total is < 0 or > 500_000 || total != page.GetProperty("count").GetInt32())
                throw new InvalidDataException("Master fingerprint census changed.");
            var previous = after;
            var count = 0;
            foreach (var pair in page.GetProperty("fingerprints").EnumerateObject())
            {
                var fingerprint = pair.Value.GetString();
                if (++count > 500 || NormalizeRecordIdentity(pair.Name, company) != pair.Name
                    || string.CompareOrdinal(previous, pair.Name) >= 0 || fingerprint is not { Length: 64 }
                    || !fingerprints.TryAdd(pair.Name, fingerprint))
                    throw new InvalidDataException("Master fingerprint page is invalid, duplicated or out of order.");
                previous = pair.Name;
            }
            after = page.GetProperty("next").GetString();
            if (after == null ? fingerprints.Count != total : count != 500 || previous != after || fingerprints.Count >= total)
                throw new InvalidDataException("Master fingerprint traversal is incomplete.");
        } while (after != null);
        return fingerprints;
    }

    internal static async Task<Dictionary<string, HashSet<string>>> InstalledUnchangedAsync(TallyBackendClient backend,
        ConnectionSettings settings, MasterSourceWindow window, JsonElement checkpoints, string profile, CancellationToken ct)
    {
        var result = new Dictionary<string, HashSet<string>>(StringComparer.Ordinal);
        foreach (var (component, current) in window.Components)
        {
            if (!checkpoints.TryGetProperty(component, out var prior) || !prior.TryGetProperty("coverage_digest", out var digest)
                || prior.GetProperty("cursor").GetInt64() != 0
                || !prior.TryGetProperty("source", out var source) || source.GetProperty("epoch").GetGuid() != window.Epoch
                || source.GetProperty("company_guid").GetGuid() != window.Company || source.GetProperty("version").GetString() != profile)
                continue;
            var observed = ReadSourcePages(current.SourcePages).ToDictionary(
                row => row.GetProperty("identity").GetString()!, row => Hash(row.GetProperty("data")), StringComparer.Ordinal);
            var unchanged = observed.Keys.ToHashSet(StringComparer.Ordinal);
            if (Hash(JsonSerializer.SerializeToElement(observed)) != digest.GetString())
            {
                var previous = await ReadFingerprintsAsync(backend, settings, component, checkpoints, window.Company, ct, installedDelta: true);
                if (previous.Keys.Any(key => !observed.ContainsKey(key)))
                    throw new InvalidDataException("An installed master is missing from the current census. Retirement requires verified evidence.");
                unchanged.RemoveWhere(key => !previous.TryGetValue(key, out var value) || value != observed[key]);
            }
            if (component == "voucher_types" && window.VoucherClasses is { } classes
                && prior.TryGetProperty("voucher_classes", out var oldClasses))
            {
                unchanged.RemoveWhere(key =>
                {
                    var wasObserved = oldClasses.TryGetProperty(key, out var previous);
                    var isObserved = classes.TryGetValue(key, out var fresh);
                    return wasObserved != isObserved || isObserved && Hash(previous) != Hash(JsonSerializer.SerializeToElement(fresh));
                });
            }
            result.Add(component, unchanged);
        }
        return result;
    }

    internal static async Task PublishWindowAsync(TallyBackendClient backend, ConnectionSettings settings,
        MasterSourceWindow window, Dictionary<string, object> manifest, List<JsonElement> pages,
        string profile, CancellationToken ct, IProgress<SyncProgress>? progress = null, JsonElement? providerCensus = null,
        Action? verifyProvider = null)
    {
        var run = Guid.NewGuid();
        var capture = new Dictionary<string, object>
        {
            ["company_guid"] = window.Company, ["profile"] = profile, ["epoch"] = window.Epoch,
            ["window"] = window.Window, ["components"] = manifest,
        };
        if (providerCensus is JsonElement census)
            capture.Add("provider_census", census);
        verifyProvider?.Invoke();
        var reply = await backend.SendCaptureAsync(settings, "/api/tally/sync/start/", new
        {
            sync_id = run, tally_company_identifier = window.Company,
            sync_request_id = settings.SyncRequestId, source_snapshot_at = window.ObservedAt,
            expected_batches = pages.Count, total_ledger_count = 0,
            master_capture = capture,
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
        verifyProvider?.Invoke();
        var final = await backend.FinalizeMasterSyncAsync(settings, run, ct);
        if (final is { Success: true, Status: "FAILED" } && profile == "TALLY_XML_LEDGER_ADDITIONS_V1")
            throw new MasterPublicationHeldException();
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
        bool actualFull = false, IReadOnlySet<string>? unchangedLedgers = null,
        IReadOnlyDictionary<string, HashSet<string>>? unchangedInstalled = null)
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
            var installedDelta = unchangedInstalled?.GetValueOrDefault(component);
            var strategy = installedDelta is null ? info.Strategy : "FINGERPRINT";
            var pageRows = new List<JsonElement>();
            var coverage = new Dictionary<string, string>();
            var seen = new HashSet<string>(StringComparer.Ordinal);
            var nativeCompany = actualFull ? window.Company : (Guid?)null;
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
                    if (strategy == "FINGERPRINT")
                    {
                        var fingerprint = Hash(data);
                        coverage.Add(key, fingerprint);
                        if (installedDelta?.Contains(key) == true || (component == "ledgers" && unchangedLedgers?.Contains(key) == true)
                            || (unchanged?.TryGetValue(component, out var matches) == true && matches.Contains(Guid.Parse(key))))
                        {
                            previous = (marker, key);
                            continue;
                        }
                    }
                }
                pageRows.Add(row);
                previous = (marker, key);
            }
            var batches = pageRows.Chunk(component == "ledgers" && window.LedgerObservations is { Count: > 0 }
                ? LedgerVerificationBatchSize : 500).ToList();
            if (batches.Count == 0 && installedDelta is null) batches.Add([]);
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
                if (component == "ledgers" && window.LedgerObservations is { } observations)
                {
                    var proofs = rows.Select(row => row.GetProperty("identity").GetString()!).Where(observations.ContainsKey)
                        .ToDictionary(identity => identity, identity => observations[identity]);
                    if (proofs.Count != 0)
                        packet["ledger_observations"] = JsonSerializer.SerializeToNode(proofs);
                }
                return JsonSerializer.SerializeToElement(packet);
            }).ToList();
            if (packets.Any(packet => Encoding.UTF8.GetByteCount(packet.GetRawText()) > 8 * 1024 * 1024))
                throw new InvalidDataException("A master page exceeded the 8 MiB transport limit.");
            var declaration = new Dictionary<string, object?>
            {
                ["strategy"] = strategy, ["previous"] = committed ? checkpoint.GetProperty("publication").GetString() : null,
                ["lower"] = info.Lower, ["upper"] = info.Upper, ["pages"] = packets.Count, ["records"] = pageRows.Count,
                ["digest"] = Hash(JsonSerializer.SerializeToElement(packets)),
            };
            if (strategy == "FINGERPRINT")
            {
                declaration["coverage_count"] = coverage.Count;
                declaration["coverage_digest"] = Hash(JsonSerializer.SerializeToElement(coverage));
                if (installedDelta is not null && component == "voucher_types" && window.VoucherClasses is { } classes)
                    declaration["classes_digest"] = Hash(JsonSerializer.SerializeToElement(classes));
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

    internal static string HashStringArray(IEnumerable<string> values)
    {
        using var hash = IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
        var quoted = new StringBuilder();
        Span<byte> buffer = stackalloc byte[1024];
        hash.AppendData("["u8);
        var first = true;
        foreach (var value in values)
        {
            if (!first) hash.AppendData(","u8);
            first = false;
            quoted.Clear();
            Quote(quoted, value);
            foreach (var chunk in quoted.GetChunks())
            {
                var remaining = chunk.Span;
                while (!remaining.IsEmpty)
                {
                    var count = Math.Min(remaining.Length, buffer.Length);
                    var written = Encoding.ASCII.GetBytes(remaining[..count], buffer);
                    hash.AppendData(buffer[..written]);
                    remaining = remaining[count..];
                }
            }
        }
        hash.AppendData("]"u8);
        return Convert.ToHexString(hash.GetHashAndReset()).ToLowerInvariant();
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
            var escaped = ch switch
            {
                '"' => "\\\"", '\\' => "\\\\", '\b' => "\\b", '\f' => "\\f",
                '\n' => "\\n", '\r' => "\\r", '\t' => "\\t",
                < ' ' or >= '\u007f' => "\\u" + ((int)ch).ToString("x4", CultureInfo.InvariantCulture),
                _ => null,
            };
            if (escaped is null) json.Append(ch);
            else json.Append(escaped);
        }
        json.Append('"');
    }
}
