using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Navigation;
using MicaGo.App.Services;
using MicaGo.Core.Connection;
using MicaGo.Core.Models;

namespace MicaGo.App.Views;

public sealed partial class SettingsPage : Page
{
    private bool _loading = true;
    private bool _loadingTestContact;
    private bool _buildingRoutes;
    private ShellNavigationContext? _context;
    private ServerSyncSettings? _syncSettings;
    private DispatcherTimer? _vcfStatusTimer;
    private Microsoft.UI.Dispatching.DispatcherQueueTimer? _routeInfoTimer;

    public SettingsPage()
    {
        InitializeComponent();
        foreach (var toggle in AllSettingsToggles())
            toggle.Loaded += SettingsToggle_Loaded;
        Loaded += SettingsPage_Loaded;
        Unloaded += SettingsPage_Unloaded;
    }

    private static void SettingsToggle_Loaded(object sender, RoutedEventArgs e)
    {
        if (sender is ToggleSwitch toggle) ApplySettingsToggleLayout(toggle);
    }

    protected override void OnNavigatedTo(NavigationEventArgs e)
    {
        base.OnNavigatedTo(e);
        _context = e.Parameter as ShellNavigationContext;
        ApplySection(_context?.Section ?? SettingsSection.General);
    }

    private async void SettingsPage_Loaded(object sender, RoutedEventArgs e)
    {
        try
        {
            var services = AppServices.Current;
            var connection = services.Connection;
            ConnectionTitle.Text = connection.Profile?.ServerName ?? "micaGO server";
            ConnectionSubtitle.Text = services.Localization["route"];
            services.Connection.RoutesChanged -= Connection_RoutesChanged;
            services.Connection.RoutesChanged += Connection_RoutesChanged;
            BuildRouteRows();
            _ = ProbeRoutesQuietlyAsync();

            var settings = await services.Cache.GetAllSettingsAsync();
            NotificationToggle.IsOn = settings.GetValueOrDefault(SettingKeys.Notifications) != "false";
            NotificationPreviewToggle.IsOn = settings.GetValueOrDefault(SettingKeys.NotificationPreview) != "false";
            TrayToggle.IsOn = settings.GetValueOrDefault(SettingKeys.Tray) == "true";
            ConnectionStatusToggle.IsOn = settings.GetValueOrDefault(SettingKeys.ShowConnectionStatus) != "false";
            var theme = settings.GetValueOrDefault(SettingKeys.Theme) ?? "system";
            ThemePicker.SelectedIndex = theme == "light" ? 1 : theme == "dark" ? 2 : 0;
            var language = settings.GetValueOrDefault(SettingKeys.Language) ?? "system";
            LanguagePicker.SelectedIndex = language == "en" ? 1 : language == "zh-Hans" ? 2 : language == "zh-Hant" ? 3 : 0;

            await services.Appearance.InitializeAsync();
            BubbleColorModePicker.SelectedIndex = services.Appearance.BubbleFollowsSystem ? 0 : 1;
            BubbleColorPicker.Color = services.Appearance.BubbleColor;
            CustomBubbleColorPanel.Visibility = services.Appearance.BubbleFollowsSystem ? Visibility.Collapsed : Visibility.Visible;
            TwemojiFlagsToggle.IsOn = services.Appearance.TwemojiFlagsEnabled;

            var display = services.Appearance.DisplayOptions;
            HideUnsupportedToggle.IsOn = display.HideUnsupportedRows;
            MergeSystemToggle.IsOn = display.MergeConsecutiveSystem;
            MergeTapbacksToggle.IsOn = display.MergeTapbacks;
            EffectHintsToggle.IsOn = display.ShowEffectHints;
            BackgroundStretchPicker.SelectedIndex = (int)services.Appearance.ChatBackgroundStretch;
            UpdateBackgroundStatus();

            DeveloperModeToggle.IsOn = settings.GetValueOrDefault(SettingKeys.DeveloperMode) == "true";
            _context?.Host.SetDeveloperModeVisible(DeveloperModeToggle.IsOn);
            if (_context?.Host is { } diagHost)
            {
                diagHost.DiagnosticsChanged -= Host_DiagnosticsChanged;
                diagHost.DiagnosticsChanged += Host_DiagnosticsChanged;
            }
            RefreshRealtimeDiagnostics();

            AboutAutoUpdateToggle.IsOn = settings.GetValueOrDefault(SettingKeys.AutoCheckUpdates) != "false";
            AppUpdateService.StateChanged -= AppUpdateService_StateChanged;
            AppUpdateService.StateChanged += AppUpdateService_StateChanged;
            await AppUpdateService.EnsureLoadedAsync();
            await services.ServerContacts.InitializeStatusAsync();
            MacContactsSyncToggle.IsOn = await services.ServerContacts.IsEnabledAsync();

            await LoadSmsStateAsync();
            _loading = false;
            services.Notifications.Enabled = NotificationToggle.IsOn;
            services.Notifications.ShowMessageText = NotificationPreviewToggle.IsOn;
            ApplyText();
            ApplySection(_context?.Section ?? SettingsSection.General);
            await LoadTestContactStateAsync();
        }
        catch { }
    }

    private async Task LoadTestContactStateAsync()
    {
        TestContactToggle.IsEnabled = false;
        var api = AppServices.Current.Connection.Api;
        if (api is null) return;

        _loadingTestContact = true;
        try
        {
            TestContactToggle.IsOn = await api.GetTestContactEnabledAsync();
            TestContactHint.Text = AppServices.Current.Localization["testContactHint"];
            TestContactToggle.IsEnabled = true;
        }
        catch (Exception exception)
        {
            TestContactHint.Text = exception.Message;
        }
        finally
        {
            _loadingTestContact = false;
        }
    }

    private async Task LoadSmsStateAsync()
    {
        var api = AppServices.Current.Connection.Api;
        if (api is null)
        {
            SmsToggle.IsEnabled = false;
            return;
        }
        try
        {
            _syncSettings = await api.GetSyncSettingsAsync();
            SmsToggle.IsOn = _syncSettings.AllowSmsSend;
            SmsToggle.IsEnabled = true;
        }
        catch
        {
            SmsToggle.IsEnabled = false;
        }
    }

