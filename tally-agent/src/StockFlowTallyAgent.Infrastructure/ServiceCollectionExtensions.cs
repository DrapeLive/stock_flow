using Microsoft.Extensions.DependencyInjection;
using StockFlowTallyAgent.Core.Interfaces;
using StockFlowTallyAgent.Infrastructure.Data;
using StockFlowTallyAgent.Infrastructure.Http;
using StockFlowTallyAgent.Infrastructure.Logging;
using StockFlowTallyAgent.Infrastructure.Odbc;
using StockFlowTallyAgent.Infrastructure.Sync;

namespace StockFlowTallyAgent.Infrastructure;

public static class ServiceCollectionExtensions
{
    public static IServiceCollection AddTallyAgentInfrastructure(this IServiceCollection services, string dataDir,
        bool actualMasterQualification = false)
    {
        Directory.CreateDirectory(dataDir);

        services.AddSingleton<IFileLogger>(_ =>
            new FileLogger(Path.Combine(dataDir, "logs", "agent.log")));
        services.AddSingleton<ISettingsRepository>(sp =>
            new SqliteSettingsRepository(
                Path.Combine(dataDir, "agent.db"),
                sp.GetRequiredService<IFileLogger>()));
        services.AddSingleton<ITallyDataSource, OdbcTallyDataSource>();
        services.AddHttpClient<XmlTallyDataSource>()
            .ConfigurePrimaryHttpMessageHandler(() => new HttpClientHandler { AllowAutoRedirect = false, UseProxy = false })
            .RedactLoggedHeaders(_ => true);
        services.AddHttpClient<TallyBackendClient>(client =>
        {
            client.Timeout = TimeSpan.FromMinutes(5);
        }).ConfigurePrimaryHttpMessageHandler(() => new HttpClientHandler { AllowAutoRedirect = false })
            .RedactLoggedHeaders(_ => true);
        services.AddSingleton<ITallySyncClient>(sp => sp.GetRequiredService<TallyBackendClient>());
        services.AddSingleton<ITallyInvoiceSyncClient>(sp => sp.GetRequiredService<TallyBackendClient>());
        services.AddSingleton<ITallyLedgerSyncClient>(sp => sp.GetRequiredService<TallyBackendClient>());
        services.AddSingleton(sp => new TallySyncService(sp.GetRequiredService<ITallyDataSource>(),
            sp.GetRequiredService<ITallySyncClient>(), sp.GetRequiredService<ISettingsRepository>(),
            sp.GetRequiredService<IFileLogger>(), sp.GetRequiredService<XmlTallyDataSource>(), actualMasterQualification));
        services.AddSingleton<TallyInvoiceSyncService>();
        services.AddSingleton<TallyLedgerSyncService>();
        services.AddSingleton<CompanyIdentityObservationService>();
        return services;
    }
}
