using Microsoft.UI.Composition.SystemBackdrops;
using Microsoft.UI.Input;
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
using Windows.UI.Core;

namespace MicaGo.App.Services;

public static class MediaViewerService
{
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
            var messages = await AppServices.Current.Cache.GetThreadDetailCandidatesAsync(routes, 400);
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
            outer.RequestedTheme = ownerContent.ActualTheme;
        l.ApplyTypography(outer);
        outer.RowDefinitions.Add(new RowDefinition());
        outer.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        var canvas = new Grid { Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent) };
        var viewerSurface = new Grid();
        canvas.Children.Add(viewerSurface);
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
        Grid.SetRow(footer, 1);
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
        var closedSignal = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);

        MediaPlayer? activePlayer = null;
        var closed = false;
        var renderEpoch = 0;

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

        async Task RenderAsync()
        {
            EnsureAccess();
            var epoch = ++renderEpoch;
            activePlayer?.Dispose(); activePlayer = null;
            viewerSurface.Children.Clear();
            image.Source = null;
            zoomTools.Visibility = Visibility.Collapsed;
            statusBadge.Visibility = Visibility.Collapsed;
            var current = media[index];
            copyButton.Visibility = current.IsImage ? Visibility.Visible : Visibility.Collapsed;
            window.Title = current.FileName;
            position.Text = media.Count > 1 ? $"{index + 1} / {media.Count}" : string.Empty;
            var api = AppServices.Current.Connection.Api!;
            var path = AppServices.Current.Media.TryGetPath(current.Id)
                ?? await AppServices.Current.Media.GetAsync(api, current.Id);
            var file = await StorageFile.GetFileFromPathAsync(path);
            EnsureAccess();
            if (closed || epoch != renderEpoch) return;
            if (current.IsImage)
            {
                using IRandomAccessStream stream = await file.OpenAsync(FileAccessMode.Read);
                var bitmap = new BitmapImage(); await bitmap.SetSourceAsync(stream);
                EnsureAccess(); if (closed || epoch != renderEpoch) return;
                image.Source = bitmap;
                viewerSurface.Children.Add(scroll);
                zoomTools.Visibility = Visibility.Visible;
                scroll.ZoomTo(1, null, instant);
            }
            else
            {
                var player = new MediaPlayer { Source = MediaSource.CreateFromStorageFile(file), AutoPlay = true };
                activePlayer = player;
                var element = new MediaPlayerElement { AreTransportControlsEnabled = true };
                element.SetMediaPlayer(player); viewerSurface.Children.Add(element);
                if (current.IsVideo) player.MediaFailed += async (_, _) =>
                {
                    try
                    {
                        EnsureAccess();
                        var playable = AppServices.Current.Media.TryGetPath(current.Id, playable: true)
                            ?? await AppServices.Current.Media.GetAsync(api, current.Id, playable: true);
                        var playableFile = await StorageFile.GetFileFromPathAsync(playable);
                        viewerSurface.DispatcherQueue.TryEnqueue(() =>
                        {
                            if (closed || epoch != renderEpoch || !AppServices.Current.Media.AccessAllowed) return;
                            player.Source = MediaSource.CreateFromStorageFile(playableFile);
                        });
                    }
                    catch { }
                };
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
            AppServices.Current.Connection.CredentialRejected -= Reject;
            activePlayer?.Dispose();
            viewerSurface.Children.Clear();
            closedSignal.TrySetResult();
        };
        try
        {
            var render = RenderAsync();
            window.Activate();
            await render;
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
