import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:provider/provider.dart';

import '../theme_controller.dart';

bool isMiuixTheme(BuildContext context) =>
    context.watch<ThemeController>().useMiuix;

/// Safe Miuix-theme check for overlays/dialogs that may render in widget tests
/// without a [ThemeController] ancestor.
bool maybeIsMiuixTheme(BuildContext context, {bool listen = false}) {
  try {
    return Provider.of<ThemeController>(context, listen: listen).useMiuix;
  } catch (_) {
    return false;
  }
}

/// Resolves authentic HyperOS [MiuixColors] following `flutter_miuix` rules:
/// - Default micaGO brand uses native HyperOS light/dark schemes (`#3482FF` /
///   `#F7F7F7` / `#000000`).
/// - Ink Wash uses `MiuixThemePaletteStyle.monochrome`.
/// - User-selected seed or Android dynamic color uses Monet `tonalSpot` mapping.
MiuixColors resolveMiuixColors({
  required Brightness brightness,
  required Color seedColor,
  required bool isBrandDefault,
  required bool useBlackWhite,
}) {
  final dark = brightness == Brightness.dark;
  if (isBrandDefault) {
    return dark ? darkColorScheme() : lightColorScheme();
  }
  if (useBlackWhite) {
    return miuixColorsFromSeed(
      seed: seedColor,
      paletteStyle: MiuixThemePaletteStyle.monochrome,
      dark: dark,
    );
  }
  return miuixColorsFromSeed(
    seed: seedColor,
    paletteStyle: MiuixThemePaletteStyle.tonalSpot,
    dark: dark,
  );
}

/// Wraps a leading icon or avatar for [MiuixBasicComponent],
/// [MiuixArrowPreference], and [MiuixSwitchPreference] in a uniform fixed-width
/// slot so every icon and text column aligns consistently across Settings and
/// Details pages.
Widget? wrapMiuixStartAction(
  Widget? leading, {
  double width = 28,
  double spacing = 14,
}) {
  if (leading == null) return null;
  return Padding(
    padding: EdgeInsetsDirectional.only(end: spacing),
    child: SizedBox(
      width: width,
      child: Center(
        child: IconTheme.merge(
          data: const IconThemeData(size: 22),
          child: leading,
        ),
      ),
    ),
  );
}

/// HyperOS non-arrow row built on [MiuixBasicComponent] that preserves active
/// title/summary contrast even when read-only (`onClick == null`) and aligns
/// its leading icon via [wrapMiuixStartAction].
class MicaMiuixInfoRow extends StatelessWidget {
  final Widget? leading;
  final String title;
  final String? summary;
  final List<Widget>? endActions;
  final VoidCallback? onClick;

  const MicaMiuixInfoRow({
    super.key,
    this.leading,
    required this.title,
    this.summary,
    this.endActions,
    this.onClick,
  });

  @override
  Widget build(BuildContext context) {
    final c = MiuixTheme.of(context).colors;
    return MiuixBasicComponent(
      title: title,
      summary: summary,
      titleColor: MiuixBasicComponentColors(
        color: c.onBackground,
        disabledColor: c.onBackground,
      ),
      summaryColor: MiuixBasicComponentColors(
        color: c.onSurfaceVariantSummary,
        disabledColor: c.onSurfaceVariantSummary,
      ),
      startAction: wrapMiuixStartAction(leading),
      endActions: endActions,
      onClick: onClick,
    );
  }
}

/// HyperOS small top app bar implementing [PreferredSizeWidget] so it plugs
/// directly into standard [Scaffold.appBar] when Miuix theme is active.
class MicaMiuixSmallAppBar extends StatelessWidget
    implements PreferredSizeWidget {
  final String title;
  final String subtitle;
  final Widget? navigationIcon;
  final List<Widget>? actions;
  final Color? color;
  final Widget? bottomContent;
  final double bottomHeight;

  const MicaMiuixSmallAppBar({
    super.key,
    required this.title,
    this.subtitle = '',
    this.navigationIcon,
    this.actions,
    this.color,
    this.bottomContent,
    this.bottomHeight = 0,
  });

  @override
  Size get preferredSize => Size.fromHeight(
    MiuixTopAppBarDefaults.smallTopAppBarCenterHeight +
        (subtitle.isNotEmpty ? 20 : 0) +
        bottomHeight,
  );

  @override
  Widget build(BuildContext context) {
    return MiuixSmallTopAppBar(
      title: title,
      subtitle: subtitle,
      color: color,
      navigationIcon: navigationIcon,
      actions: actions,
      bottomContent: bottomContent,
    );
  }
}

