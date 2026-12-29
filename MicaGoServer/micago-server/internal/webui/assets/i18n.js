export const TAPBACK_EMOJI = {
  2000: "❤️",
  2001: "👍",
  2002: "👎",
  2003: "😂",
  2004: "‼️",
  2005: "❓",
};

const LANG_STORAGE_KEY = "micago_web_lang";
export const SUPPORTED_LANGS = ["en", "zh-Hans", "zh-Hant"];

export const I18N = {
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
let langChangeHandler = null;

export function getCurrentLang() {
  return currentLang;
}

export function getLangMode() {
  return langMode;
}

export function setLangChangeHandler(fn) {
  langChangeHandler = fn;
}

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

export function initLang() {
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

export function setLangMode(mode) {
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
  if (langChangeHandler) langChangeHandler();
}

export function t(key, vars = null) {
  const table = I18N[currentLang] || I18N.en;
  let value = table[key] ?? I18N.en[key] ?? key;
  if (vars && typeof value === "string") {
    for (const [k, v] of Object.entries(vars)) {
      value = value.replaceAll(`{${k}}`, String(v));
    }
  }
  return value;
}

export function effectLabelFor(styleId) {
  if (!styleId) return "";
  const table = I18N[currentLang]?.effects || I18N.en.effects;
  return table[styleId] || I18N.en.effects[styleId] || "";
}

export function cycleLang() {
  const idx = SUPPORTED_LANGS.indexOf(currentLang);
  setLangMode(SUPPORTED_LANGS[(idx + 1) % SUPPORTED_LANGS.length]);
}

export function updateLangButtons() {
  const badge = t("langBadge");
  const label = t("switchLang");
  document.querySelectorAll("[data-lang-toggle]").forEach((btn) => {
    btn.textContent = badge;
    btn.title = label;
    btn.setAttribute("aria-label", label);
  });
}

export function dateLocaleTag() {
  if (currentLang === "zh-Hans") return "zh-CN";
  if (currentLang === "zh-Hant") return "zh-TW";
  return "en-US";
}

initLang();
