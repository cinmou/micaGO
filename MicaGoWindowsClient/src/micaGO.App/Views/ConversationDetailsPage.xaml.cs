using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Microsoft.UI.Xaml.Navigation;
using MicaGo.App.Services;
using MicaGo.Core.Models;

namespace MicaGo.App.Views;

public sealed partial class ConversationDetailsPage : Page
{
    private bool _loadingMute = true;
    private bool _loadingPin = true;
    private ChatSummary? _chat;
    private ShellNavigationContext? _context;
    private IReadOnlyList<DetailsMediaItem> _allMedia = [];
    private IReadOnlyList<string> _routes = [];
    private CancellationTokenSource? _pageCts;

    public ConversationDetailsPage() => InitializeComponent();

    protected override void OnNavigatedFrom(NavigationEventArgs e)
    {
        base.OnNavigatedFrom(e);
        _pageCts?.Cancel();
        _pageCts?.Dispose();
        _pageCts = null;
    }

    protected override async void OnNavigatedTo(NavigationEventArgs e)
    {
        base.OnNavigatedTo(e);
        _pageCts?.Cancel();
        _pageCts?.Dispose();
        _pageCts = new CancellationTokenSource();
        var token = _pageCts.Token;
        _context = e.Parameter as ShellNavigationContext;
        _chat = _context?.Chat;
        if (_chat is null)
        {
            return;
        }

        var l = AppServices.Current.Localization;
        ParticipantsHeader.Text = l["participants"];
        ToolTipService.SetToolTip(DetailsBackButton, l["back"]);
        ToolTipService.SetToolTip(DetailsSearchButton, l["searchConversation"]);
        ConversationHeader.Text = l["conversation"];
        MediaHeader.Text = l["sharedMedia"];
        FilesHeader.Text = l["sharedFiles"];
        LinksHeader.Text = l["sharedLinks"];
        MuteLabel.Text = l["mute"];
        PinLabel.Text = l["pin"];

        HeroAvatar.DisplayName = _chat.Title;
        HeroAvatar.ProfilePicture = Ui.Image(_chat.AvatarPath);
        TitleText.Text = _chat.Title;
        ServiceText.Text = _chat.ServiceLabel;
        RefreshAvatarButtons(l);

        // Participants are a group-chat concept (Flutter's details sheet does
        // the same); a 1:1 contact shows its routes/handles instead.
        if (_chat.IsGroup && (_chat.Participants?.Count ?? 0) > 0)
        {
            var participants = new List<DetailsParticipantItem>();
            foreach (var identity in _chat.Participants!.Distinct(StringComparer.OrdinalIgnoreCase))
            {
                var contact = await AppServices.Current.Cache.ResolveContactAsync(identity);
                participants.Add(new DetailsParticipantItem(
                    DisplayName: contact?.DisplayName ?? identity,
                    HandleSubtitle: contact is not null ? identity : null,
                    AvatarImage: Ui.Image(contact?.AvatarPath)));
            }
            ParticipantsList.ItemsSource = participants;
        }
        else
        {
            ParticipantsHeader.Visibility = Visibility.Collapsed;
            ParticipantsCard.Visibility = Visibility.Collapsed;
        }

        _loadingMute = true;
        MuteToggle.IsOn = _chat.IsMuted;
        _loadingMute = false;
        _loadingPin = true;
        PinToggle.IsOn = await IsEnabledAsync("chat.pinned.");
        _loadingPin = false;
        await LoadRoutesCardAsync(l);

        _routes = _chat.RouteIds is { Count: > 0 } ? _chat.RouteIds : [_chat.Id];
        await LoadDetailsContentAsync(l, token);
    }

    private void RefreshAvatarButtons(LocalizationService l)
    {
        var customPath = AppServices.Current.Appearance.GetCustomAvatarPath(PreferenceKey);
        var hasCustom = !string.IsNullOrWhiteSpace(customPath);
        SetAvatarButton.Content = l[hasCustom ? "changeAvatar" : "setAvatar"];
        RemoveAvatarButton.Content = l["removeAvatar"];
        RemoveAvatarButton.Visibility = hasCustom ? Visibility.Visible : Visibility.Collapsed;
        if (_chat is not null)
        {
            HeroAvatar.ProfilePicture = Ui.Image(customPath ?? _chat.AvatarPath);
        }
    }

