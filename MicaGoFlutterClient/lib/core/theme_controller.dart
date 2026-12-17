import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../app/theme.dart';
import 'storage/secure_store.dart';
import 'platform/linux_desktop.dart';
import 'ui/glass_theme_widgets.dart';

/// Theme color choice. `system` = use Android 12+ dynamic (Material You) colors
/// when available; the rest are fixed seed colors.
enum ThemeColorChoice {
  system,
  micago,
  bicao,
  wisteria,
  citrus,
  blackWhite,
  paleGold,
  wineRed,
  blueGreen,
  indigo,
  dianthus,
  witheredGrass,
  amber,
  liquidGlass,
  linuxDesktop,
}

/// Language choice. Null locale follows the system.
enum LanguageChoice { system, english, simplifiedChinese, traditionalChinese }

/// Visual UI style choice.
enum AppThemeStyle { md3, liquidGlass, miuix }

/// App appearance + language preferences, persisted locally.
class ThemeController extends ChangeNotifier {
  final SecureStore store;

  ThemeController({required this.store});

  ThemeMode themeMode = ThemeMode.system;
  ThemeColorChoice colorChoice = ThemeColorChoice.micago;
  bool liquidGlassEnabled = false;
  bool miuixEnabled = false;
  double liquidGlassOpacity = 0.20;
  GlassQuality liquidGlassQuality = GlassQuality.premium;
  LanguageChoice language = LanguageChoice.system;
  String? chatBackgroundPath;
  bool systemColorsAvailable = false;
  static const minTextScale = 0.85;
  static const maxTextScale = 1.30;
  double textScale = 1;
  bool boldText = false;

  Future<void> setTextScale(double scale, {bool save = true}) async {
    if (!scale.isFinite) return;
    final next = scale.clamp(minTextScale, maxTextScale);
    if (textScale != next) {
      textScale = next;
      notifyListeners();
    }
    if (save) await store.writeValue(_kTextScale, next.toString());
  }

  Future<void> setBoldText(bool enabled) async {
    if (boldText == enabled) return;
    boldText = enabled;
    notifyListeners();
    await store.writeValue(_kBoldText, enabled.toString());
  }

  bool get useSystemColors =>
      !isLinuxDesktop &&
      systemColorsAvailable &&
      colorChoice == ThemeColorChoice.system;
  bool get useBlackWhite => colorChoice == ThemeColorChoice.blackWhite;
  bool get useLiquidGlass => liquidGlassEnabled;
  bool get useMiuix => miuixEnabled;
  AppThemeStyle get themeStyle => liquidGlassEnabled
      ? AppThemeStyle.liquidGlass
      : miuixEnabled
      ? AppThemeStyle.miuix
      : AppThemeStyle.md3;
  bool get useLinuxTheme =>
      isLinuxDesktop &&
      !liquidGlassEnabled &&
      !miuixEnabled &&
      colorChoice == ThemeColorChoice.linuxDesktop;
  List<ThemeColorChoice> get availableColorChoices => [
    if (!isLinuxDesktop && systemColorsAvailable) ThemeColorChoice.system,
    for (final choice in ThemeColorChoice.values)
      if (choice != ThemeColorChoice.system &&
          choice != ThemeColorChoice.liquidGlass &&
          (isLinuxDesktop || choice != ThemeColorChoice.linuxDesktop))
        choice,
  ];

  /// Seed color used when dynamic color is off/unavailable.
  Color get seedColor {
    switch (colorChoice) {
      case ThemeColorChoice.system:
      case ThemeColorChoice.micago:
        return MicaGoTheme.seed;
      case ThemeColorChoice.bicao:
        return const Color(0xFF2E7D32);
      case ThemeColorChoice.wisteria:
        return const Color(0xFF7E6BAE);
      case ThemeColorChoice.citrus:
        return const Color(0xFFE65100);
      case ThemeColorChoice.blackWhite:
        return const Color(0xFF2E2E2E);
      case ThemeColorChoice.paleGold:
        return const Color(0xFFB89B5E);
      case ThemeColorChoice.wineRed:
        return const Color(0xFF8B1E3F);
      case ThemeColorChoice.blueGreen:
        return const Color(0xFF1F6F6A);
      case ThemeColorChoice.indigo:
        return const Color(0xFF2F3A73);
      case ThemeColorChoice.dianthus:
        return const Color(0xFFE889A8);
      case ThemeColorChoice.witheredGrass:
        return const Color(0xFF9C8A4F);
      case ThemeColorChoice.amber:
        return const Color(0xFFB8792B);
      case ThemeColorChoice.liquidGlass:
        return const Color(0xFF007AFF);
      case ThemeColorChoice.linuxDesktop:
        return const Color(0xFF1D699D);
    }
  }

  /// Locale override, or null to follow the system.
  Locale? get locale {
    switch (language) {
      case LanguageChoice.system:
        return null;
      case LanguageChoice.english:
        return const Locale('en');
      case LanguageChoice.simplifiedChinese:
        return const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hans');
      case LanguageChoice.traditionalChinese:
        return const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant');
    }
  }

