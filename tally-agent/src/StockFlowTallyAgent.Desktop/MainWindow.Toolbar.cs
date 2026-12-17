using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Threading;
using StockFlowTallyAgent.Core.Models;
using StockFlowTallyAgent.Infrastructure.Data;
using StockFlowTallyAgent.Infrastructure.Http;
using StockFlowTallyAgent.Infrastructure.Sync;

namespace StockFlowTallyAgent.Desktop;

public partial class MainWindow
{
    private bool _signedOut;
    private bool _connected;
    private bool _transitioning;
    private string? _administrator;
    private string? _business;
    internal bool IsBusy => IsSyncInProgress || _transitioning;
    private bool _refreshingNotifications;
    private sealed record ToolbarDestination(string Name, Action Open)
    {
        public override string ToString() => Name;
    }

    private void InitializeToolbar()
    {
        var notifications = new DispatcherTimer { Interval = TimeSpan.FromSeconds(8) };
        notifications.Tick += async (_, _) => await RefreshNotificationsAsync();
        Loaded += (_, _) => notifications.Start();
        Closed += (_, _) => notifications.Stop();
        StateChanged += (_, _) =>
        {
            var maximized = WindowState == WindowState.Maximized;
            MaximizeIcon.Text = maximized ? "\uE923" : "\uE922";
            MaximizeButton.ToolTip = maximized ? "Restore" : "Maximize";
            AutomationProperties.SetName(MaximizeButton, (string)MaximizeButton.ToolTip);
        };
        PreviewKeyDown += (_, e) =>
        {
            if (e.Key != Key.K || Keyboard.Modifiers != ModifierKeys.Control || _transitioning) return;
            e.Handled = true;
            ToolbarSearch.Focus();
            ToolbarSearch.SelectAll();
        };
        _settingsView.EnrollmentChanged += InitializeSession;
        _settingsView.BackendChangeRequested += ChangeBackendAsync;
        _settingsView.HistoryRequested += () => Navigate(_history, BtnHistory);
    }

    internal void InitializeSession(ConnectionSettings settings)
    {
        var wasSignedOut = _signedOut;
        _signedOut = settings.SignedOut;
        _connected = !string.IsNullOrWhiteSpace(settings.AuthToken) || !string.IsNullOrWhiteSpace(settings.ApiKey)
            || settings.FleetInstallation is not null;
        _administrator = settings.AdministratorEmail;
        _business = settings.BusinessName;
        SidebarLogout.IsEnabled = _connected;
        BtnDashboard.IsEnabled = BtnHistory.IsEnabled = !_signedOut;
        NotificationsButton.IsEnabled = _connected;
        if (_signedOut || string.IsNullOrEmpty(settings.TallyCompanyIdentifier))
            Navigate(_settingsView, BtnSettings);
        if (wasSignedOut && !_signedOut) StartPolling();
        _ = RefreshNotificationsAsync();
    }

    private ToolbarDestination[] SearchDestinations() =>
    [
        ..(_signedOut ? Array.Empty<ToolbarDestination>() : new ToolbarDestination[]
        {
            new("Dashboard", () => Navigate(_dash, BtnDashboard)),
            new("Synchronization and history", () => Navigate(_history, BtnHistory)),
            new("Schedule sync", () => { Navigate(_settingsView, BtnSettings); _settingsView.FocusSyncPreferences(); })
        }),
        new(_connected ? "Company setup" : "Administrator sign-in", () => Navigate(_settingsView, BtnSettings)),
        new("Settings · Backend connection and diagnostics", OpenAdvancedSettings),
        new("Help and connector version", () => Navigate(_about, BtnAbout))
    ];

    private void Search_Focused(object sender, KeyboardFocusChangedEventArgs e) => ShowSearchResults();

    private void Search_Changed(object sender, TextChangedEventArgs e)
    {
        if (SearchPopup is null) return;
        SearchHint.Visibility = ToolbarSearch.Text.Length == 0 ? Visibility.Visible : Visibility.Collapsed;
        if (ToolbarSearch.IsKeyboardFocused) ShowSearchResults();
    }

    private void ShowSearchResults()
    {
        if (_transitioning) return;
        var query = ToolbarSearch.Text.Trim();
        var matches = SearchDestinations().Where(item => item.Name.Contains(query, StringComparison.OrdinalIgnoreCase)).ToArray();
        SearchResults.ItemsSource = matches;
        if (matches.Length == 0) SearchResults.ItemsSource = new[] { "No matching connector pages" };
        SearchResults.SelectedIndex = 0;
        SearchPopup.IsOpen = true;
    }

