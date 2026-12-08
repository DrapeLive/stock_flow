using Microsoft.Data.Sqlite;
using StockFlowTallyAgent.Core.Models;
using StockFlowTallyAgent.Infrastructure.Data;
using StockFlowTallyAgent.Infrastructure.Logging;

namespace StockFlowTallyAgent.Tests;

public class SqliteSettingsRepositoryTests
{
    [Fact]
    public async Task SavesSettingsAndLogs()
    {
        var directory = Path.Combine(Path.GetTempPath(), "StockFlowTallyAgentTests", Guid.NewGuid().ToString("N"));
        try
        {
            var repository = new SqliteSettingsRepository(
                Path.Combine(directory, "agent.db"),
                new FileLogger(Path.Combine(directory, "logs", "agent.log")));

            await repository.SaveAsync(new ConnectionSettings { Dsn = "TallyDSN", CompanyName = "Test Co", ApiKey = "sfk_test_secret" });
            var settings = await repository.GetAsync();

            Assert.Equal("TallyDSN", settings.Dsn);
            Assert.Equal("Test Co", settings.CompanyName);
            Assert.Equal("sfk_test_secret", settings.ApiKey);

            using var conn = new SqliteConnection($"Data Source={Path.Combine(directory, "agent.db")}");
            conn.Open();
            using var cmd = conn.CreateCommand();
            cmd.CommandText = "SELECT value FROM settings WHERE key = 'connection';";
            var json = cmd.ExecuteScalar() as string;
            Assert.DoesNotContain("ApiKey", json ?? string.Empty);

            await repository.AddLogAsync(new SyncLogEntry
            {
                Action = "Sync",
                Success = true,
                RecordCount = 3,
                Message = "ok"
            });
            var logs = await repository.GetLogsAsync();

            var log = Assert.Single(logs);
            Assert.Equal("Sync", log.Action);
            Assert.True(log.Success);
            Assert.Equal(3, log.RecordCount);
        }
        finally
        {
            SqliteConnection.ClearAllPools();
            if (Directory.Exists(directory))
            {
                Directory.Delete(directory, true);
            }
        }
    }

    [Fact]
    public async Task SyncPreferencesSurviveAConcurrentConnectionSnapshotSave()
    {
        var directory = Directory.CreateTempSubdirectory("StockFlowScheduleTest-");
        try
        {
            var database = Path.Combine(directory.FullName, "agent.db");
            var logger = new FileLogger(Path.Combine(directory.FullName, "agent.log"));
            var repository = new SqliteSettingsRepository(database, logger);
            var original = await repository.GetAsync();
            Assert.False(original.AutoSyncEnabled);
            Assert.Equal(30, original.AutoSyncIntervalMinutes);

            await repository.SaveAutoSyncPreferencesAsync(true, 15);
            original.CompanyName = "Test company";
            await repository.SaveAsync(original);
            var reopened = new SqliteSettingsRepository(database, logger);
            var saved = await reopened.GetAsync();
            Assert.True(saved.AutoSyncEnabled);
            Assert.Equal(15, saved.AutoSyncIntervalMinutes);
            Assert.Equal("Test company", saved.CompanyName);

            await Assert.ThrowsAsync<ArgumentOutOfRangeException>(() => reopened.SaveAutoSyncPreferencesAsync(false, 0));
            Assert.True((await reopened.GetAsync()).AutoSyncEnabled);
            await reopened.SaveAutoSyncPreferencesAsync(false, 20);
            Assert.False((await reopened.GetAsync()).AutoSyncEnabled);
        }
        finally
        {
            SqliteConnection.ClearAllPools();
            directory.Delete(recursive: true);
        }
    }

    [Fact]
    public async Task CapsOversizedMessagesHtmlPagesAndPrunesOldEntries()
    {
        var directory = Path.Combine(Path.GetTempPath(), "StockFlowTallyAgentTests", Guid.NewGuid().ToString("N"));
        try
        {
            var repository = new SqliteSettingsRepository(
                Path.Combine(directory, "agent.db"),
                new FileLogger(Path.Combine(directory, "logs", "agent.log")));

            var baseTime = new DateTime(2026, 1, 1, 0, 0, 0, DateTimeKind.Utc);
            var total = SqliteSettingsRepository.MaxLogRows + 10;
            for (var i = 0; i < total; i++)
            {
                string message;
                if (i == total - 1)
                    message = "<!DOCTYPE html><html><body>" + new string('z', 50_000) + "</body></html>";
                else if (i == 50)
                    message = new string('m', 10_000);
                else
                    message = $"entry {i}";

                await repository.AddLogAsync(new SyncLogEntry
                {
                    Timestamp = baseTime.AddMinutes(i),
                    Action = "Sync",
                    Success = false,
                    RecordCount = 0,
                    Message = message
                });
            }

            var logs = await repository.GetLogsAsync(SqliteSettingsRepository.MaxLogRows + 50);

            // Retention: only the newest MaxLogRows entries survive.
            Assert.Equal(SqliteSettingsRepository.MaxLogRows, logs.Count);

            // Newest entry is the HTML page: stored without any HTML markup.
            var newest = logs[0];
            Assert.Equal(baseTime.AddMinutes(total - 1), newest.Timestamp);
            Assert.DoesNotContain("<", newest.Message);
            Assert.True(newest.Message.Length <= SqliteSettingsRepository.MaxMessageChars);

            // Arbitrary provider text and response payloads are never retained.
            Assert.All(logs, entry => Assert.Equal("Operation failed. See connector diagnostics.", entry.Message));
        }
        finally
        {
            SqliteConnection.ClearAllPools();
            if (Directory.Exists(directory))
            {
                Directory.Delete(directory, true);
            }
        }
    }
}
