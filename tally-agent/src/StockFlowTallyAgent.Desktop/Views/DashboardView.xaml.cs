using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Threading;
using System.Net.Http;
using StockFlowTallyAgent.Core.Interfaces;
using StockFlowTallyAgent.Core.Models;
using StockFlowTallyAgent.Desktop.Services;
using StockFlowTallyAgent.Infrastructure.Http;
using StockFlowTallyAgent.Infrastructure.Sync;

namespace StockFlowTallyAgent.Desktop.Views;

public partial class DashboardView : UserControl
{
    private readonly ISettingsRepository _settings;
    private readonly IFileLogger _logger;
    private readonly TallySyncService _sync;
    private readonly TallyInvoiceSyncService _invoices;
    private readonly ConnectorSetup _setup;
    private bool _refreshing;
    private (string Backend, string? Company, Guid? Generation)? _displayedScope;
    internal event Action<bool>? HistoryRequested;
    internal event Action? ScheduleRequested;
    internal Func<bool>? CanStartWork { get; set; }

    public DashboardView(ISettingsRepository settings, IFileLogger logger, TallySyncService sync, ConnectorSetup setup,
        TallyInvoiceSyncService invoices)
    {
        InitializeComponent();
        _settings = settings;
        _logger = logger;
        _sync = sync;
        _invoices = invoices;
        _setup = setup;
        Loaded += async (_, _) => await RefreshAsync();
    }

    private bool _syncRunning = false;
    internal bool IsBusy => _syncRunning || _refreshing;
    private CancellationTokenSource? _syncCancellation;
    private bool _publicationConfirmed;
    private bool _verifyExistingInvoice;

    private void CancelSync_Click(object sender, RoutedEventArgs e)
    {
        CancelSyncButton.IsEnabled = false;
        StatusText.Text = "Stopping synchronization. Tally may still be processing its current request.";
        FinishProgress("Stopping sync…");
        _syncCancellation?.Cancel();
    }

    private void SetState(string state) => StateText.Text = state;

    private void DisplayProgress(SyncProgress progress)
    {
        _publicationConfirmed = progress.Published;
        ProgressStageText.Text = progress.Message;
        var hasCount = progress.Records.HasValue && progress.TotalRecords.HasValue;
        var total = progress.TotalRecords.GetValueOrDefault();
        var fraction = total > 0
            ? Math.Clamp((double)progress.Records.GetValueOrDefault() / total, 0, 1)
            : 0;
        SyncProgressBar.IsIndeterminate = !progress.Published && !(hasCount && total > 0);
        SyncProgressBar.Value = progress.Published ? 100 : fraction * 100;
        ProgressCountText.Visibility = hasCount ? Visibility.Visible : Visibility.Collapsed;
        if (hasCount)
        {
            var detail = progress.Published ? " published"
                : total > 0 ? $" · {fraction:P0} of this step" : "";
            ProgressCountText.Text = $"{progress.Records:N0} of {progress.TotalRecords:N0} records{detail}";
        }
    }

    private void FinishProgress(string message)
    {
        if (_publicationConfirmed) return;
        ProgressStageText.Text = message;
        SyncProgressBar.IsIndeterminate = false;
        SyncProgressBar.Value = 0;
        ProgressCountText.Visibility = Visibility.Collapsed;
    }

    internal void DisplayFleetStatus(string? status)
    {
        if (!_syncRunning && status is not null)
            StatusText.Text = status;
    }

    private async void Refresh_Click(object sender, RoutedEventArgs e) => await RefreshAsync();
    private void History_Click(object sender, RoutedEventArgs e) => HistoryRequested?.Invoke(false);
    private void LastSync_Click(object sender, RoutedEventArgs e) => HistoryRequested?.Invoke(true);
    private void Schedule_Click(object sender, RoutedEventArgs e) => ScheduleRequested?.Invoke();

