// micaGO Web UI — macOS Messages inspired minimalist web client.
// Core flow inspired by PeronGH/imsgweb + selected Flutter UX parity; zero build dependencies.

const TAPBACK_EMOJI = {
  2000: "❤️",
  2001: "👍",
  2002: "👎",
  2003: "😂",
  2004: "‼️",
  2005: "❓",
};

const LANG_STORAGE_KEY = "micago_web_lang";
const SUPPORTED_LANGS = ["en", "zh-Hans", "zh-Hant"];

const I18N = {
  en: {
    langBadge: "EN",
    switchLang: "Switch language (EN / 简 / 繁)",
    themeLight: "Switch to light mode",
    themeDark: "Switch to dark mode",
    connecting: "Connecting…",
    accessPassword: "Access password",
    unlock: "Unlock",
    errWrongPassword: "Incorrect password. Please try again.",
    errTooManyAttempts: "Too many attempts. Please try again later.",
    errLoginFailed: "Sign-in failed",
    errServerUnreachable: "Unable to connect to server",
    collapseSidebar: "Collapse sidebar",
    showSidebar: "Show sidebar",
    logout: "Sign out",
    searchContacts: "Search contacts",
    clearSearch: "Clear search",
    filterAll: "All",
    filterUnread: "Unread",
    loadingChats: "Loading conversations…",
    noMatchingContacts: "No matching contacts",
    noUnreadChats: "No unread conversations",
    noChats: "No conversations yet",
    youPrefix: "You: ",
    you: "You",
    selectConversation: "Select a conversation",
    scrollToBottom: "Scroll to bottom",
    dropToAttach: "Drop files to attach",
    membersCount: "{n} members",
    switchRoute: "Switch send address",
    backToChats: "Back to conversations",
    searchChat: "Search messages",
    mediaFilesLinks: "Media, files & links",
    inChatSearchPlaceholder: "Search messages or files in this chat…",
    closeSearch: "Close search",
    searching: "Searching…",
    noSearchMatches: "No matching messages",
    msgPlaceholder: "[Message]",
    locateFailed: "Could not locate message",
    locateError: "Failed to locate message",
    locateNotVisible: "Message not found in current view",
    loading: "Loading…",
    noContent: "Nothing here yet",
    noMedia: "No photos or videos",
    videoBadge: "Video",
    attachment: "Attachment",
    locate: "Locate",
    noFiles: "No files",
    noLinks: "No links",
    loadMore: "Load more",
    tabMedia: "Media",
    tabFiles: "Files",
    tabLinks: "Links",
    close: "Close",
    loadMediaError: "Failed to load media",
    loadingMessages: "Loading messages…",
    loadingOlder: "Loading earlier messages…",
    loadOlder: "Load earlier messages",
    noMessages: "No messages yet",
    retracted: "Message unsent",
    attSticker: "[Sticker]",
    attVoice: "[Voice message]",
    attPhoto: "[Photo]",
    attVideo: "[Video]",
    attFilePrefix: "[File]",
    attBracket: "[Attachment]",
    attSingleDraft: "[Attachment] {name}",
    attMultiDraft: "[{n} attachments]",
    clickToDownload: "Click to download",
    statusFailed: "Send failed",
    statusUnconfirmed: "Awaiting confirmation…",
    statusSending: "Sending…",
    statusEdited: "Edited",
    statusRead: "Read",
    statusDelivered: "Delivered",
    copyText: "Copy text",
    copied: "Copied",
    copyFailed: "Copy failed",
    remove: "Remove",
    readonlyRoute: "This route is view-only (SMS sending is not enabled on Mac)",
    removeAttachment: "Remove attachment",
    addAttachment: "Attach files",
    send: "Send",
    sms: "SMS",
    message: "Message",
    downloadOriginal: "Download original",
    prevImage: "Previous",
    nextImage: "Next",
    maxFilesToast: "Up to 12 files per message",
    loadChatsError: "Failed to load conversations",
    loadChatsNetworkError: "Failed to load conversations. Check your connection.",
    loadHistoryError: "Failed to load message history",
    sendAttError: "Failed to send attachment",
    sendAttNetworkError: "Failed to send attachment. Check your connection.",
    sendMsgError: "Failed to send message",
    sendMsgNetworkError: "Send failed. Check your connection.",
    sysGroupRenamedTo: "Group name changed to \"{title}\"",
    sysMemberLeft: "Someone left the group",
    sysMemberJoined: "Someone joined the group",
    sysGroupRenamed: "Group name changed",
    sysGroupPhotoChanged: "Group photo changed",
    sysGroupUpdated: "Group info updated",
    yesterday: "Yesterday",
    todayAt: "Today {time}",
    yesterdayAt: "Yesterday {time}",
    listSep: ", ",
    settings: "Settings",
    settingsTitle: "Settings",
    settingsAppearance: "Appearance & Language",
    settingsTheme: "Theme",
    themeSystem: "System",
    themeLightShort: "Light",
    themeDarkShort: "Dark",
    settingsLanguage: "Language",
    langAuto: "Follow browser",
    settingsMessaging: "Messaging",
    settingsSendKey: "Send shortcut",
    sendKeyEnter: "Enter",
    sendKeyModEnter: "{mod} + Enter",
    sendKeyHintEnter: "Press Enter to send, Shift + Enter for a new line.",
    sendKeyHintMod: "Press {mod} + Enter to send, Enter for a new line.",
    settingsNotifications: "Notifications",
    settingsBrowserNotify: "Desktop notifications",
    settingsBrowserNotifyBody: "Notify when a new message arrives while this tab is in the background.",
    settingsNotifyPreview: "Show message preview",
    settingsNotifyPreviewBody: "Include sender and message text in desktop notifications.",
    notifyUnsupported: "This browser does not support desktop notifications.",
    notifyDenied: "Notifications are blocked in your browser site settings.",
    newMessage: "New message",
    settingsMessageDisplay: "Message Display",
    settingsMergeSystem: "Merge consecutive system notices",
    settingsMergeSystemBody: "Combine back-to-back system notices (such as people joining, leaving, or renaming a group) to reduce clutter.",
    settingsMergeTapbacks: "Attach tapbacks to bubbles",
    settingsMergeTapbacksBody: "When off, reactions are shown as separate rows.",
    settingsEffectHints: "Show message effect hints",
    settingsEffectHintsBody: "Show labels like “Sent with Slam” below bubbles with effects.",
    sysMergedMore: "{label} (+{n})",
    reactionRowText: "{sender} reacted {emoji}",
    settingsHiddenChats: "Hidden Conversations",
    hiddenChatsCount: "{n} hidden",
    noHiddenChats: "No hidden conversations",
    restore: "Restore",
    restoreAll: "Restore all",
    restoredChatToast: "Conversation restored",
    restoredChatsToast: "Restored {n} conversations",
    restoreFailedToast: "Failed to restore conversation",
    prevPage: "Previous",
    nextPage: "Next",
    pageIndicator: "Page {page} of {total}",
    settingsAbout: "About",
    viewOnGitHub: "GitHub",
    logoutConfirmTitle: "Sign out of micaGO?",
    logoutConfirmBody: "You will need to enter the Web UI password again to reconnect this browser.",
    cancel: "Cancel",
    effects: {
      "com.apple.MobileSMS.expressivesend.impact": "Sent with Slam",
      "com.apple.MobileSMS.expressivesend.loud": "Sent with Loud",
      "com.apple.MobileSMS.expressivesend.gentle": "Sent with Gentle",
      "com.apple.MobileSMS.expressivesend.invisibleink": "Sent with Invisible Ink",
      "com.apple.messages.effect.CKEchoEffect": "Sent with Echo",
      "com.apple.messages.effect.CKSpotlightEffect": "Sent with Spotlight",
      "com.apple.messages.effect.CKHappyBirthdayEffect": "Sent with Balloons",
      "com.apple.messages.effect.CKConfettiEffect": "Sent with Confetti",
      "com.apple.messages.effect.CKHeartEffect": "Sent with Love",
      "com.apple.messages.effect.CKLasersEffect": "Sent with Lasers",
      "com.apple.messages.effect.CKFireworksEffect": "Sent with Fireworks",
      "com.apple.messages.effect.CKSparklesEffect": "Sent with Celebration",
    },
  },
  "zh-Hans": {
    langBadge: "简",
    switchLang: "切换语言（EN / 简 / 繁）",
    themeLight: "切换浅色模式",
    themeDark: "切换深色模式",
    connecting: "正在连接…",
    accessPassword: "访问密码",
    unlock: "解锁",
    errWrongPassword: "密码错误，请重试",
    errTooManyAttempts: "错误次数过多，请稍后再试",
    errLoginFailed: "登录失败",
    errServerUnreachable: "无法连接到服务器",
    collapseSidebar: "收起边栏",
    showSidebar: "显示边栏",
    logout: "退出登录",
    searchContacts: "搜索联系人",
    clearSearch: "清除搜索",
    filterAll: "全部",
    filterUnread: "未读",
    loadingChats: "正在加载会话…",
    noMatchingContacts: "没有匹配的联系人",
    noUnreadChats: "暂无未读会话",
    noChats: "暂无会话",
    youPrefix: "你: ",
    you: "你",
    selectConversation: "选择一个会话",
    scrollToBottom: "回到底部",
    dropToAttach: "松开即可添加到发送栏",
    membersCount: "{n} 位成员",
    switchRoute: "切换发送地址",
    backToChats: "返回会话列表",
    searchChat: "搜索聊天记录",
    mediaFilesLinks: "媒体、文件与链接",
    inChatSearchPlaceholder: "搜索本会话消息或文件名…",
    closeSearch: "关闭搜索",
    searching: "搜索中…",
    noSearchMatches: "没有找到匹配的消息",
    msgPlaceholder: "[消息]",
    locateFailed: "未能定位到该消息",
    locateError: "定位消息失败",
    locateNotVisible: "未在当前视图中找到该消息",
    loading: "加载中…",
    noContent: "暂无内容",
    noMedia: "暂无图片或视频",
    videoBadge: "视频",
    attachment: "附件",
    locate: "定位",
    noFiles: "暂无文件",
    noLinks: "暂无链接",
    loadMore: "加载更多",
    tabMedia: "媒体",
    tabFiles: "文件",
    tabLinks: "链接",
    close: "关闭",
    loadMediaError: "加载媒体资料失败",
    loadingMessages: "正在加载消息…",
    loadingOlder: "正在加载更早历史…",
    loadOlder: "加载更早消息",
    noMessages: "暂无消息",
    retracted: "消息已撤回",
    attSticker: "[贴纸]",
    attVoice: "[语音消息]",
    attPhoto: "[图片]",
    attVideo: "[视频]",
    attFilePrefix: "[文件]",
    attBracket: "[附件]",
    attSingleDraft: "[附件] {name}",
    attMultiDraft: "[{n} 个附件]",
    clickToDownload: "点击下载",
    statusFailed: "发送失败",
    statusUnconfirmed: "等待确认…",
    statusSending: "发送中…",
    statusEdited: "已编辑",
    statusRead: "已读",
    statusDelivered: "已送达",
    copyText: "复制文本",
    copied: "已复制",
    copyFailed: "复制失败",
    remove: "移除",
    readonlyRoute: "此路线当前仅可查看（未在 Mac 端启用 SMS 发送）",
    removeAttachment: "移除附件",
    addAttachment: "添加附件",
    send: "发送",
    sms: "短信",
    message: "消息",
    downloadOriginal: "下载原图",
    prevImage: "上一张",
    nextImage: "下一张",
    maxFilesToast: "单次最多附加 12 个文件",
    loadChatsError: "加载会话失败",
    loadChatsNetworkError: "加载会话失败，请检查网络连接",
    loadHistoryError: "加载历史消息失败",
    sendAttError: "附件发送失败",
    sendAttNetworkError: "附件发送失败，请检查网络连接",
    sendMsgError: "消息发送失败",
    sendMsgNetworkError: "发送失败，请检查网络连接",
    sysGroupRenamedTo: "群名称已更改为「{title}」",
    sysMemberLeft: "有成员退出了群聊",
    sysMemberJoined: "有成员加入了群聊",
    sysGroupRenamed: "群名称已更改",
    sysGroupPhotoChanged: "群头像已更改",
    sysGroupUpdated: "群组信息已更新",
    yesterday: "昨天",
    todayAt: "今天 {time}",
    yesterdayAt: "昨天 {time}",
    listSep: "、",
    settings: "设置",
    settingsTitle: "设置",
    settingsAppearance: "外观与语言",
    settingsTheme: "主题",
    themeSystem: "跟随系统",
    themeLightShort: "浅色",
    themeDarkShort: "深色",
    settingsLanguage: "语言",
    langAuto: "跟随浏览器",
    settingsMessaging: "输入与发送",
    settingsSendKey: "发送快捷键",
    sendKeyEnter: "Enter",
    sendKeyModEnter: "{mod} + Enter",
    sendKeyHintEnter: "按 Enter 发送，Shift + Enter 换行。",
    sendKeyHintMod: "按 {mod} + Enter 发送，Enter 换行。",
    settingsNotifications: "通知",
    settingsBrowserNotify: "浏览器桌面通知",
    settingsBrowserNotifyBody: "网页处于后台或未聚焦时，收到新消息弹出桌面提醒。",
    settingsNotifyPreview: "显示消息预览",
    settingsNotifyPreviewBody: "在通知中显示消息正文；关闭后仅提示有新消息。",
    notifyUnsupported: "当前浏览器不支持桌面通知。",
    notifyDenied: "浏览器已拦截本站点的通知权限，请在浏览器站点设置中允许。",
    newMessage: "收到一条新消息",
    settingsMessageDisplay: "消息显示",
    settingsMergeSystem: "合并连续系统通知",
    settingsMergeSystemBody: "将群成员进出、改群名等连续出现的系统通知合并显示，避免刷屏。",
    settingsMergeTapbacks: "将回应合并到原消息气泡",
    settingsMergeTapbacksBody: "关闭后，爱心和点赞回应会作为独立消息行显示。",
    settingsEffectHints: "显示消息特效提示",
    settingsEffectHintsBody: "在带有特效的气泡下方显示如「以震撼效果发送」提示。",
    sysMergedMore: "{label}（另有 {n} 条）",
    reactionRowText: "{sender} 回应了 {emoji}",
    settingsHiddenChats: "隐藏的会话",
    hiddenChatsCount: "已隐藏 {n} 个会话",
    noHiddenChats: "暂无隐藏的会话",
    restore: "恢复",
    restoreAll: "全部恢复",
    restoredChatToast: "已恢复会话",
    restoredChatsToast: "已恢复 {n} 个会话",
    restoreFailedToast: "恢复会话失败",
    prevPage: "上一页",
    nextPage: "下一页",
    pageIndicator: "第 {page} / {total} 页",
    settingsAbout: "关于",
    viewOnGitHub: "GitHub",
    logoutConfirmTitle: "退出当前网页会话？",
    logoutConfirmBody: "退出后，下次在此浏览器访问需要重新输入访问密码。",
    cancel: "取消",
    effects: {
      "com.apple.MobileSMS.expressivesend.impact": "以震撼效果发送",
      "com.apple.MobileSMS.expressivesend.loud": "以放大效果发送",
      "com.apple.MobileSMS.expressivesend.gentle": "以轻柔效果发送",
      "com.apple.MobileSMS.expressivesend.invisibleink": "以隐形墨水效果发送",
      "com.apple.messages.effect.CKEchoEffect": "以回声效果发送",
      "com.apple.messages.effect.CKSpotlightEffect": "以聚光灯效果发送",
      "com.apple.messages.effect.CKHappyBirthdayEffect": "以气球效果发送",
      "com.apple.messages.effect.CKConfettiEffect": "以五彩纸屑效果发送",
      "com.apple.messages.effect.CKHeartEffect": "以爱心效果发送",
      "com.apple.messages.effect.CKLasersEffect": "以镭射效果发送",
      "com.apple.messages.effect.CKFireworksEffect": "以烟花效果发送",
      "com.apple.messages.effect.CKSparklesEffect": "以欢庆效果发送",
    },
  },
  "zh-Hant": {
    langBadge: "繁",
    switchLang: "切換語言（EN / 简 / 繁）",
    themeLight: "切換淺色模式",
    themeDark: "切換深色模式",
    connecting: "正在連線…",
    accessPassword: "存取密碼",
    unlock: "解鎖",
    errWrongPassword: "密碼錯誤，請重試",
    errTooManyAttempts: "錯誤次數過多，請稍後再試",
    errLoginFailed: "登入失敗",
    errServerUnreachable: "無法連線到伺服器",
    collapseSidebar: "收合側欄",
    showSidebar: "顯示側欄",
    logout: "登出",
    searchContacts: "搜尋聯絡人",
    clearSearch: "清除搜尋",
    filterAll: "全部",
    filterUnread: "未讀",
    loadingChats: "正在載入對話…",
    noMatchingContacts: "沒有相符的聯絡人",
    noUnreadChats: "尚無未讀對話",
    noChats: "尚無對話",
    youPrefix: "你: ",
    you: "你",
    selectConversation: "選擇一個對話",
    scrollToBottom: "捲動到底部",
    dropToAttach: "放開即可加入附件",
    membersCount: "{n} 位成員",
    switchRoute: "切換傳送地址",
    backToChats: "返回對話列表",
    searchChat: "搜尋聊天記錄",
    mediaFilesLinks: "媒體、檔案與連結",
    inChatSearchPlaceholder: "搜尋本對話訊息或檔名…",
    closeSearch: "關閉搜尋",
    searching: "搜尋中…",
    noSearchMatches: "找不到相符的訊息",
    msgPlaceholder: "[訊息]",
    locateFailed: "無法定位該訊息",
    locateError: "定位訊息失敗",
    locateNotVisible: "在目前檢視中找不到該訊息",
    loading: "載入中…",
    noContent: "尚無內容",
    noMedia: "尚無圖片或影片",
    videoBadge: "影片",
    attachment: "附件",
    locate: "定位",
    noFiles: "尚無檔案",
    noLinks: "尚無連結",
    loadMore: "載入更多",
    tabMedia: "媒體",
    tabFiles: "檔案",
    tabLinks: "連結",
    close: "關閉",
    loadMediaError: "載入媒體資料失敗",
    loadingMessages: "正在載入訊息…",
    loadingOlder: "正在載入更早記錄…",
    loadOlder: "載入更早訊息",
    noMessages: "尚無訊息",
    retracted: "訊息已收回",
    attSticker: "[貼圖]",
    attVoice: "[語音訊息]",
    attPhoto: "[圖片]",
    attVideo: "[影片]",
    attFilePrefix: "[檔案]",
    attBracket: "[附件]",
    attSingleDraft: "[附件] {name}",
    attMultiDraft: "[{n} 個附件]",
    clickToDownload: "點擊下載",
    statusFailed: "傳送失敗",
    statusUnconfirmed: "等待確認…",
    statusSending: "傳送中…",
    statusEdited: "已編輯",
    statusRead: "已讀",
    statusDelivered: "已送達",
    copyText: "複製文字",
    copied: "已複製",
    copyFailed: "複製失敗",
    remove: "移除",
    readonlyRoute: "此路線目前僅供檢視（未在 Mac 端啟用簡訊傳送）",
    removeAttachment: "移除附件",
    addAttachment: "加入附件",
    send: "傳送",
    sms: "簡訊",
    message: "訊息",
    downloadOriginal: "下載原圖",
    prevImage: "上一張",
    nextImage: "下一張",
    maxFilesToast: "單次最多附加 12 個檔案",
    loadChatsError: "載入對話失敗",
    loadChatsNetworkError: "載入對話失敗，請檢查網路連線",
    loadHistoryError: "載入歷史訊息失敗",
    sendAttError: "附件傳送失敗",
    sendAttNetworkError: "附件傳送失敗，請檢查網路連線",
    sendMsgError: "訊息傳送失敗",
    sendMsgNetworkError: "傳送失敗，請檢查網路連線",
    sysGroupRenamedTo: "群組名稱已更改為「{title}」",
    sysMemberLeft: "有成員離開了群組",
    sysMemberJoined: "有成員加入了群組",
    sysGroupRenamed: "群組名稱已更改",
    sysGroupPhotoChanged: "群組頭像已更改",
    sysGroupUpdated: "群組資訊已更新",
    yesterday: "昨天",
    todayAt: "今天 {time}",
    yesterdayAt: "昨天 {time}",
    listSep: "、",
    settings: "設定",
    settingsTitle: "設定",
    settingsAppearance: "外觀與語言",
    settingsTheme: "主題",
    themeSystem: "跟隨系統",
    themeLightShort: "淺色",
    themeDarkShort: "深色",
    settingsLanguage: "語言",
    langAuto: "跟隨瀏覽器",
    settingsMessaging: "輸入與傳送",
    settingsSendKey: "傳送快捷鍵",
    sendKeyEnter: "Enter",
    sendKeyModEnter: "{mod} + Enter",
    sendKeyHintEnter: "按 Enter 傳送，Shift + Enter 換行。",
    sendKeyHintMod: "按 {mod} + Enter 傳送，Enter 換行。",
    settingsNotifications: "通知",
    settingsBrowserNotify: "瀏覽器桌面通知",
    settingsBrowserNotifyBody: "網頁位於背景或未聚焦時，收到新訊息彈出桌面提醒。",
    settingsNotifyPreview: "顯示訊息預覽",
    settingsNotifyPreviewBody: "在通知中顯示訊息內容；關閉後僅提示有新訊息。",
    notifyUnsupported: "目前瀏覽器不支援桌面通知。",
    notifyDenied: "瀏覽器已封鎖此網站的通知權限，請在瀏覽器網站設定中允許。",
    newMessage: "收到一則新訊息",
    settingsMessageDisplay: "訊息顯示",
    settingsMergeSystem: "合併連續系統通知",
    settingsMergeSystemBody: "將群組成員進出、更改群組名稱等連續出現的系統通知合併顯示，避免洗版。",
    settingsMergeTapbacks: "將回應合併到原訊息氣泡",
    settingsMergeTapbacksBody: "關閉後，愛心與按讚回應會以獨立訊息列顯示。",
    settingsEffectHints: "顯示訊息特效提示",
    settingsEffectHintsBody: "在套用特效的氣泡下方顯示如「以震撼效果傳送」提示。",
    sysMergedMore: "{label}（另有 {n} 則）",
    reactionRowText: "{sender} 回應了 {emoji}",
    settingsHiddenChats: "隱藏的對話",
    hiddenChatsCount: "已隱藏 {n} 個對話",
    noHiddenChats: "沒有隱藏的對話",
    restore: "還原",
    restoreAll: "全部還原",
    restoredChatToast: "已還原對話",
    restoredChatsToast: "已還原 {n} 個對話",
    restoreFailedToast: "還原對話失敗",
    prevPage: "上一頁",
    nextPage: "下一頁",
    pageIndicator: "第 {page} / {total} 頁",
    settingsAbout: "關於",
    viewOnGitHub: "GitHub",
    logoutConfirmTitle: "登出目前的網頁工作階段？",
    logoutConfirmBody: "登出後，下次在此瀏覽器存取需要重新輸入存取密碼。",
    cancel: "取消",
    effects: {
      "com.apple.MobileSMS.expressivesend.impact": "以震撼效果傳送",
      "com.apple.MobileSMS.expressivesend.loud": "以放大效果傳送",
      "com.apple.MobileSMS.expressivesend.gentle": "以輕柔效果傳送",
      "com.apple.MobileSMS.expressivesend.invisibleink": "以隱形墨水效果傳送",
      "com.apple.messages.effect.CKEchoEffect": "以回聲效果傳送",
      "com.apple.messages.effect.CKSpotlightEffect": "以聚光燈效果傳送",
      "com.apple.messages.effect.CKHappyBirthdayEffect": "以氣球效果傳送",
      "com.apple.messages.effect.CKConfettiEffect": "以彩紙效果傳送",
      "com.apple.messages.effect.CKHeartEffect": "以愛心效果傳送",
      "com.apple.messages.effect.CKLasersEffect": "以雷射效果傳送",
      "com.apple.messages.effect.CKFireworksEffect": "以煙火效果傳送",
      "com.apple.messages.effect.CKSparklesEffect": "以歡慶效果傳送",
    },
  },
};

