using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Navigation;
using MicaGo.App.Services;
using MicaGo.Core.Models;

namespace MicaGo.App.Views;

public sealed partial class ConversationDetailsPage : Page
{
    private bool _muted;
    private bool _pinned;
    private ChatSummary? _chat;
    private ShellNavigationContext? _context;
    private IReadOnlyList<string> _routes = [];
    private CancellationTokenSource? _pageCts;
    private bool _loadingMergeToggle;
    private bool _loadingSendRoute;

    public ConversationDetailsPage() => InitializeComponent();

    protected override void OnNavigatedFrom(NavigationEventArgs e)
    {
        base.OnNavigatedFrom(e);
        SaveDetailsSnapshot();
        if (_chat is not null) _chat.PropertyChanged -= ChatPropertyChanged;
        _pageCts?.Cancel();
        _pageCts?.Dispose();
        _pageCts = null;
        FluentTransitions.ResetVisual(SharedContentSection);
    }

    protected override async void OnNavigatedTo(NavigationEventArgs e)
    {
        try
        {
            base.OnNavigatedTo(e);
            _pageCts?.Cancel();
            _pageCts?.Dispose();
            _pageCts = new CancellationTokenSource();
            var token = _pageCts.Token;
            _context = e.Parameter as ShellNavigationContext;
            _chat = _context?.Chat;
            if (_chat is null) return;

            FluentTransitions.ResetVisual(SharedContentSection);
            SharedContentSection.Visibility = Visibility.Collapsed;

            var l = AppServices.Current.Localization;
            _selected = "";
            _hasMembers = false;
            MembersTab.Content = l["tabMembers"];
            MediaTab.Content = l["tabMedia"];
            FilesTab.Content = l["tabFiles"];
            LinksTab.Content = l["tabLinks"];
            EmptyTab.Text = l["tabEmpty"];
            PageRetry.Content = l["retry"];
            ToolTipService.SetToolTip(DetailsBackButton, l["back"]);
            ToolTipService.SetToolTip(DetailsSearchButton, l["searchConversation"]);
            EditLabel.Text = l["edit"];
            SearchLabel.Text = l["profileSearch"];
            _chat.PropertyChanged += ChatPropertyChanged;
            HeroAvatar.DisplayName = _chat.Title;
            TitleText.Text = _chat.Title;
            ServiceText.Text = _chat.ServiceLabel;
            RefreshAvatarButtons(l);
            _muted = _chat.IsMuted;
            _pinned = _chat.IsPinned;
            PinButton.IsEnabled = false;
            UpdateActions();

            // Establish the core 1:1 routes card synchronously before awaiting I/O
            // so the page settles cleanly during the frame drill-in transition.
            if (!_chat.IsGroup)
            {
                PrepareRoutesCardSync(l);
            }
            else
            {
                RoutesHeader.Visibility = Visibility.Collapsed;
                RoutesCard.Visibility = Visibility.Collapsed;
            }

            var pinTask = IsEnabledAsync(SettingKeys.ChatPinnedPrefix);
            Task? participantsTask = null;
            if (_chat.IsGroup && (_chat.Participants?.Count ?? 0) > 0)
            {
                participantsTask = LoadParticipantsAsync(token);
            }

            var pinned = await pinTask;
            if (token.IsCancellationRequested) return;
            _pinned = pinned;
            PinButton.IsEnabled = true;
            UpdateActions();

            if (!_chat.IsGroup)
            {
                await LoadRoutesCardAsync(l, token);
                if (token.IsCancellationRequested) return;
            }
            else if (participantsTask is not null)
            {
                await participantsTask;
                if (token.IsCancellationRequested) return;
            }

            _routes = _chat.RouteIds is { Count: > 0 } ? _chat.RouteIds : [_chat.Id];
            await LoadDetailsContentAsync(token);
        }
        catch (OperationCanceledException) { }
        catch { }
    }

    private async Task LoadParticipantsAsync(CancellationToken cancellationToken)
    {
        if (_chat?.Participants is not { Count: > 0 } rawParticipants) return;
        var distinct = rawParticipants.Distinct(StringComparer.OrdinalIgnoreCase).ToArray();
        var contacts = await AppServices.Current.Cache.ResolveContactsBulkAsync(distinct, cancellationToken);
        if (cancellationToken.IsCancellationRequested) return;
        var resolved = distinct.Select(identity =>
        {
            contacts.TryGetValue(identity, out var contact);
            return new DetailsParticipantItem(
                DisplayName: contact?.DisplayName ?? identity,
                HandleSubtitle: contact is not null ? identity : null,
                AvatarImage: Ui.Image(contact?.AvatarPath));
        }).ToArray();
        ParticipantsList.ItemsSource = resolved;
        _hasMembers = resolved.Length > 0;
    }

