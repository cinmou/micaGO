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
