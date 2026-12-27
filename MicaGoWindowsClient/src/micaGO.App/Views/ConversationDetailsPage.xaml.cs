using System.Collections.ObjectModel;
using System.Numerics;
using System.Runtime.CompilerServices;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Hosting;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Microsoft.UI.Xaml.Navigation;
using MicaGo.App.Services;
using MicaGo.Core.Models;
using Windows.UI.ViewManagement;

namespace MicaGo.App.Views;

public sealed partial class ConversationDetailsPage : Page
{
    private bool _muted;
    private bool _pinned;
    private ChatSummary? _chat;
    private ShellNavigationContext? _context;
    private readonly ObservableCollection<DetailsMediaItem> _allMedia = [];
    private IReadOnlyList<string> _routes = [];
    private CancellationTokenSource? _pageCts;

    public ConversationDetailsPage() => InitializeComponent();

    protected override void OnNavigatedFrom(NavigationEventArgs e)
    {
        base.OnNavigatedFrom(e);
        SaveDetailsSnapshot();
        if (_chat is not null) _chat.PropertyChanged -= ChatPropertyChanged;
        _pageCts?.Cancel();
        _pageCts?.Dispose();
        _pageCts = null;
        ResetRevealVisual(SharedContentSection);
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

        ResetRevealVisual(SharedContentSection);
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

        var pinTask = IsEnabledAsync("chat.pinned.");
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

    private async Task LoadParticipantsAsync(CancellationToken cancellationToken)
    {
        if (_chat?.Participants is not { Count: > 0 } rawParticipants) return;
        var distinct = rawParticipants.Distinct(StringComparer.OrdinalIgnoreCase).ToArray();
        var resolved = await Task.WhenAll(distinct.Select(async identity =>
        {
            var contact = await AppServices.Current.Cache.ResolveContactAsync(identity);
            return new DetailsParticipantItem(
                DisplayName: contact?.DisplayName ?? identity,
                HandleSubtitle: contact is not null ? identity : null,
                AvatarImage: Ui.Image(contact?.AvatarPath));
        }));
        if (cancellationToken.IsCancellationRequested) return;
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

    private sealed class PageState
    {
        public string? Cursor;
        public HashSet<string> Cursors { get; } = new(StringComparer.Ordinal);
        public bool More = true;
        public bool Busy;
        public bool Failed;
        public HashSet<string> Seen { get; } = new(StringComparer.Ordinal);
    }

    private readonly Dictionary<string, PageState> _pages = new();
    private readonly ObservableCollection<DetailsFileItem> _files = [];
    private readonly ObservableCollection<DetailsLinkItem> _links = [];
    private string _selected = "";
    private int _localOffset;
    private bool _localMore;
    private bool _readingLocal;
    private bool _hasMembers;

    private async Task LoadDetailsContentAsync(CancellationToken token)
    {
        _selected = "";
        _pages.Clear();
        _allMedia.Clear();
        _files.Clear();
        _links.Clear();
        _localOffset = 0;
        _localMore = true;
        _readingLocal = false;
        MediaList.ItemsSource = _allMedia;
        FilesList.ItemsSource = _files;
        LinksList.ItemsSource = _links;
        MembersTab.Visibility = Visible(_hasMembers);
        UpdateFilterLayout();
        foreach (var kind in new[] { "media", "files", "links" })
            _pages[kind] = new PageState { More = AppServices.Current.Connection.Api != null };

        var routeKey = MediaGalleryCache.RouteKey(_routes);
        var cached = MediaGalleryCache.TryGetDetails(routeKey);
        if (cached is not null)
        {
            foreach (var item in cached.Media)
            {
                _allMedia.Add(item);
                _pages["media"].Seen.Add(item.Attachment.Id);
            }
            foreach (var item in cached.Files)
            {
                _files.Add(item);
                _pages["files"].Seen.Add(item.Attachment.Id);
            }
            foreach (var item in cached.Links)
            {
                _links.Add(item);
                _pages["links"].Seen.Add(item.Url);
            }
            foreach (var (kind, state) in cached.Pages)
            {
                if (_pages.TryGetValue(kind, out var page))
                {
                    page.Cursor = state.Cursor;
                    page.More = state.More && AppServices.Current.Connection.Api != null;
                    foreach (var cursor in state.Cursors) page.Cursors.Add(cursor);
                }
            }
            _localOffset = cached.LocalOffset;
            _localMore = cached.LocalMore;

            if (_hasMembers) SelectTab("members");
            else if (FirstAvailable() is { } cachedFirst) SelectTab(cachedFirst);
            else SelectTab("media");

            // Quietly merge any newly arrived head items without blanking the grid.
            var headTasks = new List<Task> { RefreshLocalHeadAsync(token) };
            if (AppServices.Current.Connection.Api != null)
            {
                foreach (var kind in _pages.Keys)
                    headTasks.Add(RefreshRemoteHeadAsync(kind, token));
            }
            await Task.WhenAll(headTasks);
            if (token.IsCancellationRequested) return;
            SaveDetailsSnapshot();
            RefreshTab();
            return;
        }

        if (_hasMembers) SelectTab("members");
        await ReadLocalAsync(token);
        if (token.IsCancellationRequested) return;
        if (!_hasMembers && FirstAvailable() is { } first) SelectTab(first);
        var tasks = _pages.Keys.Select(kind => ReadRemoteAsync(kind, token)).ToArray();
        RefreshTab();
        await Task.WhenAll(tasks);
        if (token.IsCancellationRequested) return;
        if (_selected == "")
        {
            var initial = FirstAvailable() ?? _pages.Keys.FirstOrDefault(k => _pages[k].More);
            if (initial != null || _localMore) SelectTab(initial ?? "media");
        }
        SaveDetailsSnapshot();
        RefreshTab();
    }

    private void SaveDetailsSnapshot()
    {
        if (_routes.Count == 0 || _pages.Count == 0) return;
        var key = MediaGalleryCache.RouteKey(_routes);
        if (string.IsNullOrEmpty(key)) return;
        var pageCopies = _pages.ToDictionary(
            kv => kv.Key,
            kv => new CachedPageCursor(kv.Value.Cursor, kv.Value.More, kv.Value.Cursors.ToArray()),
            StringComparer.Ordinal);
        MediaGalleryCache.SaveDetails(key, new CachedDetailsSnapshot(
            _allMedia.ToArray(),
            _files.ToArray(),
            _links.ToArray(),
            pageCopies,
            _localOffset,
            _localMore));
    }

    private async Task RefreshLocalHeadAsync(CancellationToken token)
    {
        try
        {
            var rows = await AppServices.Current.Cache.GetThreadDetailCandidatesAsync(_routes, 48, token, 0);
            if (token.IsCancellationRequested) return;
            foreach (var kind in _pages.Keys) AddRows(kind, rows);
        }
        catch { }
    }

    private async Task RefreshRemoteHeadAsync(string kind, CancellationToken token)
    {
        try
        {
            var api = AppServices.Current.Connection.Api;
            if (api == null) return;
            var result = await api.GetChatMediaAsync(_routes, kind, 24, null, token);
            var hidden = await AppServices.Current.Cache.GetHiddenMessageKeysAsync(token);
            if (token.IsCancellationRequested) return;
            AddRows(kind, result.Messages.Where(m => !hidden.Contains(m.Id) && !hidden.Contains(m.ServerKey)));
        }
        catch { }
    }

    private string? FirstAvailable() => _pages.Keys.FirstOrDefault(k => Count(k) > 0);
    private int Count(string kind) => kind switch
    {
        "media" => _allMedia.Count, "files" => _files.Count, "links" => _links.Count, _ => 0
    };

    private async Task ReadLocalAsync(CancellationToken token)
    {
        const int batchSize = 120;
        _readingLocal = true;
        try
        {
            var rows = await AppServices.Current.Cache.GetThreadDetailCandidatesAsync(_routes, batchSize, token, _localOffset);
            if (token.IsCancellationRequested) return;
            _localOffset += rows.Count;
            _localMore = rows.Count == batchSize;
            foreach (var kind in _pages.Keys) AddRows(kind, rows);
        }
        catch { if (!token.IsCancellationRequested) _localMore = false; }
        finally { if (!token.IsCancellationRequested) _readingLocal = false; }
    }

    private async Task ReadRemoteAsync(string kind, CancellationToken token)
    {
        var page = _pages[kind];
        if (page.Busy || !page.More) return;
        page.Busy = true;
        page.Failed = false;
        try
        {
            var api = AppServices.Current.Connection.Api;
            if (api == null) { page.More = false; return; }
            var result = await api.GetChatMediaAsync(_routes, kind, 48, page.Cursor, token);
            var hidden = await AppServices.Current.Cache.GetHiddenMessageKeysAsync(token);
            if (token.IsCancellationRequested) return;
            AddRows(kind, result.Messages.Where(m => !hidden.Contains(m.Id) && !hidden.Contains(m.ServerKey)));
            page.More = result.HasMore && !string.IsNullOrEmpty(result.NextCursor) && page.Cursors.Add(result.NextCursor);
            page.Cursor = result.NextCursor;
        }
        catch (OperationCanceledException) when (token.IsCancellationRequested) { }
        catch { page.Failed = true; }
        finally { page.Busy = false; }
    }

    private void AddRows(string kind, IEnumerable<Message> rows)
    {
        var seen = _pages[kind].Seen;
        void AddLink(Message message, string? url)
        {
            if (!Uri.TryCreate(url, UriKind.Absolute, out var uri) || uri.Scheme is not ("http" or "https") || !seen.Add(url!)) return;
            InsertOrdered(_links, new DetailsLinkItem(url!, uri.Host, message), item => item.Message);
        }

        foreach (var message in rows.OrderByDescending(m => m.DateCreated))
        {
            if (message.IsRetracted || string.Equals(message.SemanticKind, "retracted", StringComparison.OrdinalIgnoreCase)) continue;
            if (kind == "links")
            {
                AddLink(message, MessageSemantics.ExtractFirstUrl(MessageSemantics.VisibleText(message.Text)));
                foreach (var att in message.Media.Where(a => a.IsLinkPreview)) AddLink(message, att.FileName);
                continue;
            }
            foreach (var att in message.Media)
            {
                if (att.IsLinkPreview || att.IsOpaquePreviewPayload || att.IsStickerLike ||
                    (kind == "media") != (att.IsImage || att.IsVideo) || !seen.Add(att.Id)) continue;
                if (kind == "media") InsertOrdered(_allMedia, new DetailsMediaItem(message, att), item => item.Message);
                else InsertOrdered(_files, new DetailsFileItem(message, att), item => item.Message);
            }
        }
    }

    private static void InsertOrdered<T>(ObservableCollection<T> items, T item, Func<T, Message> source)
    {
        int lo = 0, hi = items.Count;
        while (lo < hi)
        {
            var mid = (lo + hi) / 2;
            if (source(items[mid]).DateCreated < source(item).DateCreated) hi = mid;
            else lo = mid + 1;
        }
        items.Insert(lo, item);
    }

    private static Visibility Visible(bool show) => show ? Visibility.Visible : Visibility.Collapsed;

    private void Filter_Click(object sender, RoutedEventArgs e) => SelectTab((string)((Button)sender).Tag);

    private void UpdateFilterLayout()
    {
        Filters.ColumnDefinitions.Clear();
        var col = 0;
        foreach (var button in Filters.Children.OfType<Button>())
        {
            if (button.Visibility != Visibility.Visible) continue;
            Filters.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            Grid.SetColumn(button, col++);
        }
        FiltersBorder.MinWidth = col >= 4 ? 360 : 280;
        FiltersBorder.MaxWidth = col >= 4 ? 480 : 380;
    }

    private void SelectTab(string kind)
    {
        _selected = kind;
        var accent = new UISettings().GetColorValue(UIColorType.Accent);
        foreach (var button in Filters.Children.OfType<Button>())
        {
            var selected = (string)button.Tag == kind;
            button.Background = new SolidColorBrush(selected ? accent : Microsoft.UI.Colors.Transparent) { Opacity = .25 };
            button.BorderThickness = new Thickness(0);
            button.CornerRadius = new CornerRadius(16);
            button.Padding = new Thickness(12, 6, 12, 6);
        }
        if (SharedContentSection.Visibility != Visibility.Visible)
        {
            SharedContentSection.Visibility = Visibility.Visible;
            PlaySectionReveal(SharedContentSection, fromY: 6f);
        }
        RefreshTab();
    }

    private void RefreshTab()
    {
        if (_selected == "" || _pageCts == null) return;
        ParticipantsCard.Visibility = Visible(_selected == "members");
        MediaList.Visibility = Visible(_selected == "media");
        FilesCard.Visibility = Visible(_selected == "files" && _files.Count > 0);
        LinksCard.Visibility = Visible(_selected == "links" && _links.Count > 0);
        _pages.TryGetValue(_selected, out var page);
        var busy = page != null && (page.Busy || _readingLocal);
        PageProgress.IsActive = busy;
        PageProgress.Visibility = Visible(busy);
        PageRetry.Visibility = Visible(page?.Failed == true && !busy);
        EmptyTab.Visibility = Visible(page != null && !busy && !page.More && !_localMore && Count(_selected) == 0);
        if (page != null && !busy && (page.More && !page.Failed || _localMore))
            DispatcherQueue.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Low, () =>
            {
                if (_pageCts == null) return;
                DetailScroll.UpdateLayout();
                LoadNext();
            });
    }

    private void DetailScroll_ViewChanged(object sender, ScrollViewerViewChangedEventArgs e) => LoadNext();
    private void DetailScroll_SizeChanged(object sender, SizeChangedEventArgs e) => LoadNext();
    private void PageRetry_Click(object sender, RoutedEventArgs e) => LoadNext(retry: true);

    private async void LoadNext(bool retry = false)
    {
        if (_pageCts == null || !_pages.TryGetValue(_selected, out var page) || page.Busy || _readingLocal ||
            (!retry && (DetailScroll.ViewportHeight <= 0 || DetailScroll.ScrollableHeight - DetailScroll.VerticalOffset > 240))) return;
        var token = _pageCts.Token;
        Task next;
        if (page.More && (!page.Failed || retry)) next = ReadRemoteAsync(_selected, token);
        else if (_localMore) next = ReadLocalAsync(token);
        else return;
        if (!next.IsCompleted) RefreshTab();
        await next;
        if (!token.IsCancellationRequested)
        {
            SaveDetailsSnapshot();
            RefreshTab();
        }
    }

    private static void ResetRevealVisual(UIElement element)
    {
        ElementCompositionPreview.SetIsTranslationEnabled(element, true);
        var visual = ElementCompositionPreview.GetElementVisual(element);
        visual.StopAnimation("Translation");
        visual.StopAnimation("Opacity");
        visual.Properties.InsertVector3("Translation", Vector3.Zero);
        visual.Opacity = 1f;
    }

    private static void PlaySectionReveal(UIElement element, float fromY)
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

        var opacity = compositor.CreateScalarKeyFrameAnimation();
        opacity.InsertKeyFrame(0f, 0f);
        opacity.InsertKeyFrame(1f, 1f, easing);
        opacity.Duration = TimeSpan.FromMilliseconds(160);

        visual.Properties.InsertVector3("Translation", Vector3.Zero);
        visual.Opacity = 1f;
        visual.StartAnimation("Opacity", opacity);

        if (fromY != 0f)
        {
            var translation = compositor.CreateVector3KeyFrameAnimation();
            translation.InsertKeyFrame(0f, new Vector3(0f, fromY, 0f));
            translation.InsertKeyFrame(1f, Vector3.Zero, easing);
            translation.Duration = TimeSpan.FromMilliseconds(200);
            visual.StartAnimation("Translation", translation);
        }
    }

