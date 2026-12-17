using System.Windows;
using System.Windows.Controls;
using StockFlowTallyAgent.Core.Interfaces;

namespace StockFlowTallyAgent.Desktop.Views;

public partial class HistoryView : UserControl
{
    private readonly ISettingsRepository _settings;
    private readonly IFileLogger _logger;
    internal bool ShowLastSync { get; set; }
    internal void ClearSession() => LogsGrid.ItemsSource = null;

    public HistoryView(ISettingsRepository settings, IFileLogger logger)
    {
        InitializeComponent();
        _settings = settings;
        _logger = logger;
        Loaded += async (_, _) => await RefreshAsync();
    }

    private async void Refresh_Click(object sender, RoutedEventArgs e) => await RefreshAsync();

    private async Task RefreshAsync()
    {
        try
        {
            var logs = await _settings.GetLogsAsync(200);
            LogsGrid.ItemsSource = logs;
            if (ShowLastSync && logs.FirstOrDefault(log => log.Action == "Sync") is { } lastSync)
            {
                LogsGrid.SelectedItem = lastSync;
                LogsGrid.ScrollIntoView(lastSync);
            }
            StatusText.Text = string.Empty;
        }
        catch (Exception ex)
        {
            _logger.Error("Loading sync history failed", ex);
            StatusText.Text = $"Could not load history: {ex.GetType().Name}";
        }
        finally { ShowLastSync = false; }
    }
}
