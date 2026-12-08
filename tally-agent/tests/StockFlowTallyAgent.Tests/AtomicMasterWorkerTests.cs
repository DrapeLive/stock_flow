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

    private sealed class Transport(Func<HttpRequestMessage, CancellationToken, Task<HttpResponseMessage>> send) : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct) => send(request, ct);
    }

    private static HttpResponseMessage Reply(string json) => new(HttpStatusCode.OK) { Content = new StringContent(json) };
}