let currentLang = "en";
let langMode = "auto"; // "auto" | "en" | "zh-Hans" | "zh-Hant"

function detectBrowserLang() {
  const preferred =
    (Array.isArray(navigator.languages) && navigator.languages[0]) || navigator.language || "en";
  return normalizeLang(preferred);
}

function normalizeLang(raw) {
  const s = String(raw || "").trim().toLowerCase().replaceAll("_", "-");
  if (!s) return "en";
  if (s.startsWith("zh")) {
    if (s.includes("hant") || s.includes("-tw") || s.includes("-hk") || s.includes("-mo")) {
      return "zh-Hant";
    }
    return "zh-Hans";
  }
  return "en";
}

function initLang() {
  try {
    const saved = localStorage.getItem(LANG_STORAGE_KEY);
    if (saved && SUPPORTED_LANGS.includes(saved)) {
      langMode = saved;
      currentLang = saved;
      document.documentElement.lang = currentLang;
      return;
    }
  } catch {
    // ignore storage errors
  }
  langMode = "auto";
  currentLang = detectBrowserLang();
  document.documentElement.lang = currentLang;
}

function setLangMode(mode) {
  if (mode === "auto") {
    langMode = "auto";
    currentLang = detectBrowserLang();
    try {
      localStorage.removeItem(LANG_STORAGE_KEY);
    } catch {
      // ignore
    }
  } else if (SUPPORTED_LANGS.includes(mode)) {
    langMode = mode;
    currentLang = mode;
    try {
      localStorage.setItem(LANG_STORAGE_KEY, mode);
    } catch {
      // ignore
    }
  }
  document.documentElement.lang = currentLang;
  renderAll();
}

function t(key, vars = null) {
  const table = I18N[currentLang] || I18N.en;
  let value = table[key] ?? I18N.en[key] ?? key;
  if (vars && typeof value === "string") {
    for (const [k, v] of Object.entries(vars)) {
      value = value.replaceAll(`{${k}}`, String(v));
    }
  }
  return value;
}

function effectLabelFor(styleId) {
  if (!styleId) return "";
  const table = I18N[currentLang]?.effects || I18N.en.effects;
  return table[styleId] || I18N.en.effects[styleId] || "";
}

function cycleLang() {
  const idx = SUPPORTED_LANGS.indexOf(currentLang);
  setLangMode(SUPPORTED_LANGS[(idx + 1) % SUPPORTED_LANGS.length]);
}

function updateLangButtons() {
  const badge = t("langBadge");
  const label = t("switchLang");
  document.querySelectorAll("[data-lang-toggle]").forEach((btn) => {
    btn.textContent = badge;
    btn.title = label;
    btn.setAttribute("aria-label", label);
  });
}

initLang();

const AVATAR_GRADIENTS = [
  "linear-gradient(180deg, #5ac8fa 0%, #007aff 100%)",
  "linear-gradient(180deg, #63e6be 0%, #20c997 100%)",
  "linear-gradient(180deg, #a78bfa 0%, #7c3aed 100%)",
  "linear-gradient(180deg, #ff8fab 0%, #ff4d6d 100%)",
  "linear-gradient(180deg, #ffb703 0%, #fb8500 100%)",
  "linear-gradient(180deg, #64d2ff 0%, #32ade6 100%)",
  "linear-gradient(180deg, #818cf8 0%, #4f46e5 100%)",
  "linear-gradient(180deg, #4ade80 0%, #16a34a 100%)",
];

const ICONS = {
  emblem: `<svg width="32" height="32" viewBox="0 0 64 64" fill="currentColor"><path d="M32 14c-11.6 0-21 7.8-21 17.5 0 5.1 2.7 9.6 6.9 12.8-.5 3.1-1.9 5.9-3.4 7.4-.4.4-.1 1 .4.9 4.2-.6 8.2-2.3 10.5-4 2.1.6 4.3.9 6.6.9 11.6 0 21-7.8 21-17.5S43.6 14 32 14z"/></svg>`,
  emblemSm: `<svg width="14" height="14" viewBox="0 0 64 64" fill="currentColor"><path d="M32 14c-11.6 0-21 7.8-21 17.5 0 5.1 2.7 9.6 6.9 12.8-.5 3.1-1.9 5.9-3.4 7.4-.4.4-.1 1 .4.9 4.2-.6 8.2-2.3 10.5-4 2.1.6 4.3.9 6.6.9 11.6 0 21-7.8 21-17.5S43.6 14 32 14z"/></svg>`,
  panelClose: `<svg width="17" height="17" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><rect width="18" height="18" x="3" y="3" rx="3"/><path d="M9 3v18"/></svg>`,
  back: `<svg width="19" height="19" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.1" stroke-linecap="round" stroke-linejoin="round"><path d="m15 18-6-6 6-6"/></svg>`,
  chevronLeft: `<svg width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"><path d="m15 18-6-6 6-6"/></svg>`,
  chevronRight: `<svg width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"><path d="m9 18 6-6-6-6"/></svg>`,
  logout: `<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round"><path d="M9 21H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h4"/><polyline points="16 17 21 12 16 7"/><line x1="21" x2="9" y1="12" y2="12"/></svg>`,
  search: `<svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.1" stroke-linecap="round" stroke-linejoin="round"><circle cx="11" cy="11" r="8"/><path d="m21 21-4.3-4.3"/></svg>`,
  media: `<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round"><rect width="18" height="18" x="3" y="3" rx="2"/><circle cx="9" cy="9" r="2"/><path d="m21 15-3.086-3.086a2 2 0 0 0-2.828 0L6 21"/></svg>`,
  copy: `<svg width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><rect width="14" height="14" x="8" y="8" rx="2"/><path d="M4 16c-1.1 0-2-.9-2-2V4c0-1.1.9-2 2-2h10c1.1 0 2 .9 2 2"/></svg>`,
  plus: `<svg width="17" height="17" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round"><path d="M12 5v14"/><path d="M5 12h14"/></svg>`,
  send: `<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.5" stroke-linecap="round" stroke-linejoin="round"><path d="m5 12 7-7 7 7"/><path d="M12 19V5"/></svg>`,
  arrowRight: `<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round" stroke-linejoin="round"><path d="M5 12h14"/><path d="m12 5 7 7-7 7"/></svg>`,
  arrowDown: `<svg width="17" height="17" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"><path d="M12 5v14"/><path d="m19 12-7 7-7-7"/></svg>`,
  chat: `<svg width="32" height="32" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M21 15a2 2 0 0 1-2 2H7l-4 4V5a2 2 0 0 1 2-2h14a2 2 0 0 1 2 2z"/></svg>`,
  users: `<svg width="19" height="19" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M16 21v-2a4 4 0 0 0-4-4H6a4 4 0 0 0-4 4v2"/><circle cx="9" cy="7" r="4"/><path d="M22 21v-2a4 4 0 0 0-3-3.87"/><path d="M16 3.13a4 4 0 0 1 0 7.75"/></svg>`,
  x: `<svg width="12" height="12" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.4" stroke-linecap="round"><path d="M18 6 6 18"/><path d="m6 6 12 12"/></svg>`,
  closeLg: `<svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round"><path d="M18 6 6 18"/><path d="m6 6 12 12"/></svg>`,
  download: `<svg width="17" height="17" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4"/><polyline points="7 10 12 15 17 10"/><line x1="12" x2="12" y1="15" y2="3"/></svg>`,
  upload: `<svg width="34" height="34" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M21 15v4a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2v-4"/><polyline points="17 8 12 3 7 8"/><line x1="12" x2="12" y1="3" y2="15"/></svg>`,
  link: `<svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M10 13a5 5 0 0 0 7.54.54l3-3a5 5 0 0 0-7.07-7.07l-1.72 1.71"/><path d="M14 11a5 5 0 0 0-7.54-.54l-3 3a5 5 0 0 0 7.07 7.07l1.71-1.71"/></svg>`,
  moon: `<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round"><path d="M12 3a6 6 0 0 0 9 9 9 9 0 1 1-9-9Z"/></svg>`,
  sun: `<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round"><circle cx="12" cy="12" r="4"/><path d="M12 2v2"/><path d="M12 20v2"/><path d="m4.93 4.93 1.41 1.41"/><path d="m17.66 17.66 1.41 1.41"/><path d="M2 12h2"/><path d="M20 12h2"/><path d="m6.34 17.66-1.41 1.41"/><path d="m19.07 4.93-1.41 1.41"/></svg>`,
  settings: `<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round" stroke-linejoin="round"><circle cx="12" cy="12" r="3"/><path d="M19.4 15a1.65 1.65 0 0 0 .33 1.82l.06.06a2 2 0 1 1-2.83 2.83l-.06-.06a1.65 1.65 0 0 0-1.82-.33 1.65 1.65 0 0 0-1 1.51V21a2 2 0 1 1-4 0v-.09A1.65 1.65 0 0 0 9 19.4a1.65 1.65 0 0 0-1.82.33l-.06.06a2 2 0 1 1-2.83-2.83l.06-.06a1.65 1.65 0 0 0 .33-1.82 1.65 1.65 0 0 0-1.51-1H3a2 2 0 1 1 0-4h.09A1.65 1.65 0 0 0 4.6 9a1.65 1.65 0 0 0-.33-1.82l-.06-.06a2 2 0 1 1 2.83-2.83l.06.06a1.65 1.65 0 0 0 1.82.33H9a1.65 1.65 0 0 0 1-1.51V3a2 2 0 1 1 4 0v.09a1.65 1.65 0 0 0 1 1.51 1.65 1.65 0 0 0 1.82-.33l.06-.06a2 2 0 1 1 2.83 2.83l-.06.06a1.65 1.65 0 0 0-.33 1.82V9c.26.6.85 1 1.51 1H21a2 2 0 1 1 0 4h-.09a1.65 1.65 0 0 0-1.51 1Z"/></svg>`,
  external: `<svg width="13" height="13" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round"><path d="M15 3h6v6"/><path d="M10 14 21 3"/><path d="M18 13v6a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V8a2 2 0 0 1 2-2h6"/></svg>`,
};

const THEME_STORAGE_KEY = "micago_web_theme";
const PREFS_STORAGE_KEY = "micago_web_prefs";
const SCROLL_ANCHORS_STORAGE_KEY = "micago_web_scroll_anchors";
const MAX_SCROLL_ANCHORS = 100;
const DEFAULT_RECENT_MESSAGES_PER_CHAT = 200;
const IS_APPLE_PLATFORM = /Mac|iPhone|iPad|iPod/i.test(navigator.platform || navigator.userAgent || "");
const MOD_KEY_LABEL = IS_APPLE_PLATFORM ? "⌘" : "Ctrl";

let themeMode = "system"; // "system" | "light" | "dark"

const prefs = {
  sendKey: "enter", // "enter" | "mod-enter"
  notifications: false,
  notificationPreview: true,
  mergeConsecutiveSystem: true,
  mergeTapbacks: true,
  showEffectHints: true,
};

function loadPrefs() {
  try {
    const raw = localStorage.getItem(PREFS_STORAGE_KEY);
    if (!raw) return;
    const parsed = JSON.parse(raw);
    if (parsed && typeof parsed === "object") {
      if (parsed.sendKey === "enter" || parsed.sendKey === "mod-enter") prefs.sendKey = parsed.sendKey;
      if (typeof parsed.notifications === "boolean") prefs.notifications = parsed.notifications;
      if (typeof parsed.notificationPreview === "boolean") prefs.notificationPreview = parsed.notificationPreview;
      if (typeof parsed.mergeConsecutiveSystem === "boolean") prefs.mergeConsecutiveSystem = parsed.mergeConsecutiveSystem;
      if (typeof parsed.mergeTapbacks === "boolean") prefs.mergeTapbacks = parsed.mergeTapbacks;
      if (typeof parsed.showEffectHints === "boolean") prefs.showEffectHints = parsed.showEffectHints;
    }
  } catch {
    // ignore storage errors
  }
}

function savePrefs() {
  try {
    localStorage.setItem(PREFS_STORAGE_KEY, JSON.stringify(prefs));
  } catch {
    // ignore
  }
}

loadPrefs();

function isDarkModeActive() {
  if (themeMode === "dark") return true;
  if (themeMode === "light") return false;
  return window.matchMedia("(prefers-color-scheme: dark)").matches;
}

function applyThemeMode(mode) {
  themeMode = mode === "dark" || mode === "light" ? mode : "system";
  if (themeMode === "system") {
    delete document.documentElement.dataset.theme;
  } else {
    document.documentElement.dataset.theme = themeMode;
  }
  try {
    if (themeMode === "system") localStorage.removeItem(THEME_STORAGE_KEY);
    else localStorage.setItem(THEME_STORAGE_KEY, themeMode);
  } catch {
    // ignore storage errors
  }
  updateThemeButtons();
}

function initTheme() {
  try {
    const saved = localStorage.getItem(THEME_STORAGE_KEY);
    if (saved === "dark" || saved === "light") {
      themeMode = saved;
      document.documentElement.dataset.theme = saved;
      return;
    }
  } catch {
    // ignore storage errors
  }
  themeMode = "system";
  delete document.documentElement.dataset.theme;
}

function toggleTheme() {
  applyThemeMode(isDarkModeActive() ? "light" : "dark");
}

function updateThemeButtons() {
  const dark = isDarkModeActive();
  document.querySelectorAll("[data-theme-toggle]").forEach((btn) => {
    btn.innerHTML = dark ? ICONS.sun : ICONS.moon;
    const label = dark ? t("themeLight") : t("themeDark");
    btn.title = label;
    btn.setAttribute("aria-label", label);
  });
}

initTheme();
try {
  window.matchMedia("(prefers-color-scheme: dark)").addEventListener("change", () => {
    if (themeMode === "system") updateThemeButtons();
  });
} catch {
  // ignore
}

const state = {
  authChecked: false,
  authenticated: false,
  serverVersion: "",
  serverBuild: 0,
  serverCodename: "",
  recentMessagesPerChat: DEFAULT_RECENT_MESSAGES_PER_CHAT,
  loginError: "",
  loginShake: false,
  loginBusy: false,
  live: false,
  sidebarOpen: true,
  search: "",
  chatFilter: "all", // "all" | "unread"
  chatsLoading: false,
  chats: [],
  contactNames: new Map(), // raw or normalized handle -> display name
  contactAvatars: new Map(), // raw or normalized handle -> avatar SHA-256 hash
  contactIds: new Map(), // normalized handle or last10 -> stable contact id (for 1:1 merging)
  hiddenChats: new Set(),
  hiddenChatsPage: 1,
  chatPrefServerId: "",
  chatPrefRevisions: new Map(), // chatGuid -> revision
  restoringHidden: false,
  settingsOpen: false,
  logoutConfirmOpen: false,
  readServerId: "",
  readPositions: new Map(),
  selectedConvKey: null,
  activeRouteByConv: new Map(), // convKey -> chosen send route guid
  messagesByConv: new Map(), // convKey -> MessageJSON[]
  cursors: new Map(), // convKey -> { nextCursor, hasMore, loading }
  highlightedGuid: null,
  draftText: "",
  draftFiles: [], // [{ id, file, previewUrl }]
  dragDepth: 0,
  sending: false,
  showScrollBottom: false,
  unreadBelow: 0,
  restoringScroll: false,
  // In-chat search
  chatSearchOpen: false,
  chatSearchQuery: "",
  chatSearchLoading: false,
  chatSearchResults: [],
  // Media/Files/Links drawer
  drawerOpen: false,
  drawerKind: "media", // "media" | "files" | "links"
  drawerLoading: false,
  drawerItems: [],
  drawerNextCursor: "",
  drawerHasMore: false,
  // Lightbox gallery
  lightbox: null, // { items: [{ url, downloadUrl, name }], index: number }
  toasts: [],
};

let ws = null;
let wsRetryDelay = 1000;
let wsReconnectTimer = null;
let highlightTimer = null;
let searchDebounceTimer = null;
let scrollSaveTimer = null;
let toastSeq = 0;
let draftSeq = 0;

// ==================== READING POSITION MEMORY ====================
let scrollAnchorsCache = null;

function loadScrollAnchors() {
  if (scrollAnchorsCache) return scrollAnchorsCache;
  scrollAnchorsCache = new Map();
  try {
    const raw = localStorage.getItem(SCROLL_ANCHORS_STORAGE_KEY);
    if (!raw) return scrollAnchorsCache;
    const parsed = JSON.parse(raw);
    if (parsed && typeof parsed === "object") {
      for (const [key, val] of Object.entries(parsed)) {
        if (val && typeof val.guid === "string" && val.guid) {
          scrollAnchorsCache.set(key, {
            guid: val.guid,
            offset: Number.isFinite(Number(val.offset)) ? Number(val.offset) : 0,
            updatedAt: Number(val.updatedAt) || 0,
          });
        }
      }
    }
  } catch {
    // ignore storage errors
  }
  return scrollAnchorsCache;
}

function persistScrollAnchors() {
  const map = loadScrollAnchors();
  if (map.size > MAX_SCROLL_ANCHORS) {
    const entries = Array.from(map.entries()).sort((a, b) => (a[1].updatedAt || 0) - (b[1].updatedAt || 0));
    for (let i = 0; i < entries.length - MAX_SCROLL_ANCHORS; i++) {
      map.delete(entries[i][0]);
    }
  }
  try {
    localStorage.setItem(SCROLL_ANCHORS_STORAGE_KEY, JSON.stringify(Object.fromEntries(map)));
  } catch {
    // ignore storage errors
  }
}

