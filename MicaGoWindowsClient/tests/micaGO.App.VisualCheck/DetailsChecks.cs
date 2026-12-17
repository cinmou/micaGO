using MicaGo.App.Services;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using MicaGo.Core.Models;

namespace MicaGo.App.Views;

public sealed partial class ConversationDetailsPage
{
    internal async Task CheckSharedContentAsync(Message message, Attachment image)
    {
        _pageCts = new CancellationTokenSource();
        _routes = [message.ChatId];
        var rows = Enumerable.Range(0, 145).Select(i => message with
        {
            Id = $"sample-{i}", Text = $"https://example.org/{i}", DateCreated = 145 - i,
            Attachments = [i == 0 ? image : image with { Id = $"image-{i}" },
                new Attachment($"file-{i}", "sample.pdf", "application/pdf", 100)]
        }).ToArray();
        await AppServices.Current.Cache.UpsertMessagesAsync(rows);
        await LoadDetailsContentAsync(_pageCts.Token);
        UpdateLayout();
        await Task.Delay(250);
        if (_allMedia.Count != 120) throw new Exception($"Initial page: {_allMedia.Count}");
        DetailScroll.ChangeView(null, DetailScroll.ScrollableHeight, null, true);
        for (var i = 0; i < 30 && _allMedia.Count < rows.Length; i++) await Task.Delay(100);
        if (_allMedia.Count != rows.Length) throw new Exception("Scrolling did not load the second page.");
        DetailScroll.ChangeView(null, 0, null, true);
        foreach (var kind in _pages.Keys)
        {
            AddRows(kind, rows.Skip(70));
            if (Count(kind) != rows.Length) throw new Exception($"Paging failed: {kind}");
            SelectTab(kind);
            UpdateLayout();
            await Task.Delay(100);
        }
        SelectTab("media");
        UpdateLayout();
        await Task.Delay(250);
        var visibleTabs = Filters.Children.OfType<Button>().Where(b => b.Visibility == Visibility.Visible).ToArray();
        if (visibleTabs.Length != 3 || visibleTabs.Any(b => b.ActualWidth < 80) || Math.Abs(visibleTabs[0].ActualWidth - visibleTabs[2].ActualWidth) > 2)
            throw new Exception($"Filter tabs did not stretch evenly: {string.Join(", ", visibleTabs.Select(b => $"{b.Tag}={b.ActualWidth:F1}"))}");
        if (MediaList.TryGetElement(0) is not Button { DataContext: DetailsMediaItem } tile)
            throw new Exception("Missing media tile");
        if (tile.Content is not Grid grid || grid.Children[0] is not Image { Source: not null })
            throw new Exception("Missing thumbnail after recycling");
        MediaTile_Click(tile, null!);
    }
}
