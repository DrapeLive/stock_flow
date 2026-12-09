using StockFlowTallyAgent.Desktop.Services;
using StockFlowTallyAgent.Desktop.Views;
using StockFlowTallyAgent.Core.Interfaces;
using StockFlowTallyAgent.Core.Models;
using StockFlowTallyAgent.Infrastructure.Sync;
using StockFlowTallyAgent.Infrastructure.Http;
using System.Windows.Threading;
using System.Windows;
using System.Windows.Controls;

namespace StockFlowTallyAgent.Desktop;

public partial class MainWindow : Window
{
    private readonly NavigationService _nav;
    private readonly DashboardView _dash;
    private readonly SettingsView _settingsView;
    private readonly HistoryView _history;
    private readonly AboutView _about;
    private readonly ISettingsRepository _settings;
    private readonly ITallySyncClient _client;
    private readonly TallySyncService _sync;
    private readonly TallyInvoiceSyncService _invoiceSync;
    private readonly TallyLedgerSyncService _ledgerSync;
    private readonly CompanyIdentityObservationService _observations;
    private readonly IFileLogger _logger;
    private readonly DispatcherTimer _requestTimer;
    private readonly ConnectorPollSchedule _pollSchedule = new();
    private bool _requestRunning;
    private DateTimeOffset _nextRegularizationCheck;
    internal bool IsSyncInProgress => _requestRunning || _dash.IsSyncInProgress;
#if STOCKFLOW_ACTUAL_MASTER_BUILD
    private static bool PollManualCustomerRequests => App.BackendOrigin == "https://backendtest.xlapparals.in";
#else
    private const bool PollManualCustomerRequests = false;
#endif

