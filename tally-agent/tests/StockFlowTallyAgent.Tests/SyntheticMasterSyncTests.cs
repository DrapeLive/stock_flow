using System.Net;
using System.Text;
using System.Text.Json;
using Microsoft.Extensions.Logging.Abstractions;
using Moq;
using StockFlowTallyAgent.Core.Interfaces;
using StockFlowTallyAgent.Core.Models;
using StockFlowTallyAgent.Infrastructure.Http;
using StockFlowTallyAgent.Infrastructure.Odbc;
using StockFlowTallyAgent.Infrastructure.Sync;

namespace StockFlowTallyAgent.Tests;

public class MasterCaptureSyncTests
{
    private static readonly Guid Company = Guid.Parse("cbe8d376-e87b-4b49-ab10-85140820609f");
    private static readonly Guid Epoch = Guid.Parse("3328aa4f-643f-47c1-b075-8bc873a5410a");

    private static JsonElement Entry(Guid identity, long marker, string name) => JsonSerializer.SerializeToElement(new
    {
        identity, marker, operation = "UPSERT",
        data = new { external_id = identity, name, signed_closing_balance = "21.00" },
    });

    private static MasterSourceComponent Part(string strategy, long lower, long upper, params JsonElement[] entries)
    {
        var batches = entries.Chunk(500).ToList();
        if (batches.Count == 0) batches.Add([]);
        return new(strategy, lower, upper, entries.Length, MasterCaptureSync.Hash(JsonSerializer.SerializeToElement(entries)),
            batches.Select((rows, index) => new MasterSourcePage(index, index == batches.Count - 1, rows)).ToList());
    }

    private static MasterSourceWindow Window(params (string Key, MasterSourceComponent Value)[] parts) =>
        new(Company, Epoch, Guid.NewGuid(), DateTimeOffset.UtcNow, parts.ToDictionary(entry => entry.Key, entry => entry.Value));

    [Fact]
    public void UsesCompactFingerprintProofAndMatchesBackendWireFormat()
    {
        using var reference = JsonDocument.Parse("""{"tax":"1.20","name":"Café 🔄 & Stock","items":[1,true,null]}""");
        Assert.Equal("fdb8f21908f8da4633cd50340884e8a69af9effb3bd0fdba3b93456ab43eb9f9", MasterCaptureSync.Hash(reference.RootElement));
        var identity = Guid.NewGuid();
        var row = Entry(identity, 0, "Existing");
        var checkpoints = JsonSerializer.SerializeToElement(new
        {
            ledgers = new { publication = Guid.NewGuid(), fingerprints = new Dictionary<Guid, string>
                { [identity] = MasterCaptureSync.Hash(row.GetProperty("data")) } },
        });
        var (manifest, pages) = MasterCaptureSync.Prepare(Window(("ledgers", Part("FINGERPRINT", 4, 5, row))), checkpoints,
            new Dictionary<string, HashSet<Guid>> { ["ledgers"] = [identity] });
        Assert.Equal(0, Assert.Single(pages).GetProperty("records").GetArrayLength());
        var declaration = Assert.IsType<Dictionary<string, object?>>(manifest["ledgers"]);
        Assert.Equal(1, declaration["coverage_count"]);
    }

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public void InstalledCatalogSendsOnlyChangedRows(bool added)
    {
        var existing = Guid.NewGuid();
        var rows = new List<JsonElement> { Entry(existing, 0, "Existing") };
        if (added)
            rows.Add(Entry(Guid.NewGuid(), 0, "New"));
        var ordered = rows.OrderBy(row => row.GetProperty("identity").GetString(), StringComparer.Ordinal).ToArray();
        var checkpoints = JsonSerializer.SerializeToElement(new { units = new { publication = Guid.NewGuid() } });
        var (manifest, pages) = MasterCaptureSync.Prepare(Window(("units", Part("FULL", 0, 0, ordered))), checkpoints,
            unchangedInstalled: new Dictionary<string, HashSet<string>> { ["units"] = [existing.ToString("D")] });
        var declaration = Assert.IsType<Dictionary<string, object?>>(manifest["units"]);
        Assert.Equal(rows.Count, declaration["coverage_count"]);
        Assert.Equal(added ? 1 : 0, declaration["records"]);
        Assert.Equal(added ? 1 : 0, pages.Count);
        if (added)
            Assert.Equal(rows[1].GetRawText(), Assert.Single(pages[0].GetProperty("records").EnumerateArray()).GetRawText());
    }

