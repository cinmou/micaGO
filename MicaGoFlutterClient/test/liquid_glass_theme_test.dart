import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:provider/provider.dart';

import 'package:mica_go/app/theme.dart';
import 'package:mica_go/core/app_controller.dart';
import 'package:mica_go/core/l10n/app_localizations.dart';
import 'package:mica_go/core/storage/local_cache_store.dart';
import 'package:mica_go/core/storage/secure_store.dart';
import 'package:mica_go/core/theme_controller.dart';
import 'package:mica_go/core/ui/app_dialog.dart';
import 'package:mica_go/core/ui/glass_theme_widgets.dart';
import 'package:mica_go/features/chats/chats_pane.dart';
import 'package:mica_go/features/chats/message_thread_screen.dart';
import 'package:mica_go/features/chats/models/chat_summary.dart';
import 'package:mica_go/features/chats/models/merged_chat.dart';
import 'package:mica_go/features/chats/models/message_model.dart';
import 'package:mica_go/features/contacts/contacts_service.dart';
import 'package:mica_go/features/settings/message_display_controller.dart';
import 'package:mica_go/features/settings/settings_screen.dart';

class _TestStore implements SecureStore {
  final values = <String, String>{};

  @override
  Future<bool> compatibilityStorageEnabled() async => false;

  @override
  Future<String?> readValue(String key) async => values[key];

  @override
  Future<void> writeValue(String key, String value) async {
    values[key] = value;
  }

  @override
  Future<void> deleteValue(String key) async {
    values.remove(key);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TestCache extends LocalCacheStore {
  final List<MessageModel> threadMessages;
  final List<ChatSummary> hiddenChatItems;
  _TestCache({
    this.threadMessages = const [],
    this.hiddenChatItems = const [],
  });

  @override
  Future<String?> readMetadata(String key) async => null;

  @override
  Future<void> writeMetadata(String key, String value) async {}

  @override
  Future<bool> hasOtherUnreadChats(Set<String> excludeGuids) async => false;

  @override
  Future<List<ChatSummary>> listChats({
    bool includeDebug = false,
    bool includeHidden = false,
  }) async => [];

  @override
  Future<List<ChatSummary>> hiddenChats() async => hiddenChatItems;

  @override
  Future<Set<String>> legacyHiddenChatGuids() async =>
      hiddenChatItems.map((chat) => chat.guid).toSet();

  @override
  Future<void> applyChatVisibility(Set<String> hidden) async {}

  @override
  Future<int> hiddenChatCount() async => hiddenChatItems.length;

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
  _TestApp({
    List<MessageModel> messages = const [],
    List<ChatSummary> hiddenChatItems = const [],
  }) : _cache = _TestCache(
         threadMessages: messages,
         hiddenChatItems: hiddenChatItems,
       ),
       super(store: _TestStore());

  @override
  LocalCacheStore get cache => _cache;

  @override
  Future<void> markChatsViewed(Iterable<String> guids, {int? upTo}) async {}
}

Widget _wrapProviders({
  required AppController app,
  required ThemeController theme,
  required ContactsService contacts,
  required MessageDisplayController display,
  required Widget home,
}) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider<AppController>.value(value: app),
      ChangeNotifierProvider<ThemeController>.value(value: theme),
      ChangeNotifierProvider<ContactsService>.value(value: contacts),
      ChangeNotifierProvider<MessageDisplayController>.value(value: display),
    ],
    child: Consumer<ThemeController>(
      builder: (context, activeTheme, _) {
        final baseLight = activeTheme.useBlackWhite
            ? MicaGoTheme.blackWhiteScheme(Brightness.light)
            : ColorScheme.fromSeed(seedColor: activeTheme.seedColor);
        final scheme = activeTheme.useLiquidGlass
            ? MicaGoTheme.liquidGlassScheme(
                Brightness.light,
                isBrandDefault: true,
              )
            : baseLight;
        return MaterialApp(
          locale: const Locale('en'),
          supportedLocales: const [Locale('en')],
          localizationsDelegates: const [MicaLocalizations.delegate],
          theme: MicaGoTheme.fromScheme(scheme),
          home: home,
        );
      },
    ),
  );
}

