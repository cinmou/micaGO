using System.Collections.ObjectModel;
using System.Collections.Specialized;
using System.ComponentModel;
using System.Globalization;
using System.Numerics;
using Microsoft.UI.Xaml;
using Microsoft.UI.Composition;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Hosting;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Animation;
using Microsoft.UI.Xaml.Media.Imaging;
using Microsoft.UI.Xaml.Navigation;
using MicaGo.App.Services;
using MicaGo.App.ViewModels;
using MicaGo.Core.Models;
using MicaGo.Infrastructure.Connection;
using System.Runtime.InteropServices;
using Windows.ApplicationModel.DataTransfer;
using Windows.Graphics.Imaging;
using Windows.Media.Core;
using Windows.Media.Playback;
using Windows.Storage;
using Windows.Storage.Streams;
using Windows.System;
using Windows.UI.Core;
using Windows.UI.ViewManagement;
using Windows.UI.ViewManagement.Core;

namespace MicaGo.App.Views;

public sealed partial class ShellPage : Page
{
    private const uint InputKeyboard = 1;
    private const uint KeyEventKeyUp = 0x0002;
    private const ushort VirtualKeyLeftWindows = 0x5B;
    private const ushort VirtualKeyOemPeriod = 0xBE;
    private const string SidebarWidthRatioKey = "settings.sidebarWidthRatio";
    private const double MinimumDetailWidth = 380;
    private ShellViewModel? _viewModel;
    private readonly DispatcherTimer _timestampTimer=new(){Interval=TimeSpan.FromMinutes(1)};
    private double _sidebarWidthBeforeDrag;
    private double _sidebarPointerStartX;
    private bool _isSidebarDragging;
    private double? _preferredSidebarRatio;
    private ScrollViewer? _messageScroller;
    private bool _autoLoadingOlder;
    private bool _keepingMessageBottom;
    private readonly VoiceRecorderService _voiceRecorder = new();
    private readonly DispatcherTimer _voiceTimer = new() { Interval = TimeSpan.FromSeconds(1) };
    private DateTimeOffset _voiceStartedAt;
    private string? _recordedVoicePath;
    private MediaPlayer? _voicePreviewPlayer;
    private bool _voicePreviewPlaying;
    private readonly ObservableCollection<StagedAttachmentItem> _stagedAttachments = [];
    private CancellationTokenSource? _globalSearchCts;
    private bool _selectMode;
    private bool _chatSelectMode;
    private bool _imeCandidateOpen;
    private bool _shutDown;
    private bool _windowActive = true;
    private bool _shellReady;
    internal bool IsShellReady => _shellReady && _viewModel is not null && !_shutDown;
    internal bool HasTaskbarUnread => _viewModel?.HasTaskbarUnread == true;
    public event EventHandler? DiagnosticsChanged;
    public event EventHandler<bool>? TaskbarUnreadChanged;

    internal void SetWindowActive(bool active)
    {
        _windowActive = active;
        UpdateConversationViewed();
    }

    private void UpdateConversationViewed()
    {
        _viewModel?.SetConversationViewed(_windowActive && ConversationPane.Visibility == Visibility.Visible);
    }
    private readonly Controls.SidebarSelectionAnimation _chatSelectionAnimation;
    private readonly Controls.SidebarSelectionAnimation _settingsSelectionAnimation;
    private readonly DispatcherTimer _hideUndoTimer = new() { Interval = TimeSpan.FromSeconds(5) };
    private Func<Task>? _undoAction;
    private readonly List<(MessageRow Row,MessageEntranceKind Kind)> _pendingMessageEntrances=[];
    private bool _messageEntranceDrainScheduled;
    private int _chatSelectionGeneration;
    private string _currentSettingsSection = "general";
    private int _unreadWhileScrolledUp;
    private bool _restoringScrollPosition;
    private readonly DispatcherTimer _scrollSaveTimer = new() { Interval = TimeSpan.FromMilliseconds(220) };

    public ShellPage()
    {
        InitializeComponent();
        StagedAttachmentsList.ItemsSource = _stagedAttachments;
        _chatSelectionAnimation = new(ChatList, ChatSelectionRegion, ChatSelectionIndicator);
        _settingsSelectionAnimation = new(SettingsNavigationList, SettingsSelectionRegion, SettingsSelectionIndicator);
        _hideUndoTimer.Tick += (_, _) => { _hideUndoTimer.Stop(); _undoAction = null; HideUndoFlyout.Hide(); };
        HideUndoFlyout.Closed += (_, _) => { _hideUndoTimer.Stop(); _undoAction = null; };
        _scrollSaveTimer.Tick += (_, _) => { _scrollSaveTimer.Stop(); SaveCurrentScrollPosition(); };
        NavigationCacheMode=Microsoft.UI.Xaml.Navigation.NavigationCacheMode.Required;
        Loaded += ShellPage_Loaded;
        ShellRoot.SizeChanged += ShellRoot_SizeChanged;
        // Suppress WinUI's automatic page-level "Ctrl+F" tooltip on empty areas.
        KeyboardAcceleratorPlacementMode = KeyboardAcceleratorPlacementMode.Hidden;
        var searchShortcut = new KeyboardAccelerator { Key = VirtualKey.F, Modifiers = VirtualKeyModifiers.Control };
        searchShortcut.Invoked += async (_, args) =>
        {
            var focused = FocusManager.GetFocusedElement(XamlRoot) as DependencyObject;
            if (ConversationPane.Visibility == Visibility.Visible && _viewModel?.SelectedChat is not null &&
                (IsInside(focused, MessageList) || IsInside(focused, ComposerRegion)))
            {
                args.Handled = true;
                await ShowConversationSearchAsync();
                return;
            }
            if (ChatSidebar.Visibility != Visibility.Visible) return;
            SearchBox.Focus(FocusState.Keyboard);
            args.Handled = true;
        };
        KeyboardAccelerators.Add(searchShortcut);
        var threadSearchShortcut = new KeyboardAccelerator { Key = VirtualKey.F, Modifiers = VirtualKeyModifiers.Control | VirtualKeyModifiers.Shift };
        threadSearchShortcut.Invoked += async (_, args) =>
        {
            if (_viewModel?.SelectedChat is null) return;
            args.Handled = true;
            await ShowConversationSearchAsync();
        };
        KeyboardAccelerators.Add(threadSearchShortcut);
        AddHandler(UIElement.KeyDownEvent, new KeyEventHandler(Shell_KeyDown), true);
        _timestampTimer.Tick+=(_,_)=>_viewModel?.RefreshChatTimestamps();
        Controls.MessageBubble.ReplyJumpRequested += OnReplyJumpRequested;
        Controls.MessageBubble.RetryRequested += OnRetryRequested;
        Controls.MessageBubble.ScreenEffectRequested += OnScreenEffectRequested;
        Controls.MessageBubble.MediaViewerRequested += OnMediaViewerRequested;
        Composer.CandidateWindowBoundsChanged += (_, args) => _imeCandidateOpen = args.Bounds.Width > 0 || args.Bounds.Height > 0;
        Composer.LostFocus += (_, _) => _imeCandidateOpen = false;
        MessageList.SelectionChanged += MessageList_SelectionChanged;
        AppServices.Current.Localization.LanguageChanged += Localization_LanguageChanged;
        _voiceTimer.Tick += (_, _) =>
        {
            var elapsed = DateTimeOffset.Now - _voiceStartedAt;
            VoiceTimerText.Text = $"{(int)elapsed.TotalMinutes}:{elapsed.Seconds:00}";
        };
    }

    private void Localization_LanguageChanged(object? sender, EventArgs e)
    {
        if (!DispatcherQueue.HasThreadAccess)
        {
            DispatcherQueue.TryEnqueue(() => { ApplyLocalizedText(); _viewModel?.RefreshChatTimestamps(); _viewModel?.RefreshPresentation(); });
            return;
        }
        ApplyLocalizedText();
        _viewModel?.RefreshChatTimestamps();
        _viewModel?.RefreshPresentation();
    }

    public async Task RefreshConnectionStatusVisibilityAsync()
    {
        var visible=await AppServices.Current.Cache.GetSettingAsync("settings.showConnectionStatus")!="false";
        ApplyConnectionStatusVisibility(visible);
    }
    private void ApplyConnectionStatusVisibility(bool visible)
    {
        ConnectionStatusPanel.Visibility=visible?Visibility.Visible:Visibility.Collapsed;
        ConnectionStatusRow.Height=new GridLength(visible?38:0);
    }

    private async void ShellPage_Loaded(object sender, RoutedEventArgs e)
    {
        await RefreshConnectionStatusVisibilityAsync();
        if(_viewModel is not null)return;
        await AppServices.Current.Cache.InitializeAsync();
        AppUpdateService.StateChanged -= AppUpdateService_StateChanged;
        AppUpdateService.StateChanged += AppUpdateService_StateChanged;
        _ = AppUpdateService.CheckQuietlyAsync();
        RefreshUpdateIndicators();
        await AppServices.Current.RemoveLegacyGoogleContactsAsync();
        await AppServices.Current.Appearance.InitializeAsync();
        AppServices.Current.Appearance.AppearanceChanged += Appearance_AppearanceChanged;
        ApplyChatAppearance();
        RestoreSidebarWidth(await AppServices.Current.Cache.GetSettingAsync(SidebarWidthRatioKey));
        var language = await AppServices.Current.Cache.GetSettingAsync("settings.language");
        if (!string.IsNullOrWhiteSpace(language)) AppServices.Current.Localization.SetLanguage(language);
        ApplyLocalizedText();
        var api = AppServices.Current.Connection.Api;
        if (api is null)
        {
            // Launched straight into the chat window with a saved pairing —
            // finish the reconnect here instead of flashing the pairing window.
            ConnectionStatusText.Text = AppServices.Current.Localization["connChecking"];
            try
            {
                using var restoreTimeout = new CancellationTokenSource(TimeSpan.FromSeconds(15));
                await AppServices.Current.Connection.TryRestoreAsync(restoreTimeout.Token);
            }
            catch { }
            api = AppServices.Current.Connection.Api;
            if (api is null) { App.ShowConnectionWindow(); return; }
        }
        _viewModel = new ShellViewModel(DispatcherQueue, api, AppServices.Current);
        _viewModel.StateChanged += ViewModel_StateChanged;
        _viewModel.RealtimeChanged += ViewModel_RealtimeChanged;
        _viewModel.DiagnosticsChanged += ViewModel_DiagnosticsChanged;
        _viewModel.TaskbarUnreadChanged += ViewModel_TaskbarUnreadChanged;
        _viewModel.Chats.Mutated += ChatRows_Mutated;
        _viewModel.Messages.CollectionChanged += Messages_CollectionChanged;
        ChatList.ItemsSource = _viewModel.Chats;
        MessageList.ItemsSource = _viewModel.Messages;
        ConnectionStatusText.Text = $"{AppServices.Current.Localization["statusConnected"]} · {api.BaseUrl}";
        _timestampTimer.Start();
        try
        {
            await _viewModel.InitializeAsync();
            _shellReady = true;
            UpdateConversationViewed();
            UpdateTrayContacts();
            TaskbarUnreadChanged?.Invoke(this, _viewModel.HasTaskbarUnread);
            if (!await App.TryConsumePendingNotificationActivationAsync(this) && _viewModel.Chats.Count > 0)
            {
                ChatList.SelectedIndex = 0;
                await SelectChatAsync(_viewModel.Chats[0]);
            }
        }
        catch (Exception exception) { ConnectionStatusText.Text = string.Format(AppServices.Current.Localization["initFailed"], exception.Message); }
    }

    private void ApplyLocalizedText()
    {
        var l=AppServices.Current.Localization;
        foreach (var (element, key) in new (DependencyObject, string)[] {
            (SearchBox, "search"), (Composer, "message"), (MessageList, "conversation"),
            (AttachButton, "attach"), (EmojiButton, "emoji"), (SendButton, "send"),
            (VoiceSendButton, "send"), (VoiceStopButton, "stopRecording"), (RecordVoiceItem, "recordVoice"),
            (ThreadSearchButton, "searchConversation"),
            (ThreadDetailsButton, "details"), (ThreadIdentityButton, "details"), (JumpToBottomButton, "jumpToBottom"),
            (SelectionCancelButton, "cancel"), (SidebarSettingsButton, "settings"),
            (ChatSelectionCloseButton, "cancel"), (ChatSelectionHideButton, "hide"), (ChatSelectionAllButton, "selectAll") })
        {
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(element, l[key]);
        }

        SearchBox.PlaceholderText=l["search"];
        UpdateComposerActions();
        if (_viewModel?.SelectedChat is null)
        {
            ThreadTitle.Text=l["selectConversation"]; ThreadSubtitle.Text=string.Empty;
        }
        EmptyStateText.Text=l["chooseConversation"];
        SettingsSidebarTitle.Text=l["settings"]; GeneralSettingsLabel.Text=l["general"]; AppearanceSettingsLabel.Text=l["appearance"];
        ContactSettingsLabel.Text=l["notifications"]; StorageSettingsLabel.Text=l["data"]; AboutSettingsLabel.Text=l["about"]; DeveloperSettingsLabel.Text=l["developer"];
        ToolTipService.SetToolTip(AttachButton,l["attach"]); ToolTipService.SetToolTip(SendButton,l["send"]);
        ToolTipService.SetToolTip(EmojiButton,l["emoji"]);
        ToolTipService.SetToolTip(SidebarSettingsButton,l["settings"]);
        ToolTipService.SetToolTip(ThreadSearchButton,l["searchConversation"]);
        ToolTipService.SetToolTip(ThreadDetailsButton,l["details"]);
        ToolTipService.SetToolTip(ThreadIdentityButton,l["details"]);
        AttachFilesItem.Text=l["attachFiles"];
        RecordVoiceItem.Text=l["recordVoice"];
        ToolTipService.SetToolTip(JumpToBottomButton,l["jumpToBottom"]);
        LoadOlderButton.Content=l["loadMore"];
        ReturnToLatestText.Text=l["returnToLatest"];
        ClearStagedButton.Content=l["clearStaged"];
        VoiceCancelButton.Content=l["cancel"];
        VoicePreviewLabel.Text=l[_voicePreviewPlaying ? "stopPreview" : "previewVoice"];
        ToolTipService.SetToolTip(VoiceStopButton,l["stopRecording"]);
        ToolTipService.SetToolTip(SettingsBackButton,l["back"]);
        SelectionSelectAllButton.Content=l["selectAll"];
        SelectionCopyButton.Content=l["copySelected"];
        SelectionForwardButton.Content=l["forward"];
        SelectionHideButton.Content=l["hide"];
        ToolTipService.SetToolTip(ChatSelectionCloseButton, l["cancel"]);
        ToolTipService.SetToolTip(ChatSelectionHideButton, l["hide"]);
        ToolTipService.SetToolTip(ChatSelectionAllButton, l["selectAll"]);
        UpdateChatSelectionBar();
        RefreshUpdateIndicators();
    }

    private void AppUpdateService_StateChanged(object? sender, EventArgs e)
    {
        if (!DispatcherQueue.HasThreadAccess)
        {
            DispatcherQueue.TryEnqueue(RefreshUpdateIndicators);
            return;
        }
        RefreshUpdateIndicators();
    }

