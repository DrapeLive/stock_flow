using System.IO;
using Microsoft.Win32;

namespace StockFlowTallyAgent.Desktop.Services;

internal static class WindowsStartup
{
    private const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";
#if STOCKFLOW_TEST_BUILD
    private const string EntryName = "XL Apparals Tally Connector (test)";
#else
    private const string EntryName = "XL Apparals Tally Connector";
#endif
    private static string ExecutablePath => Path.Combine(AppContext.BaseDirectory, $"{typeof(App).Assembly.GetName().Name}.exe");
    private static string Command => $"\"{ExecutablePath}\"";

    internal static bool IsEnabled()
    {
        using var key = Registry.CurrentUser.OpenSubKey(RunKey);
        return string.Equals(key?.GetValue(EntryName) as string, Command, StringComparison.OrdinalIgnoreCase);
    }

    internal static void ApplyInstalledDefaults(bool existingProfile)
    {
        var installed = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles),
            "XL Apparals Tally Connector", Path.GetFileName(ExecutablePath));
        if (!ExecutablePath.Equals(installed, StringComparison.OrdinalIgnoreCase)) return;
        using var key = Registry.CurrentUser.OpenSubKey(RunKey);
        var registered = (key?.GetValue(EntryName) as string)?.Trim('"');
        if (!existingProfile && registered is null
            || registered is not null
               && Path.GetFileName(registered).Equals(Path.GetFileName(installed), StringComparison.OrdinalIgnoreCase)
               && !registered.Equals(installed, StringComparison.OrdinalIgnoreCase))
            SetEnabled(true);
    }

    internal static void SetEnabled(bool enabled)
    {
        if (enabled)
        {
            if (!File.Exists(ExecutablePath))
                throw new InvalidOperationException("Use the Windows connector executable to register it for startup.");
            using var key = Registry.CurrentUser.CreateSubKey(RunKey);
            key.SetValue(EntryName, Command, RegistryValueKind.String);
        }
        else
        {
            using var key = Registry.CurrentUser.OpenSubKey(RunKey, writable: true);
            if (string.Equals(key?.GetValue(EntryName) as string, Command, StringComparison.OrdinalIgnoreCase))
                key?.DeleteValue(EntryName, throwOnMissingValue: false);
        }
    }
}