    private readonly ConditionalWeakTable<Image, CancellationTokenSource> _tileCts = new();
    private readonly ConditionalWeakTable<Image, CancellationTokenSource> _linkCts = new();

    private void CancelTileLoad(Image image)
    {
        if (_tileCts.TryGetValue(image, out var existing))
        {
            _tileCts.Remove(image);
            try { existing.Cancel(); } catch { }
            existing.Dispose();
        }
    }

    private void CancelLinkLoad(Image image)
    {
        if (_linkCts.TryGetValue(image, out var existing))
        {
            _linkCts.Remove(image);
            try { existing.Cancel(); } catch { }
            existing.Dispose();
        }
    }

    private async Task LoadPreviewAsync(Image image, DetailsMediaItem item, CancellationTokenSource tileCts)
    {
        var cancellationToken = tileCts.Token;
        if (cancellationToken.IsCancellationRequested) return;
        var api = AppServices.Current.Connection.Api;
        IDisposable? lease = null;
        try
        {
            lease = await MediaGalleryCache.AcquirePreviewSlotAsync(cancellationToken);
            if (cancellationToken.IsCancellationRequested || !ReferenceEquals(image.Tag, item)) return;
            var id = item.Attachment.Id;
            var path = AppServices.Current.Media.TryGetThumbnailPath(id, includeGrid: true);
            if (path == null)
            {
                if (api == null) return;
                path = await AppServices.Current.Media.GetThumbnailAsync(api, id, cancellationToken, includeGrid: true);
            }
            if (cancellationToken.IsCancellationRequested || !ReferenceEquals(image.Tag, item)) return;
            var file = await Windows.Storage.StorageFile.GetFileFromPathAsync(path);
            using var stream = await file.OpenAsync(Windows.Storage.FileAccessMode.Read);
            if (cancellationToken.IsCancellationRequested || !ReferenceEquals(image.Tag, item)) return;
            var bitmap = new BitmapImage
            {
                DecodePixelWidth = 280,
                DecodePixelType = DecodePixelType.Logical,
            };
            await bitmap.SetSourceAsync(stream);
            if (cancellationToken.IsCancellationRequested) return;
            if (!AppServices.Current.Media.AccessAllowed) return;
            MediaGalleryCache.PutGridBitmap(id, bitmap);
            MediaGalleryCache.EnsureGridThumbnailInBackground(id, path);
            if (ReferenceEquals(image.Tag, item) && ReferenceEquals(image.DataContext, item))
                image.Source = bitmap;
        }
        catch { }
        finally
        {
            lease?.Dispose();
            if (_tileCts.TryGetValue(image, out var current) && ReferenceEquals(current, tileCts))
            {
                _tileCts.Remove(image);
                tileCts.Dispose();
            }
        }
    }

