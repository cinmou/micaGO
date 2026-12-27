import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

import '../../core/l10n/app_localizations.dart';
import '../../core/network/api_client.dart';
import '../../core/network/hidden_preference_sync.dart';
import '../../core/platform/linux_desktop.dart';
import '../../core/ui/glass_theme_widgets.dart';
import '../../core/ui/miuix_theme_widgets.dart';
import '../../core/ui/top_banner.dart';

class HiddenPreferenceStatus extends StatelessWidget {
  final HiddenPreferenceSync preferences;
  final EdgeInsetsGeometry padding;
  final bool showTopDivider;

  const HiddenPreferenceStatus({
    super.key,
    required this.preferences,
    this.padding = const EdgeInsets.fromLTRB(14, 12, 14, 14),
    this.showTopDivider = false,
  });

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: preferences,
    builder: (context, _) {
      final strings = MicaLocalizations.of(context);
      final needsAttention =
          preferences.errorKey != null ||
          preferences.legacyCount > 0 ||
          preferences.hasConflicts ||
          preferences.pending;
      if (!needsAttention) {
        return const SizedBox.shrink();
      }

      Future<void> run(Future<void> Function() action) async {
        try {
          await action();
        } catch (error) {
          if (context.mounted) {
            TopBanner.show(
              context,
              error is ApiException
                  ? error.localizedMessage()
                  : strings.t('prefs.failed'),
              kind: TopBannerKind.error,
            );
          }
        }
      }

      final miuix = !isLinuxDesktop && maybeIsMiuixTheme(context, listen: true);
      final glass =
          !isLinuxDesktop && !miuix && maybeIsGlassTheme(context, listen: true);
      final theme = Theme.of(context);
      final scheme = theme.colorScheme;
      final dark = theme.brightness == Brightness.dark;
      final isAlert =
          preferences.hasConflicts ||
          preferences.errorKey == 'prefs.failed' ||
          preferences.errorKey == 'prefs.conflict';

      final actions = <_StatusAction>[
        if (preferences.legacyCount > 0)
          _StatusAction(
            label: strings
                .t('prefs.import')
                .replaceAll('{n}', '${preferences.legacyCount}'),
            primary: true,
            onPressed: () => run(preferences.importLegacy),
          ),
        if (preferences.hasConflicts) ...[
          _StatusAction(
            label: strings.t('prefs.server'),
            primary: false,
            onPressed: () => run(preferences.acceptServer),
          ),
          _StatusAction(
            label: strings.t('prefs.retryMine'),
            primary: true,
            onPressed: () => run(preferences.retryConflicts),
          ),
        ],
        if (preferences.pending || preferences.errorKey != null)
          _StatusAction(
            label: strings.t('prefs.retry'),
            primary: true,
            onPressed: () => run(preferences.sync),
          ),
      ];

      final messageText = preferences.errorKey != null
          ? (preferences.errorMessage ?? strings.t(preferences.errorKey!))
          : null;

      Widget buildButtons({required Color accent}) {
        return Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final action in actions)
              if (miuix)
                MicaMiuixButton(
                  label: action.label,
                  primary: action.primary,
                  destructive: isAlert && action.primary,
                  minHeight: 34,
                  insideMargin: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  onPressed: action.onPressed,
                )
              else if (glass)
                MicaGlassButton(
                  label: action.label,
                  prominent: action.primary,
                  destructive: isAlert && action.primary,
                  height: 34,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  onPressed: action.onPressed,
                )
              else if (action.primary)
                FilledButton.tonal(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(0, 34),
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    backgroundColor: isAlert
                        ? scheme.error.withValues(alpha: dark ? 0.24 : 0.14)
                        : accent.withValues(alpha: dark ? 0.24 : 0.14),
                    foregroundColor: isAlert ? scheme.error : accent,
                  ),
                  onPressed: action.onPressed,
                  child: Text(action.label),
                )
              else
                OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 34),
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  onPressed: action.onPressed,
                  child: Text(action.label),
                ),
          ],
        );
      }

      Widget buildBannerContent({
        required Color iconColor,
        required Color textColor,
        required Color accentColor,
      }) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (messageText != null) ...[
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 1),
                    child: Icon(
                      isAlert
                          ? Icons.sync_problem_outlined
                          : Icons.cloud_upload_outlined,
                      size: 18,
                      color: iconColor,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      messageText,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: textColor,
                        height: 1.4,
                      ),
                    ),
                  ),
                ],
              ),
              if (actions.isNotEmpty) const SizedBox(height: 10),
            ],
            if (actions.isNotEmpty) buildButtons(accent: accentColor),
          ],
        );
      }

      final Widget banner;
      final Color? dividerColor;
      if (miuix) {
        final colors = MiuixTheme.of(context).colors;
        dividerColor = colors.dividerLine;
        final bg = isAlert ? colors.errorContainer : colors.surfaceContainer;
        final fg = isAlert ? colors.error : colors.onSurfaceVariantSummary;
        banner = Material(
          color: bg,
          shape: const MiuixSquircleBorder(cornerRadius: 14),
          clipBehavior: Clip.antiAlias,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: buildBannerContent(
              iconColor: isAlert ? colors.error : colors.primary,
              textColor: fg,
              accentColor: colors.primary,
            ),
          ),
        );
      } else if (glass) {
        dividerColor = null;
        final bg = isAlert
            ? scheme.error.withValues(alpha: dark ? 0.16 : 0.09)
            : (dark ? Colors.white : Colors.black).withValues(
                alpha: dark ? 0.07 : 0.04,
              );
        final border = isAlert
            ? scheme.error.withValues(alpha: dark ? 0.30 : 0.22)
            : (dark ? Colors.white : Colors.black).withValues(
                alpha: dark ? 0.12 : 0.08,
              );
        banner = Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: border),
          ),
          child: buildBannerContent(
            iconColor: isAlert ? scheme.error : scheme.primary,
            textColor: isAlert ? scheme.error : scheme.onSurfaceVariant,
            accentColor: scheme.primary,
          ),
        );
      } else {
        dividerColor = null;
        final bg = isAlert
            ? scheme.errorContainer.withValues(alpha: dark ? 0.35 : 0.55)
            : scheme.surfaceContainerHighest.withValues(alpha: 0.55);
        final fg = isAlert ? scheme.onErrorContainer : scheme.onSurfaceVariant;
        banner = Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(isLinuxDesktop ? 8 : 12),
          ),
          child: buildBannerContent(
            iconColor: isAlert ? scheme.error : scheme.primary,
            textColor: fg,
            accentColor: scheme.primary,
          ),
        );
      }

      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showTopDivider) Divider(height: 1, color: dividerColor),
          Padding(padding: padding, child: banner),
        ],
      );
    },
  );
}

class _StatusAction {
  final String label;
  final bool primary;
  final VoidCallback onPressed;

  const _StatusAction({
    required this.label,
    required this.primary,
    required this.onPressed,
  });
}
