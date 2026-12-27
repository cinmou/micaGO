using MicaGo.Core.Connection;
using MicaGo.Core.Models;
using MicaGo.Infrastructure.Contacts;
using MicaGo.Infrastructure.Connection;

var tests = new (string Name, Action Run)[]
{
    ("optional pairing QR validation", PairingQrTests.Run),
    ("secure pairing, TLS pinning and downgrade rejection", MicaGo.Core.ContractTests.DeviceSecurityTests.Run),
    ("v1 payload", ParsesV1),
    ("v2 LAN first payload", ParsesV2),
    ("v3 candidate filtering", ParsesV3),
    ("missing token rejection", RejectsMissingToken),
    ("websocket derivation", DerivesWebSocketUrl),
    ("attachment placeholder reconciliation", ReconcilesAttachmentPlaceholder),
    ("ambiguous attachment fallback", RefusesAmbiguousAttachmentFallback),
    ("stable presentation key", PreservesPresentationKey),
    ("route-qualified message identity", KeepsRouteQualifiedMessagesDistinct),
    ("attachment preview normalization", NormalizesAttachmentPreviews),
    ("Flutter-compatible unread badge and per-route advancement", ChatUnreadTests.Run),
    ("stable chat row notifications", UpdatesChatRowInPlace),
    ("stable merged contact reorder", KeepsMergedContactRowStable),
    ("contact split, merge scope and send route capabilities", ContactConversationTests.Run),
    ("readable text on custom bubble colors", () => {
        if (!TextContrast.UseDarkText(255,255,255) || TextContrast.UseDarkText(0,0,0)
            || !TextContrast.UseDarkText(0,200,0) || TextContrast.UseDarkText(47,58,115))
            throw new Exception("Bubble text must use the higher sRGB contrast ratio.");
    }),
    ("stable message row notifications", UpdatesMessageRowInPlace),
    ("vCard folded and escaped contacts", ParsesVCardContacts),
    ("private and group presentation", PresentsPrivateAndGroupThreads),
    ("reaction and system merging", MergesReactionAndSystemRows),
    ("custom emoji reactions and sender-scoped removal", CustomReactionTests.Run),
    ("Twemoji flag-only segmentation", SegmentsOnlyFlagEmoji),
    ("Twemoji Emoji 17 fallback segmentation", SegmentsEmoji17Fallback),
    ("compound and flag big-emoji counting", CountsCompoundBigEmojis),
    ("native Windows device registration", BuildsWindowsDeviceRegistration),
    ("late snapshot keeps live rows", MergeSnapshotKeepsLiveRows),
    ("snapshot rejects rows from another chat", MergeSnapshotRejectsOtherChats),
    ("snapshot confirms rapid pending rows one-to-one", MergeSnapshotConfirmsPendingOneToOne),
    ("footer follows latest optimistic send state", FooterFollowsLatestOptimisticSend),
    ("Flutter-compatible link preview metadata", ParsesLinkPreviewMetadata),
    ("update check version compare", ComparesReleaseVersions),
    ("snapshot drops server-side deletes", MergeSnapshotDropsDeletedRows),
    ("route card status, in-use row and order", RouteSelectionTests.Run),
    ("emoji variation selector reconciliation", ReconcilesEmojiVariationSelectors),
    ("balanced chat image sizing", ComputesBalancedChatImageSizes),
    ("retracted messages drop attachments in presentation", ExcludesRetractedMediaFromPresentation),
    ("offline middle-gap detection and window replacement", DetectsAndReplacesDisjointHistoryWindows),
    ("expanded attachment extensions and URL extraction", ParsesExpandedAttachmentsAndUrls),
    ("localized thread presentation and display options", AppliesLocalizedPresentationAndDisplayOptions),
    ("local cache same-millisecond pagination, detail index, and search", LocalCachePaginationDetailsAndSearch),
    ("composer placeholder matches active service", ComposerPlaceholderMatchesService),
    ("favicon origin, HTML discovery, and disk cache offline hit", FaviconDiscoveryAndDiskCache),
    ("reply quotes attach quoted media and localized kind labels", ReplyQuotePreservesMediaAndLabels),
};

var failures = 0;
foreach (var test in tests)
{
    try
    {
        test.Run();
        Console.WriteLine($"PASS {test.Name}");
    }
    catch (Exception exception)
    {
        failures++;
        Console.Error.WriteLine($"FAIL {test.Name}: {exception.Message}");
    }
}

try { await OutgoingSendTests.RunAsync(); Console.WriteLine("PASS durable text/file sends, explicit retry, forwarding and legacy migration"); }
catch(Exception exception){failures++;Console.Error.WriteLine($"FAIL outgoing sends: {exception.Message}");}
try { await RealtimeSyncTests.RunAsync(); Console.WriteLine("PASS realtime delta dedup and websocket hint"); }
catch(Exception exception){failures++;Console.Error.WriteLine($"FAIL realtime delta dedup and websocket hint: {exception.Message}");}
try { await HiddenChatStoreTests.RunAsync(); Console.WriteLine("PASS legacy hidden records and message restore"); }
catch(Exception exception){failures++;Console.Error.WriteLine($"FAIL legacy hidden records and message restore: {exception.Message}");}
try { await ServerContactsSyncTests.RunAsync(); Console.WriteLine("PASS Mac contacts one-way sync, local vCard priority and lazy avatars"); }
catch(Exception exception){failures++;Console.Error.WriteLine($"FAIL server contacts sync: {exception.Message}");}

try { await ChatPreferenceSyncTests.RunAsync(); Console.WriteLine("PASS cross-device preferences, offline replay, conflicts and server scope"); }
catch(Exception exception){failures++;Console.Error.WriteLine($"FAIL chat preferences: {exception.Message}");}

try { await MessagePreferenceSyncTests.RunAsync(); Console.WriteLine("PASS message hiding sync, route scope, durable queue and conflicts"); }
catch(Exception exception){failures++;Console.Error.WriteLine($"FAIL message preferences: {exception.Message}");}

