namespace MicaGo.Core.Models;

public static class SettingKeys
{
    public const string Notifications = "settings.notifications";
    public const string NotificationPreview = "settings.notificationPreview";
    public const string Tray = "settings.tray";
    public const string ShowConnectionStatus = "settings.showConnectionStatus";
    public const string Theme = "settings.theme";
    public const string Language = "settings.language";
    public const string DeveloperMode = "settings.developerMode";
    public const string SidebarWidthRatio = "settings.sidebarWidthRatio";

    public const string AutoCheckUpdates = "settings.autoCheckUpdates";
    public const string LastUpdateCheckAt = "settings.lastUpdateCheckAt";
    public const string CachedUpdateResult = "settings.cachedUpdateResult";
    public const string SkippedUpdateVersion = "settings.skippedUpdateVersion";

    public const string AuthRejected = "auth.rejected";
    public const string SyncCursor = "sync.cursor";
    public const string ChatPreferences = "chat.preferences.v1";
    public const string MessagePreferences = "message.preferences.v1";
    public const string ReadState = "read.state.v1";
    public const string ScrollPositions = "thread.scroll.positions.v1";

    public const string ChatMuteServerMigrated = "chat.mute.serverMigrated";
    public const string LegacyGoogleCleaned = "contacts.legacyGoogleCleaned";
    public const string GoogleClientId = "google.clientId";
    public const string GoogleSyncToken = "google.syncToken";
    public const string GoogleLastSync = "google.lastSync";

    public const string VcfLastImport = "contacts.vcf.lastImport";
    public const string MacContactsSyncEnabled = "contacts.macSync.enabled";
    public const string MacContactsSyncRevision = "contacts.macSync.revision";
    public const string MacContactsSyncServerEnabled = "contacts.macSync.serverEnabled";

    public const string AppearanceChatBackground = "appearance.chatBackground";
    public const string AppearanceChatBackgroundStretch = "appearance.chatBackgroundStretch";
    public const string AppearanceBubbleMode = "appearance.bubbleMode";
    public const string AppearanceBubbleColor = "appearance.bubbleColor";
    public const string AppearanceTwemojiFlags = "appearance.twemojiFlags";
    public const string AppearanceAvatarPrefix = "appearance.avatar.";

    public const string DisplayHideUnsupported = "display.hideUnsupported";
    public const string DisplayMergeSystem = "display.mergeSystem";
    public const string DisplayMergeTapbacks = "display.mergeTapbacks";
    public const string DisplayEffectHints = "display.effectHints";
    public const string DisplayDebugChats = "display.debugChats";

    public const string ReadWatermarkPrefix = "read.watermark.";
    public const string ChatPinnedPrefix = "chat.pinned.";
    public const string ChatMutedPrefix = "chat.muted.";
    public const string ChatMergeRoutesPrefix = "chat.mergeRoutes.";
    public const string ChatSendRoutePrefix = "chat.sendRoute.";

    public static string ReadWatermark(string route) => ReadWatermarkPrefix + route;
    public static string ChatPinned(string key) => ChatPinnedPrefix + key;
    public static string ChatMuted(string key) => ChatMutedPrefix + key;
    public static string ChatMergeRoutes(string key) => ChatMergeRoutesPrefix + key;
    public static string ChatSendRoute(string key) => ChatSendRoutePrefix + key;
}
