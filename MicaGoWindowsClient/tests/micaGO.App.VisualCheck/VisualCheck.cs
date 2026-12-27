using Microsoft.UI.Composition.SystemBackdrops;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using MicaGo.App.Controls;
using MicaGo.App.Services;
using MicaGo.Core.Models;

namespace MicaGo.App;

// Opt-in, offline rendering probe: no saved pairing, network or notifications.
// Build the app with -p:MicaGoVisualCheck=true. The normal client excludes this file.
internal static class VisualCheck
{
    private static Window? _window;
    private static Window? _shellWindow;

    public static void Run()
    {
        if (Environment.GetEnvironmentVariable("MICAGO_REPLY_MEDIA_CHECK") == "1") { RunReplyMediaCheck(); return; }
        if (Environment.GetEnvironmentVariable("MICAGO_HIDDEN_CHECK") == "1") { RunHiddenCheck(); return; }
        if (Environment.GetEnvironmentVariable("MICAGO_VIEWER_CHECK") == "1") { RunViewerCheck(); return; }
        if(Environment.GetEnvironmentVariable("MICAGO_README_CAPTURE")=="1"){Views.ReadmeCapture.Run();return;}
        if(Environment.GetEnvironmentVariable("MICAGO_ABOUT_CHECK")=="1"){Views.AboutVisualCheck.Run();return;}
        AppServices.Current.Localization.SetLanguage("zh-Hans");
        var root = new Grid { Padding = new Thickness(24), ColumnSpacing = 24 };
        AppServices.Current.Localization.ApplyTypography(root);
        root.ColumnDefinitions.Add(new ColumnDefinition());
        root.ColumnDefinitions.Add(new ColumnDefinition());
        var samples = new List<(MessageBubble Bubble, RichTextBlock Body, Border Card, bool Outgoing, bool Scaled)>();
        for (var column = 0; column < 2; column++)
        {
            var pane = new StackPanel { Spacing = 12, Padding = new Thickness(16), RequestedTheme = column == 0 ? ElementTheme.Light : ElementTheme.Dark };
            // Theme-aware brushes are resolved in each element's scope.
            var border = new Border { Child = new ScrollViewer { Content = pane, HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled }, CornerRadius = new CornerRadius(8), RequestedTheme = pane.RequestedTheme };
            border.Background = new SolidColorBrush(column == 0 ? Microsoft.UI.Colors.WhiteSmoke : Microsoft.UI.ColorHelper.FromArgb(255,32,32,32));
            Grid.SetColumn(border, column); root.Children.Add(border);
            pane.Children.Add(new TextBlock { Text = column == 0 ? "浅色 · 字体与气泡" : "深色 · 字体与气泡", FontSize = 20 });
            foreach (var (text, outgoing, scaled) in new[] {
                ("简体中文、繁體中文与 English 0123456789", false, false),
                ("发送的文字始终清晰可见。Agjpqy 中文标点：，。！？", true, false),
                ("长消息自动换行。\n第二行包含表情 👨‍👩‍👧‍👦 🫩 🇨🇳 与中文。", false, false),
                ("放大文字：Agjpqy 简体繁體 🫩", false, true),
            })
            {
                var message = new Message(Guid.NewGuid().ToString(), "visual-check", text, "10:30", outgoing, MessageDeliveryState.Delivered);
                var bubble = new MessageBubble { Message = message, HorizontalAlignment = HorizontalAlignment.Stretch };
                pane.Children.Add(bubble);
                var body = (RichTextBlock)bubble.FindName("BodyText");
                if (scaled) body.FontSize = 28;
                samples.Add((bubble, body, (Border)bubble.FindName("Bubble"), outgoing, scaled));
            }
            pane.Children.Add(new TextBox { PlaceholderText = "输入中文 / English…", FontSize = 16, MinHeight = 48, CornerRadius = new CornerRadius(24), AcceptsReturn = true, TextWrapping = TextWrapping.Wrap });
        }
        _window = new Window { Title = "micaGO Visual Check", Content = root, SystemBackdrop = new MicaBackdrop { Kind = MicaKind.Base } };
        _window.AppWindow.Resize(new Windows.Graphics.SizeInt32(1100, 820));
        var timer = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(700) };
        var pass = 0;
        var results = new List<string>();
        timer.Tick += (_, _) =>
        {
            root.UpdateLayout();
            foreach (var sample in samples)
            {
                var body = sample.Body;
                var color = (body.Foreground as SolidColorBrush)?.Color;
                var fill = (sample.Card.Background as SolidColorBrush)?.Color;
                var valid = body.ActualWidth > 0 && body.ActualHeight >= (sample.Scaled ? 28 : 20)
                    && color is not null && fill is not null && color.Value != fill.Value;
                if (!sample.Outgoing && color is { } ink)
                    valid &= body.ActualTheme == ElementTheme.Dark ? ink.R > 128 : ink.R < 128;
                results.Add($"{(valid ? "PASS" : "FAIL")} theme={body.ActualTheme} outgoing={sample.Outgoing} scaled={sample.Scaled} size={body.ActualWidth:F1}x{body.ActualHeight:F1} text={color} fill={fill}");
            }
            if (pass++ == 0)
            {
                // Force an in-place theme switch; existing rows must update.
                foreach (var child in root.Children.OfType<Border>())
                {
                    var next = child.RequestedTheme == ElementTheme.Light ? ElementTheme.Dark : ElementTheme.Light;
                    child.RequestedTheme = next;
                    ((FrameworkElement)((ScrollViewer)child.Child).Content).RequestedTheme = next;
                    child.Background = new SolidColorBrush(next == ElementTheme.Light ? Microsoft.UI.Colors.WhiteSmoke : Microsoft.UI.ColorHelper.FromArgb(255,32,32,32));
                }
                return;
            }
            timer.Stop();
            File.WriteAllLines(Path.Combine(AppContext.BaseDirectory, "visual-check.log"), results);
        };
        root.Loaded += (_, _) => timer.Start();
        _window.Activate();
        var shell = new Views.ShellPage();
        shell.LoadVisualSamples();
        AppServices.Current.Localization.ApplyTypography(shell);
        _shellWindow = new Window { Title = "micaGO Shell Preview", Content = shell, SystemBackdrop = new MicaBackdrop { Kind = MicaKind.Base } };
        _shellWindow.AppWindow.Resize(new Windows.Graphics.SizeInt32(1500, 1100));
        _shellWindow.Activate();
    }

    private static async void RunHiddenCheck()
    {
        AppServices.Current.Localization.SetLanguage("zh-Hans");
        var log = Path.Combine(AppContext.BaseDirectory, "hidden-check.log");
        File.WriteAllText(log, "Starting\n");
        Application.Current.UnhandledException += (_, e) => File.AppendAllText(log, e.Exception.ToString());
        var frame = new Frame { RequestedTheme = ElementTheme.Dark, Background = new SolidColorBrush(Microsoft.UI.ColorHelper.FromArgb(255, 32, 32, 32)) };
        _window = new Window { Content = frame };
        _window.AppWindow.Resize(new Windows.Graphics.SizeInt32(1160, 840));
        _window.Activate();
        try
        {
            foreach (var messages in new[] { false, true })
            {
                File.AppendAllText(log, messages ? "Messages\n" : "Contacts\n");
                await Views.HiddenItemsPage.CheckAsync(frame, messages);
                File.AppendAllText(log, "PASS empty, single, select, cancel, batch, last item\n");
            }
        }
        catch (Exception ex) { File.AppendAllText(log, ex.ToString()); }
        finally { Application.Current.Exit(); }
    }

    private static async void RunReplyMediaCheck()
    {
        var output = Environment.GetEnvironmentVariable("MICAGO_REPLY_MEDIA_OUTPUT") ?? AppContext.BaseDirectory;
        var log = Path.Combine(output, "reply-media-check-after.log");
        Directory.CreateDirectory(output);
        AppServices.Current.Localization.SetLanguage("zh-Hans");
        var tempFiles = new List<string>();
        try
        {
            string SeedImage(string id, int width, int height, byte r1, byte g1, byte b1, byte r2, byte g2, byte b2, bool stripes)
            {
                var hash = Convert.ToHexStringLower(System.Security.Cryptography.SHA256.HashData(System.Text.Encoding.UTF8.GetBytes(id)));
                var path = Path.Combine(AppServices.Current.Media.Root, hash + ".preview");
                Directory.CreateDirectory(AppServices.Current.Media.Root);
                var pixels = new byte[width * height * 4];
                for (var y = 0; y < height; y++)
                {
                    for (var x = 0; x < width; x++)
                    {
                        var t = (double)x / Math.Max(1, width - 1);
                        var idx = (y * width + x) * 4;
                        var b = (byte)(b1 + (b2 - b1) * t);
                        var g = (byte)(g1 + (g2 - g1) * t);
                        var r = (byte)(r1 + (r2 - r1) * t);
                        if (stripes && ((x / 16 + y / 16) % 2 == 0))
                        {
                            r = (byte)Math.Min(255, r + 40);
                            g = (byte)Math.Min(255, g + 40);
                            b = (byte)Math.Min(255, b + 40);
                        }
                        if (x < 6 || y < 6 || x >= width - 6 || y >= height - 6)
                        {
                            r = 255; g = 60; b = 60;
                        }
                        pixels[idx] = b; pixels[idx + 1] = g; pixels[idx + 2] = r; pixels[idx + 3] = 255;
                    }
                }
                using var fs = File.Open(path, FileMode.Create, FileAccess.Write, FileShare.None);
                var encoder = Windows.Graphics.Imaging.BitmapEncoder.CreateAsync(Windows.Graphics.Imaging.BitmapEncoder.PngEncoderId, fs.AsRandomAccessStream()).GetAwaiter().GetResult();
                encoder.SetPixelData(Windows.Graphics.Imaging.BitmapPixelFormat.Bgra8, Windows.Graphics.Imaging.BitmapAlphaMode.Premultiplied, (uint)width, (uint)height, 96, 96, pixels);
                encoder.FlushAsync().GetAwaiter().GetResult();
                tempFiles.Add(path);
                return path;
            }

            var idWide = "reply-check-wide-" + Guid.NewGuid().ToString("N");
            var idTall = "reply-check-tall-" + Guid.NewGuid().ToString("N");
            var idVideo = "reply-check-video-" + Guid.NewGuid().ToString("N");
            var idMissing = "reply-check-missing-" + Guid.NewGuid().ToString("N");
            SeedImage(idWide, 320, 180, 30, 144, 255, 255, 165, 0, true);
            SeedImage(idTall, 160, 320, 60, 190, 110, 180, 70, 230, true);
            SeedImage(idVideo, 320, 180, 40, 40, 60, 140, 80, 190, false);

            var attWide = new Attachment(idWide, "IMG_WIDE.HEIC", "image/heic", 102400, Width: 320, Height: 180);
            var attTall = new Attachment(idTall, "IMG_TALL.JPG", "image/jpeg", 90000, Width: 160, Height: 320);
            var attVideo = new Attachment(idVideo, "CLIP_001.MOV", "video/quicktime", 512000, Width: 320, Height: 180);
            var attMissing = new Attachment(idMissing, "LOADING.JPG", "image/jpeg", 50000);
            var attVoice = new Attachment("reply-check-voice", "Audio Message.caf", "audio/x-caf", 8192, IsVoiceMessage: true);

            var root = new Grid { Padding = new Thickness(18), ColumnSpacing = 18 };
            AppServices.Current.Localization.ApplyTypography(root);
            root.ColumnDefinitions.Add(new ColumnDefinition());
            root.ColumnDefinitions.Add(new ColumnDefinition());

            var samples = new List<(string Label, MessageBubble Bubble)>();
            for (var column = 0; column < 2; column++)
            {
                var dark = column == 1;
                var pane = new StackPanel { Spacing = 6, Padding = new Thickness(14), RequestedTheme = dark ? ElementTheme.Dark : ElementTheme.Light };
                var border = new Border
                {
                    Child = pane,
                    CornerRadius = new CornerRadius(12),
                    RequestedTheme = pane.RequestedTheme,
                    Background = new SolidColorBrush(dark ? Microsoft.UI.ColorHelper.FromArgb(255, 30, 30, 32) : Microsoft.UI.ColorHelper.FromArgb(255, 245, 245, 247)),
                };
                Grid.SetColumn(border, column);
                root.Children.Add(border);
                pane.Children.Add(new TextBlock { Text = dark ? "深色 · 修复后全部 6 种回复引用" : "浅色 · 修复后全部 6 种回复引用", FontSize = 16, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold });

                var raw = new[]
                {
                    new Message("src-wide", "c1", "", "10:00", false, MessageDeliveryState.Read, SenderName: "Alice", DateCreated: 1000, Attachments: [attWide]),
                    new Message("src-video", "c1", "", "10:01", true, MessageDeliveryState.Read, DateCreated: 2000, Attachments: [attVideo]),
                    new Message("src-tall", "c1", "周末拍的风景照，这是一段很长很长用来测试单行省略号与媒体缩略图垂直居中对齐效果的引用文本内容", "10:02", false, MessageDeliveryState.Read, SenderName: "林晓", DateCreated: 3000, Attachments: [attTall]),
                    new Message("src-missing", "c1", "", "10:03", false, MessageDeliveryState.Read, SenderName: "Alice", DateCreated: 4000, Attachments: [attMissing]),
                    new Message("src-voice", "c1", "", "10:04", false, MessageDeliveryState.Read, SenderName: "Alice", DateCreated: 5000, Attachments: [attVoice]),
                    new Message("src-text", "c1", "纯文字回复引用基线对比", "10:05", true, MessageDeliveryState.Read, DateCreated: 6000),

                    new Message("r-wide-out", "c1", "1. 回复横向照片（发送方）", "10:10", true, MessageDeliveryState.Read, DateCreated: 10000, ReplyToGuid: "p:0/src-wide"),
                    new Message("r-video-in", "c1", "2. 回复视频带播放角标（接收方）", "10:11", false, MessageDeliveryState.Read, SenderName: "Alice", DateCreated: 11000, ReplyToGuid: "p:0/src-video"),
                    new Message("r-tall-out", "c1", "3. 回复竖图 + 超长图文引用", "10:12", true, MessageDeliveryState.Read, DateCreated: 12000, ReplyToGuid: "p:0/src-tall"),
                    new Message("r-missing-in", "c1", "4. 缩略图加载中占位", "10:13", false, MessageDeliveryState.Read, SenderName: "Alice", DateCreated: 13000, ReplyToGuid: "p:0/src-missing"),
                    new Message("r-voice-out", "c1", "5. 回复语音（无缩略图框）", "10:14", true, MessageDeliveryState.Read, DateCreated: 14000, ReplyToGuid: "p:0/src-voice"),
                    new Message("r-text-in", "c1", "6. 回复纯文字基线", "10:15", false, MessageDeliveryState.Read, SenderName: "Alice", DateCreated: 15000, ReplyToGuid: "p:0/src-text"),
                };

                var built = ThreadPresentation.Build(raw, false, "zh-Hans").Where(m => m.Id.StartsWith("r-", StringComparison.Ordinal)).ToArray();
                foreach (var msg in built)
                {
                    var bubble = new MessageBubble { Message = msg, HorizontalAlignment = HorizontalAlignment.Stretch };
                    pane.Children.Add(bubble);
                    samples.Add(($"{(dark ? "dark" : "light")}:{msg.Id}", bubble));
                }
            }

            _window = new Window { Title = "micaGO Reply Media Visual Check (Fixed)", Content = root, SystemBackdrop = new MicaBackdrop { Kind = MicaKind.Base } };
            _window.AppWindow.Resize(new Windows.Graphics.SizeInt32(1200, 1080));
            _window.Activate();

            await Task.Delay(1400);
            root.UpdateLayout();

            var lines = new List<string>();
            var gridPolluted = MediaGalleryCache.TryGetGridBitmap(idWide) is not null
                || MediaGalleryCache.TryGetGridBitmap(idTall) is not null
                || MediaGalleryCache.TryGetGridBitmap(idVideo) is not null;
            var replyCached = MediaGalleryCache.TryGetReplyBitmap(idWide) is not null
                && MediaGalleryCache.TryGetReplyBitmap(idTall) is not null
                && MediaGalleryCache.TryGetReplyBitmap(idVideo) is not null;
            lines.Add($"CACHE replyCached={replyCached} gridPolluted={gridPolluted}");
            if (!replyCached || gridPolluted) throw new Exception($"Cache isolation check failed: replyCached={replyCached}, gridPolluted={gridPolluted}");

            foreach (var (label, bubble) in samples)
            {
                var panel = (Border)bubble.FindName("ReplyPanel");
                var box = (Border)bubble.FindName("ReplyMediaBox");
                var img = (Image)bubble.FindName("ReplyMediaImage");
                var badge = (Border)bubble.FindName("ReplyVideoBadge");
                var text = (RichTextBlock)bubble.FindName("ReplyText");
                var hasSrc = img.Source is Microsoft.UI.Xaml.Media.Imaging.BitmapImage { PixelWidth: > 0 };
                var overflow = text.ActualWidth > panel.ActualWidth;
                lines.Add($"{label} panel={panel.ActualWidth:F0} box={box.Visibility}({box.ActualWidth:F0}x{box.ActualHeight:F0}) img={hasSrc} badge={badge.Visibility} text={text.ActualWidth:F0}x{text.ActualHeight:F0} overflow={overflow}");
                if (overflow) throw new Exception($"ReplyText overflowed ReplyPanel on {label}");
            }

            var bitmap = new Microsoft.UI.Xaml.Media.Imaging.RenderTargetBitmap();
            await bitmap.RenderAsync(root, 1800, 1620);
            var pixels = System.Runtime.InteropServices.WindowsRuntime.WindowsRuntimeBufferExtensions.ToArray(await bitmap.GetPixelsAsync());
            var pngPath = Path.Combine(output, "reply-media-bubbles-after.png");
            using (var fs = File.Open(pngPath, FileMode.Create, FileAccess.Write, FileShare.None))
            {
                var encoder = await Windows.Graphics.Imaging.BitmapEncoder.CreateAsync(Windows.Graphics.Imaging.BitmapEncoder.PngEncoderId, fs.AsRandomAccessStream());
                encoder.SetPixelData(Windows.Graphics.Imaging.BitmapPixelFormat.Bgra8, Windows.Graphics.Imaging.BitmapAlphaMode.Premultiplied, (uint)bitmap.PixelWidth, (uint)bitmap.PixelHeight, 144, 144, pixels);
                await encoder.FlushAsync();
            }
            lines.Add($"SAVED {pngPath} {bitmap.PixelWidth}x{bitmap.PixelHeight}");
            File.WriteAllLines(log, lines);
        }
        catch (Exception ex)
        {
            File.WriteAllText(log, ex.ToString());
        }
        finally
        {
            foreach (var f in tempFiles) { try { if (File.Exists(f)) File.Delete(f); } catch { } }
            Application.Current.Exit();
        }
    }

    private static async void RunViewerCheck()
    {
        var root = new Grid();
        _window = new Window { Content = root, Title = "Offline viewer check" };
        _window.Activate();
        var id = Guid.NewGuid().ToString("N");
        var hash = Convert.ToHexStringLower(System.Security.Cryptography.SHA256.HashData(System.Text.Encoding.UTF8.GetBytes(id)));
        var path = Path.Combine(AppServices.Current.Media.Root, hash + ".original");
        var log = Path.Combine(AppContext.BaseDirectory, "viewer-check.log");
        try
        {
            File.Copy(Path.Combine(AppContext.BaseDirectory, "Assets", "test_contact_avatar.png"), path);
            var item = new Attachment(id, "Offline sample.png", "image/png", new FileInfo(path).Length);
            var message = new Message("sample", "demo", "", "10:30", false, MessageDeliveryState.Delivered);
            await Task.Delay(350);
            var details = new Views.ConversationDetailsPage();
            root.Children.Add(details);
            var results = new List<string>();
            var opened = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            MediaViewerService.CheckViewer = (window, image, retry) =>
            {
                var decoded = image.Source is Microsoft.UI.Xaml.Media.Imaging.BitmapImage { PixelWidth: > 0 };
                results.Add($"decoded={decoded}, retry={retry.Visibility}");
                window.DispatcherQueue.TryEnqueue(() => { window.Close(); opened.TrySetResult(); });
            };
            await details.CheckSharedContentAsync(message, item);
            await opened.Task.WaitAsync(TimeSpan.FromSeconds(3));
            results.Add("Details tile opened");
            root.Children.Clear();
            var shell = new Views.ShellPage();
            shell.LoadVisualSamples();
            root.Children.Add(shell);
            var bubble = new MessageBubble();
            root.Children.Add(bubble);
            await Task.Delay(150);
            opened = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            await bubble.CheckViewerAsync(message, item);
            await opened.Task.WaitAsync(TimeSpan.FromSeconds(4));
            results.Add("Bubble opened");
            File.Move(path, Path.ChangeExtension(path, ".preview"));
            File.WriteAllText(path, "invalid");
            await MediaViewerService.ShowAsync(root.XamlRoot, message, item, ["demo"], [item]);
            File.Delete(Path.ChangeExtension(path, ".preview"));
            await MediaViewerService.ShowAsync(root.XamlRoot, message, item, ["demo"], [item]);
            if (!results.SequenceEqual(new[] {
                "decoded=True, retry=Collapsed", "Details tile opened",
                "decoded=True, retry=Collapsed", "Bubble opened",
                "decoded=True, retry=Visible", "decoded=False, retry=Visible"
            })) throw new Exception(string.Join(", ", results));
            File.WriteAllLines(log, results);
        }
        catch (Exception error) { File.WriteAllText(log, error.ToString()); }
        finally
        {
            MediaViewerService.CheckViewer = null;
            File.Delete(path);
            File.Delete(Path.ChangeExtension(path, ".preview"));
            Application.Current.Exit();
        }
    }
}