  static const _kMode = 'micago.theme.mode';
  static const _kColor = 'micago.theme.color';
  static const _kLiquidGlass = 'micago.theme.liquidGlass';
  static const _kLiquidGlassOpacity = 'micago.theme.liquidGlassOpacity';
  static const _kLiquidGlassQuality = 'micago.theme.liquidGlassQuality';
  static const _kMiuix = 'micago.theme.miuix';
  static const _kLang = 'micago.theme.lang';
  static const _kChatBackground = 'micago.theme.chatBackgroundPath';
  static const _kTextScale = 'micago.theme.textScale';
  static const _kBoldText = 'micago.theme.boldText';

  Future<void> bootstrap() async {
    final savedScale =
        await store.readValue(_kTextScale) ??
        (isLinuxDesktop ? await store.readValue('micago.linux.textScale') : null);
    final scale = double.tryParse(savedScale ?? '');
    if (scale != null && scale.isFinite) {
      textScale = scale.clamp(minTextScale, maxTextScale);
    }
    boldText = await store.readValue(_kBoldText) == 'true';
    themeMode = _parseMode(await store.readValue(_kMode));
    final rawColor = await store.readValue(_kColor);
    final rawGlass = await store.readValue(_kLiquidGlass);
    final rawGlassOpacity = double.tryParse(
      await store.readValue(_kLiquidGlassOpacity) ?? '',
    );
    if (rawGlassOpacity != null && rawGlassOpacity.isFinite) {
      liquidGlassOpacity = rawGlassOpacity.clamp(0.0, 0.90);
    }
    liquidGlassQuality = _parseGlassQuality(
      await store.readValue(_kLiquidGlassQuality),
    );
    final rawMiuix = await store.readValue(_kMiuix);
    if (rawColor == ThemeColorChoice.liquidGlass.name) {
      liquidGlassEnabled = rawGlass == null ? true : rawGlass == 'true';
      miuixEnabled = !liquidGlassEnabled && rawMiuix == 'true';
      colorChoice = ThemeColorChoice.micago;
      await store.writeValue(_kLiquidGlass, liquidGlassEnabled ? 'true' : 'false');
      await store.writeValue(_kColor, colorChoice.name);
    } else {
      liquidGlassEnabled = rawGlass == 'true';
      miuixEnabled = !liquidGlassEnabled && rawMiuix == 'true';
      colorChoice = _parseColor(rawColor);
    }
    language = _parseLang(await store.readValue(_kLang));
    chatBackgroundPath = await store.readValue(_kChatBackground);
    notifyListeners();
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    themeMode = mode;
    notifyListeners();
    await store.writeValue(_kMode, mode.name);
  }

  Future<void> setLiquidGlassEnabled(bool enabled) async {
    liquidGlassEnabled = enabled;
    if (enabled) {
      miuixEnabled = false;
      unawaited(ensureLiquidGlassInitialized());
    }
    notifyListeners();
    await store.writeValue(_kLiquidGlass, enabled ? 'true' : 'false');
    if (enabled) {
      await store.writeValue(_kMiuix, 'false');
    }
  }

  Future<void> setMiuixEnabled(bool enabled) async {
    miuixEnabled = enabled;
    if (enabled) {
      liquidGlassEnabled = false;
    }
    notifyListeners();
    await store.writeValue(_kMiuix, enabled ? 'true' : 'false');
    if (enabled) {
      await store.writeValue(_kLiquidGlass, 'false');
    }
  }

  Future<void> setThemeStyle(AppThemeStyle style) async {
    liquidGlassEnabled = style == AppThemeStyle.liquidGlass;
    miuixEnabled = style == AppThemeStyle.miuix;
    if (liquidGlassEnabled) {
      unawaited(ensureLiquidGlassInitialized());
    }
    notifyListeners();
    await store.writeValue(_kLiquidGlass, liquidGlassEnabled ? 'true' : 'false');
    await store.writeValue(_kMiuix, miuixEnabled ? 'true' : 'false');
  }

  Future<void> setLiquidGlassOpacity(double value, {bool save = true}) async {
    if (!value.isFinite) return;
    liquidGlassOpacity = value.clamp(0.0, 0.90);
    notifyListeners();
    if (!save) return;
    await store.writeValue(
      _kLiquidGlassOpacity,
      liquidGlassOpacity.toStringAsFixed(3),
    );
  }

  Future<void> setLiquidGlassQuality(GlassQuality quality) async {
    if (liquidGlassQuality == quality) return;
    liquidGlassQuality = quality;
    notifyListeners();
    await store.writeValue(_kLiquidGlassQuality, quality.name);
  }