    private void RefreshUpdateIndicators()
    {
        if (_shutDown) return;
        var l = AppServices.Current.Localization;
        var hasBadge = AppUpdateService.HasUnignoredUpdate;
        var badgeVisibility = hasBadge ? Visibility.Visible : Visibility.Collapsed;
        SettingsUpdateDot.Visibility = badgeVisibility;
        AboutUpdateDot.Visibility = badgeVisibility;

        if (AppUpdateService.ShouldShowBanner && AppUpdateService.LatestResult?.LatestVersion is { } latest)
        {
            UpdateInfoBar.Message = string.Format(l["updateBanner"], latest);
            UpdateInfoBarActionButton.Content = l["updateView"];
            UpdateInfoBar.IsOpen = true;
        }
        else
        {
            UpdateInfoBar.IsOpen = false;
        }
    }

    private void UpdateInfoBar_Closed(InfoBar sender, InfoBarClosedEventArgs args)
    {
        if (args.Reason == InfoBarCloseReason.CloseButton)
        {
            AppUpdateService.DismissBannerForSession();
        }
    }

    private async void UpdateInfoBarActionButton_Click(object sender, RoutedEventArgs e)
    {
        if (XamlRoot is null) return;
        await AppUpdateService.ShowUpdateDialogAsync(XamlRoot);
    }

    private void ViewModel_StateChanged(object? sender, EventArgs e)
    {
        if (_viewModel is null) return;
        ConnectionStatusText.Text = $"{StatusLabel(_viewModel.SyncStatus)} · {AppServices.Current.Connection.Api?.BaseUrl}";
        OlderMessagesProgress.IsActive=_viewModel.IsLoadingOlder;
        OlderMessagesProgress.Visibility=_viewModel.IsLoadingOlder?Visibility.Visible:Visibility.Collapsed;
        LoadOlderButton.Visibility=_viewModel.ShowLoadMoreButton?Visibility.Visible:Visibility.Collapsed;
        ReturnToLatestButton.Visibility=_viewModel.IsViewingHistoricalWindow?Visibility.Visible:Visibility.Collapsed;
        UpdateThreadSubtitle();
        UpdateComposerActions();
        UpdateTrayContacts();
    }

    private void ViewModel_DiagnosticsChanged(object? sender, EventArgs e) => DiagnosticsChanged?.Invoke(this, EventArgs.Empty);
    private void ViewModel_TaskbarUnreadChanged(object? sender, bool hasUnread) => TaskbarUnreadChanged?.Invoke(this, hasUnread);

    public RealtimeDiagnosticsSnapshot? GetRealtimeDiagnostics() => _viewModel?.GetRealtimeDiagnostics();
    public Task SyncNowAsync() => _viewModel?.SyncNowAsync() ?? Task.CompletedTask;
    public void ReconnectRealtime() => _viewModel?.RequestReconnect();
    public void ClearRealtimeLog() => _viewModel?.ClearRealtimeLog();

    private void ViewModel_RealtimeChanged(object? sender,EventArgs e)
    {
        UpdateComposerActions();
        UpdateThreadSubtitle();
        UpdateTrayContacts();
    }
    private void UpdateTrayContacts(){if(_viewModel is null)return;App.UpdateTrayContacts(_viewModel.Chats.Take(6).Select(chat=>new TrayContact(chat.Id,chat.Title)));}

    private void MessageList_Loaded(object sender,RoutedEventArgs e)
    {
        if(_messageScroller is not null)return;
        _messageScroller=FindDescendant<ScrollViewer>(MessageList);
        if(_messageScroller is not null)_messageScroller.ViewChanged+=MessageScroller_ViewChanged;
    }

    private void UpdateJumpToBottomVisual(double fromBottom)
    {
        var showBadge = _unreadWhileScrolledUp > 0;
        JumpToBottomButton.Visibility = (fromBottom > 420 || showBadge) ? Visibility.Visible : Visibility.Collapsed;
        JumpToBottomBadge.Visibility = showBadge ? Visibility.Visible : Visibility.Collapsed;
        if (showBadge)
        {
            JumpToBottomBadgeText.Text = _unreadWhileScrolledUp > 99
                ? "99+"
                : _unreadWhileScrolledUp.ToString(CultureInfo.InvariantCulture);
        }
    }

    private void SaveCurrentScrollPosition()
    {
        if (_shutDown || _restoringScrollPosition || _keepingMessageBottom || _viewModel?.SelectedChat is not { } chat || _messageScroller is null)
        {
            return;
        }
        var key = ShellViewModel.ConversationPreferenceKey(chat);
        var fromBottom = _messageScroller.ScrollableHeight - _messageScroller.VerticalOffset;
        if (fromBottom < 80 && !_viewModel.IsViewingHistoricalWindow)
        {
            _ = _viewModel.SaveScrollPositionAsync(key, null);
            return;
        }
        if (MessageList.ItemsPanelRoot is not ItemsStackPanel panel || _viewModel.Messages.Count == 0 || panel.FirstVisibleIndex < 0 || panel.LastVisibleIndex < 0) return;
        var firstIdx = Math.Clamp(panel.FirstVisibleIndex, 0, _viewModel.Messages.Count - 1);
        var lastIdx = Math.Clamp(panel.LastVisibleIndex, firstIdx, _viewModel.Messages.Count - 1);
        MessageRow? anchor = null;
        for (var i = firstIdx; i <= lastIdx; i++)
        {
            if (!_viewModel.Messages[i].Value.IsSeparator)
            {
                anchor = _viewModel.Messages[i];
                break;
            }
        }
        if (anchor is null || string.IsNullOrWhiteSpace(anchor.Value.ServerKey)) return;
        double offsetFromTop = 0;
        if (MessageList.ContainerFromItem(anchor) is FrameworkElement container)
        {
            offsetFromTop = Math.Clamp(container.TransformToVisual(MessageList).TransformPoint(new Windows.Foundation.Point()).Y, -200, 200);
        }
        _ = _viewModel.SaveScrollPositionAsync(
            key,
            new SavedScrollPosition(anchor.Value.ServerKey, offsetFromTop, DateTimeOffset.UtcNow.ToUnixTimeMilliseconds()));
    }

    private async Task<bool> RestoreSavedScrollPositionAsync(ChatSummary chat, SavedScrollPosition saved, int selection)
    {
        if (_viewModel is null) return false;
        _restoringScrollPosition = true;
        try
        {
            var restored = await _viewModel.RestoreAroundMessageAsync(saved.MessageKey);
            if (!restored || selection != _chatSelectionGeneration || _shutDown || _viewModel.SelectedChat?.ListKey != chat.ListKey)
            {
                return false;
            }
            var cleanGuid = saved.MessageKey.Contains('\u001f') ? saved.MessageKey.Split('\u001f')[^1] : saved.MessageKey;
            var target = _viewModel.Messages.FirstOrDefault(row =>
                !row.Value.IsSeparator &&
                (string.Equals(row.Value.ServerKey, saved.MessageKey, StringComparison.OrdinalIgnoreCase) ||
                 string.Equals(row.Value.Id, cleanGuid, StringComparison.OrdinalIgnoreCase)));
            if (target is null) return false;

            if (MessageList.ItemsPanelRoot is ItemsStackPanel panel)
            {
                panel.ItemsUpdatingScrollMode = ItemsUpdatingScrollMode.KeepItemsInView;
            }
            await Task.Yield();
            if (selection != _chatSelectionGeneration || _shutDown) return false;
            MessageList.ScrollIntoView(target, ScrollIntoViewAlignment.Leading);
            await Task.Yield();
            if (selection != _chatSelectionGeneration || _shutDown) return false;
            MessageList.UpdateLayout();
            if (_messageScroller is { } scroller && MessageList.ContainerFromItem(target) is FrameworkElement container)
            {
                var currentY = container.TransformToVisual(MessageList).TransformPoint(new Windows.Foundation.Point()).Y;
                var adjusted = Math.Clamp(scroller.VerticalOffset + (currentY - saved.OffsetFromTop), 0, scroller.ScrollableHeight);
                scroller.ChangeView(null, adjusted, null, true);
                UpdateJumpToBottomVisual(scroller.ScrollableHeight - adjusted);
            }
            return true;
        }
        finally
        {
            _restoringScrollPosition = false;
        }
    }

    private async void MessageScroller_ViewChanged(object? sender,ScrollViewerViewChangedEventArgs e)
    {
        if (_messageScroller is not null)
        {
            var fromBottom = _messageScroller.ScrollableHeight - _messageScroller.VerticalOffset;
            if (MessageList.ItemsPanelRoot is ItemsStackPanel panel)
            {
                panel.ItemsUpdatingScrollMode = fromBottom <= 120 && _viewModel?.IsViewingHistoricalWindow != true
                    ? ItemsUpdatingScrollMode.KeepLastItemInView
                    : ItemsUpdatingScrollMode.KeepItemsInView;
            }
            if (fromBottom < 80 && _viewModel?.IsViewingHistoricalWindow != true && _unreadWhileScrolledUp > 0)
            {
                _unreadWhileScrolledUp = 0;
            }
            UpdateJumpToBottomVisual(fromBottom);
        }
        if (!_keepingMessageBottom && !_restoringScrollPosition)
        {
            _scrollSaveTimer.Stop();
            _scrollSaveTimer.Start();
        }
        if(_keepingMessageBottom||_restoringScrollPosition||_messageScroller is null||_messageScroller.VerticalOffset>160)return;
        await LoadOlderMessagesWithAnchorAsync(manual: false);
    }

    private async void LoadOlderButton_Click(object sender, RoutedEventArgs e) =>
        await LoadOlderMessagesWithAnchorAsync(manual: true);

    private async void JumpToBottomButton_Click(object sender, RoutedEventArgs e)
    {
        _unreadWhileScrolledUp = 0;
        if (_viewModel?.SelectedChat is { } chat)
        {
            _ = _viewModel.SaveScrollPositionAsync(ShellViewModel.ConversationPreferenceKey(chat), null);
        }
        if (MessageList.ItemsPanelRoot is ItemsStackPanel panel)
        {
            panel.ItemsUpdatingScrollMode = ItemsUpdatingScrollMode.KeepLastItemInView;
        }
        UpdateJumpToBottomVisual(0);
        if (_viewModel?.IsViewingHistoricalWindow == true)
        {
            await ReturnToLatestAsync();
            return;
        }
        if (_messageScroller is null) return;
        _messageScroller.ChangeView(null, _messageScroller.ScrollableHeight, null, false);
    }

    private async void ReturnToLatestButton_Click(object sender, RoutedEventArgs e) => await ReturnToLatestAsync();

    private async Task ReturnToLatestAsync()
    {
        if (_viewModel is null) return;
        _unreadWhileScrolledUp = 0;
        if (_viewModel.SelectedChat is { } chat)
        {
            _ = _viewModel.SaveScrollPositionAsync(ShellViewModel.ConversationPreferenceKey(chat), null);
        }
        if (MessageList.ItemsPanelRoot is ItemsStackPanel panel)
        {
            panel.ItemsUpdatingScrollMode = ItemsUpdatingScrollMode.KeepLastItemInView;
        }
        UpdateJumpToBottomVisual(0);
        await _viewModel.ReturnToLatestAsync();
        await ScrollToLastMessageAsync(_chatSelectionGeneration);
    }

    private void ComposerRegion_SizeChanged(object sender, SizeChangedEventArgs e)
    {
        // Reserve the measured editor height for multiline text, font scaling,
        // staged attachments, recording and selection bars. The background remains continuous.
        var bottom = Math.Ceiling(e.NewSize.Height) + 28;
        if (Math.Abs(MessageList.Padding.Bottom - bottom) < 0.5) return;
        var pinned = _messageScroller is not null && _messageScroller.ScrollableHeight - _messageScroller.VerticalOffset < 24;
        var keepingBottom = _keepingMessageBottom;
        _keepingMessageBottom = true;
        try
        {
            MessageList.Padding = new Thickness(20, 12, 20, bottom);
            JumpToBottomButton.Margin = new Thickness(0, 0, 16, bottom + 8);
            ReturnToLatestButton.Margin = new Thickness(0, 0, 0, bottom + 10);
            if (pinned)
            {
                MessageList.UpdateLayout();
                _messageScroller?.ChangeView(null, _messageScroller.ScrollableHeight, null, true);
            }
        }
        finally { _keepingMessageBottom = keepingBottom; }
    }

    private async Task LoadOlderMessagesWithAnchorAsync(bool manual)
    {
        if(_autoLoadingOlder||_viewModel is null||!_viewModel.HasMoreMessages||_viewModel.IsLoadingOlder)return;
        if(!manual&&_viewModel.ReachedAutoHistoryLimit)return;
        _autoLoadingOlder=true;
        try
        {
            var anchor=_viewModel.Messages.FirstOrDefault(item=>!item.Value.IsSeparator)??_viewModel.Messages.FirstOrDefault();
            var anchorKey=anchor?.PresentationKey;
            var oldY=anchor is not null&&MessageList.ContainerFromItem(anchor) is FrameworkElement oldContainer
                ? oldContainer.TransformToVisual(MessageList).TransformPoint(new Windows.Foundation.Point()).Y : double.NaN;
            await _viewModel.LoadOlderMessagesAsync(manual: manual);
            if(anchorKey is null)return;
            var restored=_viewModel.Messages.FirstOrDefault(item=>item.PresentationKey==anchorKey);
            if(restored is null)return;
            MessageList.UpdateLayout();
            if(!double.IsNaN(oldY)&&MessageList.ContainerFromItem(restored) is FrameworkElement newContainer&&_messageScroller is not null)
            {
                var newY=newContainer.TransformToVisual(MessageList).TransformPoint(new Windows.Foundation.Point()).Y;
                _messageScroller.ChangeView(null,_messageScroller.VerticalOffset+(newY-oldY),null,true);
            }
            else
            {
                MessageList.ScrollIntoView(restored,ScrollIntoViewAlignment.Leading);
                MessageList.UpdateLayout();
                RevealMessageBelowContactBar(restored);
            }
        }
        finally{_autoLoadingOlder=false;}
    }

    private static T? FindDescendant<T>(DependencyObject root) where T:DependencyObject
    {
        for(var i=0;i<VisualTreeHelper.GetChildrenCount(root);i++){var child=VisualTreeHelper.GetChild(root,i);if(child is T match)return match;var nested=FindDescendant<T>(child);if(nested is not null)return nested;}
        return null;
    }

    private async void ChatList_ItemClick(object sender, ItemClickEventArgs e)
    {
        if (e.ClickedItem is not ChatSummary chat) return;
        if (_chatSelectMode) return;
        var ctrl = (InputKeyboardSource.GetKeyStateForCurrentThread(VirtualKey.Control) & CoreVirtualKeyStates.Down) != 0;
        if (ctrl)
        {
            EnterChatSelectMode(chat);
            return;
        }
        await SelectChatAsync(chat);
    }