/// HyperOS chat conversation top bar that tightly stacks the contact name and
/// compact activity subtitle inside the standard 56dp bar height (avoiding
/// [MiuixSmallTopAppBar]'s extra unpadded subtitle band touching the divider).
class MicaMiuixChatAppBar extends StatelessWidget
    implements PreferredSizeWidget {
  final String title;
  final String subtitle;
  final Widget? avatar;
  final Widget? titleTrailing;
  final Widget? navigationIcon;
  final List<Widget>? actions;
  final VoidCallback? onTitleTap;
  final Color? color;

  const MicaMiuixChatAppBar({
    super.key,
    required this.title,
    this.subtitle = '',
    this.avatar,
    this.titleTrailing,
    this.navigationIcon,
    this.actions,
    this.onTitleTap,
    this.color,
  });

  @override
  Size get preferredSize => const Size.fromHeight(
    MiuixTopAppBarDefaults.smallTopAppBarCenterHeight + 0.5,
  );

  @override
  Widget build(BuildContext context) {
    final colors = MiuixTheme.of(context).colors;
    final titleColumn = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  height: 1.2,
                  color: colors.onSurface,
                ),
              ),
            ),
            if (titleTrailing != null) ...[
              const SizedBox(width: 4),
              titleTrailing!,
            ],
          ],
        ),
        if (subtitle.isNotEmpty) ...[
          const SizedBox(height: 1.5),
          Text(
            subtitle,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w400,
              height: 1.15,
              color: colors.onSurfaceVariantSummary,
            ),
          ),
        ],
      ],
    );

    final titleBlock = Row(
      children: [
        if (avatar != null) ...[avatar!, const SizedBox(width: 9)],
        Expanded(child: titleColumn),
      ],
    );

    return DecoratedBox(
      decoration: BoxDecoration(
        color: color ?? colors.surface,
        border: Border(
          bottom: BorderSide(color: colors.dividerLine, width: 0.5),
        ),
      ),
      child: SafeArea(
        top: true,
        bottom: false,
        child: SizedBox(
          height: MiuixTopAppBarDefaults.smallTopAppBarCenterHeight,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                if (navigationIcon != null) ...[
                  navigationIcon!,
                  const SizedBox(width: 2),
                ] else
                  const SizedBox(width: 10),
                Expanded(
                  child: onTitleTap == null
                      ? titleBlock
                      : GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: onTitleTap,
                          child: Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: titleBlock,
                          ),
                        ),
                ),
                if (actions != null && actions!.isNotEmpty) ...[
                  const SizedBox(width: 4),
                  Row(mainAxisSize: MainAxisSize.min, children: actions!),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// HyperOS icon button wrapping [MiuixIconButton] with Folme press physics,
/// optional badge dot, and tooltip.
class MicaMiuixIconButton extends StatelessWidget {
  final Widget icon;
  final VoidCallback? onPressed;
  final String? tooltip;
  final bool showBadge;
  final Color? backgroundColor;
  final Color? iconColor;
  final double size;

  const MicaMiuixIconButton({
    super.key,
    required this.icon,
    required this.onPressed,
    this.tooltip,
    this.showBadge = false,
    this.backgroundColor,
    this.iconColor,
    this.size = MiuixIconButtonDefaults.minWidth,
  });

  @override
  Widget build(BuildContext context) {
    final colors = MiuixTheme.of(context).colors;
    final themedIcon = IconTheme.merge(
      data: IconThemeData(
        color: iconColor ?? colors.onSurface,
        size: 22,
      ),
      child: showBadge ? Badge(isLabelVisible: true, child: icon) : icon,
    );
    final btn = MiuixIconButton(
      onPressed: onPressed,
      backgroundColor: backgroundColor,
      minWidth: size,
      minHeight: size,
      child: themedIcon,
    );
    return tooltip == null ? btn : Tooltip(message: tooltip!, child: btn);
  }
}

/// HyperOS squircle segmented tab control backed by [MiuixTabRowWithContour].
class MicaMiuixSegmentedControl<T> extends StatelessWidget {
  final List<({T value, String label})> items;
  final T selected;
  final ValueChanged<T> onChanged;

  const MicaMiuixSegmentedControl({
    super.key,
    required this.items,
    required this.selected,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final selectedIndex = items
        .indexWhere((e) => e.value == selected)
        .clamp(0, items.length - 1);
    return MiuixTabRowWithContour(
      tabs: [for (final item in items) item.label],
      selectedTabIndex: selectedIndex,
      onTabSelected: (idx) => onChanged(items[idx].value),
    );
  }
}

/// HyperOS capsule search field built on [MiuixInputField] (`StadiumBorder`).
class MicaMiuixSearchField extends StatefulWidget {
  final TextEditingController controller;
  final String hint;
  final ValueChanged<String> onChanged;

  const MicaMiuixSearchField({
    super.key,
    required this.controller,
    required this.hint,
    required this.onChanged,
  });

  @override
  State<MicaMiuixSearchField> createState() => _MicaMiuixSearchFieldState();
}

class _MicaMiuixSearchFieldState extends State<MicaMiuixSearchField> {
  final FocusNode _focusNode = FocusNode();
  bool _expanded = false;

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(_onFocusChanged);
    widget.controller.addListener(_onControllerChanged);
  }

  @override
  void didUpdateWidget(MicaMiuixSearchField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onControllerChanged);
      widget.controller.addListener(_onControllerChanged);
    }
  }

  @override
  void dispose() {
    _focusNode.removeListener(_onFocusChanged);
    widget.controller.removeListener(_onControllerChanged);
    _focusNode.dispose();
    super.dispose();
  }

  void _onFocusChanged() {
    if (!mounted) return;
    if (_expanded != _focusNode.hasFocus) {
      setState(() => _expanded = _focusNode.hasFocus);
    }
  }

  void _onControllerChanged() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final colors = MiuixTheme.of(context).colors;
    final query = widget.controller.text;
    return MiuixInputField(
      query: query,
      label: widget.hint,
      expanded: _expanded,
      focusNode: _focusNode,
      onExpandedChange: (next) {
        setState(() => _expanded = next);
        if (!next) _focusNode.unfocus();
      },
      onQueryChange: (value) {
        if (widget.controller.text != value) {
          widget.controller.value = TextEditingValue(
            text: value,
            selection: TextSelection.collapsed(offset: value.length),
          );
        }
        widget.onChanged(value);
      },
      onSearch: widget.onChanged,
      leadingIcon: Padding(
        padding: const EdgeInsets.only(
          left: MiuixSearchBarDefaults.leadingIconStartPadding,
          right: MiuixSearchBarDefaults.leadingIconEndPadding,
        ),
        child: Icon(
          Icons.search_rounded,
          size: 20,
          color: colors.onSurfaceContainerVariant,
        ),
      ),
      trailingIcon: query.isEmpty
          ? null
          : Padding(
              padding: const EdgeInsets.only(
                left: MiuixSearchBarDefaults.trailingIconStartPadding,
                right: 6,
              ),
              child: MiuixIconButton(
                minWidth: 32,
                minHeight: 32,
                onPressed: () {
                  widget.controller.clear();
                  widget.onChanged('');
                },
                child: Icon(
                  Icons.close_rounded,
                  size: 18,
                  color: colors.onSurfaceContainerVariant,
                ),
              ),
            ),
    );
  }
}

