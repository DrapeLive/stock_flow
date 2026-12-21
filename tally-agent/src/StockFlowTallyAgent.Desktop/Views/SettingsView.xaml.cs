using System.IO;
using System.Net.Http;
using System.Globalization;
using System.Security.Cryptography;
using System.Windows;
using System.Windows.Controls;
using Microsoft.Data.Sqlite;
using StockFlowTallyAgent.Core.Interfaces;
using StockFlowTallyAgent.Core.Models;
using StockFlowTallyAgent.Desktop.Services;
using StockFlowTallyAgent.Infrastructure.Http;
using StockFlowTallyAgent.Infrastructure.Sync;

namespace StockFlowTallyAgent.Desktop.Views;

public partial class SettingsView : UserControl
{
    private readonly ISettingsRepository _settings;
    private readonly ITallyDataSource _tally;
    private readonly IFileLogger _logger;
    private readonly TallyBackendClient _backend;
    private readonly TallySyncService _sync;
    private readonly ConnectorSetup _setup;
    private bool _setupBusy;
    private bool _selectingCompanyForReenrollment;
    private ConnectionSettings? _verifiedWorkspace;
    private string? _heldDiscoveryEndpoint;
    private Guid? _pairedCompany;
    private ConnectionSettings? _preparation;
    private LocalTallyCompany? _additionalCompany;
    private bool _editingBackend;
    private bool _verifyingBackend;
    private string _savedBackend = "";
    internal bool IsSetupBusy => _setupBusy;
    internal event Action<ConnectionSettings>? EnrollmentChanged;
    internal event Func<string, Task<bool>>? BackendChangeRequested;
    internal event Action? HistoryRequested;

    public SettingsView(ISettingsRepository settings, ITallyDataSource tally, IFileLogger logger, HttpClient http,
        TallySyncService sync, ConnectorSetup setup)
    {
        InitializeComponent();
#if !STOCKFLOW_TEST_PUBLISHER_BUILD
        TrustedNetworkOption.IsEnabled = false;
        TrustedNetworkOption.Visibility = Visibility.Collapsed;
#endif
#if STOCKFLOW_TEST_BUILD
        TestRegistrationPanel.Visibility = Visibility.Visible;
        DsnBox.IsEnabled = ConnectionStringBox.IsEnabled = CompatibleDsnBox.IsEnabled = false;
        LedgerClaimsPausedBox.IsEnabled = false;
#if !STOCKFLOW_ACTUAL_MASTER_BUILD
        InvoiceClaimsPausedBox.IsEnabled = false;
#endif
#endif
        _settings = settings;
        _tally = tally;
        _logger = logger;
        _sync = sync;
        _setup = setup;
        EditBackendButton.Visibility = App.CanChangeBackend ? Visibility.Visible : Visibility.Collapsed;
        DiagnosticsVersion.Text = $"Connector version {typeof(App).Assembly.GetName().Version?.ToString(3)}";
        _backend = new TallyBackendClient(http, Microsoft.Extensions.Logging.Abstractions.NullLogger<TallyBackendClient>.Instance);
        Loaded += async (_, _) =>
        {
            ReadStartupPreference();
            RunInBackgroundBox.IsChecked = ((App)Application.Current).RunInBackground;
            await LoadAsync();
            await Task.WhenAll(WithSetupAsync(() => DiscoverAsync(scanUnpaired: false)),
                VerifyNetworkSecurityAsync(loadSelection: true));
        };
    }

    internal Func<bool>? CanChangeNetworkSecurity { get; set; }
    private bool _networkAction;

    private void NetworkSecurityMode_Changed(object sender, SelectionChangedEventArgs e)
    {
        if (TrustedNetworkPanel is not null)
            TrustedNetworkPanel.Visibility = NetworkSecurityMode.SelectedIndex == 1 ? Visibility.Visible : Visibility.Collapsed;
    }

    private void NetworkDevice_Changed(object sender, SelectionChangedEventArgs e)
    {
        if (NetworkDeviceName is null || NetworkDevices.SelectedItem is not TallyNetworkSecurity.TrustedDevice device) return;
        NetworkDeviceName.Text = device.Name;
        NetworkDeviceAddress.Text = device.Address;
        NetworkPermissionDuration.SelectedIndex = 0;
    }

    private void AddTrustedDevice_Click(object sender, RoutedEventArgs e) => EditTrustedDevice(update: false);
    private void UpdateTrustedDevice_Click(object sender, RoutedEventArgs e) => EditTrustedDevice(update: true);

    private void RemoveTrustedDevice_Click(object sender, RoutedEventArgs e)
    {
        if (NetworkDevices.SelectedItem is not TallyNetworkSecurity.TrustedDevice device) return;
        NetworkDevices.Items.Remove(device);
        NetworkDeviceName.Clear();
        NetworkDeviceAddress.Clear();
        NetworkSecurityStatus.Text = "Device removal is staged. Select Apply Changes to update the firewall.";
    }

    private void EditTrustedDevice(bool update)
    {
        var selected = update ? NetworkDevices.SelectedItem as TallyNetworkSecurity.TrustedDevice : null;
        if (update && selected is null) return;
        var name = NetworkDeviceName.Text.Trim();
        var literal = NetworkDeviceAddress.Text.Trim();
        if (name.Length == 0 || name.Any(char.IsControl) || literal.Contains('%') ||
            !System.Net.IPAddress.TryParse(literal, out var address) || address.IsIPv4MappedToIPv6 ||
            (address.AddressFamily == System.Net.Sockets.AddressFamily.InterNetwork && address.ToString() != literal))
        {
            NetworkSecurityStatus.Text = "Enter a device name and one numeric IPv4 or IPv6 host address.";
            return;
        }
        var normalized = address.ToString();
        if (NetworkDevices.Items.OfType<TallyNetworkSecurity.TrustedDevice>().Any(device =>
                device.Address == normalized && !ReferenceEquals(device, selected)) ||
            selected is null && NetworkDevices.Items.Count >= 16)
        {
            NetworkSecurityStatus.Text = "Use a unique address. Up to 16 trusted devices are supported.";
            return;
        }
        var now = DateTimeOffset.UtcNow;
        var expiry = NetworkPermissionDuration.SelectedIndex switch
        {
            0 => selected?.ExpiresAt,
            2 => now.AddMinutes(15),
            3 => now.AddHours(1),
            4 => now.AddDays(1),
            5 => now.AddDays(7),
            _ => null,
        };
        var device = new TallyNetworkSecurity.TrustedDevice(name, normalized, expiry);
        if (selected is not null) NetworkDevices.Items[NetworkDevices.SelectedIndex] = device;
        else NetworkDevices.Items.Add(device);
        NetworkDevices.SelectedItem = device;
        NetworkSecurityStatus.Text = "Device change is staged. Select Apply Changes to update the firewall.";
    }

    private async void VerifyNetworkSecurity_Click(object sender, RoutedEventArgs e) =>
        await VerifyNetworkSecurityAsync();

    private async void ApplyNetworkSecurity_Click(object sender, RoutedEventArgs e) =>
        await ChangeNetworkSecurityAsync("Apply");

    private async void RestoreNetworkSecurity_Click(object sender, RoutedEventArgs e) =>
        await ChangeNetworkSecurityAsync("Restore");