    private void Search_KeyDown(object sender, System.Windows.Input.KeyEventArgs e)
    {
        if (e.Key == Key.Escape)
        {
            SearchPopup.IsOpen = false;
            e.Handled = true;
        }
        else if (e.Key == Key.Enter)
        {
            OpenSearchResult(SearchResults.SelectedItem);
            e.Handled = true;
        }
        else if (sender == ToolbarSearch && e.Key is Key.Down or Key.Up)
        {
            if (!SearchPopup.IsOpen) ShowSearchResults();
            var offset = e.Key == Key.Down ? 1 : -1;
            SearchResults.SelectedIndex = Math.Clamp(SearchResults.SelectedIndex + offset, 0, SearchResults.Items.Count - 1);
            e.Handled = true;
        }
    }

    private void SearchResults_Click(object sender, MouseButtonEventArgs e)
    {
        if (ItemsControl.ContainerFromElement(SearchResults, e.OriginalSource as DependencyObject) is ListBoxItem item)
            OpenSearchResult(item.Content);
    }

    private void OpenSearchResult(object? selection)
    {
        if (selection is not ToolbarDestination item) return;
        SearchPopup.IsOpen = false;
        Keyboard.ClearFocus();
        ToolbarSearch.Clear();
        item.Open();
    }

    private void ToolbarSettings_Click(object sender, RoutedEventArgs e) => OpenAdvancedSettings();

    private void OpenAdvancedSettings()
    {
        if (_transitioning) return;
        Navigate(_settingsView, BtnSettings);
        _settingsView.FocusAdvancedSettings();
    }

    private async Task RefreshNotificationsAsync()
    {
        if (_refreshingNotifications || !_connected || _transitioning || _settings is not SqliteSettingsRepository journal) return;
        _refreshingNotifications = true;
        try
        {
            var unread = await journal.UnreadNotificationCountAsync();
            DisplayUnread(_connected && !_transitioning ? unread : 0);
        }
        catch (Exception error) { _logger.Info($"Notifications unavailable ({error.GetType().Name})."); }
        finally { _refreshingNotifications = false; }
    }

    private void DisplayUnread(int unread)
    {
        UnreadCount.Text = unread > 99 ? "99+" : unread.ToString();
        UnreadBadge.Visibility = unread > 0 ? Visibility.Visible : Visibility.Collapsed;
        AutomationProperties.SetName(NotificationsButton, unread == 0 ? "Notifications" : $"Notifications, {unread} unread");
    }

    private async void Notifications_Click(object sender, RoutedEventArgs e)
    {
        if (_transitioning || !_connected || _settings is not SqliteSettingsRepository journal) return;
        var menu = OpenMenu(NotificationsButton, "Recent activity");
        try
        {
            var seen = await journal.NotificationCursorAsync();
            var logs = await _settings.GetLogsAsync(SqliteSettingsRepository.MaxLogRows);
            if (!menu.IsOpen || !_connected || _transitioning) return;
            foreach (var log in logs.Take(6))
                AddMenuLabel(menu, $"{(log.Id > seen ? "• " : "")}{log.Action} · {(log.Success ? "Completed" : "Needs attention")} · {log.Timestamp.ToLocalTime():g}");
            if (logs.Count == 0) AddMenuLabel(menu, "No connector activity yet");
            else
            {
                await journal.NotificationCursorAsync(logs.Max(log => log.Id));
                await RefreshNotificationsAsync();
            }
            AddMenuAction(menu, "View connector logs", () => Navigate(_history, BtnHistory));
        }
        catch (Exception error)
        {
            _logger.Info($"Activity unavailable ({error.GetType().Name}).");
            AddMenuLabel(menu, "Connector activity is unavailable");
        }
    }

