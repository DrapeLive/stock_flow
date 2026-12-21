using StockFlowTallyAgent.Desktop.Services;
using StockFlowTallyAgent.Desktop.Views;
using StockFlowTallyAgent.Core.Interfaces;
using StockFlowTallyAgent.Core.Models;
using StockFlowTallyAgent.Infrastructure.Sync;
using StockFlowTallyAgent.Infrastructure.Http;
using StockFlowTallyAgent.Infrastructure.Data;
using System.Windows.Threading;
using System.Windows;
using System.Windows.Controls;

namespace StockFlowTallyAgent.Desktop;

public partial class MainWindow : Window
{
    private const string OptionalObservation = "optional_observation";
    private static readonly IReadOnlyDictionary<string, int?> OptionalObservationInterval =
        new Dictionary<string, int?> { [OptionalObservation] = 60 };
    private const string ProviderRecovery = "provider_read_recovery";
    // The provider still enforces its separate 30-second read cooldown under the Windows leases.
    private static readonly IReadOnlyDictionary<string, int?> ProviderRecoveryInterval =
        new Dictionary<string, int?> { [ProviderRecovery] = 30 };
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
    private readonly Dictionary<(string Origin, string? Company, Guid? Epoch), ConnectorPollSchedule> _pollSchedules = new();
    private bool _requestRunning;
    internal bool IsSyncInProgress => _requestRunning || _dash.IsBusy || _settingsView.IsSetupBusy;
#if STOCKFLOW_ACTUAL_MASTER_BUILD
    private static bool PollManualCustomerRequests => App.BackendOrigin == "https://backendtest.xlapparals.in";
#else
    private static bool PollManualCustomerRequests => false;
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
        _dash.CanStartWork = () => !_transitioning && !_signedOut && App.BackendOrigin is not null;
        _settingsView.CanChangeNetworkSecurity = () => !_transitioning && !_requestRunning && !_dash.IsBusy;
        Navigate(_dash, BtnDashboard);
        _dash.HistoryRequested += showLast =>
        {
            _history.ShowLastSync = showLast;
            Navigate(_history, BtnHistory);
        };
        _dash.ScheduleRequested += () =>
        {
            Navigate(_settingsView, BtnSettings);
            _settingsView.FocusSyncPreferences();
        };
        InitializeToolbar();
        _requestTimer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(10) };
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
        if (_requestTimer.IsEnabled) PollSyncRequestsAsync(this, EventArgs.Empty);
    }

    private void Navigate(UserControl view, RadioButton selected)
    {
        _nav.Navigate(view);
        selected.IsChecked = true;
    }

    private void BtnDashboard_Click(object sender, RoutedEventArgs e) => Navigate(_dash, BtnDashboard);
    private void BtnSettings_Click(object sender, RoutedEventArgs e) => Navigate(_settingsView, BtnSettings);
    private void BtnHistory_Click(object sender, RoutedEventArgs e) => Navigate(_history, BtnHistory);
    private void BtnAbout_Click(object sender, RoutedEventArgs e)
    {
        if (!_transitioning) Navigate(_about, BtnAbout);
    }

    private async void PollSyncRequestsAsync(object? sender, EventArgs e)
    {
        if (_requestRunning || _transitioning || _signedOut || App.BackendOrigin is null) return;
        _requestRunning = true;
        try
        {
            var settings = await _settings.GetAsync();
            var backend = _client as TallyBackendClient;
            Task<ConnectionSettings>? currentWorkspace = null;
            Task<ConnectionSettings> PinCurrentAsync(ConnectionSettings current) =>
                currentWorkspace ??= backend!.PinWorkspaceAsync(current);
            await PollCompanyAsync(settings, pinWorkspace: backend is null ? null : PinCurrentAsync);
            if (!_transitioning && _settings is SqliteSettingsRepository journal && backend is not null)
            {
                var others = await journal.ReadOtherFleetCompaniesAsync(settings);
                if (others.Count == 0 || (await PinCurrentAsync(settings)).CommercialWorkspace is not { } workspace)
                    return;
                var brand = workspace.Split(':', 2)[0];
                foreach (var other in others)
                    await PollCompanyAsync(other, brand);
            }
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

    private async Task PollCompanyAsync(ConnectionSettings settings, string? requiredBrand = null,
        Func<ConnectionSettings, Task<ConnectionSettings>>? pinWorkspace = null)
    {
        if (_transitioning || settings.SignedOut) return;
        try
        {
            var key = (settings.BackendUrl.TrimEnd('/'), settings.PairedCompanyIdentifier, settings.SuccessorRuntime?.Epoch);
            if (!_pollSchedules.TryGetValue(key, out var schedule))
                _pollSchedules[key] = schedule = new ConnectorPollSchedule();
            var paired = settings.PairedCompanyIdentifier is not null;
            schedule.SelectConfiguration($"{settings.BackendUrl}\n{settings.AgentIdentifier}\n{settings.TallyCompanyIdentifier}\n{settings.AuthToken}\n{settings.ApiKey}\n{settings.FleetInstallation}\n{settings.FleetSecret}");
            if (!schedule.CanConnect) return;
            if (settings.PreparationOnly && settings.FleetInstallation is null)
            {
                await PollPreparedCompanyAsync(settings, requiredBrand is null);
                return;
            }
            if ((PollManualCustomerRequests || paired) && !settings.PreparationOnly && !ConnectorSetup.HasConfirmedPairedCompany(settings))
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
                    settings = await (pinWorkspace?.Invoke(settings) ?? backend.PinWorkspaceAsync(settings));
                    schedule.BackendReached();
                }
                catch (System.Net.Http.HttpRequestException ex)
                    when (ex.StatusCode is System.Net.HttpStatusCode.Unauthorized or System.Net.HttpStatusCode.Forbidden)
                {
                    schedule.ConfigurationRejected();
                    _logger.Info("XL Apparals rejected this connector. Check its enrollment in Setup.");
                    return;
                }
                catch (Exception ex) when (ex is System.Net.Http.HttpRequestException or TaskCanceledException)
                {
                    var delay = schedule.BackendUnavailable();
                    _logger.Info($"XL Apparals workspace unavailable. Check enrollment and connectivity. Next check in {delay} seconds.");
                    return;
                }
            }
            if (_transitioning) return;
            if (requiredBrand is not null && (settings.CommercialWorkspace?.StartsWith($"{requiredBrand}:", StringComparison.Ordinal) != true
                || !settings.ManagedFleet || (!settings.PreparationOnly && !settings.ApprovedXmlMaster && !settings.InstalledOptionalSales)))
                return;
            schedule.SelectWorkspace(settings.CommercialWorkspace, preserveMasterCheck: true);
            if (TallyNetworkSecurity.IsHeld(settings))
            {
                if (_invoiceSync.HasPendingInstalledInvoiceReport(settings))
                    await _invoiceSync.SendApprovedOptionalAsync(pinnedSettings: settings);
                if (settings.OperationalCompany)
                    await _ledgerSync.ProcessNextAsync(allowNewClaim: false, pinnedSettings: settings);
                if (requiredBrand is null)
                    _dash.DisplayFleetStatus("New Tally work is held. Verify the firewall in Advanced settings.");
                return;
            }
            if (TallySyncService.IsReadOnlyProviderHeld(settings))
            {
                // Terminal reports can still reach the backend while Tally is paused.
                if (_invoiceSync.HasPendingInstalledInvoiceReport(settings))
                    await _invoiceSync.SendApprovedOptionalAsync(pinnedSettings: settings);
                if (settings.OperationalCompany)
                    await _ledgerSync.ProcessNextAsync(allowNewClaim: false, pinnedSettings: settings);
                if (_transitioning) return;
                if (requiredBrand is null)
                    _dash.DisplayFleetStatus(XmlTallyDataSource.ReadOnlyProviderHeldMessage);
                if (!schedule.IsDue(ProviderRecovery, ProviderRecoveryInterval))
                    return;
                schedule.CompletePoll(ProviderRecovery);
                if (!await _sync.TryRecoverReadOnlyProviderAsync(settings) || _transitioning)
                    return;
                if (requiredBrand is null)
                    _dash.DisplayFleetStatus("Tally connection recovered. Synchronization can resume.");
            }
            if (settings.PreparationOnly)
            {
                await PollPreparedCompanyAsync(settings, requiredBrand is null);
                return;
            }
            if (!settings.OperationalCompany) return;
            if (paired)
            {
                if (!await _sync.RecoverInterruptedRegularizationAsync(settings))
                {
                    if (TallySyncService.IsProviderHeld(settings))
                        _dash.DisplayFleetStatus(XmlTallyDataSource.ProviderHeldMessage);
                    return;
                }
                if (_transitioning) return;
                var compatibility = requiredBrand is null && !_invoiceSync.HasPendingInstalledInvoiceReport(settings)
                    ? await _sync.CheckProviderCompatibilityAsync(settings) : null;
                if (compatibility is not null)
                {
                    _dash.DisplayFleetStatus(compatibility.Message);
                    if (!compatibility.CanReadMasters) return;
                }
                var routineTurn = schedule.RoutineSyncHasTurn && settings.ScheduledMasterRefreshDue
                    && settings.FleetPause is null && !_invoiceSync.HasPendingInstalledInvoiceReport(settings)
                    && TallySyncService.CanReadScheduledMasters(settings);
                if (!routineTurn && compatibility is null && await ProcessInvoiceWorkAsync(settings))
                {
                    schedule.CompleteInvoiceTurn();
                    return;
                }
                if (compatibility is null && settings.InstalledOptionalUpdateRequired)
                    _dash.DisplayFleetStatus("Update the Windows connector. Queued invoices will resume automatically.");
                if (!routineTurn && compatibility is null && settings.InstalledOptionalObservationRequested && schedule.IsDue(OptionalObservation, OptionalObservationInterval))
                {
                    schedule.CompletePoll(OptionalObservation);
                    await _dash.RunSyncAsync((ct, _) => _invoiceSync.ObserveInstalledOptionalAsync(settings, ct));
                    return;
                }
                var userRequested = settings.QueuedCustomerRefresh is not null;
                if (settings.FleetPause is null)
                {
                    if (userRequested)
                    {
                        if (!TallySyncService.CanReadQueuedCustomers(settings)) return;
                    }
                    else if (settings.ScheduledMasterRefreshDue)
                    {
                        if (!TallySyncService.CanReadScheduledMasters(settings)) return;
                    }
                    else if (PollManualCustomerRequests || !settings.AutoSyncEnabled
                        || !schedule.IsMasterCheckDue(settings.AutoSyncIntervalMinutes))
                        return;
                }
                else if (PollManualCustomerRequests) return;
                if (_client is not TallyBackendClient pairedBackend || !settings.ManagedFleet || !_sync.UsesApprovedXmlMaster(settings))
                {
                    schedule.CompleteMasterCheck();
                    _dash.DisplayFleetStatus("Automatic sync is waiting for an approved XML master profile.");
                    return;
                }
                var checkedWork = await _dash.RunSyncAsync((ct, progress) =>
                    new FleetWorker(pairedBackend, _settings).RunAsync(settings,
                        scoped => _sync.ProcessRefreshAsync(scoped, ct, progress), ct: ct, recoverActualMaster: true),
                    manual: userRequested);
                if (checkedWork && !_transitioning)
                {
                    schedule.CompleteMasterCheck();
                    if (compatibility is null && settings.InstalledOptionalSales && settings.FleetPause is null && !TallySyncService.IsProviderHeld(settings))
                    {
                        var refreshed = await pairedBackend.PinWorkspaceAsync(settings, refresh: true);
                        refreshed.ProviderWindow = null;
                        if (await ProcessInvoiceWorkAsync(refreshed)) schedule.CompleteInvoiceTurn();
                    }
                }
                return;
            }
            if (_client is TallyBackendClient fleetBackend && (settings.ManagedFleet || settings.FleetInstallation is not null))
            {
                var state = await new FleetWorker(fleetBackend, _settings).RunAsync(settings,
                    async scoped => { await ProcessWorkersAsync(scoped, schedule); return null; },
                    async scoped => { await _ledgerSync.ProcessNextAsync(allowNewClaim: false, pinnedSettings: scoped); },
                    recoverSyntheticMaster: _sync.UsesSyntheticMasterSource, recoverSyntheticAccounting: _sync.UsesSyntheticAccountingSource,
                    recoverActualMaster: _sync.UsesApprovedXmlMaster(settings));
                _dash.DisplayFleetStatus(state);
            }
            else await ProcessWorkersAsync(settings, schedule);
        }
        catch (Exception ex)
        {
            _logger.Error("Queued sync request polling failed", ex);
        }
    }

    private async Task<bool> ProcessInvoiceWorkAsync(ConnectionSettings settings)
    {
        if (_transitioning) return false;
        if (settings.InvoiceSetupCheckRequested && settings.FleetPause is null)
        {
            await _dash.RunSyncAsync(async (ct, _) =>
            {
                var result = await _sync.ProcessInvoiceSetupCheckAsync(settings, ct);
                ct.ThrowIfCancellationRequested();
                if (!_transitioning && !settings.InvoiceClaimsPaused && !TallySyncService.IsProviderHeld(settings)
                    && _client is TallyBackendClient backend)
                {
                    var refreshed = await backend.PinWorkspaceAsync(settings, ct, refresh: true);
                    if (refreshed.InstalledOptionalRequested && !refreshed.InvoiceSetupCheckRequested)
                    {
                        refreshed.ProviderWindow = null;
                        return await _invoiceSync.SendApprovedOptionalAsync(ct, pinnedSettings: refreshed);
                    }
                }
                return result;
            }, manual: true);
            return true;
        }
        if (_invoiceSync.HasPendingInstalledInvoiceReport(settings)
            || settings.InstalledOptionalRequested && !settings.InvoiceClaimsPaused && settings.FleetPause is null)
        {
            await _dash.RunSyncAsync(async (ct, _) =>
                await _invoiceSync.SendApprovedOptionalAsync(ct, pinnedSettings: settings), manual: true);
            return true;
        }
        return false;
    }

    private async Task PollPreparedCompanyAsync(ConnectionSettings settings, bool selected)
    {
        if (_transitioning) return;
        if (!selected)
        {
            await _sync.ProcessPreparedMastersAsync(settings, manual: false);
            return;
        }
        if (await _dash.RefreshPreparedReadinessAsync(settings))
            await _dash.RunSyncAsync((ct, progress) => _sync.ProcessPreparedMastersAsync(settings, manual: false, ct, progress));
    }

    private async Task ProcessWorkersAsync(ConnectionSettings settings, ConnectorPollSchedule schedule)
    {
        if (_transitioning) return;
        if (TallySyncService.IsProviderHeld(settings))
        {
            _dash.DisplayFleetStatus(XmlTallyDataSource.ProviderHeldMessage);
            return;
        }
        schedule.SelectWorkspace(settings.CommercialWorkspace);
        await schedule.RunCycleAsync(settings.PollIntervals,
            () => _ledgerSync.ProcessNextAsync(allowNewClaim: false, pinnedSettings: settings),
            () => !_transitioning && settings.ManagedFleet ? _observations.ProcessNextAsync(settings) : Task.CompletedTask,
            async operation =>
            {
                if (_transitioning || TallySyncService.IsProviderHeld(settings)) return;
                try
                {
                    if (operation == "invoice_poll")
                        await _invoiceSync.ProcessNextAsync(pinnedSettings: settings);
                    else
                        await _ledgerSync.ProcessNextAsync(pinnedSettings: settings);
                }
                catch (Exception ex) when (!settings.ManagedFleet) { _logger.Error($"Connector {operation} failed", ex); }
            },
            async () => { if (!_transitioning) await _sync.ProcessRefreshAsync(settings); });
    }
}