    [Fact]
    public void KeepsSameMarkerOrderAcrossPagesAndRejectsMismatchedDetail()
    {
        var rows = Enumerable.Range(1, 501).Select(index => Entry(
            Guid.Parse($"10000000-0000-0000-0000-{index:000000000000}"), 9, $"Ledger {index}")).ToArray();
        var empty = JsonSerializer.SerializeToElement(new { });
        var part = Part("NATIVE", 8, 9, rows);
        var (_, pages) = MasterCaptureSync.Prepare(Window(("ledgers", part)), empty);
        Assert.Equal(2, pages.Count);
        Assert.Equal(500, pages[0].GetProperty("records").GetArrayLength());
        Assert.True(pages[1].GetProperty("terminal").GetBoolean());
        Assert.Throws<InvalidDataException>(() => MasterCaptureSync.Prepare(
            Window(("ledgers", part with { SourcePages = [part.SourcePages[0]] })), empty));
        Assert.Throws<InvalidDataException>(() => MasterCaptureSync.Prepare(
            Window(("ledgers", part with { SourcePages = [part.SourcePages[1], part.SourcePages[0]] })), empty));
        Assert.Throws<InvalidDataException>(() => MasterCaptureSync.Prepare(
            Window(("ledgers", part with { SourcePages = [part.SourcePages[0], part.SourcePages[0]] })), empty));
        Assert.Throws<InvalidDataException>(() => MasterCaptureSync.Prepare(
            Window(("ledgers", part with { DetailDigest = new string('0', 64) })), empty));
        Assert.Throws<InvalidDataException>(() => MasterCaptureSync.Prepare(
            Window(("ledgers", Part("NATIVE", 8, 9, rows[1], rows[0]))), empty));
        Assert.Throws<InvalidDataException>(() => MasterCaptureSync.Prepare(
            Window(("ledgers", Part("NATIVE", 8, 9, Entry(Guid.NewGuid(), 10, "Concurrent edit")))), empty));
    }

    [Fact]
    public async Task AdmittedRefreshRetriesExactStartAndRecoversWithFullBaseline()
    {
        var provider = new FixtureProvider();
        using var transport = new FixtureTransport();
        var backend = new TallyBackendClient(new HttpClient(transport), NullLogger<TallyBackendClient>.Instance);
        var service = new TallySyncService(provider, backend, Mock.Of<ISettingsRepository>(), Mock.Of<IFileLogger>());
        var outcome = await service.ProcessRefreshAsync(Settings());
        Assert.Contains("13 pages", outcome);
        Assert.Equal(new[] { false, true }, provider.Extractions);
        Assert.Equal(2, transport.Starts.Count);
        Assert.Equal(transport.Starts[0], transport.Starts[1]);
        Assert.Equal(13, transport.Pages);
        Assert.True(transport.Finalized);
        Assert.True(transport.Reported);
    }

    [Fact]
    public async Task RetriesRateLimitedCheckpointWithoutStartingAnotherOperation()
    {
        using var transport = new FixtureTransport("throttled");
        var backend = new TallyBackendClient(new HttpClient(transport), NullLogger<TallyBackendClient>.Instance);
        var service = new TallySyncService(new FixtureProvider(), backend, Mock.Of<ISettingsRepository>(), Mock.Of<IFileLogger>());
        await service.ProcessRefreshAsync(Settings());
        Assert.Equal(2, transport.CheckpointRequests.Count);
        Assert.Equal(transport.CheckpointRequests[0], transport.CheckpointRequests[1]);
        Assert.True(transport.Finalized);
    }

    [Theory]
    [InlineData("missing")]
    [InlineData("conflicting")]
    public async Task RejectsIncompleteOrConflictingFingerprintPageBeforeStarting(string fault)
    {
        using var transport = new FixtureTransport(fault);
        var backend = new TallyBackendClient(new HttpClient(transport), NullLogger<TallyBackendClient>.Instance);
        var service = new TallySyncService(new FixtureProvider(true), backend, Mock.Of<ISettingsRepository>(), Mock.Of<IFileLogger>());
        await Assert.ThrowsAsync<InvalidDataException>(() => service.ProcessRefreshAsync(Settings()));
        Assert.Empty(transport.Starts);
        Assert.False(transport.Finalized);
    }

    private static ConnectionSettings Settings() =>
        new ConnectionSettings
        {
            Dsn = "isolated fixture", BackendUrl = "https://fixture.invalid", AuthToken = "synthetic-token",
            AgentIdentifier = Guid.NewGuid().ToString(), TallyCompanyIdentifier = Company.ToString(), ManagedFleet = true,
            FleetInstallation = Guid.NewGuid().ToString(), FleetSecret = "fixture-key", ProviderWindow = "original-window",
        }.WithCommercialWorkspace("1:dataset:2@4");

    private sealed class FixtureProvider : OdbcTallyDataSource, ISyntheticMasterSource
    {
        private readonly bool _fingerprint;
        public FixtureProvider(bool fingerprint = false) : base(NullLogger<OdbcTallyDataSource>.Instance) => _fingerprint = fingerprint;
        internal List<bool> Extractions { get; } = [];

