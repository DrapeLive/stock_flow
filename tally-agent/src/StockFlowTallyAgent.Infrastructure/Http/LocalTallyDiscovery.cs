using System.Diagnostics;
using System.Net;
using System.Runtime.InteropServices;
using System.Runtime.Versioning;
using System.Security.Principal;
using System.Text;
using Microsoft.Win32;
using Microsoft.Win32.SafeHandles;

namespace StockFlowTallyAgent.Infrastructure.Http;

public sealed record LocalTallyCompany(string Name, Guid Id, string Endpoint)
{
    public string Label { get; init; } = Name;
}

public sealed record LocalTallyInventory(string[] Installations, string[] Processes, string[] Endpoints,
    string[] Drivers, string[] DataSources);

public sealed record LocalTallyResult(LocalTallyInventory Inventory, IReadOnlyList<LocalTallyCompany> Companies)
{
    public bool HasAmbiguousCompany { get; init; }
}

public static class LocalTallyDiscovery
{
    public const string AmbiguousCompanyMessage = "Tally found companies sharing one identity. Close the other copies, leave only the intended company open, then choose Find companies again.";

    public static async Task<LocalTallyResult> ScanAsync(string? preferred, Guid? company = null, string? name = null,
        CancellationToken ct = default, bool includeOtherCompanies = false)
    {
        var inventory = await Task.Run(InspectWindows, ct);
        return await ProbeAsync(inventory, preferred, company, name, XmlTallyDataSource.LocalReadOnlyClient, ct, includeOtherCompanies);
    }

    internal static async Task<LocalTallyResult> ProbeAsync(LocalTallyInventory inventory, string? preferred,
        Guid? company, string? name, Func<string, HttpClient> open, CancellationToken ct, bool includeOtherCompanies = false)
    {
        using var deadline = CancellationTokenSource.CreateLinkedTokenSource(ct);
        deadline.CancelAfter(TimeSpan.FromSeconds(10));
        var found = new Dictionary<(Guid, string), LocalTallyCompany>();
        var ambiguousPorts = new HashSet<int>();
        foreach (var endpoint in Prioritize(inventory.Endpoints, preferred))
        {
            if (deadline.IsCancellationRequested) break;
            var port = new Uri(endpoint).Port;
            if (ambiguousPorts.Contains(port)) continue;
            // Wait for the listing before exposing an exact-name match on this listener.
            LocalTallyCompany? exact = null;
            try
            {
                using var http = open(endpoint);
                var source = new XmlTallyDataSource(http);
                if (company is Guid id && !string.IsNullOrWhiteSpace(name))
                {
                    try
                    {
                        await source.RequireExactCompanyAsync(endpoint, name, id, deadline.Token);
                        exact = new(name, id, endpoint);
                        if (!includeOtherCompanies)
                        {
                            found.TryAdd((id, name.ToUpperInvariant()), exact);
                            continue;
                        }
                    }
                    catch (Exception error) when (!XmlTallyDataSource.IsProviderHeld(endpoint)
                        && error is (Core.Interfaces.CompanyMismatchException or Core.Interfaces.CompanyNotFoundException
                            or InvalidOperationException))
                    {
                        // Another open company can be shown in Setup without replacing the approved company.
                    }
                }
                var observations = await source.DiscoverCompaniesAsync(endpoint, deadline.Token);
                if (exact is not null)
                    found.TryAdd((exact.Id, exact.Name.ToUpperInvariant()), exact);
                foreach (var observation in observations)
                    found.TryAdd((observation.Guid, observation.Company.ToUpperInvariant()),
                        new(observation.Company, observation.Guid, endpoint));
            }
            catch (AmbiguousTallyCompanyException)
            {
                ambiguousPorts.Add(port);
                foreach (var key in found.Where(row => new Uri(row.Value.Endpoint).Port == port).Select(row => row.Key).ToArray())
                    found.Remove(key);
            }
            catch (Exception error) when (error is HttpRequestException or InvalidOperationException or InvalidDataException
                or UnauthorizedAccessException or OperationCanceledException or Core.Interfaces.CompanyMismatchException
                or Core.Interfaces.CompanyNotFoundException)
            {
                ct.ThrowIfCancellationRequested();
                if (exact is not null)
                    found.TryAdd((exact.Id, exact.Name.ToUpperInvariant()), exact);
            }
        }
        var ambiguous = found.Values.GroupBy(row => row.Name, StringComparer.OrdinalIgnoreCase)
            .Where(group => group.Count() > 1).Select(group => group.Key).ToHashSet(StringComparer.OrdinalIgnoreCase);
        return new(inventory, found.Values.OrderBy(row => row.Name, StringComparer.OrdinalIgnoreCase)
            .Select(row => ambiguous.Contains(row.Name) ? row with { Label = $"{row.Name} · {row.Id:D}" } : row).ToArray())
        {
            HasAmbiguousCompany = ambiguousPorts.Count != 0
        };
    }

