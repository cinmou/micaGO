using Microsoft.Windows.AppNotifications;
using Microsoft.Windows.AppNotifications.Builder;

namespace MicaGo.App.Services;

public sealed class NotificationService : IDisposable
{
    private bool _registered;
    private AppNotificationManager? _manager;

    public bool Enabled { get; set; }
    public bool ShowMessageText { get; set; } = true;
    public string HiddenBodyText { get; set; } = "New message";
    public bool IsRegistered => _registered;
    public AppNotificationSetting? SystemSetting { get; private set; }
    public string? RegistrationError { get; private set; }

    /// <summary>Raised (on a background thread) when the user clicks a message notification.</summary>
    public event EventHandler<(string ChatId, string? DeviceId, long Through)>? ChatActivated;
    public event EventHandler<(string ChatId, string DeviceId, string Text, long Through)>? ReplyRequested;
    public event EventHandler<(string ChatId, string DeviceId, long Through)>? MarkReadRequested;

    public bool Register()
    {
        if (_registered) return true;
        try
        {
            if (!AppNotificationManager.IsSupported())
            {
                RegistrationError = "Windows app notifications are not supported on this system.";
                SystemSetting = AppNotificationSetting.Unsupported;
                return false;
            }

            _manager = AppNotificationManager.Default;
            _manager.NotificationInvoked += OnNotificationInvoked;
            var iconPath = Path.Combine(AppContext.BaseDirectory, "Assets", "micaGO.Windows.png");
            if (File.Exists(iconPath)) _manager.Register("micaGO", new Uri(iconPath));
            else _manager.Register();
            SystemSetting = _manager.Setting;
            RegistrationError = null;
            _registered = true;
            return true;
        }
        catch (Exception exception)
        {
            if (_manager is not null) _manager.NotificationInvoked -= OnNotificationInvoked;
            _manager = null;
            _registered = false;
            SystemSetting = null;
            RegistrationError = $"0x{exception.HResult:X8}: {exception.Message}";
            System.Diagnostics.Debug.WriteLine($"[Notifications] registration failed: {RegistrationError}");
            return false;
        }
    }

    private void OnNotificationInvoked(AppNotificationManager sender, AppNotificationActivatedEventArgs args)
    {
        if (args.Arguments.TryGetValue("chat", out var chatId) && !string.IsNullOrWhiteSpace(chatId))
        {
            if (args.Arguments.TryGetValue("action", out var action))
            {
                if (action == "reply")
                {
                    if (args.Arguments.TryGetValue("device", out var device) && args.UserInput.TryGetValue("replyText", out var text) && !string.IsNullOrWhiteSpace(text))
                    {
                        args.Arguments.TryGetValue("through", out var cutoff);
                        long.TryParse(cutoff, out var replyThrough);
                        ReplyRequested?.Invoke(this, (chatId, device, text, replyThrough));
                    }
                    return;
                }
                if (action == "markRead")
                {
                    if (args.Arguments.TryGetValue("device", out var device))
                    {
                        args.Arguments.TryGetValue("through", out var cutoff);
                        long.TryParse(cutoff, out var readThrough);
                        MarkReadRequested?.Invoke(this, (chatId, device, readThrough));
                    }
                    return;
                }
            }
            args.Arguments.TryGetValue("device", out var owner);
            args.Arguments.TryGetValue("through", out var throughValue);
            long.TryParse(throughValue, out var through);
            if (string.IsNullOrEmpty(owner)) through = 0;
            ChatActivated?.Invoke(this, (chatId, string.IsNullOrEmpty(owner) ? null : owner, through));
        }
    }

    public void Show(string title, string body, string chatId, string? avatarPath = null, long through = 0)
    {
        if (!Enabled || AppServices.Current.Connection.TokenRejected) return;
        if (!Register() || _manager is null) return;
        var visibleBody = ShowMessageText ? body : HiddenBodyText;
        try
        {
            if (TryGetAvatarUri(avatarPath, out var avatarUri))
            {
                try
                {
                    _manager.Show(BuildNotification(title, visibleBody, chatId, avatarUri, through));
                    return;
                }
                catch (Exception exception)
                {
                    // A malformed or unsupported contact photo must not suppress
                    // the message notification itself.
                    System.Diagnostics.Debug.WriteLine($"[Notifications] avatar rejected: 0x{exception.HResult:X8}: {exception.Message}");
                }
            }

            _manager.Show(BuildNotification(title, visibleBody, chatId, null, through));
        }
        catch (Exception exception)
        {
            System.Diagnostics.Debug.WriteLine($"[Notifications] show failed: 0x{exception.HResult:X8}: {exception.Message}");
        }
    }