    private void ChatPropertyChanged(object? sender, System.ComponentModel.PropertyChangedEventArgs e)
    {
        if (e.PropertyName is nameof(ChatSummary.AvatarPath) or nameof(ChatSummary.Initials))
            RefreshAvatarButtons(AppServices.Current.Localization);
    }

    private void RefreshAvatarButtons(LocalizationService l)
    {
        var customPath = AppServices.Current.Appearance.GetCustomAvatarPath(PreferenceKey);
        var hasCustom = !string.IsNullOrWhiteSpace(customPath);
        SetAvatarButton.Text = l[hasCustom ? "changeAvatar" : "setAvatar"];
        RemoveAvatarButton.Text = l["restoreAvatar"];
        RemoveAvatarButton.Visibility = hasCustom ? Visibility.Visible : Visibility.Collapsed;
        if (_chat is not null)
        {
            var image = Ui.Image(customPath) ?? Ui.Image(_chat.AvatarPath);
            HeroAvatar.Initials = _chat.Initials;
            HeroAvatar.ProfilePicture = image;
            PortraitBrush.ImageSource = image;
            PortraitBackdrop.Visibility = image is null ? Visibility.Collapsed : Visibility.Visible;
        }
    }

    private void RenderRoutesCard(
        LocalizationService l,
        IReadOnlyList<ChatSummary> candidates,
        bool toggleRelevant,
        bool toggleEnabled,
        bool isMerged,
        bool showSendRoute,
        string? activeRoute = null)
    {
        if (_chat is null) return;
        RoutesHeader.Visibility = Visibility.Visible;
        RoutesCard.Visibility = Visibility.Visible;
        RoutesHeader.Text = l["routes"];
        MergeRoutesLabel.Text = l["mergeRoutes"];
        RoutesListText.Text = string.Join('\n',
            candidates.Count > 0
                ? candidates.Select(route => $"{route.Participants?.FirstOrDefault() ?? route.Id} · {route.ServiceLabel}")
                : [_chat.Participants?.FirstOrDefault() ?? _chat.Id]);

        MergeRoutesToggle.Visibility = Visibility.Visible;
        MergeRoutesToggle.IsEnabled = toggleEnabled;
        MergeRoutesHint.Text = _chat.ContactId is null
            ? l["mergeNeedsContact"]
            : !toggleRelevant ? l["mergeSingleRoute"] : string.Empty;
        MergeRoutesHint.Visibility = string.IsNullOrEmpty(MergeRoutesHint.Text) ? Visibility.Collapsed : Visibility.Visible;
        _loadingMergeToggle = true;
        MergeRoutesToggle.IsOn = isMerged;
        _loadingMergeToggle = false;

        _loadingSendRoute = true;
        SendRoutePicker.Items.Clear();
        SendRouteLabel.Text = l["sendUsing"];
        SendRouteLabel.Visibility = showSendRoute ? Visibility.Visible : Visibility.Collapsed;
        SendRoutePicker.Visibility = showSendRoute ? Visibility.Visible : Visibility.Collapsed;
        if (showSendRoute)
        {
            foreach (var route in candidates.Where(route => route.CanSendText))
                SendRoutePicker.Items.Add(new ComboBoxItem { Content = $"{route.Participants?.FirstOrDefault() ?? route.Id} · {route.ServiceLabel}", Tag = route.Id });
            if (activeRoute is not null)
            {
                SendRoutePicker.SelectedIndex = SendRoutePicker.Items
                    .Cast<ComboBoxItem>()
                    .ToList()
                    .FindIndex(item => string.Equals(item.Tag as string, activeRoute, StringComparison.OrdinalIgnoreCase));
            }
        }
        _loadingSendRoute = false;
    }

