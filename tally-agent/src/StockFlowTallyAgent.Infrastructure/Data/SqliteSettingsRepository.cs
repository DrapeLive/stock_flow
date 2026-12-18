using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using Microsoft.Data.Sqlite;
using StockFlowTallyAgent.Core.Interfaces;
using StockFlowTallyAgent.Core.Models;
using StockFlowTallyAgent.Infrastructure.Sync;

namespace StockFlowTallyAgent.Infrastructure.Data;

public partial class SqliteSettingsRepository : ISettingsRepository
{
    /// <summary>Cap for stored activity messages so a single failure (for
    /// example a raw server page) can never make the history unreadable.</summary>
    public const int MaxMessageChars = 500;

    /// <summary>Retention: only the newest activity rows are kept.</summary>
    public const int MaxLogRows = 500;

    private readonly string _connectionString;
    private readonly string _databasePath;
    private readonly IFileLogger _logger;
    private const string AutoSyncPreferencesKey = "auto_sync_preferences";
    private const string ParkedEnrollment = "signed-out:";
    private sealed record AutoSyncPreferences(bool Enabled, int IntervalMinutes);

    public SqliteSettingsRepository(string databasePath, IFileLogger logger)
    {
        _logger = logger;
        _databasePath = Path.GetFullPath(databasePath);
        Directory.CreateDirectory(Path.GetDirectoryName(databasePath)!);
        _connectionString = new SqliteConnectionStringBuilder { DataSource = _databasePath }.ToString();
        Initialize();
    }

    private void Initialize()
    {
        using var conn = Open();
        using var transaction = conn.BeginTransaction(deferred: false);
        using var cmd = conn.CreateCommand();
        cmd.Transaction = transaction;
        cmd.CommandText = """
            CREATE TABLE IF NOT EXISTS settings (key TEXT PRIMARY KEY, value TEXT NOT NULL);
            CREATE TABLE IF NOT EXISTS ledger_verification_progress (
                slot INTEGER PRIMARY KEY CHECK (slot = 1), evidence TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS sync_logs (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                timestamp TEXT NOT NULL,
                action TEXT NOT NULL,
                success INTEGER NOT NULL,
                record_count INTEGER NOT NULL,
                message TEXT NOT NULL);
            """;
        cmd.ExecuteNonQuery();
        InitializeLedgerJournal(conn, transaction);
        transaction.Commit();
    }

    private SqliteConnection Open()
    {
        var conn = new SqliteConnection(_connectionString);
        conn.Open();
        using var command = conn.CreateCommand();
        command.CommandText = "PRAGMA secure_delete=ON; PRAGMA synchronous=FULL;";
        command.ExecuteNonQuery();
        return conn;
    }

    private static readonly (string Key, string Property)[] ProtectedSettings =
    [
        ("api_key", nameof(ConnectionSettings.ApiKey)),
        ("auth_token", nameof(ConnectionSettings.AuthToken)),
        ("fleet_secret", nameof(ConnectionSettings.FleetSecret)),
        ("odbc_connection", nameof(ConnectionSettings.ConnectionString)),
        ("odbc_dsn", nameof(ConnectionSettings.Dsn)),
        ("tally_xml_url", nameof(ConnectionSettings.TallyXmlUrl)),
        ("backend_url", nameof(ConnectionSettings.BackendUrl)),
        ("administrator_email", nameof(ConnectionSettings.AdministratorEmail)),
    ];

    public async Task<ConnectionSettings> GetAsync(CancellationToken ct = default)
    {
        using var conn = Open();
        var (settings, requiresMigration) = await ReadAsync(conn, null, ct);
        if (!requiresMigration)
            return settings;

        // Re-read under the write lock so migration cannot restore an older
        // credential over a concurrent settings update.
        using var transaction = conn.BeginTransaction(deferred: false);
        (settings, requiresMigration) = await ReadAsync(conn, transaction, ct);
        if (requiresMigration)
            await SaveAsync(conn, transaction, settings, ct);
        transaction.Commit();
        return settings;
    }

