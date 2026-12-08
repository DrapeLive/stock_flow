using System.Windows;
using System.Windows.Controls;
using StockFlowTallyAgent.Core.Interfaces;

namespace StockFlowTallyAgent.Desktop.Views;

public partial class HistoryView : UserControl
{
    private readonly ISettingsRepository _settings;
    private readonly IFileLogger _logger;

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
            LogsGrid.ItemsSource = await _settings.GetLogsAsync(200);
            StatusText.Text = string.Empty;
        }
        catch (Exception ex)
        {
            _logger.Error("Loading sync history failed", ex);
            StatusText.Text = $"Could not load history: {ex.GetType().Name}";
        }
    }
}