try {await LateSendConfirmationTests.RunAsync();Console.WriteLine("PASS late send confirmation and durable upload cleanup");}
catch(Exception exception){failures++;Console.Error.WriteLine($"FAIL late send confirmation: {exception.Message}");}
try {await ReadStateSyncTests.RunAsync();Console.WriteLine("PASS cross-device read positions, durable replay, scope and endpoint refresh");}
catch(Exception exception){failures++;Console.Error.WriteLine($"FAIL read state: {exception.Message}");}
try {await ConnectionStoreTests.RunAsync();Console.WriteLine("PASS serialized profile save, load and disconnect");}
catch(Exception exception){failures++;Console.Error.WriteLine($"FAIL connection store: {exception.Message}");}
try {await CredentialSessionTests.RunAsync();Console.WriteLine("PASS terminal credential rejection, late responses and media lock");}
catch(Exception exception){failures++;Console.Error.WriteLine($"FAIL credential rejection: {exception.Message}");}
try { await NotificationReplyTests.RunAsync(); Console.WriteLine("PASS notification reply scope, ordinary send and uncertain delivery"); }
catch(Exception exception){failures++;Console.Error.WriteLine($"FAIL notification reply: {exception.Message}");}
try { await PoorNetworkRecoveryTests.RunAsync(); Console.WriteLine("PASS poor-network sync isolation, probe timeouts, 401 propagation and chaos recovery"); }
catch(Exception exception){failures++;Console.Error.WriteLine($"FAIL poor-network recovery: {exception.Message}");}

return failures == 0 ? 0 : 1;

static void ParsesV1()
{
    var payload = PairingPayloadParser.Parse("""{"baseUrl":"https://go.example.com/path","websocketUrl":"wss://go.example.com/ws","token":"secret"}""");
    Equal(1, payload.Version);
    Equal("https://go.example.com", payload.Endpoints.Single().BaseUrl);
    Equal("wss://go.example.com/ws", payload.Endpoints.Single().WebSocketUrl);
}

static void ParsesV2()
{
    var payload = PairingPayloadParser.Parse("""
        {"version":2,"mode":"lanFirst","token":"secret","endpoints":[
          {"kind":"public","baseUrl":"https://public.example.com","priority":2},
          {"kind":"lan","baseUrl":"http://192.168.1.9:3000","priority":1}
        ]}
        """);
    Equal(ConnectionMode.LanFirst, payload.Mode);
    Equal(EndpointKind.Lan, payload.Endpoints[0].Kind);
    Equal(2, payload.Endpoints.Count);
}

static void ParsesV3()
{
    var payload = PairingPayloadParser.Parse("""
        {"version":3,"token":"secret","configRevision":"r2","candidates":[
          {"kind":"local","baseUrl":"http://127.0.0.1:3000"},
          {"kind":"lan","baseUrl":"http://192.168.1.8:3000","disabled":true},
          {"kind":"lan","baseUrl":"http://192.168.1.9:3000"},
          {"kind":"public","baseUrl":"https://go.example.com"}
        ]}
        """);
    Equal("r2", payload.ConfigRevision);
    Equal(2, payload.Endpoints.Count);
    True(payload.Endpoints.All(endpoint => endpoint.Kind != EndpointKind.Local));
}

static void RejectsMissingToken()
{
    try
    {
        PairingPayloadParser.Parse("""{"baseUrl":"https://go.example.com"}""");
    }
    catch (PairingPayloadException)
    {
        return;
    }

    throw new InvalidOperationException("Payload without a token was accepted.");
}

static void DerivesWebSocketUrl()
{
    Equal("ws://192.168.1.9:3000/ws", EndpointUrls.DeriveWebSocketUrl("http://192.168.1.9:3000/anything"));
    Equal("wss://go.example.com/ws", EndpointUrls.DeriveWebSocketUrl("https://go.example.com"));
}

static void ReconcilesAttachmentPlaceholder()
{
    var localAttachment = new Attachment("local-a", "photo.heic", "image/heic", 123);
    var serverAttachment = new Attachment("server-a", "photo.jpg", "image/jpeg", 456);
    var local = new Message("local-1", "chat", "", "", true, MessageDeliveryState.Sending, DateCreated: 1000, Attachments: [localAttachment], IsPending: true);
    var server = new Message("server-1", "chat", "\uFFFC", "", true, MessageDeliveryState.Sent, DateCreated: 1200, Attachments: [serverAttachment]);
    True(MessageSemantics.ShouldReconcile(local, server));
}

static void RefusesAmbiguousAttachmentFallback()
{
    var attachment = new Attachment("a", "first.jpg", "image/jpeg", 100);
    var one = new Message("local-1", "chat", "", "", true, MessageDeliveryState.Sending, DateCreated: 1000, Attachments: [attachment], IsPending: true);
    var two = one with { Id = "local-2", DateCreated = 1001, Attachments = [attachment with { FileName = "second.jpg", Size = 101 }] };
    var server = new Message("server", "chat", "", "", true, MessageDeliveryState.Sent, DateCreated: 1200, Attachments: [attachment with { FileName = "converted.bin", Size = 999 }]);
    True(MessageSemantics.MatchingPending([one, two], server) is null);
}

static void PreservesPresentationKey()
{
    var pending=new Message("local-1","chat","hello","",true,MessageDeliveryState.Sending,DateCreated:1000,IsPending:true,PresentationId:"row-1");
    var server=new Message("server-1","chat","hello","",true,MessageDeliveryState.Sent,DateCreated:1100);
    var confirmed=MessageSemantics.ReconcilePresentation(pending,server);
    Equal("row-1",confirmed.PresentationKey);
    Equal(1000L,confirmed.DateCreated);
    Equal("server-1",confirmed.Id);
    Equal(MessageDeliveryState.Sent,confirmed.DeliveryState);
}

static void NormalizesAttachmentPreviews()
{
    Equal("[Attachment]", MessageSemantics.PreviewText("obj"));
    Equal("[Attachment]", MessageSemantics.PreviewText("\uFFFC"));
    Equal("hello", MessageSemantics.PreviewText(" hello "));
    var attachment = new Attachment("a", "photo.heic", "image/heic", 123);
    var message = new Message("m", "chat", "object", "", false, MessageDeliveryState.Read, Attachments: [attachment]);
    Equal("[Attachment]", MessageSemantics.PreviewText(message));
}

