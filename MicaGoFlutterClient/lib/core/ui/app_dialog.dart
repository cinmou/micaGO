import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import '../platform/linux_desktop.dart';
import 'glass_theme_widgets.dart';
import 'miuix_theme_widgets.dart';

/// Adaptive 3-theme dialog chrome (MIUIX squircle / Liquid Glass surface / MD3
/// Dialog) shared by custom dialogs such as the update installer.
class AppDialogShell extends StatelessWidget {
  final Widget child;
  final bool? miuix;
  final bool? glass;

  const AppDialogShell({
    super.key,
    required this.child,
    this.miuix,
    this.glass,
  });

  @override
  Widget build(BuildContext context) {
    final useMiuix =
        miuix ?? (!isLinuxDesktop && maybeIsMiuixTheme(context, listen: true));
    final useGlass =
        glass ??
        (!isLinuxDesktop &&
            !useMiuix &&
            maybeIsGlassTheme(context, listen: true));
    if (useMiuix) {
      final miuixColors = MiuixTheme.of(context).colors;
      return Dialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        insetPadding: EdgeInsets.symmetric(
          horizontal: MiuixDialogDefaults.outsideMargin.width,
          vertical: MiuixDialogDefaults.outsideMargin.height,
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            maxWidth: MiuixDialogDefaults.maxWidth,
          ),
          child: Material(
            color: miuixColors.background,
            shape: const MiuixSquircleBorder(
              cornerRadius: MiuixDialogDefaults.cornerRadius,
            ),
            clipBehavior: Clip.antiAlias,
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: MiuixDialogDefaults.insideMargin.width,
                vertical: MiuixDialogDefaults.insideMargin.height,
              ),
              child: child,
            ),
          ),
        ),
      );
    }
    if (useGlass) {
      return Dialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: MicaGlassSurface(
            borderRadius: 28,
            padding: const EdgeInsets.fromLTRB(22, 22, 22, 18),
            child: Material(type: MaterialType.transparency, child: child),
          ),
        ),
      );
    }
    final theme = Theme.of(context);
    final dialogTheme = theme.dialogTheme;
    final shape =
        dialogTheme.shape ??
        RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(isLinuxDesktop ? 12 : 28),
        );
    return Dialog(
      backgroundColor:
          dialogTheme.backgroundColor ?? theme.colorScheme.surfaceContainerHigh,
      surfaceTintColor: Colors.transparent,
      shape: shape,
      clipBehavior: Clip.antiAlias,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 22, 24, 18),
          child: child,
        ),
      ),
    );
  }
}

/// Shared Material dialog surface for confirmation, notices and input.
class AppDialog extends StatelessWidget {
  const AppDialog({
    super.key,
    required this.title,
    required this.content,
    required this.confirmLabel,
    required this.onConfirm,
    this.cancelLabel,
    this.onCancel,
    this.icon,
    this.destructive = false,
  });
  final Widget title;
  final Widget content;
  final Widget? icon;
  final String confirmLabel;
  final VoidCallback onConfirm;
  final String? cancelLabel;
  final VoidCallback? onCancel;
  final bool destructive;

