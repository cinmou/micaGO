using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Navigation;
using MicaGo.App.Services;
using Windows.System;

namespace MicaGo.App.Views;

public sealed partial class HiddenItemsPage : Page
{
    private static LocalizationService L => AppServices.Current.Localization;
    private HiddenItemsSource _source = null!;
    private HiddenItem[] _items = [];
    private bool _selecting;
    private bool _active;
    private bool _busy;
    private int _loadVersion;
    private int _noticeVersion;
    private ScrollViewer? _scroll;

    public HiddenItemsPage()
    {
        InitializeComponent();
        var escape = new KeyboardAccelerator { Key = VirtualKey.Escape };
        escape.Invoked += (_, e) =>
        {
            if (!_selecting || _busy) return;
            SetSelecting(false);
            e.Handled = true;
        };
        KeyboardAccelerators.Add(escape);
        var selectAll = new KeyboardAccelerator { Key = VirtualKey.A, Modifiers = VirtualKeyModifiers.Control };
        selectAll.Invoked += (_, e) =>
        {
            if (!_selecting || _busy) return;
            Rows.SelectAll();
            e.Handled = true;
        };
        KeyboardAccelerators.Add(selectAll);
    }

    protected override void OnNavigatedTo(NavigationEventArgs e)
    {
        base.OnNavigatedTo(e);
        if (e.Parameter is not HiddenItemsSource source) return;
        _source = source;
        _active = true;
        source.Preferences.Changed += Changed;
        AppServices.Current.Connection.ConnectionChanged += Changed;
        ToolTipService.SetToolTip(BackButton, L["back"]);
        SelectLabel.Text = L["select"];
        CancelButton.Content = L["cancel"];
        ReloadButton.Content = L["retry"];
        RetryButton.Content = L["prefsRetry"];
        ServerButton.Content = L["prefsServer"];
        MineButton.Content = L["prefsMine"];
        EmptyIcon.Glyph = source.IsMessages ? "\uE8F2" : "\uE77B";
        UpdateCommands();
        _ = ReloadAsync();
    }

    protected override void OnNavigatedFrom(NavigationEventArgs e)
    {
        _active = false;
        _loadVersion++;
        _noticeVersion++;
        if (_source != null) _source.Preferences.Changed -= Changed;
        AppServices.Current.Connection.ConnectionChanged -= Changed;
        if (_scroll != null) _scroll.ViewChanged -= ScrollChanged;
        _scroll = null;
        base.OnNavigatedFrom(e);
    }

    private void Rows_Loaded(object sender, RoutedEventArgs e)
    {
        static ScrollViewer? FindScroll(DependencyObject parent)
        {
            if (parent is ScrollViewer scroll) return scroll;
            for (var i = 0; i < VisualTreeHelper.GetChildrenCount(parent); i++)
                if (FindScroll(VisualTreeHelper.GetChild(parent, i)) is { } found) return found;
            return null;
        }
        if (_scroll != null) return;
        _scroll = FindScroll(Rows);
        if (_scroll != null) _scroll.ViewChanged += ScrollChanged;
    }

    private void ScrollChanged(object? sender, ScrollViewerViewChangedEventArgs e) =>
        HeaderMaterial.Visibility = Visible(_scroll?.VerticalOffset > 0);

    private void Changed(object? sender, EventArgs e) => DispatcherQueue.TryEnqueue(() =>
    {
        if (!_active || _busy) return;
        if (ReferenceEquals(sender, _source.Preferences)) _ = ReloadAsync();
        else UpdateSync();
    });

    private static Visibility Visible(bool value) => value ? Visibility.Visible : Visibility.Collapsed;

