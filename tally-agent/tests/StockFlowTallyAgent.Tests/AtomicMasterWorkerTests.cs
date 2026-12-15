using System.Net;
using System.Net.Http;
using System.Text.Json;
using System.Xml.Linq;
using Microsoft.Extensions.Logging.Abstractions;
using Moq;
using StockFlowTallyAgent.Core.Interfaces;
using StockFlowTallyAgent.Core.Models;
using StockFlowTallyAgent.Infrastructure.Data;
using StockFlowTallyAgent.Infrastructure.Http;
using StockFlowTallyAgent.Infrastructure.Sync;

namespace StockFlowTallyAgent.Tests;

public class AtomicMasterWorkerTests
{
    private static readonly Guid Company = Guid.Parse("8e000000-0000-0000-0000-000000000001");
    private static readonly Guid Group = Guid.Parse("8e000000-0000-0000-0000-000000000002");
    private const string Endpoint = "http://127.0.0.1:18949";
    private const string Origin = "http://127.0.0.1:18014";
    private const string Profile = "TALLY_XML_CUSTOMERS_V1";

    private static ConnectionSettings Settings() => new()
    {
        BackendUrl = Origin, TallyXmlUrl = Endpoint, TallyCompanyIdentifier = Company.ToString("D"),
        AgentIdentifier = "fixture", AuthToken = "fixture", FleetInstallation = "fixture-device",
        FleetSecret = "fixture-key",
    };

    [Theory]
    [InlineData(1)]
    [InlineData(20)]
    [InlineData(21)]
    [InlineData(121)]
    public void ChangedLedgerProofsResumeByFingerprintAndRevisionWithBoundedPages(int count)
    {
        var keys = Enumerable.Range(1, count).Select(i => $"{Company:D}-{i:x8}").ToArray();
        var rows = keys.Select(identity => JsonSerializer.SerializeToElement(new
        {
            identity, marker = 0, operation = "UPSERT", data = new { external_id = identity, name = "Renamed" },
        })).ToArray();
        var edits = rows.ToDictionary(row => row.GetProperty("identity").GetString()!,
            row => MasterCaptureSync.Hash(row.GetProperty("data")));
        var revisions = keys.Select((identity, i) => (identity, revision: new LedgerRevision((uint)i + 1, 9)))
            .ToDictionary(row => row.identity, row => row.revision);
        var proofs = revisions.ToDictionary(pair => pair.Key, pair => new CachedLedgerObservation(edits[pair.Key],
            new(pair.Value.MasterId, pair.Value.AlterId, new() { ["name"] = "Renamed" })));
        var directory = Path.Combine(Path.GetTempPath(), "StockFlowLedgerVerificationTests", Guid.NewGuid().ToString("N"));
        var path = Path.Combine(directory, "agent.db");
        try
        {
            var repository = new SqliteSettingsRepository(path, Mock.Of<IFileLogger>());
            repository.SaveLedgerVerificationProgress("scope", proofs.Take(20).ToDictionary());
            var restored = new SqliteSettingsRepository(path, Mock.Of<IFileLogger>());
            var cached = restored.ReadLedgerVerificationProgress("scope");
            Assert.Empty(restored.ReadLedgerVerificationProgress("different-scope"));
            Assert.Equal(Math.Min(count, 20), MasterCaptureSync.CurrentLedgerVerification(edits, revisions, cached).Count);
            revisions[keys[0]] = revisions[keys[0]] with { AlterId = 10 };
            Assert.DoesNotContain(keys[0], MasterCaptureSync.CurrentLedgerVerification(edits, revisions, cached));
            revisions[keys[0]] = revisions[keys[0]] with { AlterId = 9 };
            edits[keys[0]] = new string('0', 64);
            Assert.DoesNotContain(keys[0], MasterCaptureSync.CurrentLedgerVerification(edits, revisions, cached));

            var window = new MasterSourceWindow(Company, Guid.NewGuid(), Guid.NewGuid(), DateTimeOffset.UtcNow,
                new Dictionary<string, MasterSourceComponent>
                {
                    ["ledgers"] = new("FINGERPRINT", 0, 0, rows.Length,
                        MasterCaptureSync.Hash(JsonSerializer.SerializeToElement(rows)), [new(0, true, rows)]),
                }, LedgerObservations: proofs.ToDictionary(pair => pair.Key, pair => pair.Value.Evidence));
            var (_, pages) = MasterCaptureSync.Prepare(window, JsonSerializer.SerializeToElement(new { }), actualFull: true);
            Assert.Equal((count + 19) / 20, pages.Count);
            Assert.Equal(count, pages.Sum(page => page.GetProperty("ledger_observations").EnumerateObject().Count()));
            Assert.All(pages, page => Assert.InRange(page.GetProperty("records").GetArrayLength(), 1, 20));
            Assert.True(pages[^1].GetProperty("terminal").GetBoolean());
        }
        finally
        {
            Microsoft.Data.Sqlite.SqliteConnection.ClearAllPools();
            Directory.Delete(directory, recursive: true);
        }
    }