    private async void SmsToggle_Toggled(object sender, RoutedEventArgs e)
    {
        if (_loading || _syncSettings is null) return;
        var api = AppServices.Current.Connection.Api;
        if (api is null) return;
        SmsToggle.IsEnabled = false;
        try
        {
            _syncSettings = await api.SetSyncSettingsAsync(_syncSettings with { AllowSmsSend = SmsToggle.IsOn });
            if (_context is not null) await _context.Host.RefreshChatListAsync();
        }
        catch
        {
            _loading = true;
            SmsToggle.IsOn = _syncSettings.AllowSmsSend;
            _loading = false;
        }
        finally
        {
            SmsToggle.IsEnabled = true;
        }
    }

    private async void TestContactToggle_Toggled(object sender, RoutedEventArgs e)
    {
        if (_loading || _loadingTestContact) return;
        var api = AppServices.Current.Connection.Api;
        if (api is null) return;
        var enabled = TestContactToggle.IsOn;
        TestContactToggle.IsEnabled = false;
        try
        {
            await api.SetTestContactEnabledAsync(enabled);
        }
        catch (Exception exception)
        {
            _loadingTestContact = true;
            TestContactToggle.IsOn = !enabled;
            _loadingTestContact = false;
            TestContactHint.Text = exception.Message;
            return;
        }
        finally
        {
            TestContactToggle.IsEnabled = true;
        }

        TestContactHint.Text = AppServices.Current.Localization["testContactHint"];
        if (_context is not null)
        {
            try { await _context.Host.RefreshChatListAsync(); }
            catch (Exception exception) { TestContactHint.Text = exception.Message; }
        }
    }

    private void ApplySettings()
    {
        var s = AppServices.Current;
        s.Notifications.Enabled = NotificationToggle.IsOn;
        s.Notifications.ShowMessageText = NotificationPreviewToggle.IsOn;
        NotificationPreviewToggle.IsEnabled = NotificationToggle.IsOn;
        var lang = LanguagePicker.SelectedIndex switch
        {
            1 => "en",
            2 => "zh-Hans",
            3 => "zh-Hant",
            _ => "system",
        };
        s.Localization.SetLanguage(lang);
        s.Notifications.HiddenBodyText = s.Localization["newMessage"];
        if (App.MainWindow.Content is FrameworkElement root)
        {
            root.RequestedTheme = ThemePicker.SelectedIndex switch
            {
                1 => ElementTheme.Light,
                2 => ElementTheme.Dark,
                _ => ElementTheme.Default,
            };
        }
        ApplyText();
    }

    private void AboutOpenSourceLink_Click(object sender, RoutedEventArgs e)
    {
        if (_context?.Host is { } host) host.OpenThirdPartyNotices();
        else Frame?.Navigate(typeof(ThirdPartyNoticesPage));
    }

    private void ApplyText()
    {
        var l = AppServices.Current.Localization;
        GeneralPageTitle.Text = l["general"];
        ConnectionStatusLabel.Text = l["showConnectionStatus"];
        ConnectionStatusDescription.Text = l["showConnectionStatusDescription"];
        ConnectionHeader.Text = l["connection"];
        ConnectionSubtitle.Text = l["route"];
        UnpairLabel.Text = l["unpair"];
        UnpairDescription.Text = l["unpairDescription"];
        DisconnectButton.Content = l["unpairConfirm"];
        BuildRouteRows();
        BehaviorHeader.Text = l["appBehavior"];
        TrayLabel.Text = l["tray"];
        TrayDescription.Text = l["trayDescription"];
        LanguageLabel.Text = l["language"];
        SmsLabel.Text = l["allowSms"];

        AppearanceHeader.Text = l["appearance"];
        ThemeLabel.Text = l["theme"];
        LocalizePickers(l);
        EmojiHeader.Text = l["emoji"];
        TwemojiFlagsLabel.Text = l["twemojiFlags"];
        TwemojiFlagsDescription.Text = l["twemojiFlagsDescription"];
        MessageDisplayHeader.Text = l["messageDisplay"];
        HideUnsupportedLabel.Text = l["hideUnsupported"];
        HideUnsupportedDescription.Text = l["hideUnsupportedBody"];
        MergeSystemLabel.Text = l["mergeSystem"];
        MergeSystemDescription.Text = l["mergeSystemBody"];
        MergeTapbacksLabel.Text = l["mergeTapbacks"];
        MergeTapbacksDescription.Text = l["mergeTapbacksBody"];
        EffectHintsLabel.Text = l["effectHints"];
        EffectHintsDescription.Text = l["effectHintsBody"];
        ChatBackgroundLabel.Text = l["chatBackground"];
        ChooseBackgroundButton.Content = l["choose"];
        ClearBackgroundButton.Content = l["removeBackground"];
        BubbleColorLabel.Text = l["bubbleColor"];
        BubbleColorDescription.Text = l["bubbleColorDescription"];
        BubbleColorPickLabel.Text = l["presetColors"];
        BubbleColorButtonText.Text = l["moreColors"];
        BuildBubbleSwatches();

        NotificationsHeader.Text = l["notifications"];
        NotificationLabel.Text = l["notify"];
        NotificationDescription.Text = l["notificationDescription"];
        NotificationPreviewLabel.Text = l["notificationPreview"];
        NotificationPreviewDescription.Text = l["notificationPreviewDescription"];

        DataPageTitle.Text = l["data"];
        ContactsHeader.Text = l["contacts"];
        MacContactsSyncLabel.Text = l["macContactsSync"];
        UpdateMacContactsSyncStatus();
        ImportVcfLabel.Text = l["importVcf"];
        ImportVcfButton.Content = l["chooseVcf"];
        ClearVcfButton.Content = l["clearContacts"];
        HiddenMessagesLabel.Text = l["hiddenMessages"];
        HiddenContactsLabel.Text = l["hiddenContacts"];
        StorageHeader.Text = l["cache"];
        CacheLabel.Text = l["cacheLabel"];
        ClearCacheHint.Text = l["clearCache"];
        ClearCacheButton.Content = l["clearCacheButton"];

        DeveloperModeLabel.Text = l["developerMode"];
        TestingHeader.Text = l["developer"];
        TestContactLabel.Text = l["testContact"];
        TestContactHint.Text = l["testContactHint"];
        DiagnosticsHeader.Text = l["realtimeDiagnostics"];
        DebugSyncNowButton.Content = l["syncNow"];
        DebugReconnectButton.Content = l["reconnect"];
        DebugCopyLogButton.Content = l["copyLog"];
        DebugClearLogButton.Content = l["clearLog"];

        ApplyAboutText(l);
        ApplyToggleLabels(l);
        UpdateBackgroundStatus();
        UpdateHiddenContactsStatus();
        UpdateHiddenMessagesStatus();
    }

