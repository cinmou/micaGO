import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:provider/provider.dart';

import '../theme_controller.dart';
import 'miuix_theme_widgets.dart';

const double _kMicaGlassToolbarHeight = 52.0;

/// Safe glass-theme check for overlays/dialogs that may render in widget tests
/// without a [ThemeController] ancestor.
bool maybeIsGlassTheme(BuildContext context, {bool listen = false}) {
  try {
    return Provider.of<ThemeController>(context, listen: listen).useLiquidGlass;
  } catch (_) {
    return false;
  }
}

/// Safe ink-wash (black & white) check backed by [ThemeController.useBlackWhite].
bool maybeIsInkWashTheme(BuildContext context, {bool listen = false}) {
  try {
    return Provider.of<ThemeController>(context, listen: listen).useBlackWhite;
  } catch (_) {
    return false;
  }
}

/// Safe read of the user's liquid glass background opacity (`0.0`–`1.0`).
double maybeGlassOpacity(BuildContext context, {bool listen = false}) {
  try {
    return Provider.of<ThemeController>(
      context,
      listen: listen,
    ).liquidGlassOpacity;
  } catch (_) {
    return 0.20;
  }
}

/// Safe read of the user's liquid glass rendering mode (`premium`, `standard`,
/// or `minimal`).
GlassQuality maybeGlassQuality(BuildContext context, {bool listen = false}) {
  try {
    return Provider.of<ThemeController>(
      context,
      listen: listen,
    ).liquidGlassQuality;
  } catch (_) {
    return GlassQuality.premium;
  }
}

/// Whether the current rendering backend supports shader-backed liquid glass
/// (Impeller). Skia (Linux desktop / widget tests) falls back cleanly.
bool get canUseShaderGlass => ui.ImageFilter.isShaderFilterSupported;

Future<void>? _liquidGlassInitFuture;

/// Idempotently initializes liquid glass shaders when supported by the backend.
Future<void> ensureLiquidGlassInitialized() {
  if (!canUseShaderGlass) return Future<void>.value();
  return _liquidGlassInitFuture ??= LiquidGlassWidgets.initialize().catchError((
    Object _,
  ) {
    _liquidGlassInitFuture = null;
  });
}

