using System.Security.Cryptography;
using Microsoft.Data.Sqlite;

namespace StockFlowTallyAgent.Infrastructure.Data;

internal static class ConnectorDatabase
{
    private const string KeySuffix = ".key.dpapi";
    private static readonly string[] SidecarSuffixes = ["-wal", "-shm", "-journal"];
    private static readonly Lazy<bool> Provider = new(() =>
    {
        SQLitePCL.Batteries_V2.Init();
        using var connection = new SqliteConnection("Data Source=:memory:");
        connection.Open();
        if (Run(connection, "PRAGMA cipher_version;") is not string version || !version.StartsWith("4.", StringComparison.Ordinal))
            throw new InvalidOperationException("SQLCipher 4 is required for connector storage.");
        return true;
    });

    internal static string Prepare(string path)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        using var migration = File.Open(path + ".encryption.lock", FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None);
        if (!File.Exists(path))
        {
            if (File.Exists(path + KeySuffix) || SidecarSuffixes.Any(suffix => File.Exists(path + suffix)))
                throw new InvalidDataException("The connector database is missing from an existing profile.");
            using var placeholder = File.Open(path, FileMode.CreateNew, FileAccess.Write, FileShare.None);
        }
        var legacy = IsLegacy(path);
        var key = ReadKey(path, create: legacy || new FileInfo(path).Length == 0 &&
            !SidecarSuffixes.Any(suffix => File.Exists(path + suffix)));
        if (legacy)
            Migrate(path, key);
        return ConnectionString(path, key, SqliteOpenMode.ReadWriteCreate, pooling: true);
    }

    internal static SqliteConnection OpenProfile(string path, SqliteOpenMode mode = SqliteOpenMode.ReadWrite) =>
        Open(ConnectionString(Path.GetFullPath(path), ReadKey(path, create: false), mode, pooling: false));

    internal static SqliteConnection Open(string connectionString)
    {
        _ = Provider.Value;
        var connection = new SqliteConnection(connectionString);
        try
        {
            connection.Open();
            using var configure = connection.CreateCommand();
            configure.CommandText = "PRAGMA temp_store=MEMORY; PRAGMA secure_delete=ON; PRAGMA synchronous=FULL;";
            configure.ExecuteNonQuery();
            if (!Equals(Run(connection, "PRAGMA temp_store;"), 2L))
                throw new InvalidOperationException("SQLite temporary data must stay in memory.");
            return connection;
        }
        catch
        {
            connection.Dispose();
            throw;
        }
    }

    private static string ConnectionString(string path, string key, SqliteOpenMode mode, bool pooling) =>
        new SqliteConnectionStringBuilder { DataSource = path, Password = key, Mode = mode, Pooling = pooling }.ToString();

    private static bool IsLegacy(string path)
    {
        Span<byte> header = stackalloc byte[16];
        using var input = File.Open(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite);
        return input.Length >= header.Length && input.ReadAtLeast(header, header.Length) == header.Length &&
            header.SequenceEqual("SQLite format 3\0"u8);
    }

    private static string ReadKey(string path, bool create)
    {
        if (!OperatingSystem.IsWindows())
            throw new PlatformNotSupportedException("Connector storage requires Windows user-scoped DPAPI.");
        var keyPath = path + KeySuffix;
        var exists = File.Exists(keyPath);
        if (!exists && !create)
            throw new InvalidDataException("The connector storage key is missing. Restore its original Windows profile and key.");
        var key = exists ? ProtectedData.Unprotect(File.ReadAllBytes(keyPath), null, DataProtectionScope.CurrentUser)
            : RandomNumberGenerator.GetBytes(32);
        try
        {
            if (key.Length != 32)
                throw new InvalidDataException("The connector storage key is invalid.");
            if (!exists)
                StoreKey(keyPath, key);
            return Convert.ToHexString(key);
        }
        finally { CryptographicOperations.ZeroMemory(key); }
    }

    private static void StoreKey(string keyPath, byte[] key)
    {
        if (!OperatingSystem.IsWindows())
            throw new PlatformNotSupportedException("Connector storage requires Windows user-scoped DPAPI.");
        var pending = keyPath + ".pending";
        try
        {
            using (var output = File.Open(pending, FileMode.Create, FileAccess.Write, FileShare.None))
            {
                output.Write(ProtectedData.Protect(key, null, DataProtectionScope.CurrentUser));
                output.Flush(flushToDisk: true);
            }
            File.Move(pending, keyPath);
        }
        finally { File.Delete(pending); }
    }

    private static void Migrate(string path, string key)
    {
        var staged = path + ".encrypted-migration";
        try
        {
            DeleteStaged(staged);
            using (File.Open(staged, FileMode.CreateNew, FileAccess.Write, FileShare.None)) { }
            using (var source = Open(ConnectionString(path, "", SqliteOpenMode.ReadWrite, pooling: false)))
            {
                if (!Equals(Run(source, "PRAGMA journal_mode=DELETE;"), "delete"))
                    throw new InvalidOperationException("Close other connector processes before migrating storage.");
                Run(source, "PRAGMA locking_mode=EXCLUSIVE;");
                using var export = source.CreateCommand();
                export.CommandText = "ATTACH DATABASE $path AS encrypted KEY $key;";
                export.Parameters.AddWithValue("$path", staged);
                export.Parameters.AddWithValue("$key", key);
                export.ExecuteNonQuery();
                using (var transaction = source.BeginTransaction(deferred: false))
                {
                    var version = Convert.ToInt32(Run(source, "PRAGMA main.user_version;", transaction));
                    var application = Convert.ToInt32(Run(source, "PRAGMA main.application_id;", transaction));
                    var autoVacuum = Convert.ToInt32(Run(source, "PRAGMA main.auto_vacuum;", transaction));
                    Run(source, FormattableString.Invariant($"PRAGMA encrypted.auto_vacuum={autoVacuum};"), transaction);
                    Run(source, "SELECT sqlcipher_export('encrypted');", transaction);
                    Run(source, FormattableString.Invariant($"PRAGMA encrypted.user_version={version};"), transaction);
                    Run(source, FormattableString.Invariant($"PRAGMA encrypted.application_id={application};"), transaction);
                    VerifyRows(source, transaction);
                    transaction.Commit();
                }
                Run(source, "DETACH DATABASE encrypted;");
                using var encrypted = Open(ConnectionString(staged, key, SqliteOpenMode.ReadOnly, pooling: false));
                if (IsLegacy(staged) || Run(encrypted, "PRAGMA cipher_integrity_check;") is not null ||
                    !Equals(Run(encrypted, "PRAGMA integrity_check;"), "ok"))
                    throw new InvalidDataException("The migrated connector database failed encryption or integrity verification.");
            }
            if (SidecarSuffixes.Any(suffix => File.Exists(path + suffix)))
                throw new InvalidDataException("Legacy SQLite sidecars are still present. The original database was retained.");
            File.Replace(staged, path, destinationBackupFileName: null);
        }
        finally { DeleteStaged(staged); }
    }

    private static void VerifyRows(SqliteConnection source, SqliteTransaction transaction)
    {
        using var list = source.CreateCommand();
        list.Transaction = transaction;
        list.CommandText = "SELECT name FROM main.sqlite_schema WHERE type='table';";
        var tables = new List<string>();
        using (var reader = list.ExecuteReader())
            while (reader.Read()) tables.Add(reader.GetString(0));
        foreach (var name in tables)
        {
            var table = "\"" + name.Replace("\"", "\"\"") + "\"";
            if (!Equals(Run(source, $"SELECT count(*) FROM main.{table};", transaction),
                    Run(source, $"SELECT count(*) FROM encrypted.{table};", transaction)) ||
                Run(source, $"SELECT COUNT(*) FROM (SELECT * FROM main.{table} EXCEPT SELECT * FROM encrypted.{table});", transaction) is not 0L ||
                Run(source, $"SELECT COUNT(*) FROM (SELECT * FROM encrypted.{table} EXCEPT SELECT * FROM main.{table});", transaction) is not 0L)
                throw new InvalidDataException("The encrypted copy does not match the legacy connector data.");
        }
    }

    private static void DeleteStaged(string staged)
    {
        File.Delete(staged);
        foreach (var suffix in SidecarSuffixes)
            File.Delete(staged + suffix);
    }

    private static object? Run(SqliteConnection connection, string sql, SqliteTransaction? transaction = null)
    {
        using var command = connection.CreateCommand();
        command.Transaction = transaction;
        command.CommandText = sql;
        return command.ExecuteScalar();
    }
}