/// Material-hosted [MiuixScaffold] so Material descendants (InkWell, Text,
/// ListTile) never hit missing-Material fallback underlines.
class MicaMiuixScaffold extends StatelessWidget {
  final Widget? topBar;
  final Widget? bottomBar;
  final Widget Function(EdgeInsets contentPadding) content;
  final Color? containerColor;

  const MicaMiuixScaffold({
    super.key,
    this.topBar,
    this.bottomBar,
    required this.content,
    this.containerColor,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      type: MaterialType.transparency,
      child: MiuixScaffold(
        containerColor: containerColor,
        topBar: topBar,
        bottomBar: bottomBar,
        content: content,
      ),
    );
  }
}

/// HyperOS squircle action button built on [MiuixButton].
class MicaMiuixButton extends StatelessWidget {
  final Widget? icon;
  final String label;
  final VoidCallback? onPressed;
  final bool primary;
  final bool destructive;
  final double minHeight;
  final bool expand;
  final EdgeInsetsGeometry? insideMargin;

  const MicaMiuixButton({
    super.key,
    this.icon,
    required this.label,
    required this.onPressed,
    this.primary = false,
    this.destructive = false,
    this.minHeight = 46,
    this.expand = false,
    this.insideMargin,
  });

  @override
  Widget build(BuildContext context) {
    final c = MiuixTheme.of(context).colors;
    final MiuixButtonColors colors;
    if (destructive) {
      colors = MiuixButtonColors(
        color: primary ? c.error : c.secondaryVariant,
        disabledColor: c.disabledSecondaryVariant,
        contentColor: primary ? c.onError : c.error,
        disabledContentColor: c.disabledOnSecondaryVariant,
      );
    } else if (primary) {
      colors = MiuixButtonDefaults.buttonColorsPrimary(context);
    } else {
      colors = MiuixButtonDefaults.buttonColors(context);
    }
    final btn = MiuixButton(
      onPressed: onPressed,
      enabled: onPressed != null,
      colors: colors,
      minHeight: minHeight,
      insideMargin:
          insideMargin ??
          const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
      child: Row(
        mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (icon != null) ...[
            IconTheme.merge(
              data: IconThemeData(
                size: 18,
                color: onPressed != null
                    ? colors.contentColor
                    : colors.disabledContentColor,
              ),
              child: icon!,
            ),
            const SizedBox(width: 6),
          ],
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
    );
    return expand ? SizedBox(width: double.infinity, child: btn) : btn;
  }
}

/// HyperOS vertical squircle quick-action tile (icon stacked over label) built
/// on [MiuixCard] with native sink press feedback.
class MicaMiuixQuickTile extends StatelessWidget {
  final Widget icon;
  final String label;
  final VoidCallback? onPressed;
  final bool active;

