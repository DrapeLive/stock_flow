using System.Net;
using System.Text;
using System.Text.Json;
using Microsoft.Extensions.Logging.Abstractions;
using Moq;
using StockFlowTallyAgent.Core.Interfaces;
using StockFlowTallyAgent.Core.Models;
using StockFlowTallyAgent.Infrastructure.Data;
using StockFlowTallyAgent.Infrastructure.Http;
using StockFlowTallyAgent.Infrastructure.Sync;

namespace StockFlowTallyAgent.Tests;

public class FleetWorkerTests
{
    [DisposableFleetHttpFact]
    public async Task WindowsWorkerUsesDisposableDjangoFleet()
    {
        var path = Environment.GetEnvironmentVariable("STOCKFLOW_PHASE10C_FLEET_INPUT")!;
        using var request = JsonDocument.Parse(await File.ReadAllTextAsync(path));
        var fixture = request.RootElement;
        var backendUrl = fixture.GetProperty("backend").GetString()!;
        Assert.True(Uri.TryCreate(backendUrl, UriKind.Absolute, out var origin) &&
                    origin.Host == "127.0.0.1" && origin.Scheme == Uri.UriSchemeHttp);
        using var http = new HttpClient(new LoopbackWsgiHandler());
        var backend = new TallyBackendClient(http, NullLogger<TallyBackendClient>.Instance);
        var store = new SqliteSettingsRepository(Path.Combine(Path.GetDirectoryName(path)!, "windows-journal.db"),
            Mock.Of<IFileLogger>());
        var worker = new FleetWorker(backend, store);
        var stage = Environment.GetEnvironmentVariable("STOCKFLOW_PHASE10C_FLEET_STAGE");
        if (stage == "enroll")
        {
            var current = new ConnectionSettings { BackendUrl = backendUrl,
                AuthToken = fixture.GetProperty("token").GetString(), AgentIdentifier = fixture.GetProperty("agent").GetString(),
                TallyCompanyIdentifier = fixture.GetProperty("company").GetString() };
            await worker.EnrollAsync(current, fixture.GetProperty("invitation").GetString()!);
            var scoped = await backend.PinWorkspaceAsync(await store.GetAsync());
            var result = await worker.RunAsync(scoped, configured =>
            {
                Assert.NotNull(configured.ProviderWindow);
                return Task.FromResult<string?>("synthetic boundary completed");
            });
            Assert.Equal("synthetic boundary completed", result);
        }
        else
        {
            Assert.Equal("ack", stage);
            var scoped = await backend.PinWorkspaceAsync(await store.GetAsync());
            Assert.NotNull(scoped.FleetPause);
            Assert.Contains("acknowledged drain", await worker.RunAsync(scoped,
                _ => throw new InvalidOperationException("No provider operation can run during the fixture pause.")));
        }
    }

    private sealed class LoopbackWsgiHandler() : DelegatingHandler(new HttpClientHandler { AllowAutoRedirect = false })
    {
        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
        {
            // Django's test WSGI server requires a content length for request bodies.
            if (request.Content is { } content)
                await content.LoadIntoBufferAsync();
            return await base.SendAsync(request, ct);
        }
    }

    [Fact]
    public async Task PausedInstallationReportsOnlyAfterOwningTheLocalWorkerBoundary()
    {
        var handler = new FleetTransport();
        using var fixture = new JournalFixture(handler);
        var settings = fixture.Settings;
        settings.FleetPause = Guid.NewGuid().ToString();
        using (var held = fixture.Journal.TryEnterFleetWorker())
        {
            Assert.NotNull(held);
            var result = await fixture.Worker.RunAsync(settings, _ => throw new InvalidOperationException());
            Assert.Contains("Another worker", result);
            Assert.Empty(handler.Actions);
        }
        var reportsRecovered = false;
        var state = await fixture.Worker.RunAsync(settings, _ => throw new InvalidOperationException(), _ =>
        {
            reportsRecovered = true;
            return Task.CompletedTask;
        });
        Assert.True(reportsRecovered);
        Assert.Contains("acknowledged drain", state);
        Assert.Equal(new[] { "ack" }, handler.Actions);
        Assert.Equal(settings.FleetPause, handler.Pause);
        Assert.Equal("CLEAR", handler.JournalStatus);
        Console.WriteLine("PHASE10C_PAUSED_WORKER " + JsonSerializer.Serialize(new
        {
            actions = handler.Actions, recoveryBeforeAck = reportsRecovered, idleJournal = handler.JournalStatus,
            providerCallbacksDuringPause = 0
        }));
    }

