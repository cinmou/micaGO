using Microsoft.UI.Composition.SystemBackdrops;
using Microsoft.UI.Input;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using MicaGo.Core.Models;
using Windows.ApplicationModel.DataTransfer;
using Windows.Media.Core;
using Windows.Media.Playback;
using Windows.Storage;
using Windows.Storage.Pickers;
using Windows.Storage.Streams;
using Windows.System;
using Windows.UI;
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
        try { await ShowCoreAsync(root, message, selected, routeIds, preloadedMedia); }
        catch
        {
            var l = AppServices.Current.Localization;
            await new ContentDialog
            {
                XamlRoot = root,
                Title = l[AppServices.Current.Connection.TokenRejected ? "pairAgain" : "viewerFailed"],
                CloseButtonText = l["close"]
            }.ShowAsync();
        }
    }

    private static async Task ShowCoreAsync(XamlRoot root, Message message, Attachment selected,
        IReadOnlyList<string>? routeIds, IReadOnlyList<Attachment>? preloadedMedia)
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

        var index = Math.Max(0, media.FindIndex(item => string.Equals(item.Id, selected.Id, StringComparison.OrdinalIgnoreCase)));
        var l = AppServices.Current.Localization;
        var outer = new Grid();
        if (root.Content is FrameworkElement ownerContent)
            outer.RequestedTheme = ownerContent.RequestedTheme;
        l.ApplyTypography(outer);
        var customTitleBar = AppWindowTitleBar.IsCustomizationSupported();
        outer.RowDefinitions.Add(new RowDefinition { Height = new GridLength(customTitleBar ? 32 : 0) });
        outer.RowDefinitions.Add(new RowDefinition());
        outer.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });

        var titleLabel = new TextBlock
        {
            FontSize = 12,
            VerticalAlignment = VerticalAlignment.Center,
            Margin = new Thickness(16, 0, 148, 0),
            TextTrimming = TextTrimming.CharacterEllipsis,
        };
        var appTitleBar = new Grid { Background = null };
        appTitleBar.Children.Add(titleLabel);
        if (customTitleBar) outer.Children.Add(appTitleBar);

        var canvas = new Grid { Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent) };
        var viewerSurface = new Grid();
        canvas.Children.Add(viewerSurface);
        Grid.SetRow(canvas, 1);
        outer.Children.Add(canvas);

        Button IconButton(Symbol symbol, string label)
        {
            var button = new Button
            {
                Content = new SymbolIcon(symbol),
                Width = 40, Height = 40, Padding = new Thickness(0),
                CornerRadius = new CornerRadius(20),
            };
            ToolTipService.SetToolTip(button, label);
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(button, label);
            return button;
        }

        var copyButton = new MenuFlyoutItem { Text = l["copyImage"], Icon = new SymbolIcon(Symbol.Copy) };
        var saveButton = new MenuFlyoutItem { Text = l["saveAs"], Icon = new SymbolIcon(Symbol.Save) };
        var openWithButton = new MenuFlyoutItem { Text = l["openWith"], Icon = new SymbolIcon(Symbol.OpenFile) };
        var menu = new MenuFlyout();
        menu.Items.Add(copyButton);
        menu.Items.Add(saveButton);
        menu.Items.Add(openWithButton);
        var more = IconButton(Symbol.More, l["viewerMore"]);
        more.Flyout = menu;
        more.HorizontalAlignment = HorizontalAlignment.Right;
        more.VerticalAlignment = VerticalAlignment.Top;
        more.Margin = new Thickness(12);
        canvas.Children.Add(more);

        var footer = new Grid { Padding = new Thickness(16, 4, 12, 4), ColumnSpacing = 12 };
        footer.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        footer.ColumnDefinitions.Add(new ColumnDefinition());
        footer.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var position = new TextBlock { VerticalAlignment = VerticalAlignment.Center };
        var statusBadge = new TextBlock { VerticalAlignment = VerticalAlignment.Center, TextTrimming = TextTrimming.CharacterEllipsis };
        Grid.SetColumn(statusBadge, 1);
        footer.Children.Add(position);
        footer.Children.Add(statusBadge);
        Grid.SetRow(footer, 2);
        outer.Children.Add(footer);

        var zoomTools = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        var zoom = new Slider { Minimum = 1, Maximum = 6, StepFrequency = 0.1, Width = 152, VerticalAlignment = VerticalAlignment.Center };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(zoom, l["viewerZoom"]);
        var fit = IconButton(Symbol.FullScreen, l["viewerFit"]);
        zoomTools.Children.Add(zoom);
        zoomTools.Children.Add(fit);
        Grid.SetColumn(zoomTools, 2);
        footer.Children.Add(zoomTools);
        footer.SizeChanged += (_, args) => zoom.Width = Math.Clamp(args.NewSize.Width - 184, 48, 152);

        var image = new Image { Stretch = Stretch.Uniform };
        var scroll = new ScrollView
        {
            Content = image, MinZoomFactor = 1, MaxZoomFactor = 6,
            ZoomMode = ScrollingZoomMode.Enabled,
            ContentOrientation = ScrollingContentOrientation.Both,
        };
        scroll.SizeChanged += (_, args) =>
        {
            image.Width = args.NewSize.Width;
            image.Height = args.NewSize.Height;
        };
        var instant = new ScrollingZoomOptions(ScrollingAnimationMode.Disabled, ScrollingSnapPointsMode.Ignore);
        bool syncingZoom = false;
        scroll.ViewChanged += (_, _) =>
        {
            syncingZoom = true;
            zoom.Value = scroll.ZoomFactor;
            syncingZoom = false;
        };
        zoom.ValueChanged += (_, args) =>
        {
            if (!syncingZoom) scroll.ZoomTo((float)args.NewValue, null, instant);
        };
        fit.Click += (_, _) => scroll.ZoomTo(1, null, instant);

        var window = new Window
        {
            Content = outer,
            SystemBackdrop = new MicaBackdrop { Kind = MicaKind.Base },
        };
        var iconPath = Path.Combine(AppContext.BaseDirectory, "Assets", "micaGO.ico");
        if (File.Exists(iconPath)) window.AppWindow.SetIcon(iconPath);
        if (customTitleBar)
        {
            window.ExtendsContentIntoTitleBar = true;
            window.SetTitleBar(appTitleBar);
            window.AppWindow.TitleBar.PreferredHeightOption = TitleBarHeightOption.Standard;
        }

        void ApplyTitleBarColors()
        {
            if (!customTitleBar) return;
            var dark = outer.ActualTheme == ElementTheme.Dark;
            var foreground = dark ? Color.FromArgb(0xFF, 0xFF, 0xFF, 0xFF) : Color.FromArgb(0xFF, 0, 0, 0);
            var bar = window.AppWindow.TitleBar;
            bar.ButtonForegroundColor = foreground;
            bar.ButtonInactiveForegroundColor = Color.FromArgb(0x88, foreground.R, foreground.G, foreground.B);
            var transparent = Color.FromArgb(0, 0, 0, 0);
            bar.ButtonBackgroundColor = transparent;
            bar.ButtonInactiveBackgroundColor = transparent;
            bar.ButtonHoverBackgroundColor = dark ? Color.FromArgb(0x19, 0xFF, 0xFF, 0xFF) : Color.FromArgb(0x19, 0, 0, 0);
            bar.ButtonPressedBackgroundColor = dark ? Color.FromArgb(0x33, 0xFF, 0xFF, 0xFF) : Color.FromArgb(0x33, 0, 0, 0);
        }

        outer.Loaded += (_, _) => ApplyTitleBarColors();
        outer.ActualThemeChanged += (_, _) => ApplyTitleBarColors();
        window.Activated += (_, args) =>
        {
            titleLabel.Opacity = args.WindowActivationState == WindowActivationState.Deactivated ? 0.6 : 1.0;
        };

        var closedSignal = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);

        MediaPlayer? activePlayer = null;
        var closed = false;
        var renderEpoch = 0;
        CancellationTokenSource? renderCts = null;
        CancellationTokenSource? preloadCts = null;

        const int viewerCacheLimit = 6;
        var viewerCache = new Dictionary<string, BitmapImage>(StringComparer.OrdinalIgnoreCase);
        var viewerLru = new LinkedList<string>();

        BitmapImage? TryGetViewerBitmap(string id)
        {
            if (!viewerCache.TryGetValue(id, out var cached)) return null;
            viewerLru.Remove(id);
            viewerLru.AddLast(id);
            return cached;
        }

        void PutViewerBitmap(string id, BitmapImage bitmap)
        {
            viewerCache[id] = bitmap;
            viewerLru.Remove(id);
            viewerLru.AddLast(id);
            while (viewerCache.Count > viewerCacheLimit && viewerLru.First is { } oldest)
            {
                viewerLru.RemoveFirst();
                viewerCache.Remove(oldest.Value);
            }
        }

        void Reject(object? sender, EventArgs args) => viewerSurface.DispatcherQueue.TryEnqueue(() =>
        {
            if (!closed) window.Close();
        });
        AppServices.Current.Connection.CredentialRejected += Reject;

        async Task CopyCurrentImageAsync()
        {
            try
            {
                EnsureAccess();
                var current = media[index];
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
                statusBadge.Text = l["imageCopied"];
                statusBadge.Visibility = Visibility.Visible;
            }
            catch { }
        }

        copyButton.Click += async (_, _) => await CopyCurrentImageAsync();
        saveButton.Click += async (_, _) =>
        {
            try { await SaveAsAsync(window, media[index]); }
            catch { }
        };
        openWithButton.Click += async (_, _) =>
        {
            try
            {
                EnsureAccess();
                var current = media[index];
                var path = await AppServices.Current.Media.GetLaunchablePathAsync(
                    AppServices.Current.Connection.Api!, current.Id, current.FileName);
                var file = await StorageFile.GetFileFromPathAsync(path);
                EnsureAccess();
                await Launcher.LaunchFileAsync(file, new LauncherOptions { DisplayApplicationPicker = true });
            }
            catch { }
        };

        var retry = new Button { Content = l["retry"], Visibility = Visibility.Collapsed };
        footer.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        Grid.SetColumn(retry, 3);
        footer.Children.Add(retry);
        var progress = new ProgressRing { Width = 36, Height = 36, IsActive = false };
        canvas.Children.Add(progress);
        retry.Click += async (_, _) => await RenderAsync();

        void ReportFailure(int epoch, bool preview = false)
        {
            if (closed || epoch != renderEpoch) return;
            statusBadge.Text = l[preview ? "viewerPreview" : "viewerFailed"];
            statusBadge.Visibility = Visibility.Visible;
            retry.Visibility = Visibility.Visible;
        }

        async Task<StorageFile> OpenAttachmentFileAsync(Attachment target, bool preview = false, bool playable = false, CancellationToken ct = default)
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

        async Task<BitmapImage> DecodeImageAsync(Attachment target, bool preview, CancellationToken ct)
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

        void StartAdjacentPreload(int currentIndex, int epoch)
        {
            if (closed || media.Count <= 1) return;
            preloadCts?.Cancel();
            preloadCts?.Dispose();
            preloadCts = new CancellationTokenSource();
            var ct = preloadCts.Token;
            var offsets = media.Count == 2 ? new[] { 1 } : new[] { 1, -1 };
            _ = Task.Run(async () =>
            {
                try
                {
                    await Task.Delay(120, ct).ConfigureAwait(false);
                    foreach (var offset in offsets)
                    {
                        if (ct.IsCancellationRequested || closed || epoch != renderEpoch) return;
                        var neighbor = media[(currentIndex + offset + media.Count) % media.Count];
                        if (!neighbor.IsImage) continue;
                        var alreadyCached = false;
                        var tcs = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
                        viewerSurface.DispatcherQueue.TryEnqueue(() =>
                        {
                            alreadyCached = viewerCache.ContainsKey(neighbor.Id);
                            tcs.TrySetResult();
                        });
                        await tcs.Task.ConfigureAwait(false);
                        if (alreadyCached || ct.IsCancellationRequested || closed || epoch != renderEpoch) continue;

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
                        if (ct.IsCancellationRequested || closed || epoch != renderEpoch) return;

                        var decodeDone = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
                        viewerSurface.DispatcherQueue.TryEnqueue(async () =>
                        {
                            try
                            {
                                if (!closed && epoch == renderEpoch && !ct.IsCancellationRequested && !viewerCache.ContainsKey(neighbor.Id))
                                {
                                    var bmp = await DecodeImageAsync(neighbor, preview: false, ct);
                                    if (!closed && !ct.IsCancellationRequested)
                                        PutViewerBitmap(neighbor.Id, bmp);
                                }
                            }
                            catch { }
                            finally { decodeDone.TrySetResult(); }
                        });
                        await decodeDone.Task.ConfigureAwait(false);
                    }
                }
                catch { }
            }, ct);
        }

        async Task RenderAsync()
        {
            if (closed) return;
            var epoch = ++renderEpoch;
            renderCts?.Cancel();
            renderCts?.Dispose();
            renderCts = new CancellationTokenSource();
            var ct = renderCts.Token;
            preloadCts?.Cancel();
            try
            {
                EnsureAccess();
                activePlayer?.Dispose();
                activePlayer = null;
                viewerSurface.Children.Clear();
                image.Source = null;
                zoomTools.Visibility = statusBadge.Visibility = retry.Visibility = Visibility.Collapsed;
                progress.IsActive = true;
                var current = media[index];
                copyButton.Visibility = current.IsImage ? Visibility.Visible : Visibility.Collapsed;
                window.Title = current.FileName;
                titleLabel.Text = current.FileName;
                position.Text = media.Count > 1 ? $"{index + 1} / {media.Count}" : string.Empty;

                if (current.IsImage)
                {
                    if (TryGetViewerBitmap(current.Id) is { } cachedFull)
                    {
                        image.Source = cachedFull;
                        viewerSurface.Children.Add(scroll);
                        zoomTools.Visibility = Visibility.Visible;
                        if (scroll.ZoomFactor != 1) scroll.ZoomTo(1, null, instant);
                        StartAdjacentPreload(index, epoch);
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
                    if (closed || epoch != renderEpoch || ct.IsCancellationRequested) return;
                    if (placeholder is not null)
                    {
                        image.Source = placeholder;
                        viewerSurface.Children.Add(scroll);
                        zoomTools.Visibility = Visibility.Visible;
                        if (scroll.ZoomFactor != 1) scroll.ZoomTo(1, null, instant);
                    }

                    BitmapImage bitmap;
                    var usedPreviewFallback = false;
                    try
                    {
                        bitmap = await DecodeImageAsync(current, preview: false, ct);
                    }
                    catch when (!closed && epoch == renderEpoch && !ct.IsCancellationRequested)
                    {
                        try
                        {
                            bitmap = await DecodeImageAsync(current, preview: true, ct);
                            usedPreviewFallback = true;
                        }
                        catch
                        {
                            image.Source = null;
                            viewerSurface.Children.Clear();
                            zoomTools.Visibility = Visibility.Collapsed;
                            throw;
                        }
                    }
                    EnsureAccess();
                    if (closed || epoch != renderEpoch || ct.IsCancellationRequested) return;
                    if (!usedPreviewFallback)
                    {
                        PutViewerBitmap(current.Id, bitmap);
                    }
                    else
                    {
                        ReportFailure(epoch, preview: true);
                    }
                    image.Source = bitmap;
                    if (!viewerSurface.Children.Contains(scroll))
                        viewerSurface.Children.Add(scroll);
                    zoomTools.Visibility = Visibility.Visible;
                    if (scroll.ZoomFactor != 1) scroll.ZoomTo(1, null, instant);
                    StartAdjacentPreload(index, epoch);
                }
                else
                {
                    var file = await OpenAttachmentFileAsync(current, preview: false, playable: false, ct);
                    EnsureAccess();
                    if (closed || epoch != renderEpoch || ct.IsCancellationRequested) return;
                    var player = new MediaPlayer { AutoPlay = true };
                    activePlayer = player;
                    var element = new MediaPlayerElement { AreTransportControlsEnabled = true };
                    element.SetMediaPlayer(player);
                    viewerSurface.Children.Add(element);
                    var triedPlayable = false;
                    var queue = viewerSurface.DispatcherQueue;
                    player.MediaFailed += (_, _) => queue.TryEnqueue(async () =>
                    {
                        if (closed || epoch != renderEpoch) return;
                        if (!current.IsVideo || triedPlayable) { ReportFailure(epoch); return; }
                        triedPlayable = true;
                        try
                        {
                            var playableFile = await OpenAttachmentFileAsync(current, preview: false, playable: true, ct);
                            EnsureAccess();
                            if (!closed && epoch == renderEpoch)
                                player.Source = MediaSource.CreateFromStorageFile(playableFile);
                        }
                        catch { ReportFailure(epoch); }
                    });
                    player.Source = MediaSource.CreateFromStorageFile(file);
                }
            }
            catch (OperationCanceledException) when (closed || epoch != renderEpoch || ct.IsCancellationRequested) { }
            catch { ReportFailure(epoch); }
            finally
            {
                if (!closed && epoch == renderEpoch) progress.IsActive = false;
            }
        }

        async Task MoveAsync(int offset)
        {
            if (media.Count <= 1 || closed) return;
            try
            {
                index = (index + offset + media.Count) % media.Count;
                await RenderAsync();
            }
            catch { }
        }

        if (media.Count > 1)
        {
            var previous = IconButton(Symbol.Back, l["previous"]);
            var next = IconButton(Symbol.Forward, l["next"]);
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
        outer.PreviewKeyDown += async (_, args) =>
        {
            if (args.Key == VirtualKey.Escape)
            {
                args.Handled = true;
                window.Close();
            }
            else if (zoom.FocusState != FocusState.Unfocused && args.Key is VirtualKey.Left or VirtualKey.Right) return;
            else if (args.Key == VirtualKey.Left && media.Count > 1)
            {
                args.Handled = true;
                await MoveAsync(-1);
            }
            else if (args.Key == VirtualKey.Right && media.Count > 1)
            {
                args.Handled = true;
                await MoveAsync(1);
            }
            else if (args.Key == VirtualKey.C &&
                (InputKeyboardSource.GetKeyStateForCurrentThread(VirtualKey.Control) & CoreVirtualKeyStates.Down) != 0 &&
                media[index].IsImage)
            {
                args.Handled = true;
                await CopyCurrentImageAsync();
            }
        };

        window.Closed += (_, _) =>
        {
            closed = true;
            renderEpoch++;
            renderCts?.Cancel();
            renderCts?.Dispose();
            renderCts = null;
            preloadCts?.Cancel();
            preloadCts?.Dispose();
            preloadCts = null;
            viewerCache.Clear();
            viewerLru.Clear();
            AppServices.Current.Connection.CredentialRejected -= Reject;
            activePlayer?.Dispose();
            viewerSurface.Children.Clear();
            closedSignal.TrySetResult();
        };
        try
        {
            window.Activate();
            ApplyTitleBarColors();
            await RenderAsync();
#if MICAGO_VISUAL_CHECK
            CheckViewer?.Invoke(window, image, retry);
#endif
            await closedSignal.Task;
        }
        catch
        {
            if (closed) return;
            window.Close();
            throw;
        }
    }

    private static async Task SaveAsAsync(Window window, Attachment attachment)
    {
        EnsureAccess();
        var picker = new FileSavePicker { SuggestedFileName = attachment.FileName };
        picker.FileTypeChoices.Add("File", [string.IsNullOrWhiteSpace(Path.GetExtension(attachment.FileName)) ? ".bin" : Path.GetExtension(attachment.FileName)]);
        WinRT.Interop.InitializeWithWindow.Initialize(picker, WinRT.Interop.WindowNative.GetWindowHandle(window));
        var destination = await picker.PickSaveFileAsync(); if (destination is null) return;
        EnsureAccess();
        var path = AppServices.Current.Media.TryGetPath(attachment.Id) ?? await AppServices.Current.Media.GetAsync(AppServices.Current.Connection.Api!, attachment.Id);
        var file = await StorageFile.GetFileFromPathAsync(path); EnsureAccess();
        await file.CopyAndReplaceAsync(destination);
    }
}