    private static AppNotification BuildNotification(string title, string body, string chatId, Uri? avatarUri, long through)
    {
        var builder = new AppNotificationBuilder()
            .AddText(title)
            .AddText(body)
            .AddArgument("chat", chatId)
            .AddArgument("through", through.ToString(System.Globalization.CultureInfo.InvariantCulture));
        if (avatarUri is not null)
            builder.SetAppLogoOverride(avatarUri, AppNotificationImageCrop.Circle, title);
        if (AppServices.Current.Connection.Profile?.DeviceId is {Length:>0} device)
        {
            var throughArg = through.ToString(System.Globalization.CultureInfo.InvariantCulture);
            builder.AddArgument("device", device);
            var l=AppServices.Current.Localization;
            builder.AddTextBox("replyText", l["message"], string.Empty)
                .AddButton(new AppNotificationButton(l["notificationReply"])
                    .AddArgument("action", "reply").AddArgument("chat", chatId).AddArgument("device", device).AddArgument("through", throughArg).SetInputId("replyText"))
                .AddButton(new AppNotificationButton(l["markRead"])
                    .AddArgument("action", "markRead").AddArgument("chat", chatId).AddArgument("device", device).AddArgument("through", throughArg));
        }
        var notification=builder.BuildNotification();
        notification.Group=ChatNotificationGroup(chatId);
        notification.Tag=through.ToString(System.Globalization.CultureInfo.InvariantCulture);
        return notification;
    }

    public void ShowReplyStatus(string chatId, string message)
    {
        if (!Register() || _manager is null) return;
        try { _manager.Show(new AppNotificationBuilder().AddText("micaGO").AddText(message).AddArgument("chat", chatId).BuildNotification()); }
        catch { }
    }

    private static string ChatNotificationGroup(string chatId)=>Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(System.Text.Encoding.UTF8.GetBytes(chatId)))[..16];

    public async Task DismissAllAsync()
    {
        if (_manager is null) return;
        try { await _manager.RemoveAllAsync(); } catch { }
    }

    public async Task DismissChatAsync(string chatId) {
        if(_manager is null)return;
        try {await _manager.RemoveByGroupAsync(ChatNotificationGroup(chatId));}
        catch(Exception error) {System.Diagnostics.Debug.WriteLine($"[Notifications] dismissal failed: {error.GetType().Name}");}
    }

    public async Task DismissChatThroughAsync(string chatId, long through)
    {
        if (_manager is null || through <= 0) return;
        try
        {
            foreach (var notification in await _manager.GetAllAsync())
                if (notification.Group == ChatNotificationGroup(chatId) &&
                    long.TryParse(notification.Tag, out var timestamp) && timestamp > 0 && timestamp <= through)
                    await _manager.RemoveByIdAsync(notification.Id);
        }
        catch (Exception error)
        {
            System.Diagnostics.Debug.WriteLine($"[Notifications] dismissal failed: {error.GetType().Name}");
        }
    }

    private static bool TryGetAvatarUri(string? avatarPath, out Uri? avatarUri)
    {
        avatarUri = null;
        if (string.IsNullOrWhiteSpace(avatarPath) || !File.Exists(avatarPath)) return false;
        var extension = Path.GetExtension(avatarPath);
        if (!extension.Equals(".png", StringComparison.OrdinalIgnoreCase)
            && !extension.Equals(".jpg", StringComparison.OrdinalIgnoreCase)
            && !extension.Equals(".jpeg", StringComparison.OrdinalIgnoreCase)
            && !extension.Equals(".svg", StringComparison.OrdinalIgnoreCase)) return false;
        avatarUri = new Uri(Path.GetFullPath(avatarPath), UriKind.Absolute);
        return avatarUri.IsFile;
    }

    public void Dispose()
    {
        if (!_registered) return;
        try { _manager?.Unregister(); } catch { }
        if (_manager is not null) _manager.NotificationInvoked -= OnNotificationInvoked;
        _manager = null;
        _registered = false;
    }
}