    private async Task VerifyNetworkSecurityAsync(bool loadSelection = false)
    {
        if (TallyNetworkSecurity.Endpoint(await _settings.GetAsync()) is not { } endpoint)
        {
            NetworkSecurityStatus.Text = "Select a local Tally connection to verify its Windows firewall.";
            return;
        }
        var result = await TallyNetworkSecurity.VerifyAsync(endpoint.Port, force: !loadSelection);
        var localConnection = await TallyNetworkSecurity.ProbeLocalAsync(endpoint);
        NetworkSecurityStatus.Text = $"{result.Status} · TCP {result.Port} · Local TCP {(localConnection ? "available" : "unavailable")}";
        NetworkSecurityDetails.Text = $"Current mode: {(result.Configured ? result.Mode : "Existing Windows policy")}\n"
            + $"IPv4: {result.IPv4Status}\nIPv6: {result.IPv6Status}\n"
            + $"Observed remote TCP sessions: {result.RemoteSessions}\n"
            + $"Checked: {result.VerifiedAt.ToLocalTime():g}\n{result.Detail}\n"
            + "Ask your network administrator to verify router forwarding, proxies, tunnels and devices outside this PC.";
        if (result.Audit is { Length: > 0 })
            NetworkSecurityDetails.Text += "\nRecent changes\n" + string.Join("\n", result.Audit.Reverse()
                .Select(entry => $"{entry.At.ToLocalTime():g} · {entry.Action}"));
        if (loadSelection && result.Configured)
        {
            NetworkSecurityMode.SelectedIndex = result.Mode switch
            {
                "Trusted" when TrustedNetworkOption.IsEnabled => 1,
                "Administrator" => 2,
                _ => 0,
            };
            NetworkDevices.Items.Clear();
            foreach (var device in result.Devices ?? []) NetworkDevices.Items.Add(device);
            NetworkTrustedAddresses.Text = NetworkDevices.Items.Count == 0 ? result.Trusted : "";
        }
    }

    private async Task ChangeNetworkSecurityAsync(string operation)
    {
        if (_networkAction || TallyNetworkSecurity.Endpoint(await _settings.GetAsync()) is not { } endpoint) return;
        var mode = (NetworkSecurityMode.SelectedItem as ComboBoxItem)?.Tag as string ?? "Local";
        var trusted = mode == "Trusted" ? NetworkTrustedAddresses.Text.Trim() : "";
        var devices = NetworkDevices.Items.OfType<TallyNetworkSecurity.TrustedDevice>().ToArray();
        if (operation == "Apply" && mode == "Trusted" && trusted.Length != 0 && devices.Length != 0)
        {
            NetworkSecurityStatus.Text = "Choose named devices or trusted address ranges for this port.";
            return;
        }
        if (operation == "Apply" && mode == "Trusted" && trusted.Length == 0 && devices.Length == 0) mode = "Local";
        var action = operation == "Restore" ? "Restore the previous StockFlow firewall settings"
            : mode == "Local" ? "Apply local-only protection" : $"Apply {NetworkSecurityMode.Text}";
        var impact = operation == "Apply" && mode == "Local"
            ? "Other computers using Tally on this port will lose access. Local access will remain available."
            : "Remote access may change. Check whether other computers or integrations depend on this port.";
        var observed = await TallyNetworkSecurity.VerifyAsync(endpoint.Port);
        if (observed.RemoteSessions > 0)
            impact += $" Windows observed {observed.RemoteSessions} remote TCP sessions on this port.";
        if (MessageBox.Show($"{action} for TCP {endpoint.Port}?\n\n{impact}", "Tally Network Security",
                MessageBoxButton.YesNo, MessageBoxImage.Warning, MessageBoxResult.No) != MessageBoxResult.Yes)
            return;
        if (CanChangeNetworkSecurity?.Invoke() == false)
        {
            NetworkSecurityStatus.Text = "Wait for the current connector operation to finish before changing firewall rules.";
            return;
        }
        _networkAction = true;
        try
        {
            var applied = await TallyNetworkSecurity.ChangeAsync(endpoint.Port, operation, mode, trusted, devices);
            await VerifyNetworkSecurityAsync(loadSelection: true);
            if (!applied) NetworkSecurityStatus.Text += " · Change did not complete. See Firewall details.";
        }
        catch (Exception error) when (error is ArgumentException or InvalidOperationException or System.ComponentModel.Win32Exception)
        {
            NetworkSecurityStatus.Text = error.Message;
        }
        finally { _networkAction = false; }
    }

    private async Task LoadAsync()
    {
        try
        {
            var settings = await _settings.GetAsync();
            SyncIntervalBox.Text = settings.AutoSyncIntervalMinutes.ToString(CultureInfo.InvariantCulture);
            UpdateAutoSyncAvailability(settings);
            AutoSyncBox.IsChecked = AutoSyncBox.IsEnabled && settings.AutoSyncEnabled;
            DsnBox.Text = settings.Dsn ?? string.Empty;
            ConnectionStringBox.Clear();
            TallyXmlUrlBox.Text = settings.TallyXmlUrl ?? string.Empty;
            CompanyNameBox.Text = settings.CompanyName ?? string.Empty;
            LedgerClaimsPausedBox.IsChecked = settings.LedgerClaimsPaused;
            InvoiceClaimsPausedBox.IsChecked = settings.InvoiceClaimsPaused;
            _savedBackend = App.BackendOrigin ?? settings.BackendUrl;
            if (!_editingBackend) ResetBackendEditor();
            UpdateDiagnosticsAvailability(settings);
            ApiKeyBox.Password = string.Empty;
#if STOCKFLOW_TEST_BUILD
            TestConnectorTokenBox.Clear();
            LedgerClaimsPausedBox.IsChecked = true;
#if !STOCKFLOW_ACTUAL_MASTER_BUILD
            InvoiceClaimsPausedBox.IsChecked = true;
#endif
#endif
            if (!string.IsNullOrWhiteSpace(settings.ApiKey))
            {
                KeyHintText.Visibility = Visibility.Visible;
            }
            else
            {
                KeyHintText.Visibility = Visibility.Collapsed;
            }
            BusinessText.Text = string.IsNullOrWhiteSpace(settings.BusinessName)
                ? "Not validated."
                : $"Connected to {settings.BusinessName}";
        }
        catch (Exception ex)
        {
            _logger.Error("Loading Tally settings failed", ex);
            StatusText.Text = $"Could not load settings: {ex.GetType().Name}";
        }
    }

    private void CopyDevice_Click(object sender, RoutedEventArgs e)
    {
        DeviceIdStatus.Visibility = Visibility.Visible;
        try
        {
            Clipboard.SetText(DeviceIdBox.Text);
            DeviceIdStatus.Text = "Device ID copied. Enter it in the mobile app.";
        }
        catch (System.Runtime.InteropServices.ExternalException)
        {
            DeviceIdStatus.Text = "Clipboard unavailable. Select the ID to copy it, or type it on your phone.";
        }
    }

    private void PasteCode_Click(object sender, RoutedEventArgs e)
    {
        try
        {
            var code = Clipboard.GetText().Trim();
            if (code.Length <= PairCodeBox.MaxLength && IsPairingCode(code))
            {
                PairCodeBox.Password = code;
                PairCodeBox.Focus();
                return;
            }
        }
        catch (System.Runtime.InteropServices.ExternalException)
        {
            ShowPairingFeedback("Clipboard unavailable. Paste or type the pairing code into the field.");
            return;
        }
        ShowPairingFeedback("Copy the pairing code created in the mobile app, then paste it here.");
    }

    private void PairCode_Changed(object sender, RoutedEventArgs e)
    {
        UpdatePairButton();
        PairingFeedback.Visibility = Visibility.Collapsed;
    }

    private void UpdatePairButton()
    {
        using var password = PairCodeBox.SecurePassword;
        PairButton.IsEnabled = !_setupBusy && password.Length > 0;
    }

    private void ShowPairingFeedback(string message)
    {
        PairingFeedback.Text = message;
        PairingFeedback.Visibility = Visibility.Visible;
    }

    private static bool IsPairingCode(string code) => code.StartsWith("sfp1.", StringComparison.Ordinal)
        || code.StartsWith("sfp2.", StringComparison.Ordinal);