        public Task<MasterSourceWindow> ExtractMasterWindowAsync(ConnectionSettings settings, JsonElement checkpoints,
            bool requireFull, CancellationToken ct)
        {
            Assert.Equal("original-window", settings.ProviderWindow);
            Assert.Equal("exact-lease", settings.WorkLease);
            Extractions.Add(requireFull);
            if (_fingerprint) return Task.FromResult(Window(("ledgers", Part("FINGERPRINT", 5, 7))));
            if (!requireFull)
                return Task.FromResult(Window(("ledgers", Part("NATIVE", 5, 7))));
            var ledgers = Enumerable.Range(1, 1250).Select(index => Entry(
                Guid.Parse($"20000000-0000-0000-0000-{index:000000000000}"), 0, $"Ledger {index}")).ToArray();
            var stock = Enumerable.Range(1, 2500).Select(index =>
            {
                var identity = Guid.Parse($"30000000-0000-0000-0000-{index:000000000000}");
                return JsonSerializer.SerializeToElement(new
                {
                    identity, marker = 0, operation = "UPSERT",
                    data = new { external_id = identity, guid = identity, name = $"Stock {index}", unit = "pcs", hsn = "6105" },
                });
            }).ToArray();
            return Task.FromResult(Window(
                ("ledger_groups", Part("FULL", 0, 7)), ("stock_groups", Part("FULL", 0, 7)),
                ("units", Part("FULL", 0, 7)), ("ledgers", Part("FULL", 0, 7, ledgers)),
                ("stock_masters", Part("FULL", 0, 7, stock)), ("voucher_types", Part("FULL", 0, 7)),
                ("gst_registrations", Part("FULL", 0, 7))));
        }
    }

    private sealed class FixtureTransport(string? fault = null) : HttpMessageHandler
    {
        internal List<string> Starts { get; } = [];
        internal List<string> CheckpointRequests { get; } = [];
        internal int Pages { get; private set; }
        internal bool Finalized { get; private set; }
        internal bool Reported { get; private set; }

        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
        {
            var path = request.RequestUri!.AbsolutePath;
            if (path.EndsWith("/sync-requests/"))
                return Reply("""{"found":true,"request":{"id":42,"status":"CLAIMED","lease":"exact-lease"}}""");
            Assert.Equal("original-window", request.Headers.GetValues("X-Tally-Provider-Window").Single());
            Assert.Equal("exact-lease", request.Headers.GetValues("X-Tally-Work-Lease").Single());
            if (fault == "throttled" && path.EndsWith("/master-checkpoints/"))
            {
                CheckpointRequests.Add(await request.Content!.ReadAsStringAsync(ct));
                if (CheckpointRequests.Count > 1) return Reply("{}");
                var limited = new HttpResponseMessage(HttpStatusCode.TooManyRequests);
                limited.Headers.RetryAfter = new(TimeSpan.Zero);
                return limited;
            }
            if (fault != null && path.EndsWith("/master-checkpoints/"))
            {
                var body = JsonSerializer.Deserialize<JsonElement>(await request.Content!.ReadAsStringAsync(ct));
                if (!body.TryGetProperty("component", out _))
                    return Reply(JsonSerializer.Serialize(new { ledgers = new { publication = Epoch, baseline = Epoch,
                        digest = "proof", cursor = 5, recovery_reason = "", source = new { epoch = Epoch, normalization = 1 } } }));
                return Reply(JsonSerializer.Serialize(new { component = "ledgers", publication = fault == "conflicting" ? Company : Epoch,
                    baseline = Epoch, digest = "proof", after = (string?)null, next = (string?)null, count = 1,
                    fingerprints = new Dictionary<string, string>() }));
            }
            if (path.EndsWith("/fleet/") || path.EndsWith("/master-checkpoints/"))
                return Reply("{}");
            if (path.EndsWith("/start/"))
            {
                var body = await request.Content!.ReadAsStringAsync(ct);
                Starts.Add(body);
                if (Starts.Count == 1)
                    return new HttpResponseMessage(HttpStatusCode.ServiceUnavailable);
                using var document = JsonDocument.Parse(body);
                return Reply(JsonSerializer.Serialize(new { sync_id = document.RootElement.GetProperty("sync_id").GetGuid() }));
            }
            if (path.EndsWith("/master-pages/"))
                Pages++;
            else if (path.EndsWith("/finalize/"))
            {
                Finalized = true;
                return Reply("""{"status":"COMPLETED"}""");
            }
            else if (path.EndsWith("/report/"))
                Reported = true;
            else
                throw new InvalidOperationException(path);
            return Reply("{}");
        }

        private static HttpResponseMessage Reply(string body) => new(HttpStatusCode.OK)
        {
            Content = new StringContent(body, Encoding.UTF8, "application/json"),
        };
    }
}
