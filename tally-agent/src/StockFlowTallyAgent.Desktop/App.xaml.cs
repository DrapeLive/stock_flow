using Microsoft.Extensions.DependencyInjection;
using StockFlowTallyAgent.Desktop.Services;
using StockFlowTallyAgent.Desktop.Views;
using StockFlowTallyAgent.Core.Interfaces;
using StockFlowTallyAgent.Infrastructure;
using System.ComponentModel;
using System.IO;
using System.Net.Http;
using System.Net.Security;
using System.Reflection;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using System.Text;
using System.Windows;
using Forms = System.Windows.Forms;

namespace StockFlowTallyAgent.Desktop;

public partial class App : Application
{
    private readonly IServiceProvider _services;
    private readonly string _profileDirectory;
    private string BackgroundPreferencePath => Path.Combine(_profileDirectory, "run-in-background");
    private Forms.NotifyIcon? _trayIcon;
    private Mutex? _instance;
    private bool _exiting;
    internal bool RunInBackground { get; private set; }

#if STOCKFLOW_ACTUAL_MASTER_BUILD
    internal static string? BackendOrigin { get; } = ReadApprovedOrigin() ?? "http://127.0.0.1:8014";
#elif STOCKFLOW_TEST_BUILD
    internal static string? BackendOrigin => "http://127.0.0.1:8013";
#else
    internal static string? BackendOrigin { get; } = ReadApprovedOrigin();
#endif

#if !STOCKFLOW_TEST_BUILD || STOCKFLOW_ACTUAL_MASTER_BUILD
    private static string? ReadApprovedOrigin()
    {
        var configured = typeof(App).Assembly.GetCustomAttributes<AssemblyMetadataAttribute>()
            .SingleOrDefault(entry => entry.Key == "StockFlowBackendOrigin")?.Value;
        if (string.IsNullOrEmpty(configured)) return null;
        if (!Uri.TryCreate(configured, UriKind.Absolute, out var origin)
            || origin is not { Scheme: "https", UserInfo: "", AbsolutePath: "/", Query: "", Fragment: "" })
            throw new InvalidOperationException("The configured XL Apparals backend must be an HTTPS origin.");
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
        var dataDir = Path.Combine(
            Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
            "StockFlowTallyAgent");
#if STOCKFLOW_ISOLATED_BACKEND_PROFILE
        // The protected credentials and recovery journal belong to one backend origin.
        var originHash = SHA256.HashData(Encoding.UTF8.GetBytes(BackendOrigin!));
        dataDir = Path.Combine(dataDir, "profiles", Convert.ToHexString(originHash));
#endif
#endif

        _profileDirectory = dataDir;
        var services = new ServiceCollection();
#if STOCKFLOW_ACTUAL_MASTER_BUILD
        services.AddTallyAgentInfrastructure(dataDir, actualMasterQualification: true);
#else
        services.AddTallyAgentInfrastructure(dataDir);
#endif
        if (BackendOrigin is { } origin)
        {
            services.AddHttpClient<Infrastructure.Http.TallyBackendClient>()
                .ConfigurePrimaryHttpMessageHandler(() => new PinnedBackendHandler(origin));
            services.AddSingleton<HttpClient>(_ => new HttpClient(new PinnedBackendHandler(origin)));
        }
        else
            services.AddSingleton<HttpClient>();
        services.AddSingleton<Infrastructure.Sync.ConnectorSetup>();
        services.AddSingleton<NavigationService>();
        services.AddSingleton<DashboardView>();
        services.AddSingleton<SettingsView>();
        services.AddSingleton<HistoryView>();
        services.AddSingleton<AboutView>();
        services.AddSingleton<MainWindow>();
        _services = services.BuildServiceProvider();
    }