/// Builds a brightness-pinned, opacity- and quality-aware Apple iOS 27
/// [GlassThemeData].
///
/// - [GlassQuality.premium]: Native `GlassStyle.ios27` multi-pass Impeller
///   shader interpolating smoothly from iOS 27 `clearGlass` at `0%` opacity
///   (crystal-clear optical refraction, zero forced frost clamp, crisp rim
///   outline & specular highlight) to dense smoked/milky iOS 27 glass at `90%`.
/// - [GlassQuality.standard]: Single-pass `lightweight_glass.frag` shader
///   tracking the same opacity curve.
/// - [GlassQuality.minimal]: Shader-free frosted `BackdropFilter` glass.
GlassThemeData buildMicaGlassThemeData({
  required Brightness brightness,
  required double opacity,
  required GlassQuality quality,
}) {
  final o = opacity.clamp(0.0, 1.0);
  final t = o;
  const topLightAngle = math.pi / 2;

  if (quality == GlassQuality.minimal) {
    final lightAlpha = (0.06 + o * 0.94).clamp(0.06, 1.0);
    final darkAlpha = (0.06 + o * 0.94).clamp(0.06, 1.0);
    final blurSigma = 8.0 + o * 14.0;
    return GlassThemeData(
      style: GlassStyle.ios27,
      brightness: brightness,
      light: GlassThemeVariant(
        quality: GlassQuality.minimal,
        glowColors: GlassGlowColors.fallback,
        settings: GlassThemeSettings(
          thickness: 10,
          blur: blurSigma,
          frost: 0.0,
          frostOpacity: 0.0,
          frostClamp: 0.0,
          sizeAdaptive: false,
          glassColor: const Color(0xFFF8F8F8).withValues(alpha: lightAlpha),
        ),
      ),
      dark: GlassThemeVariant(
        quality: GlassQuality.minimal,
        glowColors: GlassGlowColors.fallback,
        settings: GlassThemeSettings(
          thickness: 10,
          blur: blurSigma,
          frost: 0.0,
          frostOpacity: 0.0,
          frostClamp: 0.0,
          sizeAdaptive: false,
          glassColor: const Color(0xFF1C1C1E).withValues(alpha: darkAlpha),
        ),
      ),
    );
  }

  if (quality == GlassQuality.standard) {
    final lightAlpha = o;
    final darkAlpha = o;
    final blurSigma = 0.6 + o * 7.0;
    return GlassThemeData(
      style: GlassStyle.ios27,
      brightness: brightness,
      light: GlassThemeVariant(
        quality: GlassQuality.standard,
        glowColors: GlassGlowColors.fallback,
        settings: GlassThemeSettings(
          glassColor: const Color(0xFFF8F8F8).withValues(alpha: lightAlpha),
          blur: blurSigma,
          frost: 0.0,
          frostOpacity: 0.0,
          frostClamp: 0.0,
          sizeAdaptive: false,
          thickness: 22,
          refractiveIndex: 1.24,
          saturation: 1.15 + t * 0.45,
          lightAngle: topLightAngle,
          lightIntensity: 0.0,
          ambientStrength: 0.0,
          fresnelStrength: 0.0,
          chromaticAberration: 0.0,
          edgeAbsorption: 0.025,
          rimShade: 0.90,
          rimShadeEnds: 0.25,
          rimLight: 1.0,
          shadow: const [
            BoxShadow(
              color: Color(0x0D000000),
              blurRadius: 10,
              offset: Offset(0, 6),
            ),
          ],
        ),
      ),
      dark: GlassThemeVariant(
        quality: GlassQuality.standard,
        glowColors: GlassGlowColors.fallback,
        settings: GlassThemeSettings(
          glassColor: const Color(0xFF1C1C1E).withValues(alpha: darkAlpha),
          blur: blurSigma,
          frost: 0.0,
          frostOpacity: 0.0,
          frostClamp: 0.0,
          sizeAdaptive: false,
          thickness: 22,
          refractiveIndex: 1.24,
          saturation: 1.15 + t * 0.25,
          lightAngle: -topLightAngle,
          lightIntensity: 0.0,
          ambientStrength: 0.0,
          fresnelStrength: 0.0,
          chromaticAberration: 0.0,
          edgeAbsorption: 0.03,
          rimShade: 0.95,
          rimShadeEnds: 0.0,
          rimLight: 1.12,
          bodyShade: t * 0.24,
          shadowElevation: 0,
        ),
      ),
    );
  }

  // Authentic Apple iOS 27 Liquid Glass (GlassQuality.premium):
  // Smoothly spans iOS 27 clearGlass (o == 0.0: crystal clear, refractiveIndex
  // 1.28, thickness 38, crisp rimLight + rimShade) through iOS 27 regular and
  // dense glass as opacity increases. Uses native Pass 1a multi-pass Gaussian
  // blur (`frost: 0`, `frostWeight: 1.0`) instead of 1px interleaved FrostRows
  // + weighted dstIn blending so light-mode tinted buttons never shimmer/flicker
  // during scroll, stretch, or scroll-under app bar transitions.
  final lightAlpha = o;
  final darkAlpha = o;
  final blurSigma = 0.6 + t * 8.4;
  final thickness = 38.0 - t * 6.0;
  final refractiveIndex = 1.28 - t * 0.04;

  return GlassThemeData(
    style: GlassStyle.ios27,
    brightness: brightness,
    light: GlassThemeVariant(
      quality: GlassQuality.premium,
      glowColors: GlassGlowColors.fallback,
      settings: GlassThemeSettings(
        glassColor: const Color(0xFFF8F8F8).withValues(alpha: lightAlpha),
        saturation: 1.12 + t * 0.78,
        blur: blurSigma,
        blurWeight: 1.0,
        frost: 0.0,
        frostOpacity: 0.0,
        frostClamp: 0.0,
        frostWeight: 1.0,
        thickness: thickness,
        refractiveIndex: refractiveIndex,
        lensModel: GlassLensModel.paraxial,
        lightAngle: topLightAngle,
        lightIntensity: 0.0,
        ambientStrength: 0.0,
        fresnelStrength: 0.0,
        chromaticAberration: 0.0,
        edgeAbsorption: 0.025 + t * 0.01,
        rimShade: 0.96,
        rimShadeEnds: 0.25,
        rimLight: 1.02,
        bodyShade: 0.0,
        shadow: const [
          BoxShadow(
            color: Color(0x0E000000),
            blurRadius: 11,
            offset: Offset(0, 6),
          ),
        ],
        sizeAdaptive: false,
      ),
    ),
    dark: GlassThemeVariant(
      quality: GlassQuality.premium,
      glowColors: GlassGlowColors.fallback,
      settings: GlassThemeSettings(
        glassColor: const Color(0xFF1C1C1E).withValues(alpha: darkAlpha),
        saturation: 1.12 + t * 0.30,
        blur: blurSigma,
        blurWeight: 1.0,
        frost: 0.0,
        frostOpacity: 0.0,
        frostClamp: 0.0,
        frostWeight: 1.0,
        thickness: thickness,
        refractiveIndex: refractiveIndex,
        lensModel: GlassLensModel.paraxial,
        lightAngle: -topLightAngle,
        lightIntensity: 0.0,
        ambientStrength: 0.0,
        fresnelStrength: 0.0,
        chromaticAberration: 0.0,
        edgeAbsorption: 0.032,
        rimShade: 1.0,
        rimShadeEnds: 0.0,
        rimLight: 1.15,
        bodyShade: t * 0.28,
        shadowElevation: 0,
        sizeAdaptive: false,
      ),
    ),
  );
}