function getSavedScrollAnchor(convKey) {
  if (!convKey) return null;
  return loadScrollAnchors().get(convKey) || null;
}

function setSavedScrollAnchor(convKey, anchor) {
  if (!convKey) return;
  const map = loadScrollAnchors();
  if (!anchor || !anchor.guid) {
    if (!map.has(convKey)) return;
    map.delete(convKey);
  } else {
    map.set(convKey, {
      guid: anchor.guid,
      offset: Math.max(-200, Math.min(200, Number(anchor.offset) || 0)),
      updatedAt: Date.now(),
    });
  }
  persistScrollAnchors();
}

function getAutoHistoryLimit() {
  const n = Number(state.recentMessagesPerChat);
  return Number.isFinite(n) && n >= 50 ? Math.floor(n) : DEFAULT_RECENT_MESSAGES_PER_CHAT;
}

function hasReachedAutoHistoryLimit(convKey) {
  return (state.messagesByConv.get(convKey) || []).length >= getAutoHistoryLimit();
}

function captureViewportAnchor(container) {
  if (!container) return null;
  const cRect = container.getBoundingClientRect();
  const rows = container.querySelectorAll("[data-guid]");
  for (const row of rows) {
    const r = row.getBoundingClientRect();
    if (r.bottom > cRect.top + 4 && r.top < cRect.bottom - 4) {
      return { guid: row.dataset.guid || "", topDelta: r.top - cRect.top };
    }
  }
  return null;
}

function restoreViewportAnchor(container, anchor) {
  if (!container || !anchor?.guid) return false;
  const el = container.querySelector(`[data-guid="${CSS.escape(anchor.guid)}"]`);
  if (!el) return false;
  const cRect = container.getBoundingClientRect();
  const r = el.getBoundingClientRect();
  container.scrollTop += r.top - cRect.top - anchor.topDelta;
  return true;
}

function saveCurrentScrollAnchor(convKey = state.selectedConvKey) {
  if (!convKey || state.restoringScroll) return;
  const container = document.getElementById("messages-scroll");
  if (!container) return;
  const distFromBottom = container.scrollHeight - container.scrollTop - container.clientHeight;
  if (distFromBottom < 80) {
    setSavedScrollAnchor(convKey, null);
    return;
  }
  const cRect = container.getBoundingClientRect();
  const rows = container.querySelectorAll("[data-guid]");
  let best = null;
  let bestBottom = -Infinity;
  for (const row of rows) {
    const r = row.getBoundingClientRect();
    if (r.bottom <= cRect.top || r.top >= cRect.bottom) continue;
    if (r.bottom > bestBottom) {
      bestBottom = r.bottom;
      best = row;
    }
  }
  if (!best || !best.dataset.guid) return;
  setSavedScrollAnchor(convKey, {
    guid: best.dataset.guid,
    offset: cRect.bottom - bestBottom,
  });
}

window.addEventListener("beforeunload", () => saveCurrentScrollAnchor());
document.addEventListener("visibilitychange", () => {
  if (document.visibilityState === "hidden") saveCurrentScrollAnchor();
});

const root = document.getElementById("app");

function isDesktop() {
  return window.matchMedia("(min-width: 768px)").matches;
}

function addToast(text, kind = "info") {
  const id = ++toastSeq;
  state.toasts.push({ id, text, kind });
  renderToasts();
  setTimeout(() => {
    state.toasts = state.toasts.filter((t) => t.id !== id);
    renderToasts();
  }, 3200);
}

// ==================== HANDLE & CONTACT RESOLUTION ====================
function normalizeHandle(raw) {
  const s = String(raw || "").trim();
  if (!s) return "";
  if (s.includes("@")) return s.toLowerCase();
  let out = "";
  for (let i = 0; i < s.length; i++) {
    const ch = s[i];
    if (ch >= "0" && ch <= "9") out += ch;
    else if (ch === "+" && i === 0) out += ch;
  }
  return out || s.toLowerCase();
}

function digitsOnly(raw) {
  return String(raw || "").replace(/\D+/g, "");
}

function lookupContactMap(map, raw) {
  if (!raw) return "";
  const trimmed = String(raw).trim();
  if (!trimmed) return "";
  if (map.has(trimmed)) return map.get(trimmed);
  const norm = normalizeHandle(trimmed);
  if (norm && map.has(norm)) return map.get(norm);
  if (!norm.includes("@")) {
    const digits = digitsOnly(trimmed);
    if (digits.length >= 10) {
      const key = `last10:${digits.slice(-10)}`;
      if (map.has(key)) return map.get(key);
    }
  }
  return "";
}

function resolveHandle(raw) {
  if (!raw) return "";
  const trimmed = String(raw).trim();
  return lookupContactMap(state.contactNames, trimmed) || trimmed;
}

function resolveAvatarHash(raw) {
  const h = lookupContactMap(state.contactAvatars, raw);
  return h && /^[a-f0-9]{64}$/.test(h) ? h : "";
}

function resolveContactId(raw) {
  return lookupContactMap(state.contactIds, raw);
}

// ==================== MERGED CONVERSATIONS (from Flutter merged_chat.dart) ====================
function routePriorityScore(chat) {
  const svc = (chat.effectiveService || "").toLowerCase();
  const sendable = chat.canSendText || chat.canSendAttachments ? 1 : 0;
  const svcRank = svc === "imessage" ? 3 : svc === "sms" ? 2 : svc === "rcs" ? 1 : 0;
  return svcRank * 10 + sendable;
}

function sortRoutes(routes) {
  return [...routes].sort((a, b) => {
    const diff = routePriorityScore(b) - routePriorityScore(a);
    if (diff !== 0) return diff;
    return (b.latestRenderableAt || 0) - (a.latestRenderableAt || 0);
  });
}

function isRouteUnread(chat) {
  if (!chat) return false;
  const pos = state.readPositions.get(chat.guid);
  if (pos?.markedUnread) return true;
  if (chat.latestRenderableFromMe) return false;
  if (!chat.latestRenderableAt) return false;
  return chat.latestRenderableAt > (pos?.readThrough ?? 0);
}

function getAllConversations() {
  const activeChats = state.chats.filter((c) => !state.hiddenChats.has(c.guid) && !c.hiddenReason);
  const groups = new Map();
  const order = [];

  for (const chat of activeChats) {
    let key;
    if (chat.isGroup) {
      key = `group:${chat.guid}`;
    } else {
      const handle = (chat.chatIdentifier || (chat.participants?.[0] ?? "")).trim();
      const cid = resolveContactId(handle);
      key = cid ? `contact:${cid}` : `chat:${chat.guid}`;
    }
    if (!groups.has(key)) {
      groups.set(key, []);
      order.push(key);
    }
    groups.get(key).push(chat);
  }

  const convs = order.map((key) => {
    const routes = sortRoutes(groups.get(key));
    const primary = routes[0];
    let newest = primary;
    for (const r of routes) {
      if ((r.latestRenderableAt || 0) > (newest.latestRenderableAt || 0)) newest = r;
    }
    return {
      key,
      routes,
      primary,
      newest,
      isGroup: primary.isGroup,
      unread: routes.some(isRouteUnread),
      lastAt: newest.latestRenderableAt || 0,
      lastPreview: newest.latestRenderablePreview || "",
      lastFromMe: Boolean(newest.latestRenderableFromMe),
    };
  });

  convs.sort((a, b) => b.lastAt - a.lastAt);
  return convs;
}

function getSelectedConversation() {
  if (!state.selectedConvKey) return null;
  return getAllConversations().find((c) => c.key === state.selectedConvKey) || null;
}

function getActiveSendRoute(conv) {
  if (!conv) return null;
  const chosenGuid = state.activeRouteByConv.get(conv.key);
  if (chosenGuid) {
    const match = conv.routes.find((r) => r.guid === chosenGuid);
    if (match) return match;
  }
  return conv.primary;
}

function convDisplayName(conv) {
  const chat = conv.primary;
  if (chat.displayName && chat.displayName.trim()) return chat.displayName.trim();
  if (!chat.isGroup) {
    for (const r of conv.routes) {
      const handle = (r.chatIdentifier || r.participants?.[0] || "").trim();
      const name = lookupContactMap(state.contactNames, handle);
      if (name) return name;
    }
    if (chat.chatIdentifier && chat.chatIdentifier.trim()) return chat.chatIdentifier.trim();
  }
  if (Array.isArray(chat.participants) && chat.participants.length > 0) {
    return chat.participants.map(resolveHandle).join(t("listSep"));
  }
  return chat.chatIdentifier || chat.guid;
}

function convAvatarHash(conv) {
  if (conv.isGroup) return "";
  for (const r of conv.routes) {
    const handle = (r.chatIdentifier || r.participants?.[0] || "").trim();
    const h = resolveAvatarHash(handle);
    if (h) return h;
  }
  return "";
}

function routeShortLabel(route) {
  const svc = (route.effectiveService || "").toLowerCase();
  const svcText = svc === "imessage" ? "iMessage" : svc === "sms" ? t("sms") : svc.toUpperCase() || t("message");
  const id = (route.chatIdentifier || "").trim();
  return id ? `${id} · ${svcText}` : svcText;
}

function visibleConversations() {
  const q = state.search.trim().toLowerCase();
  return getAllConversations()
    .filter((conv) => (state.chatFilter === "unread" ? conv.unread : true))
    .filter((conv) => {
      if (!q) return true;
      if (convDisplayName(conv).toLowerCase().includes(q)) return true;
      for (const r of conv.routes) {
        if ((r.chatIdentifier || "").toLowerCase().includes(q)) return true;
        if (
          Array.isArray(r.participants) &&
          r.participants.some((p) => `${p} ${resolveHandle(p)}`.toLowerCase().includes(q))
        ) {
          return true;
        }
      }
      return false;
    });
}

function findConvKeyByChatGuid(chatGuid) {
  const conv = getAllConversations().find((c) => c.routes.some((r) => r.guid === chatGuid));
  return conv ? conv.key : null;
}

function updateDocumentTitle() {
  if (!state.authenticated) {
    document.title = "micaGO";
    return;
  }
  const unread = getAllConversations().filter((c) => c.unread).length;
  document.title = unread > 0 ? `(${unread}) micaGO` : "micaGO";
}

// ==================== DRAFT MULTI-ATTACHMENTS ====================
function addDraftFiles(fileList) {
  const items = Array.from(fileList || []).filter(Boolean);
  if (items.length === 0) return;
  for (const file of items) {
    if (state.draftFiles.length >= 12) {
      addToast(t("maxFilesToast"));
      break;
    }
    const previewUrl = (file.type || "").startsWith("image/") ? URL.createObjectURL(file) : null;
    state.draftFiles.push({ id: ++draftSeq, file, previewUrl });
  }
}

function removeDraftFile(id) {
  const idx = state.draftFiles.findIndex((item) => item.id === id);
  if (idx < 0) return;
  const [removed] = state.draftFiles.splice(idx, 1);
  if (removed.previewUrl) URL.revokeObjectURL(removed.previewUrl);
}

function clearDraftFiles() {
  for (const item of state.draftFiles) {
    if (item.previewUrl) URL.revokeObjectURL(item.previewUrl);
  }
  state.draftFiles = [];
}

// ==================== API & AUTH ====================
async function apiFetch(path, options = {}) {
  const res = await fetch(path, { credentials: "same-origin", ...options });
  if (res.status === 401 && path !== "/api/web/login") handleUnauthorized();
  return res;
}

async function apiError(res, fallback) {
  try {
    const body = await res.json();
    if (body?.error?.message) return body.error.message;
    if (typeof body?.error === "string") return body.error;
  } catch {
    // ignore
  }
  return `${fallback} (${res.status})`;
}

function handleUnauthorized() {
  if (!state.authenticated && state.authChecked) return;
  state.authenticated = false;
  state.authChecked = true;
  closeWS();
  document.title = "micaGO";
  renderAll();
}

async function checkSessionAndStart() {
  try {
    const res = await fetch("/api/web/session", { credentials: "same-origin" });
    state.authChecked = true;
    if (res.ok) {
      try {
        const body = await res.json();
        state.serverVersion = body?.version || "";
        state.serverBuild = Number(body?.build) || 0;
        state.serverCodename = body?.codename || "";
        if (Number(body?.recentMessagesPerChat) >= 50) {
          state.recentMessagesPerChat = Number(body.recentMessagesPerChat);
        }
      } catch {
        // ignore JSON parse issues
      }
      state.authenticated = true;
      renderAll();
      await bootstrapApp();
      return;
    }
    state.authenticated = false;
    renderAll();
  } catch {
    state.authChecked = true;
    state.authenticated = false;
    state.loginError = t("errServerUnreachable");
    renderAll();
  }
}

async function bootstrapApp() {
  connectWS();
  await Promise.all([loadContacts(), loadHiddenPreferences(), loadReadState(), loadChats()]);
  updateDocumentTitle();
  renderFilterTabs();
  renderChatList();
  renderMainHeader();
}

async function loadContacts() {
  const names = new Map();
  const avatars = new Map();
  const ids = new Map();

  const indexHandle = (raw, name, avatarHash, contactId) => {
    const trimmed = String(raw || "").trim();
    if (!trimmed) return;
    const norm = normalizeHandle(trimmed);
    const keys = [trimmed];
    if (norm && norm !== trimmed) keys.push(norm);
    if (!norm.includes("@")) {
      const digits = digitsOnly(trimmed);
      if (digits.length >= 10) keys.push(`last10:${digits.slice(-10)}`);
    }
    for (const k of keys) {
      if (name && !names.has(k)) names.set(k, name);
      if (avatarHash && !avatars.has(k)) avatars.set(k, avatarHash);
      if (contactId && !ids.has(k)) ids.set(k, contactId);
    }
  };

  let loadedFromSynced = false;
  try {
    const res = await apiFetch("/api/contacts");
    if (res.ok) {
      const snap = await res.json();
      if (snap?.syncEnabled && Array.isArray(snap.contacts)) {
        loadedFromSynced = true;
        for (const c of snap.contacts) {
          for (const addr of c.addresses || []) {
            indexHandle(addr, c.name, c.avatarHash, c.id);
          }
        }
      }
    }
  } catch {
    // fall back below
  }

  if (!loadedFromSynced) {
    try {
      const res = await apiFetch("/api/web/contacts");
      if (res.ok) {
        const body = await res.json();
        const av = body.avatars || {};
        for (const [handle, name] of Object.entries(body.names || {})) {
          indexHandle(handle, name, av[handle] || "", "");
        }
      }
    } catch {
      // optional
    }
  }

  state.contactNames = names;
  state.contactAvatars = avatars;
  state.contactIds = ids;
}

async function loadHiddenPreferences() {
  try {
    const res = await apiFetch("/api/chat-preferences");
    if (!res.ok) return;
    const body = await res.json();
    state.chatPrefServerId = body.serverId || "";
    const hidden = new Set();
    const revisions = new Map();
    for (const item of body.data || []) {
      revisions.set(item.chatGuid, item.revision || 0);
      if (item.hidden) hidden.add(item.chatGuid);
    }
    state.chatPrefRevisions = revisions;
    state.hiddenChats = hidden;
  } catch {
    // ignore
  }
}

function getHiddenChatEntries() {
  const byGuid = new Map(state.chats.map((c) => [c.guid, c]));
  const items = [];
  for (const guid of state.hiddenChats) {
    const chat = byGuid.get(guid);
    const title = chat
      ? convDisplayName({ primary: chat, routes: [chat] })
      : resolveHandle(guid.replace(/^[^;]+;[^;]*;/, "")) || guid;
    const subtitle = chat && !chat.isGroup ? chat.participants?.[0] || chat.chatIdentifier || guid : guid;
    items.push({ guid, title, subtitle });
  }
  items.sort((a, b) => a.title.localeCompare(b.title));
  return items;
}

async function restoreHiddenChats(guids, retried = false) {
  const unique = Array.from(new Set((guids || []).filter(Boolean)));
  if (unique.length === 0 || state.restoringHidden) return;
  if (!state.chatPrefServerId) await loadHiddenPreferences();
  if (!state.chatPrefServerId) {
    addToast(t("restoreFailedToast"), "error");
    return;
  }
  state.restoringHidden = true;
  renderSettingsModal();
  try {
    const changes = unique.map((chatGuid) => ({
      chatGuid,
      hidden: false,
      baseRevision: state.chatPrefRevisions.get(chatGuid) || 0,
    }));
    const res = await apiFetch("/api/chat-preferences", {
      method: "PATCH",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({
        serverId: state.chatPrefServerId,
        mutationId: `web-unhide-${Date.now()}-${Math.random().toString(36).slice(2, 10)}`,
        changes,
      }),
    });
    if (res.status === 409 && !retried) {
      state.restoringHidden = false;
      await loadHiddenPreferences();
      await restoreHiddenChats(unique, true);
      return;
    }
    if (!res.ok) {
      addToast(t("restoreFailedToast"), "error");
      return;
    }
    await loadHiddenPreferences();
    updateDocumentTitle();
    renderFilterTabs();
    renderChatList();
    addToast(unique.length === 1 ? t("restoredChatToast") : t("restoredChatsToast", { n: unique.length }));
  } catch {
    addToast(t("restoreFailedToast"), "error");
  } finally {
    state.restoringHidden = false;
    renderSettingsModal();
  }
}

async function loadReadState() {
  try {
    const res = await apiFetch("/api/read-state");
    if (!res.ok) return;
    const body = await res.json();
    state.readServerId = body.serverId || "";
    const map = new Map();
    for (const row of body.data || []) {
      map.set(row.chatGuid, row);
    }
    state.readPositions = map;
    updateDocumentTitle();
  } catch {
    // ignore
  }
}

async function markConversationRead(conv) {
  if (!conv || !state.readServerId) return;
  const changes = [];
  const now = Date.now();

  for (const r of conv.routes) {
    if (!isRouteUnread(r)) continue;
    const pos = state.readPositions.get(r.guid);
    const readThrough = Math.max(r.latestRenderableAt || 0, pos?.readThrough || 0, now);
    const change = { chatGuid: r.guid, readThrough };
    if (pos?.markedUnread) {
      change.markedUnread = false;
      change.baseUnreadRevision = pos.unreadRevision || 0;
    }
    changes.push(change);
    state.readPositions.set(r.guid, {
      ...(pos || {}),
      chatGuid: r.guid,
      readThrough,
      markedUnread: false,
    });
  }
  if (changes.length === 0) return;

  updateDocumentTitle();
  renderFilterTabs();
  renderChatList();

  try {
    const res = await apiFetch("/api/read-state", {
      method: "PATCH",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ serverId: state.readServerId, changes }),
    });
    if (res.ok) {
      const body = await res.json();
      state.readServerId = body.serverId || state.readServerId;
      for (const row of body.data || []) state.readPositions.set(row.chatGuid, row);
      updateDocumentTitle();
      renderFilterTabs();
      renderChatList();
    }
  } catch {
    // best effort
  }
}

async function loadChats() {
  state.chatsLoading = state.chats.length === 0;
  renderChatList();
  try {
    const pageSize = 500;
    const maxPages = 20;
    const all = [];
    const seen = new Set();
    let offset = 0;
    for (let page = 0; page < maxPages; page++) {
      const url = offset > 0 ? `/api/chats?limit=${pageSize}&offset=${offset}` : `/api/chats?limit=${pageSize}`;
      const res = await apiFetch(url);
      if (!res.ok) {
        if (res.status !== 401) addToast(await apiError(res, t("loadChatsError")), "error");
        return;
      }
      const body = await res.json();
      const batch = body.data || [];
      for (const chat of batch) {
        if (chat?.guid && !seen.has(chat.guid)) {
          seen.add(chat.guid);
          all.push(chat);
        }
      }
      if (batch.length < pageSize) break;
      offset += batch.length;
    }
    state.chats = all;
    updateDocumentTitle();
  } catch {
    addToast(t("loadChatsNetworkError"), "error");
  } finally {
    state.chatsLoading = false;
    renderFilterTabs();
    renderChatList();
  }
}

