using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Runtime.InteropServices.ComTypes;
using System.Security.Cryptography;
using System.Text;
using StockFlowTallyAgent.Core.Models;

namespace StockFlowTallyAgent.Infrastructure.Http;

public sealed class TallyCompanyFolderRequiredException(string message, Exception? inner = null)
    : InvalidOperationException(message, inner)
{ }

internal static class TallyRuntimeDirectory
{
    private const string SelectFolder = "In Setup, choose Select company data folder and select the numbered folder for the open Tally company.";

    internal static CustomerRefreshRuntime ReadConfiguredCompany(Uri endpoint, string? companyNumber, string? selectedDirectory = null)
    {
        if (!OperatingSystem.IsWindows() || companyNumber is not { Length: >= 1 and <= 12 } || !companyNumber.All(char.IsAsciiDigit))
            throw new InvalidDataException("Tally did not report an unambiguous company number.");
        var executable = LocalTallyDiscovery.ReadExecutablePath(LocalTallyDiscovery.RequireProviderOwner(endpoint))
            ?? throw new InvalidDataException("Windows could not identify the listening Tally installation.");
        var version = FileVersionInfo.GetVersionInfo(executable).FileVersion
            ?? throw new InvalidDataException("Windows could not identify the Tally release.");
        if (selectedDirectory is not null)
        {
            if (!Path.IsPathFullyQualified(selectedDirectory))
                throw new InvalidOperationException("Select the numbered Tally company folder on this computer.");
            var selected = Path.TrimEndingDirectorySeparator(Path.GetFullPath(selectedDirectory));
            if (!string.Equals(Path.GetFileName(selected), companyNumber, StringComparison.Ordinal))
                throw new InvalidOperationException($"Select the numbered folder {companyNumber} for this open company.");
            MatchOpenDirectory(endpoint, selected, version);
            return new(selected, version);
        }
        var install = Path.GetDirectoryName(executable)!;
        var ini = Path.Combine(install, "tally.ini");
        var roots = File.Exists(ini) ? File.ReadLines(ini)
            .Select(line => line.Split('=', 2, StringSplitOptions.TrimEntries))
            .Where(pair => pair.Length == 2 && pair[0].Equals("Data", StringComparison.OrdinalIgnoreCase))
            .Select(pair => pair[1].Trim('"')).Where(value => value.Length != 0).Distinct().ToArray() : [];
        if (roots.Length > 1)
            throw new TallyCompanyFolderRequiredException($"Tally has multiple configured data locations. {SelectFolder}");
        var data = roots.SingleOrDefault() ?? "Data";
        var directory = Path.GetFullPath(Path.Combine(install, data, companyNumber));
        MatchOpenDirectory(endpoint, directory, version);
        return new(directory, version);
    }

    private static void MatchOpenDirectory(Uri endpoint, string directory, string version)
    {
        try { Verify(endpoint, directory, version); }
        catch (Exception error) when (error is InvalidOperationException or IOException or UnauthorizedAccessException)
        {
            throw new TallyCompanyFolderRequiredException($"Tally’s open company folder could not be verified. {SelectFolder}", error);
        }
    }

    internal sealed record Listener(int ProcessId, DateTime StartedAtUtc, string Executable, string Version,
        long ExecutableLength, DateTime ExecutableWrittenAtUtc);

    private static readonly object FingerprintLock = new();
    private static (Listener Listener, string Fingerprint)? _fingerprint;

    internal static string Fingerprint(Uri endpoint, Listener listener)
    {
        lock (FingerprintLock)
        {
            if (ReadListener(endpoint) != listener)
                throw new InvalidOperationException("The local Tally runtime changed before fingerprinting.");
            if (_fingerprint is { } cached && cached.Listener == listener)
                return cached.Fingerprint;
            using var stream = File.Open(listener.Executable, FileMode.Open, FileAccess.Read, FileShare.Read);
            var fingerprint = Convert.ToHexString(SHA256.HashData(stream)).ToLowerInvariant();
            if (ReadListener(endpoint) != listener)
                throw new InvalidOperationException("The local Tally runtime changed during fingerprinting.");
            _fingerprint = (listener, fingerprint);
            return fingerprint;
        }
    }

    internal static Listener ReadListener(Uri endpoint)
    {
        if (!OperatingSystem.IsWindows())
            throw new InvalidOperationException("A local Windows Tally listener is required.");
        var pid = LocalTallyDiscovery.RequireProviderOwner(endpoint);
        using var process = Process.GetProcessById(pid);
        var executable = LocalTallyDiscovery.ReadExecutablePath(pid)
            ?? throw new InvalidOperationException("Windows could not identify the listening Tally installation.");
        var file = new FileInfo(executable);
        var version = FileVersionInfo.GetVersionInfo(executable).FileVersion;
        if (string.IsNullOrWhiteSpace(version))
            throw new InvalidOperationException("Windows could not identify the Tally release.");
        return new Listener(pid, process.StartTime.ToUniversalTime(), file.FullName, version,
            file.Length, file.LastWriteTimeUtc);
    }

