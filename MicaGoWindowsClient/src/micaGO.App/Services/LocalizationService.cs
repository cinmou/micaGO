using System.Globalization;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;

namespace MicaGo.App.Services;

public sealed class LocalizationService
{
    private static readonly IReadOnlyDictionary<string, IReadOnlyDictionary<string, string>> VcfStrings = new Dictionary<string, IReadOnlyDictionary<string, string>>
    {
        ["en"] = new Dictionary<string, string> { ["macContactsSync"]="Sync Mac contacts", ["macContactsSyncDisabledOnMac"]="Disabled in micaGO Companion on Mac.", ["importVcf"]="Import contacts from vCard (.vcf)", ["chooseVcf"]="Choose files…", ["clearContacts"]="Clear all", ["clearContactsTitle"]="Clear imported contacts?", ["clearContactsConfirm"]="All names and photos imported from vCard files will be removed from this PC.", ["contactsCleared"]="Imported contacts and photos cleared.", ["cancel"]="Cancel", ["importingVcf"]="Importing vCard contacts…", ["vcfImported"]="Imported {0} contacts across {1} addresses; skipped {2} cards.", ["vcfImportFailed"]="vCard import failed: {0}" },
        ["zh-Hans"] = new Dictionary<string, string> { ["macContactsSync"]="同步 Mac 联系人", ["macContactsSyncDisabledOnMac"]="Mac 端已关闭同步", ["importVcf"]="从 vCard（.vcf）导入联系人", ["chooseVcf"]="选择文件…", ["clearContacts"]="全部清除", ["clearContactsTitle"]="清除已导入的联系人？", ["clearContactsConfirm"]="从 vCard 导入的所有姓名和头像都将从这台电脑移除。", ["contactsCleared"]="已清除导入的联系人和头像。", ["cancel"]="取消", ["importingVcf"]="正在导入 vCard 联系人…", ["vcfImported"]="已导入 {0} 位联系人、{1} 个地址；跳过 {2} 张名片。", ["vcfImportFailed"]="vCard 导入失败：{0}" },
        ["zh-Hant"] = new Dictionary<string, string> { ["macContactsSync"]="同步 Mac 聯絡人", ["macContactsSyncDisabledOnMac"]="Mac 端已關閉同步", ["importVcf"]="從 vCard（.vcf）匯入聯絡人", ["chooseVcf"]="選擇檔案…", ["clearContacts"]="全部清除", ["clearContactsTitle"]="清除已匯入的聯絡人？", ["clearContactsConfirm"]="從 vCard 匯入的所有姓名與頭像都會從這台電腦移除。", ["contactsCleared"]="已清除匯入的聯絡人與頭像。", ["cancel"]="取消", ["importingVcf"]="正在匯入 vCard 聯絡人…", ["vcfImported"]="已匯入 {0} 位聯絡人、{1} 個地址；略過 {2} 張名片。", ["vcfImportFailed"]="vCard 匯入失敗：{0}" },
    };
    private static readonly IReadOnlyDictionary<string, IReadOnlyDictionary<string, string>> Tables = new Dictionary<string, IReadOnlyDictionary<string, string>>
    {
        ["en"] = Common(new() { ["search"]="Search conversations", ["message"]="Message", ["settings"]="Settings", ["connection"]="Connection", ["appearance"]="Appearance", ["language"]="Language", ["notifications"]="Notifications", ["notify"]="Show new-message notifications", ["tray"]="Keep micaGO in the system tray", ["theme"]="Theme", ["chatBackground"]="Chat background", ["choose"]="Choose…", ["removeBackground"]="Clear", ["bubbleColor"]="Outgoing bubble color", ["followSystemAccent"]="Follow system accent", ["customBackground"]="Custom image", ["defaultMicaBackground"]="Default Mica background", ["clearCacheButton"]="Clear cache", ["contacts"]="Contacts", ["cache"]="Storage", ["clearCache"]="Clear the local cache", ["clear"]="Clear cache", ["details"]="Conversation details", ["participants"]="Participants", ["conversation"]="Conversation", ["sharedMedia"]="Shared media", ["mute"]="Mute notifications", ["pin"]="Pin conversation", ["selectConversation"]="Select a conversation", ["chooseConversation"]="Choose a conversation to start", ["attach"]="Attach", ["send"]="Send", ["edit"]="Edit", ["unsend"]="Unsend", ["delete"]="Delete" }),
        ["zh-Hans"] = Common(new() { ["search"]="搜索会话", ["message"]="信息", ["settings"]="设置", ["connection"]="连接", ["appearance"]="外观", ["language"]="语言", ["notifications"]="通知", ["notify"]="显示新消息通知", ["tray"]="关闭窗口后常驻系统托盘", ["theme"]="主题", ["chatBackground"]="聊天背景", ["choose"]="选择…", ["removeBackground"]="清除", ["bubbleColor"]="发送气泡颜色", ["followSystemAccent"]="跟随系统强调色", ["customBackground"]="自定义图片", ["defaultMicaBackground"]="默认 Mica 背景", ["clearCacheButton"]="清除缓存", ["contacts"]="联系人", ["cache"]="存储", ["clearCache"]="清除本地缓存", ["clear"]="清除缓存", ["details"]="会话详情", ["participants"]="参与者", ["conversation"]="会话", ["sharedMedia"]="共享媒体", ["mute"]="静音通知", ["pin"]="置顶会话", ["selectConversation"]="选择一个会话", ["chooseConversation"]="选择会话以开始", ["attach"]="添加附件", ["send"]="发送", ["edit"]="编辑", ["unsend"]="撤回", ["delete"]="删除" }),
        ["zh-Hant"] = Common(new() { ["search"]="搜尋對話", ["message"]="訊息", ["settings"]="設定", ["connection"]="連線", ["appearance"]="外觀", ["language"]="語言", ["notifications"]="通知", ["notify"]="顯示新訊息通知", ["tray"]="關閉視窗後常駐系統匣", ["theme"]="主題", ["chatBackground"]="聊天背景", ["choose"]="選擇…", ["removeBackground"]="清除", ["bubbleColor"]="傳送氣泡色彩", ["followSystemAccent"]="跟隨系統強調色", ["customBackground"]="自訂圖片", ["defaultMicaBackground"]="預設 Mica 背景", ["clearCacheButton"]="清除快取", ["contacts"]="聯絡人", ["cache"]="儲存空間", ["clearCache"]="清除本機快取", ["clear"]="清除快取", ["details"]="對話詳細資料", ["participants"]="參與者", ["conversation"]="對話", ["sharedMedia"]="共享媒體", ["mute"]="將通知靜音", ["pin"]="置頂對話", ["selectConversation"]="選擇一個對話", ["chooseConversation"]="選擇對話以開始", ["attach"]="加入附件", ["send"]="傳送", ["edit"]="編輯", ["unsend"]="收回", ["delete"]="刪除" }),
    };