    private void PrepareRoutesCardSync(LocalizationService l)
    {
        if (_chat is null || _chat.IsGroup) return;
        var candidates = _context?.Host.GetContactRoutes(_chat) ?? [];
        var likelyMerged = candidates.Count > 1 && (_chat.RouteIds?.Count ?? 0) > 1;
        RenderRoutesCard(
            l,
            candidates,
            toggleRelevant: candidates.Count > 1,
            toggleEnabled: false,
            isMerged: likelyMerged,
            showSendRoute: likelyMerged);
    }

    /// <summary>
    /// Route grouping and explicit account linking use persistent contact identity.
    /// </summary>
    private async Task LoadRoutesCardAsync(LocalizationService l, CancellationToken cancellationToken = default)
    {
        if (_chat is null || _chat.IsGroup) return;
        var routeOwnerKey = _chat.ContactId ?? _chat.Id;
        var stored = await AppServices.Current.Cache.GetSettingAsync(SettingKeys.ChatMergeRoutes(routeOwnerKey), cancellationToken);
        if (cancellationToken.IsCancellationRequested) return;
        var candidates = _context?.Host.GetContactRoutes(_chat) ?? [];
        // The merge toggle only matters when this contact actually has (or had) more than one route.
        var toggleRelevant = candidates.Count > 1 || stored == "0";
        var isMerged = toggleRelevant && stored != "0";
        var showSendRoute = candidates.Count > 1 && isMerged;
        string? activeRoute = null;
        if (showSendRoute)
        {
            var savedRoute = await AppServices.Current.Cache.GetSettingAsync(SettingKeys.ChatSendRoute(routeOwnerKey), cancellationToken);
            if (cancellationToken.IsCancellationRequested) return;
            activeRoute = ContactConversationSemantics.Merge(candidates, savedRoute).PrimaryRouteId;
        }
        RenderRoutesCard(
            l,
            candidates,
            toggleRelevant: toggleRelevant,
            toggleEnabled: toggleRelevant && _chat.ContactId is not null,
            isMerged: isMerged,
            showSendRoute: showSendRoute,
            activeRoute: activeRoute);
    }

    private async void MergeRoutesToggle_Toggled(object sender, RoutedEventArgs e)
    {
        if (_loadingMergeToggle || _chat is null) return;
        try
        {
            await AppServices.Current.Cache.SetSettingAsync(
                SettingKeys.ChatMergeRoutes(_chat.ContactId ?? _chat.Id),
                MergeRoutesToggle.IsOn ? "1" : "0");
            if (_context is not null) await _context.Host.RefreshContactsAsync();
            await LoadRoutesCardAsync(AppServices.Current.Localization, _pageCts?.Token ?? CancellationToken.None);
        }
        catch (OperationCanceledException) { }
        catch { }
    }