  const MicaMiuixQuickTile({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.active = false,
  });

  @override
  Widget build(BuildContext context) {
    final c = MiuixTheme.of(context).colors;
    final fg = active ? c.onPrimary : c.primary;
    final textColor = active ? c.onPrimary : c.onSurface;
    return MiuixCard(
      colors: MiuixCardColors(
        color: active ? c.primary : c.surfaceContainer,
        contentColor: textColor,
      ),
      feedbackType: MiuixPressFeedbackType.sink,
      onPressed: onPressed,
      insideMargin: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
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
              color: textColor,
            ),
          ),
        ],
      ),
    );
  }
}

/// HyperOS grouped section card with optional [MiuixSmallTitle] and native
/// [MiuixCard] + [MiuixHorizontalDivider] separators.
class MicaMiuixSectionCard extends StatelessWidget {
  final String? title;
  final List<Widget> children;
  final EdgeInsetsGeometry insideMargin;
  final bool insertDividers;

  const MicaMiuixSectionCard({
    super.key,
    this.title,
    required this.children,
    this.insideMargin = EdgeInsets.zero,
    this.insertDividers = false,
  });

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      if (i > 0 && insertDividers) {
        rows.add(
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 16),
            child: MiuixHorizontalDivider(thickness: 0.5),
          ),
        );
      }
      rows.add(children[i]);
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (title != null) MiuixSmallTitle(title!),
        MiuixCard(
          insideMargin: insideMargin,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: rows,
          ),
        ),
      ],
    );
  }
}

/// HyperOS squircle floating notice banner.
class MicaMiuixNoticeCard extends StatelessWidget {
  final Widget child;
  final bool isError;

  const MicaMiuixNoticeCard({
    super.key,
    required this.child,
    this.isError = false,
  });

  @override
  Widget build(BuildContext context) {
    final colors = MiuixTheme.of(context).colors;
    return DecoratedBox(
      decoration: ShapeDecoration(
        color: isError ? colors.errorContainer : colors.surfaceContainer,
        shape: MiuixSquircleBorder(
          cornerRadius: 16,
          side: BorderSide(color: colors.dividerLine, width: 0.6),
        ),
        shadows: [
          BoxShadow(
            color: Colors.black.withValues(
              alpha: Theme.of(context).brightness == Brightness.dark
                  ? 0.34
                  : 0.08,
            ),
            blurRadius: 14,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: ClipPath(
        clipper: ShapeBorderClipper(
          shape: const MiuixSquircleBorder(cornerRadius: 16),
        ),
        child: child,
      ),
    );
  }
}