static void UpdatesChatRowInPlace()
{
    var row = new ChatSummary("chat", "Jane", "old", "1m", 0, "J");
    var changed = new HashSet<string>();
    row.PropertyChanged += (_, args) => changed.Add(args.PropertyName!);
    row.UpdateFrom(row with { Preview = "new", Time = "now", UnreadCount = 1, HasUnread = true });
    Equal("new", row.Preview);
    Equal(1, row.UnreadCount);
    True(changed.SetEquals([nameof(ChatSummary.Preview), nameof(ChatSummary.Time), nameof(ChatSummary.UnreadCount), nameof(ChatSummary.HasUnread)]));
}

static void ParsesVCardContacts()
{
    var cards=VcfContactImporter.Parse("BEGIN:VCARD\r\nVERSION:3.0\r\nUID:urn:uuid:11111111-2222-3333-4444-555555555555\r\nFN:Doe\\, Jane\r\nEMAIL:jane@example.com\r\nTEL;TYPE=CELL:+1 555\r\n 0100\r\nPHOTO;ENCODING=b;TYPE=PNG:AQID\r\n BA==\r\nEND:VCARD\r\n");
    Equal(1,cards.Count);Equal("Doe, Jane",cards[0].DisplayName);Equal("jane@example.com",cards[0].Identities[0]);Equal("+1 5550100",cards[0].Identities[1]);Equal("image/png",cards[0].PhotoMimeType!);Equal(4,cards[0].PhotoBytes!.Length);Equal("11111111-2222-3333-4444-555555555555",cards[0].StableId!);
}

static void PresentsPrivateAndGroupThreads()
{
    var a=new Message("a","chat","one","10:00",false,MessageDeliveryState.Read,SenderName:"Jane",DateCreated:1000,SenderIdentity:"jane@example.com");
    var b=a with{Id="b",Text="two",DateCreated=2000};var outgoing=new Message("c","chat","ok","10:01",true,MessageDeliveryState.Delivered,DateCreated:3000);
    var group=ThreadPresentation.Build([a,b,outgoing],true,"en").Where(row=>!row.IsSeparator).ToArray();
    True(group[0].ShowSenderLabel);True(!group[0].ShowSenderAvatar);True(!group[1].ShowSenderLabel);True(group[1].ShowSenderAvatar);True(!group[2].ShowFooter);
    var direct=ThreadPresentation.Build([a,outgoing],false,"en").Where(row=>!row.IsSeparator).ToArray();
    True(!direct[0].ShowSenderLabel);True(!direct[0].ReserveSenderAvatarSpace);True(direct[1].ShowFooter);
}

static void MergesReactionAndSystemRows()
{
    var target=new Message("target","chat","hello","",false,MessageDeliveryState.Read,DateCreated:1000,SenderIdentity:"jane");
    var reaction=new Message("reaction","chat","","",true,MessageDeliveryState.Sent,DateCreated:1100,AssociatedMessageGuid:"p:0/target",AssociatedMessageType:2001);
    var system1=new Message("s1","chat","","",false,MessageDeliveryState.Read,DateCreated:2000,SemanticKind:"service_event");
    var system2=system1 with{Id="s2",DateCreated=2100};
    var rows=ThreadPresentation.Build([target,reaction,system1,system2],false,"en").Where(row=>!row.IsSeparator).ToArray();
    Equal(2,rows.Length);Equal("👍",rows[0].Reactions!.Single());Equal(2,rows[1].MergedSystemCount);True(rows[1].IsPresentationSystem);
}

static void SegmentsOnlyFlagEmoji()
{
    var segments = FlagEmojiSemantics.Split("A🇮🇪🏴󠁧󠁢󠁥󠁮󠁧󠁿🇦🇦🏳️‍🌈🏴‍☠️🏁💀😀Z");
    Equal("1f1ee-1f1ea", segments.Single(item => item.Text == "🇮🇪").AssetKey!);
    Equal("1f3f4-e0067-e0062-e0065-e006e-e0067-e007f", segments.Single(item => item.Text == "🏴󠁧󠁢󠁥󠁮󠁧󠁿").AssetKey!);
    var plain = segments.Single(item => item.Text.Contains("🏳️‍🌈", StringComparison.Ordinal));
    True(plain.AssetKey is null);
    True(plain.Text.Contains("🇦🇦", StringComparison.Ordinal));
    True(plain.Text.Contains("🏴‍☠️🏁💀😀", StringComparison.Ordinal));
}

static void SegmentsEmoji17Fallback()
{
    var segments = FlagEmojiSemantics.Split("A🇮🇪🫪🧑‍🩰😀Z", includeFlags: false, includeEmoji17: true);
    True(segments.Single(item => item.Text.Contains("🇮🇪", StringComparison.Ordinal)).AssetKey is null);
    Equal("1faea", segments.Single(item => item.Text == "🫪").AssetKey!);
    Equal("1f9d1-200d-1fa70", segments.Single(item => item.Text == "🧑‍🩰").AssetKey!);
    True(segments.Single(item => item.Text.Contains("😀", StringComparison.Ordinal)).AssetKey is null);
}

static void CountsCompoundBigEmojis()
{
    Equal(1, FlagEmojiSemantics.CountBigEmojis("🇨🇳"));
    Equal(3, FlagEmojiSemantics.CountBigEmojis("🇨🇳🇺🇸🇯🇵"));
    Equal(0, FlagEmojiSemantics.CountBigEmojis("🇨🇳🇺🇸🇯🇵🇬🇧"));
    Equal(3, FlagEmojiSemantics.CountBigEmojis("🏴󠁧󠁢󠁥󠁮󠁧󠁿🏴󠁧󠁢󠁳󠁣󠁴󠁿🏴󠁧󠁢󠁷󠁬󠁳󠁿"));
    Equal(1, FlagEmojiSemantics.CountBigEmojis("🐦‍🔥"));
    Equal(1, FlagEmojiSemantics.CountBigEmojis("❤️‍🔥"));
    Equal(1, FlagEmojiSemantics.CountBigEmojis("🧑‍🩰"));
    Equal(1, FlagEmojiSemantics.CountBigEmojis("👨🏻‍🐰‍👨🏼"));
    Equal(1, FlagEmojiSemantics.CountBigEmojis("👨‍👩‍👧‍👦"));
    Equal(3, FlagEmojiSemantics.CountBigEmojis("🐦‍🔥 ❤️‍🔥 🇨🇳"));
    Equal(3, FlagEmojiSemantics.CountBigEmojis("1️⃣2️⃣3️⃣"));
    Equal(0, FlagEmojiSemantics.CountBigEmojis("hi 😀"));
    Equal(0, FlagEmojiSemantics.CountBigEmojis("a\u200D😀"));
    Equal(0, FlagEmojiSemantics.CountBigEmojis("🇨"));
    Equal("cn", FlagEmojiSemantics.FlagPngStem("1f1e8-1f1f3")!);
    Equal("gb-eng", FlagEmojiSemantics.FlagPngStem("1f3f4-e0067-e0062-e0065-e006e-e0067-e007f")!);
    Equal("gb-sct", FlagEmojiSemantics.FlagPngStem("1f3f4-e0067-e0062-e0073-e0063-e0074-e007f")!);
    Equal("gb-wls", FlagEmojiSemantics.FlagPngStem("1f3f4-e0067-e0062-e0077-e006c-e0073-e007f")!);
}