Color liquidGlassHeaderColor(BuildContext context) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  return dark ? const Color(0xFF000000) : const Color(0xFFF2F2F7);
}

/// Pure Apple Messages chat thread canvas (`#FFFFFF` light / `#000000` dark).
Color liquidGlassChatCanvasColor(BuildContext context) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  return dark ? const Color(0xFF000000) : const Color(0xFFFFFFFF);
}

BoxDecoration liquidGlassPageDecoration(BuildContext context) =>
    BoxDecoration(color: liquidGlassHeaderColor(context));

Color liquidGlassSurfaceColor(BuildContext context, {double? alpha}) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  final opacity = maybeGlassOpacity(context, listen: true).clamp(0.0, 1.0);
  final effectiveAlpha =
      alpha ??
      (dark
          ? (0.06 + opacity * 0.94).clamp(0.06, 1.0)
          : (0.08 + opacity * 0.92).clamp(0.08, 1.0));
  return (dark ? const Color(0xFF1C1C1E) : const Color(0xFFF8F8F8)).withValues(
    alpha: effectiveAlpha,
  );
}

LiquidGlassSettings micaGlassSettings(
  Color color, {
  double blur = 2.0,
  Brightness brightness = Brightness.light,
}) {
  final dark = brightness == Brightness.dark;
  return LiquidGlassSettings(
    glassColor: color,
    bodyMode: GlassBodyMode.clear,
    blur: blur,
    frost: 0.0,
    frostOpacity: 0.0,
    frostClamp: 0.0,
    sizeAdaptive: false,
    lensModel: GlassLensModel.paraxial,
    thickness: 34,
    refractiveIndex: 1.26,
    saturation: dark ? 1.25 : 1.35,
    lightAngle: dark ? -math.pi / 2 : math.pi / 2,
    lightIntensity: 0.0,
    ambientStrength: 0.0,
    fresnelStrength: 0.0,
    chromaticAberration: 0.0,
    edgeAbsorption: dark ? 0.032 : 0.025,
    rimShade: 0.96,
    rimShadeEnds: dark ? 0.0 : 0.25,
    rimLight: dark ? 1.15 : 1.0,
    shadowElevation: 0,
  );
}

class _MicaGlassScaffoldMetrics extends InheritedWidget {
  final double topInset;

  const _MicaGlassScaffoldMetrics({
    required this.topInset,
    required super.child,
  });

  static _MicaGlassScaffoldMetrics? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_MicaGlassScaffoldMetrics>();

  @override
  bool updateShouldNotify(_MicaGlassScaffoldMetrics oldWidget) =>
      oldWidget.topInset != topInset;
}

/// Native Apple iOS 27 screen scaffold powered by [GlassScaffold].
///
/// Handles z-ordering, shared hoisted backdrop reads, soft scroll-edge fade
/// (`GlassScrollEdgeStyle.soft`), edge-to-edge gesture bar immersion, and a
/// transparent [Material] host so Material list tiles and inputs work cleanly.
class MicaGlassScaffold extends StatelessWidget {
  final PreferredSizeWidget? appBar;
  final Widget body;
  final Widget? bottomBar;
  final List<Widget>? bodyOverlays;
  final Color? backgroundColor;
  final bool? resizeToAvoidBottomInset;
  final bool topEdgeFade;
  final double topEdgeFadeExtent;

  const MicaGlassScaffold({
    super.key,
    this.appBar,
    required this.body,
    this.bottomBar,
    this.bodyOverlays,
    this.backgroundColor,
    this.resizeToAvoidBottomInset,
    this.topEdgeFade = true,
    this.topEdgeFadeExtent = 20.0,
  });

  @override
  Widget build(BuildContext context) {
    final bg = backgroundColor ?? liquidGlassHeaderColor(context);
    final barHeight = appBar?.preferredSize.height ?? 0.0;
    final statusTop = MediaQuery.paddingOf(context).top;
    final topInset = statusTop + barHeight;

    return GlassScaffold(
      backgroundColor: bg,
      appBar: appBar,
      bottomBar: bottomBar,
      bodyOverlays: bodyOverlays,
      appBarHeight: barHeight > 0 ? barHeight : _kMicaGlassToolbarHeight,
      extendBody: true,
      edgeToEdge: true,
      statusBarStyle: GlassStatusBarStyle.none,
      edgeFade: topEdgeFade,
      topEdgeFade: topEdgeFade ? null : false,
      bottomEdgeFade: false,
      edgeStyle: GlassScrollEdgeStyle.soft,
      topEdgeFadeExtent: topEdgeFadeExtent,
      resizeToAvoidBottomInset: resizeToAvoidBottomInset,
      body: _MicaGlassScaffoldMetrics(
        topInset: topInset,
        child: Material(type: MaterialType.transparency, child: body),
      ),
    );
  }
}