    [Theory]
    [InlineData(true, true, true)]
    [InlineData(true, false, false)]
    [InlineData(false, true, false)]
    public async Task DueScheduleRequiresApprovedProfileAndRuntime(bool approved, bool runtime, bool expected)
    {
        var transport = new Transport((_, _) => Task.FromResult(Reply(JsonSerializer.Serialize(new
        {
            company_id = 8,
            workspace = "dataset:3@9",
            managed_fleet = true,
            approved_xml_master = approved,
            scheduled_master_refresh_due = true,
            manual_desktop_refresh = runtime ? new { data_directory = "fixture", provider_version = "fixture" } : null,
        }, new JsonSerializerOptions { DefaultIgnoreCondition = System.Text.Json.Serialization.JsonIgnoreCondition.WhenWritingNull }))));
        var backend = new TallyBackendClient(new HttpClient(transport), NullLogger<TallyBackendClient>.Instance);

        Assert.Equal(expected, (await backend.PinWorkspaceAsync(Settings())).ScheduledMasterRefreshDue);
    }

    [Fact]
    public async Task RefreshingPinnedWorkspaceSeesInvoiceReadyWithoutTheNextPoll()
    {
        var workspace = "dataset:3@9";
        var setupPending = true;
        var requests = 0;
        var transport = new Transport((_, _) =>
        {
            requests++;
            return Task.FromResult(Reply(JsonSerializer.Serialize(new
            {
                company_id = 8, workspace, managed_fleet = true, installed_optional_sales = true,
                invoice_setup_check_requested = setupPending, installed_optional_requested = !setupPending,
            })));
        });
        var backend = new TallyBackendClient(new HttpClient(transport), NullLogger<TallyBackendClient>.Instance);
        var pinned = await backend.PinWorkspaceAsync(Settings());
        Assert.True(pinned.InvoiceSetupCheckRequested);
        setupPending = false;
        Assert.Same(pinned, await backend.PinWorkspaceAsync(pinned));
        Assert.Equal(1, requests);

        var refreshed = await backend.PinWorkspaceAsync(pinned, refresh: true);
        Assert.False(refreshed.InvoiceSetupCheckRequested);
        Assert.True(refreshed.InstalledOptionalRequested);
        Assert.Equal(2, requests);
        workspace = "dataset:4@10";
        await Assert.ThrowsAsync<InvalidDataException>(() => backend.PinWorkspaceAsync(pinned, refresh: true));
    }

    [Fact]
    public async Task RegularApprovedXmlWorkerPublishesToDisposablePostgres()
    {
        var path = Environment.GetEnvironmentVariable("STOCKFLOW_PHASE13B2_ATOMIC_WORKER_FIXTURE");
        if (path is null) return;
        var f = JsonSerializer.Deserialize<PostgresFixture>(await File.ReadAllTextAsync(path))!;
        var origin = new Uri(f.Backend);
        Assert.True(OperatingSystem.IsWindows() && origin.IsLoopback && origin.Scheme == "http");
        XmlTallyDataSource.ResetTestEndpoints();
        var log = Mock.Of<IFileLogger>();
        var profile = new SqliteSettingsRepository(f.Profile, log);
        await profile.SaveAsync(new ConnectionSettings
        {
            BackendUrl = origin.GetLeftPart(UriPartial.Authority), TallyCompanyIdentifier = f.Company.ToString(),
            AgentIdentifier = f.Agent, AuthToken = f.Token, FleetInstallation = f.Installation,
            FleetSecret = f.InstallationKey, TallyXmlUrl = Endpoint,
        });
        var provider = new Mock<ITallyDataSource>(MockBehavior.Strict);
        using var http = new HttpClient(new LoopbackTrace(origin));
        var service = new TallySyncService(provider.Object, new TallyBackendClient(http, NullLogger<TallyBackendClient>.Instance), profile, log)
        {
            ApprovedXmlClient = address =>
            {
                Assert.Equal(Endpoint, address);
                return new HttpClient(new Transport(async (request, ct) =>
                {
                    var id = XDocument.Parse(await request.Content!.ReadAsStringAsync(ct)).Root!.Element("HEADER")!.Element("ID")!.Value;
                    return Reply(id switch
                    {
                        "StockFlowGroups" => $"<RESPONSE><GROUP RESERVEDNAME='Sundry Debtors'><NAME>Sundry Debtors</NAME><GUID>{f.Group}</GUID></GROUP></RESPONSE>",
                        "StockFlowLedgers" => "<RESPONSE><DATA><COLLECTION /></DATA></RESPONSE>",
                        _ => $"<RESPONSE><COMPANY><NAME>Fixture</NAME><GUID>{f.Company}</GUID></COMPANY></RESPONSE>",
                    });
                }));
            },
        };
        Assert.Contains("baseline published", await service.SyncNowAsync());
        provider.VerifyNoOtherCalls();
    }