static void BuildsWindowsDeviceRegistration()
{
    var profile=new ConnectionProfile("micaGO","http://192.168.1.2:3000","ws://192.168.1.2:3000/ws",ConnectionMode.LanFirst,"",[
        new ConnectionEndpoint(EndpointKind.Lan,"http://192.168.1.2:3000","ws://192.168.1.2:3000/ws"),
        new ConnectionEndpoint(EndpointKind.Public,"https://go.example.com","wss://go.example.com/ws")]);
    var registration=DevicePresenceService.CreateRegistration(profile,"windows-test",true);
    Equal("windows-test",registration.Id);Equal("windows",registration.Platform);Equal("native",registration.ClientType);Equal("none",registration.PushProvider);Equal("lan_public",registration.Mode);True(registration.Background);True(!registration.PushEnabled);
}

// C74: SelectChatAsync loads three snapshots while realtime frames append rows.
// A wholesale replace let a late snapshot wipe live arrivals (they flickered in
// and vanished); the merge must keep them, and keep in-flight pending sends.
static void MergeSnapshotKeepsLiveRows()
{
    var older = new Message("m1", "chat", "one", "", false, MessageDeliveryState.Read, DateCreated: 1000);
    var live = new Message("m2", "chat", "live", "", false, MessageDeliveryState.Read, DateCreated: 3000);
    var pending = new Message("local-1", "chat", "typing", "", true, MessageDeliveryState.Sending, DateCreated: 3100, IsPending: true, PresentationId: "row-1");
    // The snapshot was taken before m2/local-1 existed.
    var merged = MessageSemantics.MergeSnapshot([older, live, pending], [older]);
    Equal(3, merged.Count);
    Equal("m1,m2,local-1", string.Join(',', merged.Select(row => row.Id)));
    Equal("row-1", merged[2].PresentationKey);
}

static void MergeSnapshotDropsDeletedRows()
{
    var kept = new Message("m1", "chat", "one", "", false, MessageDeliveryState.Read, DateCreated: 2000);
    var deleted = new Message("m0", "chat", "gone", "", false, MessageDeliveryState.Read, DateCreated: 1000);
    // A row older than the snapshot window that the snapshot no longer lists was
    // deleted server-side and must not be resurrected.
    var merged = MessageSemantics.MergeSnapshot([deleted, kept], [kept]);
    Equal(1, merged.Count);
    Equal("m1", merged[0].Id);
}

static void KeepsRouteQualifiedMessagesDistinct()
{
    var left=new Message("shared","route-a","hello","",false,MessageDeliveryState.Read,DateCreated:1000,SourceRowId:1);
    var right=new Message("shared","route-b","world","",false,MessageDeliveryState.Read,DateCreated:1001,SourceRowId:2);
    var merged=MessageSemantics.MergeSnapshot([], [left,right]);
    Equal(2,merged.Count);True(left.TimelineKey!=right.TimelineKey);
    var pending=new Message("local","route-a","same","",true,MessageDeliveryState.Sending,DateCreated:2000,IsPending:true);
    var confirmation=new Message("server","route-b","same","",true,MessageDeliveryState.Sent,DateCreated:2001);
    True(!MessageSemantics.ShouldReconcile(pending,confirmation));
}

static void KeepsMergedContactRowStable()
{
    var row = new ChatSummary("route-a", "Jane", "old", "1m", 0, "J", UpdatedAt: 100, RouteIds: ["route-a", "route-b"], PrimaryRouteId: "route-a", ContactId:"contact-jane");
    var refreshed = new ChatSummary("route-b", "Jane Renamed", "new", "now", 0, "J", UpdatedAt: 200, RouteIds: ["route-b", "route-a", "route-c"], PrimaryRouteId: "route-b", ContactId:"contact-jane");
    Equal(row.ListKey, refreshed.ListKey);
    row.UpdateFrom(refreshed);
    Equal("route-a", row.Id);
    Equal("route-b", row.PrimaryRouteId);
    Equal("new", row.Preview);Equal("Jane Renamed",row.Title);
    var json = System.Text.Json.JsonSerializer.Serialize(row);
    True(!json.Contains("ListKey", StringComparison.Ordinal));
    True(System.Text.Json.JsonSerializer.Deserialize<ChatSummary>(json) is not null);

    var other = new ChatSummary("route-c", "Alex", "hello", "2m", 0, "A", UpdatedAt: 150);
    var rows = new ChatListCollection { other, row };
    var moveCount = 0;
    var resetOrReplace = 0;
    ChatListMutationEventArgs? mutation = null;
    rows.CollectionChanged += (_, args) =>
    {
        if (args.Action == System.Collections.Specialized.NotifyCollectionChangedAction.Move) moveCount++;
        if (args.Action is System.Collections.Specialized.NotifyCollectionChangedAction.Reset or System.Collections.Specialized.NotifyCollectionChangedAction.Replace) resetOrReplace++;
    };
    rows.Mutated += (_, args) => mutation = args;
    rows.Apply([row, other], true);

    True(ReferenceEquals(row, rows[0]));
    Equal(1, moveCount);
    Equal(0, resetOrReplace);
    Equal(1, mutation?.Moves.Count ?? 0);
    True(mutation?.Animate == true);
}