    [Fact]
    public async Task UncertainProviderTransportDoesNotCloseServerWindow()
    {
        var handler = new FleetTransport();
        using var fixture = new JournalFixture(handler);
        await Assert.ThrowsAsync<TaskCanceledException>(() =>
            fixture.Worker.RunAsync(fixture.Settings, _ => throw new TaskCanceledException("mock provider timeout")));
        Assert.Equal(new[] { "open" }, handler.Actions);
        Assert.NotNull(fixture.Settings.ProviderWindow);
    }

    [Fact]
    public async Task SetupRestoresProtectedInstallationAndStillRequiresExplicitCompanySelection()
    {
        var handler = new PairingTransport();
        using var fixture = new JournalFixture(handler);
        var setup = new ConnectorSetup(fixture.Journal, fixture.Backend);
        var code = "fixture pairing code";
        var device = setup.DeviceId;
        await setup.PairAsync("http://127.0.0.1:8014", code, default);
        Assert.Equal(device, handler.Device);
        var reopened = new ConnectorSetup(fixture.Reopen(), fixture.Backend);
        Assert.Equal(device, reopened.DeviceId);
        var workspace = await reopened.ReadWorkspaceAsync("http://127.0.0.1:8014", default);
        Assert.Equal("Fixture business", workspace.BusinessName);
        Assert.Equal(handler.Company.ToString("D"), workspace.PairedCompanyIdentifier);
        Assert.Null(workspace.TallyCompanyIdentifier);
        Assert.False(workspace.AutoSyncEnabled);
        Assert.True(workspace.LedgerClaimsPaused && workspace.InvoiceClaimsPaused);
        Assert.True(ConnectorSetup.IsApprovedCompany(workspace, handler.Company));
        Assert.False(ConnectorSetup.IsApprovedCompany(workspace, Guid.NewGuid()));
        await Assert.ThrowsAsync<InvalidOperationException>(() => reopened.ConfirmAsync("http://127.0.0.1:8014",
            new LocalTallyCompany(workspace.CompanyName!, Guid.NewGuid(), "http://127.0.0.1:1"), default));
        Assert.Null((await fixture.Reopen().GetAsync()).TallyCompanyIdentifier);
        await Assert.ThrowsAsync<InvalidOperationException>(() => reopened.PairAsync("http://127.0.0.1:8014", code, default));
        handler.Offline = true;
        await Assert.ThrowsAsync<HttpRequestException>(() => reopened.ReadWorkspaceAsync("http://127.0.0.1:8014", default));
        Assert.Equal(handler.Company.ToString("D"), (await fixture.Reopen().GetAsync()).PairedCompanyIdentifier);
    }

    [Fact]
    public async Task RevokedUnconfirmedPairingCanReconnectWithoutSelectingACompany()
    {
        const string origin = "http://127.0.0.1:8014";
        var handler = new PairingTransport();
        using var fixture = new JournalFixture(handler);
        var setup = new ConnectorSetup(fixture.Journal, fixture.Backend);
        var original = await setup.PairAsync(origin, "sfp1.first", default);

        await Assert.ThrowsAsync<InvalidOperationException>(() => setup.PairAsync(origin, "sfp1.replacement", default));
        handler.RevokeFirstToken = true;
        handler.DeclineCode = true;
        await Assert.ThrowsAsync<HttpRequestException>(() => setup.PairAsync(origin, "sfp1.declined", default));
        Assert.Equal(original.AuthToken, (await fixture.Reopen().GetAsync()).AuthToken);

        handler.DeclineCode = false;
        var saved = await setup.PairAsync(origin, "sfp1.replacement", default);
        Assert.NotEqual(original.AuthToken, saved.AuthToken);
        Assert.Equal(setup.DeviceId, handler.Device);
        Assert.Null(saved.TallyCompanyIdentifier);
        Assert.Null(saved.TallyXmlUrl);
        Assert.Equal(saved.PairedCompanyIdentifier, (await setup.ReadWorkspaceAsync(origin, default)).PairedCompanyIdentifier);
    }

    [Theory]
    [InlineData("ADMIN")]
    [InlineData("AGENT")]
    public async Task AdminSignInAuthorizesDeviceWithoutSavingAdminSessionOrSelectingCompany(string role)
    {
        const string origin = "https://fixture.invalid:8014";
        var handler = new PairingTransport { SignInRole = role };
        using var fixture = new JournalFixture(handler);
        var setup = new ConnectorSetup(fixture.Journal, fixture.Backend);

        if (role != "ADMIN")
        {
            await Assert.ThrowsAsync<InvalidOperationException>(() =>
                setup.SignInAsync(origin, "admin@example.invalid", "fixture-password", default));
            Assert.Equal(new[] { "/api/auth/login/" }, handler.AdminRequests);
            Assert.Null((await fixture.Reopen().GetAsync()).AuthToken);
            return;
        }

        await setup.SignInAsync(origin, "admin@example.invalid", "fixture-password", default);
        Assert.Equal(new[] { "/api/auth/login/", "/api/sync/state/", "/api/tally/device-pairing/" }, handler.AdminRequests);
        Assert.Equal(setup.DeviceId, handler.Device);
        var saved = await fixture.Reopen().GetAsync();
        Assert.Equal("fixture-device-token", saved.AuthToken);
        Assert.Null(saved.TallyCompanyIdentifier);
        Assert.Null(saved.TallyXmlUrl);
    }