    private async void AdminSignIn_Click(object sender, RoutedEventArgs e) => await WithSetupAsync(async () =>
    {
        if (App.BackendOrigin is not { } origin) return;
        var email = AdminEmailBox.Text.Trim();
        var password = AdminPasswordBox.Password;
        if (string.IsNullOrWhiteSpace(email) || password.Length == 0)
        {
            ShowPairingFeedback("Enter your administrator email and password.");
            return;
        }
        AdminPasswordBox.Clear();
        ShowPairingFeedback("Signing in to XL Apparals…");
        var wasSignedOut = (await _settings.GetAsync()).SignedOut;
        ConnectionSettings paired;
        try
        {
            paired = _additionalCompany is { } selected
                ? await _setup.AddCompanyAsync(origin, email, password, selected, CancellationToken.None)
                : await _setup.SignInAsync(origin, email, password, CancellationToken.None,
                    CompaniesBox.SelectedItem as LocalTallyCompany);
        }
        catch (ConnectorEnrollmentException ex) when (ex.Stage == ConnectorSetup.ReenrollmentSelectionRequired)
        {
            _selectingCompanyForReenrollment = true;
            ShowSignedOut();
            ShowPairingFeedback(ex.Message);
            return;
        }
        _selectingCompanyForReenrollment = false;
        AdminEmailBox.Clear();
        await CompletePairingAsync(paired, resume: wasSignedOut && !paired.PreparationOnly
            && paired.TallyCompanyIdentifier is not null);
    }, pairing: true);

    private async void Pair_Click(object sender, RoutedEventArgs e) => await WithSetupAsync(async () =>
    {
        var code = PairCodeBox.Password.Trim();
        if (!IsPairingCode(code))
        {
            ShowPairingFeedback("Enter the pairing code created in the mobile app.");
            return;
        }
        if (App.BackendOrigin is not { } origin) return;
        ShowPairingFeedback("Connecting to XL Apparals…");
        try
        {
            var paired = await _setup.PairAsync(origin, code, CancellationToken.None, CompaniesBox.SelectedItem as LocalTallyCompany);
            await CompletePairingAsync(paired);
        }
        catch (HttpRequestException ex)
        {
            ShowPairingFeedback(ex.StatusCode switch
            {
                null => "XL Apparals is unavailable. Check the connection and try again.",
                System.Net.HttpStatusCode.Forbidden => "The code was declined. Create a fresh code in the mobile app using this device ID.",
                System.Net.HttpStatusCode.TooManyRequests => "Too many attempts. Wait a minute and try again.",
                _ => "XL Apparals could not connect this device. Ask your administrator to check pairing access."
            });
        }
    }, pairing: true);

    private async Task CompletePairingAsync(ConnectionSettings paired, bool resume = false)
    {
        PairCodeBox.Clear();
        PairingForm.Visibility = Visibility.Collapsed;
        AccountStatus.Text = $"Device connected to {paired.BusinessName ?? "XL Apparals"}.";
        AccountStatus.Tag = paired.PreparationOnly ? null : "Connected";
        if (resume)
        {
            CompanySelectionCard.Visibility = StartupSyncCard.Visibility = Visibility.Visible;
            AccountStep.Visibility = Visibility.Visible;
            AccountHeading.Text = "Connect to XL Apparals";
            ConfiguredCompanyText.Text = $"Current connector setup: {paired.CompanyName}";
            CompanyStatus.Text = "The saved company is connected. Refresh the list to check which companies are open in Tally.";
            UpdateAutoSyncAvailability(paired);
            AutoSyncBox.IsChecked = AutoSyncBox.IsEnabled && paired.AutoSyncEnabled;
        }
        else await DiscoverAsync();
        UpdateDiagnosticsAvailability(paired);
        EnrollmentChanged?.Invoke(paired);
    }

    private async void FindTally_Click(object sender, RoutedEventArgs e) => await WithSetupAsync(() => DiscoverAsync());

    internal void FocusSyncPreferences() => Dispatcher.BeginInvoke(() =>
    {
        SyncIntervalBox.BringIntoView();
        SyncIntervalBox.Focus();
    }, System.Windows.Threading.DispatcherPriority.Loaded);

    internal void FocusAdvancedSettings() => Dispatcher.BeginInvoke(() =>
    {
        AdvancedSettings.IsExpanded = true;
        AdvancedSettings.BringIntoView();
        AdvancedSettings.Focus();
    }, System.Windows.Threading.DispatcherPriority.Loaded);

    private void UpdateDiagnosticsAvailability(ConnectionSettings settings)
    {
        ConnectorLogsButton.IsEnabled = !settings.SignedOut;
        TallyConnectionButton.IsEnabled = !settings.SignedOut;
        SupportSettings.IsEnabled = !settings.SignedOut;
    }

    private void EditBackend_Click(object sender, RoutedEventArgs e)
    {
        _editingBackend = true;
        SetBackendButtons();
        BackendStatus.Text = "Saving a different backend ends this session. Sign in and enroll on the new backend. If you use the protected financial verifier, drain the current fleet first and change the verifier binding through its Windows administrator setup after enrollment.";
        BackendUrlBox.Focus();
        BackendUrlBox.SelectAll();
    }

    private void CancelBackend_Click(object sender, RoutedEventArgs e) => ResetBackendEditor();

    private void ResetBackendEditor()
    {
        _editingBackend = false;
        BackendUrlBox.Text = _savedBackend;
        BackendStatus.Text = !App.CanChangeBackend ? "This test build uses its configured backend."
            : _savedBackend.Length == 0 ? "Enter your StockFlow HTTPS backend to connect this device."
            : "Use Test connection to check the configured backend.";
        SetBackendButtons();
    }

    private void BackendUrl_Changed(object sender, TextChangedEventArgs e)
    {
        if (_editingBackend) BackendStatus.Text = "Test the edited URL before connecting.";
    }

    private void SetBackendButtons()
    {
        BackendUrlBox.IsReadOnly = !_editingBackend || _verifyingBackend;
        EditBackendButton.IsEnabled = !_editingBackend && !_verifyingBackend;
        TestBackendButton.IsEnabled = !_verifyingBackend;
        SaveBackendButton.Visibility = CancelBackendButton.Visibility = _editingBackend ? Visibility.Visible : Visibility.Collapsed;
        SaveBackendButton.IsEnabled = CancelBackendButton.IsEnabled = !_verifyingBackend;
    }

    private async void TestBackend_Click(object sender, RoutedEventArgs e) => await VerifyEditedBackendAsync(save: false);

    private async void SaveBackend_Click(object sender, RoutedEventArgs e) => await VerifyEditedBackendAsync(save: true);

    private async Task VerifyEditedBackendAsync(bool save)
    {
        if (_verifyingBackend || save && (!_editingBackend || !App.CanChangeBackend)) return;
        var origin = App.CanChangeBackend ? ConnectorBackendOrigin.HttpsOrigin(BackendUrlBox.Text) : App.BackendOrigin;
        if (origin is null)
        {
            BackendStatus.Text = "Enter an HTTPS backend URL with no path, query or credentials.";
            return;
        }

        _verifyingBackend = true;
        SetBackendButtons();
        BackendStatus.Text = "Checking the backend certificate and connector endpoints…";
        try
        {
            await App.VerifyBackendAsync(origin);
            BackendStatus.Text = "Backend connection verified.";
            if (!save) return;
            if (origin == App.BackendOrigin)
            {
                ResetBackendEditor();
                BackendStatus.Text = "Current backend connection verified.";
                return;
            }
            if (BackendChangeRequested is { } change)
            {
                BackendStatus.Text = "Waiting for current connector work to finish before switching backends…";
                if (!await change(origin)) BackendStatus.Text = "The backend change is waiting for the connector to finish its current operation.";
            }
        }
        catch (Exception error)
        {
            BackendStatus.Text = error switch
            {
                HttpRequestException { HttpRequestError: HttpRequestError.SecureConnectionError }
                    => "The server’s HTTPS certificate could not be verified. The current backend is unchanged.",
                OperationCanceledException => "The backend took too long to respond. Try Test connection again.",
                HttpRequestException => "The backend could not be reached. Check your internet connection and the backend URL.",
                System.Text.Json.JsonException => "The backend returned invalid connector setup information.",
                InvalidOperationException => "The backend could not be verified or opened. Check its connector setup.",
                _ => "The backend change could not be saved. Check the connector profile and retry."
            };
            _logger.Info($"Backend verification or change stopped ({error.GetType().Name}).");
        }
        finally
        {
            _verifyingBackend = false;
            SetBackendButtons();
        }
    }