  Future<void> setColorChoice(ThemeColorChoice choice) async {
    if (choice == ThemeColorChoice.liquidGlass) {
      liquidGlassEnabled = true;
      miuixEnabled = false;
      unawaited(ensureLiquidGlassInitialized());
      colorChoice = ThemeColorChoice.micago;
      notifyListeners();
      await store.writeValue(_kLiquidGlass, 'true');
      await store.writeValue(_kMiuix, 'false');
      await store.writeValue(_kColor, colorChoice.name);
      return;
    }
    if (!isLinuxDesktop && choice == ThemeColorChoice.linuxDesktop) {
      choice = ThemeColorChoice.micago;
    }
    if (choice == ThemeColorChoice.system &&
        (isLinuxDesktop || !systemColorsAvailable)) {
      choice = ThemeColorChoice.micago;
    }
    colorChoice = choice;
    notifyListeners();
    await store.writeValue(_kColor, choice.name);
  }

  void setSystemColorsAvailable(bool available) {
    if (systemColorsAvailable == available &&
        (available || colorChoice != ThemeColorChoice.system)) {
      return;
    }
    systemColorsAvailable = available;
    notifyListeners();
  }

  Future<void> setLanguage(LanguageChoice lang) async {
    language = lang;
    notifyListeners();
    await store.writeValue(_kLang, lang.name);
  }

  Future<void> setChatBackgroundFromFile(String sourcePath) async {
    final source = File(sourcePath);
    if (!await source.exists()) {
      return;
    }
    final dir = await getApplicationSupportDirectory();
    final bgDir = Directory(p.join(dir.path, 'chat-backgrounds'));
    await bgDir.create(recursive: true);
    final ext = p.extension(sourcePath).toLowerCase();
    final safeExt = ext.isEmpty ? '.jpg' : ext;
    final dest = File(
      p.join(
        bgDir.path,
        'chat_background_${DateTime.now().millisecondsSinceEpoch}$safeExt',
      ),
    );
    await source.copy(dest.path);
    await _replaceChatBackground(dest.path);
  }

  Future<void> setChatBackgroundBytes(
    Uint8List bytes, {
    String extension = '.png',
  }) async {
    if (bytes.isEmpty) return;
    final dir = await getApplicationSupportDirectory();
    final bgDir = Directory(p.join(dir.path, 'chat-backgrounds'));
    await bgDir.create(recursive: true);
    final safeExt = extension.startsWith('.') ? extension : '.$extension';
    final dest = File(
      p.join(
        bgDir.path,
        'chat_background_${DateTime.now().millisecondsSinceEpoch}$safeExt',
      ),
    );
    final tmp = File('${dest.path}.tmp');
    await tmp.writeAsBytes(bytes, flush: true);
    await tmp.rename(dest.path);
    await _replaceChatBackground(dest.path);
  }

  Future<void> clearChatBackground() => _replaceChatBackground(null);

  Future<void> _replaceChatBackground(String? nextPath) async {
    final previous = chatBackgroundPath;
    chatBackgroundPath = nextPath;
    notifyListeners();
    if (nextPath == null) {
      await store.deleteValue(_kChatBackground);
    } else {
      await store.writeValue(_kChatBackground, nextPath);
    }
    if (previous != null && previous != nextPath) {
      final old = File(previous);
      if (await old.exists()) {
        try {
          await old.delete();
        } catch (_) {}
      }
    }
  }

  ThemeMode _parseMode(String? v) => ThemeMode.values.firstWhere(
    (m) => m.name == v,
    orElse: () => ThemeMode.system,
  );

  ThemeColorChoice _parseColor(String? v) {
    if (isLinuxDesktop && v == ThemeColorChoice.system.name) {
      return ThemeColorChoice.micago;
    }
    if (!isLinuxDesktop && v == ThemeColorChoice.linuxDesktop.name) {
      return ThemeColorChoice.micago;
    }
    return ThemeColorChoice.values.firstWhere(
      (c) => c.name == v,
      orElse: () => switch (v) {
        'blue' => ThemeColorChoice.micago,
        'green' => ThemeColorChoice.bicao,
        'purple' => ThemeColorChoice.wisteria,
        'orange' => ThemeColorChoice.citrus,
        'suoh' => ThemeColorChoice.wineRed,
        'enshuNezu' => ThemeColorChoice.micago,
        _ => ThemeColorChoice.micago,
      },
    );
  }

  LanguageChoice _parseLang(String? v) {
    if (v == 'chinese') return LanguageChoice.simplifiedChinese;
    return LanguageChoice.values.firstWhere(
      (l) => l.name == v,
      orElse: () => LanguageChoice.system,
    );
  }

  GlassQuality _parseGlassQuality(String? v) => GlassQuality.values.firstWhere(
    (q) => q.name == v,
    orElse: () => GlassQuality.premium,
  );
}

/// Apply the app preference to the platform's (possibly nonlinear) text scale.
class AppTextScaler extends TextScaler {
  const AppTextScaler(this.system, this.factor);

  final TextScaler system;
  final double factor;

  @override
  double scale(double fontSize) => system.scale(fontSize) * factor;

  @override
  double get textScaleFactor => scale(14) / 14;

  @override
  bool operator ==(Object other) =>
      other is AppTextScaler && system == other.system && factor == other.factor;

  @override
  int get hashCode => Object.hash(system, factor);
}