    [Fact]
    public async Task SetupPairingRequiresASelectedCompanyBeforeRedeemingTheCode()
    {
        var handler = new PairingTransport();
        using var fixture = new JournalFixture(handler);
        var setup = new ConnectorSetup(fixture.Journal, fixture.Backend);

        var failure = await Assert.ThrowsAsync<InvalidOperationException>(() =>
            setup.PairAsync("http://127.0.0.1:8014", "sfp2.fixture", default));

        Assert.Contains("select the Tally company", failure.Message);
        Assert.Null((await fixture.Reopen().GetAsync()).AuthToken);
    }

    [Fact]
    public void MeasuresProtectedJournalGrowthWithoutRemovingAttempts()
    {
        using var fixture = new JournalFixture(new FleetTransport());
        var samples = new List<object>();
        var sizes = new[] { 1, 20, 100 };
        var count = 0;
        foreach (var size in sizes)
        {
            while (count < size)
            {
                count++;
                var scope = count % 2 == 0 ? SqliteSettingsRepository.InvoiceScope(fixture.Settings)
                    : SqliteSettingsRepository.LedgerScope(fixture.Settings);
                var row = fixture.Journal.StartAccountingAttempt(new LedgerAttempt(scope, Guid.Empty,
                    fixture.Settings.CommercialWorkspace!, 8, 7, 2, count, 1, new string('a', 64)));
                Assert.NotNull(row);
                var pending = fixture.Journal.MoveLedgerAttempt(row!, row! with
                    { Stage = LedgerStage.ReportPending, ReportStatus = "VALIDATION_ONLY" });
                fixture.Journal.MoveLedgerAttempt(pending, pending with { Stage = LedgerStage.Acknowledged,
                    BackendAcknowledged = true });
                Assert.Null(fixture.Journal.OpenLedgerAttempt(scope));
            }
            samples.Add(new { attempts = size, databaseBytes = fixture.JournalBytes });
        }
        Console.WriteLine("PHASE10C_JOURNAL " + JsonSerializer.Serialize(samples));
    }

    private sealed class JournalFixture : IDisposable
    {
        private readonly string _path = Path.Combine(Path.GetTempPath(), $"stockflow-fleet-{Guid.NewGuid():N}");
        private readonly HttpClient _http;
        public SqliteSettingsRepository Journal { get; }
        public TallyBackendClient Backend { get; }
        public FleetWorker Worker { get; }
        public ConnectionSettings Settings { get; }
        public long JournalBytes => new FileInfo(Path.Combine(_path, "settings.db")).Length;

        public JournalFixture(HttpMessageHandler handler)
        {
            _http = new HttpClient(handler);
            Journal = Reopen();
            Backend = new TallyBackendClient(_http, NullLogger<TallyBackendClient>.Instance);
            Worker = new FleetWorker(Backend, Journal);
            Settings = new ConnectionSettings { ManagedFleet = true, BackendUrl = "http://127.0.0.1/",
                AuthToken = "enrolled fixture", FleetInstallation = Guid.NewGuid().ToString(), FleetSecret = "synthetic",
                AgentIdentifier = Guid.NewGuid().ToString(), TallyCompanyIdentifier = Guid.NewGuid().ToString() }
                .WithCommercialWorkspace("8:dataset:9@2");
        }

        public SqliteSettingsRepository Reopen() => new(Path.Combine(_path, "settings.db"), Mock.Of<IFileLogger>());

        public void Dispose()
        {
            _http.Dispose();
            Microsoft.Data.Sqlite.SqliteConnection.ClearAllPools();
            Directory.Delete(_path, recursive: true);
        }
    }

