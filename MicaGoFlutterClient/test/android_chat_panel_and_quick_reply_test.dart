import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mica_go/core/app_controller.dart';
import 'package:mica_go/core/l10n/app_localizations.dart';
import 'package:mica_go/core/models/connection_profile.dart';
import 'package:mica_go/core/network/notification_display.dart';
import 'package:mica_go/core/storage/local_cache_store.dart';
import 'package:mica_go/core/storage/secure_store.dart';
import 'package:mica_go/core/theme_controller.dart';
import 'package:mica_go/core/ui/glass_theme_widgets.dart';
import 'package:mica_go/features/chats/attachment_panel.dart';
import 'package:mica_go/features/chats/message_thread_screen.dart';
import 'package:mica_go/features/chats/models/chat_summary.dart';
import 'package:mica_go/features/chats/models/merged_chat.dart';
import 'package:mica_go/features/chats/models/message_model.dart';
import 'package:mica_go/features/contacts/contacts_service.dart';
import 'package:mica_go/features/settings/message_display_controller.dart';
import 'package:mica_go/features/settings/settings_screen.dart';
import 'package:provider/provider.dart';

class _MemoryStore implements SecureStore {
  final Map<String, String> values = {};
  ConnectionProfile? profile;
  bool contactsEnabled = false;

  @override
  Future<void> clearProfile() async => profile = null;

  @override
  Future<bool> contactsMatchingEnabled() async => contactsEnabled;

  @override
  Future<void> deleteValue(String key) async => values.remove(key);

  @override
  Future<bool> compatibilityStorageEnabled() async => false;

  @override
  Future<void> prepareCredentialStorage({
    Future<bool> Function()? confirmCompatibility,
  }) async {}

  @override
  Future<ConnectionProfile?> loadProfile() async => profile;

  @override
  Future<String?> readValue(String key) async => values[key];

  @override
  Future<void> saveProfile(ConnectionProfile profile) async =>
      this.profile = profile;

  @override
  Future<void> setContactsMatchingEnabled(bool enabled) async =>
      contactsEnabled = enabled;

  @override
  Future<void> writeValue(String key, String value) async =>
      values[key] = value;
}

class _TestCache extends LocalCacheStore {
  final List<MessageModel> threadMessages;
  _TestCache({this.threadMessages = const []});

  @override
  Future<void> open() async {}

  @override
  Future<bool> hasOtherUnreadChats(Set<String> excludeGuids) async => false;

  @override
  Future<String?> readMetadata(String key) async => null;

  @override
  Future<Map<String, String>> readMetadataWithPrefix(String prefix) async =>
      const {};

  @override
  Future<void> writeMetadata(String key, String value) async {}

  @override
  Future<List<ChatSummary>> listChats({
    bool includeDebug = false,
    bool includeHidden = false,
  }) async => const [];

  @override
  Future<Set<String>> legacyHiddenChatGuids() async => const {};

  @override
  Future<Set<String>> hiddenMessageGuids() async => const {};

  @override
  Future<List<HiddenMessageRecord>> hiddenMessages() async => const [];

  @override
  Future<void> applyMessageVisibility(Set<String> hidden) async {}

  @override
  Future<void> applyChatVisibility(Set<String> hidden) async {}

  @override
  Future<int> hiddenChatCount() async => 0;

  @override
  Future<int> hiddenMessageCount() async => 0;

  @override
  Future<List<MessageModel>> listMessages(
    String chatGuid, {
    int? limit = 200,
  }) async => threadMessages;
}

class _TestApp extends AppController {
  final _TestCache _cache;

  _TestApp(SecureStore store, {List<MessageModel> messages = const []})
    : _cache = _TestCache(threadMessages: messages),
      super(store: store);

  @override
  LocalCacheStore get cache => _cache;

  @override
  Future<void> markChatsViewed(Iterable<String> guids, {int? upTo}) async {}
}