    protected override void OnStartup(StartupEventArgs e)
    {
        base.OnStartup(e);
        RunInBackground = File.Exists(BackgroundPreferencePath);
        try
        {
            var profileHash = SHA256.HashData(Encoding.UTF8.GetBytes(_profileDirectory.ToUpperInvariant()));
            _instance = new Mutex(false, $@"Local\StockFlowTallyAgent.{Convert.ToHexString(profileHash)}", out var firstInstance);
            if (!firstInstance)
            {
                Shutdown();
                return;
            }
            var main = _services.GetRequiredService<MainWindow>();
            MainWindow = main;
#if STOCKFLOW_ACTUAL_MASTER_BUILD
            main.Title += " [Tally Qualification]";
#elif STOCKFLOW_TEST_BUILD
            main.Title += " [Phase 13B.0 Test Build]";
#endif
            main.Closing += HideOnClose;
            if (RunInBackground) ShowTrayIcon();
            else main.Show();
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
        if (!RunInBackground || _exiting) return;
        e.Cancel = true;
        MainWindow.Hide();
    }

    private void OpenWindow()
    {
        MainWindow.Show();
        if (MainWindow.WindowState == WindowState.Minimized) MainWindow.WindowState = WindowState.Normal;
        MainWindow.Activate();
    }

    private void ShowTrayIcon()
    {
        var menu = new Forms.ContextMenuStrip();
        menu.Items.Add("Open connector", null, (_, _) => Dispatcher.InvokeAsync(OpenWindow));
        menu.Items.Add("Exit connector", null, (_, _) => Dispatcher.InvokeAsync(ExitFromTray));
        _trayIcon = new Forms.NotifyIcon
        {
            Icon = System.Drawing.SystemIcons.Application,
            Text = "XL Apparals Tally Connector",
            ContextMenuStrip = menu
        };
        _trayIcon.DoubleClick += (_, _) => Dispatcher.InvokeAsync(OpenWindow);
        _trayIcon.Visible = true;
    }

    private void ExitFromTray()
    {
        if (((MainWindow)MainWindow).IsSyncInProgress)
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
        _trayIcon.Dispose();
        menu?.Dispose();
        _trayIcon = null;
    }

    protected override void OnExit(ExitEventArgs e)
    {
        RemoveTrayIcon();
        _instance?.Dispose();
        base.OnExit(e);
    }

    private sealed class PinnedBackendHandler(string origin)
        : DelegatingHandler(CreateTransport(origin))
    {
        private static HttpClientHandler CreateTransport(string origin)
        {
            var transport = new HttpClientHandler { AllowAutoRedirect = false, UseProxy = false };
#if STOCKFLOW_ISOLATED_BACKEND_PROFILE
            var pin = typeof(App).Assembly.GetCustomAttributes<AssemblyMetadataAttribute>()
                .SingleOrDefault(entry => entry.Key == "StockFlowIsolatedTlsSha256")?.Value;
            if (pin is not null)
            {
                if (new Uri(origin) is not { IsLoopback: true, Scheme: "https" } || pin.Length != 64)
                    throw new InvalidOperationException("The isolated TLS certificate requires an HTTPS loopback origin.");
                var digest = Convert.FromHexString(pin);
                transport.ServerCertificateCustomValidationCallback = (_, certificate, chain, errors) =>
                    certificate is not null
                    && CryptographicOperations.FixedTimeEquals(certificate.GetCertHash(HashAlgorithmName.SHA256), digest)
                    && certificate.NotBefore.ToUniversalTime() <= DateTime.UtcNow
                    && certificate.NotAfter.ToUniversalTime() > DateTime.UtcNow
                    && (errors == SslPolicyErrors.None || (errors == SslPolicyErrors.RemoteCertificateChainErrors
                        && chain?.ChainStatus.All(status => status.Status == X509ChainStatusFlags.UntrustedRoot) == true));
            }
#endif
            return transport;
        }

        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
        {
            if (request.RequestUri is not { UserInfo: "" } uri || uri.GetLeftPart(UriPartial.Authority) != origin)
                throw new InvalidOperationException($"This build is configured for {origin}.");
            return base.SendAsync(request, ct);
        }
    }
}

