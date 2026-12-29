using Microsoft.UI.Composition.SystemBackdrops;
using Microsoft.UI.Input;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using MicaGo.Core.Models;
using MicaGo.Core.Utilities;
using Windows.ApplicationModel.DataTransfer;
using Windows.Media.Core;
using Windows.Media.Playback;
using Windows.Storage;
using Windows.Storage.Pickers;
using Windows.Storage.Streams;
using Windows.System;
using Windows.UI.Core;

namespace MicaGo.App.Services;

public static class MediaViewerService
{
#if MICAGO_VISUAL_CHECK
    internal static Action<Window, Image, Button>? CheckViewer;
#endif

    private static void EnsureAccess()
    {
        if (AppServices.Current.Connection.TokenRejected || !AppServices.Current.Media.AccessAllowed)
            throw new MicaGo.Infrastructure.Api.MicaGoApiException("Pair again to access media.", 401);
    }

    public static async Task ShowAsync(
        XamlRoot root,
        Message message,
        Attachment selected,
        IReadOnlyList<string>? routeIds = null,
        IReadOnlyList<Attachment>? preloadedMedia = null)
    {
        try
        {
            var media = await LoadMediaListAsync(message, selected, routeIds, preloadedMedia);
            var index = Math.Max(0, media.FindIndex(item => string.Equals(item.Id, selected.Id, StringComparison.OrdinalIgnoreCase)));
            var session = new ViewerSession(root, media, index);
            await session.RunAsync();
        }
        catch
        {
            var l = AppServices.Current.Localization;
            await new ContentDialog
            {
                XamlRoot = root,
                Title = l[AppServices.Current.Connection.TokenRejected ? "pairAgain" : "viewerFailed"],
                CloseButtonText = l["close"],
            }.ShowAsync();
        }
    }

    private static async Task<List<Attachment>> LoadMediaListAsync(
        Message message,
        Attachment selected,
        IReadOnlyList<string>? routeIds,
        IReadOnlyList<Attachment>? preloadedMedia)
    {
        EnsureAccess();
        List<Attachment> media;
        if (preloadedMedia is { Count: > 0 })
        {
            media = preloadedMedia
                .Where(item => item.IsImage || item.IsVideo || item.IsAudio)
                .DistinctBy(item => item.Id, StringComparer.OrdinalIgnoreCase)
                .ToList();
        }
        else
        {
            var routes = routeIds is { Count: > 0 } ? routeIds : [message.ChatId];
            IReadOnlyList<Message> messages;
            try { messages = await AppServices.Current.Cache.GetThreadDetailCandidatesAsync(routes, 400); }
            catch { messages = []; } // Navigation is optional for the selected attachment.
            EnsureAccess();
            media = messages
                .OrderBy(row => row.DateCreated)
                .Where(row => !row.IsRetracted && !string.Equals(row.SemanticKind, "retracted", StringComparison.OrdinalIgnoreCase))
                .SelectMany(row => row.Media)
                .Where(item => (item.IsImage || item.IsVideo || item.IsAudio) && (!item.IsStickerLike || item.Id == selected.Id))
                .DistinctBy(item => item.Id, StringComparer.OrdinalIgnoreCase)
                .ToList();
        }

        if (!media.Any(item => string.Equals(item.Id, selected.Id, StringComparison.OrdinalIgnoreCase)))
        {
            media.Add(selected);
        }
        return media;
    }

    private static async Task SaveAsAsync(Window window, Attachment attachment)
    {
        EnsureAccess();
        var picker = new FileSavePicker { SuggestedFileName = attachment.FileName };
        var extension = Path.GetExtension(attachment.FileName);
        picker.FileTypeChoices.Add("File", [string.IsNullOrWhiteSpace(extension) ? ".bin" : extension]);
        WinRT.Interop.InitializeWithWindow.Initialize(picker, WinRT.Interop.WindowNative.GetWindowHandle(window));
        var destination = await picker.PickSaveFileAsync();
        if (destination is null) return;
        EnsureAccess();
        var path = AppServices.Current.Media.TryGetPath(attachment.Id)
            ?? await AppServices.Current.Media.GetAsync(AppServices.Current.Connection.Api!, attachment.Id);
        var file = await StorageFile.GetFileFromPathAsync(path);
        EnsureAccess();
        await file.CopyAndReplaceAsync(destination);
    }