    private void ChatList_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_chatSelectMode) UpdateChatSelectionBar();
    }

    private void EnterChatSelectMode(ChatSummary? initial = null)
    {
        if (_chatSelectMode) return;
        _chatSelectMode = true;
        SidebarSearchBar.Visibility = Visibility.Collapsed;
        SidebarSelectionBar.Visibility = Visibility.Visible;
        ChatSelectionIndicator.Visibility = Visibility.Collapsed;
        ChatList.IsItemClickEnabled = false;
        ChatList.ItemContainerStyle = (Style)Application.Current.Resources["MicaGoSelectedChatListStyle"];
        ChatList.SelectionMode = ListViewSelectionMode.Multiple;
        ChatList.SelectedItems.Clear();
        if (initial is not null) ChatList.SelectedItems.Add(initial);
        UpdateChatSelectionBar();
    }

    private void ExitChatSelectMode()
    {
        if (!_chatSelectMode) return;
        _chatSelectMode = false;
        ChatList.SelectedItems.Clear();
        ChatList.SelectionMode = ListViewSelectionMode.Single;
        ChatList.ItemContainerStyle = (Style)Application.Current.Resources["MicaGoChatListStyle"];
        ChatList.IsItemClickEnabled = true;
        SidebarSelectionBar.Visibility = Visibility.Collapsed;
        SidebarSearchBar.Visibility = Visibility.Visible;
        if (_viewModel?.SelectedChat is { } selected)
        {
            ChatList.SelectedItem = _viewModel.Chats.FirstOrDefault(row => row.ListKey == selected.ListKey);
        }
    }

    private IReadOnlyList<ChatSummary> SelectedChats() =>
        ChatList.SelectedItems.OfType<ChatSummary>().ToArray();

    private void UpdateChatSelectionBar()
    {
        if (!_chatSelectMode) return;
        var l = AppServices.Current.Localization;
        var selected = SelectedChats();
        ChatSelectionCountText.Text = string.Format(l["chatsSelectedCount"], selected.Count);
        var hasAny = selected.Count > 0;
        var allPinned = hasAny && selected.All(c => c.IsPinned);
        var allMuted = hasAny && selected.All(c => c.IsMuted);
        var anyUnread = selected.Any(c => c.HasUnread);

        ChatSelectionPinButton.IsEnabled = hasAny;
        ChatSelectionMuteButton.IsEnabled = hasAny;
        ChatSelectionReadButton.IsEnabled = hasAny;
        ChatSelectionHideButton.IsEnabled = hasAny;
        ChatSelectionPinIcon.Glyph = allPinned ? "\uE77A" : "\uE718";
        ChatSelectionMuteIcon.Glyph = allMuted ? "\uEA8F" : "\uE74F";
        ChatSelectionReadIcon.Glyph = anyUnread ? "\uE8C3" : "\uE715";
        ToolTipService.SetToolTip(ChatSelectionPinButton, l[allPinned ? "unpinAction" : "pinAction"]);
        ToolTipService.SetToolTip(ChatSelectionMuteButton, l[allMuted ? "unmuteAction" : "muteAction"]);
        ToolTipService.SetToolTip(ChatSelectionReadButton, l[anyUnread ? "markRead" : "markUnread"]);
    }

    private void ChatSelectionCloseButton_Click(object sender, RoutedEventArgs e) => ExitChatSelectMode();

    private void ChatSelectionAllButton_Click(object sender, RoutedEventArgs e)
    {
        if (!_chatSelectMode) return;
        if (ChatList.SelectedItems.Count == ChatList.Items.Count) ChatList.SelectedItems.Clear();
        else
        {
            ChatList.SelectedItems.Clear();
            foreach (var item in ChatList.Items) ChatList.SelectedItems.Add(item);
        }
        UpdateChatSelectionBar();
    }

    private async void ChatSelectionPinButton_Click(object sender, RoutedEventArgs e)
    {
        if (_viewModel is null) return;
        var selected = SelectedChats();
        if (selected.Count == 0) return;
        var pin = !selected.All(c => c.IsPinned);
        ExitChatSelectMode();
        try { await _viewModel.SetChatsPinnedAsync(selected, pin); }
        catch (Exception error) { await ShowSendErrorAsync(error.Message); }
    }

    private async void ChatSelectionMuteButton_Click(object sender, RoutedEventArgs e)
    {
        if (_viewModel is null) return;
        var selected = SelectedChats();
        if (selected.Count == 0) return;
        var mute = !selected.All(c => c.IsMuted);
        ExitChatSelectMode();
        try { await _viewModel.SetChatsMutedAsync(selected, mute); }
        catch (Exception error) { await ShowSendErrorAsync(error.Message); }
    }

    private async void ChatSelectionReadButton_Click(object sender, RoutedEventArgs e)
    {
        if (_viewModel is null) return;
        var selected = SelectedChats();
        if (selected.Count == 0) return;
        var markUnread = !selected.Any(c => c.HasUnread);
        ExitChatSelectMode();
        try { await _viewModel.SetChatsUnreadAsync(selected, markUnread); }
        catch (Exception error) { await ShowSendErrorAsync(error.Message); }
    }

    private async void ChatSelectionHideButton_Click(object sender, RoutedEventArgs e)
    {
        if (_viewModel is null) return;
        var selected = SelectedChats();
        if (selected.Count == 0) return;
        ExitChatSelectMode();
        await HideChatsWithUndoAsync(selected);
    }

    private async Task HideChatsWithUndoAsync(IReadOnlyList<ChatSummary> chats)
    {
        if (_viewModel is null || chats.Count == 0) return;
        var selectedBefore = _viewModel.SelectedChat;
        var hiddenRoutes = await _viewModel.HideChatsAsync(chats);
        var l = AppServices.Current.Localization;
        var label = chats.Count == 1
            ? l["chatHidden"]
            : string.Format(l["chatsHiddenCount"], chats.Count);
        ShowUndoFlyout(label, ChatList, async () =>
        {
            if (_viewModel is not null) await _viewModel.RestoreHiddenChatsAsync(hiddenRoutes);
        });
        var wasSelectedHidden = selectedBefore is not null && _viewModel.SelectedChat is null;
        if (!wasSelectedHidden) return;
        ChatList.SelectedItem = null;
        if (_viewModel.Chats.FirstOrDefault() is { } next)
        {
            ChatList.SelectedItem = next;
            await SelectChatAsync(next);
            return;
        }
        EmptyState.Visibility = Visibility.Visible;
        UpdateComposerActions();
    }

    private void ShowUndoFlyout(string message, FrameworkElement anchor, Func<Task> undoAction)
    {
        _undoAction = undoAction;
        HideUndoMessage.Text = message;
        HideUndoButton.Content = AppServices.Current.Localization["undo"];
        _hideUndoTimer.Stop();
        DispatcherQueue.TryEnqueue(() =>
        {
            if (_undoAction is null || _shutDown) return;
            HideUndoFlyout.ShowAt(anchor, new Microsoft.UI.Xaml.Controls.Primitives.FlyoutShowOptions
            {
                Placement = Microsoft.UI.Xaml.Controls.Primitives.FlyoutPlacementMode.BottomEdgeAlignedLeft,
            });
            _hideUndoTimer.Start();
        });
    }

    private void ChatList_RightTapped(object sender,RightTappedRoutedEventArgs e)
    {
        if(_viewModel is null||(e.OriginalSource as FrameworkElement)?.DataContext is not ChatSummary chat)return;
        var l = AppServices.Current.Localization;
        var menu=new MenuFlyout();
        var pin=new MenuFlyoutItem { Text=l[chat.IsPinned?"unpinAction":"pinAction"], Icon=new FontIcon { Glyph=chat.IsPinned?"\uE77A":"\uE718" } };
        pin.Click+=async(_,_)=>{try{await _viewModel.SetChatsPinnedAsync([chat],!chat.IsPinned);}catch(Exception err){await ShowSendErrorAsync(err.Message);}};
        menu.Items.Add(pin);
        var mute=new MenuFlyoutItem { Text=l[chat.IsMuted?"unmuteAction":"muteAction"], Icon=new FontIcon { Glyph=chat.IsMuted?"\uEA8F":"\uE74F" } };
        mute.Click+=async(_,_)=>{try{await _viewModel.SetChatsMutedAsync([chat],!chat.IsMuted);}catch(Exception err){await ShowSendErrorAsync(err.Message);}};
        menu.Items.Add(mute);
        var mark=new MenuFlyoutItem { Text=l[chat.HasUnread?"markRead":"markUnread"], Icon=new FontIcon { Glyph="\uE8C3" } };
        mark.Click+=async(_,_)=>await _viewModel.SetChatUnreadAsync(chat,!chat.HasUnread);
        menu.Items.Add(mark);
        var hide=new MenuFlyoutItem{Text=l["hide"],Icon=new FontIcon{Glyph="\uED1A"}};
        hide.Click+=async(_,_)=>await HideChatsWithUndoAsync([chat]);
        menu.Items.Add(hide);
        menu.Items.Add(new MenuFlyoutSeparator());
        var select=new MenuFlyoutItem { Text=l["select"], Icon=new FontIcon { Glyph="\uE762" } };
        select.Click+=(_,_)=>EnterChatSelectMode(chat);
        menu.Items.Add(select);
        menu.ShowAt(ChatList,e.GetPosition(ChatList));e.Handled=true;
    }

    private async void HideUndoButton_Click(object sender, RoutedEventArgs e)
    {
        var action = _undoAction;
        _hideUndoTimer.Stop(); _undoAction = null; HideUndoFlyout.Hide();
        if (action is not null)
        {
            try { await action(); }
            catch { }
        }
    }

    private async Task SelectChatAsync(ChatSummary chat, string? notificationRoute = null, long? notificationThrough = null)
    {
        if (_viewModel is null) return;
        ShowConversationPane();
        if (_viewModel.SelectedChat is { } current
            && _viewModel.Messages.Count > 0
            && current.ListKey==chat.ListKey
            && ContactConversationSemantics.SameRoutes(chat,current.RouteIds??[current.Id]))
        {
            // Clicking the already-open row must not restart cache + REST loading;
            // doing so replaced the complete timeline twice and recycled every
            // visible bubble even though the conversation had not changed.
            await _viewModel.MarkCurrentChatReadAsync(notificationRoute, notificationThrough);
            return;
        }
        SaveCurrentScrollPosition();
        _scrollSaveTimer.Stop();
        _unreadWhileScrolledUp = 0;
        UpdateJumpToBottomVisual(0);
        var selection = ++_chatSelectionGeneration;
        ClearStagedAttachments();
        StopVoicePreview();
        Controls.MessageBubble.ResetTransientState();
        ThreadAvatar.DisplayName = chat.Title;
        ThreadAvatar.ProfilePicture = Ui.Image(chat.AvatarPath);
        ThreadTitle.Text = chat.Title;
        ThreadSubtitle.Text = chat.Time;
        EmptyState.Visibility = Visibility.Collapsed;
        _keepingMessageBottom = true;
        try
        {
            await _viewModel.SelectChatAsync(chat, notificationRoute: notificationRoute, notificationThrough: notificationThrough);
            if (selection != _chatSelectionGeneration || _shutDown
                || ConversationPane.Visibility != Visibility.Visible
                || _viewModel.SelectedChat?.ListKey != chat.ListKey) return;
            UpdateThreadSubtitle();
            var restoredSaved = false;
            if (notificationRoute is null)
            {
                var saved = await _viewModel.GetSavedScrollPositionAsync(ShellViewModel.ConversationPreferenceKey(chat));
                if (saved is not null)
                {
                    restoredSaved = await RestoreSavedScrollPositionAsync(chat, saved, selection);
                    if (!restoredSaved)
                    {
                        _ = _viewModel.SaveScrollPositionAsync(ShellViewModel.ConversationPreferenceKey(chat), null);
                    }
                }
            }
            if (!restoredSaved)
            {
                if (MessageList.ItemsPanelRoot is ItemsStackPanel panel)
                {
                    panel.ItemsUpdatingScrollMode = ItemsUpdatingScrollMode.KeepLastItemInView;
                }
                await ScrollToLastMessageAsync(selection);
            }
        }
        finally { if (selection == _chatSelectionGeneration) _keepingMessageBottom = false; }
    }

    private async void SearchBox_TextChanged(AutoSuggestBox sender, AutoSuggestBoxTextChangedEventArgs args)
    {
        if (args.Reason != AutoSuggestionBoxTextChangeReason.UserInput || _viewModel is null) return;
        var query = sender.Text ?? string.Empty;
        _viewModel.ApplyFilter(query);
        _globalSearchCts?.Cancel();
        _globalSearchCts?.Dispose();
        _globalSearchCts = null;
        if (string.IsNullOrWhiteSpace(query))
        {
            sender.ItemsSource = null;
            return;
        }
        var chatSuggestions = _viewModel.Chats
            .Take(6)
            .Select(chat => new SearchSuggestionItem(chat.Title, string.IsNullOrWhiteSpace(chat.Preview) ? null : chat.Preview, chat, null))
            .ToList();
        sender.ItemsSource = chatSuggestions;
        if (query.Trim().Length < 2) return;
        var cts = new CancellationTokenSource();
        _globalSearchCts = cts;
        try
        {
            await Task.Delay(250, cts.Token);
            var messageHits = await _viewModel.SearchGlobalMessagesAsync(query, cts.Token);
            if (cts.IsCancellationRequested || !string.Equals(sender.Text, query, StringComparison.Ordinal)) return;
            var combined = new List<SearchSuggestionItem>(chatSuggestions);
            foreach (var (chat, message) in messageHits)
            {
                var snippet = MessageSemantics.PreviewText(message);
                var time = _viewModel.FormatActivityTimestamp(message.DateCreated);
                combined.Add(new SearchSuggestionItem($"{chat.Title} · {time}", snippet, chat, message));
            }
            sender.ItemsSource = combined;
        }
        catch (OperationCanceledException) { }
        catch { }
    }

    private void SearchBox_SuggestionChosen(AutoSuggestBox sender, AutoSuggestBoxSuggestionChosenEventArgs args)
    {
        if (args.SelectedItem is SearchSuggestionItem item) sender.Text = item.Chat.Title;
    }

    private async void SearchBox_QuerySubmitted(AutoSuggestBox sender, AutoSuggestBoxQuerySubmittedEventArgs args)
    {
        if (_viewModel is null) return;
        if (args.ChosenSuggestion is SearchSuggestionItem chosen)
        {
            ChatList.SelectedItem = chosen.Chat;
            await SelectChatAsync(chosen.Chat);
            if (chosen.Message is not null)
            {
                await JumpToMessageAsync(chosen.Message.Id);
            }
            return;
        }
        var chat = _viewModel.Chats.FirstOrDefault(item => item.Title.Contains(args.QueryText ?? string.Empty, StringComparison.CurrentCultureIgnoreCase));
        if (chat is null) return;
        ChatList.SelectedItem = chat;
        await SelectChatAsync(chat);
    }

    private async void ThreadSearchButton_Click(object sender, RoutedEventArgs e) => await ShowConversationSearchAsync();

    public async Task ShowConversationSearchAsync()
    {
        if (_viewModel?.SelectedChat is not { } chat || XamlRoot is null) return;
        var l = AppServices.Current.Localization;
        var searchBox = new TextBox
        {
            PlaceholderText = l["searchConversation"],
        };
        var statusText = new TextBlock
        {
            Text = l["searchPrompt"],
            FontSize = 12,
            Foreground = Application.Current.Resources.TryGetValue("TextFillColorSecondaryBrush", out var brush) && brush is Brush b ? b : null,
            TextWrapping = TextWrapping.Wrap,
        };
        var progress = new ProgressBar
        {
            IsIndeterminate = true,
            Visibility = Visibility.Collapsed,
        };
        var resultsList = new ListView
        {
            SelectionMode = ListViewSelectionMode.None,
            IsItemClickEnabled = true,
            MaxHeight = 380,
        };
        resultsList.ItemTemplate = (DataTemplate)Microsoft.UI.Xaml.Markup.XamlReader.Load("""
            <DataTemplate xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation">
                <StackPanel Padding="4,6" Spacing="2">
                    <TextBlock Text="{Binding Body}" MaxLines="2" TextTrimming="CharacterEllipsis" />
                    <TextBlock Text="{Binding Meta}" FontSize="11" Opacity="0.72" TextTrimming="CharacterEllipsis" />
                </StackPanel>
            </DataTemplate>
            """);

        var panel = new StackPanel { Spacing = 10, MinWidth = 440 };
        panel.Children.Add(searchBox);
        panel.Children.Add(progress);
        panel.Children.Add(statusText);
        panel.Children.Add(resultsList);

        var dialog = new ContentDialog
        {
            XamlRoot = XamlRoot,
            RequestedTheme = ActualTheme,
            Title = $"{chat.Title} · {l["searchConversation"]}",
            Content = panel,
            CloseButtonText = l["close"],
        };
        dialog.Resources["ContentDialogMaxWidth"] = 640.0;

        CancellationTokenSource? searchCts = null;
        string? jumpTarget = null;

        searchBox.TextChanged += async (_, _) =>
        {
            searchCts?.Cancel();
            searchCts?.Dispose();
            var q = searchBox.Text.Trim();
            if (q.Length == 0)
            {
                resultsList.ItemsSource = null;
                progress.Visibility = Visibility.Collapsed;
                statusText.Text = l["searchPrompt"];
                return;
            }
            var cts = new CancellationTokenSource();
            searchCts = cts;
            progress.Visibility = Visibility.Visible;
            statusText.Text = l["searching"];
            try
            {
                await Task.Delay(220, cts.Token);
                var matches = await _viewModel.SearchConversationMessagesAsync(q, cts.Token);
                if (cts.IsCancellationRequested) return;
                var rows = matches.Select(m =>
                {
                    var who = m.IsOutgoing ? l["you"] : (string.IsNullOrWhiteSpace(m.SenderName) ? (m.SenderIdentity ?? chat.Title) : m.SenderName);
                    var when = m.DateCreated > 0
                        ? DateTimeOffset.FromUnixTimeMilliseconds(m.DateCreated).LocalDateTime.ToString("yyyy-MM-dd HH:mm", CultureInfo.CurrentCulture)
                        : string.Empty;
                    var body = MessageSemantics.VisibleText(m.Text);
                    if (body.Length == 0) body = MessageSemantics.PreviewText(m);
                    return new ConversationSearchResultItem(m.Id, body, string.IsNullOrEmpty(when) ? who : $"{who} · {when}");
                }).ToArray();
                resultsList.ItemsSource = rows;
                progress.Visibility = Visibility.Collapsed;
                statusText.Text = rows.Length == 0
                    ? l["searchNoMatches"]
                    : string.Format(l["searchMatchCount"], rows.Length);
            }
            catch (OperationCanceledException) { }
            catch
            {
                progress.Visibility = Visibility.Collapsed;
                statusText.Text = l["searchNoMatches"];
            }
        };

        resultsList.ItemClick += (_, args) =>
        {
            if (args.ClickedItem is ConversationSearchResultItem item)
            {
                jumpTarget = item.MessageId;
                dialog.Hide();
            }
        };

        await dialog.ShowAsync();
        searchCts?.Cancel();
        searchCts?.Dispose();

        if (!string.IsNullOrWhiteSpace(jumpTarget))
        {
            ExitDetailMode();
            await JumpToMessageAsync(jumpTarget);
        }
    }

    public void OpenSettings()
    {
        ++_chatSelectionGeneration;
        _keepingMessageBottom = false;
        var enteringFromChat = SettingsSidebar.Visibility != Visibility.Visible;
        ChatSidebar.Visibility = Visibility.Collapsed;
        SettingsSidebar.Visibility = Visibility.Visible;
        ConversationPane.Visibility = Visibility.Collapsed;
        DetailFrame.Visibility = Visibility.Visible;
        _currentSettingsSection = "general";
        SettingsNavigationList.SelectedIndex = 0;
        if (enteringFromChat) PlayFluentEntrance(SettingsSidebar, fromX: 20f, fromY: 0f);
        UpdateConversationViewed();
    }

    private void SettingsBackButton_Click(object sender, RoutedEventArgs e) => ExitDetailMode();

    internal void SetDeveloperModeVisible(bool enabled)
    {
        if (!enabled && ReferenceEquals(SettingsNavigationList.SelectedItem, DeveloperSettingsItem))
            SettingsNavigationList.SelectedIndex = 0;
        DeveloperSettingsItem.Visibility = enabled ? Visibility.Visible : Visibility.Collapsed;
    }

    private void SettingsNavigationList_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (SettingsSidebar.Visibility != Visibility.Visible || SettingsNavigationList.SelectedItem is not ListViewItem item) return;
        ShowSettingsSection(item.Tag?.ToString() ?? "general");
    }

    private void ChatRows_Mutated(object? sender,ChatListMutationEventArgs e)
    {
        // WinUI may clear SelectedItem while a Move is projected as removal and
        // insertion. Restore the existing canonical row without reloading history.
        if (_viewModel?.SelectedChat is { } selected) {
            var canonical = _viewModel.Chats.FirstOrDefault(row => row.ListKey == selected.ListKey);
            if (!ReferenceEquals(ChatList.SelectedItem, canonical)) ChatList.SelectedItem = canonical;
        }
#if DEBUG
        System.Diagnostics.Debug.WriteLine($"[ChatList] move={e.Moves.Count} insert={e.Inserted} remove={e.Removed} rows={_viewModel?.Chats.Count??0}");
#endif
        if(!e.Animate||e.Inserted!=0||e.Removed!=0||e.Moves.Count!=1)return;
        var move=e.Moves[0];
        DispatcherQueue.TryEnqueue(async()=>await AnimateChatMoveAsync(move));
    }

    private async Task AnimateChatMoveAsync(ChatRowMove move)
    {
        await Task.Yield();
        ChatList.UpdateLayout();
        if(ChatList.ItemsPanelRoot is not ItemsStackPanel panel||move.NewIndex<0||move.NewIndex>=ChatList.Items.Count)return;
        bool animationsEnabled;
        try{animationsEnabled=new UISettings().AnimationsEnabled;}
        catch{animationsEnabled=true;}
        if(!animationsEnabled||!IsVisibleMove(move.OldIndex,move.NewIndex,panel))return;
        if(ChatList.ContainerFromIndex(move.NewIndex) is not ListViewItem target||target.ActualHeight<=0)return;

        var direction=move.NewIndex>move.OldIndex?1:-1;
        var offset=(float)target.ActualHeight;
        var start=Math.Max(Math.Min(move.NewIndex+1,move.OldIndex),panel.FirstCacheIndex);
        var end=Math.Min(Math.Max(move.NewIndex,move.OldIndex+1),panel.LastCacheIndex+1);
        var targetVisual=ElementCompositionPreview.GetElementVisual(target);
        var compositor=targetVisual.Compositor;
        var easing=compositor.CreateCubicBezierEasingFunction(new Vector2(0.1f,0.9f),new Vector2(0.2f,1f));
        var duration=TimeSpan.FromMilliseconds(167);

        var reveal=compositor.CreateScalarKeyFrameAnimation();
        reveal.InsertKeyFrame(0,offset);
        reveal.InsertKeyFrame(1,0,easing);
        reveal.Duration=duration;
        targetVisual.Clip??=compositor.CreateInsetClip();
        targetVisual.Clip.StartAnimation("BottomInset",reveal);
        if(direction>0)
        {
            ElementCompositionPreview.SetIsTranslationEnabled(target,true);
            targetVisual.StartAnimation("Translation.Y",reveal);
        }

        for(var index=start;index<end;index++)
        {
            if(index==move.NewIndex||ChatList.ContainerFromIndex(index) is not ListViewItem container)continue;
            ElementCompositionPreview.SetIsTranslationEnabled(container,true);
            var visual=ElementCompositionPreview.GetElementVisual(container);
            var shift=compositor.CreateScalarKeyFrameAnimation();
            shift.InsertKeyFrame(0,offset*direction);
            shift.InsertKeyFrame(1,0,easing);
            shift.Duration=duration;
            visual.StartAnimation("Translation.Y",shift);
        }
    }

    private static bool IsVisibleMove(int oldIndex,int newIndex,ItemsStackPanel panel)
    {
        if(oldIndex<0)return newIndex>=panel.FirstVisibleIndex&&newIndex<=panel.LastVisibleIndex;
        if(newIndex<0)return oldIndex>=panel.FirstVisibleIndex&&oldIndex<=panel.LastVisibleIndex;
        return oldIndex>=panel.FirstVisibleIndex||(newIndex>=panel.FirstVisibleIndex&&newIndex<=panel.LastVisibleIndex);
    }

    private void Messages_CollectionChanged(object? sender,NotifyCollectionChangedEventArgs e)
    {
        if(e.Action!=NotifyCollectionChangedAction.Add||e.NewItems is null)return;
        var addedRows = e.NewItems.OfType<MessageRow>().ToArray();
        if (!_keepingMessageBottom && !_autoLoadingOlder && !_restoringScrollPosition && _messageScroller is { } scroller && _viewModel is not null)
        {
            var fromBottom = scroller.ScrollableHeight - scroller.VerticalOffset;
            var appendedAtTail = e.NewStartingIndex >= _viewModel.Messages.Count - addedRows.Length;
            if (fromBottom > 120 && appendedAtTail)
            {
                var incoming = addedRows.Count(row => !row.Value.IsSeparator && !row.Value.IsOutgoing && !row.Value.IsPending);
                if (incoming > 0)
                {
                    _unreadWhileScrolledUp += incoming;
                    UpdateJumpToBottomVisual(fromBottom);
                }
            }
        }
        foreach(var row in addedRows)
        {
            if(row.TryConsumeEntrance(out var kind))_pendingMessageEntrances.Add((row,kind));
        }
        if(_pendingMessageEntrances.Count==0||_messageEntranceDrainScheduled)return;
        _messageEntranceDrainScheduled=true;
        DispatcherQueue.TryEnqueue(async()=>await AnimatePendingMessageEntrancesAsync());
    }

    private void MessageList_ContainerContentChanging(ListViewBase sender,ContainerContentChangingEventArgs args)
    {
        // A container must stay visible even when an entrance is skipped or
        // superseded by a snapshot. Animation owns only a temporary visual offset.
        args.ItemContainer.Opacity=1;
        if(args.InRecycleQueue)
        {
            ResetMessageVisual(args.ItemContainer);
            if(args.ItemContainer.ContentTemplateRoot is UIElement content)ResetMessageVisual(content);
            return;
        }
    }

    private static void ResetMessageVisual(UIElement element)
    {
        // Recycled history rows may never have had an entrance animation.
        // Translation is an opt-in facade; stopping it before registration
        // throws E_INVALIDARG from the native Composition layer.
        ElementCompositionPreview.SetIsTranslationEnabled(element,true);
        var visual=ElementCompositionPreview.GetElementVisual(element);
        visual.StopAnimation("Opacity");
        visual.StopAnimation("Scale");
        visual.StopAnimation("Translation.Y");
        visual.Opacity=1;
        visual.Scale=Vector3.One;
        visual.Properties.InsertVector3("Translation",Vector3.Zero);
    }

    private async Task AnimatePendingMessageEntrancesAsync()
    {
        _messageEntranceDrainScheduled=false;
        var pending=_pendingMessageEntrances.ToArray();
        _pendingMessageEntrances.Clear();
        await Task.Yield();
        MessageList.UpdateLayout();

        var containers=pending
            .Select(item=>(item.Row,item.Kind,Index:_viewModel?.Messages.IndexOf(item.Row)??-1,Container:MessageList.ContainerFromItem(item.Row) as ListViewItem))
            .Where(item=>item.Index>=0&&item.Container is not null)
            .ToArray();
        if(containers.Length==0)return;

        bool animationsEnabled;
        try{animationsEnabled=new UISettings().AnimationsEnabled;}
        catch{animationsEnabled=true;}
        var now=DateTimeOffset.UtcNow.ToUnixTimeMilliseconds();
        foreach(var item in containers)item.Container!.Opacity=1;
        var actual=containers.Where(item=>!item.Row.Value.IsSeparator
            && Math.Abs(now-item.Row.Value.DateCreated)<=TimeSpan.FromSeconds(15).TotalMilliseconds)
            .ToArray();
        var panel=MessageList.ItemsPanelRoot as ItemsStackPanel;
        if(!animationsEnabled||panel is null||actual.Length==0)
        {
            foreach(var item in containers)item.Container!.Opacity=1;
            return;
        }

        var first=actual.Min(item=>item.Index);
        var last=actual.Max(item=>item.Index);
        var appendedFrom=(_viewModel?.Messages.Count??0)-containers.Length;
        var visible=first>=appendedFrom&&last>=panel.FirstVisibleIndex&&first<=panel.LastVisibleIndex;
        if(!visible)
        {
            foreach(var item in containers)item.Container!.Opacity=1;
            return;
        }

        var compositor=ElementCompositionPreview.GetElementVisual(actual[0].Container!).Compositor;
        var easing=compositor.CreateCubicBezierEasingFunction(new Vector2(0.1f,0.9f),new Vector2(0.2f,1f));
        var duration=TimeSpan.FromMilliseconds(160);
        foreach(var item in actual)
        {
            var container=item.Container!;
            container.Opacity=1;
            ElementCompositionPreview.SetIsTranslationEnabled(container,true);
            var visual=ElementCompositionPreview.GetElementVisual(container);
            visual.Opacity=1;
            visual.Scale=Vector3.One;
            visual.CenterPoint=new Vector3(item.Row.Value.IsOutgoing?(float)container.ActualWidth:0,(float)container.ActualHeight,0);

            var rise=compositor.CreateScalarKeyFrameAnimation();
            rise.InsertKeyFrame(0,item.Kind==MessageEntranceKind.LocalSend?6:4);
            rise.InsertKeyFrame(1,0,easing);
            rise.Duration=duration;
            visual.StartAnimation("Translation.Y",rise);

            if(item.Kind==MessageEntranceKind.LocalSend)
            {
                var scale=compositor.CreateVector3KeyFrameAnimation();
                scale.InsertKeyFrame(0,new Vector3(0.985f,0.985f,1));
                scale.InsertKeyFrame(1,Vector3.One,easing);
                scale.Duration=duration;
                visual.StartAnimation("Scale",scale);
            }
        }
    }

    private void ShowSettingsSection(string section)
    {
        _currentSettingsSection = section;
        if (DetailFrame.Content is SettingsPage settings)
        {
            settings.ShowSection(section);
            return;
        }
        var context = new ShellNavigationContext(this, null, section);
        DetailFrame.Navigate(typeof(SettingsPage), context, new DrillInNavigationTransitionInfo());
    }

    public void OpenHiddenContacts()
    {
        DetailFrame.Navigate(typeof(HiddenItemsPage), HiddenItemsSource.Contacts(this),ForwardTransition());
    }

    public void OpenThirdPartyNotices()=>DetailFrame.Navigate(typeof(ThirdPartyNoticesPage),new ShellNavigationContext(this,null,"about"),ForwardTransition());

    public void OpenHiddenMessages()=>DetailFrame.Navigate(typeof(HiddenItemsPage), HiddenItemsSource.Messages(this),ForwardTransition());

    public void GoBackInDetail()
    {
        if(DetailFrame.CanGoBack)
        {
            DetailFrame.GoBack(new SlideNavigationTransitionInfo{Effect=SlideNavigationTransitionEffect.FromLeft});
            if(DetailFrame.Content is SettingsPage settings)
                settings.ShowSection(_currentSettingsSection, animate: false);
        }
        else ShowSettingsSection(_currentSettingsSection);
    }

    private void SidebarSettingsButton_Click(object sender, RoutedEventArgs e) => OpenSettings();

    private void ConversationMoreButton_Click(object sender, RoutedEventArgs e)
    {
        if (_viewModel?.SelectedChat is not { } chat) return;
        ConversationPane.Visibility = Visibility.Collapsed;
        UpdateConversationViewed();
        DetailFrame.Visibility = Visibility.Visible;
        DetailFrame.Navigate(typeof(ConversationDetailsPage), new ShellNavigationContext(this, chat), new DrillInNavigationTransitionInfo());
    }

    public async Task OpenChatAsync(string chatId, long? notificationThrough = null)
    {
        if(_viewModel is null)return;
        ExitDetailMode();
        var chat=_viewModel.Chats.FirstOrDefault(item=>string.Equals(item.Id,chatId,StringComparison.OrdinalIgnoreCase)||(item.RouteIds?.Contains(chatId,StringComparer.OrdinalIgnoreCase)??false));
        if(chat is null)return;
        ChatList.SelectedItem=chat;
        await SelectChatAsync(chat, notificationThrough.HasValue ? chatId : null, notificationThrough);
    }

    public void ExitDetailMode()
    {
        var wasInSettings = SettingsSidebar.Visibility == Visibility.Visible;
        var wasInDetail = DetailFrame.Visibility == Visibility.Visible;
        ConversationPane.Visibility = Visibility.Visible;
        DetailFrame.BackStack.Clear();
        DetailFrame.Content = null;
        DetailFrame.Visibility = Visibility.Collapsed;
        SettingsSidebar.Visibility = Visibility.Collapsed;
        ChatSidebar.Visibility = Visibility.Visible;
        SettingsNavigationList.SelectedItem = null;
        if (wasInSettings)
        {
            PlayFluentEntrance(ChatSidebar, fromX: -20f, fromY: 0f);
            PlayFluentEntrance(ConversationPane, fromX: -16f, fromY: 0f);
        }
        else if (wasInDetail)
        {
            PlayFluentEntrance(ConversationPane, fromX: -12f, fromY: 0f);
        }
        UpdateConversationViewed();
    }

    private static void PlayFluentEntrance(UIElement element, float fromX, float fromY)
    {
        ElementCompositionPreview.SetIsTranslationEnabled(element, true);
        var visual = ElementCompositionPreview.GetElementVisual(element);
        visual.StopAnimation("Translation");
        visual.StopAnimation("Opacity");
        bool animationsEnabled;
        try { animationsEnabled = new UISettings().AnimationsEnabled; }
        catch { animationsEnabled = false; }
        if (!animationsEnabled)
        {
            visual.Properties.InsertVector3("Translation", Vector3.Zero);
            visual.Opacity = 1f;
            return;
        }

        var compositor = visual.Compositor;
        var easing = compositor.CreateCubicBezierEasingFunction(new Vector2(0.1f, 0.9f), new Vector2(0.2f, 1.0f));

        var translation = compositor.CreateVector3KeyFrameAnimation();
        translation.InsertKeyFrame(0f, new Vector3(fromX, fromY, 0f));
        translation.InsertKeyFrame(1f, Vector3.Zero, easing);
        translation.Duration = TimeSpan.FromMilliseconds(220);

        var opacity = compositor.CreateScalarKeyFrameAnimation();
        opacity.InsertKeyFrame(0f, 0f);
        opacity.InsertKeyFrame(1f, 1f, easing);
        opacity.Duration = TimeSpan.FromMilliseconds(160);

        visual.Properties.InsertVector3("Translation", Vector3.Zero);
        visual.Opacity = 1f;
        visual.StartAnimation("Translation", translation);
        visual.StartAnimation("Opacity", opacity);
    }

    public void NavigateToConnection()
    {
        ExitDetailMode();
        App.ShowConnectionWindow();
    }

    /// <summary>Stops the realtime loop and timers when the chat window closes.</summary>
    public async Task ShutdownAsync()
    {
        SaveCurrentScrollPosition();
        _scrollSaveTimer.Stop();
        if (_shutDown) return; _shutDown = true;
        AppUpdateService.StateChanged -= AppUpdateService_StateChanged;
        AppServices.Current.Localization.LanguageChanged -= Localization_LanguageChanged;
        _globalSearchCts?.Cancel(); _globalSearchCts?.Dispose(); _globalSearchCts = null;
        ClearStagedAttachments();
        StopVoicePreview();
        DiscardRecordedVoiceFile();
        _chatSelectionAnimation.Dispose();
        _settingsSelectionAnimation.Dispose();
        _hideUndoTimer.Stop(); _undoAction = null; HideUndoFlyout.Hide();
        _timestampTimer.Stop();
        _voiceTimer.Stop();
        _voiceRecorder.Dispose();
        AppServices.Current.Appearance.AppearanceChanged -= Appearance_AppearanceChanged;
        Controls.MessageBubble.ReplyJumpRequested -= OnReplyJumpRequested;
        Controls.MessageBubble.RetryRequested -= OnRetryRequested;
        Controls.MessageBubble.ScreenEffectRequested -= OnScreenEffectRequested;
        Controls.MessageBubble.MediaViewerRequested -= OnMediaViewerRequested;
        if(_messageScroller is not null){_messageScroller.ViewChanged-=MessageScroller_ViewChanged;_messageScroller=null;}
        if (_viewModel is { } viewModel)
        {
            _viewModel = null;
            viewModel.StateChanged -= ViewModel_StateChanged;
            viewModel.RealtimeChanged -= ViewModel_RealtimeChanged;
            viewModel.DiagnosticsChanged -= ViewModel_DiagnosticsChanged;
            viewModel.TaskbarUnreadChanged -= ViewModel_TaskbarUnreadChanged;
            viewModel.Chats.Mutated -= ChatRows_Mutated;
            viewModel.Messages.CollectionChanged -= Messages_CollectionChanged;
            await viewModel.DisposeAsync();
        }
    }

    /// <summary>Scrolls to (and briefly flashes) the message a reply or search hit points at.</summary>
    private async void OnReplyJumpRequested(object? sender, string target) => await JumpToMessageAsync(target);

    public async Task JumpToMessageAsync(string target)
    {
        if (_viewModel is null || string.IsNullOrWhiteSpace(target)) return;
        MessageRow? FindRow() => _viewModel.Messages.FirstOrDefault(item =>
            !item.Value.IsSeparator
            && (string.Equals(item.Value.Id, target, StringComparison.OrdinalIgnoreCase)
                || string.Equals(ThreadPresentation.NormalizeTarget(item.Value.Id), target, StringComparison.OrdinalIgnoreCase)));
        var row = FindRow();
        if (row is null)
        {
            if (await _viewModel.LoadAroundMessageAsync(target))
            {
                row = FindRow();
            }
        }
        if (row is null)
        {
            var l = AppServices.Current.Localization;
            await ShowSendErrorAsync(l["quotedNotLoaded"]);
            return;
        }
        MessageList.ScrollIntoView(row, ScrollIntoViewAlignment.Default);
        MessageList.UpdateLayout();
        await Task.Delay(140);
        RevealMessageBelowContactBar(row);
        if (MessageList.ContainerFromItem(row) is UIElement container)
        {
            container.Opacity = 0.35;
            await Task.Delay(160);
            container.Opacity = 1;
            await Task.Delay(140);
            container.Opacity = 0.55;
            await Task.Delay(160);
            container.Opacity = 1;
        }
    }

    private void OnScreenEffectRequested(object? sender, string effectId) => PlayScreenEffect(effectId);

    private async void OnMediaViewerRequested(object? sender, (Message Message, Attachment Attachment) args)
    {
        if (XamlRoot is null) return;
        var routes = _viewModel?.SelectedChat?.RouteIds;
        try { await Services.MediaViewerService.ShowAsync(XamlRoot, args.Message, args.Attachment, routes); }
        catch { }
    }

    /// <summary>
    /// Lightweight port of the Flutter screen send effects: an emoji particle
    /// shower over the conversation area (the full CustomPainter systems are
    /// not reproduced).
    /// </summary>
    private void PlayScreenEffect(string effectId)
    {
        var width = EffectCanvas.ActualWidth;
        var height = EffectCanvas.ActualHeight;
        if (width < 10 || height < 10) return;
        var rising = effectId.Contains("Heart", StringComparison.OrdinalIgnoreCase)
            || effectId.Contains("HappyBirthday", StringComparison.OrdinalIgnoreCase);
        var emoji = effectId switch
        {
            _ when effectId.Contains("Confetti", StringComparison.OrdinalIgnoreCase) => "🎉",
            _ when effectId.Contains("Heart", StringComparison.OrdinalIgnoreCase) => "❤️",
            _ when effectId.Contains("HappyBirthday", StringComparison.OrdinalIgnoreCase) => "🎈",
            _ when effectId.Contains("Fireworks", StringComparison.OrdinalIgnoreCase) => "🎆",
            _ when effectId.Contains("Lasers", StringComparison.OrdinalIgnoreCase) => "⚡",
            _ when effectId.Contains("Spotlight", StringComparison.OrdinalIgnoreCase) => "💡",
            _ when effectId.Contains("Echo", StringComparison.OrdinalIgnoreCase) => "💬",
            _ => "✨",
        };
        var random = new Random();
        var storyboard = new Microsoft.UI.Xaml.Media.Animation.Storyboard();
        for (var i = 0; i < 32; i++)
        {
            var particle = new TextBlock { Text = emoji, FontSize = random.Next(14, 30), Opacity = 0 };
            var transform = new Microsoft.UI.Xaml.Media.TranslateTransform();
            particle.RenderTransform = transform;
            Canvas.SetLeft(particle, random.NextDouble() * width);
            Canvas.SetTop(particle, rising ? height + 20 : -30);
            EffectCanvas.Children.Add(particle);
            var travel = (height + 60) * (rising ? -1 : 1);
            var duration = random.Next(1300, 2400);
            var begin = TimeSpan.FromMilliseconds(random.Next(0, 450));
            var fall = new Microsoft.UI.Xaml.Media.Animation.DoubleAnimation
            {
                From = 0,
                To = travel,
                BeginTime = begin,
                Duration = new Duration(TimeSpan.FromMilliseconds(duration)),
            };
            Microsoft.UI.Xaml.Media.Animation.Storyboard.SetTarget(fall, transform);
            Microsoft.UI.Xaml.Media.Animation.Storyboard.SetTargetProperty(fall, "Y");
            storyboard.Children.Add(fall);
            var fade = new Microsoft.UI.Xaml.Media.Animation.DoubleAnimationUsingKeyFrames { BeginTime = begin };
            fade.KeyFrames.Add(new Microsoft.UI.Xaml.Media.Animation.LinearDoubleKeyFrame { KeyTime = TimeSpan.Zero, Value = 0 });
            fade.KeyFrames.Add(new Microsoft.UI.Xaml.Media.Animation.LinearDoubleKeyFrame { KeyTime = TimeSpan.FromMilliseconds(180), Value = 1 });
            fade.KeyFrames.Add(new Microsoft.UI.Xaml.Media.Animation.LinearDoubleKeyFrame { KeyTime = TimeSpan.FromMilliseconds(Math.Max(200, duration - 280)), Value = 1 });
            fade.KeyFrames.Add(new Microsoft.UI.Xaml.Media.Animation.LinearDoubleKeyFrame { KeyTime = TimeSpan.FromMilliseconds(duration), Value = 0 });
            Microsoft.UI.Xaml.Media.Animation.Storyboard.SetTarget(fade, particle);
            Microsoft.UI.Xaml.Media.Animation.Storyboard.SetTargetProperty(fade, "Opacity");
            storyboard.Children.Add(fade);
        }
        storyboard.Completed += (_, _) => EffectCanvas.Children.Clear();
        storyboard.Begin();
    }

    /// <summary>Re-fetches the chat list (used after toggling the offline test contact).</summary>
    public async Task RefreshChatListAsync()
    {
        if (_viewModel is null) return;
        var selectedBefore = _viewModel.SelectedChat;
        await _viewModel.ReloadChatsAsync();
        if (selectedBefore is not null && _viewModel.SelectedChat is null)
        {
            ChatList.SelectedItem = null;
            var l = AppServices.Current.Localization;
            ThreadTitle.Text = l["selectConversation"];
            ThreadSubtitle.Text = string.Empty;
            ThreadAvatar.DisplayName = string.Empty;
            ThreadAvatar.ProfilePicture = null;
            EmptyState.Visibility = Visibility.Visible;
            UpdateComposerActions();
        }
    }

    public IReadOnlyList<ChatSummary> GetContactRoutes(ChatSummary chat)=>_viewModel?.GetContactRoutes(chat)??[];

    public async Task RefreshContactsAsync()
    {
        if(_viewModel is null)return;await _viewModel.RefreshContactsAsync();
        if(_viewModel.SelectedChat is{} chat)
        {
            ChatList.SelectedItem=_viewModel.Chats.FirstOrDefault(row=>row.ListKey==chat.ListKey);
            ThreadAvatar.DisplayName=chat.Title;ThreadAvatar.ProfilePicture=Ui.Image(chat.AvatarPath);ThreadTitle.Text=chat.Title;
            UpdateComposerActions();
        }
    }

    public int HiddenChatCount=>_viewModel?.HiddenChatCount??0;
    public int HiddenMessageCount=>_viewModel?.HiddenMessageCount??0;
    internal ChatSummary? ChatForMessage(string route) => _viewModel?.ChatForMessage(route);
    public IReadOnlyList<ChatSummary> HiddenChats=>_viewModel?.HiddenChats??[];
    public async Task<int> RestoreHiddenChatsAsync(IEnumerable<string> chatIds)=>_viewModel is null?0:await _viewModel.RestoreHiddenChatsAsync(chatIds);
    public Task<IReadOnlyList<Message>> GetHiddenMessagesAsync()=>_viewModel?.GetHiddenMessagesAsync()??Task.FromResult<IReadOnlyList<Message>>([]);
    public async Task<int> RestoreHiddenMessagesAsync(IEnumerable<string> messageIds)=>_viewModel is null?0:await _viewModel.RestoreHiddenMessagesAsync(messageIds);

    private void ShowConversationPane()
    {
        if (SettingsSidebar.Visibility == Visibility.Visible) return;
        DetailFrame.BackStack.Clear();
        DetailFrame.Content = null;
        DetailFrame.Visibility = Visibility.Collapsed;
        ConversationPane.Visibility = Visibility.Visible;
        UpdateConversationViewed();
    }

    public async Task RefreshAppearanceAsync()
    {
        await AppServices.Current.Appearance.InitializeAsync(forceReload: true);
        ApplyChatAppearance();
        Controls.MessageBubble.RefreshAppearance();
        Controls.FlagEmojiTextRenderer.RefreshAttachedTargets();
        await RefreshContactsAsync();
    }

    private void Appearance_AppearanceChanged(object? sender, EventArgs e)
    {
        if (!DispatcherQueue.HasThreadAccess)
        {
            DispatcherQueue.TryEnqueue(ApplyChatAppearance);
            return;
        }
        ApplyChatAppearance();
    }

    private string? _appliedBackgroundKey;

    private void ApplyChatAppearance()
    {
        ChatBackgroundImage.Stretch = AppServices.Current.Appearance.ChatBackgroundStretch;
        var path = AppServices.Current.Appearance.ChatBackgroundPath;
        var hasBackground = !string.IsNullOrWhiteSpace(path) && File.Exists(path);
        // A picked image is always copied to the same file name, so the write
        // time tells a new image from a plain appearance refresh — changing the
        // bubble colour no longer reloads (and flashes) the background.
        var key = hasBackground ? $"{path}|{File.GetLastWriteTimeUtc(path!).Ticks}" : null;
        if (key != _appliedBackgroundKey)
        {
            _appliedBackgroundKey = key;
            ChatBackgroundImage.Source = hasBackground
                ? new BitmapImage { CreateOptions = BitmapCreateOptions.IgnoreImageCache, UriSource = new Uri(path!, UriKind.Absolute) }
                : null;
        }
        SetChatBackgroundVisibility(hasBackground);
        MicaGo.App.Services.ChatSurfaceBrushes.Apply(solid: hasBackground);
        Controls.MessageBubble.RefreshAppearance();
        Controls.FlagEmojiTextRenderer.RefreshAttachedTargets();
    }

    private void SetChatBackgroundVisibility(bool hasBackground)
    {
        var visibility = hasBackground ? Visibility.Visible : Visibility.Collapsed;
        ChatBackgroundImage.Visibility = visibility;
        ChatBackgroundScrim.Visibility = visibility;
        ContactBarAcrylicLayer.Visibility = visibility;
        ContactBarMicaLayer.Visibility = hasBackground ? Visibility.Collapsed : Visibility.Visible;
        Grid.SetRow(MessageCanvas, hasBackground ? 0 : 1);
        Grid.SetRowSpan(MessageCanvas, hasBackground ? 2 : 1);
        ContactBarSpacer.Height = hasBackground ? ContactBar.ActualHeight : 0;
    }

    private void ContactBar_SizeChanged(object sender, SizeChangedEventArgs e)
    {
        if (ContactBarAcrylicLayer.Visibility == Visibility.Visible)
            ContactBarSpacer.Height = e.NewSize.Height;
    }

    private void RevealMessageBelowContactBar(MessageRow row)
    {
        if (ContactBarSpacer.Height <= 0 || _messageScroller is null ||
            MessageList.ContainerFromItem(row) is not FrameworkElement container) return;
        var top = container.TransformToVisual(MessageList).TransformPoint(new Windows.Foundation.Point()).Y;
        var inset = ContactBarSpacer.Height + MessageList.Padding.Top;
        if (top < inset)
            _messageScroller.ChangeView(null, Math.Max(0, _messageScroller.VerticalOffset + top - inset), null, true);
    }

    private static SlideNavigationTransitionInfo ForwardTransition() => new() { Effect = SlideNavigationTransitionEffect.FromRight };

    private void RestoreSidebarWidth(string? rawRatio)
    {
        if (double.TryParse(rawRatio, NumberStyles.Float, CultureInfo.InvariantCulture, out var ratio)
            && double.IsFinite(ratio)
            && ratio > 0)
        {
            _preferredSidebarRatio = ratio;
        }
        else
        {
            var defaultWidth = ShellRoot.ActualWidth >= 1500 ? 380 : ShellRoot.ActualWidth >= 1100 ? 340 : 300;
            _preferredSidebarRatio = defaultWidth / Math.Max(1, ShellRoot.ActualWidth);
        }

        ApplyPreferredSidebarWidth();
    }

    private void ShellRoot_SizeChanged(object sender, SizeChangedEventArgs e)
    {
        if (_preferredSidebarRatio.HasValue) ApplyPreferredSidebarWidth();
    }

    private void ApplyPreferredSidebarWidth()
    {
        var desired = ShellRoot.ActualWidth * _preferredSidebarRatio.GetValueOrDefault();
        SidebarColumn.Width = new GridLength(ClampSidebarWidth(desired));
    }

    private double ClampSidebarWidth(double width)
    {
        var availableMaximum = Math.Max(SidebarColumn.MinWidth, ShellRoot.ActualWidth - MinimumDetailWidth);
        return Math.Clamp(width, SidebarColumn.MinWidth, Math.Min(SidebarColumn.MaxWidth, availableMaximum));
    }

    private void SidebarResizeGrip_PointerPressed(object sender, PointerRoutedEventArgs e)
    {
        if (sender is not UIElement grip) return;
        _isSidebarDragging = true;
        _sidebarWidthBeforeDrag = SidebarColumn.ActualWidth;
        _sidebarPointerStartX = e.GetCurrentPoint(ShellRoot).Position.X;
        grip.CapturePointer(e.Pointer);
        e.Handled = true;
    }

    private void SidebarResizeGrip_PointerMoved(object sender, PointerRoutedEventArgs e)
    {
        if (!_isSidebarDragging) return;
        var delta = e.GetCurrentPoint(ShellRoot).Position.X - _sidebarPointerStartX;
        var width = ClampSidebarWidth(_sidebarWidthBeforeDrag + delta);
        SidebarColumn.Width = new GridLength(width);
        _preferredSidebarRatio = width / Math.Max(1, ShellRoot.ActualWidth);
        e.Handled = true;
    }

    private async void SidebarResizeGrip_PointerReleased(object sender, PointerRoutedEventArgs e)
    {
        if (!_isSidebarDragging) return;
        _isSidebarDragging = false;
        if (sender is UIElement grip) grip.ReleasePointerCapture(e.Pointer);

        var ratio = SidebarColumn.ActualWidth / Math.Max(1, ShellRoot.ActualWidth);
        _preferredSidebarRatio = ratio;
        await AppServices.Current.Cache.SetSettingAsync(SidebarWidthRatioKey, ratio.ToString("R", CultureInfo.InvariantCulture));
        e.Handled = true;
    }

    private void SidebarResizeGrip_PointerCanceled(object sender, PointerRoutedEventArgs e) => CancelSidebarResize(e);

    private void SidebarResizeGrip_PointerCaptureLost(object sender, PointerRoutedEventArgs e) => CancelSidebarResize(e);

    private void CancelSidebarResize(PointerRoutedEventArgs e)
    {
        if (!_isSidebarDragging) return;
        _isSidebarDragging = false;
        SidebarColumn.Width = new GridLength(ClampSidebarWidth(_sidebarWidthBeforeDrag));
        _preferredSidebarRatio = SidebarColumn.ActualWidth / Math.Max(1, ShellRoot.ActualWidth);
        e.Handled = true;
    }
    private async void SendButton_Click(object sender, RoutedEventArgs e) => await SendCurrentTextAsync();
    private async void Composer_KeyDown(object sender, KeyRoutedEventArgs e)
    {
        // Ignore IME-processed Enter (VK_PROCESSKEY / active candidate bar) and modified shortcuts.
        if (e.Key != VirtualKey.Enter || e.OriginalKey != VirtualKey.Enter || _imeCandidateOpen) return;
        var shift = (InputKeyboardSource.GetKeyStateForCurrentThread(VirtualKey.Shift) & CoreVirtualKeyStates.Down) != 0;
        var ctrl = (InputKeyboardSource.GetKeyStateForCurrentThread(VirtualKey.Control) & CoreVirtualKeyStates.Down) != 0;
        var alt = (InputKeyboardSource.GetKeyStateForCurrentThread(VirtualKey.Menu) & CoreVirtualKeyStates.Down) != 0;
        if (shift || ctrl || alt) return;
        e.Handled = true;
        if (e.KeyStatus.RepeatCount > 1) return;
        await SendCurrentTextAsync();
    }
    private void Composer_TextChanged(object sender, TextChangedEventArgs e) => UpdateComposerActions();

    private async Task ShowSendErrorAsync(string message)
    {
        var l=AppServices.Current.Localization;
        await new ContentDialog{Title=l["sendFailed"],Content=message,CloseButtonText=l["close"],XamlRoot=XamlRoot,RequestedTheme=ActualTheme}.ShowAsync();
    }
    private void Thread_DragOver(object sender,DragEventArgs e)
    {
        if(e.Handled)return;
        if(_viewModel?.SelectedChat is not{CanSendAttachments:true}||!(e.DataView.Contains(StandardDataFormats.StorageItems)||e.DataView.Contains(StandardDataFormats.Bitmap)))return;
        e.AcceptedOperation=DataPackageOperation.Copy;e.Handled=true;
        e.DragUIOverride.Caption=AppServices.Current.Localization["sendAttachments"];
    }
    private async void Thread_Drop(object sender,DragEventArgs e)
    {
        if(e.Handled)return;
        var target=_viewModel?.SelectedChat?.ListKey;if(target is null)return;
        var deferral=e.GetDeferral();e.Handled=true;
        try {await StageDataPackageAsync(e.DataView,target);}
        catch(Exception error){await ShowSendErrorAsync(error.Message);}
        finally{deferral.Complete();}
    }

    private async void Composer_Paste(object sender,TextControlPasteEventArgs e)
    {
        DataPackageView package;try{package=Clipboard.GetContent();}catch{return;}
        if(!package.Contains(StandardDataFormats.StorageItems)&&!package.Contains(StandardDataFormats.Bitmap))return;
        var target=_viewModel?.SelectedChat?.ListKey;if(target is null)return;e.Handled=true;
        try{await StageDataPackageAsync(package,target);}catch(Exception error){await ShowSendErrorAsync(error.Message);}
    }

    // Unpackaged WinUI 3 apps have no MSIX package identity, so ApplicationData.Current
    // throws 0x80073D54. Stage pasted/dropped virtual items under %TEMP%\micaGO-paste instead.
    private static async Task<StorageFolder> GetPasteTempFolderAsync()
    {
        var directory = Path.Combine(Path.GetTempPath(), "micaGO-paste");
        Directory.CreateDirectory(directory);
        return await StorageFolder.GetFolderFromPathAsync(directory);
    }

    private async Task StageDataPackageAsync(DataPackageView package,string target)
    {
        var entries=new List<(string Path, bool IsTemp)>();
        StorageFolder? tempFolder = null;
        if(package.Contains(StandardDataFormats.StorageItems))foreach(var file in (await package.GetStorageItemsAsync()).OfType<StorageFile>()) {
            if(!string.IsNullOrWhiteSpace(file.Path)){entries.Add((file.Path, false));continue;}
            tempFolder ??= await GetPasteTempFolderAsync();
            var copied=await file.CopyAsync(tempFolder,file.Name,NameCollisionOption.GenerateUniqueName);
            entries.Add((copied.Path, true));
        }
        if(entries.Count==0&&package.Contains(StandardDataFormats.Bitmap)) {
            var bitmap=await package.GetBitmapAsync();
            using var source=await bitmap.OpenReadAsync();
            var decoder=await BitmapDecoder.CreateAsync(source);
            var alphaMode=decoder.BitmapAlphaMode==BitmapAlphaMode.Ignore?BitmapAlphaMode.Ignore:BitmapAlphaMode.Straight;
            var pixels=await decoder.GetPixelDataAsync(
                BitmapPixelFormat.Bgra8,
                alphaMode,
                new BitmapTransform(),
                ExifOrientationMode.RespectExifOrientation,
                ColorManagementMode.DoNotColorManage);
            var dpiX=decoder.DpiX>0?decoder.DpiX:96.0;
            var dpiY=decoder.DpiY>0?decoder.DpiY:96.0;
            tempFolder ??= await GetPasteTempFolderAsync();
            var file=await tempFolder.CreateFileAsync($"micaGO-paste-{Guid.NewGuid():N}.png",CreationCollisionOption.GenerateUniqueName);
            try {
                using var destination=await file.OpenAsync(FileAccessMode.ReadWrite);
                var encoder=await BitmapEncoder.CreateAsync(BitmapEncoder.PngEncoderId,destination);
                encoder.SetPixelData(
                    BitmapPixelFormat.Bgra8,
                    alphaMode,
                    decoder.OrientedPixelWidth,
                    decoder.OrientedPixelHeight,
                    dpiX,
                    dpiY,
                    pixels.DetachPixelData());
                await encoder.FlushAsync();
            }
            catch {
                TryDeleteTempFile(file.Path);
                throw;
            }
            entries.Add((file.Path, true));
        }
        if(_viewModel?.SelectedChat?.ListKey!=target)
        {
            foreach(var (path, isTemp) in entries) if(isTemp) TryDeleteTempFile(path);
            return;
        }
        if(entries.Count>0) await StageComposerAttachmentsAsync(entries);
    }

    private async Task StageComposerAttachmentsAsync(IReadOnlyList<(string Path, bool IsTemp)> entries)
    {
        if(_viewModel?.SelectedChat is null||entries.Count==0)return;
        var rejected=new List<string>();
        foreach(var (path, isTemp) in entries)
        {
            long size = 0;
            try
            {
                var info = new FileInfo(path);
                if (!info.Exists) continue;
                size = info.Length;
                if(size>MessageSemantics.MaxOutgoingAttachmentBytes)
                {
                    rejected.Add(Path.GetFileName(path));
                    if (isTemp) TryDeleteTempFile(path);
                    continue;
                }
            }
            catch(IOException){ continue; }
            catch(UnauthorizedAccessException){ continue; }
            var staged = new StagedAttachmentItem(Guid.NewGuid().ToString("N"), path, Path.GetFileName(path), size, isTemp);
            _stagedAttachments.Add(staged);
            if (staged.IsImage) _ = LoadStagedThumbnailAsync(staged);
        }
        if(rejected.Count>0)
        {
            var l=AppServices.Current.Localization;
            await ShowSendErrorAsync(string.Format(CultureInfo.CurrentCulture,l["attachmentTooLarge"],rejected[0]));
        }
        RefreshStagedAttachmentsUi();
        UpdateComposerActions();
    }

    private static async Task LoadStagedThumbnailAsync(StagedAttachmentItem item)
    {
        try
        {
            var file = await StorageFile.GetFileFromPathAsync(item.FilePath);
            using var stream = await file.OpenAsync(FileAccessMode.Read);
            var bitmap = new BitmapImage { DecodePixelWidth = 128 };
            await bitmap.SetSourceAsync(stream);
            item.Thumbnail = bitmap;
        }
        catch { }
    }

    private void RefreshStagedAttachmentsUi()
    {
        var count = _stagedAttachments.Count;
        StagedAttachmentsBorder.Visibility = count > 0 ? Visibility.Visible : Visibility.Collapsed;
        if (count > 0)
        {
            var totalBytes = _stagedAttachments.Sum(item => item.Size);
            var sizeLabel = Attachment.FormatCompactBytes(totalBytes);
            StagedSummaryText.Text = string.IsNullOrEmpty(sizeLabel) ? $"{count}" : $"{count} · {sizeLabel}";
        }
    }

    private void RemoveStagedAttachment_Click(object sender, RoutedEventArgs e)
    {
        if (sender is not Button { Tag: string id }) return;
        var existing = _stagedAttachments.FirstOrDefault(item => item.Id == id);
        if (existing is null) return;
        _stagedAttachments.Remove(existing);
        if (existing.IsTemp) TryDeleteTempFile(existing.FilePath);
        RefreshStagedAttachmentsUi();
        UpdateComposerActions();
    }

    private void ClearStagedButton_Click(object sender, RoutedEventArgs e) => ClearStagedAttachments();

    private void ClearStagedAttachments(bool keepTempFiles = false)
    {
        if (_stagedAttachments.Count == 0) return;
        if (!keepTempFiles)
        {
            foreach (var item in _stagedAttachments)
                if (item.IsTemp) TryDeleteTempFile(item.FilePath);
        }
        _stagedAttachments.Clear();
        RefreshStagedAttachmentsUi();
        UpdateComposerActions();
    }

    private static void TryDeleteTempFile(string path)
    {
        try { if (File.Exists(path)) File.Delete(path); }
        catch (IOException) { }
        catch (UnauthorizedAccessException) { }
    }

    private async Task SendComposerAttachmentsAsync(IReadOnlyList<(string Path, bool IsTemp)> entries)
    {
        if(_viewModel?.SelectedChat is null||entries.Count==0)return;
        _keepingMessageBottom=true;
        try
        {
            await _viewModel.SendAttachmentsAsync(entries.Select(e => e.Path).ToArray());
            UpdateThreadSubtitle();
        }
        finally
        {
            _keepingMessageBottom=false;
            foreach(var (path, isTemp) in entries) if(isTemp) TryDeleteTempFile(path);
        }
    }

    private void UpdateComposerActions()
    {
        var selectedChat = _viewModel?.SelectedChat;
        var canSend = selectedChat?.CanSendText == true;
        var canAttach = selectedChat?.CanSendAttachments == true;
        Composer.IsEnabled = canSend;
        var l = AppServices.Current.Localization;
        var placeholder = ThreadPresentation.ComposerPlaceholderForService(
            selectedChat?.ServiceLabel,
            l["composerSms"],
            l["message"]);
        Composer.PlaceholderText = selectedChat is null ? l["message"] : (canSend ? placeholder : "—");
        var hasText = !string.IsNullOrWhiteSpace(Composer.Text);
        var hasStaged = _stagedAttachments.Count > 0;
        SendButton.IsEnabled = (canSend && hasText) || (canAttach && hasStaged);
        RecordVoiceItem.IsEnabled = canAttach;
        AttachFilesItem.IsEnabled = canAttach;
        AttachButton.IsEnabled = canAttach;
        EmojiButton.IsEnabled = canSend;
    }

    private void EmojiButton_Click(object sender, RoutedEventArgs e)
    {
        if (!Composer.IsEnabled) return;
        Composer.Focus(FocusState.Programmatic);
        var shown = false;
        try
        {
            shown = CoreInputView.GetForCurrentView().TryShow(CoreInputViewKind.Emoji);
        }
        catch
        {
            // WinUI desktop sessions do not always expose a CoreInputView.
        }
        if (!shown) ShowSystemEmojiShortcut();
    }

    private static void ShowSystemEmojiShortcut()
    {
        var inputs = new[]
        {
            KeyboardInput(VirtualKeyLeftWindows, keyUp: false),
            KeyboardInput(VirtualKeyOemPeriod, keyUp: false),
            KeyboardInput(VirtualKeyOemPeriod, keyUp: true),
            KeyboardInput(VirtualKeyLeftWindows, keyUp: true),
        };
        _ = SendInput((uint)inputs.Length, inputs, Marshal.SizeOf<Input>());
    }

    private static Input KeyboardInput(ushort virtualKey, bool keyUp) => new()
    {
        Type = InputKeyboard,
        Union = new InputUnion
        {
            Keyboard = new KeyboardInputData
            {
                VirtualKey = virtualKey,
                Flags = keyUp ? KeyEventKeyUp : 0,
            },
        },
    };

    [DllImport("user32.dll", SetLastError = true)]
    private static extern uint SendInput(uint inputCount, Input[] inputs, int inputSize);

    [StructLayout(LayoutKind.Sequential)]
    private struct Input
    {
        public uint Type;
        public InputUnion Union;
    }

    [StructLayout(LayoutKind.Explicit)]
    private struct InputUnion
    {
        [FieldOffset(0)] public MouseInputData Mouse;
        [FieldOffset(0)] public KeyboardInputData Keyboard;
        [FieldOffset(0)] public HardwareInputData Hardware;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct MouseInputData
    {
        public int X;
        public int Y;
        public uint MouseData;
        public uint Flags;
        public uint Time;
        public UIntPtr ExtraInfo;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct KeyboardInputData
    {
        public ushort VirtualKey;
        public ushort ScanCode;
        public uint Flags;
        public uint Time;
        public UIntPtr ExtraInfo;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct HardwareInputData
    {
        public uint Message;
        public ushort ParameterLow;
        public ushort ParameterHigh;
    }

    private async Task SendCurrentTextAsync()
    {
        if (_viewModel is null) return;
        var text = Composer.Text.Trim();
        var staged = _stagedAttachments.Select(item => (item.FilePath, item.IsTemp)).ToArray();
        if (string.IsNullOrEmpty(text) && staged.Length == 0) return;

        if (!string.IsNullOrEmpty(text)) Composer.Text = string.Empty;
        if (staged.Length > 0) ClearStagedAttachments(keepTempFiles: true);
        UpdateComposerActions();
        _unreadWhileScrolledUp = 0;
        if (_viewModel.SelectedChat is { } sendingChat)
        {
            _ = _viewModel.SaveScrollPositionAsync(ShellViewModel.ConversationPreferenceKey(sendingChat), null);
        }
        if (MessageList.ItemsPanelRoot is ItemsStackPanel sendPanel)
        {
            sendPanel.ItemsUpdatingScrollMode = ItemsUpdatingScrollMode.KeepLastItemInView;
        }
        UpdateJumpToBottomVisual(0);
        _keepingMessageBottom = true;
        try
        {
            if (_viewModel.IsViewingHistoricalWindow)
            {
                await _viewModel.ReturnToLatestAsync();
            }
            if (staged.Length > 0)
            {
                await SendComposerAttachmentsAsync(staged);
            }
            if (!string.IsNullOrEmpty(text))
            {
                // ItemsStackPanel.KeepLastItemInView owns the append scroll.
                await _viewModel.SendTextAsync(text);
                UpdateThreadSubtitle();
            }
        }
        catch(Exception error){if(!string.IsNullOrEmpty(text)&&string.IsNullOrEmpty(Composer.Text))Composer.Text=text;await ShowSendErrorAsync(error.Message);}
        finally { _keepingMessageBottom = false; }
    }

    private async void AttachFilesItem_Click(object sender, RoutedEventArgs e)
    {
        if (_viewModel?.SelectedChat is null) return;
        var picker = new Windows.Storage.Pickers.FileOpenPicker();
        picker.FileTypeFilter.Add("*");
        var hwnd = WinRT.Interop.WindowNative.GetWindowHandle(App.MainWindow);
        WinRT.Interop.InitializeWithWindow.Initialize(picker, hwnd);
        var target=_viewModel.SelectedChat.ListKey;
        var files = await picker.PickMultipleFilesAsync();
        if (files.Count == 0||_viewModel?.SelectedChat?.ListKey!=target) return;
        try{await StageComposerAttachmentsAsync(files.Select(file=>(file.Path, false)).ToArray());}
        catch(Exception error){await ShowSendErrorAsync(error.Message);}
    }

    private void MessageList_ContextRequested(UIElement sender, ContextRequestedEventArgs e)
    {
        var row = FindMessageRow(e.OriginalSource as DependencyObject);
        if (row is null) return;
        if (e.TryGetPosition(MessageList, out var position)) ShowMessageMenu(row, MessageList, position);
        else if (MessageList.ContainerFromItem(row) is FrameworkElement anchor) ShowMessageMenu(row, anchor);
        else return;
        e.Handled = true;
    }

    private void MessageText_ContextMenuOpening(FrameworkElement sender, ContextMenuEventArgs e)
    {
        if (FindMessageRow(sender) is not { } row) return;
        ShowMessageMenu(row, sender);
        e.Handled = true;
    }

    private static MessageRow? FindMessageRow(DependencyObject? source)
    {
        while (source is not null)
        {
            if (source is FrameworkElement { DataContext: MessageRow row }) return row;
            source = VisualTreeHelper.GetParent(source);
        }
        return null;
    }

    private void MessageList_KeyDown(object sender, KeyRoutedEventArgs e)
    {
        var shift = (InputKeyboardSource.GetKeyStateForCurrentThread(VirtualKey.Shift) & CoreVirtualKeyStates.Down) != 0;
        if (e.Key != VirtualKey.Application && !(e.Key == VirtualKey.F10 && shift)) return;
        var focused = FocusManager.GetFocusedElement(XamlRoot) as DependencyObject;
        var row = FindMessageRow(focused);
        if (row is null || MessageList.ContainerFromItem(row) is not FrameworkElement anchor) return;
        ShowMessageMenu(row, anchor);
        e.Handled = true;
    }

    // F6 changes regions; Escape exits active selection modes; arrows/Tab retain native behavior.
    private async void Shell_KeyDown(object sender, KeyRoutedEventArgs e)
    {
        if (e.Key == VirtualKey.Escape)
        {
            if (_selectMode) { ExitSelectMode(); e.Handled = true; return; }
            if (_chatSelectMode) { ExitChatSelectMode(); e.Handled = true; return; }
        }
        if (e.Key != VirtualKey.F6 || ConversationPane.Visibility != Visibility.Visible) return;
        var reverse = (InputKeyboardSource.GetKeyStateForCurrentThread(VirtualKey.Shift) & CoreVirtualKeyStates.Down) != 0;
        var focused = FocusManager.GetFocusedElement(XamlRoot) as DependencyObject;
        var current = IsInside(focused, MessageList) ? 1 : IsInside(focused, ComposerRegion) ? 2 : 0;
        var next = (current + (reverse ? 2 : 1)) % 3;
        e.Handled = true;
        if (next == 0)
        {
            SearchBox.Focus(FocusState.Keyboard);
            return;
        }
        if (next == 2)
        {
            if (Composer.IsEnabled) Composer.Focus(FocusState.Keyboard);
            else SearchBox.Focus(FocusState.Keyboard);
            return;
        }
        if (_viewModel?.Messages.LastOrDefault() is not { } last)
        {
            MessageList.Focus(FocusState.Keyboard);
            return;
        }
        MessageList.ScrollIntoView(last);
        await Task.Yield();
        if (_shutDown || ConversationPane.Visibility != Visibility.Visible) return;
        MessageList.UpdateLayout();
        if (MessageList.ContainerFromItem(last) is Control item) item.Focus(FocusState.Keyboard);
        else MessageList.Focus(FocusState.Keyboard);
    }

    private static bool IsInside(DependencyObject? element, DependencyObject parent)
    {
        while (element is not null)
        {
            if (ReferenceEquals(element, parent)) return true;
            element = VisualTreeHelper.GetParent(element);
        }
        return false;
    }

    private async void OnRetryRequested(object? sender,Message message)
    {
        if(_viewModel is null)return;
        try{await _viewModel.RetryMessageAsync(message);}catch(Exception error){await ShowSendErrorAsync(error.Message);}
    }
    private void ShowMessageMenu(MessageRow row, FrameworkElement anchor, Windows.Foundation.Point? position = null)
    {
        if (_viewModel is null) return;
        var message=row.Value;
        var menu = new MenuFlyout();
        var visibleText=MessageSemantics.VisibleText(message.Text);
        if(visibleText.Length>0) {
            var copy=new MenuFlyoutItem{Text=AppServices.Current.Localization["copy"], Icon = new FontIcon { Glyph = "\uE8C8" } };
            copy.Click+=(_,_)=>{var package=new DataPackage();package.SetText(visibleText);Clipboard.SetContent(package);};menu.Items.Add(copy);
        }
        if(message.IsPending && message.DeliveryState==MessageDeliveryState.Failed)
        {
            var retry=new MenuFlyoutItem{Text=AppServices.Current.Localization["retry"], Icon = new FontIcon { Glyph = "\uE72C" } };retry.Click+=(_,_)=>OnRetryRequested(this,message);menu.Items.Add(retry);
        }
        if(message.IsPending&&message.DeliveryState==MessageDeliveryState.Sending&&message.Media.Count>0){var cancel=new MenuFlyoutItem{Text=AppServices.Current.Localization["cancelUpload"], Icon = new FontIcon { Glyph = "\uE711" } };cancel.Click+=(_,_)=>_viewModel.CancelAttachmentUpload(message);menu.Items.Add(cancel);}
        if (message.IsOutgoing && !message.IsPending)
        {
            if(_viewModel.ActionCapabilities.CanEdit){var edit = new MenuFlyoutItem { Text = AppServices.Current.Localization["edit"], Icon = new FontIcon { Glyph = "\uE70F" } }; edit.Click += async (_, _) => { var box = new TextBox { Text = message.Text, AcceptsReturn = true }; var dialog = new ContentDialog { Title = AppServices.Current.Localization["edit"], Content = box, PrimaryButtonText = AppServices.Current.Localization["edit"], CloseButtonText = AppServices.Current.Localization["cancel"], XamlRoot = XamlRoot }; if (await dialog.ShowAsync() == ContentDialogResult.Primary) await _viewModel.EditAsync(message, box.Text); }; menu.Items.Add(edit);}
            if(_viewModel.ActionCapabilities.CanRetract){var retract = new MenuFlyoutItem { Text = AppServices.Current.Localization["unsend"], Icon = new FontIcon { Glyph = "\uE7A7" } }; retract.Click += async (_, _) => await _viewModel.RetractAsync(message); menu.Items.Add(retract);}
        }
        if(message.IsPending||_viewModel.ActionCapabilities.CanDelete){var delete = new MenuFlyoutItem { Text = AppServices.Current.Localization["delete"], Icon = new FontIcon { Glyph = "\uE74D" } }; delete.Click += async (_, _) => await _viewModel.DeleteAsync(message); menu.Items.Add(delete);}
        if(!message.IsSeparator&&!message.IsPresentationSystem)
        {
            if(!message.IsPending)
            {
                if(!message.IsRetracted)
                {
                    var forward=new MenuFlyoutItem{Text=AppServices.Current.Localization["forward"], Icon = new FontIcon { Glyph = "\uE72A" } };
                    forward.Click+=async(_,_)=>await ForwardWithPickerAsync([message]);menu.Items.Add(forward);
                }
                var hide=new MenuFlyoutItem{Text=AppServices.Current.Localization["hide"],Icon=new FontIcon{Glyph="\uED1A"}};
                hide.Click+=async(_,_)=>await HideMessagesWithUndoAsync([message]);
                menu.Items.Add(hide);
            }
            var select=new MenuFlyoutItem{Text=AppServices.Current.Localization["select"],Icon=new FontIcon{Glyph="\uE762"}};
            select.Click+=(_,_)=>EnterSelectMode(message);
            menu.Items.Add(select);
        }
        if (position is { } point) menu.ShowAt(anchor, point);
        else menu.ShowAt(anchor);
    }

    // ----- voice messages (record + optional pre-send review) -----

    private async void RecordVoiceItem_Click(object sender, RoutedEventArgs e)
    {
        if (_viewModel?.SelectedChat is null || _voiceRecorder.IsRecording) return;
        StopVoicePreview();
        DiscardRecordedVoiceFile();
        try
        {
            await _voiceRecorder.StartAsync();
        }
        catch (Exception exception)
        {
            ConnectionStatusText.Text = string.Format(AppServices.Current.Localization["micUnavailable"], exception.Message);
            return;
        }
        _voiceStartedAt = DateTimeOffset.Now;
        VoiceTimerText.Text = "0:00";
        VoiceRecordingDot.Visibility = Visibility.Visible;
        VoiceStopButton.Visibility = Visibility.Visible;
        VoicePreviewButton.Visibility = Visibility.Collapsed;
        _voiceTimer.Start();
        ComposerBorder.Visibility = Visibility.Collapsed;
        VoiceBar.Visibility = Visibility.Visible;
    }

    private async void VoiceStopButton_Click(object sender, RoutedEventArgs e)
    {
        if (!_voiceRecorder.IsRecording) return;
        _voiceTimer.Stop();
        _recordedVoicePath = await _voiceRecorder.StopAsync();
        if (_recordedVoicePath is null)
        {
            VoiceBar.Visibility = Visibility.Collapsed;
            ComposerBorder.Visibility = Visibility.Visible;
            return;
        }
        VoiceRecordingDot.Visibility = Visibility.Collapsed;
        VoiceStopButton.Visibility = Visibility.Collapsed;
        VoicePreviewButton.Visibility = Visibility.Visible;
        VoicePreviewIcon.Glyph = "\uE768";
        VoicePreviewLabel.Text = AppServices.Current.Localization["previewVoice"];
    }

    private async void VoicePreviewButton_Click(object sender, RoutedEventArgs e)
    {
        if (_voicePreviewPlaying)
        {
            StopVoicePreview();
            return;
        }
        if (string.IsNullOrWhiteSpace(_recordedVoicePath) || !File.Exists(_recordedVoicePath)) return;
        try
        {
            StopVoicePreview();
            var file = await StorageFile.GetFileFromPathAsync(_recordedVoicePath);
            var player = new MediaPlayer { Source = MediaSource.CreateFromStorageFile(file), AutoPlay = true };
            player.MediaEnded += (_, _) => DispatcherQueue.TryEnqueue(StopVoicePreview);
            player.MediaFailed += (_, _) => DispatcherQueue.TryEnqueue(StopVoicePreview);
            _voicePreviewPlayer = player;
            _voicePreviewPlaying = true;
            VoicePreviewIcon.Glyph = "\uE71A";
            VoicePreviewLabel.Text = AppServices.Current.Localization["stopPreview"];
        }
        catch { StopVoicePreview(); }
    }

    private void StopVoicePreview()
    {
        _voicePreviewPlaying = false;
        _voicePreviewPlayer?.Dispose();
        _voicePreviewPlayer = null;
        if (VoicePreviewIcon is not null) VoicePreviewIcon.Glyph = "\uE768";
        if (VoicePreviewLabel is not null) VoicePreviewLabel.Text = AppServices.Current.Localization["previewVoice"];
    }

    private void DiscardRecordedVoiceFile()
    {
        var path = _recordedVoicePath;
        _recordedVoicePath = null;
        if (!string.IsNullOrWhiteSpace(path)) TryDeleteTempFile(path);
    }

    private async void VoiceCancelButton_Click(object sender, RoutedEventArgs e)
    {
        _voiceTimer.Stop();
        StopVoicePreview();
        await _voiceRecorder.CancelAsync();
        DiscardRecordedVoiceFile();
        VoiceBar.Visibility = Visibility.Collapsed;
        ComposerBorder.Visibility = Visibility.Visible;
    }

    private async void VoiceSendButton_Click(object sender, RoutedEventArgs e)
    {
        _voiceTimer.Stop();
        StopVoicePreview();
        var path = _voiceRecorder.IsRecording ? await _voiceRecorder.StopAsync() : _recordedVoicePath;
        _recordedVoicePath = null;
        VoiceBar.Visibility = Visibility.Collapsed;
        ComposerBorder.Visibility = Visibility.Visible;
        if (path is null || _viewModel is null) return;
        _unreadWhileScrolledUp = 0;
        if (_viewModel.SelectedChat is { } voiceChat)
        {
            _ = _viewModel.SaveScrollPositionAsync(ShellViewModel.ConversationPreferenceKey(voiceChat), null);
        }
        if (MessageList.ItemsPanelRoot is ItemsStackPanel voicePanel)
        {
            voicePanel.ItemsUpdatingScrollMode = ItemsUpdatingScrollMode.KeepLastItemInView;
        }
        UpdateJumpToBottomVisual(0);
        _keepingMessageBottom = true;
        try
        {
            if (_viewModel.IsViewingHistoricalWindow)
            {
                await _viewModel.ReturnToLatestAsync();
            }
            await _viewModel.SendAttachmentsAsync([path], isAudioMessage: true);
        }
        catch(Exception error){await ShowSendErrorAsync(error.Message);}
        finally
        {
            _keepingMessageBottom = false;
            TryDeleteTempFile(path);
        }
    }

    // ----- multi-select (copy / forward / hide) -----

    private void EnterSelectMode(Message? initial)
    {
        if (_selectMode) return;
        _selectMode = true;
        MessageList.ItemContainerStyle = (Style)Application.Current.Resources["MicaGoSelectedMessageListStyle"];
        MessageList.SelectionMode = ListViewSelectionMode.Multiple;
        ComposerBorder.Visibility = Visibility.Collapsed;
        StagedAttachmentsBorder.Visibility = Visibility.Collapsed;
        VoiceBar.Visibility = Visibility.Collapsed;
        SelectionBar.Visibility = Visibility.Visible;
        if (initial is not null)
        {
            var row=_viewModel?.Messages.FirstOrDefault(item=>item.PresentationKey==initial.PresentationKey);
            if(row is not null)MessageList.SelectedItems.Add(row);
        }
        UpdateSelectionBar();
    }

    private void ExitSelectMode()
    {
        if (!_selectMode) return;
        _selectMode = false;
        MessageList.SelectedItems.Clear();
        MessageList.SelectionMode = ListViewSelectionMode.None;
        MessageList.ItemContainerStyle = (Style)Application.Current.Resources["MicaGoMessageListStyle"];
        SelectionBar.Visibility = Visibility.Collapsed;
        ComposerBorder.Visibility = Visibility.Visible;
        RefreshStagedAttachmentsUi();
    }

    private void MessageList_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_selectMode) UpdateSelectionBar();
    }

    private IReadOnlyList<Message> SelectedMessages() =>
        MessageList.SelectedItems.OfType<MessageRow>().Select(row=>row.Value)
            .Where(message => !message.IsSeparator && !message.IsPresentationSystem)
            .OrderBy(message => message.DateCreated)
            .ToArray();

    private void UpdateSelectionBar()
    {
        var selected=SelectedMessages();
        var count = selected.Count;
        var forwardCount = selected.Count(row => !row.IsPending && !row.IsRetracted);
        var hideCount = selected.Count(row => !row.IsPending);
        var copyableCount = selected.Count(row => !row.IsRetracted && MessageSemantics.VisibleText(row.Text).Length > 0);
        var l = AppServices.Current.Localization;
        SelectionCountText.Text = string.Format(l["selectedCount"], count);
        SelectionCopyButton.IsEnabled = copyableCount > 0;
        SelectionForwardButton.Content = $"{l["forward"]} ({forwardCount})";
        SelectionHideButton.Content = $"{l["hide"]} ({hideCount})";
        SelectionForwardButton.IsEnabled = forwardCount > 0;
        SelectionHideButton.IsEnabled = hideCount > 0;
    }

    private void SelectionCancelButton_Click(object sender, RoutedEventArgs e) => ExitSelectMode();

    private void SelectionSelectAllButton_Click(object sender, RoutedEventArgs e)
    {
        if (!_selectMode || _viewModel is null) return;
        var selectable = _viewModel.Messages
            .Where(row => !row.Value.IsSeparator && !row.Value.IsPresentationSystem)
            .ToArray();
        if (SelectedMessages().Count == selectable.Length)
        {
            MessageList.SelectedItems.Clear();
        }
        else
        {
            MessageList.SelectedItems.Clear();
            foreach (var row in selectable) MessageList.SelectedItems.Add(row);
        }
        UpdateSelectionBar();
    }

    private void SelectionCopyButton_Click(object sender, RoutedEventArgs e)
    {
        var lines = SelectedMessages()
            .Where(m => !m.IsRetracted)
            .Select(m => MessageSemantics.VisibleText(m.Text))
            .Where(text => text.Length > 0)
            .ToArray();
        if (lines.Length == 0) return;
        var package = new DataPackage();
        package.SetText(string.Join(Environment.NewLine, lines));
        Clipboard.SetContent(package);
        ExitSelectMode();
    }

    private async void SelectionForwardButton_Click(object sender, RoutedEventArgs e)
    {
        if (_viewModel is null) return;
        var selected = SelectedMessages();
        if (selected.Count == 0) return;
        await ForwardWithPickerAsync(selected);
    }

    private async Task ForwardWithPickerAsync(IReadOnlyList<Message> selected)
    {
        if(_viewModel is null)return;
        selected=selected.Where(row=>!row.IsPending&&!row.IsPresentationSystem&&!row.IsSeparator&&!row.IsRetracted).ToArray();
        if(selected.Count==0)return;
        var l = AppServices.Current.Localization;
        var targets=_viewModel.ForwardTargets(selected);
        var picker = new ListView
        {
            ItemsSource = targets.Select(c => new ForwardTargetItem(c, Ui.Image(c.AvatarPath))).ToArray(),
            SelectionMode = ListViewSelectionMode.Single,
            MaxHeight = 380,
        };
        picker.ItemTemplate = (DataTemplate)Microsoft.UI.Xaml.Markup.XamlReader.Load("""
            <DataTemplate xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation">
                <Grid Padding="4,6" ColumnSpacing="10">
                    <Grid.ColumnDefinitions>
                        <ColumnDefinition Width="Auto" />
                        <ColumnDefinition Width="*" />
                    </Grid.ColumnDefinitions>
                    <PersonPicture Width="34" Height="34" VerticalAlignment="Center"
                                   DisplayName="{Binding Title}"
                                   ProfilePicture="{Binding Avatar}" />
                    <StackPanel Grid.Column="1" VerticalAlignment="Center" Spacing="1">
                        <TextBlock Text="{Binding Title}" FontWeight="SemiBold" TextTrimming="CharacterEllipsis" />
                        <TextBlock Text="{Binding ServiceLabel}" FontSize="11" Opacity="0.7" TextTrimming="CharacterEllipsis" />
                    </StackPanel>
                </Grid>
            </DataTemplate>
            """);
        var dialog = new ContentDialog
        {
            Title = l["forwardTo"],
            PrimaryButtonText = l["forward"],
            CloseButtonText = l["cancel"],
            DefaultButton = ContentDialogButton.Primary,
            XamlRoot = XamlRoot,
            RequestedTheme = ActualTheme,
        };
        var search=new TextBox{PlaceholderText=l["search"]};
        search.TextChanged+=(_,_)=>picker.ItemsSource=targets
            .Where(chat=>chat.Title.Contains(search.Text,StringComparison.CurrentCultureIgnoreCase))
            .Select(c => new ForwardTargetItem(c, Ui.Image(c.AvatarPath)))
            .ToArray();
        var panel=new StackPanel{Spacing=12,MinWidth=340};panel.Children.Add(search);panel.Children.Add(picker);dialog.Content=panel;
        dialog.IsPrimaryButtonEnabled=false;
        picker.SelectionChanged+=(_,_)=>dialog.IsPrimaryButtonEnabled=picker.SelectedItem is ForwardTargetItem;
        if (await dialog.ShowAsync() != ContentDialogResult.Primary || picker.SelectedItem is not ForwardTargetItem target) return;
        ExitSelectMode();
        try{await _viewModel.ForwardMessagesAsync(target.Chat, selected);}
        catch(Exception error){await ShowSendErrorAsync(error.Message);}
    }

    private async void SelectionHideButton_Click(object sender, RoutedEventArgs e)
    {
        if (_viewModel is null) return;
        var selected = SelectedMessages();
        ExitSelectMode();
        if (selected.Count > 0) await HideMessagesWithUndoAsync(selected);
    }

    private async Task HideMessagesWithUndoAsync(IReadOnlyList<Message> messages)
    {
        if (_viewModel is null) return;
        var hideable = messages.Where(m => !m.IsSeparator && !m.IsPending).ToArray();
        if (hideable.Length == 0) return;
        var serverKeys = hideable.Select(m => m.ServerKey).ToArray();
        await _viewModel.HideMessagesAsync(hideable);
        var l = AppServices.Current.Localization;
        var label = hideable.Length == 1
            ? l["messageHidden"]
            : string.Format(l["messagesHiddenCount"], hideable.Length);
        ShowUndoFlyout(label, MessageList, async () =>
        {
            if (_viewModel is not null) await _viewModel.RestoreHiddenMessagesAsync(serverKeys);
        });
    }

    // The realtime loop reports fixed English status words; translate them for display.
    private static string StatusLabel(string status)
    {
        var l = AppServices.Current.Localization;
        return status switch
        {
            "Live" => l["statusLive"],
            "Catching up" => l["statusCatchingUp"],
            "Reconnecting" => l["statusReconnecting"],
            "Offline cache" => l["statusOfflineCache"],
            _ => status,
        };
    }

    private void UpdateThreadSubtitle()
    {
        if (_viewModel?.SelectedChat is not { } chat) return;
        var latestMessage = _viewModel.Messages.Select(row=>row.Value).Where(message => !message.IsSeparator).Select(message => message.DateCreated).DefaultIfEmpty(0).Max();
        ThreadSubtitle.Text = _viewModel.FormatActivityTimestamp(Math.Max(chat.UpdatedAt, latestMessage));
    }

    private async Task ScrollToLastMessageAsync(int selection)
    {
        if (_viewModel?.Messages.Count is not > 0) return;
        await Task.Yield();
        if (selection != _chatSelectionGeneration || _shutDown
            || ConversationPane.Visibility != Visibility.Visible) return;
        MessageList.UpdateLayout();
        // One single scroll pass — the old ScrollIntoView + delay + second
        // ChangeView sequence produced a visible double-jump on every send.
        if (_messageScroller is { } scroller)
        {
            scroller.ChangeView(null, scroller.ScrollableHeight, null, true);
        }
        else
        {
            MessageList.ScrollIntoView(_viewModel.Messages[^1]);
        }
    }
}