    private async Task LoadDetailsContentAsync(LocalizationService l, CancellationToken cancellationToken = default)
    {
        if (cancellationToken.IsCancellationRequested) return;
        var messagesList = new List<Message>();
        try
        {
            messagesList.AddRange(await AppServices.Current.Cache.GetThreadDetailCandidatesAsync(_routes, 300, cancellationToken));
        }
        catch { }
        if (cancellationToken.IsCancellationRequested) return;

        var api = AppServices.Current.Connection.Api;
        if (api is not null)
        {
            foreach (var kind in new[] { "media", "files", "links" })
            {
                if (cancellationToken.IsCancellationRequested) return;
                try
                {
                    var remote = await api.GetChatMediaAsync(_routes, kind, limit: kind == "media" ? 120 : 60, cancellationToken: cancellationToken);
                    messagesList.AddRange(remote.Messages);
                }
                catch { }
            }
        }
        if (cancellationToken.IsCancellationRequested) return;

        var ordered = messagesList
            .OrderByDescending(message => message.DateCreated)
            .Where(message => !message.IsRetracted && !string.Equals(message.SemanticKind, "retracted", StringComparison.OrdinalIgnoreCase))
            .ToArray();

        var seenAttachmentIds = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        var mediaItems = new List<DetailsMediaItem>();
        var fileItems = new List<DetailsFileItem>();
        var links = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        var linkItems = new List<DetailsLinkItem>();

        foreach (var message in ordered)
        {
            if (linkItems.Count < 40)
            {
                var url = MessageSemantics.ExtractFirstUrl(MessageSemantics.VisibleText(message.Text));
                if (url is not null && links.Add(url))
                {
                    var host = Uri.TryCreate(url, UriKind.Absolute, out var uri) ? uri.Host : string.Empty;
                    linkItems.Add(new DetailsLinkItem(url, host));
                }
            }
            foreach (var att in message.Media)
            {
                if (!seenAttachmentIds.Add(att.Id)) continue;
                if (att.IsLinkPreview)
                {
                    if (linkItems.Count < 40 && links.Add(att.FileName))
                    {
                        var host = Uri.TryCreate(att.FileName, UriKind.Absolute, out var uri) ? uri.Host : string.Empty;
                        linkItems.Add(new DetailsLinkItem(att.FileName, host));
                    }
                    continue;
                }
                if (att.IsOpaquePreviewPayload) continue;
                if ((att.IsImage || att.IsVideo) && !att.IsStickerLike)
                {
                    mediaItems.Add(new DetailsMediaItem(message, att));
                }
                else if (!att.IsStickerLike && fileItems.Count < 60)
                {
                    fileItems.Add(new DetailsFileItem(message, att));
                }
            }
        }

        _allMedia = mediaItems;
        var previewMedia = mediaItems.Take(12).ToArray();
        MediaList.ItemsSource = previewMedia;
        MediaHeaderRow.Visibility = previewMedia.Length > 0 ? Visibility.Visible : Visibility.Collapsed;
        MediaList.Visibility = previewMedia.Length > 0 ? Visibility.Visible : Visibility.Collapsed;
        if (mediaItems.Count > previewMedia.Length)
        {
            ShowAllMediaButton.Content = string.Format(l["showAllMedia"], mediaItems.Count);
            ShowAllMediaButton.Visibility = Visibility.Visible;
        }
        else
        {
            ShowAllMediaButton.Visibility = Visibility.Collapsed;
        }
        foreach (var item in previewMedia)
        {
            _ = LoadPreviewAsync(item, cancellationToken);
        }

        FilesList.ItemsSource = fileItems;
        FilesHeader.Visibility = fileItems.Count > 0 ? Visibility.Visible : Visibility.Collapsed;
        FilesCard.Visibility = fileItems.Count > 0 ? Visibility.Visible : Visibility.Collapsed;

        LinksList.ItemsSource = linkItems;
        LinksHeader.Visibility = linkItems.Count > 0 ? Visibility.Visible : Visibility.Collapsed;
        LinksCard.Visibility = linkItems.Count > 0 ? Visibility.Visible : Visibility.Collapsed;
    }

