using System.Globalization;

namespace MicaGo.Core.Models;

public sealed record MessageDisplayOptions(
    bool HideUnsupportedRows = true,
    bool MergeConsecutiveSystem = true,
    bool MergeTapbacks = true,
    bool ShowEffectHints = true,
    bool ShowDebugChats = false)
{
    public static MessageDisplayOptions Default { get; } = new();
}

public static class ThreadPresentation
{
    private static readonly IReadOnlyDictionary<string, (string En, string ZhHans, string ZhHant)> Effects =
        new Dictionary<string, (string, string, string)>
    {
        ["com.apple.MobileSMS.expressivesend.impact"] = ("Sent with Slam", "以震撼效果发送", "以震撼效果傳送"),
        ["com.apple.MobileSMS.expressivesend.loud"] = ("Sent with Loud", "以放大效果发送", "以放大效果傳送"),
        ["com.apple.MobileSMS.expressivesend.gentle"] = ("Sent with Gentle", "以轻柔效果发送", "以輕柔效果傳送"),
        ["com.apple.MobileSMS.expressivesend.invisibleink"] = ("Sent with Invisible Ink", "以隐形墨水发送", "以隱形墨水傳送"),
        ["com.apple.messages.effect.CKEchoEffect"] = ("Sent with Echo", "以回声效果发送", "以回聲效果傳送"),
        ["com.apple.messages.effect.CKSpotlightEffect"] = ("Sent with Spotlight", "以聚光灯效果发送", "以聚光燈效果傳送"),
        ["com.apple.messages.effect.CKHappyBirthdayEffect"] = ("Sent with Balloons", "以气球效果发送", "以氣球效果傳送"),
        ["com.apple.messages.effect.CKConfettiEffect"] = ("Sent with Confetti", "以五彩纸屑发送", "以五彩紙屑傳送"),
        ["com.apple.messages.effect.CKHeartEffect"] = ("Sent with Love", "以爱心效果发送", "以愛心效果傳送"),
        ["com.apple.messages.effect.CKLasersEffect"] = ("Sent with Lasers", "以激光效果发送", "以雷射效果傳送"),
        ["com.apple.messages.effect.CKFireworksEffect"] = ("Sent with Fireworks", "以烟花效果发送", "以煙火效果傳送"),
        ["com.apple.messages.effect.CKSparklesEffect"] = ("Sent with Celebration", "以欢庆效果发送", "以歡慶效果傳送"),
    };

    public static string ComposerPlaceholderForService(string? serviceLabel, string smsPlaceholder, string fallbackPlaceholder)
    {
        var label = (serviceLabel ?? string.Empty).Trim();
        if (label.Equals("iMessage", StringComparison.OrdinalIgnoreCase)) return "iMessage";
        if (label.Equals("SMS", StringComparison.OrdinalIgnoreCase)) return smsPlaceholder;
        if (label.Equals("RCS", StringComparison.OrdinalIgnoreCase)) return "RCS";
        return fallbackPlaceholder;
    }

    public static IReadOnlyList<Message> Build(IEnumerable<Message> source, bool isGroup, string language) =>
        Build(source, isGroup, language, MessageDisplayOptions.Default);