  @override
  Widget build(BuildContext context) {
    if (maybeIsMiuixTheme(context, listen: true)) {
      final miuix = MiuixTheme.of(context);
      final colors = miuix.colors;
      final narrow = MediaQuery.sizeOf(context).width < 360;
      final largeText = MediaQuery.textScalerOf(context).scale(14) > 20;
      final confirmColors = destructive
          ? MiuixButtonColors(
              color: colors.error,
              disabledColor: colors.disabledPrimaryButton,
              contentColor: colors.onError,
              disabledContentColor: colors.disabledOnPrimaryButton,
            )
          : MiuixButtonDefaults.buttonColorsPrimary(context);
      final primaryBtn = MiuixButton(
        onPressed: onConfirm,
        colors: confirmColors,
        minHeight: 48,
        child: Text(confirmLabel, textAlign: TextAlign.center),
      );
      final secondaryBtn = cancelLabel == null
          ? null
          : MiuixButton(
              onPressed: onCancel ?? () => Navigator.of(context).maybePop(),
              colors: MiuixButtonDefaults.buttonColors(context),
              minHeight: 48,
              child: Text(cancelLabel!, textAlign: TextAlign.center),
            );
      return Dialog(
        backgroundColor: Colors.transparent,
        elevation: 0,
        insetPadding: EdgeInsets.symmetric(
          horizontal: MiuixDialogDefaults.outsideMargin.width,
          vertical: MiuixDialogDefaults.outsideMargin.height,
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            maxWidth: MiuixDialogDefaults.maxWidth,
          ),
          child: Material(
            color: colors.background,
            shape: const MiuixSquircleBorder(
              cornerRadius: MiuixDialogDefaults.cornerRadius,
            ),
            clipBehavior: Clip.antiAlias,
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: MiuixDialogDefaults.insideMargin.width,
                vertical: MiuixDialogDefaults.insideMargin.height,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (icon != null) ...[
                    Center(child: icon!),
                    const SizedBox(height: 12),
                  ],
                  DefaultTextStyle.merge(
                    style: miuix.textStyles.title4.copyWith(
                      color: colors.onBackground,
                      fontWeight: FontWeight.w600,
                    ),
                    textAlign: TextAlign.center,
                    child: title,
                  ),
                  const SizedBox(height: 12),
                  Flexible(
                    child: SingleChildScrollView(
                      child: DefaultTextStyle.merge(
                        style: miuix.textStyles.body1.copyWith(
                          color: colors.onBackgroundVariant,
                        ),
                        child: content,
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  if (secondaryBtn == null)
                    primaryBtn
                  else if (narrow || largeText)
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        secondaryBtn,
                        const SizedBox(height: 10),
                        primaryBtn,
                      ],
                    )
                  else
                    Row(
                      children: [
                        Expanded(child: secondaryBtn),
                        const SizedBox(width: 12),
                        Expanded(child: primaryBtn),
                      ],
                    ),
                ],
              ),
            ),
          ),
        ),
      );
    }
    if (maybeIsGlassTheme(context, listen: true)) {
      final titleText = title is Text ? (title as Text).data : null;
      final messageText =
          icon == null && content is Text ? (content as Text).data : null;
      final customContent = (titleText != null && messageText != null)
          ? null
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (icon != null) ...[
                  Center(child: icon!),
                  const SizedBox(height: 10),
                ],
                if (titleText == null) ...[
                  DefaultTextStyle.merge(
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                    textAlign: TextAlign.center,
                    child: title,
                  ),
                  const SizedBox(height: 8),
                ],
                if (messageText == null)
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: MediaQuery.sizeOf(context).height * 0.52,
                    ),
                    child: SingleChildScrollView(child: content),
                  ),
              ],
            );
      return GlassDialog(
        title: titleText,
        message: messageText,
        quality: maybeGlassQuality(context, listen: true),
        content: customContent == null
            ? null
            : Material(
                type: MaterialType.transparency,
                child: customContent,
              ),
        actions: [
          if (cancelLabel != null)
            GlassDialogAction(
              label: cancelLabel!,
              onPressed: onCancel ?? () => Navigator.of(context).maybePop(),
            ),
          GlassDialogAction(
            label: confirmLabel,
            isPrimary: !destructive,
            isDestructive: destructive,
            onPressed: onConfirm,
          ),
        ],
      );
    }
    return AlertDialog(
      constraints: const BoxConstraints(maxWidth: 480),
      scrollable: true,
      icon: icon == null
          ? null
          : Align(alignment: AlignmentDirectional.centerStart, child: icon),
      title: Align(alignment: AlignmentDirectional.centerStart, child: title),
      content: content,
      contentPadding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
      actionsPadding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
      actions: [
        AppDialogActions(
          confirmLabel: confirmLabel,
          onConfirm: onConfirm,
          cancelLabel: cancelLabel,
          onCancel: onCancel,
          destructive: destructive,
        ),
      ],
    );
  }
}

/// The secondary action precedes the primary action; destructive actions use
/// the theme's error color. Long labels and accessibility text can wrap.
class AppDialogActions extends StatelessWidget {
  const AppDialogActions({
    super.key,
    required this.confirmLabel,
    required this.onConfirm,
    this.cancelLabel,
    this.onCancel,
    this.destructive = false,
  });
  final String confirmLabel;
  final VoidCallback? onConfirm;
  final String? cancelLabel;
  final VoidCallback? onCancel;
  final bool destructive;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final primary = FilledButton(
      onPressed: onConfirm,
      style: destructive
          ? FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(48),
              backgroundColor: scheme.error,
              foregroundColor: scheme.onError,
            )
          : FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
      child: Text(confirmLabel, textAlign: TextAlign.center),
    );
    final secondary = cancelLabel == null
        ? null
        : OutlinedButton(
            onPressed: onCancel,
            style: OutlinedButton.styleFrom(
              minimumSize: const Size.fromHeight(48),
            ),
            child: Text(cancelLabel!, textAlign: TextAlign.center),
          );
    if (secondary == null) {
      return SizedBox(width: double.maxFinite, child: primary);
    }
    final narrow = MediaQuery.sizeOf(context).width < 360;
    final largeText = MediaQuery.textScalerOf(context).scale(14) > 20;
    return SizedBox(
      width: double.maxFinite,
      child: narrow || largeText
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [secondary, const SizedBox(height: 8), primary],
            )
          : IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: secondary),
                  const SizedBox(width: 8),
                  Expanded(child: primary),
                ],
              ),
            ),
    );
  }
}