async function selectConversation(convKey) {
  const prevKey = state.selectedConvKey;
  if (prevKey && prevKey !== convKey) {
    saveCurrentScrollAnchor(prevKey);
  }
  state.selectedConvKey = convKey;
  if (prevKey !== convKey) {
    clearDraftFiles();
    state.chatSearchOpen = false;
    state.chatSearchQuery = "";
    state.chatSearchResults = [];
    state.drawerOpen = false;
    state.drawerItems = [];
  }
  state.showScrollBottom = false;
  state.unreadBelow = 0;
  if (!isDesktop()) state.sidebarOpen = false;
  renderShellClasses();
  renderChatList();
  renderMain();

  const conv = getSelectedConversation();
  if (!conv) return;
  if (conv.unread) void markConversationRead(conv);

  const savedAnchor = getSavedScrollAnchor(conv.key);
  if (savedAnchor) {
    state.restoringScroll = true;
    try {
      if (!state.messagesByConv.has(conv.key)) {
        await loadHistory(conv, "", { autoScrollBottom: false });
      }
      if (state.selectedConvKey !== conv.key) return;
      const loaded = (state.messagesByConv.get(conv.key) || []).some((m) => m.guid === savedAnchor.guid);
      if (!loaded) {
        try {
          const params = new URLSearchParams();
          for (const r of conv.routes) params.append("chatGuid", r.guid);
          params.set("around", savedAnchor.guid);
          params.set("limit", "50");
          const res = await apiFetch(`/api/messages/history?${params.toString()}`);
          if (res.ok && state.selectedConvKey === conv.key) {
            const body = await res.json();
            const rows = body.data || [];
            const existing = state.messagesByConv.get(conv.key) || [];
            const map = new Map(existing.map((m) => [m.guid, m]));
            for (const m of rows) map.set(m.guid, m);
            state.messagesByConv.set(conv.key, sortMessages(Array.from(map.values())));
            if (body.hasMore && body.nextCursor) {
              state.cursors.set(conv.key, {
                nextCursor: body.nextCursor,
                hasMore: true,
                loading: false,
              });
            }
            renderMessages();
          }
        } catch {
          // fall through to check if element exists
        }
      }
      if (state.selectedConvKey !== conv.key) return;
      const applied = applySavedScrollAnchor(savedAnchor);
      if (!applied) {
        setSavedScrollAnchor(conv.key, null);
        scrollMessagesToBottom();
      }
    } finally {
      state.restoringScroll = false;
    }
    return;
  }

  if (!state.messagesByConv.has(conv.key)) {
    await loadHistory(conv);
  } else {
    scrollMessagesToBottom();
  }
}

function applySavedScrollAnchor(anchor) {
  const container = document.getElementById("messages-scroll");
  if (!container || !anchor?.guid) return false;
  const el = container.querySelector(`[data-guid="${CSS.escape(anchor.guid)}"]`);
  if (!el) return false;
  const cRect = container.getBoundingClientRect();
  const r = el.getBoundingClientRect();
  container.scrollTop += r.bottom - (cRect.bottom - (anchor.offset || 0));
  const dist = container.scrollHeight - container.scrollTop - container.clientHeight;
  state.showScrollBottom = dist > 260;
  syncScrollBottomBtn();
  return true;
}

async function loadHistory(conv, beforeCursor = "", options = {}) {
  if (!conv) return;
  const manual = Boolean(options.manual);
  const autoScrollBottom = options.autoScrollBottom !== false;
  if (beforeCursor && !manual && hasReachedAutoHistoryLimit(conv.key)) return;
  const cur = state.cursors.get(conv.key) || { nextCursor: "", hasMore: false, loading: false };
  if (cur.loading) return;
  cur.loading = true;
  state.cursors.set(conv.key, cur);

  const container = document.getElementById("messages-scroll");
  const anchorBeforeRender = beforeCursor ? captureViewportAnchor(container) : null;
  const prevHeight = container ? container.scrollHeight : 0;
  const prevTop = container ? container.scrollTop : 0;
  renderMessages();
  if (beforeCursor && container) {
    if (!restoreViewportAnchor(container, anchorBeforeRender)) {
      container.scrollTop = prevTop + (container.scrollHeight - prevHeight);
    }
  }

  const anchorBeforeFetch = beforeCursor ? captureViewportAnchor(document.getElementById("messages-scroll")) : null;
  const preFetchHeight = container ? container.scrollHeight : 0;
  const preFetchTop = container ? container.scrollTop : 0;

  try {
    const params = new URLSearchParams();
    for (const r of conv.routes) params.append("chatGuid", r.guid);
    params.set("limit", "50");
    if (beforeCursor) params.set("before", beforeCursor);

    const res = await apiFetch(`/api/messages/history?${params.toString()}`);
    if (!res.ok) {
      if (res.status !== 401) addToast(await apiError(res, t("loadHistoryError")), "error");
      state.cursors.set(conv.key, { ...cur, loading: false });
    } else {
      const body = await res.json();
      const rows = body.data || [];
      const existing = state.messagesByConv.get(conv.key) || [];
      const map = new Map(existing.map((m) => [m.guid, m]));
      for (const m of rows) map.set(m.guid, m);
      state.messagesByConv.set(conv.key, sortMessages(Array.from(map.values())));
      state.cursors.set(conv.key, {
        nextCursor: body.nextCursor || "",
        hasMore: Boolean(body.hasMore && body.nextCursor),
        loading: false,
      });
    }
  } catch {
    addToast(t("loadHistoryError"), "error");
    state.cursors.set(conv.key, { ...cur, loading: false });
  }

  if (state.selectedConvKey === conv.key) {
    renderMessages();
    const nextContainer = document.getElementById("messages-scroll");
    if (nextContainer) {
      if (beforeCursor) {
        if (!restoreViewportAnchor(nextContainer, anchorBeforeFetch)) {
          nextContainer.scrollTop = preFetchTop + (nextContainer.scrollHeight - preFetchHeight);
        }
      } else if (autoScrollBottom) {
        scrollMessagesToBottom();
      }
    }
  }
}

async function locateMessageInConversation(conv, messageGuid) {
  if (!conv || !messageGuid) return;
  // Already loaded in current thread?
  const loaded = (state.messagesByConv.get(conv.key) || []).some((m) => m.guid === messageGuid);
  if (!loaded) {
    try {
      const params = new URLSearchParams();
      for (const r of conv.routes) params.append("chatGuid", r.guid);
      params.set("around", messageGuid);
      params.set("limit", "50");
      const res = await apiFetch(`/api/messages/history?${params.toString()}`);
      if (!res.ok) {
        addToast(t("locateFailed"), "error");
        return;
      }
      const body = await res.json();
      const rows = body.data || [];
      const existing = state.messagesByConv.get(conv.key) || [];
      const map = new Map(existing.map((m) => [m.guid, m]));
      for (const m of rows) map.set(m.guid, m);
      state.messagesByConv.set(conv.key, sortMessages(Array.from(map.values())));
      if (body.hasMore && body.nextCursor) {
        state.cursors.set(conv.key, {
          nextCursor: body.nextCursor,
          hasMore: true,
          loading: false,
        });
      }
      renderMessages();
    } catch {
      addToast(t("locateError"), "error");
      return;
    }
  }
  if (!isDesktop() && state.drawerOpen) {
    state.drawerOpen = false;
    renderDrawer();
    renderMainHeader();
  }
  highlightAndScrollToGuid(messageGuid);
}

function highlightAndScrollToGuid(guid) {
  requestAnimationFrame(() => {
    const el = document.querySelector(`[data-guid="${CSS.escape(guid)}"] .bubble`);
    if (!el) {
      addToast(t("locateNotVisible"));
      return;
    }
    el.scrollIntoView({ behavior: "smooth", block: "center" });
    state.highlightedGuid = guid;
    renderMessages();
    if (highlightTimer) clearTimeout(highlightTimer);
    highlightTimer = setTimeout(() => {
      state.highlightedGuid = null;
      renderMessages();
    }, 1800);
  });
}

async function runInChatSearch(query) {
  const conv = getSelectedConversation();
  const trimmed = String(query || "").trim();
  state.chatSearchQuery = query;
  if (!conv || !trimmed) {
    state.chatSearchResults = [];
    state.chatSearchLoading = false;
    renderChatSearchPanel();
    return;
  }
  state.chatSearchLoading = true;
  renderChatSearchPanel();
  try {
    const params = new URLSearchParams();
    params.set("q", trimmed);
    params.set("limit", "30");
    for (const r of conv.routes) params.append("chatGuid", r.guid);
    const res = await apiFetch(`/api/messages/search?${params.toString()}`);
    if (!res.ok) {
      state.chatSearchResults = [];
    } else {
      const body = await res.json();
      state.chatSearchResults = body.data || [];
    }
  } catch {
    state.chatSearchResults = [];
  } finally {
    state.chatSearchLoading = false;
    renderChatSearchPanel();
  }
}

async function loadDrawerMedia(kind = state.drawerKind, append = false) {
  const conv = getSelectedConversation();
  if (!conv) return;
  if (!append) {
    state.drawerKind = kind;
    state.drawerItems = [];
    state.drawerNextCursor = "";
    state.drawerHasMore = false;
  }
  state.drawerLoading = true;
  renderDrawer();
  try {
    const params = new URLSearchParams();
    for (const r of conv.routes) params.append("chatGuid", r.guid);
    params.set("kind", state.drawerKind);
    params.set("limit", "40");
    if (append && state.drawerNextCursor) params.set("before", state.drawerNextCursor);
    const res = await apiFetch(`/api/chats/media?${params.toString()}`);
    if (res.ok) {
      const body = await res.json();
      const rows = body.data || [];
      state.drawerItems = append ? [...state.drawerItems, ...rows] : rows;
      state.drawerNextCursor = body.nextCursor || "";
      state.drawerHasMore = Boolean(body.hasMore && body.nextCursor);
    }
  } catch {
    addToast(t("loadMediaError"), "error");
  } finally {
    state.drawerLoading = false;
    renderDrawer();
  }
}

function reconcileOptimisticMessage(convKey, tempGuid, confirmedMsg) {
  const list = state.messagesByConv.get(convKey);
  if (!list) return;
  let next = list.filter((m) => m.guid !== tempGuid);
  if (confirmedMsg?.guid) {
    const idx = next.findIndex((m) => m.guid === confirmedMsg.guid);
    if (idx >= 0) next[idx] = { ...next[idx], ...confirmedMsg };
    else next = sortMessages([...next, confirmedMsg]);
  }
  state.messagesByConv.set(convKey, next);
}

function updateOptimisticState(convKey, tempGuid, sendState) {
  const list = state.messagesByConv.get(convKey);
  if (!list) return;
  const idx = list.findIndex((m) => m.guid === tempGuid);
  if (idx < 0) return;
  const next = list.slice();
  next[idx] = { ...next[idx], _sendState: sendState };
  state.messagesByConv.set(convKey, next);
  if (state.selectedConvKey === convKey) renderMessages();
}

function removeOptimisticMessage(convKey, tempGuid) {
  const list = state.messagesByConv.get(convKey);
  if (!list) return;
  state.messagesByConv.set(convKey, list.filter((m) => m.guid !== tempGuid));
  if (state.selectedConvKey === convKey) renderMessages();
}

async function sendCurrentMessage() {
  const conv = getSelectedConversation();
  const route = getActiveSendRoute(conv);
  if (!conv || !route) return;
  const text = state.draftText.trim();
  const files = state.draftFiles.map((d) => d.file);
  if (!text && files.length === 0) return;

  const convKey = conv.key;
  const routeGuid = route.guid;
  const routeService = route.effectiveService || "";
  const hadFiles = files.length > 0;

  // Clear input immediately so the user never feels send lag
  state.draftText = "";
  if (hadFiles) {
    clearDraftFiles();
    renderComposer();
  } else {
    const input = document.getElementById("composer-textarea");
    const sendBtn = document.getElementById("btn-send");
    if (input) {
      input.value = "";
      input.style.height = "";
      input.focus();
    }
    if (sendBtn) sendBtn.disabled = true;
  }

  // Upload attachments in background if present
  if (files.length > 0) {
    const attTempGuid = randomTempGuid();
    const attLabel =
      files.length === 1
        ? t("attSingleDraft", { name: files[0].name })
        : t("attMultiDraft", { n: files.length });
    upsertMessage(convKey, {
      guid: attTempGuid,
      chatGuid: routeGuid,
      serviceCategory: routeService,
      text: attLabel,
      dateCreated: Date.now(),
      isFromMe: true,
      attachments: [],
      _optimistic: true,
      _optimisticAttachment: true,
      _sendState: "sending",
    });
    if (state.selectedConvKey === convKey) {
      renderMessages();
      scrollMessagesToBottom();
    }
    try {
      const form = new FormData();
      if (files.length === 1) {
        form.append("file", files[0], files[0].name);
      } else {
        for (const f of files) form.append("files", f, f.name);
      }
      form.append("tempGuid", attTempGuid);
      const endpoint = files.length === 1 ? "send-attachment" : "send-attachments";
      const res = await apiFetch(`/api/chats/${encodeURIComponent(routeGuid)}/${endpoint}`, {
        method: "POST",
        body: form,
      });
      if (!res.ok) {
        updateOptimisticState(convKey, attTempGuid, "failed");
        if (res.status !== 401) addToast(await apiError(res, t("sendAttError")), "error");
        return;
      }
      updateOptimisticState(convKey, attTempGuid, "unconfirmed");
      // Auto-clear attachment placeholder once server sync delivers the real row (or after 12s)
      setTimeout(() => removeOptimisticMessage(convKey, attTempGuid), 12000);
    } catch {
      updateOptimisticState(convKey, attTempGuid, "failed");
      addToast(t("sendAttNetworkError"), "error");
      return;
    }
  }

  if (text) {
    const tempGuid = randomTempGuid();
    const now = Date.now();
    upsertMessage(convKey, {
      guid: tempGuid,
      chatGuid: routeGuid,
      serviceCategory: routeService,
      text,
      dateCreated: now,
      isFromMe: true,
      attachments: [],
      _optimistic: true,
      _sendState: "sending",
    });
    if (state.selectedConvKey === convKey) {
      renderMessages();
      scrollMessagesToBottom();
    }
    try {
      const res = await apiFetch(`/api/chats/${encodeURIComponent(routeGuid)}/send`, {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ tempGuid, message: text }),
      });
      if (res.status === 202) {
        updateOptimisticState(convKey, tempGuid, "unconfirmed");
      } else if (!res.ok) {
        updateOptimisticState(convKey, tempGuid, "failed");
        if (res.status !== 401) addToast(await apiError(res, t("sendMsgError")), "error");
      } else {
        try {
          const data = await res.json();
          if (data?.message?.guid) {
            reconcileOptimisticMessage(convKey, tempGuid, data.message);
            handleIncomingMessage(data.message);
          } else {
            updateOptimisticState(convKey, tempGuid, "unconfirmed");
          }
        } catch {
          updateOptimisticState(convKey, tempGuid, "unconfirmed");
        }
      }
    } catch {
      updateOptimisticState(convKey, tempGuid, "failed");
      addToast(t("sendMsgNetworkError"), "error");
    }
  }
}

async function doLogin(password) {
  if (state.loginBusy || !password) return;
  state.loginBusy = true;
  state.loginError = "";
  state.loginShake = false;
  renderAll();
  try {
    const res = await fetch("/api/web/login", {
      method: "POST",
      credentials: "same-origin",
      headers: { "Content-Type": "application/json" },
      body: JSON.stringify({ password }),
    });
    if (res.ok) {
      try {
        const body = await res.json();
        state.serverVersion = body?.version || state.serverVersion;
        state.serverBuild = Number(body?.build) || state.serverBuild;
        state.serverCodename = body?.codename || state.serverCodename;
        if (Number(body?.recentMessagesPerChat) >= 50) {
          state.recentMessagesPerChat = Number(body.recentMessagesPerChat);
        }
      } catch {
        // ignore
      }
      state.authenticated = true;
      state.loginError = "";
      state.loginBusy = false;
      renderAll();
      await bootstrapApp();
      return;
    }
    state.loginError =
      res.status === 401
        ? t("errWrongPassword")
        : res.status === 429
          ? t("errTooManyAttempts")
          : await apiError(res, t("errLoginFailed"));
    state.loginShake = true;
  } catch {
    state.loginError = t("errServerUnreachable");
  } finally {
    state.loginBusy = false;
    if (!state.authenticated) renderAll();
  }
}

async function doLogout() {
  closeWS();
  try {
    await fetch("/api/web/logout", { method: "POST", credentials: "same-origin" });
  } catch {
    // ignore
  }
  state.authenticated = false;
  state.serverVersion = "";
  state.serverBuild = 0;
  state.serverCodename = "";
  state.settingsOpen = false;
  state.hiddenChatsPage = 1;
  state.logoutConfirmOpen = false;
  state.chats = [];
  state.selectedConvKey = null;
  state.messagesByConv.clear();
  state.cursors.clear();
  state.draftText = "";
  clearDraftFiles();
  document.title = "micaGO";
  renderAll();
}

// ==================== WEBSOCKET ====================
function connectWS() {
  closeWS();
  if (!state.authenticated) return;
  const proto = location.protocol === "https:" ? "wss:" : "ws:";
  const url = `${proto}//${location.host}/ws?clientType=web&platform=web`;
  try {
    ws = new WebSocket(url);
  } catch {
    scheduleReconnect();
    return;
  }

  ws.addEventListener("open", () => {
    state.live = true;
    wsRetryDelay = 1000;
  });

  ws.addEventListener("close", () => {
    state.live = false;
    if (state.authenticated) scheduleReconnect();
  });

  ws.addEventListener("error", () => {
    state.live = false;
  });

  ws.addEventListener("message", (event) => {
    try {
      handleWSEvent(JSON.parse(event.data));
    } catch {
      // ignore
    }
  });
}

function closeWS() {
  if (wsReconnectTimer) {
    clearTimeout(wsReconnectTimer);
    wsReconnectTimer = null;
  }
  if (ws) {
    try {
      ws.close();
    } catch {
      // ignore
    }
    ws = null;
  }
  state.live = false;
}

function scheduleReconnect() {
  if (wsReconnectTimer || !state.authenticated) return;
  const wait = wsRetryDelay;
  wsRetryDelay = Math.min(wsRetryDelay * 2, 15000);
  wsReconnectTimer = setTimeout(() => {
    wsReconnectTimer = null;
    if (state.authenticated) connectWS();
  }, wait);
}

function handleWSEvent(ev) {
  if (!ev || !ev.type) return;
  switch (ev.type) {
    case "message:new":
      if (ev.data) handleIncomingMessage(ev.data);
      break;
    case "send:match":
      if (ev.data?.message) {
        const matchConvKey = findConvKeyByChatGuid(ev.data.message.chatGuid);
        if (matchConvKey && ev.data.tempGuid) {
          reconcileOptimisticMessage(matchConvKey, ev.data.tempGuid, ev.data.message);
        }
        handleIncomingMessage(ev.data.message);
      }
      break;
    case "message:update":
      if (ev.data?.message) handleIncomingMessage(ev.data.message, true);
      break;
    case "message:unsend":
      if (ev.data?.chatGuid && ev.data?.guid) {
        const convKey = findConvKeyByChatGuid(ev.data.chatGuid);
        if (convKey) {
          const list = state.messagesByConv.get(convKey);
          if (list) {
            const item = list.find((m) => m.guid === ev.data.guid);
            if (item) {
              item.isRetracted = true;
              item.dateRetracted = ev.data.dateRetracted || Date.now();
              if (state.selectedConvKey === convKey) renderMessages();
            }
          }
        }
      }
      break;
    case "read-state:changed":
      void loadReadState().then(() => {
        renderFilterTabs();
        renderChatList();
      });
      break;
    case "chat-preferences:changed":
      void loadHiddenPreferences().then(() => {
        updateDocumentTitle();
        renderFilterTabs();
        renderChatList();
        if (state.settingsOpen) renderSettingsModal();
      });
      break;
    case "contacts:updated":
      void loadContacts().then(() => {
        renderFilterTabs();
        renderChatList();
        renderMainHeader();
      });
      break;
    default:
      break;
  }
}

// ==================== MESSAGE SEMANTICS & HELPERS ====================
function stripTapbackPrefix(guid) {
  if (!guid) return "";
  return guid.replace(/^(?:p:\d+\/|bp:)/, "");
}

function isReactionMsg(msg) {
  const t = msg?.associatedMessageType;
  return typeof t === "number" && ((t >= 2000 && t <= 2007) || (t >= 3000 && t <= 3007));
}

function cleanText(raw) {
  if (!raw) return "";
  return raw.replace(/\uFFFC/g, "").trim();
}

function isSystemMessage(msg) {
  return typeof msg.itemType === "number" && msg.itemType > 0;
}

function systemMessageLabel(msg) {
  if (msg.groupTitle && msg.groupTitle.trim()) {
    return t("sysGroupRenamedTo", { title: msg.groupTitle.trim() });
  }
  if (msg.itemType === 1) {
    return msg.groupActionType === 1 ? t("sysMemberLeft") : t("sysMemberJoined");
  }
  if (msg.itemType === 2) return t("sysGroupRenamed");
  if (msg.itemType === 3) return t("sysGroupPhotoChanged");
  return cleanText(msg.text) || t("sysGroupUpdated");
}