    private sealed record PostgresFixture(string Backend, string Profile, Guid Company, Guid Group, string Token,
        string Agent, string Installation, string InstallationKey);

    private sealed class LoopbackTrace(Uri origin) : DelegatingHandler(new HttpClientHandler
        { UseProxy = false, AllowAutoRedirect = false })
    {
        protected override async Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
        {
            Assert.Equal(origin.GetLeftPart(UriPartial.Authority), request.RequestUri!.GetLeftPart(UriPartial.Authority));
            if (request.Content is { } body)
                await body.LoadIntoBufferAsync(); // The disposable WSGI listener requires a Content-Length.
            var reply = await base.SendAsync(request, ct);
            if (!reply.IsSuccessStatusCode)
            {
                using (reply)
                    throw new HttpRequestException($"{request.RequestUri.AbsolutePath}: {await reply.Content.ReadAsStringAsync(ct)}",
                        null, reply.StatusCode);
            }
            return reply;
        }
    }

    [Theory]
    [InlineData(false, false)]
    [InlineData(true, false)]
    [InlineData(true, true)]
    public async Task RegularWorkerUsesOnlyAdmittedAtomicStaging(bool approved, bool rejectSecondPage)
    {
        XmlTallyDataSource.ResetTestEndpoints();
        var group = new
        {
            identity = Group, marker = 0, operation = "UPSERT",
            data = new { external_id = Group, name = "Sundry Debtors", parent_external_id = "", path = "Sundry Debtors", depth = 0 },
        };
        var scope = new { endpoint = Endpoint, company_guid = Company, company = "Fixture", epoch = Group, profile = Profile,
            components = new { ledger_groups = new { count = 1, digest = MasterCaptureSync.Hash(JsonSerializer.SerializeToElement(new[] { group })) },
                ledgers = new { count = 0, digest = MasterCaptureSync.Hash(JsonSerializer.SerializeToElement(Array.Empty<int>())) } } };
        var actions = new List<string>();
        var pages = 0;
        using var backendTransport = new Transport(async (req, ct) =>
        {
            var path = req.RequestUri!.AbsolutePath;
            if (path.EndsWith("/workspace/"))
                return Reply(JsonSerializer.Serialize(new { company_id = 1, workspace = "dataset:2@4", managed_fleet = true, approved_xml_master = approved }));
            using var body = req.Content is null ? null : JsonDocument.Parse(await req.Content.ReadAsStringAsync(ct));
            if (path.EndsWith("/fleet/"))
            {
                var action = body!.RootElement.GetProperty("action").GetString()!;
                actions.Add(action);
                if (action == "start_master")
                {
                    Assert.True(body.RootElement.GetProperty("actual_master").GetBoolean());
                    Assert.Equal("lease", req.Headers.GetValues("X-Tally-Work-Lease").Single());
                    return Reply(JsonSerializer.Serialize(new { actual_master = scope }));
                }
                Assert.Equal("actual_master_scope", action);
                return Reply(JsonSerializer.Serialize(scope));
            }
            if (path.EndsWith("/sync-requests/"))
            {
                actions.Add("claim");
                return Reply("""{"found":true,"request":{"id":42,"status":"CLAIMED","lease":"lease"}}""");
            }
            if (path.EndsWith("/master-checkpoints/")) { actions.Add("checkpoints"); return Reply("{}"); }
            if (path.EndsWith("/start/"))
            {
                actions.Add("start");
                Assert.Equal(Profile, body!.RootElement.GetProperty("master_capture").GetProperty("profile").GetString());
                return Reply(JsonSerializer.Serialize(new { sync_id = body.RootElement.GetProperty("sync_id").GetGuid() }));
            }
            if (path.EndsWith("/master-pages/"))
            {
                actions.Add("stage");
                return new HttpResponseMessage(++pages == 2 && rejectSecondPage ? HttpStatusCode.Conflict : HttpStatusCode.OK)
                    { Content = new StringContent("{}") };
            }
            if (path.EndsWith("/finalize/")) { actions.Add("finalize"); return Reply("""{"status":"COMPLETED"}"""); }
            Assert.EndsWith("/report/", path);
            actions.Add("report");
            return Reply("{}");
        });
        var backend = new TallyBackendClient(new HttpClient(backendTransport), NullLogger<TallyBackendClient>.Instance);
        var provider = new Mock<ITallyDataSource>(MockBehavior.Strict);
        var reads = new List<string>();
        var service = new TallySyncService(provider.Object, backend, Mock.Of<ISettingsRepository>(), Mock.Of<IFileLogger>())
        {
            ApprovedXmlClient = address =>
            {
                Assert.Equal(Endpoint, address);
                return new HttpClient(new Transport(async (req, ct) =>
                {
                    var id = XDocument.Parse(await req.Content!.ReadAsStringAsync(ct)).Root!.Element("HEADER")!.Element("ID")!.Value;
                    reads.Add(id);
                    return Reply(id switch
                    {
                        "StockFlowGroups" => $"<RESPONSE><GROUP RESERVEDNAME='Sundry Debtors'><NAME>Sundry Debtors</NAME><GUID>{Group}</GUID></GROUP></RESPONSE>",
                        "StockFlowLedgers" => "<RESPONSE><DATA><COLLECTION /></DATA></RESPONSE>",
                        _ => $"<RESPONSE><COMPANY><NAME>Fixture</NAME><GUID>{Company}</GUID></COMPANY></RESPONSE>",
                    });
                }));
            },
        };
        var pinned = await backend.PinWorkspaceAsync(Settings());
        pinned.ProviderWindow = "original-window";
        var updates = new List<SyncProgress>();
        var progress = new Mock<IProgress<SyncProgress>>();
        progress.Setup(observer => observer.Report(It.IsAny<SyncProgress>())).Callback<SyncProgress>(updates.Add);
        if (!approved)
        {
            Assert.Contains("approves an atomic provider profile", await service.ProcessRefreshAsync(pinned, progress: progress.Object));
            Assert.Empty(actions);
            Assert.Empty(reads);
            Assert.Empty(updates);
        }
        else
        {
            if (rejectSecondPage)
                await Assert.ThrowsAsync<HttpRequestException>(() => service.ProcessRefreshAsync(pinned, progress: progress.Object));
            else
                Assert.Contains("baseline published", await service.ProcessRefreshAsync(pinned, progress: progress.Object));
            Assert.Contains(new SyncProgress("Reading Tally masters", 0, 1), updates);
            Assert.Contains(new SyncProgress("Reading Tally masters · ledger groups verified", 1, 1), updates);
            Assert.Contains(new SyncProgress("Uploading verified masters", 0, 1), updates);
            Assert.Contains(new SyncProgress("Uploading verified masters", 1, 1), updates);
            if (rejectSecondPage)
                Assert.DoesNotContain(updates, update => update.Published);
            else
                Assert.Equal(new SyncProgress("Publication confirmed", 1, 1, Published: true), updates[^1]);
            Assert.Contains("StockFlowLedgers", reads);
            Assert.Equal(rejectSecondPage ? ["actual_master_scope", "claim", "start_master", "checkpoints", "start", "stage", "stage"]
                : new[] { "actual_master_scope", "claim", "start_master", "checkpoints", "start", "stage", "stage", "finalize", "report" }, actions);
        }
        provider.VerifyNoOtherCalls();
    }