static void UpdatesMessageRowInPlace()
{
    var pending=new Message("local-1","chat","hello","",true,MessageDeliveryState.Sending,DateCreated:1000,IsPending:true,PresentationId:"row-1");
    var row=new MessageRow(pending,MessageEntranceKind.LocalSend);
    var changes=0;
    row.PropertyChanged+=(_,args)=>{if(args.PropertyName==nameof(MessageRow.Value))changes++;};
    True(row.Update(pending with{DeliveryState=MessageDeliveryState.Sent}));
    Equal("row-1",row.PresentationKey);
    Equal(MessageDeliveryState.Sent,row.Value.DeliveryState);
    Equal(1,changes);
    True(!row.Update(row.Value));
    Equal(1,changes);
    True(row.TryConsumeEntrance(out var entrance));
    Equal(MessageEntranceKind.LocalSend,entrance);
    True(!row.TryConsumeEntrance(out entrance));
    Equal(MessageEntranceKind.None,entrance);
}

static void MergeSnapshotRejectsOtherChats()
{
    var previous = new Message("a1", "chat-a", "from A", "", false, MessageDeliveryState.Read, DateCreated: 3000);
    var current = new Message("b1", "chat-b", "from B", "", false, MessageDeliveryState.Read, DateCreated: 2000);
    var pendingFromPrevious = new Message("local-a", "chat-a", "pending A", "", true, MessageDeliveryState.Sending, DateCreated: 4000, IsPending: true);
    var allowed = new HashSet<string>(["chat-b"], StringComparer.OrdinalIgnoreCase);

    var merged = MessageSemantics.MergeSnapshot([previous, pendingFromPrevious], [current], allowed);

    Equal(1, merged.Count);
    Equal("chat-b", merged[0].ChatId);
    Equal("b1", merged[0].Id);
}

static void MergeSnapshotConfirmsPendingOneToOne()
{
    var first = new Message("local-1", "chat", "same", "", true, MessageDeliveryState.Sending, DateCreated: 1000, IsPending: true, PresentationId: "row-1");
    var second = new Message("local-2", "chat", "same", "", true, MessageDeliveryState.Sending, DateCreated: 1001, IsPending: true, PresentationId: "row-2");
    var serverFirst = new Message("server-1", "chat", "same", "", true, MessageDeliveryState.Sent, DateCreated: 1000);
    var serverSecond = new Message("server-2", "chat", "same", "", true, MessageDeliveryState.Sent, DateCreated: 1001);

    var merged = MessageSemantics.MergeSnapshot([first, second], [serverFirst, serverSecond]);

    Equal(2, merged.Count);
    Equal("server-1,server-2", string.Join(',', merged.Select(row=>row.Id)));
    Equal("row-1,row-2", string.Join(',', merged.Select(row=>row.PresentationKey)));
    True(merged.All(row=>!row.IsPending&&row.DeliveryState==MessageDeliveryState.Sent));
}

static void FooterFollowsLatestOptimisticSend()
{
    var first = new Message("local-1", "chat", "one", "", true, MessageDeliveryState.Sending, DateCreated: 1000, IsPending: true, PresentationId: "row-1");
    var second = new Message("local-2", "chat", "two", "", true, MessageDeliveryState.Sending, DateCreated: 1001, IsPending: true, PresentationId: "row-2");
    var sending = ThreadPresentation.Build([first, second], false, "en").Where(row=>!row.IsSeparator).ToArray();
    True(!sending[0].ShowFooter);
    True(sending[1].ShowFooter);
    Equal(MessageDeliveryState.Sending, sending[1].DeliveryState);

    var sentUnconfirmed = second with { DeliveryState = MessageDeliveryState.Sent };
    var awaitingMatch = ThreadPresentation.Build([first, sentUnconfirmed], false, "en").Where(row=>!row.IsSeparator).ToArray();
    True(!awaitingMatch[0].ShowFooter);
    True(awaitingMatch[1].ShowFooter);
    Equal(MessageDeliveryState.Sent, awaitingMatch[1].DeliveryState);
    Equal("row-2", awaitingMatch[1].PresentationKey);
    foreach(var group in new[]{false,true}) {
        var failed=first with{DeliveryState=MessageDeliveryState.Failed};
        var rows=ThreadPresentation.Build([failed,sentUnconfirmed],group,"en").Where(row=>!row.IsSeparator).ToArray();
        True(rows[0].ShowFooter);
    }
}

static void ParsesLinkPreviewMetadata()
{
    var urls = LinkPreviewSemantics.UrlsInText("See www.example.com/story, now");
    Equal(1, urls.Count);
    Equal("https://www.example.com/story", urls[0]);

    const string html = """
        <html><head>
        <meta content="Example Site" property="og:site_name">
        <meta name="twitter:title" content="A &amp; B">
        <meta property="og:description" content="Preview description">
        <meta content="/images/card.jpg" property="og:image">
        </head></html>
        """;
    var metadata = LinkPreviewSemantics.ParseHtml("https://example.com/posts/1", html);
    Equal("A & B", metadata.Title!);
    Equal("Preview description", metadata.Description!);
    Equal("Example Site", metadata.SiteName!);
    Equal("https://example.com/images/card.jpg", metadata.ImageUrl!);
}