    public static IReadOnlyList<Message> Build(IEnumerable<Message> source, bool isGroup, string language, MessageDisplayOptions? options)
    {
        var opts = options ?? MessageDisplayOptions.Default;
        var raw=source.Where(row=>!row.IsSeparator)
            .OrderBy(row=>row.DateCreated).ThenBy(row=>row.SourceRowId)
            .ThenBy(row=>row.ChatId,StringComparer.OrdinalIgnoreCase).ThenBy(row=>row.Id,StringComparer.OrdinalIgnoreCase).ToList();
        var byId=raw.Where(row=>!row.IsReaction).GroupBy(row=>(row.ChatId,row.Id)).ToDictionary(group=>group.Key,group=>group.Last());
        var consumed=new HashSet<(string ChatId,string Id)>();
        var reactionSenders = new Dictionary<(string ChatId, string Id), Dictionary<string, string>>();
        foreach(var associated in raw.Where(row=>!row.IsRetracted&&row.AssociatedMessageType>0&&!string.IsNullOrWhiteSpace(row.AssociatedMessageGuid)))
        {
            var targetId=Target(associated.AssociatedMessageGuid);var targetKey=(associated.ChatId,targetId??string.Empty);if(targetId is null||!byId.TryGetValue(targetKey,out var target))continue;
            if(associated.AssociatedMessageType==1000&&!target.IsRetracted&&associated.Media.Count>0)
            {
                byId[targetKey]=target with{Attachments=target.Media.Concat(associated.Media).DistinctBy(item=>item.Id).ToArray()};consumed.Add((associated.ChatId,associated.Id));continue;
            }
            if (!associated.IsReaction || !opts.MergeTapbacks) continue;
            var emoji = ReactionEmoji(associated);
            if (!reactionSenders.TryGetValue(targetKey, out var senders))
                reactionSenders[targetKey] = senders = new Dictionary<string, string>();
            var sender = associated.IsOutgoing ? "me" : associated.SenderIdentity ?? associated.SenderName ?? "unknown";
            if (associated.AssociatedMessageType >= 3000)
            {
                if (string.IsNullOrEmpty(emoji) || senders.GetValueOrDefault(sender) == emoji) senders.Remove(sender);
            }
            else if (!string.IsNullOrEmpty(emoji)) senders[sender] = emoji;
            byId[targetKey] = target with { Reactions = senders.Values.ToArray() };
            consumed.Add((associated.ChatId, associated.Id));
        }

        var visible=new List<Message>();
        foreach(var original in raw)
        {
            if(consumed.Contains((original.ChatId,original.Id))||IsKeptAudioNotice(original)||IsInteractiveUpdate(original))continue;
            var row=byId.GetValueOrDefault((original.ChatId,original.Id),original);var system=IsSystem(row);
            if(system && opts.HideUnsupportedRows && IsUnsupportedEmptyRow(row)) continue;
            if(!string.IsNullOrWhiteSpace(row.ReplyToGuid))
            {
                var targetId=Target(row.ReplyToGuid);
                if (targetId is not null && byId.TryGetValue((row.ChatId, targetId), out var reply))
                {
                    row = row with
                    {
                        ReplyPreview = ReplyLabel(reply, language),
                        ReplyAttachment = PickReplyAttachment(reply),
                    };
                }
                else
                {
                    row = row with
                    {
                        ReplyPreview = Localize(language, "Original message unavailable", "原消息不可用", "原訊息無法使用"),
                        ReplyAttachment = null,
                    };
                }
            }
            if(system)row=row with{GroupTitle=SystemLabel(row, language),IsPresentationSystem=true,Attachments=row.IsRetracted?Array.Empty<Attachment>():row.Attachments};
            if(system&&opts.MergeConsecutiveSystem&&visible.Count>0&&visible[^1].IsPresentationSystem)
            {
                visible[^1]=row with{MergedSystemCount=visible[^1].MergedSystemCount+1};continue;
            }
            visible.Add(row);
        }

        var latestOutgoing=visible.FindLastIndex(row=>row.IsOutgoing&&!row.IsPresentationSystem);
        var latestRead=visible.FindLastIndex(row=>row.IsOutgoing&&row.DeliveryState==MessageDeliveryState.Read&&!row.IsPresentationSystem);
        var latestDelivered=visible.FindLastIndex(row=>row.IsOutgoing&&row.DeliveryState==MessageDeliveryState.Delivered&&!row.IsPresentationSystem);
        if(latestRead>latestDelivered)latestDelivered=-1;
        var result=new List<Message>();DateTime? lastDay=null;long? lastAt=null;
        for(var i=0;i<visible.Count;i++)
        {
            var row=visible[i];var at=row.DateCreated>0?DateTimeOffset.FromUnixTimeMilliseconds(row.DateCreated).LocalDateTime:(DateTime?)null;
            if(at is{} date&&(lastDay is null||date.Date!=lastDay.Value.Date||lastAt is null||row.DateCreated-lastAt.Value>=TimeSpan.FromHours(1).TotalMilliseconds))
            {result.Add(new Message("separator-"+row.PresentationKey,row.ChatId,"","",false,MessageDeliveryState.Delivered,IsSeparator:true,SeparatorLabel:Timestamp(date,language)));lastDay=date.Date;}
            if(row.DateCreated>0)lastAt=row.DateCreated;
            var previous=i>0?visible[i-1]:null;var next=i+1<visible.Count?visible[i+1]:null;var compactPrevious=SameRun(previous,row);var compactNext=SameRun(row,next);
            var body=MessageSemantics.VisibleText(row.Text);var bigEmoji=row.Media.Count==0&&IsBigEmoji(body);var stickerOnly=row.Media.Count>0&&row.Media.All(item=>item.IsStickerLike)&&body.Length==0;
            var incomingGroup=isGroup&&!row.IsOutgoing&&!row.IsPresentationSystem;var sameSenderPrevious=incomingGroup&&SameSender(previous,row);var sameSenderNext=incomingGroup&&SameSender(row,next);
            result.Add(row with
            {
                CompactWithPrevious=compactPrevious,CompactWithNext=compactNext,ShowBubbleTail=!row.IsPresentationSystem&&(!compactNext||(next is not null&&IsBigEmoji(MessageSemantics.VisibleText(next.Text)))),
                ShowFooter=row.IsOutgoing&&!row.IsPresentationSystem&&(row.DeliveryState==MessageDeliveryState.Failed||row.IsEdited||(!isGroup&&(i==latestOutgoing||i==latestRead||i==latestDelivered))),IsBigEmoji=bigEmoji,IsStickerOnly=stickerOnly,
                ShowSenderLabel=incomingGroup&&!sameSenderPrevious,ShowSenderAvatar=incomingGroup&&!sameSenderNext,
                EffectLabel=row.IsPresentationSystem||!opts.ShowEffectHints?null:Effect(row.ExpressiveSendStyleId, language),ReserveSenderAvatarSpace=incomingGroup
            });
        }
        return result;
    }

