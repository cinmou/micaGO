using Microsoft.UI.Input;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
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
        var rootWidth = Math.Clamp(root.Size.Width * 0.78, 560, 1080);
        var rootHeight = Math.Clamp(root.Size.Height * 0.72, 420, 740);

        var viewerSurface = new Grid
        {
            Width = rootWidth,
            Height = rootHeight - 52,
        };

        var statusBadge = new TextBlock
        {
            VerticalAlignment = VerticalAlignment.Center,
            FontSize = 12,
            Opacity = 0.85,
            Visibility = Visibility.Collapsed,
        };
        var copyButton = new Button
        {
            Content = l["copyImage"],
            Visibility = Visibility.Collapsed,
        };
        var saveButton = new Button
        {
            Content = l["saveAs"],
        };
        var openWithButton = new Button
        {
            Content = l["openWith"],
        };

        var toolbar = new Grid
        {
            Margin = new Thickness(0, 0, 0, 8),
            ColumnSpacing = 8,
        };
        toolbar.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        toolbar.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        toolbar.Children.Add(statusBadge);
        var actionsPanel = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        actionsPanel.Children.Add(copyButton);
        actionsPanel.Children.Add(saveButton);
        actionsPanel.Children.Add(openWithButton);
        Grid.SetColumn(actionsPanel, 1);
        toolbar.Children.Add(actionsPanel);

        var outer = new Grid();
        outer.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        outer.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        outer.Children.Add(toolbar);
        Grid.SetRow(viewerSurface, 1);
        outer.Children.Add(viewerSurface);

        var dialog = new ContentDialog
        {
            XamlRoot = root,
            Title = selected.FileName,
            Content = outer,
            CloseButtonText = l["close"],
        };
        dialog.Resources["ContentDialogMaxWidth"] = 1200.0;
        dialog.Resources["ContentDialogMaxHeight"] = 900.0;

        MediaPlayer? activePlayer = null;
        var closed = false;
        var renderEpoch = 0;

        void Reject(object? sender, EventArgs args) => viewerSurface.DispatcherQueue.TryEnqueue(() =>
        {
            closed = true; renderEpoch++;
            activePlayer?.Dispose(); activePlayer = null;
            viewerSurface.Children.Clear(); dialog.Hide();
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
            try { await SaveAsAsync(media[index]); }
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
                await Launcher.LaunchFileAsync(file);
            }
            catch { }
        };

        async Task RenderAsync()
        {
            EnsureAccess();
            var epoch = ++renderEpoch;
            activePlayer?.Dispose(); activePlayer = null;
            viewerSurface.Children.Clear();
            statusBadge.Visibility = Visibility.Collapsed;
            var current = media[index];
            copyButton.Visibility = current.IsImage ? Visibility.Visible : Visibility.Collapsed;
            dialog.Title = media.Count > 1
                ? $"{current.FileName} · {index + 1} / {media.Count}"
                : current.FileName;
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
                viewerSurface.Children.Add(new ScrollViewer
                {
                    MinZoomFactor = 1,
                    MaxZoomFactor = 6,
                    ZoomMode = ZoomMode.Enabled,
                    HorizontalScrollBarVisibility = ScrollBarVisibility.Auto,
                    VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
                    Content = new Image
                    {
                        Source = bitmap,
                        Stretch = Microsoft.UI.Xaml.Media.Stretch.Uniform,
                    },
                });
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
            if (media.Count > 1)
            {
                var previous = new Button
                {
                    Content = "‹",
                    FontSize = 28,
                    HorizontalAlignment = HorizontalAlignment.Left,
                    VerticalAlignment = VerticalAlignment.Center,
                    Margin = new Thickness(8, 0, 0, 0),
                };
                ToolTipService.SetToolTip(previous, l["previous"]);
                var next = new Button
                {
                    Content = "›",
                    FontSize = 28,
                    HorizontalAlignment = HorizontalAlignment.Right,
                    VerticalAlignment = VerticalAlignment.Center,
                    Margin = new Thickness(0, 0, 8, 0),
                };
                ToolTipService.SetToolTip(next, l["next"]);
                previous.Click += async (_, _) => await MoveAsync(-1);
                next.Click += async (_, _) => await MoveAsync(1);
                viewerSurface.Children.Add(previous);
                viewerSurface.Children.Add(next);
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

        dialog.PreviewKeyDown += async (_, args) =>
        {
            if (args.Key == VirtualKey.Left && media.Count > 1)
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

        try
        {
            await RenderAsync(); EnsureAccess(); if (closed) return;
            await dialog.ShowAsync();
        }
        finally
        {
            closed = true; renderEpoch++;
            AppServices.Current.Connection.CredentialRejected -= Reject;
            activePlayer?.Dispose(); viewerSurface.Children.Clear();
        }
    }

    private static async Task SaveAsAsync(Attachment attachment)
    {
        EnsureAccess();
        var picker = new FileSavePicker { SuggestedFileName = attachment.FileName };
        picker.FileTypeChoices.Add("File", [string.IsNullOrWhiteSpace(Path.GetExtension(attachment.FileName)) ? ".bin" : Path.GetExtension(attachment.FileName)]);
        WinRT.Interop.InitializeWithWindow.Initialize(picker, WinRT.Interop.WindowNative.GetWindowHandle(App.MainWindow));
        var destination = await picker.PickSaveFileAsync(); if (destination is null) return;
        EnsureAccess();
        var path = AppServices.Current.Media.TryGetPath(attachment.Id) ?? await AppServices.Current.Media.GetAsync(AppServices.Current.Connection.Api!, attachment.Id);
        var file = await StorageFile.GetFileFromPathAsync(path); EnsureAccess();
        await file.CopyAndReplaceAsync(destination);
    }
}