    private async void Account_Click(object sender, RoutedEventArgs e)
    {
        if (_transitioning) return;
        var menu = OpenMenu(AccountButton, "Connector account");
        AddMenuLabel(menu, _administrator ?? (_connected ? "Device enrollment" : "Signed out"));
        if (!_connected)
        {
            AddMenuAction(menu, "Go to sign-in", () => Navigate(_settingsView, BtnSettings));
            return;
        }
        var business = AddMenuLabel(menu, _business ?? "Checking connected business…");
        AddMenuAction(menu, "Log out", () => Logout_Click(this, new RoutedEventArgs()));
        if (_business is not null || App.BackendOrigin is not { } origin || _client is not TallyBackendClient backend) return;
        try
        {
            using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(5));
            var verified = await new ConnectorSetup(_settings, backend).ReadWorkspaceAsync(origin, timeout.Token);
            if (_connected && !_transitioning && menu.IsOpen)
                business.Header = _business = verified.BusinessName ?? "Business name unavailable";
        }
        catch { business.Header = "Business could not be verified"; }
    }

    private static ContextMenu OpenMenu(FrameworkElement anchor, string heading)
    {
        var menu = new ContextMenu { PlacementTarget = anchor, Placement = PlacementMode.Bottom };
        menu.Items.Add(new MenuItem { Header = heading, FontWeight = FontWeights.SemiBold, IsEnabled = false });
        menu.Items.Add(new Separator());
        anchor.ContextMenu = menu;
        menu.IsOpen = true;
        return menu;
    }

    private static MenuItem AddMenuLabel(ContextMenu menu, string label)
    {
        var item = new MenuItem { Header = label, IsEnabled = false };
        menu.Items.Add(item);
        return item;
    }

    private static void AddMenuAction(ContextMenu menu, string label, Action open)
    {
        var item = new MenuItem { Header = label };
        item.Click += (_, _) => open();
        menu.Items.Add(item);
    }

    private async void Logout_Click(object sender, RoutedEventArgs e)
    {
        if (_transitioning || !_connected || !ConfirmLogout()) return;
        await EndSessionAsync();
    }

    private bool ConfirmLogout()
    {
        var dialog = new Window
        {
            Owner = this, Title = "Log out", ResizeMode = ResizeMode.NoResize, ShowInTaskbar = false,
            WindowStartupLocation = WindowStartupLocation.CenterOwner, SizeToContent = SizeToContent.Height,
            Width = 410, Background = (Brush)FindResource("Page"), FontFamily = FontFamily,
            FontSize = FontSize, Foreground = Foreground
        };
        var content = new StackPanel { Margin = new Thickness(22) };
        content.Children.Add(new TextBlock
        {
            Text = "Log out of XL Apparels Tally Connector? Automatic synchronization will stop until you sign in again.",
            TextWrapping = TextWrapping.Wrap
        });
        var actions = new StackPanel
        {
            Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right,
            Margin = new Thickness(0, 20, 0, 0)
        };
        var cancel = new Button { Content = "Cancel", IsCancel = true, IsDefault = true, Margin = new Thickness(0, 0, 8, 0) };
        var logout = new Button { Content = "Log out", Style = (Style)FindResource("PrimaryButton") };
        logout.Click += (_, _) => dialog.DialogResult = true;
        actions.Children.Add(cancel);
        actions.Children.Add(logout);
        content.Children.Add(actions);
        dialog.Content = content;
        return dialog.ShowDialog() == true;
    }

    private async Task<bool> ChangeBackendAsync(string origin)
    {
        if (_transitioning || !await EndSessionAsync()) return false;
        ((App)Application.Current).RestartAtBackend(origin);
        return true;
    }

    private async Task<bool> EndSessionAsync()
    {
        if (_settings is not SqliteSettingsRepository journal || _transitioning) return false;
        _transitioning = true;
        WorkspaceLayout.IsEnabled = false;
        SearchPopup.IsOpen = false;
        TransitionNotice.Visibility = Visibility.Visible;
        var wasPolling = _requestTimer.IsEnabled;
        _requestTimer.Stop();
        try
        {
            while (IsSyncInProgress) await Task.Delay(150);
            await journal.SignOutAsync();
            _pollSchedules.Clear();
            _history.ClearSession();
            DisplayUnread(0);
            AccountButton.ContextMenu = NotificationsButton.ContextMenu = null;
            InitializeSession(await journal.GetAsync());
            _settingsView.ClearSessionAndShowSignIn();
            return true;
        }
        catch (Exception error)
        {
            _logger.Info($"Connector could not log out ({error.GetType().Name}).");
            MessageBox.Show(this, "The connector could not safely end this session. Try again when current work is finished.",
                "Log out", MessageBoxButton.OK, MessageBoxImage.Information);
            return false;
        }
        finally
        {
            _transitioning = false;
            WorkspaceLayout.IsEnabled = true;
            TransitionNotice.Visibility = Visibility.Collapsed;
            if (!_signedOut && wasPolling) StartPolling();
        }
    }

    private void Minimize_Click(object sender, RoutedEventArgs e) => SystemCommands.MinimizeWindow(this);
    private void Maximize_Click(object sender, RoutedEventArgs e)
    {
        if (WindowState == WindowState.Maximized) SystemCommands.RestoreWindow(this);
        else SystemCommands.MaximizeWindow(this);
    }
    private void Close_Click(object sender, RoutedEventArgs e) => SystemCommands.CloseWindow(this);
}