    private sealed class PairingTransport : HttpMessageHandler
    {
        public Guid Company { get; } = Guid.NewGuid();
        public Guid Device { get; private set; }
        public bool Offline { get; set; }
        public bool RevokeFirstToken { get; set; }
        public bool DeclineCode { get; set; }
        public string SignInRole { get; set; } = "ADMIN";
        public List<string> AdminRequests { get; } = [];
        private readonly Guid _installation = Guid.NewGuid();
        private string _token = "fixture-device-token";

        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
        {
            Assert.Equal(8014, request.RequestUri!.Port);
            if (Offline) throw new HttpRequestException("Fixture offline");
            var path = request.RequestUri.AbsolutePath;
            if (path == "/api/auth/login/")
            {
                AdminRequests.Add(path);
                Assert.Equal(HttpMethod.Post, request.Method);
                Assert.Null(request.Headers.Authorization);
                return JsonResponse(new { role = SignInRole, access = "fixture-admin-session", brand_id = 1 });
            }
            if (path == "/api/sync/state/")
            {
                AdminRequests.Add(path);
                Assert.Equal("fixture-admin-session", request.Headers.Authorization?.Parameter);
                return JsonResponse(new { company_id = 1, workspace = "dataset:2@3" });
            }
            if (path == "/api/tally/device-pairing/")
            {
                AdminRequests.Add(path);
                Assert.Equal("fixture-admin-session", request.Headers.Authorization?.Parameter);
                Assert.Equal("2", Assert.Single(request.Headers.GetValues("X-StockFlow-Commercial-Protocol")));
                Assert.Equal("1:dataset:2@3", Assert.Single(request.Headers.GetValues("X-StockFlow-Workspace")));
                return JsonResponse(new { code = "sfp1.fixture" });
            }
            if (request.Method == HttpMethod.Post)
            {
                Assert.Equal("/api/tally/connector/device-pairing/", request.RequestUri.AbsolutePath);
                Assert.Null(request.Headers.Authorization);
                if (request.RequestUri.GetLeftPart(UriPartial.Authority) == "http://127.0.0.1:8014")
                    Assert.True(request.Content?.Headers.ContentLength > 0);
                using var payload = JsonDocument.Parse(await request.Content!.ReadAsStringAsync(ct));
                Device = payload.RootElement.GetProperty("device").GetGuid();
                if (DeclineCode) return new(HttpStatusCode.Forbidden);
                if (RevokeFirstToken) _token = "fixture-replacement-token";
                return JsonResponse(new { company_guid = Company, installation = _installation,
                    secret = "fixture-secret", token = _token, company = "Fixture company", business = "Fixture business" });
            }
            if (RevokeFirstToken && request.Headers.Authorization?.Parameter == "fixture-device-token")
                return new(HttpStatusCode.Unauthorized);
            Assert.Equal(_token, request.Headers.Authorization?.Parameter);
            Assert.Equal(_installation.ToString("D"), Assert.Single(request.Headers.GetValues("X-Tally-Installation")));
            Assert.Equal("fixture-secret", Assert.Single(request.Headers.GetValues("X-Tally-Installation-Key")));
            return JsonResponse(new { company_id = 1, workspace = "dataset:2@3", company_guid = Company,
                business = "Fixture business", managed_fleet = true });
        }

        private static HttpResponseMessage JsonResponse(object value) => new(HttpStatusCode.OK)
        {
            Content = new StringContent(JsonSerializer.Serialize(value), Encoding.UTF8, "application/json"),
        };
    }

    private sealed class FleetTransport : HttpMessageHandler
    {
        public List<string> Actions { get; } = new();
        public string? Pause { get; private set; }
        public string? JournalStatus { get; private set; }

        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken cancellationToken)
        {
            Assert.True(request.Headers.Contains("X-Tally-Installation-Key"));
            using var body = JsonDocument.Parse(await request.Content!.ReadAsStringAsync(cancellationToken));
            var action = body.RootElement.GetProperty("action").GetString()!;
            Actions.Add(action);
            if (action == "ack")
            {
                Assert.True(body.RootElement.GetProperty("recover_published").GetBoolean());
                Pause = body.RootElement.GetProperty("pause").GetString();
                var completion = body.RootElement.GetProperty("completion");
                Assert.True(completion.GetProperty("provider_idle").GetBoolean());
                JournalStatus = completion.GetProperty("ledger").GetString();
            }
            var response = action == "open" ? JsonSerializer.Serialize(new { window = Guid.NewGuid() }) : """{"state":"DRAINED"}""";
            return new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent(response, Encoding.UTF8, "application/json") };
        }
    }
}

public sealed class DisposableFleetHttpFactAttribute : FactAttribute
{
    public DisposableFleetHttpFactAttribute()
    {
        if (!OperatingSystem.IsWindows() ||
            string.IsNullOrWhiteSpace(Environment.GetEnvironmentVariable("STOCKFLOW_PHASE10C_FLEET_INPUT")))
            Skip = "Opt-in Windows bridge with disposable loopback Django.";
    }
}
