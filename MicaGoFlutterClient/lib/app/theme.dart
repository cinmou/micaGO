import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../core/platform/linux_desktop.dart';

/// MicaGo branding + Material 3 light/dark themes.
class MicaGoTheme {
  MicaGoTheme._();

  /// Brand seed color. Also the fallback when system dynamic color is unavailable.
  static const Color seed = Color(0xFF007AFF);

  /// Tinted MD3 page surface (`accent1_50`). Ink-wash keeps a neutral surface.
  static Color tintedPageSurface(ColorScheme scheme, {bool inkWash = false}) =>
      inkWash
      ? scheme.surface
      : Color.alphaBlend(scheme.primary.withValues(alpha: 0.10), scheme.surface);

  /// Tinted MD3 header surface (`accent1_100`). Ink-wash keeps a neutral surface.
  static Color tintedHeaderSurface(
    ColorScheme scheme, {
    bool inkWash = false,
  }) => Color.alphaBlend(
    scheme.primary.withValues(alpha: inkWash ? 0.0 : 0.18),
    scheme.surfaceContainerLowest,
  );

  static ThemeData light() => fromSeed(seed, Brightness.light);
  static ThemeData dark() => fromSeed(seed, Brightness.dark);

  /// Linux desktop palette inspired by Breeze's neutral surfaces and blue focus.
  static ThemeData linux(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    final scheme =
        ColorScheme.fromSeed(
          seedColor: const Color(0xFF1D699D),
          brightness: brightness,
        ).copyWith(
          primary: dark ? const Color(0xFF79C5EE) : const Color(0xFF1D699D),
          onPrimary: dark ? const Color(0xFF102F41) : Colors.white,
          primaryContainer: dark
              ? const Color(0xFF254759)
              : const Color(0xFFD7EAF8),
          onPrimaryContainer: dark
              ? const Color(0xFFDCEFFB)
              : const Color(0xFF163E59),
          secondary: dark ? const Color(0xFF303A42) : const Color(0xFFE3E8EC),
          onSecondary: dark ? const Color(0xFFE9EEF2) : const Color(0xFF25333F),
          secondaryContainer: dark
              ? const Color(0xFF254759)
              : const Color(0xFFD7EAF8),
          onSecondaryContainer: dark
              ? const Color(0xFFDCEFFB)
              : const Color(0xFF163E59),
          tertiary: dark ? const Color(0xFF79C5EE) : const Color(0xFF1D699D),
          onTertiary: dark ? const Color(0xFF102F41) : Colors.white,
          surface: dark ? const Color(0xFF202428) : const Color(0xFFF5F6F7),
          onSurface: dark ? const Color(0xFFE9EEF2) : const Color(0xFF232A30),
          onSurfaceVariant: dark
              ? const Color(0xFFB4C0C9)
              : const Color(0xFF53616D),
          surfaceContainerLowest: dark ? const Color(0xFF1A1E22) : Colors.white,
          surfaceContainerLow: dark ? const Color(0xFF252A2F) : Colors.white,
          surfaceContainer: dark
              ? const Color(0xFF2A3036)
              : const Color(0xFFEDF0F2),
          surfaceContainerHigh: dark
              ? const Color(0xFF30383F)
              : const Color(0xFFE6EBEF),
          surfaceContainerHighest: dark
              ? const Color(0xFF3A444D)
              : const Color(0xFFDCE3E8),
          outline: dark ? const Color(0xFF7B8D9B) : const Color(0xFF71818E),
          outlineVariant: dark
              ? const Color(0xFF46535E)
              : const Color(0xFFC7D0D8),
          surfaceTint: Colors.transparent,
        );
    final base = fromScheme(scheme);
    final controlShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(6),
    );
    return base.copyWith(
      cardTheme: base.cardTheme.copyWith(
        color: scheme.surfaceContainerLow,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: BorderSide(color: scheme.outlineVariant),
        ),
      ),
      dialogTheme: base.dialogTheme.copyWith(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      popupMenuTheme: base.popupMenuTheme.copyWith(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
      inputDecorationTheme: base.inputDecorationTheme.copyWith(
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(6)),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 12,
          vertical: 10,
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(64, 36),
          shape: controlShape,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(64, 36),
          shape: controlShape,
        ),
      ),
    );
  }

  /// Builds a theme from a seed color (used when dynamic color is off).
  static ThemeData fromSeed(Color seedColor, Brightness brightness) =>
      fromScheme(
        ColorScheme.fromSeed(seedColor: seedColor, brightness: brightness),
      );

  /// Builds a theme from a ready-made [ColorScheme] (used for Android 12+
  /// dynamic / Material You colors).
  static ThemeData fromScheme(ColorScheme scheme, {String? extraEmojiFont}) {
    final inkWash =
        (scheme.primary == const Color(0xFF111111) &&
            scheme.brightness == Brightness.light) ||
        (scheme.primary == const Color(0xFFFFFFFF) &&
            scheme.brightness == Brightness.dark);
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      fontFamily: isLinuxDesktop ? 'sans-serif' : null,
      fontFamilyFallback: [
        'MicaGoCompatSymbols',
        if (extraEmojiFont != null && extraEmojiFont.isNotEmpty) extraEmojiFont,
        if (isLinuxDesktop) 'Noto Color Emoji',
      ],
      appBarTheme: const AppBarTheme(centerTitle: false),
      iconButtonTheme: inkWash
          ? IconButtonThemeData(
              style: IconButton.styleFrom(
                foregroundColor: scheme.onSurface,
                disabledForegroundColor: scheme.onSurface.withValues(
                  alpha: 0.34,
                ),
              ),
            )
          : null,
      cardTheme: CardThemeData(
        clipBehavior: Clip.antiAlias,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: scheme.outlineVariant),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: scheme.surfaceContainerHigh,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: scheme.surfaceContainerHigh,
        modalBackgroundColor: scheme.surfaceContainerHigh,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
        ),
        clipBehavior: Clip.antiAlias,
      ),
      popupMenuTheme: PopupMenuThemeData(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      ),
      inputDecorationTheme: const InputDecorationTheme(
        border: OutlineInputBorder(),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size.fromHeight(48),
          backgroundColor: inkWash ? scheme.primary : null,
          foregroundColor: inkWash ? scheme.onPrimary : null,
          disabledBackgroundColor: inkWash
              ? scheme.surfaceContainerHighest
              : null,
          disabledForegroundColor: inkWash
              ? scheme.onSurface.withValues(alpha: 0.42)
              : null,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
      ),
    );
  }

  /// Preserves the legacy `dynamic_color 1.8.1` surface role behavior where
  /// `surfaceContainer*` fell back to `surface`, keeping default MD3 top bars
  /// and surfaces identical on Android dynamic-color devices after upgrading
  /// `dynamic_color` to 1.9.0.
  static ColorScheme preserveLegacyDynamicSurfaces(ColorScheme scheme) =>
      scheme.copyWith(
        surfaceContainerLowest: scheme.surface,
        surfaceContainerLow: scheme.surface,
        surfaceContainer: scheme.surface,
        surfaceContainerHigh: scheme.surface,
        surfaceContainerHighest: scheme.surface,
      );

  /// Apple iOS 27 Liquid Glass ThemeData (used ONLY when Liquid Glass is on).
  /// Strictly follows Apple iOS 27 / `liquid_glass_widgets 1.29` guidelines:
  /// scrolling inset-grouped cards stay crisp opaque (`#FFFFFF` / `#1C1C1E`,
  /// 26pt continuous superellipse) over `#F2F2F7` / `#000000` grouped canvas,
  /// while floating chrome and lifted controls carry live refractive glass.
  static ThemeData liquidGlass(
    ColorScheme scheme, {
    double glassOpacity = 0.20,
    String? extraEmojiFont,
  }) {
    final base = fromScheme(scheme, extraEmojiFont: extraEmojiFont);
    final dark = scheme.brightness == Brightness.dark;
    final canvasColor = dark
        ? const Color(0xFF000000)
        : const Color(0xFFF2F2F7);
    final cardColor = dark ? const Color(0xFF1C1C1E) : const Color(0xFFFFFFFF);
    final cardStroke = dark
        ? Colors.white.withValues(alpha: 0.10)
        : Colors.black.withValues(alpha: 0.05);
    final hairlineColor = dark
        ? const Color(0xFF38383A)
        : const Color(0xFFE5E5EA);
    return base.copyWith(
      scaffoldBackgroundColor: canvasColor,
      canvasColor: canvasColor,
      cupertinoOverrideTheme: CupertinoThemeData(
        brightness: scheme.brightness,
        primaryColor: scheme.primary,
        scaffoldBackgroundColor: canvasColor,
      ),
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: GlassPageTransitionsBuilder(),
          TargetPlatform.iOS: GlassPageTransitionsBuilder(),
          TargetPlatform.macOS: GlassPageTransitionsBuilder(),
        },
      ),
      cardTheme: CardThemeData(
        clipBehavior: Clip.antiAlias,
        elevation: 0,
        margin: EdgeInsets.zero,
        color: cardColor,
        surfaceTintColor: Colors.transparent,
        shape: RoundedSuperellipseBorder(
          borderRadius: BorderRadius.circular(26),
          side: BorderSide(color: cardStroke, width: 0.6),
        ),
      ),
      dividerTheme: DividerThemeData(
        color: hairlineColor,
        thickness: 0.5,
        space: 1,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          shape: const StadiumBorder(),
          elevation: 0,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          shape: const StadiumBorder(),
          side: BorderSide(color: cardStroke, width: 0.8),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        shape: RoundedSuperellipseBorder(
          borderRadius: BorderRadius.circular(22),
        ),
      ),
      chipTheme: base.chipTheme.copyWith(shape: const StadiumBorder()),
    );
  }

  /// HyperOS / Miuix ThemeData strictly following `flutter_miuix` design rules
  /// (used ONLY when Miuix theme is enabled). Uses authentic HyperOS surface
  /// hierarchy (`surface` canvas + borderless `MiuixSquircleBorder(16)` cards),
  /// hairline `dividerLine`, and 16dp squircle controls.
  static ThemeData miuix(
    MiuixColors miuix,
    Brightness brightness, {
    String? extraEmojiFont,
  }) {
    final dark = brightness == Brightness.dark;
    final scheme =
        (dark ? const ColorScheme.dark() : const ColorScheme.light()).copyWith(
          primary: miuix.primary,
          onPrimary: miuix.onPrimary,
          primaryContainer: miuix.tertiaryContainer,
          onPrimaryContainer: miuix.onTertiaryContainer,
          secondary: miuix.secondaryVariant,
          onSecondary: miuix.onSecondaryVariant,
          secondaryContainer: miuix.secondaryVariant,
          onSecondaryContainer: miuix.onSecondaryVariant,
          tertiary: miuix.primaryVariant,
          onTertiary: miuix.onPrimary,
          tertiaryContainer: miuix.tertiaryContainer,
          onTertiaryContainer: miuix.onTertiaryContainer,
          error: miuix.error,
          onError: miuix.onError,
          errorContainer: miuix.errorContainer,
          onErrorContainer: miuix.onErrorContainer,
          surface: miuix.surface,
          onSurface: miuix.onSurface,
          onSurfaceVariant: miuix.onSurfaceVariantSummary,
          surfaceContainerLowest: miuix.background,
          surfaceContainerLow: miuix.surfaceContainer,
          surfaceContainer: miuix.surfaceContainer,
          surfaceContainerHigh: dark
              ? miuix.surfaceContainerHighest
              : miuix.surfaceContainer,
          surfaceContainerHighest: miuix.surfaceContainerHighest,
          outline: miuix.outline,
          outlineVariant: miuix.dividerLine,
          surfaceTint: Colors.transparent,
        );
    final base = fromScheme(scheme, extraEmojiFont: extraEmojiFont);
    final buttonShape = RoundedSuperellipseBorder(
      borderRadius: BorderRadius.circular(MiuixButtonDefaults.cornerRadius),
    );
    return base.copyWith(
      scaffoldBackgroundColor: miuix.surface,
      canvasColor: miuix.surface,
      cardTheme: CardThemeData(
        clipBehavior: Clip.antiAlias,
        elevation: 0,
        margin: EdgeInsets.zero,
        color: miuix.surfaceContainer,
        surfaceTintColor: Colors.transparent,
        shape: const MiuixSquircleBorder(
          cornerRadius: MiuixCardDefaults.cornerRadius,
        ),
      ),
      dividerTheme: DividerThemeData(
        color: miuix.dividerLine,
        thickness: 0.5,
        space: 1,
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: miuix.background,
        surfaceTintColor: Colors.transparent,
        shape: const MiuixSquircleBorder(
          cornerRadius: MiuixDialogDefaults.cornerRadius,
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: miuix.background,
        modalBackgroundColor: miuix.background,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(MiuixBottomSheetDefaults.cornerRadius),
          ),
        ),
        clipBehavior: Clip.antiAlias,
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: miuix.surfaceContainer,
        surfaceTintColor: Colors.transparent,
        shape: const MiuixSquircleBorder(cornerRadius: 16),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size.fromHeight(48),
          backgroundColor: miuix.primary,
          foregroundColor: miuix.onPrimary,
          disabledBackgroundColor: miuix.disabledPrimaryButton,
          disabledForegroundColor: miuix.disabledOnPrimaryButton,
          shape: buttonShape,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size.fromHeight(48),
          foregroundColor: miuix.onSecondaryVariant,
          backgroundColor: miuix.secondaryVariant,
          side: BorderSide.none,
          shape: buttonShape,
        ),
      ),
      chipTheme: base.chipTheme.copyWith(
        shape: RoundedSuperellipseBorder(
          borderRadius: BorderRadius.circular(12),
        ),
        side: BorderSide.none,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: miuix.secondaryContainer,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(
            MiuixTextFieldDefaults.cornerRadius,
          ),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(
            MiuixTextFieldDefaults.cornerRadius,
          ),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(
            MiuixTextFieldDefaults.cornerRadius,
          ),
          borderSide: BorderSide(
            color: miuix.primary,
            width: MiuixTextFieldDefaults.borderWidth,
          ),
        ),
      ),
    );
  }

  static ColorScheme blackWhiteScheme(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    return (dark ? const ColorScheme.dark() : const ColorScheme.light())
        .copyWith(
          primary: dark ? const Color(0xFFFFFFFF) : const Color(0xFF111111),
          onPrimary: dark ? const Color(0xFF111111) : const Color(0xFFFFFFFF),
          primaryContainer: dark
              ? const Color(0xFF3A3A3A)
              : const Color(0xFFEAEAEA),
          onPrimaryContainer: dark
              ? const Color(0xFFFFFFFF)
              : const Color(0xFF111111),
          secondary: dark ? const Color(0xFFE6E6E6) : const Color(0xFF3A3A3A),
          onSecondary: dark ? const Color(0xFF111111) : const Color(0xFFFFFFFF),
          secondaryContainer: dark
              ? const Color(0xFF303030)
              : const Color(0xFFEDEDED),
          onSecondaryContainer: dark
              ? const Color(0xFFFFFFFF)
              : const Color(0xFF111111),
          tertiary: dark ? const Color(0xFFFFFFFF) : const Color(0xFF555555),
          onTertiary: dark ? const Color(0xFF111111) : const Color(0xFFFFFFFF),
          tertiaryContainer: dark
              ? const Color(0xFF3A3A3A)
              : const Color(0xFFE0E0E0),
          onTertiaryContainer: dark
              ? const Color(0xFFFFFFFF)
              : const Color(0xFF111111),
          error: dark ? const Color(0xFFFFB4AB) : const Color(0xFFB3261E),
          onError: dark ? const Color(0xFF690005) : const Color(0xFFFFFFFF),
          surface: dark ? const Color(0xFF000000) : const Color(0xFFFFFFFF),
          onSurface: dark ? const Color(0xFFFFFFFF) : const Color(0xFF111111),
          surfaceContainerLowest: dark
              ? const Color(0xFF000000)
              : const Color(0xFFFFFFFF),
          surfaceContainerLow: dark
              ? const Color(0xFF0A0A0A)
              : const Color(0xFFF7F7F7),
          surfaceContainer: dark
              ? const Color(0xFF101010)
              : const Color(0xFFF4F4F4),
          surfaceContainerHigh: dark
              ? const Color(0xFF181818)
              : const Color(0xFFEDEDED),
          surfaceContainerHighest: dark
              ? const Color(0xFF242424)
              : const Color(0xFFE0E0E0),
          onSurfaceVariant: dark
              ? const Color(0xFFE0E0E0)
              : const Color(0xFF444444),
          outline: dark ? const Color(0xFF8A8A8A) : const Color(0xFF9A9A9A),
          outlineVariant: dark
              ? const Color(0xFF444444)
              : const Color(0xFFD0D0D0),
          inverseSurface: dark
              ? const Color(0xFFF2F2F2)
              : const Color(0xFF202020),
          onInverseSurface: dark
              ? const Color(0xFF111111)
              : const Color(0xFFFFFFFF),
          inversePrimary: dark
              ? const Color(0xFF111111)
              : const Color(0xFFEDEDED),
          shadow: const Color(0xFF000000),
          scrim: const Color(0xFF000000),
          surfaceTint: Colors.transparent,
        );
  }

  static ColorScheme liquidGlassScheme(
    Brightness brightness, {
    ColorScheme? base,
    bool isBrandDefault = false,
  }) {
    final dark = brightness == Brightness.dark;
    final resolvedBase =
        base ??
        ColorScheme.fromSeed(
          seedColor: const Color(0xFF007AFF),
          brightness: brightness,
        );
    final useBrandBlue = base == null || isBrandDefault;
    final primary = useBrandBlue
        ? (dark ? const Color(0xFF0A84FF) : const Color(0xFF007AFF))
        : resolvedBase.primary;
    final onPrimary = useBrandBlue ? Colors.white : resolvedBase.onPrimary;
    final primaryContainer = useBrandBlue
        ? (dark ? const Color(0xFF0D2C4D) : const Color(0xFFE1F0FF))
        : resolvedBase.primaryContainer;
    final onPrimaryContainer = useBrandBlue
        ? (dark ? const Color(0xFF64B5FF) : const Color(0xFF004099))
        : resolvedBase.onPrimaryContainer;
    final tertiary = useBrandBlue
        ? (dark ? const Color(0xFF30D158) : const Color(0xFF34C759))
        : resolvedBase.tertiary;
    final onTertiary = useBrandBlue ? Colors.white : resolvedBase.onTertiary;
    // Pure Apple iOS 26/27 HIG neutral grouped & fill palette (zero M3 blue wash).
    final canvas = dark ? const Color(0xFF000000) : const Color(0xFFF2F2F7);
    final card = dark ? const Color(0xFF1C1C1E) : const Color(0xFFFFFFFF);
    final elevated = dark ? const Color(0xFF2C2C2E) : const Color(0xFFF2F2F7);
    final fill = dark ? const Color(0xFF3A3A3C) : const Color(0xFFE5E5EA);
    final onSurface = dark ? const Color(0xFFFFFFFF) : const Color(0xFF000000);
    final onSurfaceVariant = dark
        ? const Color(0xFF8E8E93)
        : const Color(0xFF6E6E73);
    final error = dark ? const Color(0xFFFF453A) : const Color(0xFFFF3B30);
    final errorContainer = dark
        ? const Color(0xFF3D1614)
        : const Color(0xFFFFE5E3);
    final onErrorContainer = dark
        ? const Color(0xFFFF6961)
        : const Color(0xFFD70015);
    return resolvedBase.copyWith(
      primary: primary,
      onPrimary: onPrimary,
      primaryContainer: primaryContainer,
      onPrimaryContainer: onPrimaryContainer,
      secondary: fill,
      onSecondary: onSurface,
      secondaryContainer: fill,
      onSecondaryContainer: onSurface,
      tertiary: tertiary,
      onTertiary: onTertiary,
      error: error,
      onError: Colors.white,
      errorContainer: errorContainer,
      onErrorContainer: onErrorContainer,
      surface: canvas,
      surfaceContainerLowest: dark
          ? const Color(0xFF000000)
          : const Color(0xFFFFFFFF),
      surfaceContainerLow: card,
      surfaceContainer: card,
      surfaceContainerHigh: elevated,
      surfaceContainerHighest: fill,
      onSurface: onSurface,
      onSurfaceVariant: onSurfaceVariant,
      outline: dark ? const Color(0xFF48484A) : const Color(0xFFC6C6C8),
      outlineVariant: dark ? const Color(0xFF38383A) : const Color(0xFFD1D1D6),
      inverseSurface: dark ? const Color(0xFFF2F2F7) : const Color(0xFF1C1C1E),
      onInverseSurface: dark
          ? const Color(0xFF000000)
          : const Color(0xFFFFFFFF),
      surfaceTint: Colors.transparent,
    );
  }
}