    public MainWindow(
        NavigationService nav,
        DashboardView dash,
        SettingsView settings,
        HistoryView history,
        AboutView about,
        ISettingsRepository settingsRepository,
        ITallySyncClient client,
        TallySyncService sync,
        TallyInvoiceSyncService invoiceSync,
        TallyLedgerSyncService ledgerSync,
        CompanyIdentityObservationService observations,
        IFileLogger logger)
    {
        InitializeComponent();
        _nav = nav;
        _dash = dash;
        _settingsView = settings;
        _history = history;
        _about = about;
        _settings = settingsRepository;
        _client = client;
        _sync = sync;
        _invoiceSync = invoiceSync;
        _ledgerSync = ledgerSync;
        _observations = observations;
        _logger = logger;
        _nav.Initialize(MainContent);
        Navigate(_dash, BtnDashboard);
        _dash.HistoryRequested += () => Navigate(_history, BtnHistory);
        Loaded += async (_, _) =>
        {
            if (App.BackendOrigin is null) return;
            try
            {
                var current = await _settings.GetAsync();
                if (string.IsNullOrEmpty(current.TallyCompanyIdentifier)) Navigate(_settingsView, BtnSettings);
            }
            catch (Exception error)
            {
                _logger.Info($"Setup status unavailable ({error.GetType().Name}).");
            }
        };
        _requestTimer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(15) };
        _requestTimer.Tick += PollSyncRequestsAsync;
        Closed += (_, _) => _requestTimer.Stop();
    }

    internal void StartPolling()
    {
#if !STOCKFLOW_TEST_BUILD
        _requestTimer.Start();
#elif STOCKFLOW_ACTUAL_MASTER_BUILD
        if (PollManualCustomerRequests) _requestTimer.Start();
#endif
    }

    private void Navigate(UserControl view, RadioButton selected)
    {
        _nav.Navigate(view);
        selected.IsChecked = true;
    }

    private void BtnDashboard_Click(object sender, RoutedEventArgs e) => Navigate(_dash, BtnDashboard);
    private void BtnSettings_Click(object sender, RoutedEventArgs e) => Navigate(_settingsView, BtnSettings);
    private void BtnHistory_Click(object sender, RoutedEventArgs e) => Navigate(_history, BtnHistory);
    private void BtnAbout_Click(object sender, RoutedEventArgs e) => Navigate(_about, BtnAbout);

    private async void PollSyncRequestsAsync(object? sender, EventArgs e)
    {
        if (_requestRunning) return;
        _requestRunning = true;
        try
        {
            var settings = await _settings.GetAsync();
            var paired = settings.PairedCompanyIdentifier is not null;
            _pollSchedule.SelectConfiguration($"{settings.BackendUrl}\n{settings.AgentIdentifier}\n{settings.TallyCompanyIdentifier}\n{settings.AuthToken}\n{settings.ApiKey}");
            if (!_pollSchedule.CanConnect) return;
            if (settings.PreparationOnly)
            {
                await _sync.ProcessPreparedMastersAsync(settings, manual: false);
                return;
            }
            if (PollManualCustomerRequests && !ConnectorSetup.HasConfirmedPairedCompany(settings)) return;
            if (!PollManualCustomerRequests && paired && (!settings.AutoSyncEnabled || !ConnectorSetup.HasConfirmedPairedCompany(settings)
                || !_pollSchedule.IsMasterCheckDue(settings.AutoSyncIntervalMinutes)))
                return;
            if (!paired && string.IsNullOrWhiteSpace(settings.FleetInstallation))
            {
                try { await _observations.ProcessNextAsync(settings); }
                catch (Exception ex) { _logger.Info($"Company identity observation unavailable ({ex.GetType().Name})."); }
            }
            if (string.IsNullOrWhiteSpace(settings.TallyCompanyIdentifier))
                return;
            if (_client is TallyBackendClient backend)
            {
                try
                {
                    settings = await backend.PinWorkspaceAsync(settings);
                    _pollSchedule.BackendReached();
                }
                catch (System.Net.Http.HttpRequestException ex)
                    when (ex.StatusCode is System.Net.HttpStatusCode.Unauthorized or System.Net.HttpStatusCode.Forbidden)
                {
                    _pollSchedule.ConfigurationRejected();
                    _logger.Info("XL Apparals rejected this connector. Check its enrollment in Setup.");
                    return;
                }
                catch (Exception ex) when (ex is System.Net.Http.HttpRequestException or TaskCanceledException)
                {
                    var delay = _pollSchedule.BackendUnavailable();
                    _logger.Info($"XL Apparals workspace unavailable. Check enrollment and connectivity. Next check in {delay} seconds.");
                    return;
                }
            }
            if (paired)
            {
                _pollSchedule.SelectWorkspace(settings.CommercialWorkspace);
                if (!await _sync.RecoverInterruptedRegularizationAsync(settings))
                {
                    if (TallySyncService.IsProviderHeld(settings))
                        _dash.DisplayFleetStatus(XmlTallyDataSource.ProviderHeldMessage);
                    return;
                }
                if (settings.InvoiceSetupCheckRequested)
                {
                    await _dash.RunSyncAsync((ct, _) => _sync.ProcessInvoiceSetupCheckAsync(settings, ct), manual: true);
                    return;
                }
                if (settings.InstalledOptionalRequested && !settings.InvoiceClaimsPaused)
                {
                    await _dash.RunSyncAsync(async (ct, _) =>
                        await _invoiceSync.SendApprovedOptionalAsync(ct), manual: true);
                    return;
                }
                if (settings.InstalledOptionalObservationRequested && DateTimeOffset.UtcNow >= _nextRegularizationCheck)
                {
                    _nextRegularizationCheck = DateTimeOffset.UtcNow.AddMinutes(1);
                    await _dash.RunSyncAsync((ct, _) => _invoiceSync.ObserveInstalledOptionalAsync(settings, ct));
                    return;
                }
                if (PollManualCustomerRequests && (settings.FleetPause is not null
                    || !TallySyncService.CanReadQueuedCustomers(settings)))
                    return;
                if (_client is not TallyBackendClient pairedBackend || !settings.ManagedFleet || !_sync.UsesApprovedXmlMaster(settings))
                {
                    _pollSchedule.CompleteMasterCheck();
                    _dash.DisplayFleetStatus("Automatic sync is waiting for an approved XML master profile.");
                    return;
                }
                var checkedWork = await _dash.RunSyncAsync((ct, progress) =>
                    new FleetWorker(pairedBackend, _settings).RunAsync(settings,
                        scoped => _sync.ProcessRefreshAsync(scoped, ct, progress), ct: ct, recoverActualMaster: true),
                    manual: PollManualCustomerRequests);
                if (checkedWork) _pollSchedule.CompleteMasterCheck();
                return;
            }
            if (_client is TallyBackendClient fleetBackend && (settings.ManagedFleet || settings.FleetInstallation is not null))
            {
                var state = await new FleetWorker(fleetBackend, _settings).RunAsync(settings,
                    async scoped => { await ProcessWorkersAsync(scoped); return null; },
                    async scoped => { await _ledgerSync.ProcessNextAsync(allowNewClaim: false, pinnedSettings: scoped); },
                    recoverSyntheticMaster: _sync.UsesSyntheticMasterSource, recoverSyntheticAccounting: _sync.UsesSyntheticAccountingSource,
                    recoverActualMaster: _sync.UsesApprovedXmlMaster(settings));
                _dash.DisplayFleetStatus(state);
            }
            else await ProcessWorkersAsync(settings);
        }
        catch (Exception ex)
        {
            _logger.Error("Queued sync request polling failed", ex);
        }
        finally
        {
            _requestRunning = false;
        }
    }

    private async Task ProcessWorkersAsync(ConnectionSettings settings)
    {
        if (TallySyncService.IsProviderHeld(settings))
        {
            _dash.DisplayFleetStatus(XmlTallyDataSource.ProviderHeldMessage);
            return;
        }
        _pollSchedule.SelectWorkspace(settings.CommercialWorkspace);
        await _pollSchedule.RunCycleAsync(settings.PollIntervals,
            () => _ledgerSync.ProcessNextAsync(allowNewClaim: false, pinnedSettings: settings),
            () => settings.ManagedFleet ? _observations.ProcessNextAsync(settings) : Task.CompletedTask,
            async operation =>
            {
                if (TallySyncService.IsProviderHeld(settings)) return;
                try
                {
                    if (operation == "invoice_poll")
                        await _invoiceSync.ProcessNextAsync(pinnedSettings: settings);
                    else
                        await _ledgerSync.ProcessNextAsync(pinnedSettings: settings);
                }
                catch (Exception ex) when (!settings.ManagedFleet) { _logger.Error($"Connector {operation} failed", ex); }
            },
            async () => { await _sync.ProcessRefreshAsync(settings); });
    }
}
