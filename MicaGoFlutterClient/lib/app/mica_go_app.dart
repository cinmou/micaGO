import 'dart:async';

import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:go_router/go_router.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:provider/provider.dart';

import '../core/app_controller.dart';
import '../core/l10n/app_localizations.dart';
import '../core/theme_controller.dart';
import '../core/platform/android_emoji_font.dart';
import '../core/platform/linux_desktop.dart';
import '../core/ui/glass_theme_widgets.dart';
import '../features/contacts/contacts_service.dart';
import '../features/settings/message_display_controller.dart';
import 'router.dart';
import 'theme.dart';

/// Root widget: provides controllers and wires Material 3 themes (with Android
/// 12+ dynamic color) + locale + router.
class MicaGoApp extends StatefulWidget {
  final AppController controller;
  final ContactsService contacts;
  final ThemeController theme;
  final MessageDisplayController messageDisplay;
  final bool settingsOnly;

  const MicaGoApp({
    super.key,
    required this.controller,
    required this.contacts,
    required this.theme,
    required this.messageDisplay,
    this.settingsOnly = false,
  });

  @override
  State<MicaGoApp> createState() => _MicaGoAppState();
}

class _MicaGoAppState extends State<MicaGoApp> {
  late final GoRouter _router = createRouter(
    widget.controller,
    settingsOnly: widget.settingsOnly,
  );