    private async Task LoadPreviewAsync(DetailsMediaItem item, CancellationToken cancellationToken = default)
    {
        if (cancellationToken.IsCancellationRequested) return;
        var api = AppServices.Current.Connection.Api;
        if (api is null)
        {
            return;
        }
        try
        {
            var path = AppServices.Current.Media.TryGetPath(item.Attachment.Id, preview: true)
                ?? await AppServices.Current.Media.GetAsync(api, item.Attachment.Id, preview: true, cancellationToken: cancellationToken);
            if (cancellationToken.IsCancellationRequested) return;
            var file = await Windows.Storage.StorageFile.GetFileFromPathAsync(path);
            using var stream = await file.OpenAsync(Windows.Storage.FileAccessMode.Read);
            if (cancellationToken.IsCancellationRequested) return;
            var bitmap = new BitmapImage { DecodePixelWidth = 360 };
            await bitmap.SetSourceAsync(stream);
            if (cancellationToken.IsCancellationRequested) return;
            item.PreviewBrush = new ImageBrush { ImageSource = bitmap, Stretch = Stretch.UniformToFill };
        }
        catch { }
    }

    private bool _loadingMergeToggle;
    private bool _loadingSendRoute;

    /// <summary>
    /// Route grouping and explicit account linking use persistent contact identity.
    /// </summary>
    private async Task LoadRoutesCardAsync(Services.LocalizationService l)
    {
        if (_chat is null || _chat.IsGroup) return;
        var mergeKey = "chat.mergeRoutes." + (_chat.ContactId ?? _chat.Id);
        var stored = await AppServices.Current.Cache.GetSettingAsync(mergeKey);
        _loadingSendRoute=true;
        SendRoutePicker.Items.Clear();
        SendRouteLabel.Visibility=Visibility.Collapsed;
        SendRoutePicker.Visibility=Visibility.Collapsed;
        var candidates = _context?.Host.GetContactRoutes(_chat) ?? [];
        var routes = candidates.Select(route=>route.Id).ToArray();
        RoutesHeader.Visibility = Visibility.Visible;
        RoutesCard.Visibility = Visibility.Visible;
        RoutesHeader.Text = l["routes"];
        MergeRoutesLabel.Text = l["mergeRoutes"];
        RoutesListText.Text = string.Join('\n',
            candidates.Count>0 ? candidates.Select(route=>$"{route.Participants?.FirstOrDefault() ?? route.Id} · {route.ServiceLabel}") : [_chat.Participants?.FirstOrDefault() ?? _chat.Id]);
        // The merge toggle only matters when this contact actually has (or
        // had) more than one route.
        var toggleRelevant = routes.Length > 1 || stored == "0";
        MergeRoutesToggle.Visibility = Visibility.Visible;
        MergeRoutesToggle.IsEnabled = toggleRelevant && _chat.ContactId is not null;
        MergeRoutesHint.Text = _chat.ContactId is null ? l["mergeNeedsContact"] : !toggleRelevant ? l["mergeSingleRoute"] : string.Empty;
        MergeRoutesHint.Visibility = string.IsNullOrEmpty(MergeRoutesHint.Text) ? Visibility.Collapsed : Visibility.Visible;
        _loadingMergeToggle = true;
        MergeRoutesToggle.IsOn = toggleRelevant && stored != "0";
        _loadingMergeToggle = false;
        if (routes is { Length: > 1 } && MergeRoutesToggle.IsOn)
        {
            SendRouteLabel.Text=l["sendUsing"];
            SendRouteLabel.Visibility=Visibility.Visible;
            SendRoutePicker.Visibility=Visibility.Visible;
            _loadingSendRoute=true;
            foreach(var route in candidates.Where(route=>route.CanSendText))
                SendRoutePicker.Items.Add(new ComboBoxItem{Content=$"{route.Participants?.FirstOrDefault() ?? route.Id} · {route.ServiceLabel}",Tag=route.Id});
            var savedRoute=await AppServices.Current.Cache.GetSettingAsync("chat.sendRoute."+(_chat.ContactId??_chat.Id));
            var activeRoute=ContactConversationSemantics.Merge(candidates,savedRoute).PrimaryRouteId;
            SendRoutePicker.SelectedIndex=SendRoutePicker.Items.Cast<ComboBoxItem>().ToList().FindIndex(item=>string.Equals(item.Tag as string,activeRoute,StringComparison.OrdinalIgnoreCase));
        }
        _loadingSendRoute=false;
    }

    private async void MergeRoutesToggle_Toggled(object sender, RoutedEventArgs e)
    {
        if (_loadingMergeToggle || _chat is null) return;
        var mergeKey = "chat.mergeRoutes." + (_chat.ContactId ?? _chat.Id);
        await AppServices.Current.Cache.SetSettingAsync(mergeKey, MergeRoutesToggle.IsOn ? "1" : "0");
        if (_context is not null) await _context.Host.RefreshContactsAsync();
        await LoadRoutesCardAsync(AppServices.Current.Localization);
    }