    internal static async Task<ConnectionSettings> ReadVerifierProfileAsync(string path, CancellationToken ct,
        bool requireIdleJournal = false, bool readParkedEnrollmentForDrain = false)
    {
        await using var connection = new SqliteConnection(new SqliteConnectionStringBuilder
        {
            DataSource = Path.GetFullPath(path), Mode = SqliteOpenMode.ReadOnly, Pooling = false
        }.ToString());
        await connection.OpenAsync(ct);
        using var command = connection.CreateCommand();
        command.CommandText = "PRAGMA trusted_schema=OFF; PRAGMA query_only=ON;";
        await command.ExecuteNonQueryAsync(ct);
        if (requireIdleJournal || readParkedEnrollmentForDrain)
        {
            command.CommandText = "SELECT 1 FROM ledger_execution WHERE stage <> $ack LIMIT 1";
            command.Parameters.AddWithValue("$ack", (int)LedgerStage.Acknowledged);
            if (await command.ExecuteScalarAsync(ct) is not null)
                throw new InvalidOperationException("Resolve the outstanding accounting journal in its original backend before changing the verifier.");
        }
        var (settings, requiresMigration) = await ReadAsync(connection, null, ct);
        // Verifier setup may check positive drain after Setup parked the old origin.
        // Only the elevated, outgoing status check requests this read.
        if (!requiresMigration && settings.SignedOut && readParkedEnrollmentForDrain)
            (settings, requiresMigration) = await ReadAsync(connection, null, ct, ParkedEnrollment);
        if (requiresMigration)
            throw new InvalidDataException("Open the Windows connector to update this profile before running financial verification.");
        return settings;
    }

    private static async Task<(ConnectionSettings Settings, bool RequiresMigration)> ReadAsync(
        SqliteConnection conn, SqliteTransaction? transaction, CancellationToken ct, string prefix = "")
    {
        using var cmd = conn.CreateCommand();
        cmd.Transaction = transaction;
        cmd.CommandText = """
            SELECT key, value FROM settings WHERE substr(key, 1, $size) = $prefix
                AND ($size > 0 OR (key NOT GLOB 'company:*' AND key NOT GLOB 'initial-finance:*'
                    AND key NOT GLOB 'signed-out:*'));
            """;
        cmd.Parameters.AddWithValue("$size", prefix.Length);
        cmd.Parameters.AddWithValue("$prefix", prefix);
        var entries = new Dictionary<string, string>();
        using (var reader = await cmd.ExecuteReaderAsync(ct))
        {
            while (await reader.ReadAsync(ct))
                entries[reader.GetString(0)[prefix.Length..]] = reader.GetString(1);
        }

        var node = entries.TryGetValue("connection", out var json) && !string.IsNullOrWhiteSpace(json)
            ? JsonNode.Parse(json)?.AsObject() ?? new JsonObject()
            : new JsonObject();
        var migrate = false;
        foreach (var (key, property) in ProtectedSettings)
        {
            migrate |= node.ContainsKey(property);
            if (!entries.TryGetValue(key, out var protectedValue))
                continue;
            if (protectedValue.Length == 0)
            {
                // A legacy empty API-key row can coexist with a usable JSON key.
                if (key != "api_key" || node[property] is null)
                    node[property] = null;
                continue;
            }

            var value = Unprotect(protectedValue);
            if (string.IsNullOrEmpty(value))
                throw new InvalidOperationException("Stored connector settings cannot be decrypted by the current Windows user.");
            node[property] = value;
        }
        var settings = node.Deserialize<ConnectionSettings>() ?? new ConnectionSettings();
        settings.BackendUrl ??= "";
        if (entries.TryGetValue(AutoSyncPreferencesKey, out var saved)
            && JsonSerializer.Deserialize<AutoSyncPreferences>(saved) is { } preferences)
        {
            settings.AutoSyncEnabled = !settings.SignedOut && preferences.Enabled;
            settings.AutoSyncIntervalMinutes = preferences.IntervalMinutes;
        }
        return (settings, migrate);
    }

    public Task SaveAsync(ConnectionSettings settings, CancellationToken ct = default) =>
        WriteActiveAsync(settings, ct, authorizedSignIn: false);

    internal Task ActivateEnrollmentAsync(ConnectionSettings settings, CancellationToken ct) =>
        WriteActiveAsync(settings, ct, authorizedSignIn: true);