    private void ApplyAboutText(LocalizationService l)
    {
        AboutHeader.Text = l["about"];
        var version = typeof(SettingsPage).Assembly.GetName().Version;
        var versionNum = version is null ? "?" : version.Revision > 0
            ? $"{version.ToString(3)} ({version.Revision})" : version.ToString(3);
        AboutVersionText.Text = string.Format(l["version"], versionNum);
        AboutGitHubLabel.Text = l["viewOnGitHub"];
        AboutUpdateLabel.Text = l["checkUpdates"];
        AboutAutoUpdateLabel.Text = l["autoCheckUpdates"];
        AboutAutoUpdateDescription.Text = l["autoCheckUpdatesDescription"];
        ApplyCachedUpdateStatus(l);
        AboutOpenSourceLabel.Text = l["openSource"];
    }

    private ToggleSwitch[] AllSettingsToggles() =>
    [
        TrayToggle, ConnectionStatusToggle, SmsToggle, DeveloperModeToggle,
        TwemojiFlagsToggle, HideUnsupportedToggle, MergeSystemToggle, MergeTapbacksToggle, EffectHintsToggle,
        NotificationToggle, NotificationPreviewToggle,
        MacContactsSyncToggle, AboutAutoUpdateToggle, TestContactToggle,
    ];

    private void ApplyToggleLabels(LocalizationService l)
    {
        var on = l["toggleOn"];
        var off = l["toggleOff"];
        foreach (var toggle in AllSettingsToggles())
        {
            toggle.OnContent = on;
            toggle.OffContent = off;
        }
    }

    private void ApplyAllSettingsToggleLayouts()
    {
        foreach (var toggle in AllSettingsToggles())
            ApplySettingsToggleLayout(toggle);
    }

    // Place ToggleSwitch On/Off labels to the left of the switch knob so every
    // knob aligns flush-right with ComboBox and Button controls (Windows 11 Settings style).
    private static void ApplySettingsToggleLayout(ToggleSwitch toggle)
    {
        toggle.ApplyTemplate();
        if (FindVisualDescendant<Grid>(toggle, "SwitchAreaGrid")?.Parent is not Grid switchGrid) return;
        FrameworkElement? offContent = null, onContent = null, outerBorder = null, knobBounds = null, knob = null;
        foreach (var child in switchGrid.Children)
        {
            if (child is not FrameworkElement element) continue;
            switch (element.Name)
            {
                case "OffContentPresenter": offContent = element; break;
                case "OnContentPresenter": onContent = element; break;
                case "OuterBorder": outerBorder = element; break;
                case "SwitchKnobBounds": knobBounds = element; break;
                case "SwitchKnob": knob = element; break;
            }
        }
        if (offContent is null || onContent is null || outerBorder is null || knobBounds is null || knob is null) return;
        switchGrid.HorizontalAlignment = HorizontalAlignment.Right;
        Grid.SetColumn(offContent, 0);
        Grid.SetColumn(onContent, 0);
        Grid.SetColumn(outerBorder, 2);
        Grid.SetColumn(knobBounds, 2);
        Grid.SetColumn(knob, 2);
    }

    private static T? FindVisualDescendant<T>(DependencyObject root, string name) where T : FrameworkElement
    {
        var count = Microsoft.UI.Xaml.Media.VisualTreeHelper.GetChildrenCount(root);
        for (var i = 0; i < count; i++)
        {
            var child = Microsoft.UI.Xaml.Media.VisualTreeHelper.GetChild(root, i);
            if (child is T match && match.Name == name) return match;
            if (FindVisualDescendant<T>(child, name) is { } found) return found;
        }
        return null;
    }

    private async void NotificationToggle_Toggled(object sender, RoutedEventArgs e)
    {
        if (_loading) return;
        try
        {
            await AppServices.Current.Cache.SetSettingAsync(SettingKeys.Notifications, NotificationToggle.IsOn ? "true" : "false");
            ApplySettings();
        }
        catch { }
    }

    private async void NotificationPreviewToggle_Toggled(object sender, RoutedEventArgs e)
    {
        if (_loading) return;
        try
        {
            await AppServices.Current.Cache.SetSettingAsync(SettingKeys.NotificationPreview, NotificationPreviewToggle.IsOn ? "true" : "false");
            ApplySettings();
        }
        catch { }
    }

    private async void ConnectionStatusToggle_Toggled(object sender, RoutedEventArgs e)
    {
        if (_loading) return;
        try
        {
            await AppServices.Current.Cache.SetSettingAsync(SettingKeys.ShowConnectionStatus, ConnectionStatusToggle.IsOn ? "true" : "false");
            if (_context is not null) await _context.Host.RefreshConnectionStatusVisibilityAsync();
        }
        catch { }
    }

    private async void TrayToggle_Toggled(object sender, RoutedEventArgs e)
    {
        if (_loading) return;
        try { await App.SetTrayEnabledAsync(TrayToggle.IsOn); }
        catch { }
    }