Future<T?> showAppDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
}) => showDialog<T>(
  context: context,
  builder: builder,
  barrierDismissible: barrierDismissible,
);

Future<T?> showAppBottomSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool isScrollControlled = false,
}) {
  if (isLinuxDesktop) {
    return showDialog<T>(
      context: context,
      builder: (dialogContext) => Dialog(
        clipBehavior: Clip.antiAlias,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 560,
            maxHeight: MediaQuery.sizeOf(dialogContext).height * 0.85,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Align(
                alignment: Alignment.centerRight,
                child: IconButton(
                  tooltip: MaterialLocalizations.of(
                    dialogContext,
                  ).closeButtonTooltip,
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  icon: const Icon(Icons.close),
                ),
              ),
              Flexible(
                fit: FlexFit.loose,
                child: Builder(builder: builder),
              ),
            ],
          ),
        ),
      ),
    );
  }
  if (maybeIsMiuixTheme(context)) {
    return showModalBottomSheet<T>(
      context: context,
      backgroundColor: Colors.transparent,
      elevation: 0,
      isScrollControlled: isScrollControlled,
      useSafeArea: true,
      showDragHandle: false,
      builder: (sheetContext) {
        final colors = MiuixTheme.of(sheetContext).colors;
        return Align(
          alignment: Alignment.bottomCenter,
          heightFactor: 1,
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              maxWidth: MiuixBottomSheetDefaults.maxWidth,
            ),
            child: Material(
              color: colors.background,
              shape: const RoundedRectangleBorder(
                borderRadius: BorderRadius.vertical(
                  top: Radius.circular(MiuixBottomSheetDefaults.cornerRadius),
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: SafeArea(
                top: false,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      child: Container(
                        width: 36,
                        height: 4,
                        decoration: BoxDecoration(
                          color: colors.onSurfaceVariantSummary.withValues(
                            alpha: 0.24,
                          ),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    Flexible(
                      fit: FlexFit.loose,
                      child: Builder(builder: builder),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
  if (maybeIsGlassTheme(context)) {
    return GlassModalSheet.show<T>(
      context: context,
      detents: isScrollControlled
          ? const {GlassSheetDetent.medium, GlassSheetDetent.large}
          : const {GlassSheetDetent.fitted},
      showDragIndicator: true,
      builder: (sheetContext) => InheritedGlassSurfaceStyle(
        surfaceStyle: GlassSurfaceStyle.solid,
        child: Material(
          type: MaterialType.transparency,
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Builder(builder: builder),
            ),
          ),
        ),
      ),
    );
  }
  return showModalBottomSheet<T>(
    context: context,
    builder: builder,
    isScrollControlled: isScrollControlled,
    useSafeArea: true,
    showDragHandle: true,
  );
}

Future<String?> showAppTextInput({
  required BuildContext context,
  required String title,
  required String confirmLabel,
  required String cancelLabel,
  String initialText = '',
  String? hint,
  int maxLines = 6,
  int? maxLength,
}) => showAppDialog<String>(
  context: context,
  builder: (context) => _TextInputDialog(
    title: title,
    confirmLabel: confirmLabel,
    cancelLabel: cancelLabel,
    initialText: initialText,
    hint: hint,
    maxLines: maxLines,
    maxLength: maxLength,
  ),
);

class _TextInputDialog extends StatefulWidget {
  const _TextInputDialog({
    required this.title,
    required this.confirmLabel,
    required this.cancelLabel,
    required this.initialText,
    required this.hint,
    required this.maxLines,
    required this.maxLength,
  });
  final String title, confirmLabel, cancelLabel, initialText;
  final String? hint;
  final int maxLines;
  final int? maxLength;
  @override
  State<_TextInputDialog> createState() => _TextInputDialogState();
}

class _TextInputDialogState extends State<_TextInputDialog> {
  late final controller = TextEditingController(text: widget.initialText);
  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AppDialog(
    title: Text(widget.title),
    content: TextField(
      controller: controller,
      autofocus: true,
      minLines: 1,
      maxLines: widget.maxLines,
      maxLength: widget.maxLength,
      textInputAction: widget.maxLines == 1
          ? TextInputAction.done
          : TextInputAction.newline,
      onSubmitted: widget.maxLines == 1
          ? (_) => Navigator.pop(context, controller.text.trim())
          : null,
      decoration: InputDecoration(hintText: widget.hint),
    ),
    cancelLabel: widget.cancelLabel,
    onCancel: () => Navigator.pop(context),
    confirmLabel: widget.confirmLabel,
    onConfirm: () => Navigator.pop(context, controller.text.trim()),
  );
}
