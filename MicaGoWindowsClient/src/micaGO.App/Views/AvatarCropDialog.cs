using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using MicaGo.App.Services;
using Windows.Foundation;
using Windows.Graphics.Imaging;
using Windows.Storage;
using Windows.Storage.Streams;

namespace MicaGo.App.Views;

internal static class AvatarCropDialog
{
    public static async Task<byte[]?> ShowAsync(StorageFile file, XamlRoot root, ElementTheme theme,
        LocalizationService l, CancellationToken token)
    {
        using var stream = await file.OpenReadAsync();
        var decoder = await BitmapDecoder.CreateAsync(stream);
        var ratio = Math.Min(1d, 2048d / Math.Max(decoder.PixelWidth, decoder.PixelHeight));
        var transform = new BitmapTransform
        {
            ScaledWidth = Math.Max(1u, (uint)Math.Round(decoder.PixelWidth * ratio)),
            ScaledHeight = Math.Max(1u, (uint)Math.Round(decoder.PixelHeight * ratio))
        };
        using var bitmap = await decoder.GetSoftwareBitmapAsync(BitmapPixelFormat.Bgra8,
            BitmapAlphaMode.Premultiplied, transform, ExifOrientationMode.RespectExifOrientation,
            ColorManagementMode.ColorManageToSRgb);
        if (token.IsCancellationRequested) return null;
        var source = new WriteableBitmap(bitmap.PixelWidth, bitmap.PixelHeight);
        bitmap.CopyToBuffer(source.PixelBuffer);
        source.Invalidate();

        const double size = 280;
        var image = new Image { Source = source, Stretch = Stretch.Fill };
        var frame = new Canvas
        {
            Width = size, Height = size,
            Clip = new RectangleGeometry { Rect = new Rect(0, 0, size, size) },
            Background = new SolidColorBrush(Microsoft.UI.Colors.Black),
            ManipulationMode = ManipulationModes.TranslateX | ManipulationModes.TranslateY
        };
        frame.Children.Add(image);
        var mask = new GeometryGroup { FillRule = FillRule.EvenOdd };
        mask.Children.Add(new RectangleGeometry { Rect = new Rect(0, 0, size, size) });
        mask.Children.Add(new EllipseGeometry
        {
            Center = new Point(size / 2, size / 2), RadiusX = size / 2, RadiusY = size / 2
        });
        frame.Children.Add(new Microsoft.UI.Xaml.Shapes.Path
        {
            Data = mask, IsHitTestVisible = false,
            Fill = new SolidColorBrush(Windows.UI.Color.FromArgb(160, 0, 0, 0))
        });
        frame.Children.Add(new Microsoft.UI.Xaml.Shapes.Ellipse
        {
            Width = size, Height = size, IsHitTestVisible = false,
            Stroke = new SolidColorBrush(Microsoft.UI.Colors.White), StrokeThickness = 2
        });

        var zoom = new Slider { Minimum = 1, Maximum = 4, Value = 1, StepFrequency = 0.05 };
        AutomationProperties.SetName(zoom, l["avatarZoom"]);
        // Keep the crop center in oriented source pixels so zoom does not reset the pan.
        double x = bitmap.PixelWidth / 2d, y = bitmap.PixelHeight / 2d;
        var minSide = Math.Min(bitmap.PixelWidth, bitmap.PixelHeight);
        double side = minSide;
        void Position()
        {
            side = Math.Max(1, minSide / zoom.Value);
            x = Math.Clamp(x, side / 2, bitmap.PixelWidth - side / 2);
            y = Math.Clamp(y, side / 2, bitmap.PixelHeight - side / 2);
            var scale = size / side;
            image.Width = bitmap.PixelWidth * scale;
            image.Height = bitmap.PixelHeight * scale;
            Canvas.SetLeft(image, size / 2 - x * scale);
            Canvas.SetTop(image, size / 2 - y * scale);
        }
        Position();
        zoom.ValueChanged += (_, _) => Position();
        frame.ManipulationDelta += (_, e) =>
        {
            x -= e.Delta.Translation.X * side / size;
            y -= e.Delta.Translation.Y * side / size;
            Position();
            e.Handled = true;
        };
        frame.PointerWheelChanged += (_, e) =>
        {
            var step = e.GetCurrentPoint(frame).Properties.MouseWheelDelta / 1200d;
            zoom.Value = Math.Clamp(zoom.Value + step, zoom.Minimum, zoom.Maximum);
            e.Handled = true;
        };

        var panel = new StackPanel { Spacing = 12 };
        panel.Children.Add(new TextBlock { Text = l["cropHint"], TextWrapping = TextWrapping.Wrap });
        panel.Children.Add(frame);
        panel.Children.Add(zoom);
        var dialog = new ContentDialog
        {
            XamlRoot = root, RequestedTheme = theme, Title = l["cropAvatar"], Content = panel,
            PrimaryButtonText = l["avatarSave"], CloseButtonText = l["cancel"],
            DefaultButton = ContentDialogButton.Primary
        };
        if (await dialog.ShowAsync() != ContentDialogResult.Primary || token.IsCancellationRequested) return null;

        // Save the square behind the circular guide. PersonPicture applies the final mask.
        var length = (int)Math.Round(side);
        var left = Math.Clamp((int)Math.Round(x - side / 2), 0, bitmap.PixelWidth - length);
        var top = Math.Clamp((int)Math.Round(y - side / 2), 0, bitmap.PixelHeight - length);
        using var output = new InMemoryRandomAccessStream();
        var encoder = await BitmapEncoder.CreateAsync(BitmapEncoder.PngEncoderId, output);
        encoder.SetSoftwareBitmap(bitmap);
        encoder.BitmapTransform.Bounds = new BitmapBounds
        {
            X = (uint)left, Y = (uint)top, Width = (uint)length, Height = (uint)length
        };
        await encoder.FlushAsync();
        using var reader = new DataReader(output.GetInputStreamAt(0));
        await reader.LoadAsync((uint)output.Size);
        var png = new byte[checked((int)output.Size)];
        reader.ReadBytes(png);
        return png;
    }
}