    public static async Task<LocalTallyCompany> VerifySelectionAsync(string endpoint, string name, CancellationToken ct)
    {
        var inventory = await Task.Run(InspectWindows, ct);
        if (!Uri.TryCreate(endpoint, UriKind.Absolute, out var requested)
            || !inventory.Endpoints.Any(candidate => new Uri(candidate) == requested))
            throw new InvalidOperationException("Use a local XML port owned by a running Tally process.");
        using var http = XmlTallyDataSource.LocalReadOnlyClient(endpoint);
        var result = await new XmlTallyDataSource(http).ObserveCompanyAsync(endpoint, name, ct);
        return new(result.Company, result.Guid, endpoint);
    }

    [SupportedOSPlatform("windows")]
    public static async Task<string> VerifyInitialCompanyDirectoryAsync(LocalTallyCompany company, string directory, CancellationToken ct)
    {
        var endpoint = new Uri(company.Endpoint);
        RequireProviderOwner(endpoint);
        using var http = XmlTallyDataSource.LocalReadOnlyClient(company.Endpoint);
        var identity = await new XmlTallyDataSource(http).ObserveInitialMasterCompanyAsync(company.Endpoint, company.Name, ct);
        if (identity.Guid != company.Id || identity.Company != company.Name)
            throw new InvalidOperationException("Open the enrolled Tally company before selecting its data folder.");
        return TallyRuntimeDirectory.ReadConfiguredCompany(endpoint, identity.CompanyNumber, directory).DataDirectory;
    }

    public static string? FindHeldEndpoint(IEnumerable<string> endpoints, string? preferred)
    {
        var held = Prioritize(endpoints, preferred).Where(XmlTallyDataSource.IsProviderHeld)
            .DistinctBy(endpoint => new Uri(endpoint).Port).ToArray();
        if (Uri.TryCreate(preferred, UriKind.Absolute, out var configured))
            return held.FirstOrDefault(endpoint => new Uri(endpoint).Port == configured.Port);
        return held.Length == 1 ? held[0] : null;
    }

    internal static async Task<LocalTallyCompany> RecoverCompanyAsync(string endpoint, string name, Guid company,
        Func<string, HttpClient> open, CancellationToken ct)
    {
        using var http = open(endpoint);
        await new XmlTallyDataSource(http).RequireExactCompanyAsync(endpoint, name, company, ct, healthCheck: true);
        return new(name, company, endpoint);
    }

    internal static IEnumerable<string> Prioritize(IEnumerable<string> endpoints, string? preferred) =>
        endpoints.Distinct().OrderByDescending(endpoint => endpoint == preferred?.TrimEnd('/'))
            .ThenByDescending(endpoint => new Uri(endpoint).Port == 9000).Take(12);

    internal static string[] CompatibleSources(IEnumerable<(string Name, string? Driver)> sources, string[] drivers) =>
        sources.Where(entry => entry.Driver is not null && drivers.Contains(entry.Driver, StringComparer.OrdinalIgnoreCase))
            .Select(entry => entry.Name).Distinct(StringComparer.OrdinalIgnoreCase).Order().ToArray();

