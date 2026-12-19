using Microsoft.Extensions.DependencyInjection;
using StockFlowTallyAgent.Desktop.Services;
using StockFlowTallyAgent.Desktop.Views;
using StockFlowTallyAgent.Core.Interfaces;
using StockFlowTallyAgent.Infrastructure;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Net.Http;
using System.Net.Security;
using System.Reflection;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using System.Text;
using System.Windows;
using StockFlowTallyAgent.Infrastructure.Http;
using Forms = System.Windows.Forms;

namespace StockFlowTallyAgent.Desktop;

public partial class App : Application
{
    private readonly IServiceProvider _services;
    private readonly string _profileDirectory;
    private string BackgroundPreferencePath => Path.Combine(_profileDirectory, "run-in-background");
    private Forms.NotifyIcon? _trayIcon;
    private Mutex? _instance;
    private EventWaitHandle? _openWindowRequest;
    private RegisteredWaitHandle? _openWindowListener;
    private bool _exiting;
    internal bool RunInBackground { get; private set; }
    private static string ProfileRoot => Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "StockFlowTallyAgent");
    private static string OriginPreference => Path.Combine(ProfileRoot, "backend-origin");

#if STOCKFLOW_ISOLATED_BACKEND_PROFILE
    internal static string? BackendOrigin { get; } = ReadApprovedOrigin()
        ?? throw new InvalidOperationException("An isolated connector requires its configured localhost backend.");
#elif STOCKFLOW_TEST_PUBLISHER_BUILD
    internal static string? BackendOrigin { get; } = ReadApprovedOrigin()
        ?? throw new InvalidOperationException("A test-signed connector requires the permanent test backend.");
#elif STOCKFLOW_ACTUAL_MASTER_BUILD
    internal static string? BackendOrigin { get; } = ReadApprovedOrigin() ?? "http://127.0.0.1:8014";
#elif STOCKFLOW_TEST_BUILD
    internal static string? BackendOrigin => "http://127.0.0.1:8013";
#else
    private static string? InstalledOrigin { get; } = ReadApprovedOrigin();
    internal static string? BackendOrigin { get; } = File.Exists(OriginPreference)
        ? ConnectorBackendOrigin.HttpsOrigin(File.ReadAllText(OriginPreference))
            ?? throw new InvalidOperationException("The saved connector backend is invalid.")
        : InstalledOrigin;
#endif

    internal static bool CanChangeBackend
    {
        get
        {
#if STOCKFLOW_TEST_BUILD || STOCKFLOW_ISOLATED_BACKEND_PROFILE || STOCKFLOW_TEST_PUBLISHER_BUILD
            return false;
#else
            return true;
#endif
        }
    }

    internal static async Task VerifyBackendAsync(string origin)
    {
        if (!CanChangeBackend && origin != BackendOrigin)
            throw new InvalidOperationException("This test build uses its configured backend.");
        using var client = new HttpClient(new PinnedBackendHandler(origin)) { Timeout = TimeSpan.FromSeconds(8) };
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(8));
        await ConnectorBackendOrigin.VerifyAsync(client, origin, timeout.Token);
    }

    internal void RestartAtBackend(string origin)
    {
        if (!CanChangeBackend || ConnectorBackendOrigin.HttpsOrigin(origin) != origin)
            throw new InvalidOperationException("Select a valid HTTPS backend.");
        var executable = Environment.ProcessPath ?? throw new InvalidOperationException("The connector executable is unavailable.");
        var previous = BackendOrigin;
        WriteOriginPreference(origin);
        try
        {
            using var next = Process.Start(new ProcessStartInfo(executable, $"--after-connector-process {Environment.ProcessId}")
                { UseShellExecute = false }) ?? throw new InvalidOperationException("Windows could not restart the connector.");
        }
        catch
        {
            if (previous is null) File.Delete(OriginPreference);
            else WriteOriginPreference(previous);
            throw;
        }
        _exiting = true;
        Shutdown();
    }

    private static void WriteOriginPreference(string origin)
    {
        Directory.CreateDirectory(ProfileRoot);
        var temporary = OriginPreference + ".new";
        File.WriteAllText(temporary, origin);
        File.Move(temporary, OriginPreference, overwrite: true);
    }

