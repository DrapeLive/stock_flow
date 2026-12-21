using System.Text;
using Microsoft.Data.Sqlite;
using StockFlowTallyAgent.Infrastructure.Data;
using StockFlowTallyAgent.Infrastructure.Logging;

namespace StockFlowTallyAgent.Tests;

public class ConnectorDatabaseTests
{
    private const string Marker = "synthetic-connector-durable-receipt-checkpoint";

    [Theory]
    [InlineData(false)]
    [InlineData(true)]
    public async Task MigratesLegacyProfileAndRetainsItsRowsAndSequence(bool committedWal)
    {
        var root = Directory.CreateTempSubdirectory();
        var path = Path.Combine(root.FullName, "agent.db");
        try
        {
            var source = committedWal ? Path.Combine(root.FullName, "legacy-source.db") : path;
            using (var legacy = new SqliteConnection($"Data Source={source};Pooling=False"))
            {
                legacy.Open();
                using var sql = legacy.CreateCommand();
                if (committedWal)
                {
                    sql.CommandText = "PRAGMA journal_mode=WAL; PRAGMA wal_autocheckpoint=0;";
                    sql.ExecuteNonQuery();
                }
                sql.CommandText = """
                    PRAGMA user_version=21;
                    PRAGMA application_id=222;
                    CREATE TABLE settings (key TEXT PRIMARY KEY, value TEXT NOT NULL);
                    INSERT INTO settings VALUES ('connection', '{"CompanyName":"Migrated test company"}');
                    CREATE TABLE recovery_fixture(id INTEGER PRIMARY KEY AUTOINCREMENT, payload TEXT NOT NULL);
                    INSERT INTO recovery_fixture VALUES (7, $marker);
                    INSERT INTO recovery_fixture VALUES (15, 'older receipt');
                    DELETE FROM recovery_fixture WHERE id=15;
                    """;
                sql.Parameters.AddWithValue("$marker", Marker);
                sql.ExecuteNonQuery();
                if (committedWal)
                {
                    foreach (var suffix in new[] { "", "-wal" })
                    {
                        using var snapshot = File.Open(source + suffix, FileMode.Open, FileAccess.Read, FileShare.ReadWrite);
                        using var copy = File.Open(path + suffix, FileMode.CreateNew, FileAccess.Write, FileShare.None);
                        snapshot.CopyTo(copy);
                    }
                }
            }
            File.WriteAllText(path + ".encrypted-migration", "interrupted staging file");
            var logger = new FileLogger(Path.Combine(root.FullName, "agent.log"));
            var repo = new SqliteSettingsRepository(path, logger);
            Assert.Equal("Migrated test company", (await repo.GetAsync()).CompanyName);
            using (var file = File.Open(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite))
            using (var reader = new StreamReader(file, Encoding.Latin1))
            {
                var contents = reader.ReadToEnd();
                Assert.DoesNotContain("SQLite format 3", contents);
                Assert.DoesNotContain(Marker, contents);
            }
            Assert.False(File.Exists(path + ".encrypted-migration"));
            Assert.False(File.Exists(path + "-wal"));

            using (var connection = ConnectorDatabase.OpenProfile(path))
            using (var sql = connection.CreateCommand())
            {
                sql.CommandText = "SELECT payload FROM recovery_fixture WHERE id=7;";
                Assert.Equal(Marker, sql.ExecuteScalar());
                sql.CommandText = "SELECT seq FROM sqlite_sequence WHERE name='recovery_fixture';";
                Assert.Equal(15L, sql.ExecuteScalar());
                sql.CommandText = "PRAGMA user_version;";
                Assert.Equal(21L, sql.ExecuteScalar());
                sql.CommandText = "PRAGMA application_id;";
                Assert.Equal(222L, sql.ExecuteScalar());
            }
            var keyPath = path + ".key.dpapi";
            File.Move(keyPath, keyPath + ".held");
            Assert.Throws<InvalidDataException>(() => new SqliteSettingsRepository(path, logger));
            Assert.False(File.Exists(keyPath));
            File.Move(keyPath + ".held", keyPath);
            Assert.Equal("Migrated test company", (await new SqliteSettingsRepository(path, logger).GetAsync()).CompanyName);
            SqliteConnection.ClearAllPools();
            File.Move(path, path + ".held");
            Assert.Throws<InvalidDataException>(() => new SqliteSettingsRepository(path, logger));
            Assert.False(File.Exists(path));
        }
        finally
        {
            SqliteConnection.ClearAllPools();
            root.Delete(recursive: true);
        }
    }

    [Theory]
    [InlineData("WAL", "-wal")]
    [InlineData("DELETE", "-journal")]
    public void DataPagesStayEncryptedInSidecars(string mode, string suffix)
    {
        var root = Directory.CreateTempSubdirectory();
        var path = Path.Combine(root.FullName, "agent.db");
        try
        {
            using var connection = ConnectorDatabase.Open(ConnectorDatabase.Prepare(path));
            using var sql = connection.CreateCommand();
            sql.CommandText = $"PRAGMA journal_mode={mode};";
            Assert.Equal(mode.ToLowerInvariant(), sql.ExecuteScalar());
            sql.CommandText = "CREATE TABLE fixture(payload TEXT); INSERT INTO fixture VALUES ($marker);";
            sql.Parameters.AddWithValue("$marker", Marker);
            sql.ExecuteNonQuery();
            using var transaction = connection.BeginTransaction();
            sql.Transaction = transaction;
            sql.CommandText = "UPDATE fixture SET payload='new synthetic value';";
            sql.ExecuteNonQuery();
            using var sidecar = File.Open(path + suffix, FileMode.Open, FileAccess.Read, FileShare.ReadWrite);
            using var reader = new StreamReader(sidecar, Encoding.Latin1);
            Assert.DoesNotContain(Marker, reader.ReadToEnd());
            sql.CommandText = "PRAGMA temp_store;";
            Assert.Equal(2L, sql.ExecuteScalar());
        }
        finally
        {
            SqliteConnection.ClearAllPools();
            root.Delete(recursive: true);
        }
    }
}
