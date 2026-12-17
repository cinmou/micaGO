using Microsoft.UI.Xaml.Media.Imaging;
using Windows.Graphics.Imaging;
using Windows.Storage;
using System.Runtime.InteropServices.WindowsRuntime;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using MicaGo.App.Services;
using MicaGo.Core.Models;

namespace MicaGo.App.Views;

public sealed partial class HiddenItemsPage
{
    internal static async Task CheckAsync(Frame frame, bool messages)
    {
        var data = new List<HiddenItem>();
        var source = new HiddenItemsSource(messages,
            messages ? AppServices.Current.MessagePreferences : AppServices.Current.ChatPreferences,
            () => Task.FromResult(data.ToArray()),
            ids => Task.FromResult(data.RemoveAll(row => ids.Contains(row.Id))), () => { });
        frame.Navigate(typeof(HiddenItemsPage), source);
        await Task.Delay(300);
        var page = (HiddenItemsPage)frame.Content;
        void Check(bool condition, string message)
        {
            if (!condition) throw new Exception(message);
        }
        Check(page.EmptyState.Visibility == Visibility.Visible && page.SelectButton.Visibility == Visibility.Collapsed
              && page.ReloadButton.Visibility == Visibility.Collapsed, "Empty state failed");
        for (int i = 0; i < 32; i++)
            data.Add(messages ? HiddenItem.FromMessage(new Message(i.ToString(), "demo", "Sample", "10:05",
                false, MessageDeliveryState.Delivered, SenderName: "Alex"), null)
                : HiddenItem.Contact(new ChatSummary(i.ToString(), "Alex", "", "", 0, "A", Participants: ["alex@example.org"])));
        await page.ReloadAsync();
        await Task.Delay(250);
        Check(page.Rows.ContainerFromIndex(0) != null && page.Rows.SelectionMode == ListViewSelectionMode.None
            && !page.Rows.IsItemClickEnabled, "Normal mode failed");
        async Task CaptureAsync(string name)
        {
            var bitmap = new RenderTargetBitmap();
            await bitmap.RenderAsync(frame, 410, 290);
            var pixels = (await bitmap.GetPixelsAsync()).ToArray();
            var folder = await StorageFolder.GetFolderFromPathAsync(AppContext.BaseDirectory);
            var file = await folder.CreateFileAsync(name + ".png", CreationCollisionOption.ReplaceExisting);
            using var stream = await file.OpenAsync(FileAccessMode.ReadWrite);
            var encoder = await BitmapEncoder.CreateAsync(BitmapEncoder.PngEncoderId, stream);
            encoder.SetPixelData(BitmapPixelFormat.Bgra8, BitmapAlphaMode.Premultiplied, (uint)bitmap.PixelWidth,
                (uint)bitmap.PixelHeight, 96, 96, pixels);
            await encoder.FlushAsync();
        }
        if (!messages) await CaptureAsync("contacts");
        page._scroll!.ChangeView(null, 180, null, true);
        await Task.Delay(160);
        Check(page.HeaderMaterial.Visibility == Visibility.Visible, "Scrolled header failed");
        page._scroll.ChangeView(null, 0, null, true);
        await Task.Delay(150);
        await page.RestoreAsync([data[0].Id]);
        Check(data.Count == 31 && page.Feedback.Severity == InfoBarSeverity.Success && !page.SyncNotice.IsOpen, "Single restore failed");
        page.SetSelecting(true);
        page.Rows.SelectAll();
        if (messages)
        {
            page.SelectAll_Click(page.SelectAllButton, null!);
            page.Rows.SelectedItems.Add(data[1]);
            page.Rows.SelectedItems.Add(data[2]);
            await Task.Delay(350);
            await CaptureAsync("messages");
        }
        page.SetSelecting(false);
        page.SetSelecting(true);
        Check(page.SelectedIds().Length == 0, "Cancel left stale selection");
        page.Rows.SelectAll();
        page.SelectAll_Click(page.SelectAllButton, null!);
        Check(page.SelectedIds().Length == 0, "Clear selection failed");
        page.Rows.SelectAll();
        await page.RestoreAsync(page.SelectedIds());
        Check(data.Count == 0 && page.EmptyState.Visibility == Visibility.Visible && !page._selecting, "Batch restore failed");
        data.Add(new HiddenItem("last", "Alex", "Sample", null));
        await page.ReloadAsync();
        await page.RestoreAsync(["last"]);
        Check(page.EmptyState.Visibility == Visibility.Visible && page.Feedback.Severity == InfoBarSeverity.Success,
            "Last item failed");
        await page.RunAsync(() => Task.FromException<int>(new IOException()), true);
        Check(page.Feedback.Message == L["hiddenRestoreError"], "Local failure misreported as offline");
    }
}