    private static Dictionary<string, string> Common(Dictionary<string, string> values)
    {
        var chinese = values["settings"] != "Settings";
        var traditional = values["settings"] == "設定";
        values["prefsDescription"] = traditional ? "隱藏的聊天會同步到其他裝置。" : chinese ? "隐藏的聊天会同步到其他设备。" : "Hidden chats sync to your other devices.";
        values["prefsOffline"] = chinese ? (traditional ? "尚未同步，連線後重試。" : "尚未同步，连接后重试。") : "Not synced yet. Retry when connected.";
        values["prefsConflict"] = traditional ? "其他裝置改過隱藏狀態，請選擇保留哪一份。" : chinese ? "其他设备改过隐藏状态，请选择保留哪一份。" : "Another device changed which chats are hidden. Pick the version to keep.";
        values["prefsImport"] = traditional ? "同步這台電腦上的隱藏記錄（{0}）" : chinese ? "同步这台电脑上的隐藏记录（{0}）" : "Sync hidden chats from this PC ({0})";
        values["prefsRetry"] = chinese ? (traditional ? "重試同步" : "重试同步") : "Retry sync";
        values["prefsServer"] = chinese ? (traditional ? "保留伺服器設定" : "保留服务器设置") : "Keep server settings";
        values["prefsMine"] = chinese ? (traditional ? "套用我的修改" : "应用我的修改") : "Apply my changes";
        values["notificationReply"] = traditional ? "回覆" : chinese ? "回复" : "Reply";
        values["notificationReplyPending"] = traditional ? "傳送狀態待確認，請開啟 micaGO 檢查後再重送。" : chinese ? "发送状态待确认，请打开 micaGO 检查后再重发。" : "Delivery is awaiting confirmation. Open micaGO to check before resending.";
        values["notificationReplyRejected"] = traditional ? "無法使用此通知回覆，請開啟 micaGO 檢查連線。" : chinese ? "无法使用此通知回复，请打开 micaGO 检查连接。" : "This notification cannot send a reply. Open micaGO to check the connection.";
        values["notificationReplyFailed"] = traditional ? "無法傳送回覆，請開啟 micaGO 傳送訊息。" : chinese ? "无法发送回复，请打开 micaGO 发送消息。" : "Reply could not be sent. Open micaGO to send your message.";
        values["markRead"] = traditional ? "標為已讀" : chinese ? "标为已读" : "Mark as read";
        values["markUnread"] = traditional ? "標為未讀" : chinese ? "标为未读" : "Mark as unread";
        values["undo"] = traditional ? "復原" : chinese ? "撤销" : "Undo";
        values["chatHidden"] = traditional ? "對話已隱藏" : chinese ? "会话已隐藏" : "Conversation hidden";
        values["tokenRejectedTitle"] = traditional ? "裝置權杖遭拒" : chinese ? "设备令牌被拒绝" : "Device credential rejected";
        values["tokenRejectedBody"] = traditional ? "此裝置已無權存取伺服器，請使用 Mac 上的新配對碼重新連線。" : chinese ? "此设备已无权访问服务器，请使用 Mac 上的新配对码重新连接。" : "This device no longer has access to the server. Pair again using a new code from the Mac.";
        values["pairAgain"] = traditional ? "重新配對" : chinese ? "重新配对" : "Pair again";
        values["scanQr"] = traditional ? "掃描配對碼" : chinese ? "扫描配对码" : "Scan pairing code";
        values["qrImage"] = traditional ? "選擇 QR Code 圖片" : chinese ? "选择二维码图片" : "Choose QR image";
        values["qrHint"] = traditional ? "使用攝影機掃描 Mac 配對碼，或選擇 QR Code 圖片。也可繼續使用 JSON 配對。" : chinese ? "使用摄像头扫描 Mac 配对码，或选择二维码图片。也可继续使用 JSON 配对。" : "Scan the Mac pairing code with a camera, or choose its image. JSON pairing remains available.";
        values["cameraUnavailable"] = traditional ? "無法使用攝影機，請檢查攝影機權限或選擇 QR Code 圖片。" : chinese ? "无法使用摄像头，请检查摄像头权限或选择二维码图片。" : "Camera unavailable. Check camera permissions or choose a QR image.";
        values["qrNotFound"] = traditional ? "圖片中未找到有效的配對碼。" : chinese ? "图片中未找到有效的配对码。" : "No valid pairing code found in this image.";
        values["scanStarting"] = traditional ? "正在啟動攝影機…" : chinese ? "正在启动摄像头…" : "Starting camera…";
        values["qrRead"] = traditional ? "已辨識配對碼，點選「連線」開始配對。" : chinese ? "已识别配对码，点击“连接”开始配对。" : "Pairing code read. Select Connect to pair.";
        values["connSubtitle"] = !chinese ? "Connect this Windows PC to your micaGO server" : traditional ? "將這台 Windows 電腦連線到你的 micaGO 伺服器" : "将这台 Windows 电脑连接到你的 micaGO 服务器";
        values["connPairingJson"] = traditional ? "配對 JSON" : chinese ? "配对 JSON" : "Pairing JSON";
        values["connPlaceholder"] = traditional ? "貼上 micaGO Companion 中的配對 JSON" : chinese ? "粘贴 micaGO Companion 中的配对 JSON" : "Paste the pairing JSON from micaGO Companion";
        values["connTokenNote"] = traditional ? "權杖只儲存在 Windows 認證管理員中。" : chinese ? "令牌只保存在 Windows 凭据管理器中。" : "The token is saved only in Windows Credential Manager.";
        values["connConnect"] = traditional ? "連線" : chinese ? "连接" : "Connect";
        values["connChecking"] = traditional ? "正在檢查已儲存的連線…" : chinese ? "正在检查已保存的连接…" : "Checking the saved connection…";
        values["connPaste"] = traditional ? "貼上配對 JSON 以連線這台電腦。" : chinese ? "粘贴配对 JSON 以连接这台电脑。" : "Paste a pairing JSON to connect this PC.";
        values["connTimeout"] = traditional ? "檢查已儲存的連線逾時，請貼上配對 JSON 繼續。" : chinese ? "检查已保存的连接超时，请粘贴配对 JSON 继续。" : "Checking the saved connection took too long. Paste a pairing JSON to continue.";
        values["connTesting"] = traditional ? "正在測試線路…" : chinese ? "正在测试线路…" : "Testing routes…";
        values["connRestoreFailed"] = traditional ? "無法還原已儲存的連線：{0}" : chinese ? "无法恢复已保存的连接：{0}" : "The saved connection could not be restored: {0}";
        values["twemojiFlags"] = traditional ? "使用內建旗幟圖示" : chinese ? "使用内置旗帜图标" : "Use bundled flag icons";
        values["twemojiFlagsDescription"] = traditional ? "FluentFlags 3D 旗幟，圖形改編自 Twemoji 17.0.3（Twitter, Inc. 及貢獻者，CC-BY 4.0）" : chinese ? "FluentFlags 3D 旗帜，图形改编自 Twemoji 17.0.3（Twitter, Inc. 及贡献者，CC-BY 4.0）" : "FluentFlags 3D flags adapted from Twemoji 17.0.3 (Twitter, Inc. and contributors, CC-BY 4.0)";
        values["thirdPartyNotices"] = traditional ? "第三方聲明" : chinese ? "第三方声明" : "Third-party notices";
        values["licenseReadFailed"] = traditional ? "無法讀取隨附的許可文件。請重新安裝 micaGO。" : chinese ? "无法读取随附的许可文件，请重新安装 micaGO。" : "The bundled license document could not be read. Please reinstall micaGO.";
        values["select"] = traditional ? "選取" : chinese ? "选择" : "Select";
        values["forward"] = traditional ? "轉發" : chinese ? "转发" : "Forward";
        values["forwardTo"] = traditional ? "轉發到…" : chinese ? "转发到…" : "Forward to…";
        values["hide"] = traditional ? "隱藏" : chinese ? "隐藏" : "Hide";
        values["hiddenContacts"] = traditional ? "隱藏的聯絡人" : chinese ? "隐藏的联系人" : "Hidden contacts";
        values["hiddenMessages"] = traditional ? "隱藏的訊息" : chinese ? "隐藏的消息" : "Hidden messages";
        values["hiddenMessagesCount"] = traditional ? "已隱藏 {0} 則訊息" : chinese ? "已隐藏 {0} 条消息" : "{0} messages hidden";
        values["noHiddenMessages"] = traditional ? "沒有隱藏的訊息" : chinese ? "没有隐藏的消息" : "No hidden messages";
        values["releasedMessages"] = traditional ? "已還原 {0} 則隱藏訊息" : chinese ? "已恢复 {0} 条隐藏消息" : "Restored {0} hidden messages";
        values["you"] = traditional ? "你" : chinese ? "你" : "You";
        values["hiddenContactsCount"] = traditional ? "已隱藏 {0} 個聯絡人" : chinese ? "已隐藏 {0} 个联系人" : "{0} contacts hidden";
        values["noHiddenContacts"] = traditional ? "沒有隱藏的聯絡人" : chinese ? "没有隐藏的联系人" : "No hidden contacts";
        values["restoreItem"] = traditional ? "還原" : chinese ? "恢复" : "Restore";
        values["selectionTotal"] = traditional ? "已選取 {0} 項" : chinese ? "已选择 {0} 项" : "{0} selected";
        values["clearSelected"] = traditional ? "取消全選" : chinese ? "取消全选" : "Clear selection";
        values["prefsSyncFailed"] = traditional ? "同步失敗，請重試。" : chinese ? "同步失败，请重试。" : "Sync failed. Try again.";
        values["hiddenLoadError"] = traditional ? "清單載入失敗，請重試。" : chinese ? "列表加载失败，请重试。" : "Couldn’t load the list. Try again.";
        values["hiddenRestoreError"] = traditional ? "還原失敗，請重試。" : chinese ? "恢复失败，请重试。" : "Couldn’t restore. Try again.";
        values["hiddenPending"] = traditional ? "等待同步" : chinese ? "等待同步" : "Waiting to sync";
        values["hiddenOffline"] = traditional ? "暫時離線，連線後自動同步。" : chinese ? "暂时离线，连接后自动同步。" : "Offline. Changes will sync when reconnected.";
        values["hiddenMessageConflict"] = traditional ? "其他裝置改過訊息隱藏狀態，請選擇保留哪一份。" : chinese ? "其他设备改过消息隐藏状态，请选择保留哪一份。" : "Another device changed which messages are hidden. Choose which version to keep.";
        values["hiddenImport"] = traditional ? "同步這台電腦上的隱藏訊息（{0}）" : chinese ? "同步这台电脑上的隐藏消息（{0}）" : "Sync hidden messages from this PC ({0})";
        values["hiddenPhoto"] = traditional ? "圖片" : chinese ? "图片" : "Photo";
        values["hiddenVideo"] = traditional ? "影片" : chinese ? "视频" : "Video";
        values["hiddenFile"] = traditional ? "檔案" : chinese ? "文件" : "File";
        values["hiddenAudio"] = traditional ? "音訊" : chinese ? "音频" : "Audio";
        values["hiddenUnavailable"] = traditional ? "暫無訊息預覽" : chinese ? "暂无消息预览" : "Preview unavailable";
        values["restoreSelected"] = traditional ? "還原所選項目" : chinese ? "恢复所选项目" : "Restore selected";
        values["releasedContacts"] = traditional ? "已還原 {0} 個隱藏的聯絡人" : chinese ? "已恢复 {0} 个隐藏的联系人" : "Restored {0} hidden contacts";
        values["selectAll"] = traditional ? "全選" : chinese ? "全选" : "Select all";
        values["selectedCount"] = traditional ? "已選取 {0} 則訊息" : chinese ? "已选择 {0} 条消息" : "{0} selected";
        values["voiceMessage"] = traditional ? "語音訊息" : chinese ? "语音消息" : "Voice message";
        values["attachFiles"] = traditional ? "選擇檔案…" : chinese ? "选择文件…" : "Choose files…";
        values["recordVoice"] = traditional ? "錄製語音訊息" : chinese ? "录制语音消息" : "Record voice message";
        values["emoji"] = traditional ? "表情符號" : chinese ? "表情符号" : "Emoji";
        values["jumpToBottom"] = traditional ? "跳到最新訊息" : chinese ? "跳到最新消息" : "Jump to latest";
        values["loadMore"] = traditional ? "載入更多" : chinese ? "加载更多" : "Load more";
        values["testing"] = traditional ? "測試" : chinese ? "测试" : "Testing";
        values["developerMode"] = traditional ? "開發者模式" : chinese ? "开发者模式" : "Developer mode";
        values["testContact"] = traditional ? "離線測試聯絡人" : chinese ? "离线测试联系人" : "Offline test contact";
        values["testContactHint"] = traditional ? "在伺服器上新增一個測試聊天，傳到這裡的訊息不會離開 Mac。" : chinese ? "在服务器上添加一个测试聊天，发到这里的消息不会离开 Mac。" : "Adds a test chat on the server. Messages sent there never leave the Mac.";
        values["backupRestore"] = traditional ? "備份與還原" : chinese ? "备份与恢复" : "Backup & restore";
        values["backupLabel"] = traditional ? "設定備份（.micagobak），不含權杖或連線資料" : chinese ? "设置备份（.micagobak），不含令牌或连接信息" : "Settings backup (.micagobak), without the token or connection details";
        values["exportBackup"] = traditional ? "匯出…" : chinese ? "导出…" : "Export…";
        values["importBackup"] = traditional ? "匯入…" : chinese ? "导入…" : "Import…";
        values["backupSaved"] = traditional ? "已匯出 {0} 項設定。" : chinese ? "已导出 {0} 项设置。" : "Exported {0} settings.";
        values["backupRestored"] = traditional ? "已還原 {0} 項設定。" : chinese ? "已恢复 {0} 项设置。" : "Restored {0} settings.";
        values["backupFailed"] = traditional ? "備份操作失敗：{0}" : chinese ? "备份操作失败：{0}" : "Backup operation failed: {0}";
        values["routes"] = traditional ? "帳號與合併" : chinese ? "账号与合并" : "Accounts & merging";
        values["mergeRoutes"] = traditional ? "合併此聯絡人的對話" : chinese ? "合并此联系人的对话" : "Merge this contact’s conversations";
        values["linkAccounts"] = traditional ? "關聯其他帳號…" : chinese ? "关联其他账号…" : "Link other accounts…";
        values["linkAccountsBody"] = traditional ? "選取屬於同一人的帳號。關聯只儲存在這台電腦，重新匯入聯絡人後仍會保留。" : chinese ? "选择属于同一人的账号。关联仅保存在这台电脑，重新导入联系人后仍会保留。" : "Select accounts belonging to this person. Links are saved on this PC and survive contact reimport.";
        values["linkAccountsEmpty"] = traditional ? "沒有其他已匯入聯絡人的帳號可供關聯。請先匯入 .vcf 聯絡人。" : chinese ? "没有其他已导入联系人的账号可关联，请先导入 .vcf 联系人。" : "No other imported contact accounts are available. Import .vcf contacts first.";
        values["linkAccountsConfirm"] = traditional ? "關聯帳號" : chinese ? "关联账号" : "Link accounts";
        values["mergeNeedsContact"] = traditional ? "匯入包含此人的電話與電子郵件的 .vcf 聯絡人卡片，才能將不同帳號的對話合併。" : chinese ? "导入包含此人号码和邮箱的 .vcf 联系人卡片，才能将不同账号的对话合并。" : "Import a .vcf contact card containing this person’s phone numbers and emails to merge their conversations.";
        values["mergeSingleRoute"] = traditional ? "目前只找到此聯絡人的一個對話帳號。其他帳號的對話出現後可在這裡合併。" : chinese ? "目前只找到此联系人的一个对话账号。其他账号的对话出现后可在这里合并。" : "Only one conversation account was found for this contact. More accounts can be merged here when their conversations appear.";
        values["sendUsing"] = traditional ? "傳送時使用" : chinese ? "发送时使用" : "Send using";
        values["general"] = traditional ? "一般" : chinese ? "通用" : "General";
        values["data"] = traditional ? "資料" : chinese ? "数据" : "Data";
        values["backgroundStretch"] = traditional ? "背景縮放" : chinese ? "背景缩放" : "Background scaling";
        values["backgroundNone"] = traditional ? "原始大小" : chinese ? "原始大小" : "None";
        values["backgroundFill"] = traditional ? "填滿" : chinese ? "填充" : "Fill";
        values["backgroundUniform"] = traditional ? "均勻" : chinese ? "均匀" : "Uniform";
        values["backgroundUniformToFill"] = traditional ? "均勻填滿" : chinese ? "均匀填充" : "Uniform to fill";
        values["trayDescription"] = traditional ? "關閉視窗後繼續接收訊息" : chinese ? "关闭窗口后继续接收消息" : "Keep receiving messages after you close the window";
        values["allowSms"] = traditional ? "允許透過 Mac 傳送 SMS" : chinese ? "允许通过 Mac 发送短信" : "Allow SMS sending through the Mac";
        values["composerSms"] = traditional ? "透過 Mac 傳簡訊" : chinese ? "通过 Mac 发短信" : "SMS through Mac";
        values["allowSmsDescription"] = traditional ? "儲存在伺服器上，預設關閉，不影響 iMessage。" : chinese ? "保存在服务器上，默认关闭，不影响 iMessage。" : "Saved on the server and off by default. iMessage isn't affected.";
        values["notificationDescription"] = traditional ? "僅在 micaGO 執行時顯示" : chinese ? "仅在 micaGO 运行时显示" : "Only while micaGO is running";
        values["notificationPreview"] = traditional ? "在通知中顯示訊息內容" : chinese ? "在通知中显示消息内容" : "Show message text in notifications";
        values["notificationPreviewDescription"] = traditional ? "關閉後，通知只顯示寄件者與「新訊息」。" : chinese ? "关闭后，通知只显示发送者和“新消息”。" : "When off, notifications show the sender and “New message” only.";
        values["cacheLabel"] = traditional ? "本機快取" : chinese ? "本地缓存" : "Local cache";
        values["clearCacheTitle"] = traditional ? "清除本機快取？" : chinese ? "清除本地缓存？" : "Clear local cache?";
        values["clearCacheConfirm"] = traditional ? "本機快取會被刪除，下次同步時重新下載。" : chinese ? "本地缓存会被删除，下次同步时重新下载。" : "The local cache is removed and downloads again on the next sync.";
        values["cacheCleared"] = traditional ? "已清除本機快取。" : chinese ? "已清除本地缓存。" : "Local cache cleared.";
        values["developer"] = traditional ? "開發人員" : chinese ? "开发人员" : "Developer";
        values["newMessage"] = traditional ? "新訊息" : chinese ? "新消息" : "New message";
        values["customColor"] = traditional ? "自訂色彩" : chinese ? "自定义颜色" : "Custom color";
        // W-UI8: bubble colour presets (names match the Flutter theme colours).
        values["presetColors"] = traditional ? "預設色彩" : chinese ? "预设颜色" : "Preset colors";
        values["color.micago"] = "micaGO";
        values["color.bicao"] = chinese ? "碧草" : "Bicao";
        values["color.wisteria"] = chinese ? "紫藤" : "Wisteria";
        values["color.citrus"] = chinese ? "柑橘" : "Citrus";
        values["color.inkWash"] = chinese ? "水墨" : "Ink wash";
        values["color.paleGold"] = traditional ? "淺金" : chinese ? "浅金" : "Pale gold";
        values["color.wineRed"] = traditional ? "酒紅" : chinese ? "酒红" : "Wine red";
        values["color.blueGreen"] = traditional ? "藍綠" : chinese ? "蓝绿" : "Blue green";
        values["color.indigo"] = traditional ? "靛藍" : chinese ? "靛蓝" : "Indigo";
        values["color.peachBlossom"] = chinese ? "桃花" : "Peach blossom";
        values["color.witheredGrass"] = chinese ? "枯草" : "Withered grass";
        values["color.amber"] = chinese ? "琥珀" : "Amber";
        // W-UI9: route card + unpair (Flutter C85/C76).
        values["route"] = traditional ? "伺服器路線" : chinese ? "服务器线路" : "Server route";
        values["routeChecking"] = traditional ? "檢查中…" : chinese ? "检测中…" : "Checking…";
        values["routeAvailable"] = chinese ? "可用" : "Available";
        values["routeUnavailable"] = traditional ? "無法使用" : chinese ? "不可用" : "Unavailable";
        values["routeConnected"] = traditional ? "已連線" : chinese ? "已连接" : "Connected";
        values["routeConnecting"] = traditional ? "正在連線…" : chinese ? "正在连接…" : "Connecting…";
        values["routeSwitching"] = traditional ? "正在切換…" : chinese ? "正在切换…" : "Switching…";
        values["routeSwitchedToast"] = traditional ? "已切換到這條路線，斷線時會自動換路線" : chinese ? "已切换到这条线路，断开时会自动换线路" : "Switched to this route. If it drops, micaGO changes routes automatically.";
        values["routeFellBackToast"] = traditional ? "這條路線連不上，已自動換到其他路線" : chinese ? "这条线路连不上，已自动换到其他线路" : "This route didn't connect, so micaGO switched to another one.";
        values["routeSwitchFailedToast"] = traditional ? "這條路線連不上" : chinese ? "这条线路连不上" : "This route can't connect.";
        values["unpair"] = traditional ? "解除配對並清除資料" : chinese ? "解除配对并清除数据" : "Unpair and clear data";
        values["unpairDescription"] = traditional ? "移除已儲存的伺服器、權杖和本機快取" : chinese ? "移除已保存的服务器、令牌和本地缓存" : "Removes the saved server, the token, and the local cache";
        values["unpairTitle"] = traditional ? "解除這台電腦的配對？" : chinese ? "解除这台电脑的配对？" : "Unpair this PC?";
        values["unpairBody"] = traditional ? "這會刪除已儲存的伺服器位址、Windows 認證管理員中的權杖，以及這台電腦的本機快取。Mac 上的訊息不受影響，隨時可以重新配對。" : chinese ? "这会删除已保存的服务器地址、Windows 凭据管理器中的令牌，以及这台电脑的本地缓存。Mac 上的消息不受影响，随时可以重新配对。" : "This removes the saved server address, the token in Windows Credential Manager, and this PC's local cache. Messages on your Mac stay as they are, and you can pair again at any time.";
        values["unpairConfirm"] = traditional ? "解除配對" : chinese ? "解除配对" : "Unpair";
        // W-UI10: strings that used to be hardcoded English.
        values["back"] = traditional ? "返回" : chinese ? "返回" : "Back";
        values["retry"] = traditional ? "重試" : chinese ? "重试" : "Retry";
        values["cancelUpload"] = traditional ? "取消上傳" : chinese ? "取消上传" : "Cancel upload";
        values["showConnectionStatus"] = traditional ? "顯示側欄連線狀態" : chinese ? "显示侧栏连接状态" : "Show sidebar connection status";
        values["showConnectionStatusDescription"] = traditional ? "在聊天清單底部顯示目前連線狀態與伺服器位址。" : chinese ? "在聊天列表底部显示当前连接状态与服务器地址。" : "Show connection status and the server address below the chat list.";
        values["copy"] = traditional ? "複製文字" : chinese ? "复制文字" : "Copy text";
        values["sendFailed"] = traditional ? "傳送未完成" : chinese ? "发送未完成" : "Send incomplete";
        values["sendAttachments"] = traditional ? "傳送附件" : chinese ? "发送附件" : "Send attachments";
        values["forwardIncomplete"] = traditional ? "已停止轉寄。請在目標聊天查看傳送狀態；傳送失敗的訊息可手動重試。" : chinese ? "已停止转发。请在目标聊天查看发送状态；发送失败的消息可手动重试。" : "Forwarding stopped. Check the destination chat; failed messages can be retried manually.";
        values["close"] = traditional ? "關閉" : chinese ? "关闭" : "Close";
        values["saveAs"] = traditional ? "另存新檔" : chinese ? "另存为" : "Save as";
        values["viewerMore"] = traditional ? "更多選項" : chinese ? "更多选项" : "More options";
        values["viewerZoom"] = traditional ? "縮放" : chinese ? "缩放" : "Zoom";
        values["viewerFit"] = traditional ? "符合視窗大小" : chinese ? "适应窗口" : "Fit to window";
        values["openWith"] = traditional ? "開啟方式" : chinese ? "打开方式" : "Open with";
        values["themeSystem"] = traditional ? "跟隨系統" : chinese ? "跟随系统" : "System";
        values["themeLight"] = traditional ? "淺色" : chinese ? "浅色" : "Light";
        values["themeDark"] = traditional ? "深色" : chinese ? "深色" : "Dark";
        values["credentialsUnavailable"] = traditional ? "Windows 認證管理員無法使用。" : chinese ? "Windows 凭据管理器不可用。" : "Windows Credential Manager is unavailable.";
        values["serverUnreachable"] = traditional ? "連不上伺服器。" : chinese ? "连不上服务器。" : "Couldn't reach the server.";
        values["chatWindowFailed"] = traditional ? "已連線，但無法開啟聊天畫面：{0}" : chinese ? "已连接，但无法打开聊天界面：{0}" : "Connected, but the chat window couldn't open: {0}";
        values["initFailed"] = traditional ? "載入失敗：{0}" : chinese ? "加载失败：{0}" : "Couldn't load: {0}";
        values["pasteFailed"] = traditional ? "無法貼上附件：{0}" : chinese ? "无法粘贴附件：{0}" : "Couldn't paste the attachment: {0}";
        values["micUnavailable"] = traditional ? "麥克風無法使用：{0}" : chinese ? "麦克风不可用：{0}" : "Microphone unavailable: {0}";
        values["statusConnected"] = traditional ? "已連線" : chinese ? "已连接" : "Connected";
        values["statusLive"] = traditional ? "即時" : chinese ? "实时" : "Live";
        values["statusCatchingUp"] = traditional ? "正在同步" : chinese ? "正在同步" : "Catching up";
        values["statusReconnecting"] = traditional ? "正在重新連線" : chinese ? "正在重连" : "Reconnecting";
        values["statusOfflineCache"] = traditional ? "離線快取" : chinese ? "离线缓存" : "Offline cache";
        values["about"] = traditional ? "關於" : chinese ? "关于" : "About";
        values["aboutSubtitle"] = traditional ? "透過你的 Mac 在 Windows 上使用 iMessage" : chinese ? "通过你的 Mac 在 Windows 上使用 iMessage" : "iMessage on Windows, through your Mac";
        values["version"] = "v{0} Phlogopite";
        values["viewOnGitHub"] = "GitHub";
        values["bubbleColorDescription"] = traditional ? "選擇你傳送的訊息所使用的顏色。" : chinese ? "选择你发送的消息所使用的颜色。" : "Choose the color of messages you send.";
        values["customColorMode"] = traditional ? "自訂" : chinese ? "自定义" : "Custom";
        values["moreColors"] = traditional ? "更多顏色…" : chinese ? "更多颜色…" : "More colors…";
        values["openSource"] = traditional ? "開源與許可" : chinese ? "开源与许可" : "Open source & licenses";
        // C74: GitHub release update check.
        values["checkUpdates"] = traditional ? "檢查更新" : chinese ? "检查更新" : "Check for updates";
        values["updateCheckButton"] = traditional ? "立即檢查" : chinese ? "立即检查" : "Check now";
        values["updateChecking"] = traditional ? "正在檢查…" : chinese ? "正在检查…" : "Checking…";
        values["updateUpToDate"] = traditional ? "已是最新版本" : chinese ? "已是最新版本" : "Up to date";
        values["updateAvailable"] = traditional ? "有新版本 {0}" : chinese ? "有新版本 {0}" : "Version {0} is available";
        values["updateUnknown"] = traditional ? "檢查失敗，請稍後再試" : chinese ? "检查失败，请稍后重试" : "Check failed. Try again later.";
        values["updateOpen"] = traditional ? "開啟發行頁" : chinese ? "打开发布页" : "Open release";
        values["updateBanner"] = traditional ? "發現新版本 micaGO {0}" : chinese ? "发现新版本 micaGO {0}" : "micaGO {0} is available";
        values["updateView"] = traditional ? "檢視" : chinese ? "查看" : "View";
        values["updateDialogTitle"] = traditional ? "發現新版本" : chinese ? "发现新版本" : "Update available";
        values["updateVersionDiff"] = "v{0} → v{1}";
        values["updateReleaseNotes"] = traditional ? "更新內容" : chinese ? "更新内容" : "What's new";
        values["updateNoReleaseNotes"] = traditional ? "可前往 GitHub 發行頁檢視完整更新說明。" : chinese ? "可前往 GitHub 发布页查看完整更新说明。" : "Open the release page on GitHub to see full details.";
        values["updateDownloadInstall"] = traditional ? "下載並安裝" : chinese ? "下载并安装" : "Download & install";
        values["updateLater"] = traditional ? "稍後提醒" : chinese ? "稍后提醒" : "Later";
        values["updateSkipVersion"] = traditional ? "略過此版本" : chinese ? "跳过此版本" : "Skip this version";
        values["updateDownloading"] = traditional ? "正在下載更新… {0}%" : chinese ? "正在下载更新… {0}%" : "Downloading update… {0}%";
        values["updateDownloadingUnknown"] = traditional ? "正在下載更新…" : chinese ? "正在下载更新…" : "Downloading update…";
        values["updateVerifying"] = traditional ? "正在驗證安裝包完整性…" : chinese ? "正在校验安装包完整性…" : "Verifying installer integrity…";
        values["updateChecksumFailed"] = traditional ? "安裝包驗證失敗，請重試或前往 GitHub 手動下載。" : chinese ? "安装包校验失败，请重试或前往 GitHub 手动下载。" : "Installer verification failed. Please retry or download from GitHub.";
        values["updateDownloadFailed"] = traditional ? "下載失敗，請重試或開啟發行頁手動下載。" : chinese ? "下载失败，请重试或打开发布页手动下载。" : "Download failed. You can retry or open the release page.";
        values["updateAssetUnavailable"] = traditional ? "新版本已發行，但 Windows 安裝包尚未上傳。" : chinese ? "新版本已发布，但 Windows 安装包尚未上传。" : "This release is published, but the Windows installer is not attached yet.";
        values["updateSkippedHint"] = traditional ? "已略過版本 {0}" : chinese ? "已跳过版本 {0}" : "Version {0} skipped";
        values["autoCheckUpdates"] = traditional ? "自動檢查更新" : chinese ? "自动检查更新" : "Auto check for updates";
        values["autoCheckUpdatesDescription"] = traditional ? "每天一次" : chinese ? "每天一次" : "Once a day";
        values["longImage"] = traditional ? "長圖" : chinese ? "长图" : "Long";
        values["attachmentTooLarge"] = traditional ? "「{0}」超過 100 MB 大小限制。" : chinese ? "“{0}”超过 100 MB 大小限制。" : "\"{0}\" exceeds the 100 MB limit.";
        // Thread & global search, conversation details enrichment, media viewer, staging, multi-select, display options, and diagnostics.
        values["searchConversation"] = traditional ? "搜尋對話內容" : chinese ? "搜索会话内容" : "Search in conversation";
        values["searchPrompt"] = traditional ? "輸入關鍵字搜尋此對話的歷史訊息與附件。" : chinese ? "输入关键词搜索此会话的历史消息与附件。" : "Type to search messages and attachments in this conversation.";
        values["searchNoMatches"] = traditional ? "找不到符合的訊息" : chinese ? "未找到匹配的消息" : "No matching messages";
        values["searchMatchCount"] = traditional ? "找到 {0} 則符合的訊息" : chinese ? "找到 {0} 条匹配的消息" : "{0} matching messages";
        values["searching"] = traditional ? "正在搜尋…" : chinese ? "正在搜索…" : "Searching…";
        values["quotedNotLoaded"] = traditional ? "未能定位到該則歷史訊息。" : chinese ? "未能定位到该条历史消息。" : "Could not locate that message.";
        values["returnToLatest"] = traditional ? "回到最新訊息" : chinese ? "回到最新消息" : "Back to latest";
        values["sharedFiles"] = traditional ? "共享檔案" : chinese ? "共享文件" : "Shared files";
        values["sharedLinks"] = traditional ? "共享連結" : chinese ? "共享链接" : "Shared links";
        values["tabMembers"] = traditional ? "成員" : chinese ? "成员" : "Members";
        values["tabMedia"] = traditional ? "媒體" : chinese ? "媒体" : "Media";
        values["tabFiles"] = traditional ? "檔案" : chinese ? "文件" : "Files";
        values["tabLinks"] = traditional ? "連結" : chinese ? "链接" : "Links";
        values["tabEmpty"] = traditional ? "暫無內容" : chinese ? "暂无内容" : "Nothing here yet";
        values["viewerFailed"] = traditional ? "無法開啟媒體" : chinese ? "无法打开媒体" : "Couldn't open media";
        values["viewerPreview"] = traditional ? "原圖無法開啟，正在顯示預覽" : chinese ? "原图无法打开，正在显示预览" : "Original unavailable. Showing preview.";
        values["profileSearch"] = traditional ? "搜尋" : chinese ? "搜索" : "Search";
        values["restoreAvatar"] = traditional ? "恢復預設頭像" : chinese ? "恢复默认头像" : "Restore default photo";
        values["cropAvatar"] = traditional ? "裁剪頭像" : chinese ? "裁剪头像" : "Crop photo";
        values["cropHint"] = traditional ? "拖曳圖片調整位置，使用滑桿縮放。" : chinese ? "拖动图片调整位置，使用滑块缩放。" : "Drag to reposition. Use the slider to zoom.";
        values["avatarZoom"] = traditional ? "縮放" : chinese ? "缩放" : "Zoom";
        values["avatarSave"] = traditional ? "儲存" : chinese ? "保存" : "Save";
        values["avatarFailed"] = traditional ? "無法更新頭像，請重試。" : chinese ? "无法更新头像，请重试。" : "Couldn't update the photo. Try again.";
        values["setAvatar"] = traditional ? "設定頭像" : chinese ? "设置头像" : "Set photo";
        values["changeAvatar"] = traditional ? "更換頭像" : chinese ? "更换头像" : "Change photo";
        values["removeAvatar"] = traditional ? "移除頭像" : chinese ? "移除头像" : "Remove photo";
        values["refresh"] = traditional ? "重新整理" : chinese ? "刷新" : "Refresh";
        values["fetchMore"] = traditional ? "載入更早訊息" : chinese ? "加载更早消息" : "Load older";
        values["copyImage"] = traditional ? "複製圖片" : chinese ? "复制图片" : "Copy image";
        values["imageCopied"] = traditional ? "已複製圖片" : chinese ? "已复制图片" : "Image copied";
        values["previous"] = traditional ? "上一張" : chinese ? "上一张" : "Previous";
        values["next"] = traditional ? "下一張" : chinese ? "下一张" : "Next";
        values["pinAction"] = traditional ? "置頂" : chinese ? "置顶" : "Pin";
        values["unpinAction"] = traditional ? "取消置頂" : chinese ? "取消置顶" : "Unpin";
        values["muteAction"] = traditional ? "靜音" : chinese ? "静音" : "Mute";
        values["unmuteAction"] = traditional ? "取消靜音" : chinese ? "取消静音" : "Unmute";
        values["chatsSelectedCount"] = traditional ? "已選取 {0} 個對話" : chinese ? "已选择 {0} 个会话" : "{0} selected";
        values["chatsHiddenCount"] = traditional ? "已隱藏 {0} 個對話" : chinese ? "已隐藏 {0} 个会话" : "Hidden {0} conversations";
        values["messageHidden"] = traditional ? "已隱藏訊息" : chinese ? "已隐藏消息" : "Message hidden";
        values["messagesHiddenCount"] = traditional ? "已隱藏 {0} 則訊息" : chinese ? "已隐藏 {0} 条消息" : "Hidden {0} messages";
        values["copySelected"] = traditional ? "複製" : chinese ? "复制" : "Copy";
        values["messagesCopied"] = traditional ? "已複製到剪貼簿" : chinese ? "已复制到剪贴板" : "Copied to clipboard";
        values["clearStaged"] = traditional ? "清空" : chinese ? "清空" : "Clear";
        values["removeAttachment"] = traditional ? "移除附件" : chinese ? "移除附件" : "Remove attachment";
        values["previewVoice"] = traditional ? "試聽" : chinese ? "试听" : "Listen";
        values["stopPreview"] = traditional ? "停止" : chinese ? "停止" : "Stop";
        values["stopRecording"] = traditional ? "完成錄音" : chinese ? "完成录音" : "Stop recording";
        values["messageDisplay"] = traditional ? "訊息顯示" : chinese ? "消息显示" : "Message display";
        values["hideUnsupported"] = traditional ? "隱藏空白與不支援的訊息" : chinese ? "隐藏空白与不支持的消息" : "Hide empty & unsupported messages";
        values["hideUnsupportedBody"] = traditional ? "隱藏沒有文字或附件的空系統記錄。" : chinese ? "隐藏没有正文或附件的空系统记录。" : "Hide blank system rows that have no text or attachments.";
        values["mergeSystem"] = traditional ? "合併連續系統通知" : chinese ? "合并连续系统通知" : "Merge consecutive system notices";
        values["mergeSystemBody"] = traditional ? "將群組成員進出、更改群組名稱等連續出現的系統通知合併顯示，避免洗版。" : chinese ? "将群成员进出、改群名等连续出现的系统通知合并显示，避免刷屏。" : "Combine back-to-back system notices (such as people joining, leaving, or renaming a group) to reduce clutter.";
        values["mergeTapbacks"] = traditional ? "合併回應到原訊息" : chinese ? "合并回应到原消息" : "Attach tapbacks to messages";
        values["mergeTapbacksBody"] = traditional ? "關閉後，愛心與按讚回應會獨立顯示。" : chinese ? "关闭后，爱心和点赞回应会单独显示。" : "When off, reactions are shown as separate rows.";
        values["effectHints"] = traditional ? "顯示訊息特效提示" : chinese ? "显示消息特效提示" : "Show message effect hints";
        values["effectHintsBody"] = traditional ? "在套用特效的氣泡下方顯示重播提示。" : chinese ? "在带有特效的气泡下方显示重播提示。" : "Show replay hints below bubbles sent with effects.";
        values["debugChats"] = traditional ? "顯示偵錯對話" : chinese ? "显示调试会话" : "Show debug chats";
        values["debugChatsBody"] = traditional ? "在側欄顯示伺服器標記為僅供偵錯的對話。" : chinese ? "在侧栏显示服务器标记为仅供调试的会话。" : "Show server debug-only chats in the sidebar.";
        values["realtimeDiagnostics"] = traditional ? "即時連線診斷" : chinese ? "实时连接诊断" : "Realtime diagnostics";
        values["syncNow"] = traditional ? "立即同步" : chinese ? "立即同步" : "Sync now";
        values["reconnect"] = traditional ? "重新連線" : chinese ? "重新连接" : "Reconnect";
        values["copyLog"] = traditional ? "複製日誌" : chinese ? "复制日志" : "Copy log";
        values["clearLog"] = traditional ? "清空日誌" : chinese ? "清空日志" : "Clear log";
        values["logCopied"] = traditional ? "已複製診斷日誌" : chinese ? "已复制诊断日志" : "Diagnostics log copied";
        values["syncDone"] = traditional ? "已完成增量同步" : chinese ? "已完成增量同步" : "Delta sync finished";
        values["reconnected"] = traditional ? "已觸發重新連線" : chinese ? "已触发重新连接" : "Reconnect triggered";
        values["appBehavior"] = traditional ? "應用程式行為" : chinese ? "应用行为" : "App behavior";
        values["toggleOn"] = traditional ? "開啟" : chinese ? "开" : "On";
        values["toggleOff"] = traditional ? "關閉" : chinese ? "关" : "Off";
        return values;
    }