Widget _wrapApp({
  required AppController app,
  required ThemeController theme,
  required ContactsService contacts,
  required MessageDisplayController display,
  required Widget home,
}) => MultiProvider(
  providers: [
    ChangeNotifierProvider<AppController>.value(value: app),
    ChangeNotifierProvider<ThemeController>.value(value: theme),
    ChangeNotifierProvider<ContactsService>.value(value: contacts),
    ChangeNotifierProvider<MessageDisplayController>.value(value: display),
  ],
  child: MaterialApp(
    supportedLocales: const [Locale('en')],
    localizationsDelegates: const [
      MicaLocalizations.delegate,
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    home: home,
  ),
);

void main() {
  testWidgets(
    'dragging up on Android chat list auto-dismisses EmojiPanel and AttachmentPanel',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);

      const recorder = MethodChannel('com.llfbandit.record/messages');
      const photoManager = MethodChannel('com.fluttercandies/photo_manager');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        recorder,
        (_) async => null,
      );
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        photoManager,
        (call) async {
          if (call.method == 'requestPermissionExtend') return 0;
          return null;
        },
      );
      addTearDown(() {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          recorder,
          null,
        );
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          photoManager,
          null,
        );
      });

      final store = _MemoryStore();
      final app = _TestApp(
        store,
        messages: const [
          MessageModel(
            guid: 'm-1',
            chatGuid: 'chat-1',
            text: 'Hello there',
            isFromMe: false,
            dateCreated: 1700000001000,
          ),
        ],
      );
      final theme = ThemeController(store: store);
      final contacts = ContactsService(store: store);
      final display = MessageDisplayController(store: store);
      addTearDown(() {
        app.dispose();
        theme.dispose();
        contacts.dispose();
        display.dispose();
      });

      await tester.pumpWidget(
        _wrapApp(
          app: app,
          theme: theme,
          contacts: contacts,
          display: display,
          home: const MessageThreadScreen(
            merged: MergedChat(
              key: 'chat-1',
              routes: [
                ChatSummary(
                  guid: 'chat-1',
                  displayName: 'Alice',
                  effectiveService: 'imessage',
                  canSendTextRaw: true,
                  canSendAttachmentsRaw: true,
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Focus composer so the Emoji button appears, then open EmojiPanel.
      await tester.tap(find.byType(TextField).first);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Emoji'));
      await tester.pumpAndSettle();
      expect(find.byType(EmojiPanel), findsOneWidget);

      // Drag inside EmojiPanel -> stays open.
      await tester.drag(find.byType(EmojiPanel), const Offset(0, -60));
      await tester.pumpAndSettle();
      expect(find.byType(EmojiPanel), findsOneWidget);

      // Drag up on the chat message area -> EmojiPanel auto-dismisses.
      await tester.dragFrom(const Offset(200, 220), const Offset(0, -80));
      await tester.pumpAndSettle();
      expect(find.byType(EmojiPanel), findsNothing);

      // Open AttachmentPanel -> drag up on chat message area -> auto-dismisses.
      await tester.tap(find.byTooltip('Attachments'));
      await tester.pumpAndSettle();
      expect(find.byType(AttachmentPanel), findsOneWidget);

      await tester.dragFrom(const Offset(200, 220), const Offset(0, -80));
      await tester.pumpAndSettle();
      expect(find.byType(AttachmentPanel), findsNothing);

      // Re-open AttachmentPanel -> tapping blank chat area also dismisses it.
      await tester.tap(find.byTooltip('Attachments'));
      await tester.pumpAndSettle();
      expect(find.byType(AttachmentPanel), findsOneWidget);
      await tester.tapAt(const Offset(200, 180));
      await tester.pumpAndSettle();
      expect(find.byType(AttachmentPanel), findsNothing);

      // EmojiPanel Flags tab + backspace deletes a flag grapheme cleanly + persists recents.
      EmojiPanel.resetRecentsForTest();
      await tester.tap(find.byType(TextField).first);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Emoji'));
      await tester.pumpAndSettle();
      expect(find.byType(EmojiPanel), findsOneWidget);

      final flagTab = find.byIcon(Icons.flag_outlined);
      await tester.ensureVisible(flagTab);
      await tester.tap(flagTab);
      await tester.pumpAndSettle();
      await tester.tap(find.text('🇨🇳'));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(find.byType(TextField).first).controller!.text, '🇨🇳');

      await tester.tap(find.byKey(const ValueKey('emoji-panel-backspace')));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(find.byType(TextField).first).controller!.text, isEmpty);

      // Persisted recent emoji reloads after reset.
      EmojiPanel.resetRecentsForTest();
      await EmojiPanel.loadRecents(store);
      expect(store.values['micago.emoji.recents'], contains('🇨🇳'));

      // Liquid Glass (iOS) EmojiPanel and AttachmentPanel render flush
      // edge-to-edge while preserving the Liquid Glass surface.
      await theme.setLiquidGlassEnabled(true);
      await tester.pumpAndSettle();
      final flushEmoji = find.byKey(const ValueKey('emoji-panel-flush'));
      expect(flushEmoji, findsOneWidget);
      expect(
        tester.getSize(flushEmoji).width,
        tester.view.physicalSize.width / tester.view.devicePixelRatio,
      );
      final emojiGlass = tester.widget<MicaGlassSurface>(
        find.descendant(
          of: flushEmoji,
          matching: find.byType(MicaGlassSurface),
        ),
      );
      expect(emojiGlass.flushBottom, isTrue);

      await tester.tap(find.byTooltip('Attachments'));
      await tester.pumpAndSettle();
      final flushAttach = find.byKey(const ValueKey('attachment-panel-flush'));
      expect(flushAttach, findsOneWidget);
      expect(
        tester.getSize(flushAttach).width,
        tester.view.physicalSize.width / tester.view.devicePixelRatio,
      );
      final attachGlass = tester.widget<MicaGlassSurface>(
        find.descendant(
          of: flushAttach,
          matching: find.byType(MicaGlassSurface),
        ),
      );
      expect(attachGlass.flushBottom, isTrue);
    },
  );

  testWidgets(
    'Android notification settings toggle quick replies and customize up to 4 items',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);

      final store = _MemoryStore();
      final app = _TestApp(store);
      final theme = ThemeController(store: store);
      final contacts = ContactsService(store: store);
      final display = MessageDisplayController(store: store);
      addTearDown(() {
        app.dispose();
        theme.dispose();
        contacts.dispose();
        display.dispose();
      });

      await tester.pumpWidget(
        _wrapApp(
          app: app,
          theme: theme,
          contacts: contacts,
          display: display,
          home: const SettingsScreen(),
        ),
      );
      await tester.pumpAndSettle();

      final quickReplySwitch = find.text('Notification quick reply');
      await tester.scrollUntilVisible(quickReplySwitch, 200);
      await tester.ensureVisible(quickReplySwitch);
      await tester.pumpAndSettle();
      expect(quickReplySwitch, findsOneWidget);
      expect(find.text('Custom quick replies'), findsOneWidget);
      expect(app.notificationQuickReplyEnabled, isTrue);

      // Turning off quick replies persists and hides the custom replies entry.
      await tester.tap(quickReplySwitch);
      await tester.pumpAndSettle();
      expect(app.notificationQuickReplyEnabled, isFalse);
      expect(store.values[notificationQuickReplyEnabledStorageKey], '0');
      expect(find.text('Custom quick replies'), findsNothing);

      // Turning it back on restores the custom replies entry.
      await tester.tap(quickReplySwitch);
      await tester.pumpAndSettle();
      expect(app.notificationQuickReplyEnabled, isTrue);
      expect(store.values[notificationQuickReplyEnabledStorageKey], '1');
      final customRow = find.text('Custom quick replies');
      await tester.scrollUntilVisible(customRow, 120);
      await tester.ensureVisible(customRow);
      await tester.pumpAndSettle();
      await tester.tap(customRow);
      await tester.pumpAndSettle();

      // Default 4 replies shown; add button is hidden at the 4/4 limit.
      expect(find.text('4/4'), findsOneWidget);
      expect(find.byKey(const ValueKey('quick-reply-add')), findsNothing);

      // Delete the last default reply -> 3/4 and add button appears.
      await tester.tap(find.byKey(const ValueKey('quick-reply-delete-3')));
      await tester.pumpAndSettle();
      expect(find.text('3/4'), findsOneWidget);
      expect(find.byKey(const ValueKey('quick-reply-add')), findsOneWidget);

      // Add a custom 4th reply using keyboard Done submit -> reaches 4/4.
      await tester.tap(find.byKey(const ValueKey('quick-reply-add')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Be right back');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(find.text('Be right back'), findsOneWidget);
      expect(find.text('4/4'), findsOneWidget);
      expect(find.byKey(const ValueKey('quick-reply-add')), findsNothing);

      // Editing a reply to a duplicate preserves all 4 items instead of silently dropping one.
      await tester.tap(find.byKey(const ValueKey('quick-reply-item-0')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Got it');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.text('4/4'), findsOneWidget);
      expect(find.text('OK'), findsOneWidget);

      // Edit the first reply in place to a unique value.
      await tester.tap(find.byKey(const ValueKey('quick-reply-item-0')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Sounds good');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.text('Sounds good'), findsOneWidget);

      // Persists across a fresh AppController reload.
      final reloaded = _TestApp(store);
      addTearDown(reloaded.dispose);
      await tester.runAsync(() => reloaded.bootstrap());
      expect(reloaded.notificationQuickReplyEnabled, isTrue);
      expect(reloaded.customNotificationQuickReplies, [
        'Sounds good',
        'Got it',
        'On my way',
        'Be right back',
      ]);

      // Reset to defaults clears custom override.
      await tester.tap(find.text('Reset to defaults'));
      await tester.pumpAndSettle();
      expect(app.customNotificationQuickReplies, isNull);
      expect(store.values.containsKey(notificationQuickRepliesStorageKey), isFalse);

      // Background push locale resolver follows saved language choice.
      expect(
        MicaLocalizations.fromSavedLanguage('simplifiedChinese').t('notif.reply'),
        '回复',
      );
      expect(
        MicaLocalizations.fromSavedLanguage('traditionalChinese').t('notif.reply'),
        '回覆',
      );
      expect(
        MicaLocalizations.fromSavedLanguage('english').t('notif.reply'),
        'Reply',
      );
    },
  );
}