/// Apple iOS 27 floating refractive glass container using [GlassContainer] on
/// shader-capable backends (Impeller) and a clean surface on Skia/tests.
class MicaGlassSurface extends StatelessWidget {
  final Widget child;
  final Color? color;
  final double borderRadius;
  final EdgeInsetsGeometry? padding;
  final double blur;
  final bool useOwnLayer;
  final GlassQuality? quality;
  final bool isOval;
  final bool flushBottom;

  const MicaGlassSurface({
    super.key,
    required this.child,
    this.color,
    this.borderRadius = 28,
    this.padding,
    this.blur = 2.0,
    this.useOwnLayer = true,
    this.quality,
    this.isOval = false,
    this.flushBottom = false,
  });

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final dark = brightness == Brightness.dark;
    final effectiveColor = color ?? liquidGlassSurfaceColor(context);
    final effectiveQuality = quality ?? maybeGlassQuality(context, listen: true);
    if (canUseShaderGlass) {
      return GlassContainer(
        key: ValueKey('mica-glass-surface-$effectiveQuality'),
        useOwnLayer: useOwnLayer,
        quality: effectiveQuality,
        settings: color != null
            ? micaGlassSettings(
                effectiveColor,
                blur: blur,
                brightness: brightness,
              )
            : null,
        shape: isOval
            ? const LiquidOval()
            : flushBottom
            ? LiquidVerticalRoundedSuperellipse(
                topRadius: borderRadius,
                bottomRadius: 0,
              )
            : LiquidRoundedSuperellipse(borderRadius: borderRadius),
        padding: padding,
        child: child,
      );
    }
    final borderColor = dark
        ? Colors.white.withValues(alpha: 0.16)
        : Colors.white.withValues(alpha: 0.85);
    final radius = flushBottom
        ? BorderRadius.vertical(top: Radius.circular(borderRadius))
        : BorderRadius.circular(isOval ? 999 : borderRadius);
    final content = padding == null
        ? child
        : Padding(padding: padding!, child: child);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: effectiveColor,
        borderRadius: radius,
        border: flushBottom
            ? Border(top: BorderSide(color: borderColor, width: 0.8))
            : Border.all(color: borderColor, width: 0.8),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: dark ? 0.24 : 0.08),
            blurRadius: 12,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: content,
    );
  }
}

/// Single-pass iOS 27 [LiquidGlassSettings] for interactive glass buttons.
///
/// Uses Pass 2 paraxial refraction + specular rim directly (`blur: 0`,
/// `frost: 0`, `shadowElevation: 0`) paired with an explicit [backerColor] and
/// brightness-matched [platformViewFallbackColor] (`uBackgroundFallback`) so
/// scrolling light-mode buttons on Android Impeller Vulkan never desync across
/// dual BackdropFilter passes or fall back to transparent black `(0,0,0,0)`.
LiquidGlassSettings _micaGlassButtonSettings(
  BuildContext context, {
  Color? backerColor,
  Color? glassColor,
}) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  final o = maybeGlassOpacity(context, listen: true).clamp(0.0, 1.0);
  final t = o;
  return LiquidGlassSettings(
    glassColor:
        glassColor ??
        (dark ? const Color(0xFF1C1C1E) : const Color(0xFFF8F8F8)).withValues(
          alpha: o,
        ),
    backerColor: backerColor,
    platformViewFallbackColor: dark
        ? const Color(0xFF1C1C1E)
        : const Color(0xFFF2F2F7),
    blur: 0.0,
    blurWeight: 1.0,
    frost: 0.0,
    frostOpacity: 0.0,
    frostClamp: 0.0,
    frostWeight: 1.0,
    thickness: 38.0 - t * 6.0,
    refractiveIndex: 1.28 - t * 0.04,
    lensModel: GlassLensModel.paraxial,
    saturation: dark ? (1.12 + t * 0.30) : (1.12 + t * 0.78),
    lightAngle: dark ? -math.pi / 2 : math.pi / 2,
    lightIntensity: 0.0,
    ambientStrength: 0.0,
    fresnelStrength: 0.0,
    chromaticAberration: 0.0,
    edgeAbsorption: dark ? 0.032 : (0.025 + t * 0.01),
    rimShade: dark ? 1.0 : 0.96,
    rimShadeEnds: dark ? 0.0 : 0.25,
    rimLight: dark ? 1.15 : 1.02,
    bodyShade: dark ? t * 0.28 : 0.0,
    shadowElevation: 0,
    sizeAdaptive: false,
  );
}

Color? _neutralGlassButtonBacker(bool dark, double opacity) {
  final o = opacity.clamp(0.0, 1.0);
  if (o <= 0.01) return null;
  return (dark ? const Color(0xFF2C2C2E) : Colors.white).withValues(alpha: o);
}

