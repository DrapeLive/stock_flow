using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Runtime.InteropServices.ComTypes;
using System.Text;

namespace StockFlowTallyAgent.Infrastructure.Http;

internal static class TallyRuntimeDirectory
{
    internal static void Verify(Uri endpoint, string directory, string version)
    {
        if (!OperatingSystem.IsWindows() || !Path.IsPathFullyQualified(directory))
            throw new InvalidOperationException("An exact local Windows Tally company directory is required.");
        var listener = LocalTallyDiscovery.RequireProviderOwner(endpoint);
        var executable = LocalTallyDiscovery.ReadExecutablePath(listener);
        if (executable is null || FileVersionInfo.GetVersionInfo(executable).FileVersion != version)
            throw new InvalidOperationException("The installed Tally release differs from the approved release.");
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
            uint count = 0, reasons = 0;
            if (RmGetList(session, out var needed, ref count, null, ref reasons) != 234 || needed is 0 or > 32)
                return false;
            count = needed;
            var entries = new ProcessEntry[count];
            return RmGetList(session, out _, ref count, entries, ref reasons) == 0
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