    internal static void Verify(Uri endpoint, string directory, string version)
    {
        // Keep the existing inexpensive fence for publication, execution and readback.
        if (!OperatingSystem.IsWindows() || !Path.IsPathFullyQualified(directory))
            throw new InvalidOperationException("An exact local Windows Tally company directory is required.");
        var listener = LocalTallyDiscovery.RequireProviderOwner(endpoint);
        var executable = LocalTallyDiscovery.ReadExecutablePath(listener);
        if (executable is null || FileVersionInfo.GetVersionInfo(executable).FileVersion != version)
            throw new InvalidOperationException("The installed Tally release differs from the approved release.");
        VerifyDirectory(directory, listener);
    }

    internal static void Verify(Uri endpoint, string directory, Listener expected)
    {
        if (ReadListener(endpoint) != expected)
            throw new InvalidOperationException("The local Tally runtime changed during verification.");
        VerifyDirectory(directory, expected.ProcessId);
        if (ReadListener(endpoint) != expected)
            throw new InvalidOperationException("The local Tally runtime changed during verification.");
    }

    internal static void Verify(Uri endpoint, CustomerRefreshRuntime runtime, Listener? expected = null)
    {
        if (runtime.ExecutableSha256 is null && expected is null)
        {
            Verify(endpoint, runtime.DataDirectory, runtime.ProviderVersion);
            return;
        }
        var observed = ReadListener(endpoint);
        if ((expected is not null && observed != expected) || observed.Version != runtime.ProviderVersion
            || (runtime.ExecutableSha256 is { } fingerprint && Fingerprint(endpoint, observed) != fingerprint))
            throw new InvalidOperationException("The installed Tally runtime differs from the compatible provider.");
        Verify(endpoint, runtime.DataDirectory, observed);
    }

    private static void VerifyDirectory(string directory, int listener)
    {
        if (!Path.IsPathFullyQualified(directory))
            throw new InvalidOperationException("An exact local Windows Tally company directory is required.");
        var root = new DirectoryInfo(Path.GetFullPath(directory));
        if (new Uri(root.FullName).IsUnc)
            throw new InvalidOperationException("The approved Tally directory must be local.");
        for (DirectoryInfo? part = root; part is not null; part = part.Parent)
            if (!part.Exists || part.Attributes.HasFlag(FileAttributes.ReparsePoint))
                throw new InvalidOperationException("The approved Tally directory is unavailable or redirected.");
        foreach (var file in new[] { "TCMPSCHMESSAGE.TSF", "TINTMSG.TSF", "TMESSAGE.TSF" })
        {
            var path = Path.Combine(root.FullName, file);
            if (!File.Exists(path) || File.GetAttributes(path).HasFlag(FileAttributes.ReparsePoint) || !OwnedBy(path, listener))
                throw new InvalidOperationException("Tally is not using the approved company directory.");
        }
    }

    private static bool OwnedBy(string path, int listener)
    {
        if (RmStartSession(out var session, 0, new StringBuilder(33)) != 0)
            throw new InvalidOperationException("Windows could not verify the open Tally files.");
        try
        {
            if (RmRegisterResources(session, 1, [path], 0, IntPtr.Zero, 0, IntPtr.Zero) != 0) return false;
            var entries = new ProcessEntry[32];
            uint count = (uint)entries.Length, reasons = 0;
            return RmGetList(session, out _, ref count, entries, ref reasons) == 0 && count <= entries.Length
                && entries.Take((int)count).Any(entry => entry.Process.Pid == listener);
        }
        finally { RmEndSession(session); }
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct ProcessIdentity { public int Pid; public FILETIME Started; }

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct ProcessEntry
    {
        public ProcessIdentity Process;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 256)] public string Name;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 64)] public string Service;
        public uint Kind, State, Session;
        [MarshalAs(UnmanagedType.Bool)] public bool Restartable;
    }

    [DllImport("rstrtmgr.dll", CharSet = CharSet.Unicode)]
    private static extern int RmStartSession(out uint handle, int flags, StringBuilder key);

    [DllImport("rstrtmgr.dll", CharSet = CharSet.Unicode)]
    private static extern int RmRegisterResources(uint handle, uint files, string[] paths, uint processes,
        IntPtr identities, uint services, IntPtr names);

    [DllImport("rstrtmgr.dll")]
    private static extern int RmGetList(uint handle, out uint needed, ref uint count, [In, Out] ProcessEntry[]? entries, ref uint reasons);

    [DllImport("rstrtmgr.dll")]
    private static extern int RmEndSession(uint handle);
}