    private async Task ReloadAsync()
    {
        var version = ++_loadVersion;
        LoadingRing.IsActive = _items.Length == 0;
        UpdateSync();
        try
        {
            var rows = await _source.Load();
            if (!_active || version != _loadVersion) return;
            if (rows.Length == 0 && _selecting) SetSelecting(false);
            var selected = SelectedIds().ToHashSet();
            for (int i = 0; i < rows.Length; i++)
            {
                rows[i].SetEdges(i == 0, i == rows.Length - 1);
                rows[i].SetSelecting(_selecting);
            }
            _items = rows;
            Rows.ItemsSource = rows;
            if (_selecting)
                foreach (var item in rows.Where(r => selected.Contains(r.Id))) Rows.SelectedItems.Add(item);

            CountText.Text = string.Format(L[_source.IsMessages ? "hiddenMessagesCount" : "hiddenContactsCount"], rows.Length);
            Rows.Visibility = Visible(rows.Length > 0);
            EmptyState.Visibility = Visible(rows.Length == 0);
            if (rows.Length == 0) HeaderMaterial.Visibility = Visibility.Collapsed;
            EmptyText.Text = L[_source.IsMessages ? "noHiddenMessages" : "noHiddenContacts"];
            ReloadButton.Visibility = Visibility.Collapsed;
            UpdateCommands();
        }
        catch
        {
            if (!_active || version != _loadVersion) return;
            if (_items.Length > 0) ShowFeedback("hiddenLoadError");
            else
            {
                Rows.Visibility = Visibility.Collapsed;
                EmptyState.Visibility = ReloadButton.Visibility = Visibility.Visible;
                EmptyText.Text = L["hiddenLoadError"];
            }
        }
        finally { if (version == _loadVersion) LoadingRing.IsActive = false; }
    }

    private void Rows_ContainerContentChanging(ListViewBase sender, ContainerContentChangingEventArgs args)
    {
        if (args.ItemContainer is ListViewItem container && args.Item is HiddenItem item)
        {
            container.CornerRadius = item.Corners;
            container.BorderThickness = item.Stroke;
        }
    }

    private void ApplyRealizedContainerEdges()
    {
        for (int i = 0; i < _items.Length; i++)
        {
            if (Rows.ContainerFromIndex(i) is ListViewItem container)
            {
                container.CornerRadius = _items[i].Corners;
                container.BorderThickness = _items[i].Stroke;
            }
        }
    }

    private void SetSelecting(bool active)
    {
        if (_selecting == active || (active && _items.Length == 0)) return;
        if (active && Feedback.Severity == InfoBarSeverity.Success) Feedback.IsOpen = false;
        _selecting = active;
        Rows.ItemContainerStyle = (Style)Resources[active ? "HiddenRowSelectingStyle" : "HiddenRowNormalStyle"];
        // WinUI owns selection. Mutating SelectedItems in None mode throws E_UNEXPECTED.
        Rows.SelectionMode = active ? ListViewSelectionMode.Multiple : ListViewSelectionMode.None;
        foreach (var item in _items) item.SetSelecting(active);
        ApplyRealizedContainerEdges();
        UpdateCommands();
    }

    private string[] SelectedIds() => _selecting
        ? Rows.SelectedItems.OfType<HiddenItem>().Select(item => item.Id).ToArray() : [];

    private void UpdateCommands()
    {
        var count = _selecting ? Rows.SelectedItems.Count : 0;
        TitleText.Text = _selecting ? string.Format(L["selectionTotal"], count)
            : L[_source.IsMessages ? "hiddenMessages" : "hiddenContacts"];
        SelectButton.Visibility = Visible(!_selecting && _items.Length > 0);
        SelectAllButton.Visibility = CancelButton.Visibility = SelectionBar.Visibility = Visible(_selecting);
        SelectAllButton.Content = L[count == _items.Length ? "clearSelected" : "selectAll"];
        RestoreSelected.IsEnabled = !_busy && count > 0;
        RestoreSelected.Content = $"{L["restoreSelected"]} ({count})";
        EndSpace.Height = _selecting ? 88 : 32;
        Rows.IsEnabled = SelectButton.IsEnabled = SelectAllButton.IsEnabled = CancelButton.IsEnabled = SyncNotice.IsEnabled = !_busy;
    }

