using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Net.Sockets;
using System.Text.Json;
using Microsoft.Win32;
using StockFlowTallyAgent.Core.Models;
using StockFlowTallyAgent.Infrastructure.Sync;

namespace StockFlowTallyAgent.Desktop.Services;

internal static class TallyNetworkSecurity
{
    internal sealed record TrustedDevice(string Name, string Address, DateTimeOffset? ExpiresAt)
    {
        public override string ToString() => $"{Name} · {Address} · " +
            (ExpiresAt is { } deadline ? $"Expires {deadline.ToLocalTime():g}" : "Permanent");
    }

    internal sealed record AuditEntry(DateTimeOffset At, string Action, string Actor);

    internal sealed record Verification(string Status, string Mode, string Trusted, string Detail, int Port,
        bool Configured, int RemoteSessions, string IPv4Status, string IPv6Status, DateTimeOffset VerifiedAt,
        TrustedDevice[]? Devices = null, AuditEntry[]? Audit = null)
    {
        internal bool MustHold => Status == "Unsafe" || Configured && Status != "Verified";
    }

    private static readonly SemaphoreSlim Operation = new(1);
    private static Verification? _last;
    private static bool _changing;
    private static string Script => Path.Combine(AppContext.BaseDirectory, "TallyNetworkSecurity.ps1");

    internal static Uri? Endpoint(ConnectionSettings settings)
    {
        return Uri.TryCreate(TallySyncService.ResolveXmlUrl(settings), UriKind.Absolute, out var endpoint)
            && endpoint.IsLoopback && endpoint.Scheme is "http" or "https" ? endpoint : null;
    }

    internal static bool IsHeld(ConnectionSettings settings)
    {
        var endpoint = Endpoint(settings);
        var result = _last;
        if (endpoint is null) return false;
        _ = VerifyAsync(endpoint.Port);
        return _changing || (result?.Port == endpoint.Port ? result.MustHold : HasManagedConfiguration(endpoint.Port));
    }

    internal static async Task<Verification> VerifyAsync(int port, bool force = false)
    {
        var last = _last;
        if (!force && last?.Port == port && DateTimeOffset.UtcNow - last.VerifiedAt < TimeSpan.FromMinutes(2))
            return last;
        if (!await Operation.WaitAsync(0))
            return last?.Port == port ? last : Unverified(port);
        try { return _last = await InspectAsync(port); }
        finally { Operation.Release(); }
    }

    private static async Task<Verification> InspectAsync(int port)
    {
        try
        {
            using var process = Process.Start(StartInfo("Inspect", port, elevated: false));
            if (process is null) return Unverified(port);
            using var deadline = new CancellationTokenSource(TimeSpan.FromSeconds(30));
            var output = process.StandardOutput.ReadToEndAsync(deadline.Token);
            var error = process.StandardError.ReadToEndAsync(deadline.Token);
            try
            {
                await process.WaitForExitAsync(deadline.Token);
                var json = await output;
                await error;
                if (process.ExitCode != 0) return Unverified(port);
                var result = JsonSerializer.Deserialize<Verification>(json);
                return result?.Port == port ? result : Unverified(port);
            }
            catch (OperationCanceledException)
            {
                if (!process.HasExited) process.Kill();
                return Unverified(port);
            }
        }
        catch (Exception ex) when (ex is Win32Exception or IOException or JsonException or InvalidOperationException)
        {
            return Unverified(port);
        }
    }

    private static Verification Unverified(int port) => new("Unverified", "Administrator", "",
        "Windows did not return complete effective firewall information.", port,
        HasManagedConfiguration(port), 0, "Unverified", "Unverified", DateTimeOffset.UtcNow);

    private static bool HasManagedConfiguration(int port)
    {
        try
        {
            using var key = Registry.LocalMachine.OpenSubKey($@"SOFTWARE\StockFlow\TallyNetwork\{port}");
            return key?.GetValue("Current") is string || key?.GetValue("Previous") is string;
        }
        catch (Exception ex) when (ex is UnauthorizedAccessException or System.Security.SecurityException)
        {
            return true;
        }
    }

    internal static async Task<bool> ProbeLocalAsync(Uri endpoint)
    {
        using var socket = new TcpClient();
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(2));
        try
        {
            await socket.ConnectAsync(endpoint.DnsSafeHost, endpoint.Port, timeout.Token);
            return true;
        }
        catch (Exception ex) when (ex is SocketException or OperationCanceledException) { return false; }
    }

    internal static async Task<bool> ChangeAsync(int port, string operation, string mode, string trusted,
        IReadOnlyCollection<TrustedDevice> devices)
    {
        if (operation is not ("Apply" or "Restore") || mode is not ("Local" or "Trusted" or "Administrator")
            || trusted.Length > 1200 || trusted.Any(ch => !"0123456789abcdefABCDEF:./, ".Contains(ch)))
            throw new ArgumentException("Enter numeric addresses or CIDR ranges separated by commas.");
        var installed = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles), "XL Apparals Tally Connector");
        if (!string.Equals(Path.GetDirectoryName(Script), installed, StringComparison.OrdinalIgnoreCase))
            throw new InvalidOperationException("Apply firewall changes from the installed Windows connector.");
        _changing = true;
        await Operation.WaitAsync();
        try
        {
            var start = StartInfo(operation, port, elevated: true);
            start.ArgumentList.Add("-Mode");
            start.ArgumentList.Add(mode);
            if (trusted.Length != 0)
            {
                start.ArgumentList.Add("-Trusted");
                start.ArgumentList.Add(trusted);
            }
            if (mode == "Trusted" && devices.Count > 0)
            {
                start.ArgumentList.Add("-DeviceData");
                start.ArgumentList.Add(Convert.ToBase64String(JsonSerializer.SerializeToUtf8Bytes(new { Devices = devices })));
            }
            try
            {
                using var process = Process.Start(start);
                if (process is null) return false;
                await process.WaitForExitAsync();
                return process.ExitCode == 0;
            }
            catch (Win32Exception ex) when (ex.NativeErrorCode == 1223) { return false; }
            finally { _last = await InspectAsync(port); }
        }
        finally
        {
            _changing = false;
            Operation.Release();
        }
    }

    private static ProcessStartInfo StartInfo(string operation, int port, bool elevated)
    {
        var shell = Path.Combine(Environment.SystemDirectory, "WindowsPowerShell", "v1.0", "powershell.exe");
        var start = new ProcessStartInfo(shell)
        {
            UseShellExecute = elevated, Verb = elevated ? "runas" : "",
            CreateNoWindow = !elevated, RedirectStandardOutput = !elevated, RedirectStandardError = !elevated,
            WorkingDirectory = AppContext.BaseDirectory, WindowStyle = ProcessWindowStyle.Hidden,
        };
        foreach (var argument in new[] { "-NoLogo", "-NoProfile", "-NonInteractive", "-File", Script,
                     "-Operation", operation, "-Port", port.ToString(System.Globalization.CultureInfo.InvariantCulture) })
            start.ArgumentList.Add(argument);
        return start;
    }
}
