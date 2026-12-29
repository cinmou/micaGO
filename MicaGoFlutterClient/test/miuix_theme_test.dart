import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

import 'package:mica_go/app/theme.dart';
import 'package:mica_go/core/app_controller.dart';
import 'package:mica_go/core/l10n/app_localizations.dart';
import 'package:mica_go/core/models/connection_profile.dart';
import 'package:mica_go/core/storage/local_cache_store.dart';
import 'package:mica_go/core/storage/secure_store.dart';
import 'package:mica_go/core/theme_controller.dart';
import 'package:mica_go/core/ui/app_dialog.dart';
import 'package:mica_go/core/ui/miuix_theme_widgets.dart';
import 'package:mica_go/features/chats/chat_composer_input.dart';
import 'package:mica_go/features/chats/message_thread_screen.dart';
import 'package:mica_go/features/chats/models/chat_summary.dart';
import 'package:mica_go/features/chats/models/merged_chat.dart';
import 'package:mica_go/features/chats/models/message_model.dart';
import 'package:mica_go/features/contacts/contacts_service.dart';
import 'package:mica_go/features/settings/message_display_controller.dart';
import 'package:mica_go/features/settings/settings_screen.dart';

class _TestStore implements SecureStore {
  final values = <String, String>{};
  final bool compatibilityMode;
  _TestStore({this.compatibilityMode = false});

  @override
  Future<bool> compatibilityStorageEnabled() async => compatibilityMode;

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
  _TestCache({this.threadMessages = const []});

  @override
  Future<String?> readMetadata(String key) async => null;

  @override
  Future<void> writeMetadata(String key, String value) async {}

  @override
  Future<bool> hasOtherUnreadChats(Set<String> excludeGuids) async => false;

  @override
  Future<Set<String>> legacyHiddenChatGuids() async => const {};

  @override
  Future<void> applyChatVisibility(Set<String> hidden) async {}

  @override
  Future<int> hiddenChatCount() async => 0;

  @override
  Future<int> hiddenMessageCount() async => 0;

  @override
  Future<List<ChatSummary>> listChats({
    bool includeDebug = false,
    bool includeHidden = false,
  }) async => [];

  @override
  Future<List<MessageModel>> listMessages(
    String chatGuid, {
    int? limit = 200,
  }) async => threadMessages;
}

class _TestApp extends AppController {
  final _TestCache _cache;
  final ConnectionProfile? _profile;
  _TestApp({
    List<MessageModel> messages = const [],
    bool compatibilityMode = false,
    ConnectionProfile? profile,
  }) : _cache = _TestCache(threadMessages: messages),
       _profile = profile,
       super(store: _TestStore(compatibilityMode: compatibilityMode));

  @override
  ConnectionProfile? get profile => _profile ?? super.profile;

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
        final isBrandDefault =
            !activeTheme.useBlackWhite &&
            activeTheme.colorChoice == ThemeColorChoice.micago;
        final miuixColors = activeTheme.useMiuix
            ? resolveMiuixColors(
                brightness: Brightness.light,
                seedColor: activeTheme.seedColor,
                isBrandDefault: isBrandDefault,
                useBlackWhite: activeTheme.useBlackWhite,
              )
            : null;
        final baseLight = activeTheme.useBlackWhite
            ? MicaGoTheme.blackWhiteScheme(Brightness.light)
            : ColorScheme.fromSeed(seedColor: activeTheme.seedColor);
        return MaterialApp(
          locale: const Locale('en'),
          supportedLocales: const [Locale('en')],
          localizationsDelegates: const [MicaLocalizations.delegate],
          builder: (context, child) {
            final content = child ?? const SizedBox.shrink();
            if (!activeTheme.useMiuix) return content;
            return MiuixTheme(
              data: MiuixThemeData.light(colors: miuixColors),
              child: content,
            );
          },
          theme: activeTheme.useMiuix
              ? MicaGoTheme.miuix(miuixColors!, Brightness.light)
              : MicaGoTheme.fromScheme(baseLight),
          home: home,
        );
      },
    ),
  );
}