    private sealed class ViewerSession
    {
        private const int ViewerCacheLimit = 6;
        private static readonly ScrollingZoomOptions InstantZoom = new(ScrollingAnimationMode.Disabled, ScrollingSnapPointsMode.Ignore);

        private readonly List<Attachment> _media;
        private readonly LocalizationService _l = AppServices.Current.Localization;
        private readonly LruCache<string, BitmapImage> _viewerCache = new(ViewerCacheLimit, StringComparer.OrdinalIgnoreCase);
        private readonly TaskCompletionSource _closedSignal = new(TaskCreationOptions.RunContinuationsAsynchronously);

        private readonly Window _window;
        private readonly Grid _outer;
        private readonly TextBlock _titleLabel;
        private readonly Grid _viewerSurface;
        private readonly Image _image;
        private readonly ScrollView _scroll;
        private readonly Slider _zoom;
        private readonly StackPanel _zoomTools;
        private readonly TextBlock _position;
        private readonly TextBlock _statusBadge;
        private readonly Button _retry;
        private readonly ProgressRing _progress;
        private readonly MenuFlyoutItem _copyButton;

        private int _index;
        private MediaPlayer? _activePlayer;
        private bool _closed;
        private int _renderEpoch;
        private CancellationTokenSource? _renderCts;
        private CancellationTokenSource? _preloadCts;
        private bool _syncingZoom;

        public ViewerSession(XamlRoot root, List<Attachment> media, int initialIndex)
        {
            _media = media;
            _index = initialIndex;

            _outer = new Grid();
            if (root.Content is FrameworkElement ownerContent)
                _outer.RequestedTheme = ownerContent.RequestedTheme;
            _l.ApplyTypography(_outer);

            var customTitleBar = AppWindowTitleBar.IsCustomizationSupported();
            _outer.RowDefinitions.Add(new RowDefinition { Height = new GridLength(customTitleBar ? 32 : 0) });
            _outer.RowDefinitions.Add(new RowDefinition());
            _outer.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });

            _titleLabel = new TextBlock
            {
                FontSize = 12,
                VerticalAlignment = VerticalAlignment.Center,
                Margin = new Thickness(16, 0, 148, 0),
                TextTrimming = TextTrimming.CharacterEllipsis,
            };
            var appTitleBar = new Grid { Background = null };
            appTitleBar.Children.Add(_titleLabel);
            if (customTitleBar) _outer.Children.Add(appTitleBar);