    private void MetricsGrid_SizeChanged(object sender, SizeChangedEventArgs e)
    {
        if (e.WidthChanged && sender is UniformGrid metrics)
            metrics.Columns = e.NewSize.Width >= 670 ? 4 : 2;
    }

    private async void OptionalSales_Click(object sender, RoutedEventArgs e)
    {
        if (_syncRunning || CanStartWork?.Invoke() == false) return;
        _syncRunning = true;
        OptionalSalesButton.IsEnabled = false;
        SyncNowButton.IsEnabled = false;
        StatusText.Text = "Checking the approved Optional Sales invoice…";
        try
        {
            if (!_verifyExistingInvoice && TallyNetworkSecurity.IsHeld(await _settings.GetAsync()))
            {
                StatusText.Text = "New Tally work is held. Verify the firewall in Advanced settings.";
                return;
            }
            StatusText.Text = await _invoices.SendApprovedOptionalAsync(recoverHeld: _verifyExistingInvoice);
        }
        catch (Exception error)
        {
            _logger.Info($"Optional Sales unavailable ({error.GetType().Name}).");
            StatusText.Text = "Optional Sales is held. Check the original job in XL Apparals and refresh.";
        }
        finally
        {
            _syncRunning = false;
            OptionalSalesButton.IsEnabled = true;
            await RefreshAsync();
        }
    }
#if STOCKFLOW_TEST_BUILD && !STOCKFLOW_ACTUAL_MASTER_BUILD
    private void SyncNow_Click(object sender, RoutedEventArgs e)
    {
        StatusText.Text = "Provider synchronization is unavailable in this manual test build.";
    }
#else
    private async void SyncNow_Click(object sender, RoutedEventArgs e) =>
        await RunSyncAsync(async (ct, progress) => TallyNetworkSecurity.IsHeld(await _settings.GetAsync(ct))
            ? "New Tally work is held. Verify the firewall in Advanced settings."
            : await _sync.SyncNowAsync(ct, progress), manual: true);
#endif

    internal async Task<bool> RunSyncAsync(Func<CancellationToken, IProgress<SyncProgress>, Task<string?>> check, bool manual = false)
    {
        if (_syncRunning || CanStartWork?.Invoke() == false) return false;
        _syncRunning = true;
        var syncEnabled = SyncNowButton.IsEnabled;
        var optionalSalesEnabled = OptionalSalesButton.IsEnabled;
        SyncNowButton.IsEnabled = false;
        OptionalSalesButton.IsEnabled = false;
        using var cancellation = new CancellationTokenSource();
        _syncCancellation = cancellation;
        var visible = false;
        void ShowActivity()
        {
            visible = true;
            CancelSyncButton.IsEnabled = true;
            CancelSyncButton.Visibility = Visibility.Visible;
            StatusText.Text = string.Empty;
            SetState(manual ? "Syncing" : "Automatic sync");
        }
        if (manual)
        {
            ShowActivity();
            DisplayProgress(new("Checking the workspace and sync request…"));
        }

        try
        {
            var progress = new Progress<SyncProgress>(update =>
            {
                if (ReferenceEquals(_syncCancellation, cancellation) && !cancellation.IsCancellationRequested)
                {
                    if (!visible) ShowActivity();
                    DisplayProgress(update);
                }
            });
            var result = await check(cancellation.Token, progress);
            // Apply updates already queued on the dispatcher before rendering the result.
            await System.Windows.Threading.Dispatcher.Yield(DispatcherPriority.Background);
            if (result is not null) StatusText.Text = result;
            if (visible)
            {
                FinishProgress("Sync check finished");
                SetState(_publicationConfirmed ? "Completed" : "Ready");
            }
        }
        catch (OperationCanceledException) when (cancellation.IsCancellationRequested)
        {
            StatusText.Text = "Synchronization cancelled.";
            FinishProgress("Sync cancelled");
            SetState("Cancelled");
        }
        catch (TallyCompanyFolderRequiredException ex)
        {
            StatusText.Text = string.Empty;
            SyncReadinessText.Text = ex.Message;
            FinishProgress("Waiting for company folder");
            SetState("Company folder required");
        }
        catch (AmbiguousTallyCompanyException ex)
        {
            StatusText.Text = ex.Message;
            FinishProgress("Waiting for Tally company verification");
            SetState("Company verification required");
        }
        catch (HttpRequestException ex) when (ex.StatusCode == System.Net.HttpStatusCode.Conflict)
        {
            StatusText.Text = "The backend reports unresolved synchronization work. Open last sync details to see what needs attention.";
            FinishProgress("Waiting for synchronization recovery");
            SetState("Waiting for recovery");
        }
        catch (Exception ex)
        {
#if !STOCKFLOW_ACTUAL_MASTER_BUILD
            _logger.Error("Sync check failed", ex);
#endif
            StatusText.Text = $"Sync failed: {ex.GetType().Name}";
            if (visible)
            {
                FinishProgress("Sync stopped");
                SetState("Failed");
            }
        }
        finally
        {
            _syncRunning = false;
            _syncCancellation = null;
            CancelSyncButton.Visibility = Visibility.Collapsed;
            SyncNowButton.IsEnabled = syncEnabled;
            OptionalSalesButton.IsEnabled = optionalSalesEnabled;
            if (visible) await RefreshAsync();
        }
        return true;
    }