void main() {
  testWidgets(
    'appearance settings decouples liquid glass switch and color choices',
    (tester) async {
      final app = _TestApp();
      final theme = ThemeController(store: app.store);
      final contacts = ContactsService(store: app.store);
      final display = MessageDisplayController(store: app.store);
      addTearDown(app.dispose);
      addTearDown(theme.dispose);
      addTearDown(contacts.dispose);
      addTearDown(display.dispose);

      await tester.pumpWidget(
        _wrapProviders(
          app: app,
          theme: theme,
          contacts: contacts,
          display: display,
          home: const SettingsScreen(),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Appearance'));
      await tester.pumpAndSettle();

      final toggle = find.text('iOS');
      expect(toggle, findsOneWidget);
      expect(find.widgetWithText(ChoiceChip, 'Glass'), findsNothing);

      await tester.tap(toggle);
      await tester.pumpAndSettle();
      expect(theme.useLiquidGlass, isTrue);
      final slider = tester.widget<GlassSlider>(find.byType(GlassSlider));
      expect(slider.min, 0.0);
      expect(slider.max, 1.0);
      expect(find.text('Background opacity'), findsOneWidget);
      expect(find.text('Liquid glass'), findsOneWidget);
      expect(find.byKey(const ValueKey('glass-opacity-mid-node')), findsOneWidget);
      expect(find.byKey(const ValueKey('glass-opacity-stop-50')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('glass-opacity-stop-50')));
      await tester.pumpAndSettle();
      expect(theme.liquidGlassOpacity, 0.50);

      await tester.tap(find.byKey(const ValueKey('glass-opacity-stop-100')));
      await tester.pumpAndSettle();
      expect(theme.liquidGlassOpacity, 1.0);

      // Color section is hidden under Liquid Glass and uses Apple default blue.
      expect(find.widgetWithText(ChoiceChip, 'Bicao'), findsNothing);
      final ctx = tester.element(find.byType(GlassSlider));
      expect(Theme.of(ctx).colorScheme.primary, const Color(0xFF007AFF));

      // Glass material switcher updates quality between Liquid glass / Balanced / Frosted.
      expect(theme.liquidGlassQuality, GlassQuality.premium);
      await tester.tap(find.text('Frosted'));
      await tester.pumpAndSettle();
      expect(theme.liquidGlassQuality, GlassQuality.minimal);
    },
  );

  testWidgets(
    'wide ChatsPane sidebar header matches liquid glass header color',
    (tester) async {
      tester.view.physicalSize = const Size(1100, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final app = _TestApp();
      final theme = ThemeController(store: app.store);
      await theme.setLiquidGlassEnabled(true);
      await theme.setColorChoice(ThemeColorChoice.bicao);
      final contacts = ContactsService(store: app.store);
      final display = MessageDisplayController(store: app.store);
      addTearDown(app.dispose);
      addTearDown(theme.dispose);
      addTearDown(contacts.dispose);
      addTearDown(display.dispose);

      await tester.pumpWidget(
        _wrapProviders(
          app: app,
          theme: theme,
          contacts: contacts,
          display: display,
          home: const Scaffold(body: ChatsPane()),
        ),
      );
      await tester.pumpAndSettle();

      final titleFinder = find.text('micaGO');
      expect(titleFinder, findsOneWidget);
      final titleContext = tester.element(titleFinder);
      final expectedHeader = liquidGlassHeaderColor(titleContext);

      final headerBox = tester.widget<DecoratedBox>(
        find.ancestor(of: titleFinder, matching: find.byType(DecoratedBox)).first,
      );
      expect((headerBox.decoration as BoxDecoration).color, expectedHeader);
    },
  );

  testWidgets(
    'liquid glass message bubbles use CustomPaint without per-bubble GlassContainer and follow theme color',
    (tester) async {
      const recorder = MethodChannel('com.llfbandit.record/messages');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        recorder,
        (_) async => null,
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          recorder,
          null,
        ),
      );

      final app = _TestApp(
        messages: const [
          MessageModel(
            guid: 'm-out',
            chatGuid: 'chat-1',
            text: 'Outgoing glass bubble',
            isFromMe: true,
            dateCreated: 1700000001000,
          ),
          MessageModel(
            guid: 'm-in',
            chatGuid: 'chat-1',
            text: 'Incoming glass bubble',
            isFromMe: false,
            dateCreated: 1700000000000,
          ),
        ],
      );
      final theme = ThemeController(store: app.store);
      await theme.setLiquidGlassEnabled(true);
      await theme.setColorChoice(ThemeColorChoice.bicao);
      final contacts = ContactsService(store: app.store);
      final display = MessageDisplayController(store: app.store);
      addTearDown(app.dispose);
      addTearDown(theme.dispose);
      addTearDown(contacts.dispose);
      addTearDown(display.dispose);

      await tester.pumpWidget(
        _wrapProviders(
          app: app,
          theme: theme,
          contacts: contacts,
          display: display,
          home: const Scaffold(
            body: MessageThreadScreen(
              embedded: true,
              merged: MergedChat(
                key: 'chat-1',
                routes: [
                  ChatSummary(
                    guid: 'chat-1',
                    effectiveService: 'imessage',
                    canSendTextRaw: true,
                    canSendAttachmentsRaw: true,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final outgoingText = find.text('Outgoing glass bubble');
      final incomingText = find.text('Incoming glass bubble');
      expect(outgoingText, findsOneWidget);
      expect(incomingText, findsOneWidget);

      // No per-bubble GlassContainer in the thread list.
      expect(find.byType(GlassContainer), findsNothing);
      expect(
        find.ancestor(of: outgoingText, matching: find.byType(CustomPaint)),
        findsWidgets,
      );

      final outgoingCtx = tester.element(outgoingText);
      expect(
        Theme.of(outgoingCtx).colorScheme.primary,
        const Color(0xFF007AFF),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'liquid glass mode uses Apple GlassAppBar, GlassSwitch, GlassSegmentedControl, and GlassDialog without changing default mode',
    (tester) async {
      final app = _TestApp();
      final theme = ThemeController(store: app.store);
      final contacts = ContactsService(store: app.store);
      final display = MessageDisplayController(store: app.store);
      addTearDown(app.dispose);
      addTearDown(theme.dispose);
      addTearDown(contacts.dispose);
      addTearDown(display.dispose);

      await tester.pumpWidget(
        _wrapProviders(
          app: app,
          theme: theme,
          contacts: contacts,
          display: display,
          home: const SettingsScreen(),
        ),
      );
      await tester.pumpAndSettle();

      // Default (non-glass) UI remains unchanged: standard AppBar + no GlassAppBar.
      expect(find.byType(AppBar), findsOneWidget);
      expect(find.byType(GlassAppBar), findsNothing);

      await tester.tap(find.text('Appearance'));
      await tester.pumpAndSettle();
      expect(find.byType(SegmentedButton<AppThemeStyle>), findsOneWidget);
      expect(find.byType(SegmentedButton<ThemeMode>), findsOneWidget);
      expect(find.byType(GlassSegmentedControl), findsNothing);

      // Enable iOS Liquid Glass via the 3-way theme segmented control.
      await tester.tap(find.text('iOS'));
      await tester.pumpAndSettle();
      expect(find.byType(GlassAppBar), findsOneWidget);
      expect(find.byType(GlassSlider), findsOneWidget);
      expect(find.byType(GlassSegmentedControl), findsNWidgets(3));
      expect(find.byType(SegmentedButton<ThemeMode>), findsNothing);

      // AppDialog switches to GlassDialog under Liquid Glass.
      final ctx = tester.element(find.byType(GlassSegmentedControl).first);
      showAppDialog<void>(
        context: ctx,
        builder: (dCtx) => AppDialog(
          title: const Text('Glass Alert'),
          content: const Text('Body text'),
          cancelLabel: 'Cancel',
          onCancel: () => Navigator.pop(dCtx),
          confirmLabel: 'OK',
          onConfirm: () => Navigator.pop(dCtx),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(GlassDialog), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(find.byType(GlassDialog), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  test('preserveLegacyDynamicSurfaces keeps dynamic surfaceContainer roles aligned with surface', () {
    final seeded = ColorScheme.fromSeed(
      seedColor: const Color(0xFF007AFF),
      brightness: Brightness.dark,
    );
    expect(seeded.surfaceContainerLowest, isNot(seeded.surface));
    final preserved = MicaGoTheme.preserveLegacyDynamicSurfaces(seeded);
    expect(preserved.surfaceContainerLowest, seeded.surface);
    expect(preserved.surfaceContainerLow, seeded.surface);
    expect(preserved.surfaceContainer, seeded.surface);
    expect(preserved.surfaceContainerHigh, seeded.surface);
    expect(preserved.surfaceContainerHighest, seeded.surface);
  });

  testWidgets(
    'iOS 27 liquid glass theme uses GlassStyle.ios27, zero frostClamp at 0%, solid cards, and GlassScaffold metrics',
    (tester) async {
      final clearData = buildMicaGlassThemeData(
        brightness: Brightness.light,
        opacity: 0.0,
        quality: GlassQuality.premium,
      );
      expect(clearData.style, GlassStyle.ios27);
      expect(clearData.light.quality, GlassQuality.premium);
      expect(clearData.light.settings?.frostClamp, 0.0);
      expect(clearData.light.settings?.frost, 0.0);
      expect(clearData.light.settings?.glassColor?.a, 0.0);
      expect(clearData.light.settings?.lensModel, GlassLensModel.paraxial);

      final lightTheme = MicaGoTheme.liquidGlass(
        MicaGoTheme.liquidGlassScheme(Brightness.light, isBrandDefault: true),
      );
      final darkTheme = MicaGoTheme.liquidGlass(
        MicaGoTheme.liquidGlassScheme(Brightness.dark, isBrandDefault: true),
      );
      expect(lightTheme.cardTheme.color, const Color(0xFFFFFFFF));
      expect(darkTheme.cardTheme.color, const Color(0xFF1C1C1E));

      double? measuredTop;
      await tester.pumpWidget(
        MaterialApp(
          theme: lightTheme,
          home: MediaQuery(
            data: const MediaQueryData(padding: EdgeInsets.only(top: 24)),
            child: GlassTheme(
              data: clearData,
              child: MicaGlassScaffold(
                appBar: buildMicaGlassAppBar(title: const Text('Test')),
                body: Builder(
                  builder: (ctx) {
                    measuredTop = micaGlassTopClearance(ctx, extra: 8);
                    return const SizedBox.expand();
                  },
                ),
              ),
            ),
          ),
        ),
      );
      expect(find.byType(GlassScaffold), findsOneWidget);
      expect(measuredTop, 24 + 52 + 8);
    },
  );

  testWidgets(
    'MicaGlassCircleButton follows liquidGlassOpacity for both neutral and prominent buttons',
    (tester) async {
      final app = _TestApp();
      final theme = ThemeController(store: app.store);
      await theme.setLiquidGlassEnabled(true);
      await theme.setLiquidGlassOpacity(0.0);
      final contacts = ContactsService(store: app.store);
      final display = MessageDisplayController(store: app.store);
      addTearDown(app.dispose);
      addTearDown(theme.dispose);
      addTearDown(contacts.dispose);
      addTearDown(display.dispose);

      await tester.pumpWidget(
        _wrapProviders(
          app: app,
          theme: theme,
          contacts: contacts,
          display: display,
          home: Scaffold(
            body: Row(
              children: [
                MicaGlassCircleButton(
                  key: const ValueKey('plus-btn'),
                  onPressed: () {},
                  icon: const Icon(Icons.add),
                ),
                MicaGlassCircleButton(
                  key: const ValueKey('send-btn'),
                  prominent: true,
                  onPressed: () {},
                  icon: const Icon(Icons.arrow_upward),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      double surfaceAlpha(Key buttonKey) {
        final surface = tester.widget<MicaGlassSurface>(
          find.descendant(
            of: find.byKey(buttonKey),
            matching: find.byType(MicaGlassSurface),
          ),
        );
        return surface.color!.a;
      }

      final plusLow = surfaceAlpha(const ValueKey('plus-btn'));
      final sendLow = surfaceAlpha(const ValueKey('send-btn'));

      await theme.setLiquidGlassOpacity(0.85);
      await tester.pumpAndSettle();

      final plusHigh = surfaceAlpha(const ValueKey('plus-btn'));
      final sendHigh = surfaceAlpha(const ValueKey('send-btn'));

      expect(plusHigh, greaterThan(plusLow + 0.4));
      expect(sendHigh, greaterThan(sendLow + 0.3));
    },
  );

  testWidgets(
    'liquid glass MessageThreadScreen keeps top GlassAppBar surface permanently visible',
    (tester) async {
      const recorder = MethodChannel('com.llfbandit.record/messages');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        recorder,
        (_) async => null,
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          recorder,
          null,
        ),
      );

      final app = _TestApp(
        messages: const [
          MessageModel(
            guid: 'm-1',
            chatGuid: 'chat-1',
            text: 'Top bar stays visible while typing',
            isFromMe: true,
            dateCreated: 1700000001000,
          ),
        ],
      );
      final theme = ThemeController(store: app.store);
      await theme.setLiquidGlassEnabled(true);
      final contacts = ContactsService(store: app.store);
      final display = MessageDisplayController(store: app.store);
      addTearDown(app.dispose);
      addTearDown(theme.dispose);
      addTearDown(contacts.dispose);
      addTearDown(display.dispose);

      await tester.pumpWidget(
        _wrapProviders(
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

      final bar = tester.widget<GlassAppBar>(find.byType(GlassAppBar));
      expect(bar.automaticSurfaceVisibility, isFalse);

      final composerPill = find.byWidgetPredicate(
        (w) =>
            w is MicaGlassSurface &&
            w.key is ValueKey<String> &&
            (w.key! as ValueKey<String>).value.startsWith('composer-input-'),
      );
      final emptyPillRect = tester.getRect(composerPill);
      expect(emptyPillRect.height, 46);
      expect(find.byType(AnimatedScale), findsNothing);

      final input = find.byType(TextField).first;
      for (final text in ['Hello', '你好', '🙂']) {
        await tester.enterText(input, text);
        await tester.pumpAndSettle();
        expect(tester.getRect(composerPill), emptyPillRect, reason: text);
      }

      // Typing into the composer must keep the bar configured as always visible.
      await tester.enterText(input, 'Hello\nworld');
      await tester.pumpAndSettle();
      final barAfterTyping = tester.widget<GlassAppBar>(
        find.byType(GlassAppBar),
      );
      expect(barAfterTyping.automaticSurfaceVisibility, isFalse);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'liquid glass HiddenChatsPage leaves clearance below floating GlassAppBar',
    (tester) async {
      final app = _TestApp(
        hiddenChatItems: const [
          ChatSummary(
            guid: 'chat-hidden-1',
            displayName: 'Hidden Alice',
            effectiveService: 'imessage',
          ),
        ],
      );
      final theme = ThemeController(store: app.store);
      await theme.setLiquidGlassEnabled(true);
      final contacts = ContactsService(store: app.store);
      final display = MessageDisplayController(store: app.store);
      addTearDown(app.dispose);
      addTearDown(theme.dispose);
      addTearDown(contacts.dispose);
      addTearDown(display.dispose);

      await tester.pumpWidget(
        _wrapProviders(
          app: app,
          theme: theme,
          contacts: contacts,
          display: display,
          home: HiddenChatsPage(app: app),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Hidden Alice'), findsOneWidget);
      final listView = tester.widget<ListView>(find.byType(ListView));
      final padding = listView.padding! as EdgeInsets;
      // Must include the floating GlassAppBar toolbar height (52px) plus extra
      // spacing (8px), not fall back to statusBar + 8 when context sits above
      // MicaGlassScaffold.
      expect(padding.top, greaterThanOrEqualTo(60.0));
      expect(tester.takeException(), isNull);
    },
  );
}