// C74: the release check must never offer a downgrade, and must degrade to
// Unknown (not "up to date", not an update) on drafts or junk payloads.
static void ComparesReleaseVersions()
{
    True(UpdateCheck.IsNewer("v0.65.0", "0.64.0"));
    True(!UpdateCheck.IsNewer("v0.64.0", "0.64.0"));
    True(!UpdateCheck.IsNewer("v0.63.9", "0.64.0"));
    True(!UpdateCheck.IsNewer("v0.64", "0.64.0"));
    True(UpdateCheck.IsNewer("v0.64.0", "0.64.0-beta.1"));
    True(!UpdateCheck.IsNewer("v0.64.0-beta.1", "0.64.0"));
    True(UpdateCheck.IsNewer("v0.64.0-beta.2", "0.64.0-beta.1"));

    var available = UpdateCheck.FromReleaseJson(@"{""tag_name"":""v0.65.0"",""html_url"":""https://example.com/r""}", "0.64.0");
    Equal(UpdateCheckStatus.UpdateAvailable, available.Status);
    Equal("0.65.0", available.LatestVersion!);
    Equal("https://example.com/r", available.ReleaseUrl);

    Equal(UpdateCheckStatus.UpToDate, UpdateCheck.FromReleaseJson(@"{""tag_name"":""v0.64.0""}", "0.64.0").Status);
    Equal(UpdateCheckStatus.Unknown, UpdateCheck.FromReleaseJson(@"{""tag_name"":""v9.9.9"",""draft"":true}", "0.64.0").Status);
    Equal(UpdateCheckStatus.Unknown, UpdateCheck.FromReleaseJson(@"{""tag_name"":""v9.9.9"",""prerelease"":true}", "0.64.0").Status);
    Equal(UpdateCheckStatus.Unknown, UpdateCheck.FromReleaseJson("not json", "0.64.0").Status);

    var withAssets = UpdateCheck.FromReleaseJson("""
        {
          "tag_name": "v0.98.0",
          "html_url": "https://github.com/cinmou/MicaGo/releases/tag/v0.98.0",
          "body": "Unified updater notes",
          "assets": [
            {
              "name": "micaGO-0.98.0-Windows-Portable.zip",
              "browser_download_url": "https://github.com/cinmou/MicaGo/releases/download/v0.98.0/micaGO-0.98.0-Windows-Portable.zip",
              "size": 58000000
            },
            {
              "name": "micaGO-0.98.0-Windows.exe",
              "browser_download_url": "https://github.com/cinmou/MicaGo/releases/download/v0.98.0/micaGO-0.98.0-Windows.exe",
              "size": 42000000
            },
            {
              "name": "SHA256SUMS",
              "browser_download_url": "https://github.com/cinmou/MicaGo/releases/download/v0.98.0/SHA256SUMS"
            }
          ]
        }
        """, "0.97.1");
    Equal(UpdateCheckStatus.UpdateAvailable, withAssets.Status);
    True(withAssets.HasPlatformAsset);
    True(withAssets.CanDirectDownload);
    Equal("micaGO-0.98.0-Windows.exe", withAssets.AssetName!);
    Equal("Unified updater notes", withAssets.ReleaseNotes!);

    var missingWindowsAsset = UpdateCheck.FromReleaseJson("""
        {
          "tag_name": "v0.98.0",
          "assets": [
            {
              "name": "micaGO-0.98.0-Android.apk",
              "browser_download_url": "https://github.com/cinmou/MicaGo/releases/download/v0.98.0/micaGO-0.98.0-Android.apk"
            }
          ]
        }
        """, "0.97.1");
    True(!missingWindowsAsset.HasPlatformAsset);
    True(!missingWindowsAsset.CanDirectDownload);

    const string sampleHash = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef";
    Equal(sampleHash, UpdateCheck.ParseSha256ForFile($"# comment\n{sampleHash}  ./micaGO-0.98.0-Windows.exe\n", "micaGO-0.98.0-Windows.exe")!);

    var cachedJson = UpdateCheck.ToCacheJson(withAssets);
    Equal(UpdateCheckStatus.UpdateAvailable, UpdateCheck.FromCacheJson(cachedJson, "0.97.1")!.Status);
    Equal(UpdateCheckStatus.UpToDate, UpdateCheck.FromCacheJson(cachedJson, "0.98.0")!.Status);
}

static void ReconcilesEmojiVariationSelectors()
{
    var local = new Message("local-emoji", "chat", "❤️ ✌️ 1️⃣", "", true, MessageDeliveryState.Sending, DateCreated: 1000, IsPending: true);
    var server = new Message("server-emoji", "chat", "\u2764 \u270c 1\u20e3", "", true, MessageDeliveryState.Sent, DateCreated: 1200);
    True(MessageSemantics.ShouldReconcile(local, server));
}

static void ComputesBalancedChatImageSizes()
{
    var portrait = MessageSemantics.ComputeChatImageSize(500, 1000);
    True(Math.Abs(portrait.Width - 153) < 0.2 && Math.Abs(portrait.Height - 306) < 0.2 && !portrait.IsLongImage);

    var square = MessageSemantics.ComputeChatImageSize(1000, 1000);
    True(Math.Abs(square.Width - 228) < 0.2 && Math.Abs(square.Height - 228) < 0.2 && !square.IsLongImage);

    var wide = MessageSemantics.ComputeChatImageSize(1600, 900);
    True(Math.Abs(wide.Width - 276) < 0.2 && Math.Abs(wide.Height - 276.0 / (16.0 / 9.0)) < 0.2 && !wide.IsLongImage);

    var tall = MessageSemantics.ComputeChatImageSize(200, 1000);
    True(Math.Abs(tall.Width - 306 * 0.45) < 0.2 && Math.Abs(tall.Height - 306) < 0.2 && tall.IsLongImage);
}

static void ExcludesRetractedMediaFromPresentation()
{
    var photo = new Attachment("att-1", "photo.jpg", "image/jpeg", 2048);
    var retracted = new Message("m-unsent", "chat", "", "", true, MessageDeliveryState.Sent, DateCreated: 1000, Attachments: [photo], IsRetracted: true);
    var sticker = new Attachment("stk-1", "sticker.png", "image/png", 512, IsSticker: true);
    var retractedSticker = new Message("s-unsent", "chat", "", "", false, MessageDeliveryState.Read, DateCreated: 1100, Attachments: [sticker], AssociatedMessageGuid: "p:0/live", AssociatedMessageType: 1000, IsRetracted: true);
    var live = new Message("live", "chat", "hi", "", false, MessageDeliveryState.Read, DateCreated: 900);

    var rows = ThreadPresentation.Build([live, retracted, retractedSticker], false, "en").Where(row => !row.IsSeparator).ToArray();
    var liveRow = rows.Single(row => row.Id == "live");
    Equal(0, liveRow.Media.Count);
    var retractedRow = rows.Single(row => row.IsPresentationSystem);
    Equal(0, retractedRow.Media.Count);
    Equal("Message unsent", MessageSemantics.PreviewText(retracted));
}