    private static LocalTallyInventory InspectWindows()
    {
        if (!OperatingSystem.IsWindows())
            return new([], [], [], [], []);
        var owners = new HashSet<int>();
        var processes = new List<string>();
        var installations = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        foreach (var name in new[] { "tally", "tallyprime" })
        {
            foreach (var process in Process.GetProcessesByName(name))
            {
                using (process)
                {
                    owners.Add(process.Id);
                    var path = ReadExecutablePath(process.Id);
                    if (path is not null) installations.Add(path);
                    var release = path is not null ? ReadRelease(path) : null;
                    processes.Add($"{name} {release ?? "release unavailable"} · PID {process.Id} ({ExecutableArchitecture(path)})");
                }
            }
        }
        foreach (var root in new[] { Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles),
                                     Environment.GetFolderPath(Environment.SpecialFolder.ProgramFilesX86) })
        {
            var path = Path.Combine(root, "TallyPrime", "tally.exe");
            if (root.Length > 0 && File.Exists(path)) installations.Add(path);
        }
        using var hklm = RegistryKey.OpenBaseKey(RegistryHive.LocalMachine,
            Environment.Is64BitProcess ? RegistryView.Registry64 : RegistryView.Registry32);
        using var driversKey = hklm.OpenSubKey(@"SOFTWARE\ODBC\ODBCINST.INI\ODBC Drivers");
        var drivers = new List<string>();
        if (driversKey is not null)
            foreach (var driver in driversKey.GetValueNames())
                if (driver.StartsWith("Tally", StringComparison.OrdinalIgnoreCase)
                    && string.Equals(driversKey.GetValue(driver) as string, "Installed", StringComparison.OrdinalIgnoreCase))
                    drivers.Add(driver);
        var dataSources = new List<(string, string?)>();
        foreach (var root in new[] { Registry.CurrentUser, hklm })
        {
            using var key = root.OpenSubKey(@"SOFTWARE\ODBC\ODBC.INI\ODBC Data Sources");
            if (key is not null)
                foreach (var value in key.GetValueNames())
                    dataSources.Add((value, key.GetValue(value) as string));
        }
        return new(installations.ToArray(), processes.ToArray(),
            ReadListeners(2, 24, 8, 20).Concat(ReadListeners(23, 56, 20, 52))
                .Where(row => owners.Contains(row.Pid)).Select(row => row.Endpoint).Distinct().ToArray(),
            drivers.ToArray(), CompatibleSources(dataSources, drivers.ToArray()));
    }

    private static string? ReadRelease(string path)
    {
        try { return FileVersionInfo.GetVersionInfo(path).FileVersion; }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or ArgumentException
            or System.ComponentModel.Win32Exception) { return null; }
    }

    private static string ExecutableArchitecture(string? path)
    {
        if (path is null) return "architecture unavailable";
        try
        {
            using var file = File.OpenRead(path);
            using var reader = new BinaryReader(file);
            file.Position = 0x3c;
            file.Position = reader.ReadInt32();
            if (reader.ReadUInt32() != 0x4550) return "architecture unavailable";
            return reader.ReadUInt16() switch { 0x14c => "x86", 0x8664 => "x64", 0xaa64 => "ARM64", _ => "architecture unavailable" };
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or ArgumentException)
        {
            return "architecture unavailable";
        }
    }

    [SupportedOSPlatform("windows")]
    internal static int RequireProviderOwner(Uri endpoint)
    {
        if (!endpoint.IsLoopback || endpoint.Scheme != "http")
            throw new UnauthorizedAccessException("Use a local Tally HTTP endpoint owned by the current Windows account.");
        var ids = ReadListeners(2, 24, 8, 20).Concat(ReadListeners(23, 56, 20, 52))
            .Where(row => new Uri(row.Endpoint).Port == endpoint.Port).Select(row => row.Pid).Distinct().Take(2).ToArray();
        if (ids.Length != 1)
            throw new UnauthorizedAccessException("A single local Tally listener must be verified before a provider request.");

        try
        {
            using var process = Process.GetProcessById(ids[0]);
            using var handle = OpenProcess(0x1000, false, ids[0]);
            if ((!process.ProcessName.Equals("tally", StringComparison.OrdinalIgnoreCase)
                && !process.ProcessName.Equals("tallyprime", StringComparison.OrdinalIgnoreCase))
                || handle.IsInvalid || !OpenProcessToken(handle, 0x0008, out var token))
                throw new UnauthorizedAccessException("The local Tally listener's Windows account could not be verified.");
            using (token)
            using (var owner = new WindowsIdentity(token.DangerousGetHandle()))
            using (var current = WindowsIdentity.GetCurrent())
            {
                if (current.User is not { } sid || owner.User is not { } providerSid || !sid.Equals(providerSid))
                    throw new UnauthorizedAccessException("Run the connector under the Windows account that owns the local Tally listener.");
            }
        }
        catch (Exception error) when (error is System.ComponentModel.Win32Exception or ArgumentException or InvalidOperationException)
        {
            throw new UnauthorizedAccessException("The local Tally listener's Windows account could not be verified.", error);
        }
        return ids[0];
    }

    [SupportedOSPlatform("windows")]
    internal static string? ReadExecutablePath(int pid)
    {
        using var process = OpenProcess(0x1000, false, pid);
        if (process.IsInvalid)
            return null;
        var path = new StringBuilder(32768);
        var length = path.Capacity;
        return QueryFullProcessImageName(process, 0, path, ref length) ? path.ToString() : null;
    }

    private static IReadOnlyList<(string Endpoint, int Pid)> ReadListeners(int family, int rowSize, int portOffset, int pidOffset)
    {
        uint bytes = 0;
        GetExtendedTcpTable(IntPtr.Zero, ref bytes, false, family, 3, 0);
        if (bytes is < 4 or > 8 * 1024 * 1024) return [];
        var buffer = Marshal.AllocHGlobal((int)bytes);
        try
        {
            if (GetExtendedTcpTable(buffer, ref bytes, false, family, 3, 0) != 0) return [];
            var endpoints = new List<(string, int)>();
            var rows = Marshal.ReadInt32(buffer);
            if (rows < 0 || rows > (bytes - 4) / rowSize) return [];
            for (var index = 0; index < rows; index++)
            {
                var offset = 4 + index * rowSize;
                var pid = Marshal.ReadInt32(buffer, offset + pidOffset);
                var address = new byte[family == 2 ? 4 : 16];
                Marshal.Copy(buffer + offset + (family == 2 ? 4 : 0), address, 0, address.Length);
                var ip = new IPAddress(address);
                if (!IPAddress.IsLoopback(ip) && !ip.Equals(IPAddress.Any) && !ip.Equals(IPAddress.IPv6Any)) continue;
                var port = unchecked((ushort)IPAddress.NetworkToHostOrder(Marshal.ReadInt16(buffer, offset + portOffset)));
                if (port != 0) endpoints.Add(($"http://{(family == 2 ? "127.0.0.1" : "[::1]")}:{port}", pid));
            }
            return endpoints;
        }
        finally { Marshal.FreeHGlobal(buffer); }
    }

    [DllImport("iphlpapi.dll")]
    private static extern uint GetExtendedTcpTable(IntPtr table, ref uint size, bool order, int family, int tableClass, uint reserved);

    [DllImport("advapi32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool OpenProcessToken(SafeProcessHandle process, uint desiredAccess, out SafeAccessTokenHandle token);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern SafeProcessHandle OpenProcess(uint desiredAccess, [MarshalAs(UnmanagedType.Bool)] bool inheritHandle, int pid);

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool QueryFullProcessImageName(SafeProcessHandle process, int flags, StringBuilder path, ref int length);
}