    private async void ThemePicker_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_loading) return;
        try
        {
            var theme = ThemePicker.SelectedIndex switch { 1 => "light", 2 => "dark", _ => "system" };
            await AppServices.Current.Cache.SetSettingAsync(SettingKeys.Theme, theme);
            ApplySettings();
        }
        catch { }
    }

    private async void LanguagePicker_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_loading) return;
        try
        {
            var lang = LanguagePicker.SelectedIndex switch { 1 => "en", 2 => "zh-Hans", 3 => "zh-Hant", _ => "system" };
            await AppServices.Current.Cache.SetSettingAsync(SettingKeys.Language, lang);
            ApplySettings();
        }
        catch { }
    }

    private async void ChooseBackgroundButton_Click(object sender, RoutedEventArgs e)
    {
        try
        {
            var picker = new Windows.Storage.Pickers.FileOpenPicker();
            foreach (var extension in new[] { ".png", ".jpg", ".jpeg", ".bmp", ".gif" }) picker.FileTypeFilter.Add(extension);
            WinRT.Interop.InitializeWithWindow.Initialize(picker, WinRT.Interop.WindowNative.GetWindowHandle(App.MainWindow));
            var file = await picker.PickSingleFileAsync();
            if (file is null) return;
            await AppServices.Current.Appearance.SetChatBackgroundAsync(file.Path);
            UpdateBackgroundStatus();
            if (_context is not null) await _context.Host.RefreshAppearanceAsync();
        }
        catch { }
    }

    private async void ClearBackgroundButton_Click(object sender, RoutedEventArgs e)
    {
        try
        {
            await AppServices.Current.Appearance.ClearChatBackgroundAsync();
            UpdateBackgroundStatus();
            if (_context is not null) await _context.Host.RefreshAppearanceAsync();
        }
        catch { }
    }

    private void BubbleColorHeader_SizeChanged(object sender, SizeChangedEventArgs e)
    {
        var compact = e.NewSize.Width < 480;
        Grid.SetColumn(BubbleColorModePicker, compact ? 1 : 2);
        Grid.SetRow(BubbleColorModePicker, compact ? 1 : 0);
        Grid.SetColumnSpan(BubbleColorModePicker, compact ? 2 : 1);
        BubbleColorModePicker.HorizontalAlignment = compact ? HorizontalAlignment.Left : HorizontalAlignment.Stretch;
        BubbleColorModePicker.Margin = compact ? new Thickness(0, 8, 0, 0) : new Thickness(0);
    }

    private async void BubbleColorModePicker_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (BubbleColorModePicker.SelectedIndex < 0 || CustomBubbleColorPanel is null) return;
        var followsSystem = BubbleColorModePicker.SelectedIndex == 0;
        CustomBubbleColorPanel.Visibility = followsSystem ? Visibility.Collapsed : Visibility.Visible;
        if (_loading) return;
        try
        {
            await AppServices.Current.Appearance.SetBubbleFollowsSystemAsync(followsSystem);
            if (_context is not null) await _context.Host.RefreshAppearanceAsync();
        }
        catch { }
    }

    // W-UI8: the ring picker fires on every drag step, so it only previews; the
    // colour is saved once when the flyout closes (it used to rewrite the setting
    // and refresh every bubble per step).
    private void BubbleColorPicker_ColorChanged(ColorPicker sender, ColorChangedEventArgs args)
    {
        if (_loading) return;
        BubbleColorPreview.Background = new Microsoft.UI.Xaml.Media.SolidColorBrush(args.NewColor);
    }

    private async void BubbleColorFlyout_Closed(object sender, object e)
    {
        if (_loading || BubbleColorModePicker.SelectedIndex != 1) return;
        try
        {
            var color = BubbleColorPicker.Color;
            if (SameRgb(color, AppServices.Current.Appearance.BubbleColor))
            {
                UpdateBubbleColorSelection();
                return;
            }
            await ApplyBubbleColorAsync(color);
        }
        catch { }
    }

    private async Task ApplyBubbleColorAsync(Windows.UI.Color color)
    {
        await AppServices.Current.Appearance.SetBubbleColorAsync(color);
        UpdateBubbleColorSelection();
        if (_context is not null) await _context.Host.RefreshAppearanceAsync();
    }

    private static bool SameRgb(Windows.UI.Color a, Windows.UI.Color b) =>
        a.R == b.R && a.G == b.G && a.B == b.B;

    private void BuildBubbleSwatches()
    {
        var l = AppServices.Current.Localization;
        BubbleColorSwatches.Children.Clear();
        foreach (var (key, color) in AppearanceService.BubbleColorPresets)
        {
            // The color tile keeps its fill while the native button owns focus and hover.
            var dot = new Grid { Width = 30, Height = 30 };
            dot.Children.Add(new Microsoft.UI.Xaml.Shapes.Rectangle
            {
                RadiusX = 4,
                RadiusY = 4,
                Fill = new Microsoft.UI.Xaml.Media.SolidColorBrush(color),
            });
            dot.Children.Add(new FontIcon
            {
                Glyph = "\uE73E",
                FontSize = 14,
                HorizontalAlignment = HorizontalAlignment.Center,
                VerticalAlignment = VerticalAlignment.Center,
                Visibility = Visibility.Collapsed,
                Foreground = new Microsoft.UI.Xaml.Media.SolidColorBrush(
                    AppearanceService.ShouldUseDarkText(color) ? Microsoft.UI.Colors.Black : Microsoft.UI.Colors.White),
            });
            var swatch = new Button
            {
                Width = 36,
                Height = 36,
                Padding = new Thickness(0),
                CornerRadius = new CornerRadius(6),
                BorderThickness = new Thickness(0),
                Background = new Microsoft.UI.Xaml.Media.SolidColorBrush(Microsoft.UI.Colors.Transparent),
                Tag = color,
                Content = dot,
            };
            ToolTipService.SetToolTip(swatch, l["color." + key]);
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(swatch, l["color." + key]);
            swatch.Click += async (_, _) =>
            {
                if (_loading) return;
                try
                {
                    BubbleColorPicker.Color = color;
                    await ApplyBubbleColorAsync(color);
                }
                catch { }
            };
            BubbleColorSwatches.Children.Add(swatch);
        }
        UpdateBubbleColorSelection();
    }

    private void UpdateBubbleColorSelection()
    {
        var current = AppServices.Current.Appearance.BubbleColor;
        foreach (var child in BubbleColorSwatches.Children)
        {
            if (child is Button { Tag: Windows.UI.Color color, Content: Grid { Children: var parts } } && parts.Count > 1)
                parts[1].Visibility = SameRgb(color, current) ? Visibility.Visible : Visibility.Collapsed;
        }
        BubbleColorPreview.Background = new Microsoft.UI.Xaml.Media.SolidColorBrush(current);
    }

    private async void TwemojiFlagsToggle_Toggled(object sender, RoutedEventArgs e)
    {
        if (_loading) return;
        try
        {
            await AppServices.Current.Appearance.SetTwemojiFlagsEnabledAsync(TwemojiFlagsToggle.IsOn);
            if (_context is not null) await _context.Host.RefreshAppearanceAsync();
        }
        catch { }
    }

    private async void MessageDisplayToggle_Toggled(object sender, RoutedEventArgs e)
    {
        if (_loading) return;
        try
        {
            var current = AppServices.Current.Appearance.DisplayOptions;
            var next = current with
            {
                HideUnsupportedRows = HideUnsupportedToggle.IsOn,
                MergeConsecutiveSystem = MergeSystemToggle.IsOn,
                MergeTapbacks = MergeTapbacksToggle.IsOn,
                ShowEffectHints = EffectHintsToggle.IsOn,
            };
            await AppServices.Current.Appearance.SetDisplayOptionsAsync(next);
        }
        catch { }
    }

    private void Host_DiagnosticsChanged(object? sender, EventArgs e)
    {
        if (!DispatcherQueue.HasThreadAccess)
        {
            DispatcherQueue.TryEnqueue(RefreshRealtimeDiagnostics);
            return;
        }
        RefreshRealtimeDiagnostics();
    }

    private void RefreshRealtimeDiagnostics()
    {
        if (DiagnosticsSummaryText is null || DiagnosticsLogText is null) return;
        var d = _context?.Host.GetRealtimeDiagnostics();
        if (d is null)
        {
            DiagnosticsSummaryText.Text = "WebSocket: —";
            DiagnosticsLogText.Text = string.Empty;
            return;
        }
        static string FormatTs(DateTimeOffset? ts) => ts is null ? "—" : ts.Value.LocalDateTime.ToString("HH:mm:ss");
        DiagnosticsSummaryText.Text =
            $"Status: {d.Status}\n" +
            $"Cursor: {d.LastCursor?.ToString() ?? "—"} (last catch-up={d.LastCatchUpCount})\n" +
            $"Last event: {FormatTs(d.LastEventAt)} · Direct frames: {d.DirectEventsCount}\n" +
            $"Last reconnect: {FormatTs(d.LastReconnectAt)} · Reconnects: {d.ReconnectCount}";
        DiagnosticsLogText.Text = string.Join(
            Environment.NewLine,
            d.Log.Reverse().Select(entry => $"{entry.At.LocalDateTime:HH:mm:ss}  {entry.Text}"));
    }

    private async void DebugSyncNowButton_Click(object sender, RoutedEventArgs e)
    {
        if (_context is null) return;
        DebugSyncNowButton.IsEnabled = false;
        try
        {
            await _context.Host.SyncNowAsync();
            DebugStatusText.Text = AppServices.Current.Localization["syncDone"];
            DebugStatusText.Visibility = Visibility.Visible;
            RefreshRealtimeDiagnostics();
        }
        catch (Exception error)
        {
            DebugStatusText.Text = error.Message;
            DebugStatusText.Visibility = Visibility.Visible;
        }
        finally { DebugSyncNowButton.IsEnabled = true; }
    }

    private void DebugReconnectButton_Click(object sender, RoutedEventArgs e)
    {
        if (_context is null) return;
        _context.Host.ReconnectRealtime();
        DebugStatusText.Text = AppServices.Current.Localization["reconnected"];
        DebugStatusText.Visibility = Visibility.Visible;
        RefreshRealtimeDiagnostics();
    }

    private void DebugCopyLogButton_Click(object sender, RoutedEventArgs e)
    {
        var text = DiagnosticsSummaryText.Text + Environment.NewLine + Environment.NewLine + DiagnosticsLogText.Text;
        var package = new Windows.ApplicationModel.DataTransfer.DataPackage();
        package.SetText(text);
        Windows.ApplicationModel.DataTransfer.Clipboard.SetContent(package);
        DebugStatusText.Text = AppServices.Current.Localization["logCopied"];
        DebugStatusText.Visibility = Visibility.Visible;
    }

    private void DebugClearLogButton_Click(object sender, RoutedEventArgs e)
    {
        _context?.Host.ClearRealtimeLog();
        RefreshRealtimeDiagnostics();
    }

    // ComboBox shows a snapshot of the selected item, so re-select after renaming.
    // _loading keeps the selection handlers from saving or re-applying settings.
    private async void BackgroundStretchPicker_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_loading || BackgroundStretchPicker.SelectedIndex < 0) return;
        try
        {
            await AppServices.Current.Appearance.SetChatBackgroundStretchAsync((Microsoft.UI.Xaml.Media.Stretch)BackgroundStretchPicker.SelectedIndex);
            if (_context is not null) await _context.Host.RefreshAppearanceAsync();
        }
        catch { }
    }

    private void LocalizePickers(LocalizationService l)
    {
        var wasLoading = _loading;
        _loading = true;
        BackgroundStretchLabel.Text = l["backgroundStretch"];
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(BackgroundStretchPicker, l["backgroundStretch"]);
        var stretchIndex = BackgroundStretchPicker.SelectedIndex;
        var stretchKeys = new[] { "backgroundNone", "backgroundFill", "backgroundUniform", "backgroundUniformToFill" };
        for (var i = 0; i < stretchKeys.Length; i++)
            ((ComboBoxItem)BackgroundStretchPicker.Items[i]).Content = l[stretchKeys[i]];
        BackgroundStretchPicker.SelectedIndex = -1;
        BackgroundStretchPicker.SelectedIndex = stretchIndex;

        var theme = ThemePicker.SelectedIndex;
        var language = LanguagePicker.SelectedIndex;
        var bubbleMode = BubbleColorModePicker.SelectedIndex;
        ((ComboBoxItem)BubbleColorModePicker.Items[0]).Content = l["followSystemAccent"];
        ((ComboBoxItem)BubbleColorModePicker.Items[1]).Content = l["customColorMode"];
        BubbleColorModePicker.SelectedIndex = -1;
        BubbleColorModePicker.SelectedIndex = bubbleMode;
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(BubbleColorModePicker, l["bubbleColor"]);

        ((ComboBoxItem)ThemePicker.Items[0]).Content = l["themeSystem"];
        ((ComboBoxItem)ThemePicker.Items[1]).Content = l["themeLight"];
        ((ComboBoxItem)ThemePicker.Items[2]).Content = l["themeDark"];
        ((ComboBoxItem)LanguagePicker.Items[0]).Content = l["themeSystem"];
        ThemePicker.SelectedIndex = -1;
        ThemePicker.SelectedIndex = theme;
        LanguagePicker.SelectedIndex = -1;
        LanguagePicker.SelectedIndex = language;
        _loading = wasLoading;
    }

    private void UpdateBackgroundStatus()
    {
        if (ChatBackgroundStatus is null) return;
        var l = AppServices.Current.Localization;
        var custom = !string.IsNullOrWhiteSpace(AppServices.Current.Appearance.ChatBackgroundPath)
            && File.Exists(AppServices.Current.Appearance.ChatBackgroundPath);
        ChatBackgroundStatus.Text = l[custom ? "customBackground" : "defaultMicaBackground"];
        ClearBackgroundButton.IsEnabled = custom;
        BackgroundStretchPicker.IsEnabled = custom;
    }

    private void UpdateMacContactsSyncStatus()
    {
        var services = AppServices.Current;
        MacContactsSyncStatus.Text = services.Localization["macContactsSyncDisabledOnMac"];
        MacContactsSyncStatus.Visibility = MacContactsSyncToggle.IsOn && !services.ServerContacts.ServerFeatureEnabled
            ? Visibility.Visible : Visibility.Collapsed;
    }

    private async void MacContactsSyncToggle_Toggled(object sender, RoutedEventArgs e)
    {
        if (_loading) return;
        MacContactsSyncToggle.IsEnabled = false;
        try
        {
            await AppServices.Current.ServerContacts.SetEnabledAsync(MacContactsSyncToggle.IsOn);
            if (_context is not null) await _context.Host.RefreshContactsAsync();
        }
        catch { }
        finally
        {
            UpdateMacContactsSyncStatus();
            MacContactsSyncToggle.IsEnabled = true;
        }
    }

    private async void ImportVcfButton_Click(object sender, RoutedEventArgs e)
    {
        var l = AppServices.Current.Localization;
        try
        {
            var picker = new Windows.Storage.Pickers.FileOpenPicker();
            picker.FileTypeFilter.Add(".vcf");
            WinRT.Interop.InitializeWithWindow.Initialize(picker, WinRT.Interop.WindowNative.GetWindowHandle(App.MainWindow));
            var files = await picker.PickMultipleFilesAsync();
            if (files.Count == 0) return;

            ImportVcfButton.IsEnabled = ClearVcfButton.IsEnabled = false;
            ShowVcfStatus(l["importingVcf"], pending: true);
            try
            {
                int contacts = 0, identities = 0, skipped = 0;
                foreach (var file in files)
                {
                    var result = await AppServices.Current.VcfContacts.ImportAsync(file.Path);
                    contacts += result.ContactCount;
                    identities += result.IdentityCount;
                    skipped += result.SkippedCards;
                }
                if (_context is not null) await _context.Host.RefreshContactsAsync();
                ShowVcfStatus(string.Format(l["vcfImported"], contacts, identities, skipped));
            }
            catch (Exception exception)
            {
                ShowVcfStatus(string.Format(l["vcfImportFailed"], exception.Message));
            }
            finally
            {
                ImportVcfButton.IsEnabled = ClearVcfButton.IsEnabled = true;
            }
        }
        catch { }
    }

    private void ShowVcfStatus(string message, bool pending = false)
    {
        if (_vcfStatusTimer is null)
        {
            _vcfStatusTimer = new DispatcherTimer { Interval = TimeSpan.FromSeconds(6) };
            _vcfStatusTimer.Tick += (_, _) =>
            {
                _vcfStatusTimer?.Stop();
                VcfImportStatus.Visibility = Visibility.Collapsed;
            };
        }
        _vcfStatusTimer.Stop();
        VcfImportStatus.Text = message;
        VcfImportStatus.Visibility = Visibility.Visible;
        if (!pending) _vcfStatusTimer.Start();
    }

    private async void ClearVcfButton_Click(object sender, RoutedEventArgs e)
    {
        try
        {
            var l = AppServices.Current.Localization;
            var dialog = new ContentDialog
            {
                XamlRoot = XamlRoot,
                RequestedTheme = ActualTheme,
                Title = l["clearContactsTitle"],
                Content = l["clearContactsConfirm"],
                PrimaryButtonText = l["clearContacts"],
                CloseButtonText = l["cancel"],
                DefaultButton = ContentDialogButton.Close,
            };
            if (await dialog.ShowAsync() != ContentDialogResult.Primary) return;
            ImportVcfButton.IsEnabled = false;
            ClearVcfButton.IsEnabled = false;
            try
            {
                await AppServices.Current.VcfContacts.ClearAllAsync();
                if (_context is not null) await _context.Host.RefreshContactsAsync();
                ShowVcfStatus(l["contactsCleared"]);
            }
            finally
            {
                ImportVcfButton.IsEnabled = true;
                ClearVcfButton.IsEnabled = true;
            }
        }
        catch { }
    }

    private void UpdateHiddenContactsStatus()
    {
        if (HiddenContactsStatus is null) return;
        var count = _context?.Host.HiddenChatCount ?? 0;
        HiddenContactsStatus.Text = string.Format(AppServices.Current.Localization["hiddenContactsCount"], count);
    }

    private void HiddenContactsButton_Click(object sender, RoutedEventArgs e) => _context?.Host.OpenHiddenContacts();

    private void UpdateHiddenMessagesStatus()
    {
        if (HiddenMessagesStatus is not null)
            HiddenMessagesStatus.Text = string.Format(AppServices.Current.Localization["hiddenMessagesCount"], _context?.Host.HiddenMessageCount ?? 0);
    }

    private void HiddenMessagesButton_Click(object sender, RoutedEventArgs e) => _context?.Host.OpenHiddenMessages();

    private async void ClearCacheButton_Click(object sender, RoutedEventArgs e)
    {
        try
        {
            var l = AppServices.Current.Localization;
            var dialog = new ContentDialog
            {
                XamlRoot = XamlRoot,
                RequestedTheme = ActualTheme,
                Title = l["clearCacheTitle"],
                Content = l["clearCacheConfirm"],
                PrimaryButtonText = l["clearCacheButton"],
                CloseButtonText = l["cancel"],
                DefaultButton = ContentDialogButton.Close,
            };
            if (await dialog.ShowAsync() != ContentDialogResult.Primary) return;
            MicaGo.App.Controls.MessageBubble.ClearPrivateMedia();
            MediaGalleryCache.Clear();
            await AppServices.Current.Cache.ClearContentCacheAsync();
            await AppServices.Current.Media.ClearAsync();
            ClearCacheHint.Text = l["cacheCleared"];
        }
        catch { }
    }

    private async void DeveloperModeToggle_Toggled(object sender, RoutedEventArgs e)
    {
        if (_loading) return;
        try
        {
            var enabled = DeveloperModeToggle.IsOn;
            _context?.Host.SetDeveloperModeVisible(enabled);
            await AppServices.Current.Cache.SetSettingAsync(SettingKeys.DeveloperMode, enabled ? "true" : "false");
        }
        catch { }
    }

    public static Task CheckForUpdatesQuietlyAsync() => AppUpdateService.CheckQuietlyAsync();

    private void AppUpdateService_StateChanged(object? sender, EventArgs e)
    {
        if (!DispatcherQueue.HasThreadAccess)
        {
            DispatcherQueue.TryEnqueue(() => ApplyCachedUpdateStatus(AppServices.Current.Localization));
            return;
        }
        ApplyCachedUpdateStatus(AppServices.Current.Localization);
    }

    private void ApplyCachedUpdateStatus(LocalizationService l)
    {
        AboutUpdateStatus.Visibility = AppUpdateService.Checking || AppUpdateService.LatestResult is not null
            ? Visibility.Visible : Visibility.Collapsed;
        if (AppUpdateService.Checking)
        {
            AboutUpdateStatus.Text = l["updateChecking"];
            AboutUpdateButton.Content = l["updateCheckButton"];
            AboutUpdateButton.IsEnabled = false;
            return;
        }
        AboutUpdateButton.IsEnabled = true;
        var cached = AppUpdateService.LatestResult;
        if (cached is { IsUpdateAvailable: true })
        {
            var latest = cached.LatestVersion ?? string.Empty;
            AboutUpdateStatus.Text = string.Equals(AppUpdateService.SkippedVersion, latest, StringComparison.OrdinalIgnoreCase)
                ? string.Format(l["updateSkippedHint"], latest)
                : string.Format(l["updateAvailable"], latest);
            AboutUpdateButton.Content = l["updateView"];
            return;
        }
        AboutUpdateStatus.Text = cached?.Status switch
        {
            UpdateCheckStatus.UpToDate => l["updateUpToDate"],
            UpdateCheckStatus.Unknown => l["updateUnknown"],
            _ => string.Empty,
        };
        AboutUpdateButton.Content = l["updateCheckButton"];
    }

    private async void AboutAutoUpdateToggle_Toggled(object sender, RoutedEventArgs e)
    {
        if (_loading) return;
        try
        {
            await AppServices.Current.Cache.SetSettingAsync(SettingKeys.AutoCheckUpdates, AboutAutoUpdateToggle.IsOn ? "true" : "false");
        }
        catch { }
    }

    /// <summary>
    /// Checks GitHub for a newer release or opens the unified update dialog
    /// when a newer release is already known.
    /// </summary>
    private async void CheckForUpdates_Click(object sender, RoutedEventArgs e)
    {
        var l = AppServices.Current.Localization;
        try
        {
            if (AppUpdateService.LatestResult is { IsUpdateAvailable: true } existing)
            {
                if (XamlRoot is not null)
                    await AppUpdateService.ShowUpdateDialogAsync(XamlRoot, existing);
                ApplyCachedUpdateStatus(l);
                return;
            }
            if (AppUpdateService.Checking) return;
            AboutUpdateButton.IsEnabled = false;
            AboutUpdateStatus.Text = l["updateChecking"];
            try
            {
                var result = await AppUpdateService.CheckManuallyAsync();
                ApplyCachedUpdateStatus(l);
                if (result.IsUpdateAvailable && XamlRoot is not null)
                {
                    await AppUpdateService.ShowUpdateDialogAsync(XamlRoot, result);
                    ApplyCachedUpdateStatus(l);
                }
            }
            finally
            {
                AboutUpdateButton.IsEnabled = true;
            }
        }
        catch { }
    }

    public void ShowSection(SettingsSection section, bool animate = true)
    {
        if (_context?.Section == section) return;
        if (_context is not null) _context = _context with { Section = section };
        ApplySection(section, animate);
        if (section == SettingsSection.Developer) _ = LoadTestContactStateAsync();
    }

    private void ApplySection(SettingsSection section, bool animate = false)
    {
        GeneralSection.Visibility = section == SettingsSection.General ? Visibility.Visible : Visibility.Collapsed;
        AppearanceSection.Visibility = section == SettingsSection.Appearance ? Visibility.Visible : Visibility.Collapsed;
        NotificationSection.Visibility = section == SettingsSection.Notifications ? Visibility.Visible : Visibility.Collapsed;
        DataSection.Visibility = section == SettingsSection.Data ? Visibility.Visible : Visibility.Collapsed;
        AboutSection.Visibility = section == SettingsSection.About ? Visibility.Visible : Visibility.Collapsed;
        DeveloperSection.Visibility = section == SettingsSection.Developer && DeveloperModeToggle.IsOn ? Visibility.Visible : Visibility.Collapsed;
        SettingsScrollViewer?.ChangeView(null, 0, null, true);
        ApplyAllSettingsToggleLayouts();
        if (animate)
        {
            UIElement active = section switch
            {
                SettingsSection.Appearance => AppearanceSection,
                SettingsSection.Notifications => NotificationSection,
                SettingsSection.Data => DataSection,
                SettingsSection.About => AboutSection,
                SettingsSection.Developer when DeveloperModeToggle.IsOn => DeveloperSection,
                _ => GeneralSection,
            };
            FluentTransitions.PlayEntrance(active, fromX: 0f, fromY: 18f, translationMs: 200, opacityMs: 150);
        }
    }

    // W-UI9: Flutter's route card. The radio marks the route in use; only available
    // routes can be picked. Checking a route only greys its row — it never
    // switches or disconnects.
    private void SettingsPage_Unloaded(object sender, RoutedEventArgs e)
    {
        AppServices.Current.Connection.RoutesChanged -= Connection_RoutesChanged;
        AppUpdateService.StateChanged -= AppUpdateService_StateChanged;
        if (_context?.Host is { } diagHost) diagHost.DiagnosticsChanged -= Host_DiagnosticsChanged;
        _routeInfoTimer?.Stop();
        _vcfStatusTimer?.Stop();
        _vcfStatusTimer = null;
    }

    private void Connection_RoutesChanged(object? sender, EventArgs e)
    {
        if (!DispatcherQueue.HasThreadAccess)
        {
            DispatcherQueue.TryEnqueue(BuildRouteRows);
            return;
        }
        BuildRouteRows();
    }

    private static async Task ProbeRoutesQuietlyAsync()
    {
        try { await AppServices.Current.Connection.ProbeRoutesAsync(); }
        catch { }
    }

    private void BuildRouteRows()
    {
        if (RouteList is null) return;
        var connection = AppServices.Current.Connection;
        var l = AppServices.Current.Localization;
        var routes = connection.RouteOptions;
        var active = connection.ActiveEndpoint?.Endpoint.BaseUrl;
        var switching = connection.SwitchingRoute;
        var statuses = new Dictionary<string, RouteRowStatus>(StringComparer.OrdinalIgnoreCase);
        foreach (var route in routes)
        {
            statuses[route.BaseUrl] = RouteSelection.RowStatus(
                route.BaseUrl,
                switching,
                active,
                connection.RealtimeLive,
                connection.IsProbing(route.BaseUrl),
                connection.ProbeFor(route.BaseUrl));
        }
        var inUse = RouteSelection.InUse(statuses, switching, active);
        _buildingRoutes = true;
        try
        {
            RouteList.Children.Clear();
            RouteDivider.Visibility = routes.Count > 0 ? Visibility.Visible : Visibility.Collapsed;
            foreach (var route in routes)
            {
                var status = statuses[route.BaseUrl];
                var latency = connection.ProbeFor(route.BaseUrl)?.Latency is { } value ? $" · {value.TotalMilliseconds:0} ms" : string.Empty;
                var (key, suffix, accent) = status switch
                {
                    RouteRowStatus.Switching => ("routeSwitching", "", true),
                    RouteRowStatus.Connected => ("routeConnected", latency, true),
                    RouteRowStatus.Connecting => ("routeConnecting", "", false),
                    RouteRowStatus.Checking => ("routeChecking", "", false),
                    RouteRowStatus.Available => ("routeAvailable", latency, false),
                    _ => ("routeUnavailable", "", false),
                };
                var isInUse = string.Equals(route.BaseUrl, inUse, StringComparison.OrdinalIgnoreCase);
                var text = new StackPanel { Spacing = 1 };
                text.Children.Add(new TextBlock { Text = EndpointUrls.RouteTitle(route), TextTrimming = TextTrimming.CharacterEllipsis });
                var caption = new TextBlock { Text = l[key] + suffix, FontSize = 12 };
                // Unaccented captions inherit the radio's foreground, so disabled rows grey out.
                if (accent && Application.Current.Resources.TryGetValue("AccentTextFillColorPrimaryBrush", out var brush) && brush is Microsoft.UI.Xaml.Media.Brush accentBrush)
                    caption.Foreground = accentBrush;
                text.Children.Add(caption);
                var radio = new RadioButton
                {
                    GroupName = "micago-routes",
                    Content = text,
                    Tag = route.BaseUrl,
                    IsChecked = isInUse,
                    IsEnabled = isInUse || status == RouteRowStatus.Available,
                };
                radio.Checked += RouteRadio_Checked;
                RouteList.Children.Add(radio);
            }
        }
        finally { _buildingRoutes = false; }
    }

    private async void RouteRadio_Checked(object sender, RoutedEventArgs e)
    {
        if (_buildingRoutes || _loading || sender is not RadioButton { Tag: string baseUrl }) return;
        try
        {
            var result = await AppServices.Current.Connection.SwitchRouteAsync(baseUrl);
            BuildRouteRows();
            var key = result switch
            {
                RouteSwitchResult.Switched => "routeSwitchedToast",
                RouteSwitchResult.FellBack => "routeFellBackToast",
                RouteSwitchResult.Unreachable => "routeSwitchFailedToast",
                _ => null,
            };
            if (key is null) return;
            RouteInfoBar.Message = AppServices.Current.Localization[key];
            RouteInfoBar.Severity = result == RouteSwitchResult.Switched ? InfoBarSeverity.Success : InfoBarSeverity.Warning;
            RouteInfoBar.IsOpen = true;
            if (_routeInfoTimer is null)
            {
                _routeInfoTimer = DispatcherQueue.CreateTimer();
                _routeInfoTimer.Interval = TimeSpan.FromSeconds(4);
                _routeInfoTimer.IsRepeating = false;
                _routeInfoTimer.Tick += (_, _) => RouteInfoBar.IsOpen = false;
            }
            _routeInfoTimer.Stop();
            _routeInfoTimer.Start();
        }
        catch { }
    }

    // W-UI9 (Flutter C76): unpairing wipes the saved server, the token and the local
    // message/media cache, so the action and its dialog say exactly that.
    private async void DisconnectButton_Click(object sender, RoutedEventArgs e)
    {
        try
        {
            var services = AppServices.Current;
            var l = services.Localization;
            var dialog = new ContentDialog
            {
                XamlRoot = XamlRoot,
                RequestedTheme = ActualTheme,
                Title = l["unpairTitle"],
                Content = new TextBlock { Text = l["unpairBody"], TextWrapping = TextWrapping.Wrap },
                PrimaryButtonText = l["unpairConfirm"],
                CloseButtonText = l["cancel"],
                DefaultButton = ContentDialogButton.Close,
            };
            if (await dialog.ShowAsync() != ContentDialogResult.Primary) return;
            await services.Connection.DisconnectAsync();
            App.UpdateTrayContacts([]);
            MicaGo.App.Controls.MessageBubble.ClearPrivateMedia();
            MediaGalleryCache.Clear();
            try
            {
                await services.Notifications.DismissAllAsync();
                await services.Cache.ClearContentCacheAsync(discardPending: true);
                MicaGo.Infrastructure.Connection.OutgoingSendService.ClearOwnedFiles();
                await services.Media.ClearAsync();
            }
            catch { }
            _context?.Host.NavigateToConnection();
        }
        catch { }
    }
}