Color? _neutralGlassButtonTint(bool dark, double opacity) {
  final o = opacity.clamp(0.0, 1.0);
  if (o <= 0.01) return null;
  return (dark ? const Color(0xFF2C2C2E) : Colors.white).withValues(
    alpha: (o * (dark ? 0.24 : 0.30)).clamp(0.0, 0.30),
  );
}

Color _tintedGlassButtonColor(
  Color base,
  double opacity, {
  required bool prominent,
}) {
  if (base.a < 1.0) return base;
  final o = opacity.clamp(0.0, 1.0);
  final alpha = prominent
      ? (0.34 + o * 0.66).clamp(0.34, 1.0)
      : (0.38 + o * 0.62).clamp(0.38, 1.0);
  return base.withValues(alpha: alpha);
}

/// Apple iOS 27 circular floating glass button with spring press scale and
/// touch-responsive refraction/glow (uses native [GlassIconButton] on Impeller).
class MicaGlassCircleButton extends StatelessWidget {
  final Widget icon;
  final VoidCallback? onPressed;
  final Color? color;
  final Color? iconColor;
  final String? tooltip;
  final double size;
  final bool useOwnLayer;
  final bool prominent;

  const MicaGlassCircleButton({
    super.key,
    required this.icon,
    required this.onPressed,
    this.color,
    this.iconColor,
    this.tooltip,
    this.size = 52,
    this.useOwnLayer = true,
    this.prominent = false,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final brightness = scheme.brightness;
    final dark = brightness == Brightness.dark;
    final opacity = maybeGlassOpacity(context, listen: true);
    final fg = iconColor ?? (prominent ? scheme.onPrimary : scheme.onSurface);
    final effectiveQuality = maybeGlassQuality(context, listen: true);
    if (canUseShaderGlass) {
      final neutralBacker = _neutralGlassButtonBacker(dark, opacity);
      final neutralTint = _neutralGlassButtonTint(dark, opacity);
      final scaledCustomColor = color == null
          ? null
          : _tintedGlassButtonColor(color!, opacity, prominent: prominent);
      final prominentTint = _tintedGlassButtonColor(
        color ?? scheme.primary,
        opacity,
        prominent: true,
      );
      final btn = GlassIconButton(
        key: ValueKey('mica-glass-circle-$effectiveQuality-$prominent'),
        icon: icon,
        onPressed: onPressed,
        size: size,
        iconSize: size >= 48 ? 22 : 20,
        iconColor: fg,
        shape: GlassIconButtonShape.circle,
        useOwnLayer: useOwnLayer,
        quality: effectiveQuality,
        style: prominent ? GlassButtonStyle.prominent : GlassButtonStyle.filled,
        tintColor: prominent
            ? prominentTint
            : (scaledCustomColor == null ? neutralTint : null),
        settings: !prominent && scaledCustomColor != null
            ? _micaGlassButtonSettings(
                context,
                backerColor: scaledCustomColor,
                glassColor: scaledCustomColor,
              )
            : _micaGlassButtonSettings(
                context,
                backerColor: prominent ? null : neutralBacker,
              ),
        semanticLabel: tooltip,
      );
      return tooltip == null ? btn : Tooltip(message: tooltip!, child: btn);
    }
    final effectiveColor = color != null
        ? _tintedGlassButtonColor(color!, opacity, prominent: prominent)
        : (prominent
              ? _tintedGlassButtonColor(
                  scheme.primary,
                  opacity,
                  prominent: true,
                )
              : liquidGlassSurfaceColor(context));
    return SizedBox(
      width: size,
      height: size,
      child: MicaGlassSurface(
        isOval: true,
        useOwnLayer: useOwnLayer,
        color: effectiveColor,
        blur: 2.0,
        child: IconButton(
          tooltip: tooltip,
          onPressed: onPressed,
          color: fg,
          icon: icon,
        ),
      ),
    );
  }
}

/// 42pt iOS 27 floating glass navigation bar icon button (with optional badge).
class MicaGlassNavButton extends StatelessWidget {
  final Widget icon;
  final VoidCallback? onPressed;
  final String? tooltip;
  final bool showBadge;
  final double size;