    internal async Task<bool> RefreshPreparedReadinessAsync(ConnectionSettings settings)
    {
        if (_syncRunning) return false;
        var readiness = await _sync.ReadPreparedSyncReadinessAsync(settings);
        if (_syncRunning) return false;
        SyncNowButton.Content = "Sync now";
        SyncNowButton.IsEnabled = readiness.CanSync;
        if (readiness.CanSync && _publicationConfirmed)
        {
            SetState("Completed");
            SyncReadinessText.Text = "Initial ledger import complete. Review workspace activation in Tally Integration.";
        }
        else
        {
            SetState(readiness.State);
            SyncReadinessText.Text = readiness.Message;
        }
        return readiness.CanSync;
    }

    private async Task RefreshAsync()
    {
        if (_refreshing) return;
        _refreshing = true;
        try
        {
            EvidenceText.Text = "Current synchronization evidence unavailable.";
            OptionalSalesButton.Visibility = Visibility.Collapsed;
            var settings = await _settings.GetAsync();
            TallySyncService.ProviderCompatibilityStatus? compatibility = null;
            var scope = (settings.BackendUrl, settings.PairedCompanyIdentifier ?? settings.TallyCompanyIdentifier,
                settings.SuccessorRuntime?.Epoch);
            if (!_syncRunning && _displayedScope is { } previous && previous != scope)
            {
                _publicationConfirmed = false;
                FinishProgress("Waiting for a sync");
                SetState("Checking setup…");
                StatusText.Text = string.Empty;
            }
            _displayedScope = scope;
            if (settings.PreparationOnly && settings.FleetInstallation is not null && App.BackendOrigin is { } enrolledOrigin)
                settings = await _setup.ReadWorkspaceAsync(enrolledOrigin, CancellationToken.None);
            var target = FirstNonEmpty(settings.Dsn, settings.ConnectionString);
            LedgerCountText.Text = "—";
            AutoSyncText.Text = settings.AutoSyncEnabled ? $"Every {settings.AutoSyncIntervalMinutes:N0} min" : "Off";

            DsnText.Text = string.IsNullOrWhiteSpace(target)
                ? "No Tally connection configured."
                : "Tally connection configured.";
            LastTestedText.Text = settings.LastTestedAt is null
                ? "Never tested."
                : $"Last tested: {settings.LastTestedAt.Value.ToLocalTime():g}";
            CompanyText.Text = string.IsNullOrWhiteSpace(settings.CompanyName)
                ? "Select in Setup"
                : settings.CompanyName;
            LastSyncText.Text = settings.LastSyncAt is null
                ? "—"
                : $"{settings.LastSyncAt.Value.ToLocalTime():dd MMM yyyy, h:mm tt}";
            RegistrationText.Text = string.IsNullOrWhiteSpace(settings.AuthToken)
                ? "Agent: not registered"
                : "Agent: registered";
            if (settings.PreparationOnly)
            {
                RegistrationText.Text = $"XL Apparals connected · {settings.BusinessName}";
                DsnText.Text = "Company identity verified · Preparation only";
                EvidenceText.Text = string.Empty;
                await RefreshPreparedReadinessAsync(settings);
            }
            else if (App.BackendOrigin is { } origin && (settings.PairedCompanyIdentifier is not null || settings.FleetInstallation is not null))
            {
                SyncNowButton.IsEnabled = false;
                RegistrationText.Text = "Checking XL Apparals…";
                var pinned = await _setup.ReadWorkspaceAsync(origin, CancellationToken.None);
                settings = pinned;
                RegistrationText.Text = $"XL Apparals connected · {pinned.BusinessName ?? "approved workspace"}";
                SyncNowButton.Content = pinned.FleetPause is not null ? "Acknowledge pause"
                    : pinned.MasterProfile == "TALLY_XML_CUSTOMERS_V1" ? "Sync customers" : "Sync now";
                OptionalSalesButton.Visibility = pinned.InstalledOptionalSales ? Visibility.Visible : Visibility.Collapsed;
                _verifyExistingInvoice = _invoices.HasHeldInstalledInvoiceReceipt(pinned);
                OptionalSalesButton.Content = _verifyExistingInvoice ? "Verify existing invoice" : "Send approved Optional Sales";
                OptionalSalesButton.IsEnabled = !_syncRunning;
                DsnText.Text = "Checking the approved Tally company…";
                compatibility = _syncRunning ? null : await _sync.CheckProviderCompatibilityAsync(pinned);
                var verified = _syncRunning || compatibility is not null || TallySyncService.IsProviderHeld(pinned)
                    ? null : await _setup.ReconnectAsync(pinned, CancellationToken.None);
                DsnText.Text = verified is not null ? (pinned.InstalledOptionalSales ? "Tally available" : "Tally available · Read-only")
                    : pinned.TallyCompanyIdentifier is null ? "Confirm your Tally company in Setup."
                    : "Open the approved company in TallyPrime, then refresh.";
                SyncNowButton.IsEnabled = pinned.OperationalCompany
                    && (verified is not null || compatibility?.CanReadMasters == true || pinned.FleetPause is not null) && !_syncRunning;
                SyncReadinessText.Text = !pinned.OperationalCompany
                    ? "Open Tally Integration to review the active company."
                    : SyncNowButton.IsEnabled || _syncRunning ? string.Empty : DsnText.Text;
                CompanyText.Text = verified?.Name ?? pinned.RegisteredCompanyName ?? CompanyText.Text;
                if (compatibility is not null)
                {
                    DsnText.Text = compatibility.Message;
                    SyncReadinessText.Text = compatibility.Message;
                    OptionalSalesButton.IsEnabled = false;
                }
            }
#if STOCKFLOW_ACTUAL_MASTER_BUILD
            else
            {
                SyncNowButton.IsEnabled = false;
                RegistrationText.Text = "Open Setup to connect this device to XL Apparals.";
                SyncReadinessText.Text = RegistrationText.Text;
                DsnText.Text = "Confirm your company in Setup to verify Tally.";
                EvidenceText.Text = "Customers and ledgers · Awaiting approval\nStock and tax · Held\nFinancial synchronization · Held";
            }
#endif
#if !STOCKFLOW_ACTUAL_MASTER_BUILD
            else if (!_syncRunning)
            {
#if STOCKFLOW_TEST_BUILD
                SyncNowButton.IsEnabled = false;
                SyncReadinessText.Text = "Provider synchronization is unavailable in this manual test build.";
#else
                SyncNowButton.IsEnabled = true;
                SyncReadinessText.Text = string.Empty;
#endif
            }
#endif

            var logs = await _settings.GetLogsAsync(3);
            ActivityText.Text = logs.Count == 0 ? "No sync activity logged on this device yet." : string.Empty;
            RecentActivity.ItemsSource = logs.Select(log => new
            {
                Action = $"{log.Action} {(log.Success ? "completed" : "failed")}",
                Timestamp = log.Timestamp.ToLocalTime(),
                log.Success,
                log.Message,
            }).ToArray();
            var sync = await _sync.ReadSyncOverviewAsync(settings);
            if (sync.Evidence.Length > 0) EvidenceText.Text = string.Join(Environment.NewLine, sync.Evidence);
            if (sync.LedgerCount is { } ledgers) LedgerCountText.Text = ledgers.ToString("N0");
            if (sync.LastSync is { } stamp)
            {
                LastSyncText.Text = $"{stamp.ToLocalTime():dd MMM yyyy, h:mm tt}";
                if (logs.Count == 0)
                {
                    ActivityText.Text = string.Empty;
                    RecentActivity.ItemsSource = new[]
                    {
                        new { Action = "Master sync completed", Timestamp = stamp.LocalDateTime, Success = true, Message = "Publication verified by XL Apparals." }
                    };
                }
                if (!_syncRunning && ProgressStageText.Text == "Waiting for a sync")
                {
                    ProgressStageText.Text = "Last master sync completed";
                    SyncProgressBar.Value = 100;
                }
            }

            if (!_syncRunning && !settings.PreparationOnly)
            {
                var lastSync = logs.FirstOrDefault(log => log.Action == "Sync");
                if (settings.FleetPause is not null)
                    SetState("Paused");
                else if (sync.RequestState is "RUNNING" or "QUEUED")
                    SetState(sync.RequestState == "RUNNING" ? "Syncing" : "Queued");
                else if (sync.InitialFinancialPending)
                    SetState("Financial import pending");
                else if (_publicationConfirmed)
                    SetState("Completed");
                else if (sync.LastSync is not null && string.IsNullOrWhiteSpace(SyncReadinessText.Text))
                    SetState("Completed");
                else if (lastSync is null || !string.IsNullOrWhiteSpace(SyncReadinessText.Text))
                    SetState(string.IsNullOrEmpty(settings.AuthToken) ? "Setup needed" : "Ready");
                else
                    SetState(lastSync.Success ? "Completed" : "Failed");
                if (compatibility is not null && settings.FleetPause is null)
                    SetState(compatibility.State);
                if (TallySyncService.IsProviderHeld(settings))
                {
                    SetState("Provider busy or unverified");
                    DsnText.Text = XmlTallyDataSource.ProviderHeldMessage;
                    SyncReadinessText.Text = DsnText.Text;
                    SyncNowButton.IsEnabled = false;
                }
            }
        }
        catch (HttpRequestException ex)
        {
            RegistrationText.Text = ex.StatusCode is null ? "XL Apparals is unavailable. Check connectivity and refresh."
                : "XL Apparals could not verify this device. Ask your administrator to check its access.";
            SyncReadinessText.Text = RegistrationText.Text;
            SetState("Action required");
            SyncNowButton.IsEnabled = false;
        }
        catch (Exception ex)
        {
            _logger.Error("Dashboard refresh failed", ex);
            SyncNowButton.IsEnabled = false;
            SetState("Action required");
            SyncReadinessText.Text = "Could not check sync readiness. Check Tally, the backend connection and connector settings, then refresh status.";
        }
        finally { _refreshing = false; }
    }

    private static string? FirstNonEmpty(params string?[] values)
        => values.FirstOrDefault(value => !string.IsNullOrWhiteSpace(value))?.Trim();
}