    private static bool IsSystem(Message row)=>row.IsRetracted||row.IsServiceEvent||row.IsReaction||row.SemanticKind is "deleted" or "unavailable" or "missing_attachment_rows" or "empty_edited_residue"||MessageSemantics.VisibleText(row.Text).Length==0&&row.Media.Count==0&&string.IsNullOrWhiteSpace(row.BalloonBundleId);
    private static bool IsUnsupportedEmptyRow(Message row)=>!row.IsRetracted&&!row.IsServiceEvent&&!row.IsReaction&&row.SemanticKind is not ("deleted" or "unavailable" or "missing_attachment_rows" or "empty_edited_residue")&&MessageSemantics.VisibleText(row.Text).Length==0&&row.Media.Count==0&&string.IsNullOrWhiteSpace(row.BalloonBundleId);
    private static bool IsInteractiveUpdate(Message row)=>row.AssociatedMessageType>=4000&&!string.IsNullOrWhiteSpace(row.AssociatedMessageGuid)&&!string.IsNullOrWhiteSpace(row.BalloonBundleId);
    private static bool IsKeptAudioNotice(Message row)=>row.ItemType==5&&!string.IsNullOrWhiteSpace(row.Subject);
    private static string Localize(string language, string en, string zhHans, string zhHant) => language switch
    {
        "zh-Hant" => zhHant,
        "zh-Hans" => zhHans,
        _ => en,
    };
    private static string SystemLabel(Message row, string language)
    {
        var text=MessageSemantics.VisibleText(row.Text);
        if(row.IsRetracted||row.SemanticKind is "missing_attachment_rows" or "empty_edited_residue")
            return row.IsOutgoing
                ? Localize(language, "You unsent a message", "你撤回了一条消息", "你收回了一則訊息")
                : Localize(language, $"{DisplaySender(row)} unsent a message", $"{DisplaySender(row)} 撤回了一条消息", $"{DisplaySender(row)} 收回了一則訊息");
        if(row.IsServiceEvent)
            return text.Length>0?text:Localize(language, "Conversation event", "会话事件", "對話事件");
        if(row.IsReaction)
        {
            var emoji=ReactionEmoji(row)??"";
            return row.AssociatedMessageType>=3000
                ? Localize(language, $"Removed a {emoji} reaction", $"移除了 {emoji} 回应", $"移除了 {emoji} 回應")
                : Localize(language, $"{emoji} Reacted to a message", $"{emoji} 回应了一条消息", $"{emoji} 回應了一則訊息");
        }
        return row.SemanticKind=="deleted"
            ? Localize(language, "Message deleted", "消息已删除", "訊息已刪除")
            : row.SemanticKind=="unavailable"
                ? Localize(language, "Message unavailable", "消息不可用", "訊息無法使用")
                : Localize(language, "Unsupported message", "暂不支持的消息", "暫不支援的訊息");
    }
    private static Attachment? PickReplyAttachment(Message row)
    {
        if (row.IsRetracted || row.Media.Count == 0) return null;
        Attachment? fallback = null;
        foreach (var att in row.Media)
        {
            if (att.IsOpaquePreviewPayload || att.IsLinkPreview) continue;
            if (att.IsImage || att.IsVideo) return att;
            fallback ??= att;
        }
        return fallback;
    }

