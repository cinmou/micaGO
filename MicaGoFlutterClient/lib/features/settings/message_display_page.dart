import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:provider/provider.dart';

import '../../core/l10n/app_localizations.dart';
import '../../core/platform/linux_desktop.dart';
import '../../core/theme_controller.dart';
import '../../core/ui/glass_theme_widgets.dart';
import '../../core/ui/miuix_theme_widgets.dart';
import '../chats/message_display.dart';
import 'message_display_controller.dart';
import 'settings_widgets.dart';

/// Local message display preferences.
class MessageDisplayPage extends StatelessWidget {
  const MessageDisplayPage({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = context.watch<MessageDisplayController>();
    final theme = context.watch<ThemeController>();
    final strings = MicaLocalizations.of(context);
    final textSize = strings.t('display.textSize');
    final textScaleLabel = '${(theme.textScale * 100).round()}%';
    final p = controller.prefs;
    void set(MessageDisplayPrefs next) => controller.update(next);

    final glass = !isLinuxDesktop && maybeIsGlassTheme(context, listen: true);
    final miuix = !isLinuxDesktop && maybeIsMiuixTheme(context, listen: true);
    Widget header(String key) => settingsSectionHeader(
      context,
      strings.t(key),
      miuix: miuix,
      glass: glass,
    );
    final topPad = glass ? micaGlassTopClearance(context, extra: 8) : 16.0;
    return ListView(
      padding: EdgeInsets.fromLTRB(
        16,
        topPad,
        16,
        16 + MediaQuery.paddingOf(context).bottom,
      ),
      children: [
        header('display.text'),
        Card(
          child: Column(
            children: [
              ListTile(title: Text(textSize), trailing: Text(textScaleLabel)),
              Semantics(
                label: textSize,
                child: Slider(
                  min: ThemeController.minTextScale,
                  max: ThemeController.maxTextScale,
                  divisions: 9,
                  value: theme.textScale,
                  label: textScaleLabel,
                  semanticFormatterCallback: (value) =>
                      '${(value * 100).round()}%',
                  onChanged: (value) => theme.setTextScale(value, save: false),
                  onChangeEnd: theme.setTextScale,
                ),
              ),
              const Divider(height: 1),
              MicaGlassSwitchTile(
                title: Text(strings.t('display.boldText')),
                value: theme.boldText,
                onChanged: theme.setBoldText,
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        header('display.messages'),
        Card(
          child: Column(
            children: [
              MicaGlassSwitchTile(
                title: Text(strings.t('display.hideUnsupported')),
                subtitle: Text(strings.t('display.hideUnsupportedBody')),
                value: p.hideUnsupportedRows,
                onChanged: (v) => set(p.copyWith(hideUnsupportedRows: v)),
              ),
              const Divider(height: 1),
              MicaGlassSwitchTile(
                title: Text(strings.t('display.mergeSystem')),
                subtitle: Text(strings.t('display.mergeSystemBody')),
                value: p.mergeConsecutiveSystem,
                onChanged: (v) => set(p.copyWith(mergeConsecutiveSystem: v)),
              ),
              const Divider(height: 1),
              MicaGlassSwitchTile(
                title: Text(strings.t('display.mergeTapbacks')),
                subtitle: Text(strings.t('display.mergeTapbacksBody')),
                value: p.mergeTapbacks,
                onChanged: (v) => set(p.copyWith(mergeTapbacks: v)),
              ),
              const Divider(height: 1),
              MicaGlassSwitchTile(
                title: Text(strings.t('display.effectHints')),
                subtitle: Text(strings.t('display.effectHintsBody')),
                value: p.showEffectHints,
                onChanged: (v) => set(p.copyWith(showEffectHints: v)),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        header('display.deliveryLabels'),
        Card(
          child: Column(
            children: [
              for (final mode in DeliveryLabelMode.values)
                _ChoiceTile(
                  label: strings.t(_deliveryLabelKey(mode)),
                  selected: p.deliveryLabels == mode,
                  onTap: () => set(p.copyWith(deliveryLabels: mode)),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Text(
          strings.t('display.note'),
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }

  String _deliveryLabelKey(DeliveryLabelMode m) => switch (m) {
    DeliveryLabelMode.off => 'display.deliveryOff',
    DeliveryLabelMode.compact => 'display.deliveryCompact',
    DeliveryLabelMode.detailed => 'display.deliveryDetailed',
  };
}

/// A single-select list row (avoids the deprecated RadioListTile API).
class _ChoiceTile extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;
  const _ChoiceTile({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    if (!isLinuxDesktop && maybeIsMiuixTheme(context, listen: true)) {
      return MiuixRadioButtonPreference(
        title: label,
        selected: selected,
        radioButtonLocation: MiuixRadioButtonLocation.end,
        onClick: onTap,
      );
    }
    final scheme = Theme.of(context).colorScheme;
    return ListTile(
      title: Text(label),
      onTap: onTap,
      trailing: selected
          ? Icon(Icons.check, color: scheme.primary)
          : const SizedBox(width: 24),
    );
  }
}