    private void SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_active && _selecting) UpdateCommands();
    }

    private void Back_Click(object sender, RoutedEventArgs e) => _source.Back();
    private void Reload_Click(object sender, RoutedEventArgs e) => _ = ReloadAsync();
    private void Select_Click(object sender, RoutedEventArgs e) => SetSelecting(true);
    private void Cancel_Click(object sender, RoutedEventArgs e) => SetSelecting(false);
    private void SelectAll_Click(object sender, RoutedEventArgs e)
    {
        if (!_selecting || _busy) return;
        if (Rows.SelectedItems.Count == _items.Length) Rows.SelectedItems.Clear();
        else Rows.SelectAll();
    }

    private void UpdateSync()
    {
        var prefs = _source.Preferences;
        bool offline = !AppServices.Current.Connection.IsConnected;
        bool failed = prefs.ErrorKey == "prefsSyncFailed";
        bool retry = !prefs.HasConflicts && (prefs.Pending || failed || prefs.ErrorKey == "prefsOffline");
        SyncNotice.IsOpen = prefs.HasConflicts || prefs.LegacyCount > 0 || retry;
        SyncNotice.Visibility = Visible(SyncNotice.IsOpen);
        SyncNotice.Severity = prefs.HasConflicts || failed ? InfoBarSeverity.Warning : InfoBarSeverity.Informational;
        SyncNotice.Message = prefs.HasConflicts ? L[_source.IsMessages ? "hiddenMessageConflict" : "prefsConflict"]
            : !retry ? "" : offline ? L["hiddenOffline"] : failed ? L["prefsSyncFailed"] : L["hiddenPending"];
        ImportButton.Content = string.Format(L[_source.IsMessages ? "hiddenImport" : "prefsImport"], prefs.LegacyCount);
        ImportButton.Visibility = Visible(prefs.LegacyCount > 0);
        RetryButton.Visibility = Visible(retry);
        ServerButton.Visibility = MineButton.Visibility = Visible(prefs.HasConflicts);
    }

    private void Feedback_Closed(InfoBar sender, InfoBarClosedEventArgs args)
    {
        if (!sender.IsOpen) sender.Visibility = Visibility.Collapsed;
    }

    private async void ShowFeedback(string key, int? restored = null)
    {
        var version = ++_noticeVersion;
        Feedback.Message = restored.HasValue ? string.Format(L[key], restored.Value) : L[key];
        Feedback.Severity = restored.HasValue ? InfoBarSeverity.Success : InfoBarSeverity.Error;
        Feedback.Visibility = Visibility.Visible;
        Feedback.IsOpen = true;
        if (!restored.HasValue) return;
        await Task.Delay(2600);
        if (version == _noticeVersion) Feedback.IsOpen = false;
    }

    private async Task RunAsync(Func<Task<int>> operation, bool restoring)
    {
        if (_busy || !_active) return;
        _busy = true;
        _loadVersion++;
        Feedback.IsOpen = false;
        UpdateCommands();
        try
        {
            int restored;
            try { restored = await operation(); }
            catch
            {
                if (_active) ShowFeedback(restoring ? "hiddenRestoreError" : "prefsSyncFailed");
                return;
            }
            if (!_active || !restoring) return;
            if (restored == 0) { ShowFeedback("hiddenRestoreError"); return; }
            SetSelecting(false);
            if (!_source.Preferences.HasConflicts)
                ShowFeedback(_source.IsMessages ? "releasedMessages" : "releasedContacts", restored);
        }
        finally
        {
            _busy = false;
            if (_active)
            {
                UpdateCommands();
                await ReloadAsync();
            }
        }
    }

    private Task RestoreAsync(string[] ids) => ids.Length == 0 ? Task.CompletedTask
        : RunAsync(() => _source.Restore(ids), true);

    private Task SyncAsync(Func<Task> action) => RunAsync(async () => { await action(); return 0; }, false);

    private async void RestoreOne_Click(object sender, RoutedEventArgs e)
    {
        if (!_selecting && sender is Button { DataContext: HiddenItem item }) await RestoreAsync([item.Id]);
    }

    private async void RestoreSelected_Click(object sender, RoutedEventArgs e) => await RestoreAsync(SelectedIds());
    private async void Import_Click(object sender, RoutedEventArgs e) => await SyncAsync(() => _source.Preferences.ImportLegacyAsync());
    private async void Retry_Click(object sender, RoutedEventArgs e) => await SyncAsync(() => _source.Preferences.SyncAsync());
    private async void Server_Click(object sender, RoutedEventArgs e) => await SyncAsync(() => _source.Preferences.ResolveConflictsAsync(false));
    private async void Mine_Click(object sender, RoutedEventArgs e) => await SyncAsync(() => _source.Preferences.ResolveConflictsAsync(true));
}