#if !STOCKFLOW_TEST_BUILD || STOCKFLOW_ACTUAL_MASTER_BUILD || STOCKFLOW_ISOLATED_BACKEND_PROFILE
    private static string? ReadApprovedOrigin()
    {
        var configured = typeof(App).Assembly.GetCustomAttributes<AssemblyMetadataAttribute>()
            .SingleOrDefault(entry => entry.Key == "StockFlowBackendOrigin")?.Value;
        if (string.IsNullOrEmpty(configured)) return null;
        if (!Uri.TryCreate(configured, UriKind.Absolute, out var origin)
            || origin is not { Scheme: "https", UserInfo: "", AbsolutePath: "/", Query: "", Fragment: "" })
            throw new InvalidOperationException("The configured XL Apparals backend must be an HTTPS origin.");
#if STOCKFLOW_TEST_BUILD || STOCKFLOW_ISOLATED_BACKEND_PROFILE
        if (!origin.IsLoopback)
            throw new InvalidOperationException("This connector test build requires a localhost backend.");
#endif
        return origin.GetLeftPart(UriPartial.Authority);
    }
#endif

    public App()
    {
#if STOCKFLOW_ACTUAL_MASTER_BUILD
        var dataDir = Path.Combine(AppContext.BaseDirectory, "actual-master-profile");
#elif STOCKFLOW_TEST_BUILD
        var dataDir = Path.Combine(AppContext.BaseDirectory, "test-profile");
#else
        var dataDir = ProfileRoot;
#if STOCKFLOW_ISOLATED_BACKEND_PROFILE || STOCKFLOW_TEST_PUBLISHER_BUILD
        // The protected credentials and recovery journal belong to one backend origin.
        var originHash = SHA256.HashData(Encoding.UTF8.GetBytes(BackendOrigin!));
        dataDir = Path.Combine(dataDir, "profiles", Convert.ToHexString(originHash));
#else
        dataDir = ConnectorBackendOrigin.ProfileDirectory(dataDir, BackendOrigin, InstalledOrigin);
#endif
#endif

        _profileDirectory = dataDir;
        var services = new ServiceCollection();
#if STOCKFLOW_ACTUAL_MASTER_BUILD
        services.AddTallyAgentInfrastructure(dataDir, actualMasterQualification: true);
#else
        services.AddTallyAgentInfrastructure(dataDir);
#endif
        services.AddHttpClient<TallyBackendClient>()
            .ConfigurePrimaryHttpMessageHandler(() => new PinnedBackendHandler(BackendOrigin));
        services.AddSingleton<HttpClient>(_ => new HttpClient(new PinnedBackendHandler(BackendOrigin)));
        services.AddSingleton<Infrastructure.Sync.ConnectorSetup>();
        services.AddSingleton<NavigationService>();
        services.AddSingleton<DashboardView>();
        services.AddSingleton<SettingsView>();
        services.AddSingleton<HistoryView>();
        services.AddSingleton<AboutView>();
        services.AddSingleton<MainWindow>();
        _services = services.BuildServiceProvider();
    }

    protected override async void OnStartup(StartupEventArgs e)
    {
        base.OnStartup(e);
        RunInBackground = File.Exists(BackgroundPreferencePath);
        try
        {
            if (e.Args is ["--after-connector-process", var id] && int.TryParse(id, out var parentId))
            {
                try
                {
                    using var parent = Process.GetProcessById(parentId);
                    using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(15));
                    await parent.WaitForExitAsync(timeout.Token);
                }
                catch (ArgumentException) { } // The former connector has already exited.
            }
            var showWindow = e.Args is ["--show"];
            var instanceDirectory = CanChangeBackend ? ProfileRoot : _profileDirectory;
            var profileHash = SHA256.HashData(Encoding.UTF8.GetBytes(instanceDirectory.ToUpperInvariant()));
            var instanceName = $@"Local\StockFlowTallyAgent.{Convert.ToHexString(profileHash)}";
            _openWindowRequest = new EventWaitHandle(false, EventResetMode.AutoReset, $"{instanceName}.OpenWindow");
            _instance = new Mutex(false, instanceName, out var firstInstance);
            if (!firstInstance)
            {
                if (showWindow) _openWindowRequest.Set();
                Shutdown();
                return;
            }
            var saved = await _services.GetRequiredService<ISettingsRepository>().GetAsync();
            ValidateSavedProfile(saved.BackendUrl);
            try { WindowsStartup.ApplyInstalledDefaults(File.Exists(Path.Combine(_profileDirectory, "agent.db"))); }
            catch (Exception ex) when (ex is UnauthorizedAccessException or IOException)
            {
                _services.GetRequiredService<IFileLogger>().Error("Connector startup registration is unavailable", ex);
            }
            var main = _services.GetRequiredService<MainWindow>();
            MainWindow = main;
            main.InitializeSession(saved);
#if STOCKFLOW_ACTUAL_MASTER_BUILD
            main.Title += " [Tally Qualification]";
#elif STOCKFLOW_TEST_BUILD
            main.Title += " [Phase 13B.0 Test Build]";
#endif
            main.Closing += HideOnClose;
            if (RunInBackground) ShowTrayIcon();
            if (showWindow || saved.SignedOut || !RunInBackground) main.Show();
            _openWindowListener = ThreadPool.RegisterWaitForSingleObject(_openWindowRequest, (_, _) =>
            {
                Dispatcher.InvokeAsync(() =>
                {
                    if (!_exiting) OpenWindow();
                });
            }, null, Timeout.Infinite, executeOnlyOnce: false);
            main.StartPolling();
        }
        catch (Exception ex)
        {
            if (RunInBackground)
                _services.GetRequiredService<IFileLogger>().Error("Connector startup failed", ex);
            else
                MessageBox.Show(ex.ToString(), "Startup Error", MessageBoxButton.OK, MessageBoxImage.Error);
            Shutdown();
        }
    }

    private static void ValidateSavedProfile(string savedUrl)
    {
        if (string.IsNullOrWhiteSpace(savedUrl)) return;
#if STOCKFLOW_TEST_BUILD || STOCKFLOW_ISOLATED_BACKEND_PROFILE
        var valid = Uri.TryCreate(savedUrl, UriKind.Absolute, out var saved) && saved.IsLoopback
            && saved.UserInfo == "" && saved.AbsolutePath == "/" && saved.Query == "" && saved.Fragment == ""
            && saved.GetLeftPart(UriPartial.Authority) == BackendOrigin;
#else
        var valid = ConnectorBackendOrigin.HttpsOrigin(savedUrl) is { } origin
            && (BackendOrigin is null || origin == BackendOrigin);
#endif
        if (!valid) throw new InvalidOperationException("The saved profile uses a different or unsupported backend.");
    }

    internal void SetRunInBackground(bool enabled)
    {
        if (enabled == RunInBackground) return;
        if (enabled)
        {
            try
            {
                ShowTrayIcon();
                using var preference = File.Open(BackgroundPreferencePath, FileMode.OpenOrCreate);
            }
            catch
            {
                RemoveTrayIcon();
                throw;
            }
        }
        else
        {
            File.Delete(BackgroundPreferencePath);
            RemoveTrayIcon();
        }
        RunInBackground = enabled;
    }

    private void HideOnClose(object? sender, CancelEventArgs e)
    {
        if (_exiting) return;
        if (!RunInBackground && !((MainWindow)MainWindow).IsBusy) return;
        e.Cancel = true;
        if (RunInBackground) MainWindow.Hide();
    }

    private void OpenWindow()
    {
        MainWindow.Show();
        if (MainWindow.WindowState == WindowState.Minimized) MainWindow.WindowState = WindowState.Normal;
        MainWindow.Activate();
    }

    private void ShowTrayIcon()
    {
        using var logo = GetResourceStream(new Uri("/StockFlowTallyAgent.Desktop;component/Assets/XLApparals.ico",
            UriKind.Relative)).Stream;
        var icon = new System.Drawing.Icon(logo, 16, 16);
        var menu = new Forms.ContextMenuStrip();
        menu.Items.Add("Open connector", null, (_, _) => Dispatcher.InvokeAsync(OpenWindow));
        menu.Items.Add("Exit connector", null, (_, _) => Dispatcher.InvokeAsync(ExitFromTray));
        _trayIcon = new Forms.NotifyIcon
        {
            Icon = icon,
            Text = "XL Apparals Tally Connector",
            ContextMenuStrip = menu
        };
        _trayIcon.DoubleClick += (_, _) => Dispatcher.InvokeAsync(OpenWindow);
        _trayIcon.Visible = true;
    }

    private void ExitFromTray()
    {
        if (((MainWindow)MainWindow).IsBusy)
        {
            _trayIcon?.ShowBalloonTip(4000, "XL Apparals Tally Connector",
                "Synchronization is in progress. Try exiting again after it finishes.", Forms.ToolTipIcon.Info);
            return;
        }
        _exiting = true;
        Shutdown();
    }

    private void RemoveTrayIcon()
    {
        if (_trayIcon is null) return;
        var menu = _trayIcon.ContextMenuStrip;
        var icon = _trayIcon.Icon;
        _trayIcon.Dispose();
        menu?.Dispose();
        icon?.Dispose();
        _trayIcon = null;
    }

    protected override void OnExit(ExitEventArgs e)
    {
        _exiting = true;
        _openWindowListener?.Unregister(null);
        _openWindowRequest?.Dispose();
        RemoveTrayIcon();
        _instance?.Dispose();
        base.OnExit(e);
    }

    private sealed class PinnedBackendHandler(string? origin)
        : DelegatingHandler(CreateTransport(origin))
    {
        private static HttpMessageHandler CreateTransport(string? origin)
        {
#if STOCKFLOW_ISOLATED_BACKEND_PROFILE
            var transport = new HttpClientHandler
            {
                AutomaticDecompression = System.Net.DecompressionMethods.GZip,
                AllowAutoRedirect = false,
                UseProxy = false,
                UseCookies = false,
            };
            var pin = typeof(App).Assembly.GetCustomAttributes<AssemblyMetadataAttribute>()
                .SingleOrDefault(entry => entry.Key == "StockFlowIsolatedTlsSha256")?.Value;
            if (origin is null || new Uri(origin) is not { IsLoopback: true, Scheme: "https" } || pin is not { Length: 64 })
                throw new InvalidOperationException("The isolated TLS certificate requires an HTTPS loopback origin and a certificate pin.");
            var digest = Convert.FromHexString(pin);
            transport.ServerCertificateCustomValidationCallback = (_, certificate, chain, errors) =>
                certificate is not null
                && CryptographicOperations.FixedTimeEquals(certificate.GetCertHash(HashAlgorithmName.SHA256), digest)
                && certificate.NotBefore.ToUniversalTime() <= DateTime.UtcNow
                && certificate.NotAfter.ToUniversalTime() > DateTime.UtcNow
                && (errors == SslPolicyErrors.None || (errors == SslPolicyErrors.RemoteCertificateChainErrors
                    && chain?.ChainStatus.All(status => status.Status == X509ChainStatusFlags.UntrustedRoot) == true));
            return transport;
#else
            return BackendHttpTransport.Create();
#endif
        }

        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
        {
            if (origin is null) throw new InvalidOperationException("Choose a verified StockFlow backend in Setup.");
            if (request.RequestUri is not { UserInfo: "" } uri || uri.GetLeftPart(UriPartial.Authority) != origin)
                throw new InvalidOperationException($"This build is configured for {origin}.");
            return base.SendAsync(request, ct);
        }
    }
}