  const MicaGlassNavButton({
    super.key,
    required this.icon,
    required this.onPressed,
    this.tooltip,
    this.showBadge = false,
    this.size = 42,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    final opacity = maybeGlassOpacity(context, listen: true);
    final effectiveQuality = maybeGlassQuality(context, listen: true);
    final renderedIcon = showBadge
        ? Badge(isLabelVisible: true, child: icon)
        : icon;
    if (canUseShaderGlass) {
      final neutralBacker = _neutralGlassButtonBacker(dark, opacity);
      final neutralTint = _neutralGlassButtonTint(dark, opacity);
      final btn = GlassIconButton(
        key: ValueKey('mica-glass-nav-$effectiveQuality'),
        icon: renderedIcon,
        onPressed: onPressed,
        size: size,
        iconSize: 20,
        iconColor: scheme.onSurface,
        shape: GlassIconButtonShape.circle,
        useOwnLayer: true,
        quality: effectiveQuality,
        tintColor: neutralTint,
        settings: _micaGlassButtonSettings(
          context,
          backerColor: neutralBacker,
        ),
        semanticLabel: tooltip,
      );
      return tooltip == null ? btn : Tooltip(message: tooltip!, child: btn);
    }
    return MicaGlassCircleButton(
      icon: renderedIcon,
      onPressed: onPressed,
      tooltip: tooltip,
      size: size,
      useOwnLayer: true,
    );
  }
}

/// Apple iOS 27 floating capsule glass pill.
class MicaGlassPill extends StatelessWidget {
  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry padding;
  final double minHeight;

  const MicaGlassPill({
    super.key,
    required this.child,
    this.onTap,
    this.padding = const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
    this.minHeight = 42,
  });

  @override
  Widget build(BuildContext context) {
    final effectiveQuality = maybeGlassQuality(context, listen: true);
    if (canUseShaderGlass && onTap != null) {
      return GlassButton.custom(
        key: ValueKey('mica-glass-pill-$effectiveQuality'),
        onTap: onTap!,
        height: minHeight,
        useOwnLayer: true,
        quality: effectiveQuality,
        shape: const LiquidRoundedSuperellipse(borderRadius: 999),
        stretch: 0.15,
        child: Padding(padding: padding, child: child),
      );
    }
    final inner = ConstrainedBox(
      constraints: BoxConstraints(minHeight: minHeight),
      child: MicaGlassSurface(
        borderRadius: 999,
        useOwnLayer: true,
        padding: padding,
        child: Center(widthFactor: 1, child: child),
      ),
    );
    if (onTap == null) return inner;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: inner,
    );
  }
}

/// Adaptive switch row: renders [MiuixSwitch] in Miuix, [GlassSwitch] in Liquid
/// Glass, and standard [SwitchListTile] in default MD3 mode.
class MicaGlassSwitchTile extends StatelessWidget {
  final Widget title;
  final Widget? subtitle;
  final Widget? secondary;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final EdgeInsetsGeometry? contentPadding;

  const MicaGlassSwitchTile({
    super.key,
    required this.title,
    this.subtitle,
    this.secondary,
    required this.value,
    required this.onChanged,
    this.contentPadding,
  });

  @override
  Widget build(BuildContext context) {
    if (maybeIsMiuixTheme(context, listen: true)) {
      final titleText = title is Text ? (title as Text).data : null;
      final subtitleText = subtitle == null
          ? null
          : subtitle is Text
          ? (subtitle as Text).data
          : null;
      if (titleText != null && (subtitle == null || subtitleText != null)) {
        return MiuixSwitchPreference(
          title: titleText,
          summary: subtitleText,
          startAction: wrapMiuixStartAction(secondary),
          value: value,
          enabled: onChanged != null,
          onChanged: onChanged ?? (_) {},
        );
      }
      return ListTile(
        contentPadding: contentPadding,
        leading: secondary,
        title: title,
        subtitle: subtitle,
        onTap: onChanged == null ? null : () => onChanged!(!value),
        trailing: MiuixSwitch(
          value: value,
          onChanged: onChanged,
          enabled: onChanged != null,
        ),
      );
    }
    if (!maybeIsGlassTheme(context, listen: true)) {
      return SwitchListTile(
        contentPadding: contentPadding,
        secondary: secondary,
        title: title,
        subtitle: subtitle,
        value: value,
        onChanged: onChanged,
      );
    }
    final scheme = Theme.of(context).colorScheme;
    final effectiveQuality = maybeGlassQuality(context, listen: true);
    return ListTile(
      contentPadding: contentPadding,
      leading: secondary,
      title: title,
      subtitle: subtitle,
      onTap: onChanged == null ? null : () => onChanged!(!value),
      trailing: GlassSwitch(
        value: value,
        onChanged: onChanged,
        activeColor: scheme.primary,
        quality: effectiveQuality,
        useOwnLayer: true,
      ),
    );
  }
}

/// Apple iOS 27 jelly-physics [GlassSegmentedControl] wrapper for typed enums.
class MicaGlassSegmentedControl<T> extends StatelessWidget {
  final List<({T value, String label})> items;
  final T selected;
  final ValueChanged<T> onChanged;