    [Theory]
    [InlineData(HttpStatusCode.OK, true)]
    [InlineData(HttpStatusCode.BadRequest, false)]
    public async Task OnlyAcknowledgedMasterHoldIsTerminal(HttpStatusCode finalizeStatus, bool acknowledged)
    {
        using var transport = new Transport(async (request, ct) =>
        {
            if (request.RequestUri!.AbsolutePath.EndsWith("/start/"))
            {
                using var payload = JsonDocument.Parse(await request.Content!.ReadAsStringAsync(ct));
                return Reply(JsonSerializer.Serialize(new { sync_id = payload.RootElement.GetProperty("sync_id").GetGuid() }));
            }
            Assert.EndsWith("/finalize/", request.RequestUri.AbsolutePath);
            return new HttpResponseMessage(finalizeStatus) { Content = new StringContent("""{"status":"FAILED"}""") };
        });
        using var http = new HttpClient(transport);
        var backend = new TallyBackendClient(http, NullLogger<TallyBackendClient>.Instance);
        var capture = new MasterSourceWindow(Company, Guid.NewGuid(), Guid.NewGuid(), DateTimeOffset.UtcNow,
            new Dictionary<string, MasterSourceComponent>());
        Task Publish() => MasterCaptureSync.PublishWindowAsync(backend, Settings(), capture, new(), new(),
            "TALLY_XML_LEDGER_ADDITIONS_V1", CancellationToken.None);

        if (acknowledged)
            await Assert.ThrowsAsync<MasterPublicationHeldException>(Publish);
        else
            await Assert.ThrowsAsync<InvalidOperationException>(Publish);
    }

    private sealed class Transport(Func<HttpRequestMessage, CancellationToken, Task<HttpResponseMessage>> send) : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct) => send(request, ct);
    }

    private static HttpResponseMessage Reply(string json) => new(HttpStatusCode.OK) { Content = new StringContent(json) };
}