static void DetectsAndReplacesDisjointHistoryWindows()
{
    var oldMsg = new Message("m-old", "chat", "old", "", false, MessageDeliveryState.Read, DateCreated: 1000);
    var livePending = new Message("local-1", "chat", "sending", "", true, MessageDeliveryState.Sending, DateCreated: 5000, IsPending: true);
    var concurrentLive = new Message("m-live", "chat", "live", "", false, MessageDeliveryState.Read, DateCreated: 4500);
    var latestPage = new[] { new Message("m-new", "chat", "new", "", false, MessageDeliveryState.Read, DateCreated: 4000) };

    True(MessageSemantics.HasOfflineMiddleGap([oldMsg], latestPage));
    True(!MessageSemantics.HasOfflineMiddleGap([oldMsg, latestPage[0]], latestPage));

    var baseline = new Dictionary<string, Message>(StringComparer.OrdinalIgnoreCase) { [oldMsg.ServerKey] = oldMsg };
    var replaced = MessageSemantics.ReplaceServerRows([oldMsg, livePending, concurrentLive], latestPage, baseline);
    True(!replaced.Any(m => m.Id == "m-old"));
    True(replaced.Any(m => m.Id == "m-new"));
    True(replaced.Any(m => m.Id == "m-live"));
    True(replaced.Any(m => m.Id == "local-1"));
}

static void ParsesExpandedAttachmentsAndUrls()
{
    True(new Attachment("a1", "clip.mkv", "application/octet-stream", 1024).IsVideo);
    True(new Attachment("a2", "voice.opus", "application/octet-stream", 1024).IsAudio);
    True(new Attachment("a3", "diagram.svg", "application/octet-stream", 1024).IsImage);
    True(new Attachment("a5", "payload.pluginPayloadAttachment", "application/octet-stream", 512).IsOpaquePreviewPayload);
    True(new Attachment("a6", "card.bin", "application/octet-stream", 512, Kind: "plugin_payload").IsOpaquePreviewPayload);
    Equal("PDF", new Attachment("a4", "report.pdf", "application/pdf", 1536).ExtensionBadge);
    Equal("1.5 KB", Attachment.FormatCompactBytes(1536));
    Equal("https://example.com/path?a=1", MessageSemantics.ExtractFirstUrl("Check https://example.com/path?a=1。")!);
}

static void AppliesLocalizedPresentationAndDisplayOptions()
{
    var emptyUnsupported = new Message("m-empty", "chat", "", "", false, MessageDeliveryState.Read, DateCreated: 1000);
    var retracted = new Message("m-unsent", "chat", "", "", true, MessageDeliveryState.Sent, DateCreated: 1100, IsRetracted: true);
    var slam = new Message("m-slam", "chat", "boom", "", true, MessageDeliveryState.Sent, DateCreated: 1200, ExpressiveSendStyleId: "com.apple.MobileSMS.expressivesend.impact");

    var zhHidden = ThreadPresentation.Build([emptyUnsupported, retracted, slam], false, "zh-Hans", new MessageDisplayOptions(HideUnsupportedRows: true, ShowEffectHints: true))
        .Where(r => !r.IsSeparator).ToArray();
    Equal(2, zhHidden.Length);
    Equal("你撤回了一条消息", zhHidden[0].GroupTitle!);
    Equal("以震撼效果发送", zhHidden[1].EffectLabel!);

    var zhShown = ThreadPresentation.Build([emptyUnsupported, retracted, slam], false, "zh-Hant", new MessageDisplayOptions(HideUnsupportedRows: false, MergeConsecutiveSystem: false, ShowEffectHints: false))
        .Where(r => !r.IsSeparator).ToArray();
    Equal(3, zhShown.Length);
    Equal("暫不支援的訊息", zhShown[0].GroupTitle!);
    Equal("你收回了一則訊息", zhShown[1].GroupTitle!);
    True(zhShown[2].EffectLabel is null);
}

static void LocalCachePaginationDetailsAndSearch()
{
    var tempDb = Path.Combine(Path.GetTempPath(), $"micago-contract-{Guid.NewGuid():N}.db");
    try
    {
        using var store = new MicaGo.Infrastructure.Storage.LocalCacheStore(tempDb);
        store.InitializeAsync().GetAwaiter().GetResult();
        var m1 = new Message("m1", "chat-1", "burst one", "", false, MessageDeliveryState.Read, DateCreated: 1000);
        var m2 = new Message("m2", "chat-1", "burst two", "", false, MessageDeliveryState.Read, DateCreated: 1000);
        var m3 = new Message("m3", "chat-1", "see https://micago.example/doc", "", false, MessageDeliveryState.Read, DateCreated: 2000);
        var hidden = new Message("m4", "chat-1", "secret hidden", "", false, MessageDeliveryState.Read, DateCreated: 900);
        store.UpsertMessagesAsync([m1, m2, m3, hidden]).GetAwaiter().GetResult();
        store.HideMessagesAsync([hidden.ServerKey]).GetAwaiter().GetResult();

        var older = store.GetMessagesBeforeAsync(["chat-1"], 1000, limit: 10, excludeGuids: ["m2"]).GetAwaiter().GetResult();
        Equal(1, older.Count);
        Equal("m1", older[0].Id);

        var details = store.GetThreadDetailCandidatesAsync(["chat-1"], limit: 10).GetAwaiter().GetResult();
        Equal(1, details.Count);
        Equal("m3", details[0].Id);
        Equal(0, store.GetThreadDetailCandidatesAsync(["chat-1"], limit: 1, offset: 1).GetAwaiter().GetResult().Count);

        var hits = store.SearchMessagesLocalAsync("burst", ["chat-1"], limit: 10).GetAwaiter().GetResult();
        Equal(2, hits.Count);
        var hiddenHits = store.SearchMessagesLocalAsync("secret", ["chat-1"], limit: 10).GetAwaiter().GetResult();
        Equal(0, hiddenHits.Count);
    }
    finally
    {
        Microsoft.Data.Sqlite.SqliteConnection.ClearAllPools();
        foreach (var suffix in new[] { string.Empty, "-wal", "-shm" })
        {
            if (File.Exists(tempDb + suffix)) File.Delete(tempDb + suffix);
        }
    }
}

