using System.Net;
using System.Security.Cryptography;
using System.Text;
using Microsoft.Data.Sqlite;
using Moq;
using StockFlowTallyAgent.Core.Interfaces;
using StockFlowTallyAgent.Core.Models;
using StockFlowTallyAgent.Infrastructure.Data;
using StockFlowTallyAgent.Infrastructure.Http;

namespace StockFlowTallyAgent.Tests;

public class ConnectorBackendOriginTests
{
    [Theory]
    [InlineData("https://StockFlow.example/", "https://stockflow.example")]
    [InlineData("https://stockflow.example:443", "https://stockflow.example")]
    [InlineData("https://127.0.0.1:19445", "https://127.0.0.1:19445")]
    [InlineData("http://127.0.0.1:19445", null)]
    [InlineData("https://example.invalid/?", null)]
    [InlineData("https://example.invalid/#", null)]
    [InlineData("https://pass@example.invalid/", null)]
    [InlineData("https://example.invalid/a/..", null)]
    [InlineData("https://example.invalid\\", null)]
    [InlineData("example.invalid", null)]
    public void AcceptsOnlyAnHttpsOrigin(string url, string? expected) =>
        Assert.Equal(expected, ConnectorBackendOrigin.HttpsOrigin(url));

    [Theory]
    [InlineData(HttpStatusCode.Redirect, "application/json", true)]
    [InlineData(HttpStatusCode.OK, "text/html", true)]
    [InlineData(HttpStatusCode.OK, "application/json", false)]
    public async Task RejectsRedirectsAndIncompatibleEndpoints(HttpStatusCode status, string contentType, bool acceptsPost)
    {
        using var client = new HttpClient(new MetadataTransport(status, contentType, acceptsPost));
        await Assert.ThrowsAsync<InvalidOperationException>(() => ConnectorBackendOrigin.VerifyAsync(client, "https://fixture.invalid"));
    }

    [Fact]
    public async Task ChecksBothEndpointsWithoutCredentials()
    {
        var server = new MetadataTransport(HttpStatusCode.OK, "application/json", true);
        using var client = new HttpClient(server);
        await ConnectorBackendOrigin.VerifyAsync(client, "https://fixture.invalid");
        Assert.Equal(new[] { "/api/auth/login/", "/api/tally/connector/device-pairing/" }, server.Paths);
    }

    [Fact]
    public void ReusesOnlyTheExactExistingIsolatedProfile()
    {
        const string installed = "https://localhost:18443";
        const string selected = "https://localhost:19445";
        var root = Directory.CreateTempSubdirectory();
        try
        {
            var digest = Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(selected)));
            var isolated = root.CreateSubdirectory(Path.Combine("profiles", digest)).FullName;
            var configured = Path.Combine(root.FullName, "backends", digest);
            Assert.Equal(root.FullName, ConnectorBackendOrigin.ProfileDirectory(root.FullName, installed, installed));
            Assert.Equal(configured, ConnectorBackendOrigin.ProfileDirectory(root.FullName, selected, installed));
            File.WriteAllText(Path.Combine(isolated, "agent.db"), "");
            Assert.Equal(isolated, ConnectorBackendOrigin.ProfileDirectory(root.FullName, selected, installed));
            Assert.Equal(root.FullName, ConnectorBackendOrigin.ProfileDirectory(root.FullName, installed, installed));
            Directory.CreateDirectory(configured);
            File.WriteAllText(Path.Combine(configured, "agent.db"), "");
            Assert.Equal(configured, ConnectorBackendOrigin.ProfileDirectory(root.FullName, selected, installed));
        }
        finally { root.Delete(recursive: true); }
    }

    [Theory]
    [InlineData(2, false)] // Possible send
    [InlineData(5, false)] // Report pending
    [InlineData(6, true)]  // Acknowledged
    [InlineData(7, false)] // Review
    public async Task VerifierMoveFencesAnUnresolvedJournalWithoutChangingIt(int stage, bool idle)
    {
        var root = Directory.CreateTempSubdirectory();
        try
        {
            var path = Path.Combine(root.FullName, "agent.db");
            await using var writer = new SqliteConnection(new SqliteConnectionStringBuilder
            {
                DataSource = path, Pooling = false
            }.ToString());
            await writer.OpenAsync();
            await using var command = writer.CreateCommand();
            command.CommandText = """
                CREATE TABLE settings(key TEXT, value TEXT);
                CREATE TABLE ledger_execution(stage INTEGER);
                INSERT INTO ledger_execution VALUES ($stage);
                """;
            command.Parameters.AddWithValue("$stage", stage);
            await command.ExecuteNonQueryAsync();
            if (idle)
                await SqliteSettingsRepository.ReadVerifierProfileAsync(path, CancellationToken.None, requireIdleJournal: true);
            else
                await Assert.ThrowsAsync<InvalidOperationException>(() => SqliteSettingsRepository.ReadVerifierProfileAsync(
                    path, CancellationToken.None, requireIdleJournal: true));

            command.CommandText = "SELECT stage FROM ledger_execution";
            Assert.Equal((long)stage, await command.ExecuteScalarAsync());
        }
        finally { root.Delete(recursive: true); }
    }

    [Fact]
    public async Task OnlyTheOutgoingDrainCheckCanReadTheParkedEnrollment()
    {
        var root = Directory.CreateTempSubdirectory();
        var path = Path.Combine(root.FullName, "agent.db");
        try
        {
            var journal = new SqliteSettingsRepository(path, Mock.Of<IFileLogger>());
            await journal.SaveAsync(new ConnectionSettings
            {
                BackendUrl = "https://original.invalid",
                PairedCompanyIdentifier = Guid.NewGuid().ToString(),
                AuthToken = "original fixture enrollment",
                ApiKey = "fixture write credential"
            });
            await journal.SignOutAsync();
            var normal = await SqliteSettingsRepository.ReadVerifierProfileAsync(path, CancellationToken.None, requireIdleJournal: true);
            Assert.True(normal.SignedOut);
            Assert.Null(normal.AuthToken);
            var outgoing = await SqliteSettingsRepository.ReadVerifierProfileAsync(path, CancellationToken.None,
                readParkedEnrollmentForDrain: true);
            Assert.Equal("https://original.invalid", outgoing.BackendUrl);
            Assert.Equal("original fixture enrollment", outgoing.AuthToken);
            Assert.Null(outgoing.ApiKey);
            Assert.True((await journal.GetAsync()).SignedOut);
        }
        finally
        {
            using var pool = new SqliteConnection(new SqliteConnectionStringBuilder { DataSource = path }.ToString());
            SqliteConnection.ClearPool(pool);
            root.Delete(recursive: true);
        }
    }

    private sealed class MetadataTransport(HttpStatusCode status, string contentType, bool acceptsPost) : HttpMessageHandler
    {
        public List<string> Paths { get; } = [];

        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
        {
            Assert.Equal(HttpMethod.Options, request.Method);
            Assert.Null(request.Headers.Authorization);
            Assert.Null(request.Content);
            Assert.False(request.Headers.Contains("Cookie"));
            Assert.False(request.Headers.Contains("X-Api-Key"));
            Assert.False(request.Headers.Contains("X-Tally-Installation-Key"));
            Paths.Add(request.RequestUri!.AbsolutePath);
            var response = new HttpResponseMessage(status)
            {
                Content = new StringContent("{\"name\":\"Connector endpoint\"}", Encoding.UTF8, contentType)
            };
            if (acceptsPost) response.Content.Headers.Allow.Add("POST");
            return Task.FromResult(response);
        }
    }
}