    private static string ReplyLabel(Message row, string language)
    {
        var sender=row.IsOutgoing?Localize(language, "You", "你", "你"):DisplaySender(row);
        var text=MessageSemantics.VisibleText(row.Text);
        if (text.Length > 0) return $"{sender}: {text}";
        var attachment = PickReplyAttachment(row);
        if (attachment is not null)
        {
            if (attachment.IsStickerLike) return $"{sender}: {Localize(language, "Sticker", "贴纸", "貼圖")}";
            if (attachment.IsImage) return $"{sender}: {Localize(language, "Photo", "照片", "照片")}";
            if (attachment.IsVideo) return $"{sender}: {Localize(language, "Video", "视频", "影片")}";
            if (attachment.IsAudio) return $"{sender}: {Localize(language, "Voice message", "语音消息", "語音訊息")}";
            if (!string.IsNullOrWhiteSpace(attachment.FileName)) return $"{sender}: {attachment.FileName}";
        }
        return $"{sender}: {(row.AttachmentLabel??Localize(language, "Attachment", "附件", "附件"))}";
    }
    private static string DisplaySender(Message row)=>string.IsNullOrWhiteSpace(row.SenderName)?row.SenderIdentity??"Unknown":row.SenderName;
    private static bool SameRun(Message? left,Message? right)=>left is not null&&right is not null&&!left.IsPresentationSystem&&!right.IsPresentationSystem&&left.IsOutgoing==right.IsOutgoing&&(left.IsOutgoing||Identity(left)==Identity(right))&&left.DateCreated>0&&right.DateCreated>0&&Math.Abs(right.DateCreated-left.DateCreated)<=TimeSpan.FromMinutes(5).TotalMilliseconds;
    private static bool SameSender(Message? left,Message? right)=>left is not null&&right is not null&&!left.IsOutgoing&&!right.IsOutgoing&&Identity(left).Length>0&&Identity(left)==Identity(right)&&left.DateCreated>0&&right.DateCreated>0&&Math.Abs(right.DateCreated-left.DateCreated)<=TimeSpan.FromMinutes(5).TotalMilliseconds;
    private static string Identity(Message row)=>(row.SenderIdentity??row.SenderName??string.Empty).Trim().ToLowerInvariant();
    /// <summary>Normalises an associated/reply guid ("p:0/GUID", "bp:GUID") to the bare message guid.</summary>
    public static string? NormalizeTarget(string? value){var raw=value?.Trim();if(string.IsNullOrEmpty(raw))return null;if(raw.StartsWith("p:",StringComparison.Ordinal)||raw.StartsWith("bp:",StringComparison.Ordinal))raw=raw[(raw.IndexOf(':')+1)..];var slash=raw.IndexOf('/');if(slash>=0)raw=raw[(slash+1)..];return raw.TrimStart('+');}
    private static string? Target(string? value)=>NormalizeTarget(value);
    private static string? ReactionEmoji(Message message) => !message.IsReaction ? null : (message.AssociatedMessageType % 1000) switch
    {
        0 => "❤️", 1 => "👍", 2 => "👎", 3 => "😂", 4 => "‼️", 5 => "❓",
        6 => message.AssociatedMessageEmoji?.Trim(), _ => null
    };
    private static string? Effect(string? id, string language)
    {
        if (string.IsNullOrWhiteSpace(id)) return null;
        if (Effects.TryGetValue(id, out var label))
            return Localize(language, label.En, label.ZhHans, label.ZhHant);
        return Localize(language, "Sent with an effect", "以特效发送", "以特效傳送");
    }
    private static bool IsBigEmoji(string text) => FlagEmojiSemantics.IsBigEmoji(text);
    private static string Timestamp(DateTime value,string language){var culture=language switch{"zh-Hans"=>CultureInfo.GetCultureInfo("zh-CN"),"zh-Hant"=>CultureInfo.GetCultureInfo("zh-TW"),_=>CultureInfo.CurrentCulture};var time=value.ToString("t",culture);var days=(DateTime.Today-value.Date).Days;if(days<=0)return time;if(days==1)return (language.StartsWith("zh",StringComparison.Ordinal)?"昨天 ":"Yesterday ")+time;if(days<7)return value.ToString("dddd",culture)+" "+time;return value.ToString("d",culture)+" "+time;}
}