const RE_REGIONAL_PAIR = /^[\u{1F1E6}-\u{1F1FF}]{2}$/u;
const RE_LONE_REGIONAL = /^[\u{1F1E6}-\u{1F1FF}]$/u;
const RE_KEYCAP_EMOJI = /^[0-9#*]\uFE0F?\u20E3$/u;
const RE_EMOJI_PICTOGRAPHIC = /\p{Extended_Pictographic}/gu;
const RE_EMOJI_GLUE = /[\u{1F1E6}-\u{1F1FF}\u{1F3FB}-\u{1F3FF}\u200D\uFE0F\u20E3\u{E0020}-\u{E007F}]/gu;
const RE_LEADING_EMOJI_EXTEND = /^[\u{1F3FB}-\u{1F3FF}\u200D\uFE0F\u20E3\u{E0020}-\u{E007F}]/u;
const EMOJI_GRAPHEME_SEGMENTER =
  typeof Intl !== "undefined" && Intl.Segmenter
    ? new Intl.Segmenter(undefined, { granularity: "grapheme" })
    : null;

function splitEmojiClusters(text) {
  const raw = EMOJI_GRAPHEME_SEGMENTER
    ? Array.from(EMOJI_GRAPHEME_SEGMENTER.segment(text), (s) => s.segment)
    : Array.from(text);
  // Normalize across ICU versions: keep ZWJ sequences, skin tones, variation
  // selectors, keycap marks, subdivision tags, and regional-indicator pairs as
  // single visual emoji clusters (matching Flutter's emoji_text.dart).
  const merged = [];
  let sawSpace = false;
  for (let i = 0; i < raw.length; i += 1) {
    const part = raw[i];
    if (!part.trim()) {
      sawSpace = true;
      continue;
    }
    if (!sawSpace && merged.length > 0) {
      const prev = merged[merged.length - 1];
      if (prev.endsWith("\u200D") || RE_LEADING_EMOJI_EXTEND.test(part)) {
        merged[merged.length - 1] = prev + part;
        continue;
      }
      if (RE_LONE_REGIONAL.test(prev) && RE_LONE_REGIONAL.test(part)) {
        merged[merged.length - 1] = prev + part;
        continue;
      }
    }
    sawSpace = false;
    merged.push(part);
  }
  return merged;
}

function isEmojiCluster(cluster) {
  if (!cluster || cluster.includes("\uFE0E")) return false;
  if (RE_REGIONAL_PAIR.test(cluster)) return true;
  if (RE_KEYCAP_EMOJI.test(cluster)) return true;
  if (!/\p{Extended_Pictographic}/u.test(cluster)) return false;
  const stripped = cluster
    .replace(RE_EMOJI_PICTOGRAPHIC, "")
    .replace(RE_EMOJI_GLUE, "")
    .replace(/\s+/g, "");
  return stripped.length === 0;
}

function jumboEmojiCount(text) {
  if (!text) return 0;
  const trimmed = text.trim();
  if (!trimmed || trimmed.length > 128) return 0;
  const clusters = splitEmojiClusters(trimmed);
  if (clusters.length < 1 || clusters.length > 3) return 0;
  return clusters.every(isEmojiCluster) ? clusters.length : 0;
}

function isJumboEmojiText(text) {
  return jumboEmojiCount(text) > 0;
}

function previewTextForMessage(msg) {
  if (msg.isRetracted) return t("retracted");
  if (isSystemMessage(msg)) return systemMessageLabel(msg);
  const tText = cleanText(msg.text);
  if (tText) return tText;
  if (Array.isArray(msg.attachments) && msg.attachments.length > 0) {
    const first = msg.attachments[0];
    if (first.isSticker) return t("attSticker");
    if (first.isVoiceMessage) return t("attVoice");
    if (first.isPreviewableImage || (first.mimeType || "").startsWith("image/")) return t("attPhoto");
    if ((first.mimeType || "").startsWith("video/")) return t("attVideo");
    return `${t("attFilePrefix")} ${first.transferName || ""}`.trim();
  }
  return "";
}

function sortMessages(list) {
  return [...list].sort((a, b) => {
    const da = a.dateCreated || 0;
    const db = b.dateCreated || 0;
    if (da !== db) return da - db;
    const ra = a.sourceRowId || 0;
    const rb = b.sourceRowId || 0;
    if (ra !== rb) return ra - rb;
    return (a.guid || "").localeCompare(b.guid || "");
  });
}

function upsertMessage(convKey, msg) {
  const existing = state.messagesByConv.get(convKey) || [];
  const idx = existing.findIndex((m) => m.guid === msg.guid);
  let next;
  if (idx >= 0) {
    next = existing.slice();
    next[idx] = { ...existing[idx], ...msg };
  } else {
    next = sortMessages([...existing, msg]);
  }
  state.messagesByConv.set(convKey, next);
}

function senderKey(msg) {
  if (isSystemMessage(msg)) return "__sys__";
  return msg.isFromMe ? "__me__" : `other:${msg.handle?.id || ""}`;
}

function isMediaOnlyMessage(msg, text) {
  if (msg.isRetracted || text || msg.threadOriginatorGuid) return false;
  if (!Array.isArray(msg.attachments) || msg.attachments.length === 0) return false;
  return msg.attachments.every((att) => {
    const mime = (att.mimeType || "").toLowerCase();
    return att.isSticker || att.isPreviewableImage || mime.startsWith("image/") || mime.startsWith("video/");
  });
}

function buildRenderModel(rawMessages) {
  const reactionsByTarget = new Map();
  const visible = [];
  const byGuid = new Map();

  for (const m of rawMessages) {
    if (isReactionMsg(m)) {
      const target = stripTapbackPrefix(m.associatedMessageGuid);
      if (!target) continue;
      const assocType = m.associatedMessageType;
      const emoji =
        m.associatedMessageEmoji ||
        TAPBACK_EMOJI[assocType >= 3000 ? assocType - 1000 : assocType] ||
        "👍";
      const sender = m.isFromMe ? t("you") : resolveHandle(m.handle?.id || "");
      if (prefs.mergeTapbacks) {
        const actor = m.isFromMe ? "__me__" : m.handle?.id || "other";
        if (!reactionsByTarget.has(target)) reactionsByTarget.set(target, new Map());
        const map = reactionsByTarget.get(target);
        if (assocType >= 3000) map.delete(actor);
        else map.set(actor, { emoji, sender });
      } else if (assocType < 3000) {
        visible.push({
          ...m,
          _standaloneReaction: t("reactionRowText", { sender, emoji }),
        });
      }
      continue;
    }
    if (m.isDebugOnly) continue;
    const text = m.isRetracted ? t("retracted") : cleanText(m.text);
    const hasAtt = !m.isRetracted && Array.isArray(m.attachments) && m.attachments.length > 0;
    if (!text && !hasAtt && !m.isRetracted && !isSystemMessage(m)) continue;
    if (
      prefs.mergeConsecutiveSystem &&
      isSystemMessage(m) &&
      visible.length > 0 &&
      isSystemMessage(visible[visible.length - 1])
    ) {
      const prev = visible[visible.length - 1];
      visible[visible.length - 1] = {
        ...m,
        _mergedSystemCount: (prev._mergedSystemCount || 1) + 1,
      };
      byGuid.set(m.guid, visible[visible.length - 1]);
      continue;
    }
    visible.push(m);
    byGuid.set(m.guid, m);
  }
  return { visible, reactionsByTarget, byGuid };
}

function maybeNotifyIncomingMessage(msg, convKey) {
  if (!prefs.notifications || msg.isFromMe || isReactionMsg(msg) || msg.isDebugOnly || isSystemMessage(msg)) {
    return;
  }
  if (typeof Notification === "undefined" || Notification.permission !== "granted") return;
  if (!document.hidden && document.hasFocus()) return;
  if (state.hiddenChats.has(msg.chatGuid)) return;
  const chat = state.chats.find((c) => c.guid === msg.chatGuid);
  if (chat?.isMuted) return;
  const conv = convKey ? getAllConversations().find((c) => c.key === convKey) : null;
  const title = conv ? convDisplayName(conv) : resolveHandle(msg.handle?.id || "") || "micaGO";
  const body = prefs.notificationPreview ? previewTextForMessage(msg) || t("newMessage") : t("newMessage");
  try {
    const n = new Notification(title, {
      body,
      icon: "/assets/logo.png",
      tag: convKey || msg.chatGuid,
    });
    n.onclick = () => {
      window.focus();
      if (convKey) selectConversation(convKey);
      n.close();
    };
  } catch {
    // ignore browser notification errors
  }
}

function handleIncomingMessage(msg, isUpdate = false) {
  const chatGuid = msg.chatGuid;
  if (!chatGuid) return;

  const container = document.getElementById("messages-scroll");
  const distFromBottom = container
    ? container.scrollHeight - container.scrollTop - container.clientHeight
    : 0;
  const nearBottom = !container || distFromBottom < 120;
  const convKey = findConvKeyByChatGuid(chatGuid);
  const anchorBeforeIncoming =
    convKey && state.selectedConvKey === convKey && !nearBottom
      ? captureViewportAnchor(container)
      : null;
  const prevScrollTop = container ? container.scrollTop : 0;
  if (convKey && state.messagesByConv.has(convKey)) {
    // Reconcile matching optimistic placeholder when WS echoes our outgoing message first
    if (msg.isFromMe && !isUpdate) {
      const existing = state.messagesByConv.get(convKey) || [];
      const incomingClean = cleanText(msg.text);
      const hasAtt = Array.isArray(msg.attachments) && msg.attachments.length > 0;
      const optIdx = existing.findIndex((m) => {
        if (!m._optimistic) return false;
        if (Math.abs((msg.dateCreated || Date.now()) - (m.dateCreated || 0)) > 60000) return false;
        if (m._optimisticAttachment && hasAtt) return true;
        return !m._optimisticAttachment && incomingClean && cleanText(m.text) === incomingClean;
      });
      if (optIdx >= 0) {
        reconcileOptimisticMessage(convKey, existing[optIdx].guid, msg);
      } else {
        upsertMessage(convKey, msg);
      }
    } else {
      upsertMessage(convKey, msg);
    }
  }

  if (!isReactionMsg(msg) && !msg.isDebugOnly && !isUpdate) {
    const idx = state.chats.findIndex((c) => c.guid === chatGuid);
    if (idx >= 0) {
      const updated = {
        ...state.chats[idx],
        latestRenderableAt: Math.max(state.chats[idx].latestRenderableAt || 0, msg.dateCreated || Date.now()),
        latestRenderablePreview: previewTextForMessage(msg) || state.chats[idx].latestRenderablePreview,
        latestRenderableFromMe: Boolean(msg.isFromMe),
      };
      const next = state.chats.slice();
      next[idx] = updated;
      state.chats = next;

      if (convKey && state.selectedConvKey === convKey && document.visibilityState === "visible") {
        const conv = getSelectedConversation();
        if (conv) void markConversationRead(conv);
      }
    } else {
      void loadChats();
    }
    updateDocumentTitle();
    renderFilterTabs();
    renderChatList();
    maybeNotifyIncomingMessage(msg, convKey);
  }

  if (convKey && state.selectedConvKey === convKey) {
    renderMessages();
    if (!isUpdate) {
      if (msg.isFromMe || nearBottom) {
        setSavedScrollAnchor(convKey, null);
        state.unreadBelow = 0;
        scrollMessagesToBottom();
      } else {
        const nextContainer = document.getElementById("messages-scroll");
        if (nextContainer && !restoreViewportAnchor(nextContainer, anchorBeforeIncoming)) {
          nextContainer.scrollTop = prevScrollTop;
        }
        if (!isReactionMsg(msg) && !msg.isDebugOnly) {
          state.unreadBelow += 1;
        }
        state.showScrollBottom = true;
        syncScrollBottomBtn();
      }
    } else if (!nearBottom) {
      const nextContainer = document.getElementById("messages-scroll");
      if (nextContainer && !restoreViewportAnchor(nextContainer, anchorBeforeIncoming)) {
        nextContainer.scrollTop = prevScrollTop;
      }
    }
  }
}

// ==================== FORMATTING & DOM UTILS ====================
function dateLocaleTag() {
  if (currentLang === "zh-Hans") return "zh-CN";
  if (currentLang === "zh-Hant") return "zh-TW";
  return "en-US";
}

function shortTime(ms) {
  if (!ms) return "";
  const d = new Date(ms);
  const now = new Date();
  const sameDay =
    d.getFullYear() === now.getFullYear() &&
    d.getMonth() === now.getMonth() &&
    d.getDate() === now.getDate();
  if (sameDay) return d.toLocaleTimeString([], { hour: "2-digit", minute: "2-digit", hour12: false });
  const yesterday = new Date(now);
  yesterday.setDate(now.getDate() - 1);
  if (
    d.getFullYear() === yesterday.getFullYear() &&
    d.getMonth() === yesterday.getMonth() &&
    d.getDate() === yesterday.getDate()
  ) {
    return t("yesterday");
  }
  const diffDays = Math.floor((now - d) / 86400000);
  if (diffDays < 7 && diffDays >= 0) return d.toLocaleDateString(dateLocaleTag(), { weekday: "short" });
  if (d.getFullYear() === now.getFullYear()) return `${d.getMonth() + 1}/${d.getDate()}`;
  return `${d.getFullYear()}/${d.getMonth() + 1}/${d.getDate()}`;
}

function dividerTime(ms) {
  if (!ms) return "";
  const d = new Date(ms);
  const now = new Date();
  const hhmm = d.toLocaleTimeString([], { hour: "2-digit", minute: "2-digit", hour12: false });
  const sameDay =
    d.getFullYear() === now.getFullYear() &&
    d.getMonth() === now.getMonth() &&
    d.getDate() === now.getDate();
  if (sameDay) return t("todayAt", { time: hhmm });
  const yesterday = new Date(now);
  yesterday.setDate(now.getDate() - 1);
  if (
    d.getFullYear() === yesterday.getFullYear() &&
    d.getMonth() === yesterday.getMonth() &&
    d.getDate() === yesterday.getDate()
  ) {
    return t("yesterdayAt", { time: hhmm });
  }
  if (currentLang === "en") {
    const datePart = d.toLocaleDateString("en-US", {
      month: "short",
      day: "numeric",
      ...(d.getFullYear() !== now.getFullYear() ? { year: "numeric" } : {}),
    });
    return `${datePart} ${hhmm}`;
  }
  if (d.getFullYear() === now.getFullYear()) return `${d.getMonth() + 1}月${d.getDate()}日 ${hhmm}`;
  return `${d.getFullYear()}年${d.getMonth() + 1}月${d.getDate()}日 ${hhmm}`;
}

function clockTime(ms) {
  if (!ms) return "";
  return new Date(ms).toLocaleTimeString([], { hour: "2-digit", minute: "2-digit", hour12: false });
}

function formatBytes(n) {
  if (!n || n <= 0) return "";
  if (n < 1024) return `${n} B`;
  if (n < 1024 * 1024) return `${(n / 1024).toFixed(1)} KB`;
  return `${(n / (1024 * 1024)).toFixed(1)} MB`;
}

function fileExtBadge(name) {
  const parts = String(name || "").split(".");
  if (parts.length < 2) return "FILE";
  return parts.pop().slice(0, 4).toUpperCase() || "FILE";
}

function randomTempGuid() {
  if (crypto?.randomUUID) return `web-temp-${crypto.randomUUID()}`;
  return `web-temp-${Date.now()}-${Math.random().toString(16).slice(2)}`;
}

function escapeHtml(s) {
  return String(s)
    .replaceAll("&", "&amp;")
    .replaceAll("<", "&lt;")
    .replaceAll(">", "&gt;")
    .replaceAll('"', "&quot;")
    .replaceAll("'", "&#39;");
}

function linkifyText(text) {
  const escaped = escapeHtml(text);
  return escaped.replace(
    /(https?:\/\/[^\s<>"']+)/g,
    (url) => `<a href="${url}" target="_blank" rel="noopener noreferrer">${url}</a>`,
  );
}

function extractFirstUrl(text) {
  const m = String(text || "").match(/https?:\/\/[^\s<>"']+/);
  return m ? m[0] : "";
}

function avatarGradient(seed) {
  let h = 2166136261;
  const s = String(seed || "");
  for (let i = 0; i < s.length; i++) {
    h ^= s.charCodeAt(i);
    h = Math.imul(h, 16777619);
  }
  return AVATAR_GRADIENTS[Math.abs(h) % AVATAR_GRADIENTS.length];
}

function avatarMarkup(conv, sizeClass = "") {
  const name = convDisplayName(conv);
  const bg = avatarGradient(conv.key || name);
  if (conv.isGroup) {
    return `<span class="avatar ${sizeClass}" style="background:${bg}">${ICONS.users}</span>`;
  }
  const clean = name.replace(/^\+/, "").trim();
  const chars = Array.from(clean);
  let label = "?";
  if (chars.length > 0) {
    const words = clean.split(/\s+/).filter(Boolean);
    if (words.length >= 2 && /^[A-Za-z]/.test(words[0]) && /^[A-Za-z]/.test(words[1])) {
      label = (words[0][0] + words[1][0]).toUpperCase();
    } else {
      label = chars[0].toUpperCase();
    }
  }
  const hash = convAvatarHash(conv);
  const imgTag = hash
    ? `<img class="avatar-img" src="/api/contacts/avatars/${hash}" alt="" loading="lazy" decoding="async" />`
    : "";
  return `<span class="avatar ${sizeClass}" style="background:${bg}">${imgTag}${escapeHtml(label)}</span>`;
}

// CSP-safe error handler for avatar images (retries once on transient load error)
function bindAvatarImageFallbacks(container) {
  if (!container) return;
  container.querySelectorAll(".avatar-img").forEach((img) => {
    img.addEventListener("error", () => {
      if (!img.dataset.retried) {
        img.dataset.retried = "1";
        const base = img.getAttribute("src") || "";
        setTimeout(() => {
          if (img.isConnected && base) {
            img.src = `${base}${base.includes("?") ? "&" : "?"}r=1`;
          }
        }, 450);
        return;
      }
      img.remove();
    });
  });
}

function scrollMessagesToBottom(smooth = false) {
  if (state.selectedConvKey) {
    setSavedScrollAnchor(state.selectedConvKey, null);
  }
  state.unreadBelow = 0;
  requestAnimationFrame(() => {
    const el = document.getElementById("messages-scroll");
    if (!el) return;
    if (smooth) el.scrollTo({ top: el.scrollHeight, behavior: "smooth" });
    else el.scrollTop = el.scrollHeight;
    state.showScrollBottom = false;
    syncScrollBottomBtn();
  });
}

function syncScrollBottomBtn() {
  const btn = document.getElementById("btn-scroll-bottom");
  if (!btn) return;
  const badge = document.getElementById("scroll-bottom-badge");
  const show = state.showScrollBottom || state.unreadBelow > 0;
  btn.classList.toggle("hidden", !show);
  if (badge) {
    const count = state.unreadBelow;
    badge.textContent = count > 99 ? "99+" : String(count);
    badge.classList.toggle("hidden", count <= 0);
  }
}

async function copyTextToClipboard(text) {
  if (navigator.clipboard && window.isSecureContext) {
    try {
      await navigator.clipboard.writeText(text);
      return true;
    } catch {
      // fall through to textarea copy
    }
  }
  try {
    const ta = document.createElement("textarea");
    ta.value = text;
    ta.setAttribute("readonly", "");
    ta.style.position = "fixed";
    ta.style.opacity = "0";
    document.body.appendChild(ta);
    ta.select();
    const ok = document.execCommand("copy");
    ta.remove();
    return ok;
  } catch {
    return false;
  }
}

// ==================== RENDERING ====================
function renderAll() {
  if (!state.authChecked) {
    root.innerHTML = `<div class="login-screen"><p class="login-sub">${escapeHtml(t("connecting"))}</p></div>`;
    return;
  }
  if (!state.authenticated) {
    root.innerHTML = `
      <div class="login-screen">
        <div class="login-top-actions">
          <button class="icon-btn lang-btn" type="button" data-lang-toggle></button>
          <button class="icon-btn" type="button" data-theme-toggle></button>
        </div>
        <form class="login-card ${state.loginShake ? "shake" : ""}" id="login-form">
          <div class="login-emblem"><img src="/assets/logo.png" alt="micaGO" /></div>
          <h1 class="login-title">micaGO</h1>
          <div class="login-field-wrap">
            <input
              id="login-password"
              class="login-input"
              type="password"
              autocomplete="current-password"
              placeholder="${escapeHtml(t("accessPassword"))}"
              ${state.loginBusy ? "disabled" : ""}
              autofocus
            />
            <button id="login-submit" class="login-submit-inline" type="submit" aria-label="${escapeHtml(t("unlock"))}" disabled>
              ${ICONS.arrowRight}
            </button>
          </div>
          ${state.loginError ? `<p class="login-error">${escapeHtml(state.loginError)}</p>` : ""}
        </form>
      </div>
    `;
    state.loginShake = false;
    const form = document.getElementById("login-form");
    const input = document.getElementById("login-password");
    const btn = document.getElementById("login-submit");
    document.querySelectorAll("[data-lang-toggle]").forEach((el) => {
      el.addEventListener("click", cycleLang);
    });
    updateLangButtons();
    document.querySelectorAll("[data-theme-toggle]").forEach((el) => {
      el.addEventListener("click", toggleTheme);
    });
    updateThemeButtons();
    input.addEventListener("input", () => {
      btn.disabled = state.loginBusy || input.value.length === 0;
    });
    form.addEventListener("submit", (e) => {
      e.preventDefault();
      void doLogin(input.value);
    });
    input.focus();
    return;
  }

  root.innerHTML = `
    <div id="shell" class="shell ${state.sidebarOpen ? "sidebar-open" : ""}">
      <aside id="sidebar" class="sidebar ${state.sidebarOpen ? "" : "hidden"}">
        <div class="sidebar-header">
          <div class="sidebar-top-row">
            <div class="brand-group">
              <span class="brand-badge"><img src="/assets/logo.png" alt="micaGO" /></span>
              <span class="brand">micaGO</span>
            </div>
            <div class="topbar-actions">
              <button id="btn-hide-sidebar" class="icon-btn" type="button" title="${escapeHtml(t("collapseSidebar"))}" aria-label="${escapeHtml(t("collapseSidebar"))}">${ICONS.panelClose}</button>
            </div>
          </div>
          <div class="search-box">
            <span class="search-icon">${ICONS.search}</span>
            <input id="chat-search" class="search-input" type="text" placeholder="${escapeHtml(t("searchContacts"))}" value="${escapeHtml(state.search)}" />
            <button id="btn-clear-search" class="search-clear" type="button" aria-label="${escapeHtml(t("clearSearch"))}" style="display:${state.search ? "inline-flex" : "none"}">${ICONS.x}</button>
          </div>
          <div id="filter-tabs" class="filter-tabs"></div>
        </div>
        <nav id="chat-list" class="chat-list"></nav>
        <div class="sidebar-footer">
          <button id="btn-open-settings" class="sidebar-foot-btn" type="button" title="${escapeHtml(t("settings"))}" aria-label="${escapeHtml(t("settings"))}">
            ${ICONS.settings}
            <span>${escapeHtml(t("settings"))}</span>
          </button>
          <button id="btn-logout" class="sidebar-foot-btn danger" type="button" title="${escapeHtml(t("logout"))}" aria-label="${escapeHtml(t("logout"))}">
            ${ICONS.logout}
            <span>${escapeHtml(t("logout"))}</span>
          </button>
        </div>
      </aside>
      <section id="main-pane" class="main"></section>
    </div>
    <div id="settings-root"></div>
    <div id="confirm-root"></div>
    <div id="lightbox-root"></div>
    <div id="toasts-root" class="toasts"></div>
  `;

  const searchInput = document.getElementById("chat-search");
  const clearSearchBtn = document.getElementById("btn-clear-search");

  document.getElementById("btn-hide-sidebar").addEventListener("click", () => {
    state.sidebarOpen = false;
    renderShellClasses();
    renderMainHeader();
    if (!state.selectedConvKey) renderMain();
  });
  document.getElementById("btn-open-settings").addEventListener("click", () => {
    state.hiddenChatsPage = 1;
    state.settingsOpen = true;
    renderSettingsModal();
  });
  document.getElementById("btn-logout").addEventListener("click", () => {
    state.logoutConfirmOpen = true;
    renderLogoutConfirm();
  });
  searchInput.addEventListener("input", () => {
    state.search = searchInput.value;
    clearSearchBtn.style.display = state.search ? "inline-flex" : "none";
    renderChatList();
  });
  clearSearchBtn.addEventListener("click", () => {
    state.search = "";
    searchInput.value = "";
    clearSearchBtn.style.display = "none";
    searchInput.focus();
    renderChatList();
  });

  renderFilterTabs();
  renderChatList();
  renderMain();
  renderSettingsModal();
  renderLogoutConfirm();
  renderLightbox();
  renderToasts();
}

function renderShellClasses() {
  const shell = document.getElementById("shell");
  const sidebar = document.getElementById("sidebar");
  if (!shell || !sidebar) return;
  shell.classList.toggle("sidebar-open", state.sidebarOpen);
  sidebar.classList.toggle("hidden", !state.sidebarOpen);
}

function renderFilterTabs() {
  const mount = document.getElementById("filter-tabs");
  if (!mount) return;
  const unreadCount = getAllConversations().filter((c) => c.unread).length;
  mount.innerHTML = `
    <button type="button" class="filter-tab ${state.chatFilter === "all" ? "active" : ""}" data-filter="all">${escapeHtml(t("filterAll"))}</button>
    <button type="button" class="filter-tab ${state.chatFilter === "unread" ? "active" : ""}" data-filter="unread">${escapeHtml(t("filterUnread"))}${unreadCount > 0 ? ` (${unreadCount})` : ""}</button>
  `;
  mount.querySelectorAll(".filter-tab").forEach((btn) => {
    btn.addEventListener("click", () => {
      state.chatFilter = btn.dataset.filter;
      renderFilterTabs();
      renderChatList();
    });
  });
}

function renderChatList() {
  const nav = document.getElementById("chat-list");
  if (!nav) return;
  const list = visibleConversations();
  if (state.chatsLoading) {
    nav.innerHTML = `<div class="list-empty">${escapeHtml(t("loadingChats"))}</div>`;
    return;
  }
  if (list.length === 0) {
    const emptyMsg = state.search
      ? t("noMatchingContacts")
      : state.chatFilter === "unread"
        ? t("noUnreadChats")
        : t("noChats");
    nav.innerHTML = `<div class="list-empty">${escapeHtml(emptyMsg)}</div>`;
    return;
  }
  nav.innerHTML = list
    .map((conv) => {
      const selected = conv.key === state.selectedConvKey;
      const name = convDisplayName(conv);
      const preview = conv.lastPreview
        ? `${conv.lastFromMe ? t("youPrefix") : ""}${conv.lastPreview}`
        : "";
      return `
        <button class="chat-item ${selected ? "selected" : ""}" type="button" data-conv="${escapeHtml(conv.key)}">
          <span class="unread-dot ${conv.unread ? "visible" : ""}"></span>
          ${avatarMarkup(conv)}
          <span class="chat-meta">
            <span class="chat-row">
              <span class="chat-name">${escapeHtml(name)}</span>
              <span class="chat-time">${escapeHtml(shortTime(conv.lastAt))}</span>
            </span>
            <span class="chat-preview">${escapeHtml(preview)}</span>
          </span>
        </button>
      `;
    })
    .join("");

  bindAvatarImageFallbacks(nav);

  nav.querySelectorAll(".chat-item").forEach((btn) => {
    btn.addEventListener("click", () => void selectConversation(btn.dataset.conv));
  });
}

function renderMain() {
  const main = document.getElementById("main-pane");
  if (!main) return;
  const conv = getSelectedConversation();
  if (!conv) {
    main.innerHTML = `
      <div class="empty-state">
        ${
          !state.sidebarOpen
            ? `<button id="btn-show-sidebar-empty" class="icon-btn empty-toggle" type="button" title="${escapeHtml(t("showSidebar"))}" aria-label="${escapeHtml(t("showSidebar"))}">${ICONS.panelClose}</button>`
            : ""
        }
        <div class="empty-badge"><img src="/assets/logo.png" alt="micaGO" /></div>
        <p class="empty-title">${escapeHtml(t("selectConversation"))}</p>
      </div>
    `;
    const btn = document.getElementById("btn-show-sidebar-empty");
    if (btn) {
      btn.addEventListener("click", () => {
        state.sidebarOpen = true;
        renderShellClasses();
        renderMain();
      });
    }
    return;
  }

  main.innerHTML = `
    <header id="conv-header" class="conv-header"></header>
    <div id="chat-search-mount"></div>
    <div class="conv-body">
      <div class="conv-column">
        <div class="messages-wrap">
          <div id="messages-scroll" class="messages"></div>
          <button id="btn-scroll-bottom" class="scroll-bottom-btn hidden" type="button" title="${escapeHtml(t("scrollToBottom"))}" aria-label="${escapeHtml(t("scrollToBottom"))}">${ICONS.arrowDown}<span id="scroll-bottom-badge" class="scroll-bottom-badge hidden"></span></button>
        </div>
        <div id="composer-mount"></div>
      </div>
      <div id="drawer-mount"></div>
    </div>
    <div id="drop-overlay-mount"></div>
  `;

  const scrollEl = document.getElementById("messages-scroll");
  scrollEl.addEventListener("scroll", () => {
    const dist = scrollEl.scrollHeight - scrollEl.scrollTop - scrollEl.clientHeight;
    if (dist < 80 && state.unreadBelow > 0) {
      state.unreadBelow = 0;
    }
    const shouldShow = dist > 260 || state.unreadBelow > 0;
    if (shouldShow !== state.showScrollBottom || state.unreadBelow === 0) {
      state.showScrollBottom = dist > 260;
      syncScrollBottomBtn();
    }
    if (!state.restoringScroll) {
      if (scrollSaveTimer) clearTimeout(scrollSaveTimer);
      scrollSaveTimer = setTimeout(() => saveCurrentScrollAnchor(), 180);
      if (scrollEl.scrollTop <= 180) {
        const conv = getSelectedConversation();
        if (conv) {
          const cur = state.cursors.get(conv.key);
          if (cur?.hasMore && !cur.loading && !hasReachedAutoHistoryLimit(conv.key)) {
            void loadHistory(conv, cur.nextCursor, { manual: false });
          }
        }
      }
    }
  });
  document.getElementById("btn-scroll-bottom").addEventListener("click", () => scrollMessagesToBottom(true));

  main.ondragenter = (e) => {
    const route = getActiveSendRoute(getSelectedConversation());
    if (!route?.canSendAttachments) return;
    e.preventDefault();
    state.dragDepth++;
    renderDropOverlay();
  };
  main.ondragover = (e) => {
    const route = getActiveSendRoute(getSelectedConversation());
    if (!route?.canSendAttachments) return;
    e.preventDefault();
  };
  main.ondragleave = () => {
    state.dragDepth = Math.max(0, state.dragDepth - 1);
    renderDropOverlay();
  };
  main.ondrop = (e) => {
    const route = getActiveSendRoute(getSelectedConversation());
    if (!route?.canSendAttachments) return;
    e.preventDefault();
    state.dragDepth = 0;
    renderDropOverlay();
    if (e.dataTransfer?.files?.length) {
      addDraftFiles(e.dataTransfer.files);
      renderComposer();
    }
  };

  renderMainHeader();
  renderChatSearchPanel();
  renderMessages();
  renderComposer();
  renderDrawer();
}

function renderDropOverlay() {
  const mount = document.getElementById("drop-overlay-mount");
  if (!mount) return;
  mount.innerHTML =
    state.dragDepth > 0
      ? `<div class="drop-overlay">${ICONS.upload}<span>${escapeHtml(t("dropToAttach"))}</span></div>`
      : "";
}

function renderMainHeader() {
  const header = document.getElementById("conv-header");
  const conv = getSelectedConversation();
  if (!header || !conv) return;
  const route = getActiveSendRoute(conv) || conv.primary;
  const showBack = !state.sidebarOpen || !isDesktop();
  const svc = (route.effectiveService || "").toLowerCase();
  const svcDot = svc === "imessage" || svc === "sms" ? `<span class="service-dot ${svc}"></span>` : "";

  let subHtml = "";
  if (conv.isGroup) {
    subHtml = `<p class="conv-sub"><span>${escapeHtml(t("membersCount", { n: (conv.primary.participants || []).length }))}</span></p>`;
  } else if (conv.routes.length > 1) {
    subHtml = `<div class="conv-sub">${svcDot}<select id="route-select" class="header-route-select" aria-label="${escapeHtml(t("switchRoute"))}">${conv.routes
      .map(
        (r) =>
          `<option value="${escapeHtml(r.guid)}" ${r.guid === route.guid ? "selected" : ""}>${escapeHtml(routeShortLabel(r))}</option>`,
      )
      .join("")}</select></div>`;
  } else {
    const svcText = svc === "imessage" ? "iMessage" : svc === "sms" ? t("sms") : "";
    if (svcText) {
      subHtml = `<p class="conv-sub">${svcDot}<span>${escapeHtml(svcText)}</span></p>`;
    }
  }

  header.innerHTML = `
    <div class="conv-header-left">
      ${
        showBack
          ? `<button id="btn-show-sidebar" class="icon-btn" type="button" title="${escapeHtml(t("backToChats"))}" aria-label="${escapeHtml(t("backToChats"))}">${
              isDesktop() ? ICONS.panelClose : ICONS.back
            }</button>`
          : ""
      }
      ${avatarMarkup(conv, "sm")}
      <div class="conv-title-wrap">
        <h2 class="conv-title">${escapeHtml(convDisplayName(conv))}</h2>
        ${subHtml}
      </div>
    </div>
    <div class="conv-header-right">
      <button id="btn-chat-search" class="icon-btn ${state.chatSearchOpen ? "active" : ""}" type="button" title="${escapeHtml(t("searchChat"))}" aria-label="${escapeHtml(t("searchChat"))}">${ICONS.search}</button>
      <button id="btn-chat-media" class="icon-btn ${state.drawerOpen ? "active" : ""}" type="button" title="${escapeHtml(t("mediaFilesLinks"))}" aria-label="${escapeHtml(t("mediaFilesLinks"))}">${ICONS.media}</button>
    </div>
  `;

  bindAvatarImageFallbacks(header);
  bindRouteSelect(conv);

  const backBtn = document.getElementById("btn-show-sidebar");
  if (backBtn) {
    backBtn.addEventListener("click", () => {
      state.sidebarOpen = true;
      renderShellClasses();
      renderMainHeader();
    });
  }
  document.getElementById("btn-chat-search").addEventListener("click", () => {
    state.chatSearchOpen = !state.chatSearchOpen;
    if (!state.chatSearchOpen) {
      state.chatSearchQuery = "";
      state.chatSearchResults = [];
    }
    renderMainHeader();
    renderChatSearchPanel();
    if (state.chatSearchOpen) {
      document.getElementById("in-chat-search-input")?.focus();
    }
  });
  document.getElementById("btn-chat-media").addEventListener("click", () => {
    state.drawerOpen = !state.drawerOpen;
    renderMainHeader();
    if (state.drawerOpen) {
      void loadDrawerMedia(state.drawerKind, false);
    } else {
      renderDrawer();
    }
  });
}

function renderChatSearchPanel() {
  const mount = document.getElementById("chat-search-mount");
  if (!mount) return;
  if (!state.chatSearchOpen) {
    mount.innerHTML = "";
    return;
  }
  const conv = getSelectedConversation();
  mount.innerHTML = `
    <div class="chat-search-panel">
      <div class="chat-search-row">
        <div class="search-box">
          <span class="search-icon">${ICONS.search}</span>
          <input id="in-chat-search-input" class="search-input" type="text" placeholder="${escapeHtml(t("inChatSearchPlaceholder"))}" value="${escapeHtml(state.chatSearchQuery)}" />
        </div>
        <button id="btn-close-chat-search" class="icon-btn" type="button" title="${escapeHtml(t("closeSearch"))}" aria-label="${escapeHtml(t("closeSearch"))}">${ICONS.x}</button>
      </div>
      ${
        state.chatSearchLoading
          ? `<div class="list-empty" style="padding:10px;">${escapeHtml(t("searching"))}</div>`
          : state.chatSearchQuery.trim() && state.chatSearchResults.length === 0
            ? `<div class="list-empty" style="padding:10px;">${escapeHtml(t("noSearchMatches"))}</div>`
            : state.chatSearchResults.length > 0
              ? `<div class="chat-search-results">${state.chatSearchResults
                  .map((m) => {
                    const who = m.isFromMe ? t("you") : resolveHandle(m.handle?.id || "");
                    const body = previewTextForMessage(m) || t("msgPlaceholder");
                    return `
                      <button class="search-hit" type="button" data-hit="${escapeHtml(m.guid)}">
                        <span class="search-hit-top"><span>${escapeHtml(who)}</span><span>${escapeHtml(shortTime(m.dateCreated))}</span></span>
                        <span class="search-hit-text">${escapeHtml(body)}</span>
                      </button>
                    `;
                  })
                  .join("")}</div>`
              : ""
      }
    </div>
  `;

  const input = document.getElementById("in-chat-search-input");
  input.addEventListener("input", () => {
    const val = input.value;
    state.chatSearchQuery = val;
    if (searchDebounceTimer) clearTimeout(searchDebounceTimer);
    searchDebounceTimer = setTimeout(() => void runInChatSearch(val), 280);
  });
  input.addEventListener("keydown", (e) => {
    if (e.key === "Enter") {
      e.preventDefault();
      if (searchDebounceTimer) clearTimeout(searchDebounceTimer);
      void runInChatSearch(input.value);
    } else if (e.key === "Escape") {
      state.chatSearchOpen = false;
      renderMainHeader();
      renderChatSearchPanel();
    }
  });
  document.getElementById("btn-close-chat-search").addEventListener("click", () => {
    state.chatSearchOpen = false;
    state.chatSearchQuery = "";
    state.chatSearchResults = [];
    renderMainHeader();
    renderChatSearchPanel();
  });
  mount.querySelectorAll(".search-hit").forEach((btn) => {
    btn.addEventListener("click", () => {
      if (conv) void locateMessageInConversation(conv, btn.dataset.hit);
    });
  });
}

function renderDrawer() {
  const mount = document.getElementById("drawer-mount");
  if (!mount) return;
  if (!state.drawerOpen) {
    mount.innerHTML = "";
    return;
  }
  const conv = getSelectedConversation();
  const kind = state.drawerKind;
  let contentHtml = "";

  if (state.drawerLoading && state.drawerItems.length === 0) {
    contentHtml = `<div class="list-empty">${escapeHtml(t("loading"))}</div>`;
  } else if (state.drawerItems.length === 0) {
    contentHtml = `<div class="list-empty">${escapeHtml(t("noContent"))}</div>`;
  } else if (kind === "media") {
    const tiles = [];
    for (const msg of state.drawerItems) {
      for (const att of msg.attachments || []) {
        const mime = (att.mimeType || "").toLowerCase();
        const isImg = att.isPreviewableImage || mime.startsWith("image/");
        const isVid = mime.startsWith("video/");
        if (!isImg && !isVid) continue;
        const previewUrl = `/api/attachments/${encodeURIComponent(att.guid)}/preview`;
        const thumbUrl = `${previewUrl}?thumbnail=1`;
        const downloadUrl = `/api/attachments/${encodeURIComponent(att.guid)}`;
        const fullSrc = att.needsPreviewConversion ? previewUrl : downloadUrl;
        const name = att.transferName || att.filename || "media";
        tiles.push({
          isVid,
          thumbUrl,
          previewUrl,
          fullSrc,
          downloadUrl,
          name,
          msgGuid: msg.guid,
        });
      }
    }
    if (tiles.length === 0) {
      contentHtml = `<div class="list-empty">${escapeHtml(t("noMedia"))}</div>`;
    } else {
      contentHtml = `<div class="media-grid">${tiles
        .map(
          (tItem, i) => `
          <button class="media-tile" type="button" data-tile-idx="${i}" data-msg="${escapeHtml(tItem.msgGuid)}" data-vid="${tItem.isVid ? "1" : "0"}">
            ${
              tItem.isVid
                ? `<span class="media-tile-badge">${escapeHtml(t("videoBadge"))}</span>`
                : `<img src="${tItem.thumbUrl}" alt="${escapeHtml(tItem.name)}" loading="lazy" decoding="async" />`
            }
          </button>
        `,
        )
        .join("")}</div>`;
    }
  } else if (kind === "files") {
    const rows = [];
    for (const msg of state.drawerItems) {
      for (const att of msg.attachments || []) {
        const name = att.transferName || att.filename || t("attachment");
        const downloadUrl = `/api/attachments/${encodeURIComponent(att.guid)}`;
        rows.push(`
          <div class="drawer-row-card">
            <span class="att-file-badge">${escapeHtml(fileExtBadge(name))}</span>
            <a class="drawer-row-meta" href="${downloadUrl}" download="${escapeHtml(name)}" style="text-decoration:none;color:inherit;">
              <span class="drawer-row-title">${escapeHtml(name)}</span>
              <span class="drawer-row-sub">${escapeHtml([formatBytes(att.totalBytes), shortTime(msg.dateCreated)].filter(Boolean).join(" · "))}</span>
            </a>
            <button class="drawer-locate-btn" type="button" data-locate="${escapeHtml(msg.guid)}">${escapeHtml(t("locate"))}</button>
          </div>
        `);
      }
    }
    contentHtml = rows.length ? rows.join("") : `<div class="list-empty">${escapeHtml(t("noFiles"))}</div>`;
  } else {
    const rows = state.drawerItems
      .map((msg) => {
        const url = extractFirstUrl(msg.text);
        if (!url) return "";
        return `
          <div class="drawer-row-card">
            <span class="att-file-badge">${ICONS.link}</span>
            <a class="drawer-row-meta" href="${escapeHtml(url)}" target="_blank" rel="noopener noreferrer" style="text-decoration:none;color:inherit;">
              <span class="drawer-row-title">${escapeHtml(url)}</span>
              <span class="drawer-row-sub">${escapeHtml(shortTime(msg.dateCreated))}</span>
            </a>
            <button class="drawer-locate-btn" type="button" data-locate="${escapeHtml(msg.guid)}">${escapeHtml(t("locate"))}</button>
          </div>
        `;
      })
      .filter(Boolean);
    contentHtml = rows.length ? rows.join("") : `<div class="list-empty">${escapeHtml(t("noLinks"))}</div>`;
  }

  if (state.drawerHasMore) {
    contentHtml += `<button id="btn-drawer-more" class="load-older" type="button" ${state.drawerLoading ? "disabled" : ""}>${
      escapeHtml(state.drawerLoading ? t("loading") : t("loadMore"))
    }</button>`;
  }

  const heroSub = conv
    ? conv.isGroup
      ? t("groupMembers", { n: conv.primary.participants?.length || 0 })
      : conv.routes.map(routeShortLabel).join(" · ")
    : "";

  mount.innerHTML = `
    <aside class="media-drawer">
      ${
        conv
          ? `<div class="drawer-hero">
              <button id="btn-close-drawer" class="icon-btn drawer-close-btn" type="button" title="${escapeHtml(t("close"))}" aria-label="${escapeHtml(t("close"))}">${ICONS.x}</button>
              ${avatarMarkup(conv, "avatar-drawer")}
              <div class="drawer-hero-name">${escapeHtml(convDisplayName(conv))}</div>
              ${heroSub ? `<div class="drawer-hero-sub">${escapeHtml(heroSub)}</div>` : ""}
            </div>`
          : `<div class="drawer-header"><button id="btn-close-drawer" class="icon-btn" type="button" title="${escapeHtml(t("close"))}" aria-label="${escapeHtml(t("close"))}">${ICONS.x}</button></div>`
      }
      <div class="drawer-header">
        <div class="drawer-tabs">
          <button type="button" class="filter-tab ${kind === "media" ? "active" : ""}" data-dkind="media">${escapeHtml(t("tabMedia"))}</button>
          <button type="button" class="filter-tab ${kind === "files" ? "active" : ""}" data-dkind="files">${escapeHtml(t("tabFiles"))}</button>
          <button type="button" class="filter-tab ${kind === "links" ? "active" : ""}" data-dkind="links">${escapeHtml(t("tabLinks"))}</button>
        </div>
      </div>
      <div class="drawer-content">${contentHtml}</div>
    </aside>
  `;
  bindAvatarImageFallbacks(mount);

  mount.querySelectorAll("[data-dkind]").forEach((btn) => {
    btn.addEventListener("click", () => void loadDrawerMedia(btn.dataset.dkind, false));
  });
  document.getElementById("btn-close-drawer").addEventListener("click", () => {
    state.drawerOpen = false;
    renderMainHeader();
    renderDrawer();
  });
  document.getElementById("btn-drawer-more")?.addEventListener("click", () => {
    void loadDrawerMedia(state.drawerKind, true);
  });
  mount.querySelectorAll("[data-locate]").forEach((btn) => {
    btn.addEventListener("click", () => {
      if (conv) void locateMessageInConversation(conv, btn.dataset.locate);
    });
  });

  if (kind === "media") {
    const galleryItems = [];
    const tileIndexToGallery = new Map();
    let tileIdx = 0;
    for (const msg of state.drawerItems) {
      for (const att of msg.attachments || []) {
        const mime = (att.mimeType || "").toLowerCase();
        const isImg = att.isPreviewableImage || mime.startsWith("image/");
        const isVid = mime.startsWith("video/");
        if (!isImg && !isVid) continue;
        if (isImg) {
          const previewUrl = `/api/attachments/${encodeURIComponent(att.guid)}/preview`;
          const downloadUrl = `/api/attachments/${encodeURIComponent(att.guid)}`;
          tileIndexToGallery.set(tileIdx, galleryItems.length);
          galleryItems.push({
            url: att.needsPreviewConversion ? previewUrl : downloadUrl,
            downloadUrl,
            name: att.transferName || att.filename || "image",
          });
        }
        tileIdx++;
      }
    }
    mount.querySelectorAll(".media-tile").forEach((btn) => {
      btn.addEventListener("click", () => {
        if (btn.dataset.vid === "1") {
          if (conv) void locateMessageInConversation(conv, btn.dataset.msg);
          return;
        }
        const gIdx = tileIndexToGallery.get(Number(btn.dataset.tileIdx));
        if (gIdx !== undefined) {
          state.lightbox = { items: galleryItems, index: gIdx };
          renderLightbox();
        }
      });
    });
  }
}

function renderAttachmentHtml(att) {
  const mime = (att.mimeType || "").toLowerCase();
  const name = att.transferName || att.filename || t("attachment");
  const downloadUrl = `/api/attachments/${encodeURIComponent(att.guid)}`;
  const previewUrl = `/api/attachments/${encodeURIComponent(att.guid)}/preview`;
  const playableUrl = `/api/attachments/${encodeURIComponent(att.guid)}/playable`;

  if (att.isSticker) {
    const fullSrc = att.needsPreviewConversion ? previewUrl : downloadUrl;
    return `<img class="att-sticker" src="${previewUrl}" data-full="${fullSrc}" data-download="${downloadUrl}" data-name="${escapeHtml(name)}" alt="${escapeHtml(name)}" loading="lazy" />`;
  }
  if (att.isPreviewableImage || mime.startsWith("image/")) {
    const fullSrc = att.needsPreviewConversion ? previewUrl : downloadUrl;
    return `<img class="att-img" src="${previewUrl}" data-full="${fullSrc}" data-download="${downloadUrl}" data-name="${escapeHtml(name)}" alt="${escapeHtml(name)}" loading="lazy" />`;
  }
  if (att.isVoiceMessage || mime.startsWith("audio/")) {
    return `<audio class="att-audio" controls preload="none" src="${playableUrl}"></audio>`;
  }
  if (mime.startsWith("video/")) {
    return `<video class="att-video" controls preload="metadata" src="${playableUrl}"></video>`;
  }
  const size = formatBytes(att.totalBytes);
  return `
    <a class="att-file-card" href="${downloadUrl}" download="${escapeHtml(name)}">
      <span class="att-file-badge">${escapeHtml(fileExtBadge(name))}</span>
      <span class="att-file-info">
        <span class="att-file-name">${escapeHtml(name)}</span>
        <span class="att-file-size">${escapeHtml(size || t("clickToDownload"))}</span>
      </span>
      ${ICONS.download}
    </a>
  `;
}

function renderMessages() {
  const box = document.getElementById("messages-scroll");
  const conv = getSelectedConversation();
  if (!box || !conv) return;

  const raw = state.messagesByConv.get(conv.key) || [];
  const cur = state.cursors.get(conv.key) || { nextCursor: "", hasMore: false, loading: false };
  const routeServiceByGuid = new Map(conv.routes.map((r) => [r.guid, (r.effectiveService || "").toLowerCase()]));
  const { visible, reactionsByTarget, byGuid } = buildRenderModel(raw);

  if (cur.loading && visible.length === 0) {
    box.innerHTML = `<div class="list-empty" style="margin:auto;">${escapeHtml(t("loadingMessages"))}</div>`;
    return;
  }

  let html = "";
  if (cur.hasMore) {
    if (cur.loading) {
      html += `<div class="load-older-status">${escapeHtml(t("loadingOlder"))}</div>`;
    } else if (hasReachedAutoHistoryLimit(conv.key)) {
      html += `<button id="btn-load-older" class="load-older" type="button">${escapeHtml(t("loadMore"))}</button>`;
    }
  }

  let lastDividerTs = 0;
  let lastOwnIdx = -1;
  for (let i = visible.length - 1; i >= 0; i--) {
    if (visible[i].isFromMe && !isSystemMessage(visible[i])) {
      lastOwnIdx = i;
      break;
    }
  }

  const GROUP_WINDOW_MS = 3 * 60 * 1000;
  const DIVIDER_WINDOW_MS = 15 * 60 * 1000;

  visible.forEach((msg, idx) => {
    const ts = msg.dateCreated || 0;
    const prev = idx > 0 ? visible[idx - 1] : null;
    const next = idx < visible.length - 1 ? visible[idx + 1] : null;

    const showDivider = Boolean(ts && (!lastDividerTs || ts - lastDividerTs > DIVIDER_WINDOW_MS));
    if (showDivider) {
      html += `<div class="time-sep">${escapeHtml(dividerTime(ts))}</div>`;
      lastDividerTs = ts;
    }

    if (msg._standaloneReaction) {
      html += `<div class="system-pill reaction-standalone" data-guid="${escapeHtml(msg.guid)}">${escapeHtml(msg._standaloneReaction)}</div>`;
      return;
    }

    if (isSystemMessage(msg)) {
      const baseLabel = systemMessageLabel(msg);
      const label =
        msg._mergedSystemCount > 1
          ? t("sysMergedMore", { label: baseLabel, n: msg._mergedSystemCount - 1 })
          : baseLabel;
      html += `<div class="system-pill" data-guid="${escapeHtml(msg.guid)}">${escapeHtml(label)}</div>`;
      return;
    }

    const samePrev =
      !showDivider &&
      prev &&
      !isSystemMessage(prev) &&
      senderKey(prev) === senderKey(msg) &&
      Math.abs(ts - (prev.dateCreated || 0)) <= GROUP_WINDOW_MS;

    const nextHasDivider =
      next &&
      (next.dateCreated || 0) > 0 &&
      (next.dateCreated || 0) - lastDividerTs > DIVIDER_WINDOW_MS;

    const sameNext =
      next &&
      !isSystemMessage(next) &&
      !nextHasDivider &&
      senderKey(next) === senderKey(msg) &&
      Math.abs((next.dateCreated || 0) - ts) <= GROUP_WINDOW_MS;

    let grpClass = "grp-single";
    if (samePrev && sameNext) grpClass = "grp-mid";
    else if (samePrev) grpClass = "grp-last";
    else if (sameNext) grpClass = "grp-first";

    const msgSvc = (msg.serviceCategory || routeServiceByGuid.get(msg.chatGuid) || conv.primary.effectiveService || "").toLowerCase();
    const isSms = msgSvc === "sms";

    const side = msg.isFromMe ? "out" : "in";
    const showSender = conv.isGroup && !msg.isFromMe && !samePrev;
    const senderName = showSender ? resolveHandle(msg.handle?.id || "") : "";
    const text = msg.isRetracted ? t("retracted") : cleanText(msg.text);
    const hasAtt = !msg.isRetracted && Array.isArray(msg.attachments) && msg.attachments.length > 0;
    const mediaOnly = isMediaOnlyMessage(msg, text);
    const jumboCount = !msg.isRetracted && !hasAtt && !msg.threadOriginatorGuid ? jumboEmojiCount(text) : 0;
    const jumboEmoji = jumboCount > 0;
    const hasTail = !sameNext && !msg.isRetracted && !jumboEmoji;

    const quoteTarget = msg.threadOriginatorGuid ? byGuid.get(msg.threadOriginatorGuid) : null;
    const quotePreview = quoteTarget
      ? cleanText(quoteTarget.text) || (quoteTarget.attachments?.length ? t("attBracket") : "")
      : "";
    const quoteSender = quoteTarget
      ? quoteTarget.isFromMe
        ? t("you")
        : resolveHandle(quoteTarget.handle?.id || "")
      : "";

    const reactions = reactionsByTarget.get(msg.guid);
    const hasReactions = Boolean(reactions && reactions.size > 0);
    const attHtml = hasAtt
      ? `<div class="att-stack">${msg.attachments.map(renderAttachmentHtml).join("")}</div>`
      : "";

    const effectLabel =
      prefs.showEffectHints && !msg.isRetracted && msg.expressiveSendStyleId
        ? effectLabelFor(msg.expressiveSendStyleId)
        : "";

    const footParts = [];
    if (msg._optimistic) {
      if (msg._sendState === "failed") footParts.push(t("statusFailed"));
      else if (msg._sendState === "unconfirmed") footParts.push(t("statusUnconfirmed"));
      else footParts.push(t("statusSending"));
    } else {
      if (msg.isEdited && !msg.isRetracted) footParts.push(t("statusEdited"));
      if (idx === lastOwnIdx) {
        if (msg.isRead || msg.dateRead) footParts.push(t("statusRead"));
        else if (msg.isDelivered || msg.dateDelivered) footParts.push(t("statusDelivered"));
      }
    }

    const rowClasses = [
      "msg-row",
      side,
      grpClass,
      samePrev ? "gap-tight" : "gap-group",
      hasTail ? "has-tail" : "",
      hasReactions ? "has-reactions" : "",
    ]
      .filter(Boolean)
      .join(" ");

    const bubbleClasses = [
      "bubble",
      isSms ? "sms" : "",
      mediaOnly ? "media-only" : "",
      jumboEmoji ? `jumbo-emoji jumbo-${jumboCount}` : "",
      msg.isRetracted ? "retracted" : "",
      msg._optimistic && msg._sendState !== "failed" ? "optimistic" : "",
      msg._sendState === "failed" ? "send-failed" : "",
      state.highlightedGuid === msg.guid ? "highlighted" : "",
    ]
      .filter(Boolean)
      .join(" ");

    const canCopy = !msg.isRetracted && Boolean(text);

    html += `
      <div class="${rowClasses}" data-guid="${escapeHtml(msg.guid)}">
        ${senderName ? `<div class="msg-sender">${escapeHtml(senderName)}</div>` : ""}
        <div class="bubble-line">
          <div class="bubble-shell">
            ${
              hasReactions
                ? `<div class="msg-reactions">${Array.from(reactions.values())
                    .map((r) => `<span class="reaction-pill" title="${escapeHtml(r.sender)}">${escapeHtml(r.emoji)}</span>`)
                    .join("")}</div>`
                : ""
            }
            <div class="${bubbleClasses}">
              ${
                quotePreview
                  ? `<button class="quote-btn" type="button" data-jump="${escapeHtml(msg.threadOriginatorGuid)}">
                      ${quoteSender ? `<span class="quote-sender">${escapeHtml(quoteSender)}</span>` : ""}
                      <span class="quote-text">${escapeHtml(quotePreview)}</span>
                    </button>`
                  : ""
              }
              ${attHtml}
              ${text ? `<div class="bubble-text">${linkifyText(text)}</div>` : ""}
            </div>
          </div>
          <div class="hover-actions">
            ${
              canCopy
                ? `<button class="copy-mini-btn" type="button" data-copy-guid="${escapeHtml(msg.guid)}" title="${escapeHtml(t("copyText"))}" aria-label="${escapeHtml(t("copyText"))}">${ICONS.copy}</button>`
                : ""
            }
            ${ts ? `<span class="hover-time">${escapeHtml(clockTime(ts))}</span>` : ""}
          </div>
        </div>
        ${effectLabel ? `<div class="msg-effect-hint">${escapeHtml(effectLabel)}</div>` : ""}
        ${
          footParts.length
            ? `<div class="msg-foot ${msg._sendState === "failed" ? "failed" : ""}">${escapeHtml(footParts.join(" · "))}${
                msg._sendState === "failed"
                  ? `<button class="msg-foot-action" type="button" data-dismiss-opt="${escapeHtml(msg.guid)}">${escapeHtml(t("remove"))}</button>`
                  : ""
              }</div>`
            : ""
        }
      </div>
    `;
  });

  if (visible.length === 0) {
    html += `<div class="list-empty" style="margin:auto;">${escapeHtml(t("noMessages"))}</div>`;
  }

  box.innerHTML = html;

  box.querySelectorAll("[data-dismiss-opt]").forEach((btn) => {
    btn.addEventListener("click", () => removeOptimisticMessage(conv.key, btn.dataset.dismissOpt));
  });

  document.getElementById("btn-load-older")?.addEventListener("click", () => {
    void loadHistory(conv, cur.nextCursor, { manual: true });
  });

  box.querySelectorAll(".quote-btn").forEach((btn) => {
    btn.addEventListener("click", () => void locateMessageInConversation(conv, btn.dataset.jump));
  });

  box.querySelectorAll(".copy-mini-btn").forEach((btn) => {
    btn.addEventListener("click", async () => {
      const m = byGuid.get(btn.dataset.copyGuid);
      const tText = m ? cleanText(m.text) : "";
      if (!tText) return;
      if (await copyTextToClipboard(tText)) {
        addToast(t("copied"));
      } else {
        addToast(t("copyFailed"), "error");
      }
    });
  });

  // Collect all clickable images/stickers in the thread for gallery lightbox navigation
  const imgNodes = Array.from(box.querySelectorAll(".att-img, .att-sticker"));
  const galleryItems = imgNodes.map((img) => ({
    url: img.dataset.full || img.src,
    downloadUrl: img.dataset.download || img.src,
    name: img.dataset.name || "image",
  }));
  imgNodes.forEach((img, index) => {
    img.addEventListener("click", () => {
      state.lightbox = { items: galleryItems, index };
      renderLightbox();
    });
  });
}

function renderComposer() {
  const mount = document.getElementById("composer-mount");
  const conv = getSelectedConversation();
  const route = getActiveSendRoute(conv);
  if (!mount || !conv || !route) return;

  if (!route.canSendText && !route.canSendAttachments) {
    mount.innerHTML = `<footer class="composer readonly">${escapeHtml(t("readonlyRoute"))}</footer>`;
    return;
  }

  const isSms = (route.effectiveService || "").toLowerCase() === "sms";
  const canSend = !state.sending && (state.draftText.trim() !== "" || state.draftFiles.length > 0);

  const stripHtml =
    state.draftFiles.length > 0
      ? `<div class="composer-attachments-strip">
          ${state.draftFiles
            .map(
              (item) => `
              <div class="composer-att-chip">
                ${
                  item.previewUrl
                    ? `<img class="composer-thumb" src="${item.previewUrl}" alt="" />`
                    : `<span class="att-file-badge">${escapeHtml(fileExtBadge(item.file.name))}</span>`
                }
                <div class="composer-file-meta">
                  <span class="composer-file-name">${escapeHtml(item.file.name)}</span>
                  <span class="composer-file-size">${escapeHtml(formatBytes(item.file.size))}</span>
                </div>
                <button class="composer-att-remove" type="button" data-rm-draft="${item.id}" aria-label="${escapeHtml(t("removeAttachment"))}">${ICONS.x}</button>
              </div>
            `,
            )
            .join("")}
        </div>`
      : "";

  mount.innerHTML = `
    <footer class="composer">
      ${stripHtml}
      <form id="composer-form" class="composer-pill">
        ${
          route.canSendAttachments
            ? `<label class="attach-btn" title="${escapeHtml(t("addAttachment"))}" aria-label="${escapeHtml(t("addAttachment"))}">
                ${ICONS.plus}
                <input id="composer-file" type="file" multiple hidden />
              </label>`
            : ""
        }
        <textarea
          id="composer-textarea"
          class="composer-input"
          rows="1"
          placeholder="${escapeHtml(isSms ? t("sms") : "iMessage")}"
          ${state.sending ? "disabled" : ""}
        >${escapeHtml(state.draftText)}</textarea>
        <button id="btn-send" class="send-btn ${isSms ? "sms" : ""}" type="submit" title="${escapeHtml(t("send"))}" aria-label="${escapeHtml(t("send"))}" ${
          canSend ? "" : "disabled"
        }>${ICONS.send}</button>
      </form>
    </footer>
  `;

  const form = document.getElementById("composer-form");
  const textarea = document.getElementById("composer-textarea");
  const fileInput = document.getElementById("composer-file");
  const sendBtn = document.getElementById("btn-send");

  function syncSendBtn() {
    sendBtn.disabled = state.sending || (state.draftText.trim() === "" && state.draftFiles.length === 0);
  }

  textarea.addEventListener("input", () => {
    state.draftText = textarea.value;
    textarea.style.height = "auto";
    textarea.style.height = `${Math.min(textarea.scrollHeight, 132)}px`;
    syncSendBtn();
  });

  textarea.addEventListener("keydown", (e) => {
    if (e.key !== "Enter" || e.isComposing) return;
    if (prefs.sendKey === "mod-enter") {
      if (e.metaKey || e.ctrlKey) {
        e.preventDefault();
        void sendCurrentMessage();
      }
    } else if (!e.shiftKey) {
      e.preventDefault();
      void sendCurrentMessage();
    }
  });

  textarea.addEventListener("paste", (e) => {
    if (!route.canSendAttachments) return;
    const files = Array.from(e.clipboardData?.items || [])
      .filter((i) => i.kind === "file")
      .map((i) => i.getAsFile())
      .filter(Boolean);
    if (files.length > 0) {
      e.preventDefault();
      addDraftFiles(files);
      renderComposer();
    }
  });

  if (fileInput) {
    fileInput.addEventListener("change", () => {
      if (fileInput.files?.length) {
        addDraftFiles(fileInput.files);
        renderComposer();
      }
    });
  }

  mount.querySelectorAll("[data-rm-draft]").forEach((btn) => {
    btn.addEventListener("click", () => {
      removeDraftFile(Number(btn.dataset.rmDraft));
      renderComposer();
    });
  });

  form.addEventListener("submit", (e) => {
    e.preventDefault();
    void sendCurrentMessage();
  });
}

function bindRouteSelect(conv) {
  const sel = document.getElementById("route-select");
  if (!sel) return;
  sel.addEventListener("change", () => {
    state.activeRouteByConv.set(conv.key, sel.value);
    renderMainHeader();
    renderComposer();
  });
}

function renderLightbox() {
  const mount = document.getElementById("lightbox-root");
  if (!mount) return;
  if (!state.lightbox || !state.lightbox.items?.length) {
    mount.innerHTML = "";
    return;
  }
  const { items, index } = state.lightbox;
  const item = items[index] || items[0];
  const hasMultiple = items.length > 1;

  mount.innerHTML = `
    <div class="lightbox" id="lightbox-overlay">
      ${hasMultiple ? `<div class="lightbox-counter">${index + 1} / ${items.length}</div>` : ""}
      <div class="lightbox-toolbar">
        <a class="lightbox-btn" href="${escapeHtml(item.downloadUrl)}" download="${escapeHtml(item.name)}" title="${escapeHtml(t("downloadOriginal"))}" aria-label="${escapeHtml(t("downloadOriginal"))}">${ICONS.download}</a>
        <button class="lightbox-btn" id="lightbox-close" type="button" title="${escapeHtml(t("close"))}" aria-label="${escapeHtml(t("close"))}">${ICONS.closeLg}</button>
      </div>
      ${
        hasMultiple && index > 0
          ? `<button class="lightbox-nav prev" id="lightbox-prev" type="button" aria-label="${escapeHtml(t("prevImage"))}">${ICONS.chevronLeft}</button>`
          : ""
      }
      <img src="${escapeHtml(item.url)}" alt="${escapeHtml(item.name)}" />
      ${
        hasMultiple && index < items.length - 1
          ? `<button class="lightbox-nav next" id="lightbox-next" type="button" aria-label="${escapeHtml(t("nextImage"))}">${ICONS.chevronRight}</button>`
          : ""
      }
    </div>
  `;
  const close = () => {
    state.lightbox = null;
    renderLightbox();
  };
  document.getElementById("lightbox-close").addEventListener("click", close);
  document.getElementById("lightbox-overlay").addEventListener("click", (e) => {
    if (e.target.id === "lightbox-overlay") close();
  });
  document.getElementById("lightbox-prev")?.addEventListener("click", (e) => {
    e.stopPropagation();
    stepLightbox(-1);
  });
  document.getElementById("lightbox-next")?.addEventListener("click", (e) => {
    e.stopPropagation();
    stepLightbox(1);
  });
}

function stepLightbox(delta) {
  if (!state.lightbox) return;
  const next = state.lightbox.index + delta;
  if (next < 0 || next >= state.lightbox.items.length) return;
  state.lightbox = { ...state.lightbox, index: next };
  renderLightbox();
}

function renderToasts() {
  const mount = document.getElementById("toasts-root");
  if (!mount) return;
  mount.innerHTML = state.toasts
    .map((t) => `<div class="toast ${t.kind === "error" ? "error" : ""}">${escapeHtml(t.text)}</div>`)
    .join("");
}

const HIDDEN_CHATS_PAGE_SIZE = 10;

function renderSettingsModal() {
  const mount = document.getElementById("settings-root");
  if (!mount) return;
  if (!state.settingsOpen) {
    mount.innerHTML = "";
    return;
  }

  const prevScroll = mount.querySelector(".modal-body")?.scrollTop || 0;
  const notifSupported = typeof Notification !== "undefined";
  const notifPermission = notifSupported ? Notification.permission : "unsupported";
  const notifEffectiveOn = prefs.notifications && notifPermission === "granted";
  const hiddenEntries = getHiddenChatEntries();
  const hiddenTotalPages = Math.max(1, Math.ceil(hiddenEntries.length / HIDDEN_CHATS_PAGE_SIZE));
  state.hiddenChatsPage = Math.min(Math.max(1, state.hiddenChatsPage || 1), hiddenTotalPages);
  const hiddenPageStart = (state.hiddenChatsPage - 1) * HIDDEN_CHATS_PAGE_SIZE;
  const hiddenPageItems = hiddenEntries.slice(hiddenPageStart, hiddenPageStart + HIDDEN_CHATS_PAGE_SIZE);
  const verClean = (state.serverVersion || "").replace(/^v/i, "");
  const verDisplay = verClean
    ? state.serverBuild > 0
      ? `v${verClean} (${state.serverBuild})`
      : `v${verClean}`
    : "";
  const versionLine = [verDisplay, state.serverCodename].filter(Boolean).join(" ");

  mount.innerHTML = `
    <div id="settings-backdrop" class="modal-backdrop" role="dialog" aria-modal="true" aria-labelledby="settings-modal-title">
      <div class="modal-card settings-modal" id="settings-card">
        <div class="modal-header">
          <h2 id="settings-modal-title" class="modal-title">${escapeHtml(t("settingsTitle"))}</h2>
          <button id="btn-close-settings" class="icon-btn" type="button" title="${escapeHtml(t("close"))}" aria-label="${escapeHtml(t("close"))}">${ICONS.closeLg}</button>
        </div>
        <div class="modal-body">
          <div class="settings-section">
            <div class="settings-section-title">${escapeHtml(t("settingsAppearance"))}</div>
            <div class="settings-card">
              <div class="settings-row">
                <div class="settings-row-text">
                  <div class="settings-row-title">${escapeHtml(t("settingsTheme"))}</div>
                </div>
                <div class="segmented" role="group" aria-label="${escapeHtml(t("settingsTheme"))}">
                  <button type="button" class="seg-btn ${themeMode === "system" ? "active" : ""}" data-set-theme="system">${escapeHtml(t("themeSystem"))}</button>
                  <button type="button" class="seg-btn ${themeMode === "light" ? "active" : ""}" data-set-theme="light">${escapeHtml(t("themeLightShort"))}</button>
                  <button type="button" class="seg-btn ${themeMode === "dark" ? "active" : ""}" data-set-theme="dark">${escapeHtml(t("themeDarkShort"))}</button>
                </div>
              </div>
              <div class="settings-row">
                <div class="settings-row-text">
                  <div class="settings-row-title">${escapeHtml(t("settingsLanguage"))}</div>
                </div>
                <select id="settings-lang-select" class="settings-select" aria-label="${escapeHtml(t("settingsLanguage"))}">
                  <option value="auto" ${langMode === "auto" ? "selected" : ""}>${escapeHtml(t("langAuto"))}</option>
                  <option value="en" ${langMode === "en" ? "selected" : ""}>English</option>
                  <option value="zh-Hans" ${langMode === "zh-Hans" ? "selected" : ""}>简体中文</option>
                  <option value="zh-Hant" ${langMode === "zh-Hant" ? "selected" : ""}>繁體中文</option>
                </select>
              </div>
            </div>
          </div>

          <div class="settings-section">
            <div class="settings-section-title">${escapeHtml(t("settingsMessaging"))}</div>
            <div class="settings-card">
              <div class="settings-row">
                <div class="settings-row-text">
                  <div class="settings-row-title">${escapeHtml(t("settingsSendKey"))}</div>
                  <div class="settings-row-sub">${escapeHtml(prefs.sendKey === "mod-enter" ? t("sendKeyHintMod", { mod: MOD_KEY_LABEL }) : t("sendKeyHintEnter"))}</div>
                </div>
                <div class="segmented" role="group" aria-label="${escapeHtml(t("settingsSendKey"))}">
                  <button type="button" class="seg-btn ${prefs.sendKey === "enter" ? "active" : ""}" data-set-sendkey="enter">${escapeHtml(t("sendKeyEnter"))}</button>
                  <button type="button" class="seg-btn ${prefs.sendKey === "mod-enter" ? "active" : ""}" data-set-sendkey="mod-enter">${escapeHtml(t("sendKeyModEnter", { mod: MOD_KEY_LABEL }))}</button>
                </div>
              </div>
            </div>
          </div>

          <div class="settings-section">
            <div class="settings-section-title">${escapeHtml(t("settingsNotifications"))}</div>
            <div class="settings-card">
              <label class="settings-row clickable ${!notifSupported || notifPermission === "denied" ? "disabled" : ""}">
                <div class="settings-row-text">
                  <div class="settings-row-title">${escapeHtml(t("settingsBrowserNotify"))}</div>
                  <div class="settings-row-sub">${escapeHtml(
                    !notifSupported
                      ? t("notifyUnsupported")
                      : notifPermission === "denied"
                        ? t("notifyDenied")
                        : t("settingsBrowserNotifyBody"),
                  )}</div>
                </div>
                <input id="toggle-browser-notify" class="toggle-switch" type="checkbox" ${notifEffectiveOn ? "checked" : ""} ${!notifSupported || notifPermission === "denied" ? "disabled" : ""} />
              </label>
              <label class="settings-row clickable ${!notifEffectiveOn ? "disabled" : ""}">
                <div class="settings-row-text">
                  <div class="settings-row-title">${escapeHtml(t("settingsNotifyPreview"))}</div>
                  <div class="settings-row-sub">${escapeHtml(t("settingsNotifyPreviewBody"))}</div>
                </div>
                <input id="toggle-notify-preview" class="toggle-switch" type="checkbox" ${prefs.notificationPreview ? "checked" : ""} ${!notifEffectiveOn ? "disabled" : ""} />
              </label>
            </div>
          </div>

          <div class="settings-section">
            <div class="settings-section-title">${escapeHtml(t("settingsMessageDisplay"))}</div>
            <div class="settings-card">
              <label class="settings-row clickable">
                <div class="settings-row-text">
                  <div class="settings-row-title">${escapeHtml(t("settingsMergeSystem"))}</div>
                  <div class="settings-row-sub">${escapeHtml(t("settingsMergeSystemBody"))}</div>
                </div>
                <input id="toggle-merge-system" class="toggle-switch" type="checkbox" ${prefs.mergeConsecutiveSystem ? "checked" : ""} />
              </label>
              <label class="settings-row clickable">
                <div class="settings-row-text">
                  <div class="settings-row-title">${escapeHtml(t("settingsMergeTapbacks"))}</div>
                  <div class="settings-row-sub">${escapeHtml(t("settingsMergeTapbacksBody"))}</div>
                </div>
                <input id="toggle-merge-tapbacks" class="toggle-switch" type="checkbox" ${prefs.mergeTapbacks ? "checked" : ""} />
              </label>
              <label class="settings-row clickable">
                <div class="settings-row-text">
                  <div class="settings-row-title">${escapeHtml(t("settingsEffectHints"))}</div>
                  <div class="settings-row-sub">${escapeHtml(t("settingsEffectHintsBody"))}</div>
                </div>
                <input id="toggle-effect-hints" class="toggle-switch" type="checkbox" ${prefs.showEffectHints ? "checked" : ""} />
              </label>
            </div>
          </div>

          <div class="settings-section">
            <div class="settings-section-header-row">
              <div class="settings-section-title">${escapeHtml(t("settingsHiddenChats"))}${hiddenEntries.length > 0 ? ` (${hiddenEntries.length})` : ""}</div>
              ${
                hiddenEntries.length > 1
                  ? `<button id="btn-restore-all-hidden" class="settings-link-btn" type="button" ${state.restoringHidden ? "disabled" : ""}>${escapeHtml(t("restoreAll"))}</button>`
                  : ""
              }
            </div>
            <div class="settings-card">
              ${
                hiddenEntries.length === 0
                  ? `<div class="settings-empty">${escapeHtml(t("noHiddenChats"))}</div>`
                  : hiddenPageItems
                      .map(
                        (item) => `
                          <div class="settings-row">
                            <div class="settings-row-text">
                              <div class="settings-row-title">${escapeHtml(item.title)}</div>
                              ${item.subtitle && item.subtitle !== item.title ? `<div class="settings-row-sub">${escapeHtml(item.subtitle)}</div>` : ""}
                            </div>
                            <button type="button" class="settings-pill-btn" data-restore-chat="${escapeHtml(item.guid)}" ${state.restoringHidden ? "disabled" : ""}>${escapeHtml(t("restore"))}</button>
                          </div>
                        `,
                      )
                      .join("") +
                    (hiddenTotalPages > 1
                      ? `
                        <div class="settings-pager">
                          <button id="btn-hidden-prev" class="settings-pill-btn" type="button" ${state.hiddenChatsPage <= 1 ? "disabled" : ""}>${escapeHtml(t("prevPage"))}</button>
                          <span class="settings-pager-info">${escapeHtml(t("pageIndicator", { page: state.hiddenChatsPage, total: hiddenTotalPages }))}</span>
                          <button id="btn-hidden-next" class="settings-pill-btn" type="button" ${state.hiddenChatsPage >= hiddenTotalPages ? "disabled" : ""}>${escapeHtml(t("nextPage"))}</button>
                        </div>
                      `
                      : "")
              }
            </div>
          </div>

          <div class="settings-section">
            <div class="settings-section-title">${escapeHtml(t("settingsAbout"))}</div>
            <div class="settings-card">
              <div class="settings-about-head">
                <img class="settings-about-logo" src="/assets/logo.png" alt="micaGO" />
                <div class="settings-about-meta">
                  <div class="settings-about-name">micaGO</div>
                  ${versionLine ? `<div class="settings-about-version">${escapeHtml(versionLine)}</div>` : ""}
                </div>
              </div>
              <div class="settings-row">
                <div class="settings-row-text">
                  <div class="settings-row-title">${escapeHtml(t("viewOnGitHub"))}</div>
                </div>
                <a class="settings-ext-link" href="https://github.com/cinmou/micaGO" target="_blank" rel="noopener noreferrer">
                  <span>github.com/cinmou/micaGO</span>
                  ${ICONS.external}
                </a>
              </div>
            </div>
            <div class="settings-love-footer">Made with ❤️ for everyone.</div>
          </div>
        </div>
      </div>
    </div>
  `;

  document.getElementById("settings-backdrop")?.addEventListener("click", (e) => {
    if (e.target.id === "settings-backdrop") {
      state.settingsOpen = false;
      renderSettingsModal();
    }
  });
  document.getElementById("btn-close-settings")?.addEventListener("click", () => {
    state.settingsOpen = false;
    renderSettingsModal();
  });
  mount.querySelectorAll("[data-set-theme]").forEach((btn) => {
    btn.addEventListener("click", () => {
      applyThemeMode(btn.dataset.setTheme);
      renderSettingsModal();
    });
  });
  document.getElementById("settings-lang-select")?.addEventListener("change", (e) => {
    setLangMode(e.target.value);
  });
  mount.querySelectorAll("[data-set-sendkey]").forEach((btn) => {
    btn.addEventListener("click", () => {
      prefs.sendKey = btn.dataset.setSendkey === "mod-enter" ? "mod-enter" : "enter";
      savePrefs();
      renderSettingsModal();
    });
  });
  document.getElementById("toggle-browser-notify")?.addEventListener("change", async (e) => {
    const wantOn = e.target.checked;
    if (!wantOn) {
      prefs.notifications = false;
      savePrefs();
      renderSettingsModal();
      return;
    }
    if (typeof Notification === "undefined") {
      prefs.notifications = false;
      savePrefs();
      renderSettingsModal();
      return;
    }
    let perm = Notification.permission;
    if (perm === "default") {
      try {
        perm = await Notification.requestPermission();
      } catch {
        perm = "denied";
      }
    }
    prefs.notifications = perm === "granted";
    savePrefs();
    renderSettingsModal();
  });
  document.getElementById("toggle-notify-preview")?.addEventListener("change", (e) => {
    prefs.notificationPreview = Boolean(e.target.checked);
    savePrefs();
  });
  document.getElementById("toggle-merge-system")?.addEventListener("change", (e) => {
    prefs.mergeConsecutiveSystem = Boolean(e.target.checked);
    savePrefs();
    renderMessages();
  });
  document.getElementById("toggle-merge-tapbacks")?.addEventListener("change", (e) => {
    prefs.mergeTapbacks = Boolean(e.target.checked);
    savePrefs();
    renderMessages();
  });
  document.getElementById("toggle-effect-hints")?.addEventListener("change", (e) => {
    prefs.showEffectHints = Boolean(e.target.checked);
    savePrefs();
    renderMessages();
  });
  document.getElementById("btn-restore-all-hidden")?.addEventListener("click", () => {
    void restoreHiddenChats(hiddenEntries.map((item) => item.guid));
  });
  mount.querySelectorAll("[data-restore-chat]").forEach((btn) => {
    btn.addEventListener("click", () => {
      void restoreHiddenChats([btn.dataset.restoreChat]);
    });
  });
  document.getElementById("btn-hidden-prev")?.addEventListener("click", () => {
    if (state.hiddenChatsPage > 1) {
      state.hiddenChatsPage -= 1;
      renderSettingsModal();
    }
  });
  document.getElementById("btn-hidden-next")?.addEventListener("click", () => {
    if (state.hiddenChatsPage < hiddenTotalPages) {
      state.hiddenChatsPage += 1;
      renderSettingsModal();
    }
  });

  const nextBody = mount.querySelector(".modal-body");
  if (nextBody && prevScroll > 0) nextBody.scrollTop = prevScroll;
}

function renderLogoutConfirm() {
  const mount = document.getElementById("confirm-root");
  if (!mount) return;
  if (!state.logoutConfirmOpen) {
    mount.innerHTML = "";
    return;
  }
  mount.innerHTML = `
    <div id="confirm-backdrop" class="modal-backdrop" role="alertdialog" aria-modal="true" aria-labelledby="confirm-title">
      <div class="modal-card confirm-modal">
        <div class="confirm-body">
          <h3 id="confirm-title" class="confirm-title">${escapeHtml(t("logoutConfirmTitle"))}</h3>
          <p class="confirm-text">${escapeHtml(t("logoutConfirmBody"))}</p>
        </div>
        <div class="confirm-actions">
          <button id="btn-cancel-logout" class="confirm-btn" type="button">${escapeHtml(t("cancel"))}</button>
          <button id="btn-confirm-logout" class="confirm-btn danger" type="button">${escapeHtml(t("logout"))}</button>
        </div>
      </div>
    </div>
  `;
  document.getElementById("confirm-backdrop")?.addEventListener("click", (e) => {
    if (e.target.id === "confirm-backdrop") {
      state.logoutConfirmOpen = false;
      renderLogoutConfirm();
    }
  });
  document.getElementById("btn-cancel-logout")?.addEventListener("click", () => {
    state.logoutConfirmOpen = false;
    renderLogoutConfirm();
  });
  document.getElementById("btn-confirm-logout")?.addEventListener("click", () => {
    state.logoutConfirmOpen = false;
    renderLogoutConfirm();
    void doLogout();
  });
}

// ==================== GLOBAL LISTENERS ====================
window.addEventListener("resize", () => {
  if (isDesktop() && !state.sidebarOpen && !state.selectedConvKey) {
    state.sidebarOpen = true;
    renderShellClasses();
  }
  renderMainHeader();
});

window.addEventListener("keydown", (e) => {
  if (state.lightbox) {
    if (e.key === "Escape") {
      state.lightbox = null;
      renderLightbox();
    } else if (e.key === "ArrowLeft") {
      e.preventDefault();
      stepLightbox(-1);
    } else if (e.key === "ArrowRight") {
      e.preventDefault();
      stepLightbox(1);
    }
    return;
  }
  if (e.key === "Escape" && state.logoutConfirmOpen) {
    state.logoutConfirmOpen = false;
    renderLogoutConfirm();
    return;
  }
  if (e.key === "Escape" && state.settingsOpen) {
    state.settingsOpen = false;
    renderSettingsModal();
    return;
  }
});

document.addEventListener("visibilitychange", () => {
  if (document.visibilityState === "visible" && state.authenticated) {
    if (!state.live) connectWS();
    const conv = getSelectedConversation();
    if (conv && conv.unread) void markConversationRead(conv);
  }
});

void checkSessionAndStart();