    private void DiagnosticsLogs_Click(object sender, RoutedEventArgs e) => HistoryRequested?.Invoke();

    private async void ConnectionDiagnostics_Click(object sender, RoutedEventArgs e)
    {
        await WithSetupAsync(async () =>
        {
            var saved = await _settings.GetAsync();
            var endpoint = App.BackendOrigin ?? "Not configured";
            var lastCheck = saved.LastTestedAt is { } tested ? tested.ToLocalTime().ToString("g") : "No recorded check";
            ConnectionDiagnosticsStatus.Text = $"Backend {endpoint}\nLast Tally connection check · {lastCheck}";
            if (App.BackendOrigin is not { } origin || saved.SignedOut || string.IsNullOrWhiteSpace(saved.AuthToken))
                return;
            try
            {
                using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(5));
                await _setup.ReadWorkspaceAsync(origin, timeout.Token);
                ConnectionDiagnosticsStatus.Text += "\nDevice enrollment verified.";
            }
            catch
            {
                ConnectionDiagnosticsStatus.Text += "\nDevice enrollment could not be verified. Check sign-in and network access.";
            }
        });
    }

    internal void ClearSessionAndShowSignIn()
    {
        _selectingCompanyForReenrollment = false;
        _verifiedWorkspace = _preparation = null;
        _pairedCompany = null;
        _additionalCompany = null;
        _heldDiscoveryEndpoint = null;
        CompaniesBox.ItemsSource = null;
        CompatibleDsnBox.ItemsSource = null;
        AdminEmailBox.Clear();
        AdminPasswordBox.Clear();
        PairCodeBox.Clear();
        ApiKeyBox.Clear();
        TestConnectorTokenBox.Clear();
        FleetInvitationBox.Clear();
        ConnectionStringBox.Clear();
        DsnBox.Clear();
        TallyXmlUrlBox.Clear();
        CompanyNameBox.Clear();
        DiscoveryDiagnostics.Text = StatusText.Text = ConnectionDiagnosticsStatus.Text = "";
        BusinessText.Text = "Signed out.";
        PairingFeedback.Visibility = Visibility.Collapsed;
        AdvancedSettings.IsExpanded = false;
        UpdateDiagnosticsAvailability(new ConnectionSettings { SignedOut = true });
        ShowSignedOut();
        Dispatcher.BeginInvoke(() =>
        {
            SetupScroll.ScrollToTop();
            if (PairingForm.IsVisible)
            {
                AdminEmailBox.Focus();
                AccountSetupCard.BringIntoView();
            }
        }, System.Windows.Threading.DispatcherPriority.Loaded);
    }

    private void ShowSignedOut()
    {
        AccountStatus.Tag = null;
        CompanySelectionCard.Visibility = _selectingCompanyForReenrollment ? Visibility.Visible : Visibility.Collapsed;
        StartupSyncCard.Visibility = Visibility.Collapsed;
        AccountStep.Visibility = Visibility.Collapsed;
        AccountHeading.Text = "Administrator sign-in";
        AdminSignInButton.Content = "Sign in";
        ConfiguredCompanyText.Text = "Sign in to reconnect the saved company.";
        AccountStatus.Text = _selectingCompanyForReenrollment ? "The saved device enrollment was declined."
            : "Signed out. Sign in as an administrator to resume synchronization.";
        CompanyStatus.Text = _selectingCompanyForReenrollment
            ? "Open the saved company in TallyPrime, then refresh the list."
            : "Sign in to access the saved company.";
        PairingForm.Visibility = App.BackendOrigin is null ? Visibility.Collapsed : Visibility.Visible;
        ManualPairing.Visibility = ManagedInvoicePauseBox.Visibility = ResumeDiscoveryButton.Visibility = Visibility.Collapsed;
        _preparation = _verifiedWorkspace = null;
        _pairedCompany = null;
        AutoSyncBox.IsChecked = false;
        AutoSyncBox.IsEnabled = false;
        UpdateCompanySelection();
    }

    private async Task DiscoverAsync(bool scanUnpaired = true)
    {
        var previouslySelected = CompaniesBox.SelectedItem as LocalTallyCompany;
        _verifiedWorkspace = null;
        ManagedInvoicePauseBox.Visibility = Visibility.Collapsed;
        _additionalCompany = null;
        ManualPairing.Visibility = Visibility.Visible;
        _heldDiscoveryEndpoint = null;
        ResumeDiscoveryButton.Visibility = Visibility.Collapsed;
        CompaniesBox.ItemsSource = null;
        var current = await _settings.GetAsync();
        if (current.SignedOut)
        {
            ShowSignedOut();
            if (_selectingCompanyForReenrollment && scanUnpaired)
                await ScanCompaniesAsync(current, previouslySelected);
            return;
        }
        CompanySelectionCard.Visibility = StartupSyncCard.Visibility = Visibility.Visible;
        AccountStep.Visibility = Visibility.Visible;
        AccountHeading.Text = "Connect to XL Apparals";
        AdminSignInButton.Content = "Sign in and connect company";
        AccountStatus.Tag = null;
        _preparation = current.PreparationOnly ? current : null;
        _pairedCompany = Guid.TryParse(current.PairedCompanyIdentifier, out var paired) ? paired : null;
        var fresh = string.IsNullOrWhiteSpace(current.AuthToken) && string.IsNullOrWhiteSpace(current.ApiKey)
            && string.IsNullOrWhiteSpace(current.TallyCompanyIdentifier) && current.FleetInstallation is null;
        var canPair = fresh && App.BackendOrigin is not null;
        PairingForm.Visibility = canPair ? Visibility.Visible : Visibility.Collapsed;
        if (canPair)
        {
            AccountStatus.Text = "This device is ready to connect.";
            if (DeviceIdBox.Text.Length == 0)
                DeviceIdBox.Text = _setup.DeviceId.ToString("D");
        }
        else if (current.PreparationOnly && current.FleetInstallation is null)
            AccountStatus.Text = $"Device enrolled for {current.CompanyName}. The connector is checking readiness for the initial import.";
        else if (string.IsNullOrEmpty(current.AuthToken))
            AccountStatus.Text = fresh
                ? "Set your XL Apparals backend in Advanced settings before signing in."
                : "This device has an existing configuration. Manage it in Advanced settings.";
        else if (App.BackendOrigin is { } origin)
        {
            try
            {
                current = await _setup.ReadWorkspaceAsync(origin, CancellationToken.None);
                _preparation = current.PreparationOnly ? current : null;
                _verifiedWorkspace = current.PreparationOnly ? null : current;
                if (!current.PreparationOnly && current.OperationalCompany && current.InstalledOptionalSales)
                {
                    ManagedInvoicePauseBox.IsChecked = current.InvoiceClaimsPaused;
                    ManagedInvoicePauseBox.Visibility = Visibility.Visible;
                }
                AccountStatus.Text = current.PreparationOnly
                    ? $"Device connected to {current.CompanyName} for its initial import."
                    : $"Device connected to {current.BusinessName ?? "XL Apparals"}.";
                if (!current.PreparationOnly) AccountStatus.Tag = "Connected";
            }
            catch (HttpRequestException ex) when (ex.StatusCode == System.Net.HttpStatusCode.Unauthorized
                && ConnectorSetup.CanReconnectUnconfirmedPairing(current, origin))
            {
                PairingForm.Visibility = Visibility.Visible;
                DeviceIdBox.Text = _setup.DeviceId.ToString("D");
                AccountStatus.Text = "The server rejected the saved pairing. Sign in as an administrator to reconnect this device.";
            }
            catch (Exception ex) when (ex is HttpRequestException or InvalidOperationException or System.IO.InvalidDataException)
            {
                AccountStatus.Text = ex is HttpRequestException { StatusCode: null } ? "XL Apparals is unavailable."
                    : "XL Apparals could not verify this installation. Ask your administrator to check access.";
            }
        }
        else
            AccountStatus.Text = "This device is configured. Manage its connection in Advanced settings.";
        ConfiguredCompanyText.Text = fresh
            ? "No company connected on this device."
            : $"Current connector setup: {current.CompanyName ?? "Company pending"}";
        if (fresh && !scanUnpaired)
        {
            CompanyStatus.Text = "Open your company in TallyPrime, then refresh the list.";
            return;
        }

        await ScanCompaniesAsync(current, previouslySelected);
    }

    private async Task ScanCompaniesAsync(ConnectionSettings current, LocalTallyCompany? previouslySelected)
    {
        CompanyStatus.Text = "Looking for open companies in TallyPrime…";
        Guid? company = Guid.TryParse(current.PairedCompanyIdentifier ?? current.TallyCompanyIdentifier, out var id) ? id : null;
        var result = await LocalTallyDiscovery.ScanAsync(current.TallyXmlUrl, company, current.CompanyName,
            includeOtherCompanies: true);
        CompatibleDsnBox.ItemsSource = result.Inventory.DataSources;
        ShowCompanies(result.Companies, previouslySelected);
        if (_verifiedWorkspace is not null && !result.Companies.Any(IsApproved)
            && LocalTallyDiscovery.FindHeldEndpoint(result.Inventory.Endpoints, current.TallyXmlUrl) is { } held)
        {
            _heldDiscoveryEndpoint = held;
            ResumeDiscoveryButton.Visibility = Visibility.Visible;
            CompanyStatus.Text = "Tally discovery is paused. Once reports open normally in TallyPrime, choose Resume company discovery.";
        }
        else if (result.Companies.Count == 0 && result.Inventory.Endpoints.Any(XmlTallyDataSource.IsProviderHeld))
            CompanyStatus.Text = "Tally discovery is paused. Check the paired workspace and that reports open normally in TallyPrime.";
        else if (result.HasAmbiguousCompany)
            CompanyStatus.Text = result.Companies.Count == 0 ? LocalTallyDiscovery.AmbiguousCompanyMessage
                : "Companies with a repeated name or company ID were omitted. Close the extra copy before connecting one of them.";
        else if (result.Companies.Count == 0)
            CompanyStatus.Text = "No open companies found. Open the company in TallyPrime, then refresh the list.";
        else if (_verifiedWorkspace is not null && !result.Companies.Any(IsApproved))
            CompanyStatus.Text = $"{current.CompanyName ?? "The current company"} is closed in TallyPrime. You can reopen it or choose a different company to set up.";
        else
            CompanyStatus.Text = $"{result.Companies.Count:N0} open. Choose a company to see its setup options.";
        DiscoveryDiagnostics.Text = $"{string.Join(", ", result.Inventory.Processes.DefaultIfEmpty("No running Tally process"))} · {result.Inventory.Installations.Length} installations\n"
            + $"Local listeners {string.Join(", ", result.Inventory.Endpoints.DefaultIfEmpty("none"))}\n"
            + $"Compatible ODBC drivers {string.Join(", ", result.Inventory.Drivers.DefaultIfEmpty("none"))}\n"
            + $"Compatible DSNs {string.Join(", ", result.Inventory.DataSources.DefaultIfEmpty("none"))}";
    }

    private async void AddCompany_Click(object sender, RoutedEventArgs e) => await WithSetupAsync(async () =>
    {
        if (App.BackendOrigin is not { } origin || CompaniesBox.SelectedItem is not LocalTallyCompany selected
            || IsApproved(selected))
            return;
        if (await _setup.HasSavedCompanyAsync(origin, selected, CancellationToken.None))
        {
            var saved = await _setup.UseSavedCompanyAsync(origin, selected, CancellationToken.None);
            await LoadAsync();
            await DiscoverAsync();
            EnrollmentChanged?.Invoke(saved);
            return;
        }
        _additionalCompany = selected;
        ManualPairing.Visibility = Visibility.Collapsed;
        PairingForm.Visibility = Visibility.Visible;
        AccountStatus.Text = $"Sign in as an administrator to connect {selected.Name}.";
        AdminSignInButton.Content = "Sign in and connect company";
        AccountStatus.Tag = null;
        ShowPairingFeedback("The connector prepares the company after sign-in. Activate it in Company Workspaces when it is ready.");
        AccountSetupCard.BringIntoView();
        AdminEmailBox.Focus();
    });

    private async void ResumeDiscovery_Click(object sender, RoutedEventArgs e) => await WithSetupAsync(async () =>
    {
        if (_heldDiscoveryEndpoint is not { } endpoint || App.BackendOrigin is not { } origin)
            return;
        if (MessageBox.Show(Window.GetWindow(this),
            "Has the earlier request finished? Continue only if reports open normally in TallyPrime.",
            "Resume company discovery", MessageBoxButton.OKCancel, MessageBoxImage.Question,
            MessageBoxResult.Cancel) != MessageBoxResult.OK)
            return;
        CompanyStatus.Text = "Checking the paired company in TallyPrime…";
        var company = await _setup.RecoverDiscoveryAsync(origin, endpoint, CancellationToken.None);
        _heldDiscoveryEndpoint = null;
        ResumeDiscoveryButton.Visibility = Visibility.Collapsed;
        ShowCompanies([company]);
        CompanyStatus.Text = "The paired company is available. Refresh the list to see other open companies.";
    });

    private void ShowCompanies(IReadOnlyList<LocalTallyCompany> companies, LocalTallyCompany? previouslySelected = null)
    {
        var rows = companies.Select(company => _verifiedWorkspace is null || !IsApproved(company)
            ? company
            : company with { Label = $"{company.Label} · Approved for sync" }).ToArray();
        CompaniesBox.ItemsSource = rows;
        CompaniesBox.SelectedItem = rows.FirstOrDefault(row => previouslySelected is not null && row.Id == previouslySelected.Id
            && string.Equals(row.Name, previouslySelected.Name, StringComparison.OrdinalIgnoreCase)
            && row.Endpoint == previouslySelected.Endpoint)
            ?? rows.FirstOrDefault(row => IsPrepared(row) || IsApproved(row));
        UpdateCompanySelection();
    }

    private bool IsApproved(LocalTallyCompany company) =>
        _verifiedWorkspace is { } workspace && ConnectorSetup.IsApprovedSelection(workspace, company);

    private bool IsPrepared(LocalTallyCompany company) =>
        _preparation is { } preparation && ConnectorSetup.IsApprovedSelection(preparation, company);

    private void CompanySelection_Changed(object sender, SelectionChangedEventArgs e)
    {
        if (_additionalCompany is not null && !Equals(_additionalCompany, CompaniesBox.SelectedItem))
        {
            _additionalCompany = null;
            PairingForm.Visibility = Visibility.Collapsed;
            AdminPasswordBox.Clear();
            AccountStatus.Text = "Choose a company setup to continue.";
        }
        UpdateCompanySelection();
    }

    private void UpdateCompanySelection()
    {
        CompaniesBox.IsEnabled = !_setupBusy && CompaniesBox.HasItems;
        ConfirmButton.IsEnabled = false;
        ConfirmButton.Visibility = Visibility.Collapsed;
        AdditionalCompanyActions.Visibility = App.BackendOrigin is not null && _pairedCompany.HasValue
            && CompaniesBox.SelectedItem is LocalTallyCompany selected && !IsApproved(selected) && !IsPrepared(selected)
            ? Visibility.Visible : Visibility.Collapsed;
        AdditionalCompanyActions.IsEnabled = !_setupBusy;
        CompanyDirectoryButton.Visibility = CompaniesBox.SelectedItem is LocalTallyCompany prepared && IsPrepared(prepared)
            ? Visibility.Visible : Visibility.Collapsed;
        CompanyDirectoryButton.IsEnabled = !_setupBusy;
        if (CompaniesBox.SelectedItem is not LocalTallyCompany company)
        {
            SelectionStatus.Visibility = Visibility.Collapsed;
            return;
        }

        SelectionStatus.Visibility = Visibility.Visible;
        if (_preparation is { } preparation && IsPrepared(company))
            SelectionStatus.Text = _sync.PreparedCompanyFolderProblem(preparation)
                ?? (preparation.InitialCompanyDirectory is not null
                    ? "Connected for automatic preparation. The company folder is verified before each import."
                    : "Connected for automatic preparation. Select the data folder if this company was opened from a custom location.");
        else if (_pairedCompany.HasValue && company.Id != _pairedCompany)
            SelectionStatus.Text = "Selected for setup. The connector will use the saved setup or ask you to sign in.";
        else if (_verifiedWorkspace is null)
            SelectionStatus.Text = "Selected for setup. Sign in below to connect this company.";
        else if (ConnectorSetup.IsApprovedCompany(_verifiedWorkspace, company.Id) && !IsApproved(company))
            SelectionStatus.Text = ConnectorSetup.SourceReviewRequired;
        else if (!IsApproved(company))
            SelectionStatus.Text = $"This workspace is approved for {_verifiedWorkspace.CompanyName ?? "a different company"}. Select that company to sync.";
        else if (XmlTallyDataSource.IsProviderHeld(company.Endpoint))
            SelectionStatus.Text = XmlTallyDataSource.ProviderHeldMessage;
        else
        {
            var configured = Guid.TryParse(_verifiedWorkspace.TallyCompanyIdentifier, out var bound) && bound == company.Id;
            var endpoint = _verifiedWorkspace.TallyXmlUrl?.TrimEnd('/');
            var currentConnection = configured && endpoint == company.Endpoint.TrimEnd('/');
            SelectionStatus.Text = currentConnection
                ? "Connected. Change the active financial company in Company Workspaces in the app."
                : "This company is approved. Save this connection to use the newly found Tally listener.";
            ConfirmButton.IsEnabled = !_setupBusy && !currentConnection;
            ConfirmButton.Visibility = currentConnection ? Visibility.Collapsed : Visibility.Visible;
        }
    }

    private void CompatibleDsn_Changed(object sender, SelectionChangedEventArgs e)
    {
        if (CompatibleDsnBox.SelectedItem is string dsn) DsnBox.Text = dsn;
    }

    private async void VerifyManual_Click(object sender, RoutedEventArgs e) => await WithSetupAsync(async () =>
    {
        var company = await LocalTallyDiscovery.VerifySelectionAsync(TallyXmlUrlBox.Text.Trim(), CompanyNameBox.Text.Trim(), CancellationToken.None);
        ShowCompanies([company]);
        CompanyStatus.Text = "Tally returned the verified company identity.";
    });

    private async void CompanyDirectory_Click(object sender, RoutedEventArgs e) => await WithSetupAsync(async () =>
    {
        if (CompaniesBox.SelectedItem is not LocalTallyCompany company || !IsPrepared(company)) return;
        var settings = await _settings.GetAsync();
        var picker = new Microsoft.Win32.OpenFolderDialog { Title = "Select the numbered folder for the open Tally company" };
        if (picker.ShowDialog(Window.GetWindow(this)) != true) return;

        var directory = await LocalTallyDiscovery.VerifyInitialCompanyDirectoryAsync(company, picker.FolderName, CancellationToken.None);
        var current = await _settings.GetAsync();
        if (!current.PreparationOnly || !ConnectorSetup.IsApprovedSelection(current, company)
            || current.FleetInstallation != settings.FleetInstallation || current.BackendUrl != settings.BackendUrl)
            throw new InvalidOperationException("The selected enrollment changed. Choose the open company and try again.");
        current.InitialCompanyDirectory = directory;
        await _settings.SaveAsync(current);
        _preparation = current;
        CompanyStatus.Text = "Company folder verified and saved. The initial import resumes automatically when ready.";
    });

    private async void ConfirmCompany_Click(object sender, RoutedEventArgs e) => await WithSetupAsync(async () =>
    {
        if (CompaniesBox.SelectedItem is not LocalTallyCompany selected || App.BackendOrigin is not { } origin
            || _verifiedWorkspace is not { } workspace || !IsApproved(selected))
        {
            CompanyStatus.Text = "Pair this device and select a verified company first.";
            return;
        }
        if (XmlTallyDataSource.IsProviderHeld(selected.Endpoint))
        {
            CompanyStatus.Text = XmlTallyDataSource.ProviderHeldMessage;
            return;
        }
        await _setup.ConfirmAsync(origin, selected, CancellationToken.None);
        workspace.TallyCompanyIdentifier = selected.Id.ToString("D");
        workspace.CompanyName = CompanyNameBox.Text = selected.Name;
        workspace.TallyXmlUrl = TallyXmlUrlBox.Text = selected.Endpoint;
        UpdateAutoSyncAvailability(workspace);
        CompanyStatus.Text = "Selection saved on this device.";
    });

    private async Task WithSetupAsync(Func<Task> action, bool pairing = false)
    {
        if (_setupBusy) return;
        _setupBusy = true;
        PairingForm.IsEnabled = DiscoverButton.IsEnabled = CompaniesBox.IsEnabled = ConfirmButton.IsEnabled =
            ResumeDiscoveryButton.IsEnabled = false;
        try { await action(); }
        catch (Exception ex)
        {
            var cause = ex is ConnectorEnrollmentException { InnerException: { } inner } ? inner : ex;
            var stage = ex is ConnectorEnrollmentException enrollment ? enrollment.Stage : "Setup";
            var status = (cause as HttpRequestException)?.StatusCode;
            var sqlite = (cause as SqliteException)?.SqliteErrorCode;
            _logger.Info($"{stage} stopped ({cause.GetType().Name}; HTTP {(int?)status}; SQLite {sqlite}).");
            var message = cause switch
            {
                SqliteException { SqliteErrorCode: 13 } => "The drive holding the connector profile is full. Free some space and try again.",
                IOException when (cause.HResult & 0xffff) is 39 or 112
                    => "The drive holding the connector profile is full. Free some space and try again.",
                SqliteException { SqliteErrorCode: 5 or 6 } => "The connector database is busy. Close other connector windows and try again.",
                SqliteException or CryptographicException or UnauthorizedAccessException or IOException when ex is not ConnectorEnrollmentException
                    => "Windows could not access the connector's protected local settings. Check profile permissions and disk space, then try again.",
                InvalidOperationException when ex is not ConnectorEnrollmentException => ex.Message,
                HttpRequestException { HttpRequestError: HttpRequestError.SecureConnectionError } when ex is not ConnectorEnrollmentException
                    => "XL Apparals could not verify the server's HTTPS certificate. Check the connector build.",
                _ when ex is ConnectorEnrollmentException => ex.Message,
                _ => "Setup could not complete. Check Tally and XL Apparals, then try again."
            };
            ShowSetupError(message, pairing);
        }
        finally
        {
            _setupBusy = false;
            PairingForm.IsEnabled = DiscoverButton.IsEnabled = ResumeDiscoveryButton.IsEnabled = true;
            UpdatePairButton();
            UpdateCompanySelection();
        }
    }

    private void ShowSetupError(string message, bool pairing)
    {
        if (pairing && PairingForm.Visibility == Visibility.Visible)
            ShowPairingFeedback(message);
        else
            CompanyStatus.Text = message;
    }

    private void ReadStartupPreference()
    {
        try
        {
            StartWithWindowsBox.IsChecked = WindowsStartup.IsEnabled();
            StartWithWindowsBox.IsEnabled = true;
        }
        catch (Exception ex)
        {
            _logger.Info($"Windows startup registration unavailable ({ex.GetType().Name}).");
            StartWithWindowsBox.IsEnabled = false;
            StartupStatus.Text = "Windows startup settings could not be read.";
        }
    }

    private void StartWithWindows_Click(object sender, RoutedEventArgs e)
    {
        try
        {
            var enabled = StartWithWindowsBox.IsChecked == true;
            WindowsStartup.SetEnabled(enabled);
            StartupStatus.Text = enabled
                ? "This connector is registered for Windows sign-in."
                : "Windows sign-in startup is off for this build.";
        }
        catch (Exception ex)
        {
            _logger.Info($"Windows startup registration could not be changed ({ex.GetType().Name}).");
            ReadStartupPreference();
            StartupStatus.Text = "Windows could not change the startup registration.";
        }
    }

    private void RunInBackground_Click(object sender, RoutedEventArgs e)
    {
        var app = (App)Application.Current;
        try
        {
            app.SetRunInBackground(RunInBackgroundBox.IsChecked == true);
            BackgroundStatus.Text = app.RunInBackground
                ? "Background mode is on. Use the notification area icon to reopen or exit the connector."
                : "The connector opens a window when it starts.";
        }
        catch (Exception ex)
        {
            _logger.Info($"Background mode could not be changed ({ex.GetType().Name}).");
            RunInBackgroundBox.IsChecked = app.RunInBackground;
            BackgroundStatus.Text = "The background setting could not be saved.";
        }
    }

    private void UpdateAutoSyncAvailability(ConnectionSettings settings)
    {
#if STOCKFLOW_TEST_BUILD
        AutoSyncBox.IsEnabled = false;
        AutoSyncAvailability.Text = "This qualification build runs syncs manually. The interval preference is saved on this device.";
#else
        AutoSyncBox.IsEnabled = ConnectorSetup.HasConfirmedPairedCompany(settings);
        AutoSyncAvailability.Text = AutoSyncBox.IsEnabled
            ? "The interval controls how often this device checks for approved work. XL Apparals controls when a sync is due."
            : "Pair this device and confirm its Tally company to enable automatic checks.";
#endif
    }

    private async void SaveSyncPreferences_Click(object sender, RoutedEventArgs e) => await WithSetupAsync(async () =>
    {
        if (!int.TryParse(SyncIntervalBox.Text.Trim(), NumberStyles.None, CultureInfo.InvariantCulture, out var minutes)
            || minutes is < ConnectionSettings.MinimumAutoSyncIntervalMinutes or > ConnectionSettings.MaximumAutoSyncIntervalMinutes)
        {
            SyncPreferencesStatus.Text = $"Enter a whole number from {ConnectionSettings.MinimumAutoSyncIntervalMinutes} to {ConnectionSettings.MaximumAutoSyncIntervalMinutes} minutes.";
            return;
        }

        SaveSyncPreferencesButton.IsEnabled = false;
        try
        {
            var enabled = AutoSyncBox.IsEnabled && AutoSyncBox.IsChecked == true;
            await _settings.SaveAutoSyncPreferencesAsync(enabled, minutes);
            SyncPreferencesStatus.Text = enabled
                ? $"This device will check for approved syncs every {minutes:N0} minutes."
                : $"Interval saved at {minutes:N0} minutes.";
        }
        catch (Exception ex)
        {
            _logger.Info($"Sync preferences could not be saved ({ex.GetType().Name}).");
            SyncPreferencesStatus.Text = "The sync settings could not be saved.";
        }
        finally { SaveSyncPreferencesButton.IsEnabled = true; }
    });

    private async void Test_Click(object sender, RoutedEventArgs e)
    {
        await WithSetupAsync(TestTallyAsync);
    }

    private async Task TestTallyAsync()
    {
#if STOCKFLOW_ACTUAL_MASTER_BUILD
        try
        {
            StatusText.Text = await _sync.TestActualCompanyAsync();
        }
        catch (Exception ex)
        {
            StatusText.Text = $"Company qualification is held ({ex.GetType().Name}).";
        }
#else
        var saved = await _settings.GetAsync();
        if (saved.SignedOut) return;
        if (TallySyncService.IsProviderHeld(saved))
        {
            try
            {
                await _sync.RecoverXmlProviderAsync(saved);
                StatusText.Text = "Tally connection and company verified. Synchronization can resume.";
            }
            catch (Exception)
            {
                StatusText.Text = "Tally remains held. Verify the registered company and that reports navigate normally.";
            }
            return;
        }
        if (saved.PairedCompanyIdentifier is not null)
        {
            await DiscoverAsync(scanUnpaired: false);
            StatusText.Text = CompanyStatus.Text;
            return;
        }
        var target = CurrentTarget(saved);
        if (string.IsNullOrWhiteSpace(target))
        {
            StatusText.Text = "Enter a DSN or connection string first.";
            return;
        }

        try
        {
            var settings = await ReadFormAsync();
            await RequireLegacySettingsProbeAsync(settings);
            await _tally.TestConnectionAsync(target);
            settings.LastTestedAt = DateTime.UtcNow;
            await _settings.SaveAsync(settings);
            await _settings.AddLogAsync(new SyncLogEntry
            {
                Action = "Connection test",
                Success = true,
                Message = "Tally ODBC connection succeeded"
            });
            StatusText.Text = "Connection succeeded.";
        }
        catch (Exception ex)
        {
            _logger.Error("Tally connection test failed", ex);
            await _settings.AddLogAsync(new SyncLogEntry
            {
                Action = "Connection test",
                Success = false,
                Message = "Connection test failed."
            });
            StatusText.Text = $"Connection failed: {ex.GetType().Name}";
        }
#endif
    }

    private async void ValidateKey_Click(object sender, RoutedEventArgs e) => await WithSetupAsync(async () =>
    {
        try
        {
            var settings = await ReadFormAsync();
            await _settings.SaveAsync(settings);
            if (string.IsNullOrWhiteSpace(settings.ApiKey))
            {
                StatusText.Text = "Enter an API key first.";
                return;
            }
            var result = await _backend.GetContextAsync(settings);
            if (!result.Success)
            {
                StatusText.Text = "The backend could not validate the key.";
                return;
            }
            settings.BusinessName = result.BusinessName;
            await _settings.SaveAsync(settings);
            BusinessText.Text = string.IsNullOrWhiteSpace(result.BusinessName)
                ? "API key is valid."
                : $"Connected to {result.BusinessName}";
            KeyHintText.Visibility = Visibility.Visible;
            StatusText.Text = "API key validated.";
            EnrollmentChanged?.Invoke(settings);
        }
        catch (Exception ex)
        {
            _logger.Error("API key validation failed", ex);
            StatusText.Text = $"Key validation failed: {ex.GetType().Name}";
        }
    });

    private async void MapCompany_Click(object sender, RoutedEventArgs e) => await WithSetupAsync(async () =>
    {
        try
        {
            var target = CurrentTarget(await _settings.GetAsync());
            if (string.IsNullOrWhiteSpace(target))
            {
                StatusText.Text = "Configure and test a Tally connection first.";
                return;
            }
            var settings = await ReadFormAsync();
            await RequireLegacySettingsProbeAsync(settings);
            await _settings.SaveAsync(settings);
            if (string.IsNullOrWhiteSpace(settings.ApiKey))
            {
                StatusText.Text = "Enter and validate an API key first.";
                return;
            }
            await _tally.TestConnectionAsync(target);
            var company = await _tally.GetCompanyAsync(target);
            if (company == null || string.IsNullOrWhiteSpace(company.Name))
            {
                StatusText.Text = "Could not read Tally company name.";
                return;
            }
            var result = await _backend.MapCompanyAsync(settings, company.Name, company.Name);
            if (!result.Success)
            {
                StatusText.Text = "The backend could not verify the company mapping.";
                return;
            }
            settings.TallyCompanyIdentifier = !string.IsNullOrWhiteSpace(result.Identifier) ? result.Identifier : company.Name;
            settings.CompanyName = !string.IsNullOrWhiteSpace(result.CompanyName) ? result.CompanyName : company.Name;
            settings.BusinessName = result.BusinessName;
            await _settings.SaveAsync(settings);
            BusinessText.Text = string.IsNullOrWhiteSpace(settings.BusinessName)
                ? "Tally company mapped."
                : $"Connected to {settings.BusinessName}";
            StatusText.Text = $"Mapped Tally company '{settings.CompanyName}' to '{settings.BusinessName}'.";
            EnrollmentChanged?.Invoke(settings);
        }
        catch (Exception ex)
        {
            _logger.Error("Tally company mapping failed", ex);
            StatusText.Text = $"Mapping failed: {ex.GetType().Name}";
        }
    });

    private async void ManagedInvoicePause_Click(object sender, RoutedEventArgs e) => await WithSetupAsync(async () =>
    {
        var origin = App.BackendOrigin;
        var selected = _verifiedWorkspace;
        if (origin is null || selected is null) return;
        var pause = ManagedInvoicePauseBox.IsChecked == true;
        ManagedInvoicePauseBox.IsEnabled = false;
        try
        {
            var pinned = await _setup.ReadWorkspaceAsync(origin, CancellationToken.None);
            var saved = await _settings.GetAsync();
            if (!pinned.OperationalCompany || !pinned.InstalledOptionalSales
                || pinned.CommercialWorkspace != selected.CommercialWorkspace
                || pinned.PairedCompanyIdentifier != selected.PairedCompanyIdentifier
                || saved.FleetInstallation != pinned.FleetInstallation
                || saved.PairedCompanyIdentifier != pinned.PairedCompanyIdentifier)
                throw new InvalidOperationException("The enrolled workspace changed.");
            saved.InvoiceClaimsPaused = pause;
            await _settings.SaveAsync(saved);
            selected.InvoiceClaimsPaused = pause;
            ManagedInvoicePauseStatus.Text = pause ? "New invoice work is paused."
                : "This connector will process approved invoice jobs in the background.";
        }
        catch (Exception error)
        {
            _logger.Info($"Saving invoice preference failed ({error.GetType().Name}).");
            ManagedInvoicePauseBox.IsChecked = selected.InvoiceClaimsPaused;
            ManagedInvoicePauseStatus.Text = "Refresh the connected company and try again.";
        }
        finally { ManagedInvoicePauseBox.IsEnabled = true; }
    });

    private async void Save_Click(object sender, RoutedEventArgs e) => await WithSetupAsync(async () =>
    {
        try
        {
            var s = await ReadFormAsync();
            await _settings.SaveAsync(s);
            StatusText.Text = "Settings saved.";
            EnrollmentChanged?.Invoke(s);
        }
        catch (Exception ex)
        {
            _logger.Error("Saving Tally settings failed", ex);
            StatusText.Text = $"Could not save settings: {ex.GetType().Name}";
        }
    });

    private async Task<ConnectionSettings> ReadFormAsync()
    {
        var existing = await _settings.GetAsync();
        if (existing.SignedOut)
            throw new InvalidOperationException("Sign in as an administrator before changing connector settings.");
        var apiKey = ApiKeyBox.Password;
        if (existing.PairedCompanyIdentifier is not null)
            throw new InvalidOperationException("Use the managed setup and approved recovery for this installation.");
        var backendUrl = App.BackendOrigin ?? throw new InvalidOperationException("Set a verified backend first.");
#if STOCKFLOW_TEST_BUILD
        if (backendUrl.Length > 0 && backendUrl.TrimEnd('/') != App.BackendOrigin)
            throw new InvalidOperationException($"Use the local backend at {App.BackendOrigin}.");
#endif
        var settings = new ConnectionSettings
        {
            Dsn = NullIfEmpty(DsnBox.Text),
            ConnectionString = NullIfEmpty(ConnectionStringBox.Password) ?? existing.ConnectionString,
            TallyXmlUrl = NullIfEmpty(TallyXmlUrlBox.Text),
            CompanyName = NullIfEmpty(CompanyNameBox.Text),
            LastTestedAt = existing.LastTestedAt,
            BackendUrl = backendUrl,
            TallyCompanyIdentifier = existing.TallyCompanyIdentifier,
            AgentIdentifier = existing.AgentIdentifier,
            AuthToken = existing.AuthToken,
            FleetInstallation = existing.FleetInstallation,
            FleetSecret = existing.FleetSecret,
            ApiKey = string.IsNullOrWhiteSpace(apiKey) ? existing.ApiKey : apiKey.Trim(),
            BusinessName = existing.BusinessName,
            MachineName = Environment.MachineName,
            AppVersion = existing.AppVersion ?? "1.0.0",
            AutoSyncEnabled = existing.AutoSyncEnabled,
            LedgerClaimsPaused = LedgerClaimsPausedBox.IsChecked == true,
            InvoiceClaimsPaused = InvoiceClaimsPausedBox.IsChecked == true,
            AutoSyncIntervalMinutes = existing.AutoSyncIntervalMinutes,
            LastSyncAt = existing.LastSyncAt
        };
#if STOCKFLOW_TEST_BUILD
        settings.Dsn = settings.ConnectionString = null;
#if !STOCKFLOW_ACTUAL_MASTER_BUILD
        settings.TallyXmlUrl = null;
#endif
        settings.AuthToken = NullIfEmpty(TestConnectorTokenBox.Password) ?? existing.AuthToken;
        settings.LedgerClaimsPaused = true;
#if !STOCKFLOW_ACTUAL_MASTER_BUILD
        settings.InvoiceClaimsPaused = true;
#endif
        settings.AutoSyncEnabled = false;
#endif
        return settings;
    }

    private async void EnrollFleet_Click(object sender, RoutedEventArgs e) => await WithSetupAsync(async () =>
    {
        try
        {
            var settings = await ReadFormAsync();
            await new FleetWorker(_backend, _settings).EnrollAsync(settings, FleetInvitationBox.Password);
            StatusText.Text = "This installation is enrolled.";
            EnrollmentChanged?.Invoke(await _settings.GetAsync());
        }
        catch (Exception ex)
        {
            _logger.Error("Fleet enrollment failed", ex);
            StatusText.Text = "Enrollment failed. Check the workspace and request a current invitation.";
        }
        finally { FleetInvitationBox.Clear(); }
    });

    private async Task RequireLegacySettingsProbeAsync(ConnectionSettings settings)
    {
        if (settings.FleetInstallation is not null ||
            (!string.IsNullOrWhiteSpace(settings.BackendUrl) &&
            (!string.IsNullOrWhiteSpace(settings.AuthToken) || !string.IsNullOrWhiteSpace(settings.ApiKey)) &&
            (await _backend.PinWorkspaceAsync(settings)).ManagedFleet))
            throw new InvalidOperationException("Use the managed identity observation for this fleet.");
    }
    private string CurrentTarget(ConnectionSettings saved)
    {
#if STOCKFLOW_TEST_BUILD
        return string.Empty;
#else
        return FirstNonEmpty(DsnBox.Text, ConnectionStringBox.Password, saved.ConnectionString) ?? string.Empty;
#endif
    }

    private static string? FirstNonEmpty(params string?[] values)
        => values.FirstOrDefault(value => !string.IsNullOrWhiteSpace(value))?.Trim();

    private static string? NullIfEmpty(string? value)
        => string.IsNullOrWhiteSpace(value) ? null : value.Trim();
}
