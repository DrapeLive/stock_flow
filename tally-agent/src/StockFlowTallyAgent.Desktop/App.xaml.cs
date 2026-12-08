using Microsoft.Extensions.DependencyInjection;
using StockFlowTallyAgent.Desktop.Services;
using StockFlowTallyAgent.Desktop.Views;
using StockFlowTallyAgent.Infrastructure;
using System.IO;
using System.Net.Http;
using System.Reflection;
using System.Windows;

namespace StockFlowTallyAgent.Desktop;

public partial class App : Application
{
    private readonly IServiceProvider _services;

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
        var originHash = System.Security.Cryptography.SHA256.HashData(System.Text.Encoding.UTF8.GetBytes(BackendOrigin!));
        dataDir = Path.Combine(dataDir, "profiles", Convert.ToHexString(originHash));
#endif
#endif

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
        try
        {
            var main = _services.GetRequiredService<MainWindow>();
#if STOCKFLOW_ACTUAL_MASTER_BUILD
            main.Title += " [Tally Qualification]";
#elif STOCKFLOW_TEST_BUILD
            main.Title += " [Phase 13B.0 Test Build]";
#endif
            main.Show();
        }
        catch (Exception ex)
        {
            MessageBox.Show(ex.ToString(), "Startup Error", MessageBoxButton.OK, MessageBoxImage.Error);
            Shutdown();
        }
    }

    private sealed class PinnedBackendHandler(string origin)
        : DelegatingHandler(new HttpClientHandler { AllowAutoRedirect = false, UseProxy = false })
    {
        protected override Task<HttpResponseMessage> SendAsync(HttpRequestMessage request, CancellationToken ct)
        {
            if (request.RequestUri is not { UserInfo: "" } uri || uri.GetLeftPart(UriPartial.Authority) != origin)
                throw new InvalidOperationException($"This build is configured for {origin}.");
            return base.SendAsync(request, ct);
        }
    }
}