static void ComposerPlaceholderMatchesService()
{
    Equal("iMessage", ThreadPresentation.ComposerPlaceholderForService("iMessage", "SMS through Mac", "Message"));
    Equal("SMS through Mac", ThreadPresentation.ComposerPlaceholderForService("SMS", "SMS through Mac", "Message"));
    Equal("通过 Mac 发短信", ThreadPresentation.ComposerPlaceholderForService("sms", "通过 Mac 发短信", "信息"));
    Equal("RCS", ThreadPresentation.ComposerPlaceholderForService("RCS", "SMS through Mac", "Message"));
    Equal("Message", ThreadPresentation.ComposerPlaceholderForService("Unknown", "SMS through Mac", "Message"));
    Equal("Message", ThreadPresentation.ComposerPlaceholderForService(null, "SMS through Mac", "Message"));
}

static void FaviconDiscoveryAndDiskCache()
{
    True(FaviconSemantics.TryNormalizeOrigin("HTTPS://Docs.Example.COM:443/path?q=1", out var origin));
    Equal("https://docs.example.com", origin);
    True(FaviconSemantics.TryNormalizeOrigin("http://localhost:8080/a", out var localOrigin));
    Equal("http://localhost:8080", localOrigin);
    True(!FaviconSemantics.TryNormalizeOrigin("mailto:test@example.com", out _));

    var html = """
        <html><head>
          <link rel="icon" type="image/svg+xml" href="/vector.svg">
          <link rel="shortcut icon" href="/old.ico">
          <link rel="apple-touch-icon" href="/apple.png">
          <link rel="icon" type="image/png" href="/fav-32.png">
        </head></html>
        """;
    var icons = FaviconSemantics.ExtractHtmlIconUrls(html, new Uri("https://docs.example.com/guide/1"));
    Equal(3, icons.Count);
    Equal("/fav-32.png", icons[0].AbsolutePath);
    Equal("/apple.png", icons[1].AbsolutePath);
    Equal("/old.ico", icons[2].AbsolutePath);

    byte[] png = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00];
    byte[] htmlBytes = System.Text.Encoding.UTF8.GetBytes("<html>404</html>");
    True(FaviconSemantics.IsSupportedImageBytes(png));
    True(!FaviconSemantics.IsSupportedImageBytes(htmlBytes));

    var tempDir = Path.Combine(Path.GetTempPath(), $"micago-fav-cache-{Guid.NewGuid():N}");
    try
    {
        var cache = new MicaGo.Infrastructure.Storage.MediaCache(tempDir);
        var fetches = 0;
        var path1 = cache.GetFaviconAsync(origin, async (output, ct) =>
        {
            fetches++;
            await output.WriteAsync(png, ct);
        }).GetAwaiter().GetResult();
        Equal(1, fetches);
        True(File.Exists(path1));

        // Second lookup hits disk cache even when fetch would throw (offline).
        var path2 = cache.GetFaviconAsync(origin, (_, _) => throw new IOException("offline")).GetAwaiter().GetResult();
        Equal(path1, path2);
        Equal(1, fetches);
    }
    finally
    {
        if (Directory.Exists(tempDir)) Directory.Delete(tempDir, recursive: true);
    }
}

static void ReplyQuotePreservesMediaAndLabels()
{
    var photo = new Attachment("att-photo", "IMG_4821.HEIC", "image/heic", 102400, IsPreviewableImage: true);
    var video = new Attachment("att-video", "CLIP_001.MOV", "video/quicktime", 512000);
    var voice = new Attachment("att-audio", "Audio Message.caf", "audio/x-caf", 8192, IsVoiceMessage: true);
    var mPhoto = new Message("m-photo", "c1", "", "10:00", false, MessageDeliveryState.Read, SenderName: "Alice", AttachmentLabel: "IMG_4821.HEIC", DateCreated: 1000, Attachments: [photo]);
    var mVideo = new Message("m-video", "c1", "", "10:01", true, MessageDeliveryState.Read, AttachmentLabel: "CLIP_001.MOV", DateCreated: 2000, Attachments: [video]);
    var mVoice = new Message("m-voice", "c1", "", "10:02", false, MessageDeliveryState.Read, SenderName: "Alice", AttachmentLabel: "Audio Message.caf", DateCreated: 3000, Attachments: [voice]);

    var rPhoto = new Message("r-1", "c1", "Nice shot", "10:03", true, MessageDeliveryState.Read, DateCreated: 4000, ReplyToGuid: "p:0/m-photo");
    var rVideo = new Message("r-2", "c1", "Watch this", "10:04", false, MessageDeliveryState.Read, SenderName: "Alice", DateCreated: 5000, ReplyToGuid: "p:0/m-video");
    var rVoice = new Message("r-3", "c1", "Got it", "10:05", true, MessageDeliveryState.Read, DateCreated: 6000, ReplyToGuid: "p:0/m-voice");

    var builtZh = ThreadPresentation.Build([mPhoto, mVideo, mVoice, rPhoto, rVideo, rVoice], false, "zh-Hans");
    var quotedPhoto = builtZh.Single(m => m.Id == "r-1");
    var quotedVideo = builtZh.Single(m => m.Id == "r-2");
    var quotedVoice = builtZh.Single(m => m.Id == "r-3");

    Equal("Alice: 照片", quotedPhoto.ReplyPreview!);
    Equal("att-photo", quotedPhoto.ReplyAttachment!.Id);
    Equal("你: 视频", quotedVideo.ReplyPreview!);
    Equal("att-video", quotedVideo.ReplyAttachment!.Id);
    Equal("Alice: 语音消息", quotedVoice.ReplyPreview!);
    Equal("att-audio", quotedVoice.ReplyAttachment!.Id);

    var builtEn = ThreadPresentation.Build([mPhoto, rPhoto], false, "en");
    Equal("Alice: Photo", builtEn.Single(m => m.Id == "r-1").ReplyPreview!);
}

static void Equal<T>(T expected, T actual) where T : notnull
{
    if (!EqualityComparer<T>.Default.Equals(expected, actual))
    {
        throw new InvalidOperationException($"Expected {expected}, got {actual}.");
    }
}

static void True(bool condition)
{
    if (!condition)
    {
        throw new InvalidOperationException("Expected condition to be true.");
    }
}