    private async void SendRoutePicker_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_loadingSendRoute || _chat is null || SendRoutePicker.SelectedItem is not ComboBoxItem { Tag: string route }) return;
        try
        {
            await AppServices.Current.Cache.SetSettingAsync(SettingKeys.ChatSendRoute(_chat.ContactId ?? _chat.Id), route);
            if (_context is not null) await _context.Host.RefreshContactsAsync();
        }
        catch (OperationCanceledException) { }
        catch { }
    }

    private async Task<bool> IsEnabledAsync(string prefix) =>
        string.Equals(await AppServices.Current.Cache.GetSettingAsync(prefix + PreferenceKey), "1", StringComparison.Ordinal);

    private string PreferenceKey => string.IsNullOrWhiteSpace(_chat?.ContactId) ? _chat!.Id : "contact:" + _chat.ContactId.ToUpperInvariant();

    private void UpdateActions()
    {
        var l = AppServices.Current.Localization;
        MuteLabel.Text = l[_muted ? "unmuteAction" : "muteAction"];
        MuteIcon.Glyph = _muted ? "\uEA8F" : "\uE74F";
        PinLabel.Text = l[_pinned ? "unpinAction" : "pinAction"];
        PinIcon.Glyph = _pinned ? "\uE77A" : "\uE718";
    }

    private async void MuteButton_Click(object sender, RoutedEventArgs e)
    {
        if (_chat is null || _context is null) return;
        var services = AppServices.Current;
        var muted = !_muted;
        MuteButton.IsEnabled = false;
        try
        {
            await _context.Host.SetChatMutedAsync(_chat, muted);
            _muted = muted;
            UpdateActions();
        }
        catch (Exception error)
        {
            if (_pageCts is null || XamlRoot is null) return;
            var dialog = new ContentDialog { XamlRoot = XamlRoot, Title = services.Localization["mute"], Content = error.Message, CloseButtonText = "OK" };
            await dialog.ShowAsync();
        }
        finally { MuteButton.IsEnabled = true; }
    }

    private async void PinButton_Click(object sender, RoutedEventArgs e)
    {
        if (_chat is null || _context is null) return;
        var pinned = !_pinned;
        PinButton.IsEnabled = false;
        try
        {
            await _context.Host.SetChatPinnedAsync(_chat, pinned);
            _pinned = pinned;
            UpdateActions();
        }
        catch (Exception error)
        {
            if (_pageCts is not null && XamlRoot is not null)
                await new ContentDialog { XamlRoot = XamlRoot, Title = PinLabel.Text, Content = error.Message, CloseButtonText = "OK" }.ShowAsync();
        }
        finally { PinButton.IsEnabled = true; }
    }

    private void BackButton_Click(object sender, RoutedEventArgs e) => _context?.Host.ExitDetailMode();

    private async void SetAvatarButton_Click(object sender, RoutedEventArgs e)
    {
        try { await EditAvatarAsync(false); } catch { }
    }

    private async void RemoveAvatarButton_Click(object sender, RoutedEventArgs e)
    {
        try { await EditAvatarAsync(true); } catch { }
    }

    private async Task EditAvatarAsync(bool restore)
    {
        if (_chat is null || _context is null || _pageCts is null) return;
        var token = _pageCts.Token;
        var key = PreferenceKey;
        var host = _context.Host;
        var services = AppServices.Current;
        var l = services.Localization;
        EditButton.IsEnabled = false;
        try
        {
            if (restore)
            {
                await services.Appearance.ClearCustomAvatarAsync(key);
            }
            else
            {
                var picker = new Windows.Storage.Pickers.FileOpenPicker();
                foreach (var ext in new[] { ".png", ".jpg", ".jpeg", ".bmp", ".webp" }) picker.FileTypeFilter.Add(ext);
                WinRT.Interop.InitializeWithWindow.Initialize(picker, WinRT.Interop.WindowNative.GetWindowHandle(App.MainWindow));
                var file = await picker.PickSingleFileAsync();
                if (file is null || token.IsCancellationRequested) return;
                var png = await AvatarCropDialog.ShowAsync(file, XamlRoot, ActualTheme, l, token);
                if (png is null || token.IsCancellationRequested) return;
                await services.Appearance.SetCustomAvatarAsync(key, png);
            }
            // Refresh the canonical chat before reading its inherited avatar.
            await host.RefreshContactsAsync();
            if (!token.IsCancellationRequested) RefreshAvatarButtons(l);
        }
        catch (Exception)
        {
            if (!token.IsCancellationRequested && XamlRoot is not null)
                await new ContentDialog { XamlRoot = XamlRoot, Title = l["edit"], Content = l["avatarFailed"], CloseButtonText = l["close"] }.ShowAsync();
        }
        finally { EditButton.IsEnabled = true; }
    }

    private async void DetailsSearchButton_Click(object sender, RoutedEventArgs e)
    {
        if (_context is null) return;
        try { await _context.Host.ShowConversationSearchAsync(); } catch { }
    }
}

public sealed record DetailsParticipantItem(string DisplayName, string? HandleSubtitle, ImageSource? AvatarImage)
{
    public Visibility SubtitleVisibility => string.IsNullOrWhiteSpace(HandleSubtitle) ? Visibility.Collapsed : Visibility.Visible;
}

public sealed record DetailsFileItem(Message Message, Attachment Attachment)
{
    public string FileName => Attachment.FileName;
    public string MetaText
    {
        get
        {
            var size = Attachment.FormatCompactBytes(Attachment.Size);
            var badge = Attachment.DisplayKind ?? Attachment.ExtensionBadge;
            return string.IsNullOrEmpty(size) ? badge : $"{badge} · {size}";
        }
    }
    public string IconGlyph => Attachment.IsAudio ? "\uE8D6" : Attachment.IsLocation ? "\uE707" : "\uE8A5";
}

public sealed record DetailsLinkItem(string Url, string Host, Message Message);

public sealed record DetailsMediaItem(Message Message, Attachment Attachment)
{
    public string Label => Attachment.FileName;
    public Visibility VideoBadgeVisibility => Attachment.IsVideo ? Visibility.Visible : Visibility.Collapsed;
}