    private async void SendRoutePicker_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if(_loadingSendRoute||_chat is null||SendRoutePicker.SelectedItem is not ComboBoxItem { Tag:string route })return;
        await AppServices.Current.Cache.SetSettingAsync("chat.sendRoute."+(_chat.ContactId??_chat.Id),route);
        if(_context is not null)await _context.Host.RefreshContactsAsync();
    }

    private async Task<bool> IsEnabledAsync(string prefix) =>
        string.Equals(await AppServices.Current.Cache.GetSettingAsync(prefix + PreferenceKey), "1", StringComparison.Ordinal);

    private string PreferenceKey => string.IsNullOrWhiteSpace(_chat?.ContactId) ? _chat!.Id : "contact:" + _chat.ContactId.ToUpperInvariant();

    private async void MuteToggle_Toggled(object sender, RoutedEventArgs e)
    {
        if (_loadingMute || _chat is null) return;
        var services = AppServices.Current;
        var muted = MuteToggle.IsOn;
        MuteToggle.IsEnabled = false;
        try
        {
            var api = services.Connection.Api as MicaGo.Infrastructure.Api.MicaGoApi ?? throw new InvalidOperationException("Connect to the Mac to change conversation notifications.");
            var routes = _chat.RouteIds is { Count: > 0 } ? _chat.RouteIds : [_chat.Id];
            await api.SetChatsMutedAsync(routes, muted);
            await services.Cache.SetSettingAsync("chat.muted." + PreferenceKey, "0");
            foreach (var route in routes)
                await services.Cache.SetSettingAsync("chat.muted." + route, "0");
            if (_context is not null) await _context.Host.RefreshContactsAsync();
        }
        catch (Exception error)
        {
            _loadingMute = true;
            MuteToggle.IsOn = !muted;
            _loadingMute = false;
            var dialog = new ContentDialog { XamlRoot = XamlRoot, Title = services.Localization["mute"], Content = error.Message, CloseButtonText = "OK" };
            await dialog.ShowAsync();
        }
        finally { MuteToggle.IsEnabled = true; }
    }

    private async void PinToggle_Toggled(object sender, RoutedEventArgs e)
    {
        if (_loadingPin || _chat is null) return;
        await AppServices.Current.Cache.SetSettingAsync("chat.pinned." + PreferenceKey, PinToggle.IsOn ? "1" : "0");
        if (_context is not null) await _context.Host.RefreshContactsAsync();
    }

    private void BackButton_Click(object sender, RoutedEventArgs e) => _context?.Host.ExitDetailMode();

    private async void SetAvatarButton_Click(object sender, RoutedEventArgs e)
    {
        if (_chat is null) return;
        var picker = new Windows.Storage.Pickers.FileOpenPicker();
        foreach (var ext in new[] { ".png", ".jpg", ".jpeg", ".bmp", ".webp" }) picker.FileTypeFilter.Add(ext);
        WinRT.Interop.InitializeWithWindow.Initialize(picker, WinRT.Interop.WindowNative.GetWindowHandle(App.MainWindow));
        var file = await picker.PickSingleFileAsync();
        if (file is null) return;
        await AppServices.Current.Appearance.SetCustomAvatarAsync(PreferenceKey, file.Path);
        RefreshAvatarButtons(AppServices.Current.Localization);
        if (_context is not null) await _context.Host.RefreshContactsAsync();
    }

    private async void RemoveAvatarButton_Click(object sender, RoutedEventArgs e)
    {
        if (_chat is null) return;
        await AppServices.Current.Appearance.ClearCustomAvatarAsync(PreferenceKey);
        RefreshAvatarButtons(AppServices.Current.Localization);
        if (_context is not null) await _context.Host.RefreshContactsAsync();
    }

    private async void DetailsSearchButton_Click(object sender, RoutedEventArgs e)
    {
        if (_context is null) return;
        await _context.Host.ShowConversationSearchAsync();
    }

    private async void ShowAllMediaButton_Click(object sender, RoutedEventArgs e)
    {
        if (_chat is null || _allMedia.Count == 0 || XamlRoot is null) return;
        var l = AppServices.Current.Localization;
        var grid = new GridView
        {
            SelectionMode = ListViewSelectionMode.None,
            IsItemClickEnabled = true,
            ItemsSource = _allMedia,
            MaxHeight = 520,
        };
        grid.ItemTemplate = (DataTemplate)Microsoft.UI.Xaml.Markup.XamlReader.Load("""
            <DataTemplate xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation">
                <Grid Width="136" Height="104" Margin="4" ToolTipService.ToolTip="{Binding Label}">
                    <Rectangle Fill="{Binding PreviewBrush}" RadiusX="8" RadiusY="8" />
                    <Border HorizontalAlignment="Left" VerticalAlignment="Bottom" Margin="6" Padding="6,2" CornerRadius="4"
                            Background="#99000000" Visibility="{Binding VideoBadgeVisibility}">
                        <FontIcon FontSize="11" Foreground="White" Glyph="&#xE768;" />
                    </Border>
                </Grid>
            </DataTemplate>
            """);
        foreach (var item in _allMedia.Skip(12)) _ = LoadPreviewAsync(item, _pageCts?.Token ?? CancellationToken.None);
        DetailsMediaItem? picked = null;
        var dialog = new ContentDialog
        {
            XamlRoot = XamlRoot,
            RequestedTheme = ActualTheme,
            Title = string.Format(l["allMediaTitle"], _chat.Title),
            Content = new Grid { MinWidth = 560, Children = { grid } },
            CloseButtonText = l["close"],
        };
        grid.ItemClick += (_, args) =>
        {
            if (args.ClickedItem is DetailsMediaItem clicked)
            {
                picked = clicked;
                dialog.Hide();
            }
        };
        await dialog.ShowAsync();
        if (picked is not null && AppServices.Current.Connection.Api is not null)
        {
            try
            {
                await Services.MediaViewerService.ShowAsync(
                    XamlRoot,
                    picked.Message,
                    picked.Attachment,
                    _routes,
                    _allMedia.Select(m => m.Attachment).ToArray());
            }
            catch { }
        }
    }

    private async void MediaTile_Tapped(object sender, Microsoft.UI.Xaml.Input.TappedRoutedEventArgs e)
    {
        if (sender is FrameworkElement { DataContext: DetailsMediaItem item } && XamlRoot is not null && AppServices.Current.Connection.Api is not null)
        {
            try
            {
                await Services.MediaViewerService.ShowAsync(
                    XamlRoot,
                    item.Message,
                    item.Attachment,
                    _routes,
                    _allMedia.Select(m => m.Attachment).ToArray());
            }
            catch { }
        }
    }

    private async void SharedFileButton_Click(object sender, RoutedEventArgs e)
    {
        if (sender is not FrameworkElement { DataContext: DetailsFileItem item } || AppServices.Current.Connection.Api is not { } api) return;
        try
        {
            var path = await AppServices.Current.Media.GetLaunchablePathAsync(api, item.Attachment.Id, item.Attachment.FileName);
            await Windows.System.Launcher.LaunchFileAsync(await Windows.Storage.StorageFile.GetFileFromPathAsync(path));
        }
        catch { }
    }

    private async void SharedLinkButton_Click(object sender, RoutedEventArgs e)
    {
        if (sender is not FrameworkElement { DataContext: DetailsLinkItem item }) return;
        if (Uri.TryCreate(item.Url, UriKind.Absolute, out var uri) && (uri.Scheme == Uri.UriSchemeHttp || uri.Scheme == Uri.UriSchemeHttps))
        {
            try { await Windows.System.Launcher.LaunchUriAsync(uri); } catch { }
        }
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

public sealed record DetailsLinkItem(string Url, string Host);

public sealed class DetailsMediaItem : System.ComponentModel.INotifyPropertyChanged
{
    private Brush _previewBrush;

    public DetailsMediaItem(Message message, Attachment attachment)
    {
        Message = message;
        Attachment = attachment;
        _previewBrush = Application.Current.Resources.TryGetValue("SubtleFillColorSecondaryBrush", out var value) && value is Brush brush
            ? brush
            : new SolidColorBrush(Microsoft.UI.Colors.Gray);
    }

    public Message Message { get; }
    public Attachment Attachment { get; }
    public string Label => Attachment.FileName;
    public Visibility VideoBadgeVisibility => Attachment.IsVideo ? Visibility.Visible : Visibility.Collapsed;

    public Brush PreviewBrush
    {
        get => _previewBrush;
        set
        {
            _previewBrush = value;
            PropertyChanged?.Invoke(this, new(nameof(PreviewBrush)));
        }
    }

    public event System.ComponentModel.PropertyChangedEventHandler? PropertyChanged;
}
