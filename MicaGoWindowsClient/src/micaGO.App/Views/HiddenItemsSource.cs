using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Media;
using MicaGo.App.Services;
using MicaGo.Core.Models;
using MicaGo.Infrastructure.Connection;

namespace MicaGo.App.Views;

internal sealed record HiddenItemsSource(
    bool IsMessages, IHiddenPreferences Preferences, Func<Task<HiddenItem[]>> Load,
    Func<IEnumerable<string>, Task<int>> Restore, Action Back)
{
    public static HiddenItemsSource Contacts(ShellPage host) => new(
        false, AppServices.Current.ChatPreferences,
        () => Task.FromResult(host.HiddenChats.Select(HiddenItem.Contact).ToArray()),
        host.RestoreHiddenChatsAsync, host.GoBackInDetail);

    public static HiddenItemsSource Messages(ShellPage host) => new(
        true, AppServices.Current.MessagePreferences,
        async () => (await host.GetHiddenMessagesAsync()).DistinctBy(m => m.ServerKey)
            .Select(m => HiddenItem.FromMessage(m, host.ChatForMessage(m.ChatId))).ToArray(),
        host.RestoreHiddenMessagesAsync, host.GoBackInDetail);
}

public sealed class HiddenItem(string id, string title, string preview, string? avatarPath,
    string time = "", string glyph = "") : System.ComponentModel.INotifyPropertyChanged
{
    private static LocalizationService L => AppServices.Current.Localization;
    public string Id => id;
    public string Title => title;
    public string Preview => preview;
    public string Time => time;
    public string Glyph => glyph;
    public ImageSource? Avatar => Ui.Image(avatarPath);
    public string RestoreLabel => L["restoreItem"];
    public Visibility IconVisibility => glyph.Length == 0 ? Visibility.Collapsed : Visibility.Visible;
    public CornerRadius Corners { get; private set; }
    public Thickness Stroke { get; private set; }
    public Visibility ActionVisibility { get; private set; } = Visibility.Visible;
    public event System.ComponentModel.PropertyChangedEventHandler? PropertyChanged;

    internal void SetEdges(bool first, bool last)
    {
        Corners = new CornerRadius(first ? 8 : 0, first ? 8 : 0, last ? 8 : 0, last ? 8 : 0);
        Stroke = new Thickness(1, first ? 1 : 0, 1, 1);
    }

    internal void SetSelecting(bool active)
    {
        ActionVisibility = active ? Visibility.Collapsed : Visibility.Visible;
        PropertyChanged?.Invoke(this, new(nameof(ActionVisibility)));
    }

    public static HiddenItem Contact(ChatSummary chat)
    {
        var handle = chat.IsGroup ? null : chat.Participants?.FirstOrDefault(p =>
            p != chat.Title && (p.Contains('@') || p.Count(char.IsDigit) >= 5));
        return new(chat.Id, chat.Title, handle ?? chat.ServiceLabel, chat.AvatarPath);
    }

    public static HiddenItem FromMessage(Message message, ChatSummary? chat)
    {
        var title = message.IsOutgoing ? L["you"] : message.SenderName ?? chat?.Title ?? message.SenderIdentity ?? message.ChatId;
        var avatar = message.IsOutgoing ? null : message.SenderAvatarPath ?? (chat?.IsGroup == false ? chat.AvatarPath : null);
        var preview = MessageSemantics.PreviewText(message);
        var glyph = "";
        if (message.Media.FirstOrDefault(a => !a.IsOpaquePreviewPayload && !a.IsLinkPreview) is { } attachment)
        {
            var (icon, label) = attachment.IsVideo ? ("\uE714", "hiddenVideo")
                : attachment.IsImage ? ("\uEB9F", "hiddenPhoto")
                : attachment.IsAudio ? ("\uE8D6", "hiddenAudio") : ("\uE8A5", "hiddenFile");
            glyph = icon;
            if (preview == "[Attachment]") preview = label == "hiddenFile" && !string.IsNullOrWhiteSpace(attachment.FileName)
                ? attachment.FileName : L[label];
        }
        else if (preview == "[Attachment]") preview = message.AttachmentLabel ?? L["hiddenUnavailable"];
        return new(message.ServerKey, title, preview, avatar, message.SentAt, glyph);
    }
}