public sealed record ShellNavigationContext(ShellPage Host, ChatSummary? Chat = null, string Section = "general");

public sealed record SearchSuggestionItem(string DisplayLabel, string? Subtitle, ChatSummary Chat, Message? Message)
{
    public Visibility SubtitleVisibility => string.IsNullOrWhiteSpace(Subtitle) ? Visibility.Collapsed : Visibility.Visible;
}

public sealed record ConversationSearchResultItem(string MessageId, string Body, string Meta);

public sealed record ForwardTargetItem(ChatSummary Chat, ImageSource? Avatar)
{
    public string Title => Chat.Title;
    public string ServiceLabel => Chat.ServiceLabel;
}

public sealed class StagedAttachmentItem(string id, string filePath, string fileName, long size, bool isTemp) : INotifyPropertyChanged
{
    private ImageSource? _thumbnail;

    public string Id { get; } = id;
    public string FilePath { get; } = filePath;
    public string FileName { get; } = fileName;
    public long Size { get; } = size;
    public bool IsTemp { get; } = isTemp;
    public bool IsImage => ImageExts.Contains(Path.GetExtension(FileName));
    public bool IsVideo => VideoExts.Contains(Path.GetExtension(FileName));
    public string Badge
    {
        get
        {
            if (IsVideo) return "VIDEO";
            var ext = Path.GetExtension(FileName).TrimStart('.').Trim().ToUpperInvariant();
            if (ext.Length == 0) return "FILE";
            return ext.Length > 5 ? ext[..5] : ext;
        }
    }
    public string SizeText => Attachment.FormatCompactBytes(Size);
    public ImageSource? Thumbnail
    {
        get => _thumbnail;
        set
        {
            _thumbnail = value;
            PropertyChanged?.Invoke(this, new(nameof(Thumbnail)));
            PropertyChanged?.Invoke(this, new(nameof(ThumbnailVisibility)));
            PropertyChanged?.Invoke(this, new(nameof(BadgeVisibility)));
        }
    }
    public Visibility ThumbnailVisibility => _thumbnail is not null ? Visibility.Visible : Visibility.Collapsed;
    public Visibility BadgeVisibility => _thumbnail is null ? Visibility.Visible : Visibility.Collapsed;
    public event PropertyChangedEventHandler? PropertyChanged;

    private static readonly HashSet<string> ImageExts = new(StringComparer.OrdinalIgnoreCase)
        { ".jpg", ".jpeg", ".png", ".gif", ".webp", ".heic", ".heif", ".bmp" };
    private static readonly HashSet<string> VideoExts = new(StringComparer.OrdinalIgnoreCase)
        { ".mov", ".mp4", ".m4v", ".3gp", ".avi", ".mkv", ".webm" };
}