    private async Task WriteActiveAsync(ConnectionSettings settings, CancellationToken ct, bool authorizedSignIn)
    {
        using var conn = Open();
        using var transaction = conn.BeginTransaction(deferred: false);
        if (!authorizedSignIn && (await ReadAsync(conn, transaction, ct)).Settings.SignedOut)
            throw new InvalidOperationException("Sign in as an administrator before changing the connector configuration.");
        await SaveAsync(conn, transaction, settings, ct);
        if (Guid.TryParse(settings.PairedCompanyIdentifier, out var company))
            await SaveAsync(conn, transaction, settings, ct, ProfilePrefix(company, settings.SuccessorRuntime));
        transaction.Commit();
        _logger.Info("Tally connection settings saved");
    }

    public async Task SignOutAsync(CancellationToken ct = default)
    {
        using var worker = TryEnterFleetWorker()
            ?? throw new InvalidOperationException("The connector is still finishing its current operation.");
        using var conn = Open();
        using var transaction = conn.BeginTransaction(deferred: false);
        var (active, _) = await ReadAsync(conn, transaction, ct);
        if (active.SignedOut) return;

        // Keep device enrollment available only to a future verified administrator.
        // The active row and normal worker reads have no credentials after this transaction.
        if (Guid.TryParse(active.PairedCompanyIdentifier, out _) && !string.IsNullOrWhiteSpace(active.AuthToken))
        {
            active.ApiKey = null;
            await SaveAsync(conn, transaction, active, ct, ParkedEnrollment);
        }
        await SaveAsync(conn, transaction, new ConnectionSettings
        {
            BackendUrl = active.BackendUrl,
            SignedOut = true,
            LedgerClaimsPaused = true,
            InvoiceClaimsPaused = true
        }, ct);
        transaction.Commit();
    }

    internal async Task<ConnectionSettings> ReadParkedEnrollmentAsync(CancellationToken ct)
    {
        using var conn = Open();
        var (saved, _) = await ReadAsync(conn, null, ct, ParkedEnrollment);
        return saved;
    }

    internal async Task<bool> HasRetainedEnrollmentHistoryAsync(CancellationToken ct)
    {
        using var connection = Open();
        using var command = connection.CreateCommand();
        command.CommandText = """
            SELECT 1 FROM ledger_execution
            UNION ALL SELECT 1 FROM ledger_verification_progress
            UNION ALL SELECT 1 FROM sync_logs
            UNION ALL SELECT 1 FROM settings WHERE key GLOB 'company:*' OR key GLOB 'initial-finance:*'
            LIMIT 1;
            """;
        return await command.ExecuteScalarAsync(ct) is not null;
    }

    internal async Task<ConnectionSettings> ReadCompanyAsync(Guid company, CancellationToken ct)
    {
        using var conn = Open();
        var (saved, _) = await ReadAsync(conn, null, ct, CompanyPrefix(company));
        return saved;
    }

    public async Task<IReadOnlyList<ConnectionSettings>> ReadOtherFleetCompaniesAsync(ConnectionSettings current,
        CancellationToken ct = default)
    {
        if (!Guid.TryParse(current.PairedCompanyIdentifier, out var selected) || selected == Guid.Empty
            || string.IsNullOrWhiteSpace(current.AuthToken))
            return [];

        var profiles = new List<ConnectionSettings>();
        foreach (var profile in await ReadCompanyProfilesAsync(ct))
        {
            if (Guid.TryParse(profile.TallyCompanyIdentifier, out var bound)
                && ProfilePrefix(bound, profile.SuccessorRuntime) != ProfilePrefix(selected, current.SuccessorRuntime)
                && ConnectorSetup.IsApprovedCompany(profile, bound)
                && profile.BackendUrl.TrimEnd('/') == current.BackendUrl.TrimEnd('/')
                && Guid.TryParse(profile.FleetInstallation, out var installation) && installation != Guid.Empty
                && !string.IsNullOrWhiteSpace(profile.FleetSecret) && !string.IsNullOrWhiteSpace(profile.AuthToken))
            {
                profile.AutoSyncEnabled = current.AutoSyncEnabled;
                profile.AutoSyncIntervalMinutes = current.AutoSyncIntervalMinutes;
                profiles.Add(profile);
            }
        }
        return profiles;
    }

    private static string CompanyPrefix(Guid company) => $"company:{company:D}:";

    private static string ProfilePrefix(Guid company, TallySuccessorRuntime? successor) =>
        successor is null ? CompanyPrefix(company) : $"company:{company:D}:{successor.Epoch:D}:";