    private bool _loadingMergeToggle;
    private bool _loadingSendRoute;

    private void PrepareRoutesCardSync(Services.LocalizationService l)
    {
        if (_chat is null || _chat.IsGroup) return;
        var candidates = _context?.Host.GetContactRoutes(_chat) ?? [];
        RoutesHeader.Visibility = Visibility.Visible;
        RoutesCard.Visibility = Visibility.Visible;
        RoutesHeader.Text = l["routes"];
        MergeRoutesLabel.Text = l["mergeRoutes"];
        RoutesListText.Text = string.Join('\n',
            candidates.Count > 0 ? candidates.Select(route => $"{route.Participants?.FirstOrDefault() ?? route.Id} · {route.ServiceLabel}") : [_chat.Participants?.FirstOrDefault() ?? _chat.Id]);

        var likelyMerged = candidates.Count > 1 && (_chat.RouteIds?.Count ?? 0) > 1;
        MergeRoutesToggle.Visibility = Visibility.Visible;
        MergeRoutesToggle.IsEnabled = false;
        MergeRoutesHint.Text = _chat.ContactId is null ? l["mergeNeedsContact"] : candidates.Count <= 1 ? l["mergeSingleRoute"] : string.Empty;
        MergeRoutesHint.Visibility = string.IsNullOrEmpty(MergeRoutesHint.Text) ? Visibility.Collapsed : Visibility.Visible;
        _loadingMergeToggle = true;
        MergeRoutesToggle.IsOn = likelyMerged;
        _loadingMergeToggle = false;

        _loadingSendRoute = true;
        SendRoutePicker.Items.Clear();
        SendRouteLabel.Text = l["sendUsing"];
        SendRouteLabel.Visibility = likelyMerged ? Visibility.Visible : Visibility.Collapsed;
        SendRoutePicker.Visibility = likelyMerged ? Visibility.Visible : Visibility.Collapsed;
        if (likelyMerged)
        {
            foreach (var route in candidates.Where(route => route.CanSendText))
                SendRoutePicker.Items.Add(new ComboBoxItem { Content = $"{route.Participants?.FirstOrDefault() ?? route.Id} · {route.ServiceLabel}", Tag = route.Id });
        }
        _loadingSendRoute = false;
    }