  const MicaGlassSegmentedControl({
    super.key,
    required this.items,
    required this.selected,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    final selectedIndex = items
        .indexWhere((e) => e.value == selected)
        .clamp(0, items.length - 1);
    return GlassSegmentedControl(
      useOwnLayer: true,
      quality: maybeGlassQuality(context, listen: true),
      segments: [
        for (final item in items) GlassSegment(label: item.label),
      ],
      selectedIndex: selectedIndex,
      onSegmentSelected: (idx) => onChanged(items[idx].value),
      height: 38,
      backgroundColor: (dark ? Colors.white : Colors.black).withValues(
        alpha: dark ? 0.10 : 0.06,
      ),
      selectedTextStyle: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w600,
        color: scheme.onSurface,
      ),
      unselectedTextStyle: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w500,
        color: scheme.onSurfaceVariant,
      ),
    );
  }
}

/// Apple iOS 27 floating capsule/squircle [GlassButton] for primary, neutral,
/// or destructive actions (falls back cleanly to [MicaGlassSurface] on Skia).
class MicaGlassButton extends StatelessWidget {
  final Widget? icon;
  final String label;
  final VoidCallback? onPressed;
  final bool prominent;
  final bool destructive;
  final double height;
  final double borderRadius;
  final EdgeInsetsGeometry padding;
  final bool expand;

  const MicaGlassButton({
    super.key,
    this.icon,
    required this.label,
    required this.onPressed,
    this.prominent = false,
    this.destructive = false,
    this.height = 44,
    this.borderRadius = 999,
    this.padding = const EdgeInsets.symmetric(horizontal: 16),
    this.expand = false,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final enabled = onPressed != null;
    final effectiveQuality = maybeGlassQuality(context, listen: true);
    final fg = destructive
        ? scheme.error
        : prominent
        ? scheme.onPrimary
        : scheme.onSurface;
    final content = Padding(
      padding: padding,
      child: Row(
        mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (icon != null) ...[
            IconTheme.merge(
              data: IconThemeData(size: 18, color: fg),
              child: icon!,
            ),
            const SizedBox(width: 6),
          ],
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: fg,
              ),
            ),
          ),
        ],
      ),
    );
    if (canUseShaderGlass) {
      final dark = scheme.brightness == Brightness.dark;
      final opacity = maybeGlassOpacity(context, listen: true);
      final backer = prominent
          ? null
          : destructive
          ? (dark ? const Color(0xFF3A1C1C) : const Color(0xFFFFE5E3))
                .withValues(alpha: dark ? 0.62 : 0.82)
          : (dark ? const Color(0xFF2C2C2E) : Colors.white).withValues(
              alpha: ((dark ? 0.46 : 0.76) + opacity * (dark ? 0.54 : 0.24))
                  .clamp(0.46, 1.0),
            );
      final tint = prominent
          ? (destructive ? scheme.error : scheme.primary)
          : destructive
          ? scheme.error.withValues(alpha: dark ? 0.16 : 0.10)
          : (dark ? const Color(0xFF2C2C2E) : Colors.white).withValues(
              alpha: (0.12 + opacity * 0.24).clamp(0.12, 0.36),
            );
      final btn = GlassButton.custom(
        key: ValueKey('mica-glass-btn-$effectiveQuality-$prominent-$destructive'),
        onTap: onPressed ?? () {},
        enabled: enabled,
        height: height,
        width: expand ? double.infinity : null,
        useOwnLayer: true,
        quality: effectiveQuality,
        style: prominent ? GlassButtonStyle.prominent : GlassButtonStyle.filled,
        tintColor: tint,
        settings: _micaGlassButtonSettings(context, backerColor: backer),
        shape: LiquidRoundedSuperellipse(borderRadius: borderRadius),
        stretch: 0.12,
        child: Center(widthFactor: expand ? null : 1, child: content),
      );
      return expand ? SizedBox(width: double.infinity, child: btn) : btn;
    }
    final fallbackColor = prominent
        ? (destructive ? scheme.error : scheme.primary)
        : liquidGlassSurfaceColor(context);
    final box = SizedBox(
      height: height,
      width: expand ? double.infinity : null,
      child: MicaGlassSurface(
        borderRadius: borderRadius,
        useOwnLayer: true,
        color: fallbackColor,
        child: InkWell(
          onTap: onPressed,
          borderRadius: BorderRadius.circular(borderRadius),
          child: Center(widthFactor: expand ? null : 1, child: content),
        ),
      ),
    );
    return enabled ? box : Opacity(opacity: 0.45, child: box);
  }
}

/// Apple iOS 27 vertical quick-action Liquid Glass tile (icon stacked above a
/// short caption, matching iOS Messages contact details action tiles).
class MicaGlassQuickTile extends StatelessWidget {
  final Widget icon;
  final String label;
  final VoidCallback? onPressed;
  final bool active;