    internal async Task<IReadOnlyList<ConnectionSettings>> ReadCompanyProfilesAsync(CancellationToken ct)
    {
        using var conn = Open();
        using var transaction = conn.BeginTransaction(deferred: true);
        using var cmd = conn.CreateCommand();
        cmd.Transaction = transaction;
        // A signed-out profile can be resumed only through the administrator sign-in flow.
        cmd.CommandText = "SELECT value FROM settings WHERE key = 'connection';";
        if (await cmd.ExecuteScalarAsync(ct) is string json
            && JsonNode.Parse(json)?[nameof(ConnectionSettings.SignedOut)]?.GetValue<bool>() == true)
            return [];
        cmd.CommandText = "SELECT key FROM settings WHERE key GLOB 'company:*:connection' ORDER BY key;";
        var prefixes = new List<string>();
        using (var reader = await cmd.ExecuteReaderAsync(ct))
            while (await reader.ReadAsync(ct))
                prefixes.Add(reader.GetString(0)[..^"connection".Length]);
        var profiles = new List<ConnectionSettings>();
        foreach (var prefix in prefixes)
        {
            var (profile, _) = await ReadAsync(conn, transaction, ct, prefix);
            if (Guid.TryParse(profile.PairedCompanyIdentifier, out var company)
                && ProfilePrefix(company, profile.SuccessorRuntime) == prefix)
                profiles.Add(profile);
        }
        transaction.Commit();
        return profiles;
    }

    public async Task SaveAutoSyncPreferencesAsync(bool enabled, int intervalMinutes, CancellationToken ct = default)
    {
        if (intervalMinutes is < ConnectionSettings.MinimumAutoSyncIntervalMinutes or > ConnectionSettings.MaximumAutoSyncIntervalMinutes)
            throw new ArgumentOutOfRangeException(nameof(intervalMinutes));

        using var conn = Open();
        using var cmd = conn.CreateCommand();
        cmd.CommandText = """
            INSERT INTO settings (key, value) VALUES ($key, $value)
            ON CONFLICT(key) DO UPDATE SET value = excluded.value;
            """;
        cmd.Parameters.AddWithValue("$key", AutoSyncPreferencesKey);
        cmd.Parameters.AddWithValue("$value", JsonSerializer.Serialize(new AutoSyncPreferences(enabled, intervalMinutes)));
        await cmd.ExecuteNonQueryAsync(ct);
    }

    private static async Task SaveAsync(SqliteConnection conn, SqliteTransaction transaction,
        ConnectionSettings settings, CancellationToken ct, string prefix = "")
    {
        var node = JsonSerializer.SerializeToNode(settings)?.AsObject() ?? new JsonObject();
        node.Remove(nameof(ConnectionSettings.BusinessName));
        var protectedSettings = new Dictionary<string, string>();
        foreach (var (key, property) in ProtectedSettings)
        {
            var value = node[property]?.GetValue<string>();
            var protectedValue = string.IsNullOrEmpty(value) ? "" : Protect(value);
            if (protectedValue.Length != 0 && Unprotect(protectedValue) != value)
                throw new InvalidOperationException("Could not verify protected connector settings.");
            protectedSettings[key] = protectedValue;
            node.Remove(property);
        }

        using var cmd = conn.CreateCommand();
        cmd.Transaction = transaction;
        cmd.CommandText = """
            INSERT INTO settings (key, value) VALUES ($key, $value)
            ON CONFLICT(key) DO UPDATE SET value = excluded.value;
            """;
        var keyParameter = cmd.Parameters.AddWithValue("$key", "");
        var valueParameter = cmd.Parameters.AddWithValue("$value", "");
        protectedSettings["connection"] = node.ToJsonString();
        foreach (var (key, value) in protectedSettings)
        {
            keyParameter.Value = prefix + key;
            valueParameter.Value = value;
            await cmd.ExecuteNonQueryAsync(ct);
        }
    }

    private static string Protect(string value)
    {
        if (!OperatingSystem.IsWindows())
            throw new PlatformNotSupportedException("DPAPI requires Windows.");
        var bytes = ProtectedData.Protect(Encoding.UTF8.GetBytes(value), null, DataProtectionScope.CurrentUser);
        return Convert.ToBase64String(bytes);
    }