    /// <summary>
    /// Route grouping and explicit account linking use persistent contact identity.
    /// </summary>
    private async Task LoadRoutesCardAsync(Services.LocalizationService l, CancellationToken cancellationToken = default)
    {
        if (_chat is null || _chat.IsGroup) return;
        var mergeKey = "chat.mergeRoutes." + (_chat.ContactId ?? _chat.Id);
        var stored = await AppServices.Current.Cache.GetSettingAsync(mergeKey);
        if (cancellationToken.IsCancellationRequested) return;
        _loadingSendRoute = true;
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
            SendRoutePicker.Items.Clear();
            foreach(var route in candidates.Where(route=>route.CanSendText))
                SendRoutePicker.Items.Add(new ComboBoxItem{Content=$"{route.Participants?.FirstOrDefault() ?? route.Id} · {route.ServiceLabel}",Tag=route.Id});
            var savedRoute=await AppServices.Current.Cache.GetSettingAsync("chat.sendRoute."+(_chat.ContactId??_chat.Id));
            if (cancellationToken.IsCancellationRequested) return;
            var activeRoute=ContactConversationSemantics.Merge(candidates,savedRoute).PrimaryRouteId;
            SendRoutePicker.SelectedIndex=SendRoutePicker.Items.Cast<ComboBoxItem>().ToList().FindIndex(item=>string.Equals(item.Tag as string,activeRoute,StringComparison.OrdinalIgnoreCase));
        }
        else
        {
            SendRoutePicker.Items.Clear();
            SendRouteLabel.Visibility = Visibility.Collapsed;
            SendRoutePicker.Visibility = Visibility.Collapsed;
        }
        _loadingSendRoute=false;
    }

    private async void MergeRoutesToggle_Toggled(object sender, RoutedEventArgs e)
    {
        if (_loadingMergeToggle || _chat is null) return;
        var mergeKey = "chat.mergeRoutes." + (_chat.ContactId ?? _chat.Id);
        await AppServices.Current.Cache.SetSettingAsync(mergeKey, MergeRoutesToggle.IsOn ? "1" : "0");
        if (_context is not null) await _context.Host.RefreshContactsAsync();
        await LoadRoutesCardAsync(AppServices.Current.Localization, _pageCts?.Token ?? CancellationToken.None);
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
        if (_chat is null) return;
        var services = AppServices.Current;
        var muted = !_muted;
        MuteButton.IsEnabled = false;
        try
        {
            var api = services.Connection.Api as MicaGo.Infrastructure.Api.MicaGoApi ?? throw new InvalidOperationException("Connect to the Mac to change conversation notifications.");
            var routes = _chat.RouteIds is { Count: > 0 } ? _chat.RouteIds : [_chat.Id];
            await api.SetChatsMutedAsync(routes, muted);
            _muted = muted;
            UpdateActions();
            await services.Cache.SetSettingAsync("chat.muted." + PreferenceKey, "0");
            foreach (var route in routes)
                await services.Cache.SetSettingAsync("chat.muted." + route, "0");
            if (_context is not null) await _context.Host.RefreshContactsAsync();
        }
        catch (Exception error)
        {
            if (_pageCts is null) return;
            var dialog = new ContentDialog { XamlRoot = XamlRoot, Title = services.Localization["mute"], Content = error.Message, CloseButtonText = "OK" };
            await dialog.ShowAsync();
        }
        finally { MuteButton.IsEnabled = true; }
    }

    private async void PinButton_Click(object sender, RoutedEventArgs e)
    {
        if (_chat is null) return;
        PinButton.IsEnabled = false;
        try
        {
            await AppServices.Current.Cache.SetSettingAsync("chat.pinned." + PreferenceKey, _pinned ? "0" : "1");
            _pinned = !_pinned;
            UpdateActions();
            if (_context is not null) await _context.Host.RefreshContactsAsync();
        }
        catch (Exception error)
        {
            if (_pageCts is not null)
                await new ContentDialog { XamlRoot = XamlRoot, Title = PinLabel.Text, Content = error.Message, CloseButtonText = "OK" }.ShowAsync();
        }
        finally { PinButton.IsEnabled = true; }
    }

    private void BackButton_Click(object sender, RoutedEventArgs e) => _context?.Host.ExitDetailMode();

    private async void SetAvatarButton_Click(object sender, RoutedEventArgs e) => await EditAvatarAsync(false);
    private async void RemoveAvatarButton_Click(object sender, RoutedEventArgs e) => await EditAvatarAsync(true);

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
            if (!token.IsCancellationRequested)
                await new ContentDialog { XamlRoot = XamlRoot, Title = l["edit"], Content = l["avatarFailed"], CloseButtonText = l["close"] }.ShowAsync();
        }
        finally { EditButton.IsEnabled = true; }
    }

    private async void DetailsSearchButton_Click(object sender, RoutedEventArgs e)
    {
        if (_context is null) return;
        await _context.Host.ShowConversationSearchAsync();
    }

    private void MediaTile_Loaded(object sender, RoutedEventArgs e) => StartPreview((FrameworkElement)sender);
    private void MediaTile_DataContextChanged(FrameworkElement sender, DataContextChangedEventArgs e)
    {
        if (sender.IsLoaded) StartPreview(sender);
    }

    private void MediaTile_Unloaded(object sender, RoutedEventArgs e)
    {
        if (sender is Button { Content: Grid grid } && grid.Children[0] is Image image)
        {
            CancelTileLoad(image);
            image.Tag = null;
            image.Source = null;
        }
    }

    private void StartPreview(FrameworkElement tile)
    {
        if (_pageCts == null || tile is not Button { DataContext: DetailsMediaItem item, Content: Grid grid }
            || grid.Children[0] is not Image image) return;
        if (image.Tag is DetailsMediaItem current
            && string.Equals(current.Attachment.Id, item.Attachment.Id, StringComparison.OrdinalIgnoreCase)
            && image.Source is not null)
        {
            image.Tag = item;
            return;
        }
        CancelTileLoad(image);
        image.Tag = item;
        if (MediaGalleryCache.TryGetGridBitmap(item.Attachment.Id) is { } cached)
        {
            image.Source = cached;
            return;
        }
        image.Source = null;
        var tileCts = CancellationTokenSource.CreateLinkedTokenSource(_pageCts.Token);
        _tileCts.AddOrUpdate(image, tileCts);
        _ = LoadPreviewAsync(image, item, tileCts);
    }

    private async void MediaTile_Click(object sender, RoutedEventArgs e)
    {
        if (sender is FrameworkElement { DataContext: DetailsMediaItem item } && XamlRoot is not null)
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

    private void LinkRow_Loaded(object sender, RoutedEventArgs e) => StartFaviconLoad((FrameworkElement)sender);

    private void LinkRow_DataContextChanged(FrameworkElement sender, DataContextChangedEventArgs e)
    {
        if (sender.IsLoaded) StartFaviconLoad(sender);
    }

    private void LinkRow_Unloaded(object sender, RoutedEventArgs e)
    {
        if (TryGetLinkIconControls(sender, out var fallback, out var image))
        {
            CancelLinkLoad(image);
            image.Tag = null;
            image.Source = null;
            image.Visibility = Visibility.Collapsed;
            fallback.Visibility = Visibility.Visible;
        }
    }

    private static bool TryGetLinkIconControls(object sender, out FontIcon fallback, out Image image)
    {
        if (sender is Button { Content: Grid rowGrid } &&
            rowGrid.Children.Count > 0 &&
            rowGrid.Children[0] is Border { Child: Grid iconGrid } &&
            iconGrid.Children.Count >= 2 &&
            iconGrid.Children[0] is FontIcon icon &&
            iconGrid.Children[1] is Image img)
        {
            fallback = icon;
            image = img;
            return true;
        }
        fallback = null!;
        image = null!;
        return false;
    }

    private void StartFaviconLoad(FrameworkElement row)
    {
        if (_pageCts is null ||
            row.DataContext is not DetailsLinkItem item ||
            !TryGetLinkIconControls(row, out var fallback, out var image))
        {
            return;
        }
        if (image.Tag is DetailsLinkItem current &&
            string.Equals(current.Url, item.Url, StringComparison.Ordinal) &&
            image.Source is not null)
        {
            image.Tag = item;
            image.Visibility = Visibility.Visible;
            fallback.Visibility = Visibility.Collapsed;
            return;
        }
        CancelLinkLoad(image);
        image.Tag = item;
        if (FaviconService.TryGetMemoryBitmap(item.Url) is { } cached)
        {
            image.Source = cached;
            image.Visibility = Visibility.Visible;
            fallback.Visibility = Visibility.Collapsed;
            return;
        }
        image.Source = null;
        image.Visibility = Visibility.Collapsed;
        fallback.Visibility = Visibility.Visible;
        var linkCts = CancellationTokenSource.CreateLinkedTokenSource(_pageCts.Token);
        _linkCts.AddOrUpdate(image, linkCts);
        _ = LoadFaviconAsync(fallback, image, item, linkCts);
    }

    private async Task LoadFaviconAsync(FontIcon fallback, Image image, DetailsLinkItem item, CancellationTokenSource linkCts)
    {
        try
        {
            var bitmap = await FaviconService.LoadBitmapAsync(item.Url, linkCts.Token);
            if (linkCts.Token.IsCancellationRequested ||
                bitmap is null ||
                !ReferenceEquals(image.Tag, item) ||
                !ReferenceEquals(image.DataContext, item))
            {
                return;
            }
            image.Source = bitmap;
            image.Visibility = Visibility.Visible;
            fallback.Visibility = Visibility.Collapsed;
        }
        catch { }
        finally
        {
            if (_linkCts.TryGetValue(image, out var current) && ReferenceEquals(current, linkCts))
            {
                _linkCts.Remove(image);
                linkCts.Dispose();
            }
        }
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

public sealed record DetailsLinkItem(string Url, string Host, Message Message);

public sealed record DetailsMediaItem(Message Message, Attachment Attachment)
{
    public string Label => Attachment.FileName;
    public Visibility VideoBadgeVisibility => Attachment.IsVideo ? Visibility.Visible : Visibility.Collapsed;
}
