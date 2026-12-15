using System.Text.Json;
using StockFlowTallyAgent.Infrastructure.Sync;

namespace StockFlowTallyAgent.Infrastructure.Data;

public partial class SqliteSettingsRepository
{
    private sealed record LedgerVerificationProgress(string Scope, Dictionary<string, CachedLedgerObservation> Proofs);

    internal Dictionary<string, CachedLedgerObservation> ReadLedgerVerificationProgress(string scope)
    {
        using var connection = Open();
        using var command = connection.CreateCommand();
        command.CommandText = "SELECT evidence FROM ledger_verification_progress WHERE slot = 1";
        if (command.ExecuteScalar() is not string stored || Unprotect(stored) is not { Length: > 0 } clear)
            return new(StringComparer.Ordinal);
        return JsonSerializer.Deserialize<LedgerVerificationProgress>(clear) is { } progress && progress.Scope == scope
            ? progress.Proofs : new(StringComparer.Ordinal);
    }

    internal void SaveLedgerVerificationProgress(string scope, Dictionary<string, CachedLedgerObservation> proofs)
    {
        using var connection = Open();
        using var command = connection.CreateCommand();
        command.CommandText = """
            INSERT INTO ledger_verification_progress (slot, evidence) VALUES (1, $evidence)
            ON CONFLICT (slot) DO UPDATE SET evidence = excluded.evidence
            """;
        command.Parameters.AddWithValue("$evidence", Protect(JsonSerializer.Serialize(new LedgerVerificationProgress(scope, proofs))));
        command.ExecuteNonQuery();
    }

    internal T? ReadInitialFinancePage<T>(string key) where T : class
    {
        using var connection = Open();
        using var command = connection.CreateCommand();
        command.CommandText = "SELECT value FROM settings WHERE key = $key";
        command.Parameters.AddWithValue("$key", $"initial-finance:{key}");
        return command.ExecuteScalar() is string encrypted && Unprotect(encrypted) is { Length: > 0 } json
            ? JsonSerializer.Deserialize<T>(json) : null;
    }

    internal void WriteInitialFinancePage<T>(string key, T page)
    {
        using var connection = Open();
        using var command = connection.CreateCommand();
        command.CommandText = """
            INSERT INTO settings (key, value) VALUES ($key, $value)
            ON CONFLICT (key) DO UPDATE SET value = excluded.value
            """;
        command.Parameters.AddWithValue("$key", $"initial-finance:{key}");
        command.Parameters.AddWithValue("$value", Protect(JsonSerializer.Serialize(page)));
        command.ExecuteNonQuery();
    }

    internal void ClearInitialFinancePages(string scope)
    {
        using var connection = Open();
        using var command = connection.CreateCommand();
        command.CommandText = "DELETE FROM settings WHERE key GLOB $pattern";
        command.Parameters.AddWithValue("$pattern", $"initial-finance:{scope}:*");
        command.ExecuteNonQuery();
    }
}