void main() {
  test('Miuix and Liquid Glass are mutually exclusive and persist across bootstrap', () async {
    final store = _TestStore();
    final theme = ThemeController(store: store);
    addTearDown(theme.dispose);

    await theme.setLiquidGlassEnabled(true);
    expect(theme.useLiquidGlass, isTrue);
    expect(theme.useMiuix, isFalse);

    await theme.setMiuixEnabled(true);
    expect(theme.useMiuix, isTrue);
    expect(theme.useLiquidGlass, isFalse);

    final restored = ThemeController(store: store);
    addTearDown(restored.dispose);
    await restored.bootstrap();
    expect(restored.useMiuix, isTrue);
    expect(restored.useLiquidGlass, isFalse);

    await restored.setLiquidGlassEnabled(true);
    expect(restored.useLiquidGlass, isTrue);
    expect(restored.useMiuix, isFalse);
  });

  testWidgets(
    'Miuix mode renders MiuixScaffold, MiuixTopAppBar, MiuixSwitch, MiuixTabRowWithContour, and Miuix AppDialog without altering default mode',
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

      // Default mode unchanged.
      expect(find.byType(AppBar), findsOneWidget);
      expect(find.byType(MiuixScaffold), findsNothing);
      expect(find.byType(MiuixTopAppBar), findsNothing);

      await tester.tap(find.text('Appearance'));
      await tester.pumpAndSettle();
      expect(find.byType(SegmentedButton<AppThemeStyle>), findsOneWidget);
      expect(find.byType(SegmentedButton<ThemeMode>), findsOneWidget);
      expect(find.byType(ChoiceChip), findsWidgets);
      expect(find.byType(MiuixTabRowWithContour), findsNothing);

      // Enable Miuix via the 3-way theme segmented control.
      await tester.tap(find.text('Miuix'));
      await tester.pumpAndSettle();
      expect(theme.useMiuix, isTrue);
      expect(theme.useLiquidGlass, isFalse);
      expect(find.byType(MiuixSmallTopAppBar), findsOneWidget);
      expect(find.byType(MiuixTabRowWithContour), findsNWidgets(2));
      expect(find.byType(SegmentedButton<ThemeMode>), findsNothing);
      // Miuix uses its default HyperOS colors; color picker is MD3-only.
      expect(find.byType(ChoiceChip), findsNothing);
      // App language moved out of Appearance to Settings root (above About).
      expect(find.text('App language'), findsNothing);

      // AppDialog renders with MiuixButton and no Material AlertDialog.
      final ctx = tester.element(find.byType(MiuixTabRowWithContour).first);
      showAppDialog<void>(
        context: ctx,
        builder: (dCtx) => AppDialog(
          title: const Text('Miuix Alert'),
          content: const Text('HyperOS squircle dialog'),
          cancelLabel: 'Cancel',
          onCancel: () => Navigator.pop(dCtx),
          confirmLabel: 'Confirm',
          onConfirm: () => Navigator.pop(dCtx),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(AppDialog),
          matching: find.byType(MiuixButton),
        ),
        findsNWidgets(2),
      );
      expect(find.byType(AlertDialog), findsNothing);
      await tester.tap(find.text('Confirm'));
      await tester.pumpAndSettle();

      // Pop back to root SettingsScreen: shows Material-wrapped MiuixScaffold
      // (no yellow fallback underlines), collapsible MiuixTopAppBar,
      // MiuixSmallTitle, MiuixArrowPreference, and MiuixSwitchPreference.
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(MiuixScaffold), findsOneWidget);
      expect(
        find.ancestor(
          of: find.byType(MiuixScaffold),
          matching: find.byType(Material),
        ),
        findsWidgets,
      );
      expect(find.byType(MiuixTopAppBar), findsOneWidget);
      expect(find.byType(MiuixSmallTitle), findsWidgets);
      expect(find.byType(MiuixArrowPreference), findsWidgets);
      expect(find.byType(MiuixSwitchPreference), findsWidgets);
      expect(find.byType(MiuixSwitch), findsWidgets);

      final language = find.text('App language');
      await tester.scrollUntilVisible(language, 200);
      await tester.ensureVisible(language);
      await tester.pumpAndSettle();
      await tester.tap(language);
      await tester.pumpAndSettle();
      expect(find.byType(SimpleDialog), findsOneWidget);
      expect(find.byIcon(Icons.radio_button_checked), findsOneWidget);
      expect(find.byIcon(Icons.radio_button_unchecked), findsNWidgets(3));
      await tester.tap(find.text('繁體中文'));
      await tester.pumpAndSettle();
      expect(theme.language, LanguageChoice.traditionalChinese);
      expect(find.byType(SimpleDialog), findsNothing);
      await theme.setLanguage(LanguageChoice.system);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('Miuix mode renders message thread app bar and composer cleanly', (
    tester,
  ) async {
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
          text: 'Hello Miuix',
          isFromMe: true,
          dateCreated: 1700000001000,
        ),
      ],
    );
    final theme = ThemeController(store: app.store);
    await theme.setMiuixEnabled(true);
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

    expect(find.byType(MicaMiuixChatAppBar), findsOneWidget);
    expect(find.text('Hello Miuix'), findsOneWidget);
    expect(find.byType(MicaMiuixIconButton), findsWidgets);
    final composer = find.byType(ChatComposerInput);
    final pill = find.ancestor(
      of: composer,
      matching: find.byWidgetPredicate(
        (w) => w is ConstrainedBox && w.constraints.minHeight == 42,
      ),
    );
    final input = find.descendant(
      of: composer,
      matching: find.byType(TextField),
    );
    await tester.tap(input);
    await tester.pumpAndSettle();
    final emptyRect = tester.getRect(pill);
    expect(emptyRect.height, 42);
    final emptyHeight = tester.getSize(composer).height;
    for (final text in ['Hello', '你好', '🙂']) {
      await tester.enterText(input, text);
      await tester.pumpAndSettle();
      expect(tester.getSize(composer).height, emptyHeight, reason: text);
      expect(tester.getRect(pill), emptyRect, reason: text);
    }
    await tester.enterText(input, 'Hello\nMiuix');
    await tester.pumpAndSettle();
    expect(tester.getSize(composer).height, greaterThan(emptyHeight));
    await tester.enterText(input, '');
    await tester.pumpAndSettle();
    expect(tester.getSize(composer).height, emptyHeight);
    expect(tester.getRect(pill), emptyRect);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'Miuix settings separates credential compatibility card from card above it',
    (tester) async {
      final app = _TestApp(
        compatibilityMode: true,
        profile: ConnectionProfile(
          baseUrl: 'https://relay.example',
          token: 'secret',
          deviceId: 'dev-1',
        ),
      );
      final theme = ThemeController(store: app.store);
      await theme.setMiuixEnabled(true);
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

      final compatWrapper = find.byKey(
        const ValueKey('credential-compatibility-card'),
      );
      expect(compatWrapper, findsOneWidget);
      final padding = tester.widget<Padding>(compatWrapper);
      expect((padding.padding as EdgeInsets).top, greaterThanOrEqualTo(12));
      expect(tester.takeException(), isNull);
    },
  );
}