            var canvas = new Grid { Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent) };
            _viewerSurface = new Grid();
            canvas.Children.Add(_viewerSurface);
            Grid.SetRow(canvas, 1);
            _outer.Children.Add(canvas);

            _copyButton = new MenuFlyoutItem { Text = _l["copyImage"], Icon = new SymbolIcon(Symbol.Copy) };
            var saveButton = new MenuFlyoutItem { Text = _l["saveAs"], Icon = new SymbolIcon(Symbol.Save) };
            var openWithButton = new MenuFlyoutItem { Text = _l["openWith"], Icon = new SymbolIcon(Symbol.OpenFile) };
            var menu = new MenuFlyout();
            menu.Items.Add(_copyButton);
            menu.Items.Add(saveButton);
            menu.Items.Add(openWithButton);

            var more = CreateIconButton(Symbol.More, _l["viewerMore"]);
            more.Flyout = menu;
            more.HorizontalAlignment = HorizontalAlignment.Right;
            more.VerticalAlignment = VerticalAlignment.Top;
            more.Margin = new Thickness(12);
            canvas.Children.Add(more);

            var footer = new Grid { Padding = new Thickness(16, 4, 12, 4), ColumnSpacing = 12 };
            footer.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            footer.ColumnDefinitions.Add(new ColumnDefinition());
            footer.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            footer.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });

            _position = new TextBlock { VerticalAlignment = VerticalAlignment.Center };
            _statusBadge = new TextBlock { VerticalAlignment = VerticalAlignment.Center, TextTrimming = TextTrimming.CharacterEllipsis };
            Grid.SetColumn(_statusBadge, 1);
            footer.Children.Add(_position);
            footer.Children.Add(_statusBadge);

            _zoomTools = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
            _zoom = new Slider { Minimum = 1, Maximum = 6, StepFrequency = 0.1, Width = 152, VerticalAlignment = VerticalAlignment.Center };
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(_zoom, _l["viewerZoom"]);
            var fit = CreateIconButton(Symbol.FullScreen, _l["viewerFit"]);
            _zoomTools.Children.Add(_zoom);
            _zoomTools.Children.Add(fit);
            Grid.SetColumn(_zoomTools, 2);
            footer.Children.Add(_zoomTools);

            _retry = new Button { Content = _l["retry"], Visibility = Visibility.Collapsed };
            Grid.SetColumn(_retry, 3);
            footer.Children.Add(_retry);

            Grid.SetRow(footer, 2);
            _outer.Children.Add(footer);
            footer.SizeChanged += (_, args) => _zoom.Width = Math.Clamp(args.NewSize.Width - 184, 48, 152);

            _progress = new ProgressRing { Width = 36, Height = 36, IsActive = false };
            canvas.Children.Add(_progress);

            _image = new Image { Stretch = Stretch.Uniform };
            _scroll = new ScrollView
            {
                Content = _image,
                MinZoomFactor = 1,
                MaxZoomFactor = 6,
                ZoomMode = ScrollingZoomMode.Enabled,
                ContentOrientation = ScrollingContentOrientation.Both,
            };
            _scroll.SizeChanged += (_, args) =>
            {
                _image.Width = args.NewSize.Width;
                _image.Height = args.NewSize.Height;
            };
            _scroll.ViewChanged += (_, _) =>
            {
                _syncingZoom = true;
                _zoom.Value = _scroll.ZoomFactor;
                _syncingZoom = false;
            };
            _zoom.ValueChanged += (_, args) =>
            {
                if (!_syncingZoom) _scroll.ZoomTo((float)args.NewValue, null, InstantZoom);
            };
            fit.Click += (_, _) => _scroll.ZoomTo(1, null, InstantZoom);

            _window = new Window
            {
                Content = _outer,
                SystemBackdrop = new MicaBackdrop { Kind = MicaKind.Base },
            };
            var iconPath = Path.Combine(AppContext.BaseDirectory, "Assets", "micaGO.ico");
            if (File.Exists(iconPath)) _window.AppWindow.SetIcon(iconPath);
            if (customTitleBar)
            {
                _window.ExtendsContentIntoTitleBar = true;
                _window.SetTitleBar(appTitleBar);
                _window.AppWindow.TitleBar.PreferredHeightOption = TitleBarHeightOption.Standard;
            }

            _outer.Loaded += (_, _) => WindowChromeHelper.ApplyTitleBarColors(_window.AppWindow, _outer);
            _outer.ActualThemeChanged += (_, _) => WindowChromeHelper.ApplyTitleBarColors(_window.AppWindow, _outer);
            _window.Activated += (_, args) =>
            {
                _titleLabel.Opacity = args.WindowActivationState == WindowActivationState.Deactivated ? 0.6 : 1.0;
            };

            _copyButton.Click += async (_, _) => await CopyCurrentImageAsync();
            saveButton.Click += async (_, _) => { try { await SaveAsAsync(_window, _media[_index]); } catch { } };
            openWithButton.Click += async (_, _) => await OpenWithAsync();
            _retry.Click += async (_, _) => await RenderAsync();

            WireNavigationChrome(canvas);
            _outer.PreviewKeyDown += OnPreviewKeyDown;
            _window.Closed += OnWindowClosed;
            AppServices.Current.Connection.CredentialRejected += OnCredentialRejected;
        }

        public async Task RunAsync()
        {
            try
            {
                _window.Activate();
                WindowChromeHelper.ApplyTitleBarColors(_window.AppWindow, _outer);
                await RenderAsync();
#if MICAGO_VISUAL_CHECK
                CheckViewer?.Invoke(_window, _image, _retry);
#endif
                await _closedSignal.Task;
            }
            catch
            {
                if (_closed) return;
                _window.Close();
                throw;
            }
        }

        private static Button CreateIconButton(Symbol symbol, string label)
        {
            var button = new Button
            {
                Content = new SymbolIcon(symbol),
                Width = 40,
                Height = 40,
                Padding = new Thickness(0),
                CornerRadius = new CornerRadius(20),
            };
            ToolTipService.SetToolTip(button, label);
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(button, label);
            return button;
        }

        private void WireNavigationChrome(Grid canvas)
        {
            if (_media.Count <= 1) return;
            var previous = CreateIconButton(Symbol.Back, _l["previous"]);
            var next = CreateIconButton(Symbol.Forward, _l["next"]);
            previous.HorizontalAlignment = HorizontalAlignment.Left;
            next.HorizontalAlignment = HorizontalAlignment.Right;
            foreach (var button in new[] { previous, next })
            {
                button.VerticalAlignment = VerticalAlignment.Center;
                button.Margin = new Thickness(12);
                button.Visibility = Visibility.Collapsed;
                canvas.Children.Add(button);
            }
            canvas.PointerEntered += (_, _) => previous.Visibility = next.Visibility = Visibility.Visible;
            canvas.PointerExited += (_, _) => previous.Visibility = next.Visibility = Visibility.Collapsed;
            previous.Click += async (_, _) => await MoveAsync(-1);
            next.Click += async (_, _) => await MoveAsync(1);
        }

        private void OnCredentialRejected(object? sender, EventArgs args) =>
            _viewerSurface.DispatcherQueue.TryEnqueue(() =>
            {
                if (!_closed) _window.Close();
            });

        private async void OnPreviewKeyDown(object sender, KeyRoutedEventArgs args)
        {
            try
            {
                if (args.Key == VirtualKey.Escape)
                {
                    args.Handled = true;
                    _window.Close();
                }
                else if (_zoom.FocusState != FocusState.Unfocused && args.Key is VirtualKey.Left or VirtualKey.Right)
                {
                    return;
                }
                else if (args.Key == VirtualKey.Left && _media.Count > 1)
                {
                    args.Handled = true;
                    await MoveAsync(-1);
                }
                else if (args.Key == VirtualKey.Right && _media.Count > 1)
                {
                    args.Handled = true;
                    await MoveAsync(1);
                }
                else if (args.Key == VirtualKey.C &&
                    (InputKeyboardSource.GetKeyStateForCurrentThread(VirtualKey.Control) & CoreVirtualKeyStates.Down) != 0 &&
                    _media[_index].IsImage)
                {
                    args.Handled = true;
                    await CopyCurrentImageAsync();
                }
            }
            catch { }
        }

        private void OnWindowClosed(object sender, WindowEventArgs args)
        {
            _closed = true;
            _renderEpoch++;
            _renderCts?.Cancel();
            _renderCts?.Dispose();
            _renderCts = null;
            _preloadCts?.Cancel();
            _preloadCts?.Dispose();
            _preloadCts = null;
            _viewerCache.Clear();
            AppServices.Current.Connection.CredentialRejected -= OnCredentialRejected;
            _activePlayer?.Dispose();
            _activePlayer = null;
            _viewerSurface.Children.Clear();
            _closedSignal.TrySetResult();
        }

        private async Task CopyCurrentImageAsync()
        {
            try
            {
                EnsureAccess();
                var current = _media[_index];
                if (!current.IsImage) return;
                var api = AppServices.Current.Connection.Api!;
                var path = AppServices.Current.Media.TryGetPath(current.Id)
                    ?? await AppServices.Current.Media.GetAsync(api, current.Id);
                var file = await StorageFile.GetFileFromPathAsync(path);
                EnsureAccess();
                var package = new DataPackage();
                package.SetBitmap(RandomAccessStreamReference.CreateFromFile(file));
                package.SetStorageItems([file]);
                Clipboard.SetContent(package);
                _statusBadge.Text = _l["imageCopied"];
                _statusBadge.Visibility = Visibility.Visible;
            }
            catch { }
        }

        private async Task OpenWithAsync()
        {
            try
            {
                EnsureAccess();
                var current = _media[_index];
                var path = await AppServices.Current.Media.GetLaunchablePathAsync(
                    AppServices.Current.Connection.Api!, current.Id, current.FileName);
                var file = await StorageFile.GetFileFromPathAsync(path);
                EnsureAccess();
                await Launcher.LaunchFileAsync(file, new LauncherOptions { DisplayApplicationPicker = true });
            }
            catch { }
        }

        private void ReportFailure(int epoch, bool preview = false)
        {
            if (_closed || epoch != _renderEpoch) return;
            _statusBadge.Text = _l[preview ? "viewerPreview" : "viewerFailed"];
            _statusBadge.Visibility = Visibility.Visible;
            _retry.Visibility = Visibility.Visible;
        }

        private static async Task<StorageFile> OpenAttachmentFileAsync(Attachment target, bool preview = false, bool playable = false, CancellationToken ct = default)
        {
            EnsureAccess();
            var cache = AppServices.Current.Media;
            var path = cache.TryGetPath(target.Id, preview, playable, allowOriginalFallback: false);
            if (path == null)
            {
                var api = AppServices.Current.Connection.Api;
                if (api == null) throw new IOException();
                path = await cache.GetAsync(api, target.Id, preview, playable, ct, allowOriginalFallback: false);
            }
            return await StorageFile.GetFileFromPathAsync(path);
        }

        private static async Task<BitmapImage> DecodeImageAsync(Attachment target, bool preview, CancellationToken ct)
        {
            var file = await OpenAttachmentFileAsync(target, preview, playable: false, ct);
            ct.ThrowIfCancellationRequested();
            using var stream = await file.OpenAsync(FileAccessMode.Read);
            ct.ThrowIfCancellationRequested();
            var bitmap = new BitmapImage();
            await bitmap.SetSourceAsync(stream);
            ct.ThrowIfCancellationRequested();
            if (bitmap.PixelWidth == 0) throw new InvalidDataException();
            return bitmap;
        }

        private void StartAdjacentPreload(int currentIndex, int epoch)
        {
            if (_closed || _media.Count <= 1) return;
            _preloadCts?.Cancel();
            _preloadCts?.Dispose();
            _preloadCts = new CancellationTokenSource();
            var ct = _preloadCts.Token;
            var offsets = _media.Count == 2 ? new[] { 1 } : new[] { 1, -1 };
            var dispatcher = _viewerSurface.DispatcherQueue;
            _ = Task.Run(async () =>
            {
                try
                {
                    await Task.Delay(120, ct).ConfigureAwait(false);
                    foreach (var offset in offsets)
                    {
                        if (ct.IsCancellationRequested || _closed || epoch != _renderEpoch) return;
                        var neighbor = _media[(currentIndex + offset + _media.Count) % _media.Count];
                        if (!neighbor.IsImage || _viewerCache.ContainsKey(neighbor.Id)) continue;

                        var cache = AppServices.Current.Media;
                        if (!cache.AccessAllowed) return;
                        var path = cache.TryGetPath(neighbor.Id, preview: false, playable: false, allowOriginalFallback: false);
                        if (path == null)
                        {
                            var api = AppServices.Current.Connection.Api;
                            if (api == null) continue;
                            try
                            {
                                path = await cache.GetAsync(api, neighbor.Id, preview: false, playable: false, ct, allowOriginalFallback: false).ConfigureAwait(false);
                            }
                            catch { continue; }
                        }
                        if (ct.IsCancellationRequested || _closed || epoch != _renderEpoch) return;

                        var tcs = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
                        if (!dispatcher.TryEnqueue(async () =>
                        {
                            try
                            {
                                if (!_closed && epoch == _renderEpoch && !ct.IsCancellationRequested && !_viewerCache.ContainsKey(neighbor.Id))
                                {
                                    var bmp = await DecodeImageAsync(neighbor, preview: false, ct);
                                    if (!_closed && !ct.IsCancellationRequested)
                                        _viewerCache.Set(neighbor.Id, bmp);
                                }
                            }
                            catch { }
                            finally { tcs.TrySetResult(); }
                        }))
                        {
                            tcs.TrySetCanceled();
                        }
                        await tcs.Task.ConfigureAwait(false);
                    }
                }
                catch { }
            }, ct);
        }

        private async Task RenderAsync()
        {
            if (_closed) return;
            var epoch = ++_renderEpoch;
            _renderCts?.Cancel();
            _renderCts?.Dispose();
            _renderCts = new CancellationTokenSource();
            var ct = _renderCts.Token;
            _preloadCts?.Cancel();
            try
            {
                EnsureAccess();
                _activePlayer?.Dispose();
                _activePlayer = null;
                _viewerSurface.Children.Clear();
                _image.Source = null;
                _zoomTools.Visibility = _statusBadge.Visibility = _retry.Visibility = Visibility.Collapsed;
                _progress.IsActive = true;

                var current = _media[_index];
                _copyButton.Visibility = current.IsImage ? Visibility.Visible : Visibility.Collapsed;
                _window.Title = current.FileName;
                _titleLabel.Text = current.FileName;
                _position.Text = _media.Count > 1 ? $"{_index + 1} / {_media.Count}" : string.Empty;

                if (current.IsImage)
                    await RenderImageAsync(current, epoch, ct);
                else
                    await RenderMediaPlayerAsync(current, epoch, ct);
            }
            catch (OperationCanceledException) when (_closed || epoch != _renderEpoch || ct.IsCancellationRequested) { }
            catch { ReportFailure(epoch); }
            finally
            {
                if (!_closed && epoch == _renderEpoch) _progress.IsActive = false;
            }
        }

        private async Task RenderImageAsync(Attachment current, int epoch, CancellationToken ct)
        {
            if (_viewerCache.TryGet(current.Id, out var cachedFull))
            {
                DisplayImage(cachedFull);
                StartAdjacentPreload(_index, epoch);
                return;
            }

            // Progressive preview: display an already-decoded memory thumbnail
            // immediately (or fast disk thumbnail when original must download).
            var hasOriginalOnDisk = AppServices.Current.Media.TryGetPath(current.Id, preview: false, playable: false, allowOriginalFallback: false) is not null;
            BitmapImage? placeholder = MediaGalleryCache.TryGetGridBitmap(current.Id);
            if (placeholder is null && !hasOriginalOnDisk
                && AppServices.Current.Media.TryGetThumbnailPath(current.Id, includeGrid: true) is { } thumbPath)
            {
                try
                {
                    var thumbFile = await StorageFile.GetFileFromPathAsync(thumbPath);
                    using var thumbStream = await thumbFile.OpenAsync(FileAccessMode.Read);
                    var thumbBmp = new BitmapImage { DecodePixelWidth = 600 };
                    await thumbBmp.SetSourceAsync(thumbStream);
                    if (thumbBmp.PixelWidth > 0) placeholder = thumbBmp;
                }
                catch { }
            }
            if (_closed || epoch != _renderEpoch || ct.IsCancellationRequested) return;
            if (placeholder is not null) DisplayImage(placeholder);

            BitmapImage bitmap;
            var usedPreviewFallback = false;
            try
            {
                bitmap = await DecodeImageAsync(current, preview: false, ct);
            }
            catch when (!_closed && epoch == _renderEpoch && !ct.IsCancellationRequested)
            {
                try
                {
                    bitmap = await DecodeImageAsync(current, preview: true, ct);
                    usedPreviewFallback = true;
                }
                catch
                {
                    _image.Source = null;
                    _viewerSurface.Children.Clear();
                    _zoomTools.Visibility = Visibility.Collapsed;
                    throw;
                }
            }

            EnsureAccess();
            if (_closed || epoch != _renderEpoch || ct.IsCancellationRequested) return;
            if (!usedPreviewFallback)
                _viewerCache.Set(current.Id, bitmap);
            else
                ReportFailure(epoch, preview: true);

            DisplayImage(bitmap);
            StartAdjacentPreload(_index, epoch);
        }

        private void DisplayImage(BitmapImage bitmap)
        {
            _image.Source = bitmap;
            if (!_viewerSurface.Children.Contains(_scroll))
                _viewerSurface.Children.Add(_scroll);
            _zoomTools.Visibility = Visibility.Visible;
            if (_scroll.ZoomFactor != 1) _scroll.ZoomTo(1, null, InstantZoom);
        }

        private async Task RenderMediaPlayerAsync(Attachment current, int epoch, CancellationToken ct)
        {
            var file = await OpenAttachmentFileAsync(current, preview: false, playable: false, ct);
            EnsureAccess();
            if (_closed || epoch != _renderEpoch || ct.IsCancellationRequested) return;
            var player = new MediaPlayer { AutoPlay = true };
            _activePlayer = player;
            var element = new MediaPlayerElement { AreTransportControlsEnabled = true };
            element.SetMediaPlayer(player);
            _viewerSurface.Children.Add(element);
            var triedPlayable = false;
            var queue = _viewerSurface.DispatcherQueue;
            player.MediaFailed += (_, _) => queue.TryEnqueue(async () =>
            {
                if (_closed || epoch != _renderEpoch) return;
                if (!current.IsVideo || triedPlayable) { ReportFailure(epoch); return; }
                triedPlayable = true;
                try
                {
                    var playableFile = await OpenAttachmentFileAsync(current, preview: false, playable: true, ct);
                    EnsureAccess();
                    if (!_closed && epoch == _renderEpoch)
                        player.Source = MediaSource.CreateFromStorageFile(playableFile);
                }
                catch { ReportFailure(epoch); }
            });
            player.Source = MediaSource.CreateFromStorageFile(file);
        }

        private async Task MoveAsync(int offset)
        {
            if (_media.Count <= 1 || _closed) return;
            try
            {
                _index = (_index + offset + _media.Count) % _media.Count;
                await RenderAsync();
            }
            catch { }
        }
    }
}