    private static string Unprotect(string value)
    {
        if (!OperatingSystem.IsWindows())
            return string.Empty;
        try
        {
            var bytes = ProtectedData.Unprotect(Convert.FromBase64String(value), null, DataProtectionScope.CurrentUser);
            return Encoding.UTF8.GetString(bytes);
        }
        catch (CryptographicException)
        {
            return string.Empty;
        }
        catch (FormatException)
        {
            return string.Empty;
        }
    }

    public async Task AddLogAsync(SyncLogEntry entry, CancellationToken ct = default)
    {
        var message = entry.Success ? "Operation completed." : "Operation failed. See connector diagnostics.";
        using var conn = Open();
        using (var cmd = conn.CreateCommand())
        {
            cmd.CommandText = """
                INSERT INTO sync_logs (timestamp, action, success, record_count, message)
                VALUES ($timestamp, $action, $success, $recordCount, $message);
                """;
            cmd.Parameters.AddWithValue("$timestamp", entry.Timestamp.ToString("O"));
            cmd.Parameters.AddWithValue("$action", entry.Action);
            cmd.Parameters.AddWithValue("$success", entry.Success ? 1 : 0);
            cmd.Parameters.AddWithValue("$recordCount", entry.RecordCount);
            cmd.Parameters.AddWithValue("$message", message);
            await cmd.ExecuteNonQueryAsync(ct);
        }

        // Bounded retention: prune everything beyond the newest MaxLogRows rows.
        using (var prune = conn.CreateCommand())
        {
            prune.CommandText = """
                DELETE FROM sync_logs
                WHERE id NOT IN (
                    SELECT id FROM sync_logs ORDER BY timestamp DESC, id DESC LIMIT $keep
                );
                """;
            prune.Parameters.AddWithValue("$keep", MaxLogRows);
            await prune.ExecuteNonQueryAsync(ct);
        }
    }

    public async Task<IReadOnlyList<SyncLogEntry>> GetLogsAsync(int limit = 100, CancellationToken ct = default)
    {
        var entries = new List<SyncLogEntry>();
        using var conn = Open();
        using var cmd = conn.CreateCommand();
        cmd.CommandText = """
            SELECT id, timestamp, action, success, record_count, message
            FROM sync_logs ORDER BY timestamp DESC LIMIT $limit;
            """;
        cmd.Parameters.AddWithValue("$limit", limit < 1 ? 1 : limit);
        using var reader = await cmd.ExecuteReaderAsync(ct);
        while (await reader.ReadAsync(ct))
        {
            entries.Add(new SyncLogEntry
            {
                Id = reader.GetInt64(0),
                Timestamp = DateTime.Parse(reader.GetString(1), null, System.Globalization.DateTimeStyles.RoundtripKind),
                Action = reader.GetString(2),
                Success = reader.GetInt64(3) != 0,
                RecordCount = reader.GetInt32(4),
                Message = reader.GetInt32(3) != 0 ? "Operation completed." : "Operation failed. See connector diagnostics."
            });
        }
        return entries;
    }

    public async Task<long> NotificationCursorAsync(long? seenThrough = null)
    {
        using var conn = Open();
        using var command = conn.CreateCommand();
        command.CommandText = seenThrough is null
            ? "SELECT value FROM settings WHERE key = 'notifications_seen_through';"
            : """
                INSERT INTO settings(key, value) VALUES ('notifications_seen_through', $seen)
                ON CONFLICT(key) DO UPDATE SET value = max(CAST(settings.value AS INTEGER), $seen)
                RETURNING value;
                """;
        if (seenThrough is { } id) command.Parameters.AddWithValue("$seen", id);
        return Convert.ToInt64(await command.ExecuteScalarAsync(), System.Globalization.CultureInfo.InvariantCulture);
    }

    public async Task<int> UnreadNotificationCountAsync()
    {
        using var conn = Open();
        using var command = conn.CreateCommand();
        command.CommandText = """
            SELECT COUNT(*) FROM sync_logs
            WHERE id > COALESCE((SELECT CAST(value AS INTEGER) FROM settings WHERE key = 'notifications_seen_through'), 0);
            """;
        return Convert.ToInt32(await command.ExecuteScalarAsync(), System.Globalization.CultureInfo.InvariantCulture);
    }
}
