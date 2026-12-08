using System.Net;
using Microsoft.Data.Sqlite;
using Microsoft.Extensions.Logging.Abstractions;
using StockFlowTallyAgent.Core.Models;
using StockFlowTallyAgent.Infrastructure.Data;
using StockFlowTallyAgent.Infrastructure.Http;
using StockFlowTallyAgent.Infrastructure.Logging;

namespace StockFlowTallyAgent.Tests;

public class PhaseZeroSecurityTests
{
    private sealed class TestHandler(Func<HttpRequestMessage, Task<HttpResponseMessage>> handle)
        : HttpMessageHandler
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
            => handle(request);
    }

    [Theory]
    [InlineData("")]
    [InlineData("http://case-a.invalid")]
    [InlineData("https://synthetic:fixture@case-a.invalid")]
    [InlineData("https://case-a.invalid/?key=synthetic")]
    public async Task InvalidBackendUrlNeverSendsCredentials(string origin)
    {
        var client = new TallyBackendClient(new HttpClient(new TestHandler(_ =>
            throw new Xunit.Sdk.XunitException("Invalid origin must not reach the handler."))),
            NullLogger<TallyBackendClient>.Instance);
        await Assert.ThrowsAsync<InvalidOperationException>(() => client.ClaimInvoiceJobAsync(
            new ConnectionSettings { BackendUrl = origin, AuthToken = "synthetic-token" }));
    }

    [Fact]
    public async Task ReportIncludesOnlyItsOwnClaimAttemptAndDoesNotFollowRedirectResponse()
    {
        int requests = 0;
        var client = new TallyBackendClient(new HttpClient(new TestHandler(request =>
        {
            Interlocked.Increment(ref requests);
            Assert.Equal("3", Assert.Single(request.Headers.GetValues("X-Tally-Claim-Attempt")));
            Assert.Equal("case-a.invalid", request.RequestUri!.Host);
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.TemporaryRedirect)
            {
                Headers = { Location = new Uri("https://case-b.invalid") },
            });
        })), NullLogger<TallyBackendClient>.Instance);
        var stored = new ConnectionSettings { BackendUrl = "https://case-a.invalid" };
        await Assert.ThrowsAsync<InvalidOperationException>(() =>
            client.ReportInvoiceJobAsync(stored.WithClaimAttempt(3), 1, "NEEDS_REVIEW"));
        Assert.Equal(1, requests);
        Assert.Equal(0, stored.ClaimAttempt);
    }

    [Fact]
    public async Task FailedMigrationLeavesLegacyCredentialsAndNoPartialProtectionRows()
    {
        Assert.True(OperatingSystem.IsWindows(), "Run this DPAPI regression on Windows.");
        var directory = Directory.CreateTempSubdirectory("stockflow-phase0b-credential-");
        var db = Path.Combine(directory.FullName, "fixture.db");
        var logger = new FileLogger(Path.Combine(directory.FullName, "fixture.log"));
        try
        {
            var repository = new SqliteSettingsRepository(db, logger);
            using var connection = new SqliteConnection(new SqliteConnectionStringBuilder { DataSource = db }.ToString());
            connection.Open();
            using var command = connection.CreateCommand();
            const string fixture = """{"AuthToken":"synthetic-token","ApiKey":"synthetic-key"}""";
            command.CommandText = """
                INSERT INTO settings VALUES ('connection', $legacy);
                CREATE TRIGGER fail_protection BEFORE INSERT ON settings WHEN NEW.key = 'auth_token'
                BEGIN SELECT RAISE(ABORT, 'synthetic failure'); END;
                """;
            command.Parameters.AddWithValue("$legacy", fixture);
            await command.ExecuteNonQueryAsync();
            await Assert.ThrowsAsync<SqliteException>(() => repository.GetAsync());
            command.CommandText = "SELECT count(*) FROM settings;";
            Assert.Equal(1L, (long)(await command.ExecuteScalarAsync())!);
            command.CommandText = "SELECT value FROM settings WHERE key = 'connection';";
            Assert.Equal(fixture, (string?)await command.ExecuteScalarAsync());
            command.CommandText = "DROP TRIGGER fail_protection; INSERT INTO settings VALUES ('auth_token', 'invalid-dpapi');";
            await command.ExecuteNonQueryAsync();
            await Assert.ThrowsAsync<InvalidOperationException>(() => repository.GetAsync());
            command.CommandText = "SELECT value FROM settings WHERE key = 'connection';";
            Assert.Equal(fixture, (string?)await command.ExecuteScalarAsync());
        }
        finally
        {
            SqliteConnection.ClearAllPools();
            directory.Delete(recursive: true);
        }
    }

    [Fact]
    public async Task ConcurrentSettingsReadsNeverMixCredentialGenerations()
    {
        Assert.True(OperatingSystem.IsWindows(), "Run this DPAPI regression on Windows.");
        var directory = Directory.CreateTempSubdirectory("stockflow-phase0b-settings-");
        try
        {
            var repository = new SqliteSettingsRepository(Path.Combine(directory.FullName, "fixture.db"),
                new FileLogger(Path.Combine(directory.FullName, "fixture.log")));
            static ConnectionSettings Fixture(string version) => new()
            {
                CompanyName = version, AuthToken = $"synthetic-token-{version}", ApiKey = $"synthetic-key-{version}",
            };
            await repository.SaveAsync(Fixture("start"));
            using var ready = new Barrier(2);
            var writer = Task.Run(async () =>
            {
                Assert.True(ready.SignalAndWait(TimeSpan.FromSeconds(5)));
                for (int i = 0; i < 12; i++) await repository.SaveAsync(Fixture(i.ToString()));
            });
            var reader = Task.Run(async () =>
            {
                Assert.True(ready.SignalAndWait(TimeSpan.FromSeconds(5)));
                for (int i = 0; i < 12; i++)
                {
                    var settings = await repository.GetAsync();
                    Assert.Equal($"synthetic-token-{settings.CompanyName}", settings.AuthToken);
                    Assert.Equal($"synthetic-key-{settings.CompanyName}", settings.ApiKey);
                }
            });
            await Task.WhenAll(writer, reader);
        }
        finally
        {
            SqliteConnection.ClearAllPools();
            directory.Delete(recursive: true);
        }
    }

    [Theory]
    [InlineData("Sales")]
    [InlineData("Purchase")]
    [InlineData("Receipt")]
    [InlineData("Payment")]
    [InlineData("Journal")]
    public async Task VoucherTransportHoldsAllCreates(string voucherType)
    {
        int sends = 0;
        var source = new XmlTallyDataSource(new HttpClient(new TestHandler(_ =>
        {
            Interlocked.Increment(ref sends);
            return Task.FromResult(new HttpResponseMessage(HttpStatusCode.OK));
        })));
        string envelope = $"<ENVELOPE><BODY><VOUCHER VCHTYPE=\"{voucherType}\"/></BODY></ENVELOPE>";
        await Assert.ThrowsAsync<InvalidOperationException>(() => source.ImportVoucherAsync("http://fixture.invalid", envelope));
        await Assert.ThrowsAsync<InvalidOperationException>(() => source.ImportLedgerAsync("http://fixture.invalid", "<LEDGER/>"));
        Assert.Equal(0, sends);
    }

    [Fact]
    public async Task ConcurrentRequestsKeepSeparateAuthentication()
    {
        var ready = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        int seen = 0;
        var client = new TallyBackendClient(new HttpClient(new TestHandler(async request =>
        {
            if (Interlocked.Increment(ref seen) == 2)
                ready.TrySetResult();
            await ready.Task.WaitAsync(TimeSpan.FromSeconds(5));
            if (request.RequestUri!.Host == "case-a.invalid")
            {
                Assert.Equal("synthetic-token", request.Headers.Authorization?.Parameter);
                Assert.False(request.Headers.Contains("X-Api-Key"));
            }
            else
            {
                Assert.Null(request.Headers.Authorization);
                Assert.Equal("synthetic-key", Assert.Single(request.Headers.GetValues("X-Api-Key")));
            }
            return new HttpResponseMessage(HttpStatusCode.OK) { Content = new StringContent("{\"job\":null}") };
        })), NullLogger<TallyBackendClient>.Instance);
        await Task.WhenAll(
            client.ClaimInvoiceJobAsync(new ConnectionSettings
            {
                BackendUrl = "https://case-a.invalid", AuthToken = "synthetic-token",
                TallyCompanyIdentifier = "fixture-a",
            }),
            client.ClaimInvoiceJobAsync(new ConnectionSettings
            {
                BackendUrl = "https://case-b.invalid", ApiKey = "synthetic-key",
                TallyCompanyIdentifier = "fixture-b",
            }));
        Assert.Equal(2, seen);
    }

    [Fact]
    public async Task LegacySettingsMigrateWithoutPersistingPlaintextAndLogsOmitPayloads()
    {
        Assert.True(OperatingSystem.IsWindows(), "Run this DPAPI regression on Windows.");
        var directory = Directory.CreateTempSubdirectory("stockflow-phase0-credential-");
        var db = Path.Combine(directory.FullName, "fixture.db");
        var log = Path.Combine(directory.FullName, "fixture.log");
        var logger = new FileLogger(log);
        try
        {
            var repository = new SqliteSettingsRepository(db, logger);
            string connectionString = new SqliteConnectionStringBuilder { DataSource = db }.ToString();
            using var connection = new SqliteConnection(connectionString);
            connection.Open();
            using var command = connection.CreateCommand();
            command.CommandText = "INSERT INTO settings VALUES ('connection', $legacy);";
            command.Parameters.AddWithValue("$legacy", """
                {"AuthToken":"synthetic-plaintext-token","ApiKey":"synthetic-plaintext-key",
                 "ConnectionString":"DSN=fixture;PWD=synthetic-plaintext-odbc",
                 "BackendUrl":"https://case-a.invalid"}
                """);
            await command.ExecuteNonQueryAsync();
            var first = await repository.GetAsync();
            var second = await repository.GetAsync();
            Assert.Equal("synthetic-plaintext-token", first.AuthToken);
            Assert.Equal(first.AuthToken, second.AuthToken);
            Assert.Equal(first.ApiKey, second.ApiKey);
            Assert.Equal(first.ConnectionString, second.ConnectionString);
            command.CommandText = "SELECT count(*) FROM settings WHERE value LIKE '%synthetic-plaintext%';";
            Assert.Equal(0L, (long)(await command.ExecuteScalarAsync())!);
            logger.Error("Synthetic operation failed", new InvalidOperationException("synthetic-plaintext-token"));
            Assert.DoesNotContain("synthetic-plaintext-token", await File.ReadAllTextAsync(log));
            await repository.AddLogAsync(new SyncLogEntry
            {
                Action = "fixture", Success = false, Message = "<XML>synthetic-plaintext-token</XML>",
            });
            Assert.DoesNotContain("synthetic-plaintext-token", Assert.Single(await repository.GetLogsAsync()).Message);
        }
        finally
        {
            SqliteConnection.ClearAllPools();
            directory.Delete(recursive: true);
        }
    }
}