  @override
  void initState() {
    super.initState();
    if (!widget.settingsOnly) {
      widget.contacts.addListener(_refreshNotificationContacts);
      _refreshNotificationContacts();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        unawaited(widget.controller.checkForUpdates(manual: false));
        if (isLinuxDesktop) {
          unawaited(
            widget.controller.setLinuxTrayEnabled(
              widget.controller.linuxTrayEnabled,
              save: false,
            ),
          );
        }
      });
    }
  }

  void _refreshNotificationContacts() {
    if (widget.contacts.status == ContactsStatus.requesting) return;
    unawaited(widget.controller.refreshNotificationContactCache());
  }

  @override
  void dispose() {
    if (!widget.settingsOnly) {
      widget.contacts.removeListener(_refreshNotificationContacts);
    }
    _router.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider<AppController>.value(value: widget.controller),
        ChangeNotifierProvider<ContactsService>.value(value: widget.contacts),
        ChangeNotifierProvider<ThemeController>.value(value: widget.theme),
        ChangeNotifierProvider<MessageDisplayController>.value(
          value: widget.messageDisplay,
        ),
      ],
      child: ValueListenableBuilder<String?>(
        valueListenable: AndroidUpdatedEmojiFont.loadedFamily,
        builder: (context, updatedEmojiFont, _) => Consumer<ThemeController>(
          builder: (context, theme, _) {
          return DynamicColorBuilder(
            builder: (lightDynamic, darkDynamic) {
              final dynamicAvailable = lightDynamic != null;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) {
                  theme.setSystemColorsAvailable(dynamicAvailable);
                }
              });
              final useDynamic = theme.useSystemColors && dynamicAvailable;
              final useBlackWhite = theme.useBlackWhite;
              final useLiquidGlass = theme.useLiquidGlass;
              final useMiuix = theme.useMiuix && !theme.useLinuxTheme;
              final baseLight = useBlackWhite
                  ? MicaGoTheme.blackWhiteScheme(Brightness.light)
                  : useDynamic
                  ? MicaGoTheme.preserveLegacyDynamicSurfaces(
                      lightDynamic.harmonized(),
                    )
                  : ColorScheme.fromSeed(seedColor: theme.seedColor);
              final baseDark = useBlackWhite
                  ? MicaGoTheme.blackWhiteScheme(Brightness.dark)
                  : (useDynamic && darkDynamic != null)
                  ? MicaGoTheme.preserveLegacyDynamicSurfaces(
                      darkDynamic.harmonized(),
                    )
                  : ColorScheme.fromSeed(
                      seedColor: theme.seedColor,
                      brightness: Brightness.dark,
                    );
              final lightMiuix = useMiuix ? lightColorScheme() : null;
              final darkMiuix = useMiuix ? darkColorScheme() : null;
              final lightScheme = useLiquidGlass
                  ? MicaGoTheme.liquidGlassScheme(
                      Brightness.light,
                      isBrandDefault: true,
                    )
                  : baseLight;
              final darkScheme = useLiquidGlass
                  ? MicaGoTheme.liquidGlassScheme(
                      Brightness.dark,
                      isBrandDefault: true,
                    )
                  : baseDark;

              final materialApp = MaterialApp.router(
                builder: (context, child) {
                  Widget content = child ?? const SizedBox.shrink();
                  final brightness = Theme.of(context).brightness;
                  final dark = brightness == Brightness.dark;
                  final media = MediaQuery.of(context);
                  final boldText = media.boldText || theme.boldText;
                  if (useLiquidGlass) {
                    content = GlassAccessibilityScope(
                      reduceMotion: MediaQuery.disableAnimationsOf(context),
                      reduceTransparency: false,
                      child: GlassTheme(
                        data: buildMicaGlassThemeData(
                          brightness: brightness,
                          opacity: theme.liquidGlassOpacity,
                          quality: theme.liquidGlassQuality,
                        ),
                        child: Material(
                          type: MaterialType.transparency,
                          child: content,
                        ),
                      ),
                    );
                  }
                  if (useMiuix) {
                    content = MiuixTheme(
                      data: MiuixThemeData.of(
                        brightness,
                        lightColors: lightMiuix,
                        darkColors: darkMiuix,
                        fontWeightAdjustment: boldText ? 100 : 0,
                      ),
                      child: content,
                    );
                  }
                  content = MediaQuery(
                    data: media.copyWith(
                      textScaler: theme.textScale == 1
                          ? media.textScaler
                          : AppTextScaler(media.textScaler, theme.textScale),
                      boldText: boldText,
                    ),
                    child: content,
                  );
                  if (!isLinuxDesktop) {
                    return AnnotatedRegion<SystemUiOverlayStyle>(
                      value: SystemUiOverlayStyle(
                        statusBarColor: Colors.transparent,
                        statusBarIconBrightness: dark
                            ? Brightness.light
                            : Brightness.dark,
                        statusBarBrightness: dark
                            ? Brightness.dark
                            : Brightness.light,
                        systemNavigationBarColor: Colors.transparent,
                        systemNavigationBarDividerColor: Colors.transparent,
                        systemNavigationBarIconBrightness: dark
                            ? Brightness.light
                            : Brightness.dark,
                        systemNavigationBarContrastEnforced: false,
                      ),
                      child: content,
                    );
                  }
                  return Theme(
                    data: Theme.of(context).copyWith(
                      visualDensity: const VisualDensity(
                        horizontal: -1,
                        vertical: -1,
                      ),
                    ),
                    child: content,
                  );
                },
                title: 'micaGO',
                debugShowCheckedModeBanner: false,
                theme: theme.useLinuxTheme
                    ? MicaGoTheme.linux(Brightness.light)
                    : useMiuix
                    ? MicaGoTheme.miuix(
                        lightMiuix!,
                        Brightness.light,
                        extraEmojiFont: updatedEmojiFont,
                      )
                    : useLiquidGlass
                    ? MicaGoTheme.liquidGlass(
                        lightScheme,
                        glassOpacity: theme.liquidGlassOpacity,
                        extraEmojiFont: updatedEmojiFont,
                      )
                    : MicaGoTheme.fromScheme(
                        lightScheme,
                        extraEmojiFont: updatedEmojiFont,
                      ),
                darkTheme: theme.useLinuxTheme
                    ? MicaGoTheme.linux(Brightness.dark)
                    : useMiuix
                    ? MicaGoTheme.miuix(
                        darkMiuix!,
                        Brightness.dark,
                        extraEmojiFont: updatedEmojiFont,
                      )
                    : useLiquidGlass
                    ? MicaGoTheme.liquidGlass(
                        darkScheme,
                        glassOpacity: theme.liquidGlassOpacity,
                        extraEmojiFont: updatedEmojiFont,
                      )
                    : MicaGoTheme.fromScheme(
                        darkScheme,
                        extraEmojiFont: updatedEmojiFont,
                      ),
                themeMode: theme.themeMode,
                locale: theme.locale,
                supportedLocales: const [
                  Locale('en'),
                  Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hans'),
                  Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
                ],
                localizationsDelegates: const [
                  MicaLocalizations.delegate,
                  GlobalMaterialLocalizations.delegate,
                  GlobalWidgetsLocalizations.delegate,
                  GlobalCupertinoLocalizations.delegate,
                ],
                routerConfig: _router,
              );

              if (!useLiquidGlass) {
                return materialApp;
              }
              return LiquidGlassWidgets.wrap(
                brightnessResolver: Theme.maybeBrightnessOf,
                adaptiveQuality: false,
                respectSystemAccessibility: false,
                theme: buildMicaGlassThemeData(
                  brightness: Brightness.light,
                  opacity: theme.liquidGlassOpacity,
                  quality: theme.liquidGlassQuality,
                ),
                child: materialApp,
              );
            },
          );
        },
        ),
      ),
    );
  }
}