    public string Language { get; private set; } = ResolveSystemLanguage();
    public event EventHandler? LanguageChanged;
    public void SetLanguage(string value)
    {
        var language = Tables.ContainsKey(value) ? value : ResolveSystemLanguage();
        if (Language == language) return;
        Language = language;
        LanguageChanged?.Invoke(this, EventArgs.Empty);
    }

    public void ApplyTypography(FrameworkElement root)
    {
        // Bind Han glyph selection to our language picker, including unpackaged hosts.
        // Keep Latin and emoji native while supplying an explicit Chinese fallback.
        var traditional = Language == "zh-Hant";
        root.Language = Language switch { "zh-Hans" => "zh-CN", "zh-Hant" => "zh-TW", _ => "en-US" };
        var font = new FontFamily(traditional
            ? "Segoe UI Variable Text, Segoe UI, Microsoft JhengHei UI, Microsoft JhengHei, Microsoft YaHei UI, Segoe UI Emoji"
            : "Segoe UI Variable Text, Segoe UI, Microsoft YaHei UI, Microsoft YaHei, Microsoft JhengHei UI, Segoe UI Emoji");
        Application.Current.Resources["ContentControlThemeFontFamily"] = font;
        if (root is Control control) control.FontFamily = font;
    }
    public string this[string key] => VcfStrings.TryGetValue(Language, out var vcf) && vcf.TryGetValue(key, out var special) ? special : Tables.TryGetValue(Language, out var table) && table.TryGetValue(key, out var value) ? value : Tables["en"].GetValueOrDefault(key, key);
    private static string ResolveSystemLanguage() { var name = CultureInfo.CurrentUICulture.Name; return name.StartsWith("zh-Hant", StringComparison.OrdinalIgnoreCase) || name is "zh-TW" or "zh-HK" or "zh-MO" ? "zh-Hant" : name.StartsWith("zh", StringComparison.OrdinalIgnoreCase) ? "zh-Hans" : "en"; }
}