  const MicaGlassQuickTile({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.active = false,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final effectiveQuality = maybeGlassQuality(context, listen: true);
    final fg = active ? scheme.onPrimary : scheme.primary;
    final labelColor = active ? scheme.onPrimary : scheme.onSurface;
    final child = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          IconTheme.merge(
            data: IconThemeData(size: 21, color: fg),
            child: icon,
          ),
          const SizedBox(height: 5),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: labelColor,
            ),
          ),
        ],
      ),
    );
    if (canUseShaderGlass) {
      final dark = scheme.brightness == Brightness.dark;
      final opacity = maybeGlassOpacity(context, listen: true);
      final tileBacker = active
          ? null
          : (dark ? const Color(0xFF2C2C2E) : Colors.white).withValues(
              alpha: ((dark ? 0.48 : 0.78) + opacity * (dark ? 0.52 : 0.22))
                  .clamp(0.48, 1.0),
            );
      final tileTint = active
          ? scheme.primary
          : (dark ? const Color(0xFF2C2C2E) : Colors.white).withValues(
              alpha: (0.12 + opacity * 0.24).clamp(0.12, 0.36),
            );
      return GlassButton.custom(
        key: ValueKey('mica-glass-quick-$effectiveQuality-$active'),
        onTap: onPressed ?? () {},
        enabled: onPressed != null,
        height: 68,
        width: double.infinity,
        useOwnLayer: true,
        quality: effectiveQuality,
        style: active ? GlassButtonStyle.prominent : GlassButtonStyle.filled,
        tintColor: tileTint,
        settings: _micaGlassButtonSettings(context, backerColor: tileBacker),
        shape: const LiquidRoundedSuperellipse(borderRadius: 20),
        stretch: 0.14,
        child: Center(child: child),
      );
    }
    return SizedBox(
      height: 68,
      width: double.infinity,
      child: MicaGlassSurface(
        borderRadius: 20,
        useOwnLayer: true,
        color: active ? scheme.primary : liquidGlassSurfaceColor(context),
        child: InkWell(
          onTap: onPressed,
          borderRadius: BorderRadius.circular(20),
          child: Center(child: child),
        ),
      ),
    );
  }
}

/// Apple iOS 27 inset-grouped section wrapper with secondary section title and
/// continuous 26pt card + inset hairline dividers.
class MicaGlassSectionCard extends StatelessWidget {
  final String? title;
  final Widget? trailing;
  final List<Widget> children;
  final EdgeInsetsGeometry? padding;
  final bool insertDividers;
  final double dividerIndent;

  const MicaGlassSectionCard({
    super.key,
    this.title,
    this.trailing,
    required this.children,
    this.padding,
    this.insertDividers = true,
    this.dividerIndent = 16,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final items = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      if (i > 0 && insertDividers) {
        items.add(Divider(height: 1, indent: dividerIndent));
      }
      items.add(children[i]);
    }
    final cardContent = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: items,
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (title != null || trailing != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 8, 6),
            child: Row(
              children: [
                if (title != null)
                  Expanded(
                    child: Text(
                      title!,
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: scheme.onSurfaceVariant,
                        fontWeight: FontWeight.w500,
                        letterSpacing: 0.2,
                      ),
                    ),
                  ),
                ?trailing,
              ],
            ),
          ),
        Card(
          child: padding == null
              ? cardContent
              : Padding(padding: padding!, child: cardContent),
        ),
      ],
    );
  }
}

/// Floating Apple iOS 27 [GlassAppBar] using [GlassAppBarSurfaceStyle.automatic]
/// so it stays completely transparent at rest and smoothly reveals the native
/// iOS 27 scroll-under Gaussian blur + 1px hairline border when content scrolls
/// beneath the bar inside [MicaGlassScaffold]. Set [alwaysShowSurface] to true
/// to keep the top blur/scrim permanently visible (for example on chat threads
/// where an embedded composer text field also emits vertical scroll metrics).
PreferredSizeWidget buildMicaGlassAppBar({
  Key? key,
  Widget? leading,
  Widget? title,
  List<Widget>? actions,
  bool centerTitle = true,
  double toolbarHeight = _kMicaGlassToolbarHeight,
  bool alwaysShowSurface = false,
}) {
  return GlassAppBar(
    key: key,
    leading: leading,
    title: title,
    actions: actions,
    centerTitle: centerTitle,
    toolbarHeight: toolbarHeight,
    padding: const EdgeInsets.symmetric(horizontal: 12),
    surfaceStyle: GlassAppBarSurfaceStyle.automatic,
    automaticSurfaceVisibility: !alwaysShowSurface,
  );
}

/// Top padding clearance for scrollable content inside [MicaGlassScaffold].
/// Reads exact `statusBar + appBarHeight` from [_MicaGlassScaffoldMetrics] when
/// hosted in [MicaGlassScaffold], falling back cleanly to `MediaQuery.padding`.
double micaGlassTopClearance(BuildContext context, {double extra = 6}) {
  final metrics = _MicaGlassScaffoldMetrics.maybeOf(context);
  if (metrics != null) return metrics.topInset + extra;
  return MediaQuery.paddingOf(context).top + extra;
}
