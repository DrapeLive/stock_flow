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
    public async Task DesktopRefreshRecoversPreviousCaptureBeforeQueueingWork()
    {
        var handler = new FleetTransport();
        using var fixture = new JournalFixture(handler);
        await fixture.Worker.RunAsync(fixture.Settings, _ => Task.FromResult<string?>("Finished"),
            recoverActualMaster: true, beforeOpen: ct =>
                fixture.Backend.FleetAsync(fixture.Settings, new { action = "queue_actual_master" }, ct));
        Assert.Equal(new[] { "recover_actual_master", "queue_actual_master", "open", "close" }, handler.Actions);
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
            Assert.Equal(new[] { "/api/auth/login/", "/api/auth/logout/" }, handler.AdminRequests);
            Assert.Null((await fixture.Reopen().GetAsync()).AuthToken);
            return;
        }

        await setup.SignInAsync(origin, "admin@example.invalid", "fixture-password", default);
        Assert.Equal(new[] { "/api/auth/login/", "/api/sync/state/", "/api/tally/device-pairing/", "/api/auth/logout/" }, handler.AdminRequests);
        Assert.Equal(setup.DeviceId, handler.Device);
        var saved = await fixture.Reopen().GetAsync();
        Assert.Equal("fixture-device-token", saved.AuthToken);
        Assert.Equal("admin@example.invalid", saved.AdministratorEmail);
        Assert.Null(saved.TallyCompanyIdentifier);
        Assert.Null(saved.TallyXmlUrl);
    }

    [Fact]
    public async Task SignOutParksDeviceAndPreservesUncertainInvoiceAndInitialImportAcrossRestart()
    {
        const string origin = "https://fixture.invalid:8014";
        var handler = new PairingTransport();
        using var fixture = new JournalFixture(handler);
        var setup = new ConnectorSetup(fixture.Journal, fixture.Backend);
        var active = await setup.SignInAsync(origin, "admin@example.invalid", "fixture-password", default);
        active.TallyCompanyIdentifier = active.PairedCompanyIdentifier;
        await fixture.Journal.SaveAsync(active);
        await fixture.Journal.SaveAutoSyncPreferencesAsync(true, 45);
        var workspace = await setup.ReadWorkspaceAsync(origin, default);
        var scope = SqliteSettingsRepository.InvoiceScope(workspace);
        fixture.Journal.WriteInitialFinancePage("test:checkpoint", "saved financial progress");
        var claimed = fixture.Journal.StartAccountingAttempt(new LedgerAttempt(scope, Guid.Empty, "dataset:2@3",
            1, 2, 3, 4, 1, "fixture"))!;
        var preflight = fixture.Journal.MoveLedgerAttempt(claimed, claimed with { Stage = LedgerStage.Preflight });
        var attempt = fixture.Journal.MoveLedgerAttempt(preflight, preflight with { Stage = LedgerStage.PossibleSend, MayHaveSent = true });
        using (var busy = fixture.Journal.TryEnterFleetWorker())
        {
            Assert.NotNull(busy);
            await Assert.ThrowsAsync<InvalidOperationException>(() => fixture.Journal.SignOutAsync());
            Assert.False((await fixture.Journal.GetAsync()).SignedOut);
        }
        await fixture.Journal.SignOutAsync();
        var restarted = fixture.Reopen();
        var otherBackend = new SqliteSettingsRepository(
            Path.Combine(ConnectorBackendOrigin.ProfileDirectory(fixture.Root, "https://other.invalid:8014", origin), "settings.db"),
            Mock.Of<IFileLogger>());
        Assert.Null((await otherBackend.GetAsync()).AuthToken);
        Assert.Empty(await otherBackend.ReadCompanyProfilesAsync(default));
        Assert.Null(otherBackend.OpenLedgerAttempt(scope));
        Assert.Null(otherBackend.ReadInitialFinancePage<string>("test:checkpoint"));
        var secondServer = new PairingTransport();
        using var secondHttp = new HttpClient(secondServer);
        var secondSetup = new ConnectorSetup(otherBackend, new TallyBackendClient(secondHttp, NullLogger<TallyBackendClient>.Instance));
        var secondEnrollment = await secondSetup.SignInAsync("https://other.invalid:8014",
            "admin@second-business.invalid", "fixture-password", default);
        Assert.NotEqual(active.PairedCompanyIdentifier, secondEnrollment.PairedCompanyIdentifier);
        Assert.NotEqual(active.FleetInstallation, secondEnrollment.FleetInstallation);
        Assert.NotEqual(setup.DeviceId, secondSetup.DeviceId);
        var signedOut = await restarted.GetAsync();
        Assert.True(signedOut.SignedOut);
        Assert.False(signedOut.AutoSyncEnabled);
        Assert.Null(signedOut.AuthToken);
        Assert.Null(signedOut.FleetSecret);
        Assert.Null(signedOut.AdministratorEmail);
        Assert.Null(signedOut.PairedCompanyIdentifier);
        Assert.Empty(await restarted.ReadCompanyProfilesAsync(default));
        await Assert.ThrowsAsync<InvalidOperationException>(() => restarted.SaveAsync(active));
        var restartedSetup = new ConnectorSetup(restarted, fixture.Backend);
        await Assert.ThrowsAsync<InvalidOperationException>(() => restartedSetup.PairAsync(origin, "sfp1.fixture", default));
        var callsBefore = handler.AdminRequests.Count;
        await Assert.ThrowsAsync<InvalidOperationException>(() =>
            restartedSetup.SignInAsync("https://other.invalid:8014", "admin@example.invalid", "fixture-password", default));
        Assert.Equal(callsBefore, handler.AdminRequests.Count);
        handler.AdminWorkspace = "dataset:19@7";
        await Assert.ThrowsAsync<InvalidOperationException>(() =>
            restartedSetup.SignInAsync(origin, "other@example.invalid", "fixture-password", default));
        Assert.True((await restarted.GetAsync()).SignedOut);
        handler.AdminWorkspace = "dataset:2@3";
        var restored = await restartedSetup.SignInAsync(origin, "admin@example.invalid", "fixture-password", default);
        Assert.False(restored.SignedOut);
        Assert.Equal(active.AuthToken, restored.AuthToken);
        Assert.Equal(active.FleetInstallation, restored.FleetInstallation);
        Assert.Equal(scope, SqliteSettingsRepository.InvoiceScope(restored));
        Assert.Equal(attempt, restarted.OpenLedgerAttempt(scope));
        Assert.Equal("saved financial progress", restarted.ReadInitialFinancePage<string>("test:checkpoint"));
        Assert.Equal(45, (await restarted.GetAsync()).AutoSyncIntervalMinutes);
        Assert.True((await restarted.GetAsync()).AutoSyncEnabled);
        Assert.Single(handler.AdminRequests.Where(path => path == "/api/tally/device-pairing/"));
    }

    [Fact]
    public async Task UnusedRevokedEnrollmentRequiresCompanySelectionAndFreshSetupAuthorization()
    {
        const string origin = "https://fixture.invalid:8014";
        const string email = "admin@example.invalid";
        const string password = "fixture-password";
        var handler = new PairingTransport();
        using var fixture = new JournalFixture(handler);
        var setup = new ConnectorSetup(fixture.Journal, fixture.Backend);
        var original = await setup.SignInAsync(origin, email, password, default);
        await fixture.Journal.SignOutAsync();
        using (var legacy = new Microsoft.Data.Sqlite.SqliteConnection($"Data Source={Path.Combine(fixture.Root, "settings.db")}"))
        {
            legacy.Open();
            using var command = legacy.CreateCommand();
            // Older installations parked their only company without a separate profile.
            command.CommandText = "DELETE FROM settings WHERE key GLOB 'company:*';";
            command.ExecuteNonQuery();
        }
        handler.RevokeFirstToken = true;

        var missingSelection = await Assert.ThrowsAsync<ConnectorEnrollmentException>(() =>
            setup.SignInAsync(origin, email, password, default));
        Assert.Equal(ConnectorSetup.ReenrollmentSelectionRequired, missingSelection.Stage);
        var differentCompany = new LocalTallyCompany("Other company", Guid.NewGuid(), "http://127.0.0.1:1");
        await Assert.ThrowsAsync<InvalidOperationException>(() =>
            setup.SignInAsync(origin, email, password, default, differentCompany));
        Assert.Single(handler.AdminRequests.Where(path => path == "/api/tally/device-pairing/"));

        var selected = new LocalTallyCompany(original.CompanyName!, handler.Company, "http://127.0.0.1:1");
        var activeCompany = await Assert.ThrowsAsync<ConnectorEnrollmentException>(() =>
            setup.SignInAsync(origin, email, password, default, selected));
        Assert.Contains("fresh company setup", activeCompany.Message);
        Assert.True((await fixture.Journal.GetAsync()).SignedOut);
        Assert.Equal(original.AuthToken, (await fixture.Journal.ReadParkedEnrollmentAsync(default)).AuthToken);

        fixture.Journal.WriteInitialFinancePage("verified-page", "saved progress");
        var hasHistory = await Assert.ThrowsAsync<ConnectorEnrollmentException>(() =>
            setup.SignInAsync(origin, email, password, default, selected));
        Assert.Contains("preserve its history", hasHistory.Message);
        Assert.Equal("saved progress", fixture.Journal.ReadInitialFinancePage<string>("verified-page"));
        Assert.Equal(2, handler.AdminRequests.Count(path => path == "/api/tally/device-pairing/"));
    }

    [Fact]
    public async Task EnrollmentRefusalAfterSignInIdentifiesTheFailingStep()
    {
        const string origin = "https://fixture.invalid:8014";
        var handler = new PairingTransport { DeclineCode = true };
        using var fixture = new JournalFixture(handler);
        var setup = new ConnectorSetup(fixture.Journal, fixture.Backend);

        var failure = await Assert.ThrowsAsync<ConnectorEnrollmentException>(() =>
            setup.SignInAsync(origin, "admin@example.invalid", "fixture-password", default));

        Assert.Equal("Device enrollment after administrator sign-in", failure.Stage);
        Assert.Equal(HttpStatusCode.Forbidden, Assert.IsType<HttpRequestException>(failure.InnerException).StatusCode);
        Assert.Null((await fixture.Reopen().GetAsync()).AuthToken);
    }

    [Fact]
    public async Task PreparedSyncReportsVerificationPendingThenRecognizesApprovalWithTheSameEnrollment()
    {
        var handler = new PreparedReadinessTransport();
        using var fixture = new JournalFixture(handler);
        fixture.Settings.PreparationOnly = true;
        var sync = new TallySyncService(Mock.Of<ITallyDataSource>(), fixture.Backend, fixture.Journal, Mock.Of<IFileLogger>());

        var pending = await sync.ReadPreparedSyncReadinessAsync(fixture.Settings);
        Assert.False(pending.CanSync);
        Assert.Equal("Verification pending", pending.State);
        Assert.Contains("Tally Integration", pending.Message);

        handler.Approved = true;
        var approved = await sync.ReadPreparedSyncReadinessAsync(fixture.Settings);
        Assert.True(approved.CanSync);
        Assert.Equal("Initial synchronization required", approved.State);
    }

    private sealed class PreparedReadinessTransport : HttpMessageHandler
    {
        public bool Approved { get; set; }

        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
        {
            Assert.Equal("/api/tally/connector/prepared-masters/", request.RequestUri!.AbsolutePath);
            Assert.Equal("enrolled fixture", request.Headers.Authorization?.Parameter);
            using var body = JsonDocument.Parse(await request.Content!.ReadAsStringAsync(ct));
            Assert.Equal("status", body.RootElement.GetProperty("action").GetString());
            return new HttpResponseMessage(Approved ? HttpStatusCode.OK : HttpStatusCode.Forbidden)
            {
                Content = new StringContent(Approved ? """{"enabled":true}"""
                    : """{"detail":"A verified read-only import is unavailable for this installation."}""", Encoding.UTF8, "application/json")
            };
        }
    }

    [Fact]
    public async Task PreparedSyncWaitsForCompanyFolderAndRetriesImmediatelyAfterItChanges()
    {
        var company = Guid.NewGuid();
        const string companyName = "Fixture";
        const string endpoint = "http://127.0.0.1:18330";
        const string selectedFolder = @"D:\Fixture\100000";
        const string folderProblem = "Select company data folder.";
        var handler = new InitialFolderTransport(company, companyName);
        using var fixture = new JournalFixture(handler);
        var settings = fixture.Settings;
        settings.PreparationOnly = true;
        settings.TallyCompanyIdentifier = company.ToString("D");
        settings.CompanyName = companyName;
        settings.TallyXmlUrl = endpoint;
        var checkedFolders = new List<string?>();
        var sync = new TallySyncService(Mock.Of<ITallyDataSource>(), fixture.Backend, fixture.Journal, Mock.Of<IFileLogger>())
        {
            ApprovedXmlClient = _ => new HttpClient(new InitialFolderTransport(company, companyName)),
            ReadInitialRuntime = (_, number, folder) =>
            {
                Assert.Equal("100000", number);
                checkedFolders.Add(folder);
                throw new TallyCompanyFolderRequiredException(folderProblem);
            },
        };

        await sync.ProcessPreparedMastersAsync(settings, manual: false);
        Assert.Equal((false, "Company folder required", folderProblem), await sync.ReadPreparedSyncReadinessAsync(settings));
        await sync.ProcessPreparedMastersAsync(settings, manual: false);
        Assert.Null(Assert.Single(checkedFolders));
        Assert.Equal(1, handler.Claims);

        settings.InitialCompanyDirectory = selectedFolder;
        Assert.Null(sync.PreparedCompanyFolderProblem(settings));
        await sync.ProcessPreparedMastersAsync(settings, manual: false);
        var issue = await Assert.ThrowsAsync<TallyCompanyFolderRequiredException>(() => sync.ProcessPreparedMastersAsync(settings, manual: true));
        Assert.Equal(folderProblem, issue.Message);
        Assert.Equal(new string?[] { null, selectedFolder, selectedFolder }, checkedFolders);
        Assert.Equal(3, handler.Claims);

        settings.FleetInstallation = Guid.NewGuid().ToString("D");
        Assert.Null(sync.PreparedCompanyFolderProblem(settings));
    }

    private sealed class InitialFolderTransport(Guid company, string name) : HttpMessageHandler
    {
        public int Claims { get; private set; }

        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
        {
            if (request.RequestUri!.AbsolutePath == "/api/tally/connector/prepared-masters/")
            {
                using var body = JsonDocument.Parse(await request.Content!.ReadAsStringAsync(ct));
                Assert.Equal("claim", body.RootElement.GetProperty("action").GetString());
                Claims++;
                return new HttpResponseMessage(HttpStatusCode.OK)
                {
                    Content = new StringContent(JsonSerializer.Serialize(new { initial_probe = new { company_guid = company, company = name } }),
                        Encoding.UTF8, "application/json"),
                };
            }
            return new HttpResponseMessage(HttpStatusCode.OK)
            {
                Content = new StringContent($"<ENVELOPE><COMPANY><NAME>{name}</NAME><GUID>{company:D}</GUID><COMPANYNUMBER>100000</COMPANYNUMBER></COMPANY></ENVELOPE>",
                    Encoding.UTF8, "text/xml")
            };
        }
    }

    [Fact]
    public async Task SavingAnotherCompanyRetainsThePreviousProtectedSetup()
    {
        using var fixture = new JournalFixture(new PairingTransport());
        var first = Guid.NewGuid();
        var second = Guid.NewGuid();
        var setup = new ConnectorSetup(fixture.Journal, fixture.Backend);
        const string origin = "https://fixture.invalid:8014";
        await fixture.Journal.SaveAsync(new ConnectionSettings { BackendUrl = origin,
            PairedCompanyIdentifier = first.ToString("D"), TallyCompanyIdentifier = first.ToString("D"),
            AuthToken = "first-device-token", TallyXmlUrl = "http://127.0.0.1:9000" });
        await fixture.Journal.SaveAsync(new ConnectionSettings { BackendUrl = origin,
            PairedCompanyIdentifier = second.ToString("D"), TallyCompanyIdentifier = second.ToString("D"),
            AuthToken = "second-preparation-token", PreparationOnly = true });

        Assert.True(await setup.HasSavedCompanyAsync(origin, first, default));
        Assert.False(await setup.HasSavedCompanyAsync("https://other.invalid", first, default));
        var previous = await fixture.Reopen().ReadCompanyAsync(first, default);
        Assert.Equal("first-device-token", previous.AuthToken);
        Assert.Equal("http://127.0.0.1:9000", previous.TallyXmlUrl);
        Assert.Equal("second-preparation-token", (await fixture.Reopen().GetAsync()).AuthToken);
    }

    [Fact]
    public async Task BackgroundProfilesAfterRestartIncludeOnlyOtherFleetEnrollmentsAtTheSameOrigin()
    {
        using var fixture = new JournalFixture(new PairingTransport());
        ConnectionSettings Profile(string origin, bool preparationOnly = false)
        {
            var id = Guid.NewGuid().ToString("D");
            return new ConnectionSettings { BackendUrl = origin, PairedCompanyIdentifier = id, TallyCompanyIdentifier = id,
                PreparationOnly = preparationOnly, AuthToken = Guid.NewGuid().ToString(),
                FleetInstallation = Guid.NewGuid().ToString(), FleetSecret = Guid.NewGuid().ToString() };
        }
        const string origin = "https://fixture.invalid";
        var first = Profile(origin);
        var second = Profile(origin);
        await fixture.Journal.SaveAsync(first);
        await fixture.Journal.SaveAsync(Profile("https://other.invalid"));
        var readOnly = Profile(origin, preparationOnly: true);
        readOnly.FleetSecret = null;
        await fixture.Journal.SaveAsync(readOnly);
        await fixture.Journal.SaveAsync(second);
        await fixture.Journal.SaveAutoSyncPreferencesAsync(true, 17);
        const string workspaceA = "8:dataset:9@2";
        const string workspaceB = "8:dataset:10@4";
        var originalScope = SqliteSettingsRepository.InvoiceScope(first.WithCommercialWorkspace(workspaceA));
        var original = fixture.Journal.StartAccountingAttempt(new LedgerAttempt(originalScope, Guid.Empty,
            workspaceA, 8, 31, 2, 101, 1, "fixture-digest", Stage: LedgerStage.ReportPending));
        Assert.NotNull(original);
        var secondScope = SqliteSettingsRepository.InvoiceScope(second.WithCommercialWorkspace(workspaceB));
        Assert.NotNull(fixture.Journal.StartAccountingAttempt(new LedgerAttempt(secondScope, Guid.Empty,
            workspaceB, 8, 32, 4, 102, 1, "second-fixture-digest", Stage: LedgerStage.ReportPending)));

        var restarted = fixture.Reopen();
        var selected = await restarted.GetAsync();
        var background = Assert.Single(await restarted.ReadOtherFleetCompaniesAsync(selected));
        Assert.Equal(first.TallyCompanyIdentifier, background.TallyCompanyIdentifier);
        Assert.Equal(first.FleetInstallation, background.FleetInstallation);
        Assert.Equal(first.AuthToken, background.AuthToken);
        Assert.True(background.AutoSyncEnabled);
        Assert.Equal(17, background.AutoSyncIntervalMinutes);
        Assert.Equal(second.TallyCompanyIdentifier, (await restarted.GetAsync()).TallyCompanyIdentifier);
        var invoiceWorker = new TallyInvoiceSyncService(fixture.Backend, restarted, Mock.Of<IFileLogger>());
        background.InstalledOptionalSales = selected.InstalledOptionalSales = true;
        Assert.True(invoiceWorker.HasPendingInstalledInvoiceReport(background.WithCommercialWorkspace(workspaceA)));
        Assert.True(invoiceWorker.HasPendingInstalledInvoiceReport(selected.WithCommercialWorkspace(workspaceB)));
        Assert.False(invoiceWorker.HasPendingInstalledInvoiceReport(background.WithCommercialWorkspace("8:dataset:9@3")));
        Assert.False(invoiceWorker.HasPendingInstalledInvoiceReport(selected.WithCommercialWorkspace(workspaceA)));
    }

    [Fact]
    public async Task SameNativeGuidKeepsSeparateProtectedProfilesAndJournalsAfterRestart()
    {
        using var fixture = new JournalFixture(new PairingTransport());
        const string origin = "https://fixture.invalid";
        var native = Guid.NewGuid().ToString("D");
        const string endpoint = "http://127.0.0.1:9000";
        var original = new ConnectionSettings { BackendUrl = origin, PairedCompanyIdentifier = native,
            TallyCompanyIdentifier = native, CompanyName = "Original", TallyXmlUrl = endpoint, AuthToken = "original-token",
            FleetInstallation = Guid.NewGuid().ToString(), FleetSecret = "original-secret" };
        var successor = new ConnectionSettings { BackendUrl = origin, PairedCompanyIdentifier = native,
            TallyCompanyIdentifier = native, CompanyName = "Successor", TallyXmlUrl = endpoint, AuthToken = "successor-token",
            FleetInstallation = Guid.NewGuid().ToString(), FleetSecret = "successor-secret",
            SuccessorRuntime = new(Guid.NewGuid(), endpoint, @"C:\Test\Successor", "7.1",
                new DateOnly(2027, 4, 1), new DateOnly(2027, 4, 1)) };
        await fixture.Journal.SaveAsync(original);
        await fixture.Journal.SaveAsync(successor);
        var restarted = fixture.Reopen();
        var selected = await restarted.GetAsync();
        Assert.Equal(successor.SuccessorRuntime, selected.SuccessorRuntime);
        Assert.Equal("successor-token", selected.AuthToken);
        var retained = Assert.Single(await restarted.ReadOtherFleetCompaniesAsync(selected));
        Assert.Equal("original-secret", retained.FleetSecret);
        Assert.Null(retained.SuccessorRuntime);
        Assert.NotEqual(SqliteSettingsRepository.InvoiceScope(retained.WithCommercialWorkspace("8:dataset:9@2")),
            SqliteSettingsRepository.InvoiceScope(selected.WithCommercialWorkspace("8:dataset:10@4")));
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
        public string Root => _path;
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
        public string AdminWorkspace { get; set; } = "dataset:2@3";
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
                return JsonResponse(new { company_id = 1, workspace = AdminWorkspace });
            }
            if (path == "/api/auth/logout/")
            {
                AdminRequests.Add(path);
                Assert.Equal(HttpMethod.Post, request.Method);
                Assert.Equal("fixture-admin-session", request.Headers.Authorization?.Parameter);
                Assert.False(request.Headers.Contains("X-Tally-Installation-Key"));
                return new(HttpStatusCode.NoContent);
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
