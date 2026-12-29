import '../../core/network/api_client.dart';
import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'hidden_preference_status.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/router.dart';
import '../../app/theme.dart';
import '../../core/app_controller.dart';
import '../../core/network/notification_display.dart';
import '../../core/network/unified_push.dart';
import '../../core/network/update_check.dart';
import '../../core/network/websocket_client.dart';
import '../../core/l10n/app_localizations.dart';
import '../../core/network/connection_candidate.dart';
import '../../core/network/device_identity.dart';
import '../../core/storage/local_cache_store.dart';
import '../../core/theme_controller.dart';
import '../../core/platform/linux_desktop.dart';
import '../../core/ui/glass_theme_widgets.dart';
import '../../core/ui/miuix_theme_widgets.dart';
import '../../core/ui/top_banner.dart';
import '../../core/ui/update_dialog.dart';
import '../chats/chat_service.dart';
import '../chats/message_render.dart';
import '../chats/models/chat_summary.dart';
import '../chats/models/message_model.dart';
import '../contacts/contacts_service.dart';
import 'contacts_matching_tile.dart';
import 'chat_background_crop_screen.dart';
import '../debug/debug_log_panel.dart';
import 'message_display_controller.dart';
import 'message_display_page.dart';
import 'settings_widgets.dart';
import 'launcher_icon_picker.dart';
import '../../core/ui/app_dialog.dart';

/// App settings. Simple preferences stay inline; groups of related options
/// open a settings subpage.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, this.separateWindow = false});
  final bool separateWindow;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

enum _DesktopSettingsSection {
  general('settings.general', Icons.tune),
  appearance('settings.appearance', Icons.palette_outlined),
  messages('settings.messageDisplay', Icons.chat_bubble_outline),
  notifications('settings.notifications', Icons.notifications_outlined),
  contacts('desktop.contacts', Icons.contacts_outlined),
  data('desktop.data', Icons.storage_outlined),
  about('settings.about', Icons.info_outline),
  developer('settings.developerMode', Icons.developer_mode);

  const _DesktopSettingsSection(this.labelKey, this.icon);
  final String labelKey;
  final IconData icon;
}

class _SettingsScreenState extends State<SettingsScreen> {
  Future<bool>? _compatibilityStatus;
  _DesktopSettingsSection _desktopSection = _DesktopSettingsSection.general;
  final MiuixExitUntilCollapsedScrollBehavior _miuixScrollBehavior =
      miuixScrollBehavior();

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppController>();
    _compatibilityStatus ??= app.store.compatibilityStorageEnabled();
    if (isLinuxDesktop) return _buildDesktopSettings(app);
    // C61: persisted on the controller (SecureStore-backed) so the entry no
    // longer vanishes when this screen is rebuilt or the app restarts.
    final testingAndDebugUnlocked = app.developerModeEnabled;
    final profile = app.profile;
    final theme = context.watch<ThemeController>();
    final strings = MicaLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final glass = theme.useLiquidGlass;
    final miuix = theme.useMiuix;
    final headerBg = glass
        ? liquidGlassHeaderColor(context)
        : MicaGoTheme.tintedHeaderSurface(scheme, inkWash: theme.useBlackWhite);
    final pageDecoration = glass
        ? liquidGlassPageDecoration(context)
        : BoxDecoration(
            color: MicaGoTheme.tintedPageSurface(
              scheme,
              inkWash: theme.useBlackWhite,
            ),
          );

    List<Widget> buildItems() => [
      settingsSectionHeader(
        context,
        strings.t('settings.connection'),
        miuix: miuix,
        glass: glass,
      ),
      if (profile != null)
        _RouteSwitcher(app: app, onEdit: () => context.push(Routes.connection))
      else
        Card(
          child: _SettingsNavRow(
            icon: Icons.link_off_outlined,
            title: strings.t('settings.connection'),
            subtitle: strings.t('settings.testContactUnreachable'),
            onTap: () => context.push(Routes.connection),
          ),
        ),
      if (profile != null)
        FutureBuilder<bool>(
          future: _compatibilityStatus,
          builder: (context, snapshot) => snapshot.data == true
              ? Padding(
                  key: const ValueKey('credential-compatibility-card'),
                  padding: const EdgeInsets.only(top: 12),
                  child: Card(
                    child: miuix
                        ? MicaMiuixInfoRow(
                            leading: _leadingIcon(Icons.security_outlined),
                            title: strings.t('settings.credentialCompatibility'),
                            summary: strings.t(
                              'settings.credentialCompatibilityDetail',
                            ),
                          )
                        : ListTile(
                            leading: _leadingIcon(Icons.security_outlined),
                            title: Text(
                              strings.t('settings.credentialCompatibility'),
                            ),
                            subtitle: Text(
                              strings.t('settings.credentialCompatibilityDetail'),
                            ),
                          ),
                  ),
                )
              : const SizedBox.shrink(),
        ),
      const SizedBox(height: 20),
      settingsSectionHeader(
        context,
        strings.t('settings.general'),
        miuix: miuix,
        glass: glass,
      ),
      _GeneralSettingsCard(app: app, push: _push),
      const SizedBox(height: 20),
      settingsSectionHeader(
        context,
        strings.t('settings.notifications'),
        miuix: miuix,
        glass: glass,
      ),
      _NotificationsCard(app: app),
      const SizedBox(height: 20),
      settingsSectionHeader(
        context,
        strings.t('settings.hiddenItems'),
        miuix: miuix,
        glass: glass,
      ),
      _HiddenItemsCard(app: app),
      const SizedBox(height: 20),
      settingsSectionHeader(
        context,
        strings.t('settings.more'),
        miuix: miuix,
        glass: glass,
      ),
      Card(
        child: Column(
          children: [
            if (testingAndDebugUnlocked) ...[
              _SettingsNavRow(
                icon: Icons.developer_mode,
                title: strings.t('settings.developerMode'),
                onTap: () => _push(
                  context,
                  strings.t('settings.developerMode'),
                  _DeveloperModeBody(app: app),
                ),
              ),
              const Divider(height: 1),
            ],
            _AppLanguageRow(theme: theme),
            const Divider(height: 1),
            _SettingsNavRow(
              icon: Icons.info_outline,
              title: strings.t('settings.about'),
              trailingBadge: app.hasUnignoredUpdate
                  ? Badge(
                      label: Text('v${app.latestUpdateCheck!.latestVersion}'),
                    )
                  : null,
              onTap: () => _push(
                context,
                strings.t('settings.about'),
                const _AboutBody(),
              ),
            ),
          ],
        ),
      ),
      // C76: one destructive action, styled as such. "Edit
      // connection" was removed — it opened the same page as the
      // connection card above, so two equal-looking buttons led to
      // very different places (one reversible, one wiping the
      // pairing + local cache).
      if (profile != null) ...[
        const SizedBox(height: 20),
        SizedBox(
          width: double.infinity,
          child: miuix
              ? MiuixButton(
                  onPressed: () => _confirmDisconnect(context, app),
                  colors: MiuixButtonColors(
                    color: MiuixTheme.of(context).colors.errorContainer,
                    disabledColor: MiuixTheme.of(
                      context,
                    ).colors.disabledSecondaryVariant,
                    contentColor: MiuixTheme.of(context).colors.error,
                    disabledContentColor: MiuixTheme.of(
                      context,
                    ).colors.disabledOnSecondaryVariant,
                  ),
                  minHeight: 48,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Icon(Icons.link_off, size: 18),
                      const SizedBox(width: 8),
                      Text(strings.t('settings.unpair')),
                    ],
                  ),
                )
              : glass
              ? MicaGlassButton(
                  destructive: true,
                  expand: true,
                  height: 48,
                  icon: const Icon(CupertinoIcons.link),
                  label: strings.t('settings.unpair'),
                  onPressed: () => _confirmDisconnect(context, app),
                )
              : OutlinedButton.icon(
                  onPressed: () => _confirmDisconnect(context, app),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: scheme.error,
                    side: BorderSide(
                      color: scheme.error.withValues(alpha: 0.5),
                    ),
                  ),
                  icon: const Icon(Icons.link_off),
                  label: Text(strings.t('settings.unpair')),
                ),
        ),
      ],
      const SizedBox(height: 24),
      Center(
        child: Column(
          children: [
            Text(
              strings
                  .t('settings.versionFooter')
                  .replaceAll('{version}', kAppVersionDisplay),
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Made with ❤️ for everyone.',
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
    ];

    if (miuix) {
      return Material(
        color: MiuixTheme.of(context).colors.surface,
        child: MiuixScaffold(
          topBar: MiuixTopAppBar(
            title: strings.t('nav.settings'),
            scrollBehavior: _miuixScrollBehavior,
            blurred: true,
            navigationIcon: Navigator.of(context).canPop()
                ? MicaMiuixIconButton(
                    tooltip: MaterialLocalizations.of(
                      context,
                    ).backButtonTooltip,
                    icon: const Icon(
                      Icons.arrow_back_ios_new_rounded,
                      size: 20,
                    ),
                    onPressed: () => Navigator.of(context).maybePop(),
                  )
                : null,
          ),
          content: (contentPadding) => MiuixScrollBehaviorListener(
            behavior: _miuixScrollBehavior,
            child: ListView(
              padding: EdgeInsets.fromLTRB(
                12,
                contentPadding.top + 8,
                12,
                contentPadding.bottom + 16,
              ),
              children: buildItems(),
            ),
          ),
        ),
      );
    }

    if (glass) {
      return MicaGlassScaffold(
        backgroundColor: liquidGlassHeaderColor(context),
        appBar: buildMicaGlassAppBar(
          leading: Navigator.of(context).canPop()
              ? MicaGlassNavButton(
                  tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                  icon: const Icon(CupertinoIcons.back),
                  onPressed: () => Navigator.of(context).maybePop(),
                )
              : null,
          title: Text(
            strings.t('nav.settings'),
            style: Theme.of(
              context,
            ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
          ),
        ),
        body: Builder(
          builder: (bodyContext) => SafeArea(
            top: false,
            bottom: false,
            child: ListView(
              padding: EdgeInsets.fromLTRB(
                16,
                micaGlassTopClearance(bodyContext, extra: 8),
                16,
                16 + MediaQuery.paddingOf(bodyContext).bottom,
              ),
              children: buildItems(),
            ),
          ),
        ),
      );
    }

    final listContent = ListView(
      padding: EdgeInsets.fromLTRB(
        16,
        16,
        16,
        16 + MediaQuery.paddingOf(context).bottom,
      ),
      children: buildItems(),
    );
    return Scaffold(
      appBar: AppBar(
        title: Text(strings.t('nav.settings')),
        backgroundColor: headerBg,
        surfaceTintColor: Colors.transparent,
      ),
      body: DecoratedBox(
        decoration: BoxDecoration(color: headerBg),
        child: ClipRRect(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          child: DecoratedBox(
            decoration: pageDecoration,
            child: SafeArea(top: false, bottom: false, child: listContent),
          ),
        ),
      ),
    );
  }

  Widget _buildDesktopSettings(AppController app) {
    final strings = MicaLocalizations.of(context);
    final theme = context.watch<ThemeController>();
    final glass = theme.useLiquidGlass;
    final sections = _DesktopSettingsSection.values
        .where(
          (section) =>
              section != _DesktopSettingsSection.developer ||
              app.developerModeEnabled,
        )
        .toList();
    final selected = sections.contains(_desktopSection)
        ? _desktopSection
        : _DesktopSettingsSection.general;
    final content = Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 860),
        child: KeyedSubtree(
          key: ValueKey(selected),
          child: _desktopSettingsContent(selected, app),
        ),
      ),
    );
    final scaffold = Scaffold(
      backgroundColor: glass ? liquidGlassHeaderColor(context) : null,
      appBar: widget.separateWindow
          ? null
          : AppBar(
              title: Text(strings.t('nav.settings')),
              backgroundColor: glass ? liquidGlassHeaderColor(context) : null,
              surfaceTintColor: glass ? Colors.transparent : null,
            ),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            if (constraints.maxWidth < 720) {
              return Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: DropdownButton<_DesktopSettingsSection>(
                      value: selected,
                      isExpanded: true,
                      items: [
                        for (final section in sections)
                          DropdownMenuItem(
                            value: section,
                            child: Text(strings.t(section.labelKey)),
                          ),
                      ],
                      onChanged: (section) {
                        if (section != null) {
                          setState(() => _desktopSection = section);
                        }
                      },
                    ),
                  ),
                  Expanded(child: content),
                ],
              );
            }
            return Row(
              children: [
                SizedBox(
                  width: 208,
                  child: ListView(
                    padding: const EdgeInsets.all(8),
                    children: [
                      for (final section in sections)
                        ListTile(
                          leading: section == _DesktopSettingsSection.about
                              ? Badge(
                                  isLabelVisible: app.hasUnignoredUpdate,
                                  child: Icon(section.icon, size: 20),
                                )
                              : Icon(section.icon, size: 20),
                          title: Text(strings.t(section.labelKey)),
                          selected: section == selected,
                          selectedTileColor: Theme.of(
                            context,
                          ).colorScheme.secondaryContainer,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                          onTap: () =>
                              setState(() => _desktopSection = section),
                        ),
                    ],
                  ),
                ),
                const VerticalDivider(width: 1),
                Expanded(child: content),
              ],
            );
          },
        ),
      ),
    );
    if (!widget.separateWindow) return scaffold;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyW, control: true): () =>
            unawaited(LinuxDesktop.closeSettings()),
      },
      child: Focus(autofocus: true, child: scaffold),
    );
  }

  Widget _desktopSettingsList(List<Widget> children) =>
      ListView(padding: const EdgeInsets.all(20), children: children);

  Widget _desktopSettingsContent(
    _DesktopSettingsSection section,
    AppController app,
  ) {
    final strings = MicaLocalizations.of(context);
    switch (section) {
      case _DesktopSettingsSection.general:
        return _desktopSettingsList([
          if (app.profile != null)
            _RouteSwitcher(
              app: app,
              onEdit: () => context.push(Routes.connection),
            )
          else
            Card(
              child: ListTile(
                leading: const Icon(Icons.link_off_outlined),
                title: Text(strings.t('settings.connection')),
                onTap: () => context.push(Routes.connection),
              ),
            ),
          const SizedBox(height: 16),
          Card(child: _SmsSendingTile(app: app)),
          FutureBuilder<bool>(
            future: _compatibilityStatus,
            builder: (context, snapshot) => snapshot.data == true
                ? Padding(
                    key: const ValueKey('credential-compatibility-card'),
                    padding: const EdgeInsets.only(top: 16),
                    child: Card(
                      child: ListTile(
                        leading: const Icon(Icons.security_outlined),
                        title: Text(
                          strings.t('settings.credentialCompatibility'),
                        ),
                        subtitle: Text(
                          strings.t('settings.credentialCompatibilityDetail'),
                        ),
                      ),
                    ),
                  )
                : const SizedBox.shrink(),
          ),
          const SizedBox(height: 16),
          Card(child: _LinuxTrayTile(app: app)),
          const SizedBox(height: 16),
          Card(child: _AppLanguageRow(theme: context.watch<ThemeController>())),
          const SizedBox(height: 16),
          Card(
            child: ListTile(
              leading: const Icon(Icons.exit_to_app),
              title: Text(strings.t('desktop.quit')),
              subtitle: Text(strings.t('desktop.closeHint')),
              onTap: LinuxDesktop.quit,
            ),
          ),
          if (app.profile != null) ...[
            const SizedBox(height: 24),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: OutlinedButton.icon(
                onPressed: () => _confirmDisconnect(context, app),
                icon: const Icon(Icons.link_off),
                label: Text(strings.t('settings.unpair')),
              ),
            ),
          ],
        ]);
      case _DesktopSettingsSection.appearance:
        return _desktopSettingsList([
          _AppearanceGroups(theme: context.watch<ThemeController>()),
        ]);
      case _DesktopSettingsSection.messages:
        return const MessageDisplayPage();
      case _DesktopSettingsSection.notifications:
        return _desktopSettingsList([_NotificationsCard(app: app)]);
      case _DesktopSettingsSection.contacts:
        return _desktopSettingsList([
          const Card(
            child: Column(
              children: [
                ServerContactsSyncTile(),
                Divider(height: 1),
                ContactsMatchingTile(),
              ],
            ),
          ),
        ]);
      case _DesktopSettingsSection.data:
        return _desktopSettingsList([
          _HiddenItemsCard(app: app),
        ]);
      case _DesktopSettingsSection.about:
        return const _AboutBody();
      case _DesktopSettingsSection.developer:
        return _DeveloperModeBody(app: app);
    }
  }

  /// Pushes a Settings sub-page wrapped in its own Scaffold (title + back).
  void _push(BuildContext context, String title, Widget body) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => _SettingsSubPage(title: title, child: body),
      ),
    );
  }

  Future<void> _confirmDisconnect(
    BuildContext context,
    AppController app,
  ) async {
    final scheme = Theme.of(context).colorScheme;
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (ctx) => AppDialog(
        icon: Icon(Icons.link_off, color: scheme.error),
        title: Text(MicaLocalizations.of(ctx).t('settings.unpairTitle')),
        content: Text(MicaLocalizations.of(ctx).t('settings.unpairBody')),

        cancelLabel: MicaLocalizations.of(ctx).t('settings.cancel'),
        onCancel: () => Navigator.pop(ctx, false),
        confirmLabel: MicaLocalizations.of(ctx).t('settings.unpairConfirm'),
        onConfirm: () => Navigator.pop(ctx, true),
        destructive: true,
      ),
    );
    if (confirmed == true) {
      await app.signOut();
      if (context.mounted) {
        if (widget.separateWindow) {
          await LinuxDesktop.closeSettings();
        } else {
          context.go(Routes.connection);
        }
      }
    }
  }
}

Widget _leadingIcon(IconData icon, {Color? color}) => SizedBox(
  width: 40,
  child: Center(child: Icon(icon, color: color)),
);

class _TwoActionRow extends StatelessWidget {
  final Widget primary;
  final Widget secondary;

  const _TwoActionRow({required this.primary, required this.secondary});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(child: primary),
        const SizedBox(width: 8),
        Expanded(child: secondary),
      ],
    );
  }
}

/// C85: every advertised route with its full address and live status. The
/// radio marks the route in use; tapping an available route switches to it
/// now and keeps it until it drops, after which selection is automatic again.
/// Rows that are still being checked or are unavailable can't be tapped — the
/// check only decides that, it never switches or disconnects.
class _RouteSwitcher extends StatefulWidget {
  final AppController app;

  /// C76: the connection card is the single entry point for editing the
  /// pairing (the old duplicate "Edit connection" button is gone).
  final VoidCallback onEdit;
  const _RouteSwitcher({required this.app, required this.onEdit});

  @override
  State<_RouteSwitcher> createState() => _RouteSwitcherState();
}

class _RouteSwitcherState extends State<_RouteSwitcher> {
  @override
  void initState() {
    super.initState();
    unawaited(widget.app.probeAllRoutes());
  }

  Future<void> _switchTo(String baseUrl) async {
    final strings = MicaLocalizations.of(context);
    final result = await widget.app.selectRoute(baseUrl);
    final key = switch (result) {
      RouteSwitchResult.switched => 'settings.routeSwitchedToast',
      RouteSwitchResult.fellBack => 'settings.routeFellBackToast',
      RouteSwitchResult.unreachable => 'settings.routeSwitchFailedToast',
      RouteSwitchResult.superseded => null,
    };
    if (key == null) return;
    if (!mounted) return;
    TopBanner.show(
      context,
      strings.t(key),
      kind: result == RouteSwitchResult.unreachable
          ? TopBannerKind.error
          : TopBannerKind.info,
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = widget.app;
    final strings = MicaLocalizations.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return ListenableBuilder(
      listenable: Listenable.merge([app, app.ws]),
      builder: (context, _) {
        final routes = app.routeOptions;
        final active = app.activeCandidate?.baseUrl;
        final switching = app.switchingRoute;
        final statuses = {
          for (final c in routes)
            c.baseUrl: routeRowStatus(
              baseUrl: c.baseUrl,
              switchingTo: switching,
              activeBaseUrl: active,
              realtimeConnected: app.ws.status == WsStatus.connected,
              probing: app.isProbingRoute(c.baseUrl),
              probe: app.routeProbes[c.baseUrl],
            ),
        };
        final activeStatus = statuses[active];
        final inUse = switching != null && statuses.containsKey(switching)
            ? switching
            : activeStatus == RouteRowStatus.connected ||
                  activeStatus == RouteRowStatus.connecting
            ? active
            : null;
        final muted = scheme.onSurface.withValues(alpha: 0.38);

        Widget statusText(String baseUrl, RouteRowStatus status) {
          final ms = app.routeProbes[baseUrl]?.latency?.inMilliseconds;
          String withMs(String label) => ms == null ? label : '$label · $ms ms';
          return switch (status) {
            RouteRowStatus.switching => Text(
              strings.t('settings.routeSwitching'),
              style: TextStyle(color: scheme.primary),
            ),
            RouteRowStatus.connected => Text(
              withMs(strings.t('settings.routeConnected')),
              style: TextStyle(color: scheme.primary),
            ),
            RouteRowStatus.connecting => Text(
              strings.t('settings.routeConnecting'),
            ),
            RouteRowStatus.checking => Text(
              strings.t('settings.routeChecking'),
              style: TextStyle(color: muted),
            ),
            RouteRowStatus.available => Text(
              withMs(strings.t('settings.routeReachable')),
            ),
            RouteRowStatus.unavailable => Text(
              strings.t('settings.routeUnreachable'),
              style: TextStyle(color: muted),
            ),
          };
        }

        final miuix =
            !isLinuxDesktop && maybeIsMiuixTheme(context, listen: true);
        String statusLabel(String url, RouteRowStatus s) {
          final ms = app.routeProbes[url]?.latency?.inMilliseconds;
          String withMs(String label) => ms == null ? label : '$label · $ms ms';
          return switch (s) {
            RouteRowStatus.switching => strings.t('settings.routeSwitching'),
            RouteRowStatus.connected => withMs(
              strings.t('settings.routeConnected'),
            ),
            RouteRowStatus.connecting => strings.t('settings.routeConnecting'),
            RouteRowStatus.checking => strings.t('settings.routeChecking'),
            RouteRowStatus.available => withMs(
              strings.t('settings.routeReachable'),
            ),
            RouteRowStatus.unavailable => strings.t(
              'settings.routeUnreachable',
            ),
          };
        }

        if (miuix) {
          return Card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
                  child: Text(
                    strings.t('settings.route'),
                    style: theme.textTheme.titleSmall,
                  ),
                ),
                for (final c in routes)
                  MiuixRadioButtonPreference(
                    title: c.isVpn || c.isTailnetHost
                        ? '${c.label} · ${c.baseUrl}'
                        : c.baseUrl,
                    summary: statusLabel(c.baseUrl, statuses[c.baseUrl]!),
                    selected: c.baseUrl == inUse,
                    enabled:
                        c.baseUrl == inUse ||
                        statuses[c.baseUrl] == RouteRowStatus.available,
                    radioButtonLocation: MiuixRadioButtonLocation.end,
                    onClick: () {
                      if (c.baseUrl == inUse) return;
                      if (statuses[c.baseUrl] != RouteRowStatus.available) {
                        return;
                      }
                      unawaited(_switchTo(c.baseUrl));
                    },
                  ),
                const Divider(height: 1),
                _SettingsNavRow(
                  icon: Icons.edit_outlined,
                  title: strings.t('settings.editConnection'),
                  onTap: widget.onEdit,
                ),
              ],
            ),
          );
        }

        return Card(
          child: RadioGroup<String>(
            groupValue: inUse,
            onChanged: (value) {
              if (value == null || value == inUse) return;
              if (statuses[value] != RouteRowStatus.available) return;
              unawaited(_switchTo(value));
            },
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                  child: Text(
                    strings.t('settings.route'),
                    style: theme.textTheme.titleSmall,
                  ),
                ),
                for (final c in routes)
                  RadioListTile<String>(
                    value: c.baseUrl,
                    enabled:
                        c.baseUrl == inUse ||
                        statuses[c.baseUrl] == RouteRowStatus.available,
                    title: Text(
                      c.isVpn || c.isTailnetHost
                          ? '${c.label} · ${c.baseUrl}'
                          : c.baseUrl,
                    ),
                    subtitle: statusText(c.baseUrl, statuses[c.baseUrl]!),
                    dense: true,
                  ),
                const Divider(height: 1),
                _SettingsNavRow(
                  icon: Icons.edit_outlined,
                  title: strings.t('settings.editConnection'),
                  onTap: widget.onEdit,
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Device registration and connection diagnostics.
class _DeviceRegisterDebug extends StatefulWidget {
  const _DeviceRegisterDebug();

  @override
  State<_DeviceRegisterDebug> createState() => _DeviceRegisterDebugState();
}

class _DeviceRegisterDebugState extends State<_DeviceRegisterDebug> {
  String _diagnostics = MicaLocalizations.current.t('common.loading');
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _refresh());
  }

  Future<void> _refresh() async {
    final text = await context.read<AppController>().connectionDiagnostics();
    if (mounted) setState(() => _diagnostics = text);
  }

  Future<void> _registerNow() async {
    setState(() => _busy = true);
    try {
      final result = await context.read<AppController>().registerDeviceNow();
      await _refresh();
      if (mounted) TopBanner.show(context, result);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _TwoActionRow(
          primary: FilledButton.icon(
            onPressed: _busy ? null : _registerNow,
            icon: _busy
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.cloud_upload_outlined),
            label: Text(
              MicaLocalizations.of(context).t('settings.registerDeviceNow'),
            ),
          ),
          secondary: OutlinedButton.icon(
            onPressed: _busy ? null : _refresh,
            icon: const Icon(Icons.refresh),
            label: Text(MicaLocalizations.of(context).t('common.refresh')),
          ),
        ),
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SelectableText(
                  _diagnostics,
                  style: const TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 12,
                    height: 1.5,
                  ),
                ),
                const SizedBox(height: 8),
                TextButton.icon(
                  icon: const Icon(Icons.copy, size: 18),
                  label: Text(
                    MicaLocalizations.of(context).t('notif.copyDiagnostics'),
                  ),
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: _diagnostics));
                    TopBanner.show(
                      context,
                      MicaLocalizations.of(context).t('notif.diagnosticsCopied'),
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _DeveloperModeBody extends StatelessWidget {
  final AppController app;

  const _DeveloperModeBody({required this.app});

  Future<void> _confirmDisableDebugMode(BuildContext context) async {
    final strings = MicaLocalizations.of(context);
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (ctx) => AppDialog(
        title: Text(strings.t('settings.disableDebugTitle')),
        content: Text(strings.t('settings.disableDebugBody')),
        cancelLabel: strings.t('settings.cancel'),
        onCancel: () => Navigator.pop(ctx, false),
        confirmLabel: strings.t('settings.disableDebugConfirm'),
        onConfirm: () => Navigator.pop(ctx, true),
        destructive: true,
      ),
    );
    if (confirmed != true || !context.mounted) return;
    await app.setDeveloperModeEnabled(false);
    if (!context.mounted) return;
    if (!isLinuxDesktop && Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
  }

  Widget _buildDisableButton(BuildContext context, MicaLocalizations strings) {
    final label = strings.t('settings.disableDeveloperMode');
    if (!isLinuxDesktop && maybeIsMiuixTheme(context, listen: true)) {
      return MicaMiuixButton(
        label: label,
        destructive: true,
        expand: true,
        onPressed: () => unawaited(_confirmDisableDebugMode(context)),
      );
    }
    if (!isLinuxDesktop && maybeIsGlassTheme(context, listen: true)) {
      return MicaGlassButton(
        label: label,
        destructive: true,
        expand: true,
        onPressed: () => unawaited(_confirmDisableDebugMode(context)),
      );
    }
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      width: double.infinity,
      child: OutlinedButton(
        style: OutlinedButton.styleFrom(
          foregroundColor: scheme.error,
          side: BorderSide(color: scheme.error.withValues(alpha: 0.6)),
        ),
        onPressed: () => unawaited(_confirmDisableDebugMode(context)),
        child: Text(label),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final strings = MicaLocalizations.of(context);
    final displayController = context.watch<MessageDisplayController>();
    final devEnabled = context.select<AppController, bool>(
      (a) => a.developerModeEnabled,
    );
    final topPad = !isLinuxDesktop && maybeIsGlassTheme(context, listen: true)
        ? micaGlassTopClearance(context, extra: 8)
        : 16.0;
    return ListView(
      padding: EdgeInsets.fromLTRB(
        16,
        topPad,
        16,
        16 + MediaQuery.paddingOf(context).bottom,
      ),
      children: [
        _TestContactCard(app: app),
        const SizedBox(height: 12),
        Card(
          child: Column(
            children: [
              MicaGlassSwitchTile(
                secondary: _leadingIcon(Icons.bug_report_outlined),
                title: Text(strings.t('display.debugChats')),
                subtitle: Text(strings.t('display.debugChatsBody')),
                value: displayController.prefs.showDebugChats,
                onChanged: (v) => displayController.update(
                  displayController.prefs.copyWith(showDebugChats: v),
                ),
              ),
              const Divider(height: 1),
              _SettingsNavRow(
                icon: Icons.terminal,
                title: strings.t('settings.realtimeEvents'),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => Scaffold(
                      appBar: AppBar(
                        title: Text(strings.t('settings.realtimeEvents')),
                      ),
                      body: SafeArea(
                        top: false,
                        bottom: false,
                        child: DebugLogPanel(app: app),
                      ),
                    ),
                  ),
                ),
              ),
              const Divider(height: 1),
              _SettingsNavRow(
                icon: Icons.devices_other_outlined,
                title: strings.t('settings.deviceRegistration'),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => Scaffold(
                      appBar: AppBar(
                        title: Text(strings.t('settings.deviceRegistration')),
                      ),
                      body: const SafeArea(
                        top: false,
                        bottom: false,
                        child: _DeviceRegisterDebug(),
                      ),
                    ),
                  ),
                ),
              ),
              if (!isLinuxDesktop) ...[
                const Divider(height: 1),
                _NotificationDiagnosticsTile(app: app),
              ],
            ],
          ),
        ),
        if (devEnabled) ...[
          const SizedBox(height: 16),
          _buildDisableButton(context, strings),
        ],
      ],
    );
  }
}

Future<T?> _chooseSetting<T>(
  BuildContext context, {
  required String title,
  required T current,
  required Iterable<MapEntry<T, String>> options,
}) => showAppDialog<T>(
  context: context,
  builder: (dialogContext) => SimpleDialog(
    title: Text(title),
    children: [
      for (final option in options)
        ListTile(
          selected: option.key == current,
          leading: Icon(
            option.key == current
                ? Icons.radio_button_checked
                : Icons.radio_button_unchecked,
          ),
          title: Text(option.value),
          onTap: () => Navigator.of(dialogContext).pop(option.key),
        ),
    ],
  ),
);

class _NotificationsCard extends StatefulWidget {
  final AppController app;
  const _NotificationsCard({required this.app});

  @override
  State<_NotificationsCard> createState() => _NotificationsCardState();
}

class _NotificationsCardState extends State<_NotificationsCard> {
  String _pushServiceSummary(AppController app, MicaLocalizations strings) {
    if (app.pushConfigured) {
      final host = app.pushEndpointHost;
      if (host != null) {
        if (host == 'fcm.googleapis.com') {
          return strings.t('notif.pushServiceGoogleWebPush');
        }
        return strings.t('notif.pushServiceVia').replaceAll('{host}', host);
      }
      if (app.pushProvider == 'fcm') return strings.t('notif.pushServiceFcm');
      return strings.t('notif.registered');
    }
    final selected = app.selectedPushTransport;
    if (selected != null && selected.startsWith('up:')) {
      return distributorLabel(selected.substring(3));
    }
    if (selected == 'fcm') return strings.t('notif.pushServiceFcm');
    return strings.t('notif.pushServiceOff');
  }

  /// Picker for Android push transport: installed UnifiedPush distributors
  /// (including the bundled Google Play Web Push distributor), self-hosted
  /// Firebase (FCM), or off.
  Future<void> _choosePushService(BuildContext context) async {
    final app = widget.app;
    final strings = MicaLocalizations.of(context);
    final distributors = await unifiedPushDistributors();
    final stored =
        app.selectedPushTransport ?? await app.store.readValue(pushTransportKey);
    final current =
        stored ?? (app.pushProvider == 'fcm' && app.pushConfigured ? 'fcm' : 'off');
    if (!context.mounted) return;
    final options = <MapEntry<String, String>>[
      for (final id in distributors) MapEntry('up:$id', distributorLabel(id)),
      MapEntry('fcm', strings.t('notif.pushServiceFcm')),
      MapEntry('off', strings.t('notif.pushServiceOff')),
    ];
    final choice = await _chooseSetting(
      context,
      title: strings.t('notif.pushService'),
      current: current,
      options: options,
    );
    if (choice == null || (stored != null && choice == current)) return;
    await app.setSelectedPushTransport(choice);
    await UnifiedPushBridge.restart?.call();
  }

  Future<void> _enableNotifications() async {
    final granted = await requestSystemNotificationPermission();
    widget.app.noteNotificationPermission(granted);
    if (!mounted) return;
    if (granted == false) {
      TopBanner.show(
        context,
        MicaLocalizations.of(context).t('notif.permBlocked'),
      );
    }
  }

  String _quickRepliesSummary(AppController app, MicaLocalizations strings) {
    final replies = app.effectiveNotificationQuickReplies(strings);
    if (replies.isEmpty) return strings.t('notif.quickReplyNone');
    return replies.join(' · ');
  }

  void _openQuickReplies(BuildContext context) {
    final strings = MicaLocalizations.of(context);
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _SettingsSubPage(
          title: strings.t('notif.quickReplyCustom'),
          child: const _NotificationQuickRepliesPage(),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppController>();
    final strings = MicaLocalizations.of(context);
    final configured = app.pushConfigured;
    final selectedTransport = app.selectedPushTransport;
    final pushActive =
        configured ||
        (selectedTransport != null && selectedTransport != 'off');
    final scheme = Theme.of(context).colorScheme;
    final isLinux = !kIsWeb && defaultTargetPlatform == TargetPlatform.linux;
    final miuix = !isLinux && maybeIsMiuixTheme(context, listen: true);
    final pushIcon = _leadingIcon(
      pushActive
          ? Icons.notifications_active_outlined
          : Icons.notifications_off_outlined,
      color: pushActive ? scheme.primary : scheme.onSurfaceVariant,
    );
    return Card(
      child: Column(
        children: [
          if (!isLinux) ...[
            if (miuix)
              unifiedPushSupported
                  ? MiuixArrowPreference(
                      title: strings.t('notif.pushService'),
                      summary: _pushServiceSummary(app, strings),
                      startAction: wrapMiuixStartAction(pushIcon),
                      onClick: () => _choosePushService(context),
                    )
                  : MicaMiuixInfoRow(
                      leading: pushIcon,
                      title: strings.t('notif.pushService'),
                      summary: _pushServiceSummary(app, strings),
                    )
            else
              ListTile(
                leading: pushIcon,
                title: Text(strings.t('notif.pushService')),
                subtitle: Text(_pushServiceSummary(app, strings)),
                trailing: unifiedPushSupported
                    ? const Icon(Icons.chevron_right)
                    : null,
                onTap: unifiedPushSupported
                    ? () => _choosePushService(context)
                    : null,
              ),
            const Divider(height: 1),
          ],
          MicaGlassSwitchTile(
            secondary: _leadingIcon(Icons.subject_outlined),
            title: Text(strings.t('notif.showMessageText')),
            value: app.notificationShowsMessageText,
            onChanged: app.api == null
                ? null
                : (v) => app.setNotificationShowsMessageText(v),
          ),
          const Divider(height: 1),
          MicaGlassSwitchTile(
            secondary: _leadingIcon(Icons.web_asset_outlined),
            title: Text(strings.t('notif.inApp')),
            value: app.inAppNotificationsEnabled,
            onChanged: (v) => app.setInAppNotificationsEnabled(v),
          ),
          // Android 13+ permission warning — a denied POST_NOTIFICATIONS means
          // no pushes OR keep-alive notifications can appear, however configured.
          if (defaultTargetPlatform == TargetPlatform.android &&
              !kIsWeb &&
              app.notificationPermission == 'denied') ...[
            const Divider(height: 1),
            if (miuix)
              MicaMiuixInfoRow(
                leading: _leadingIcon(
                  Icons.warning_amber_outlined,
                  color: scheme.error,
                ),
                title: strings.t('notif.permOff'),
                endActions: [
                  TextButton(
                    onPressed: _enableNotifications,
                    child: Text(strings.t('notif.turnOn')),
                  ),
                ],
              )
            else
              ListTile(
                leading: _leadingIcon(
                  Icons.warning_amber_outlined,
                  color: scheme.error,
                ),
                title: Text(strings.t('notif.permOff')),
                trailing: TextButton(
                  onPressed: _enableNotifications,
                  child: Text(strings.t('notif.turnOn')),
                ),
              ),
          ],
          // C29: advanced opt-in keep-alive (Android only). Default off. Works
          // even without Firebase — a foreground service holds the connection.
          if (defaultTargetPlatform == TargetPlatform.android && !kIsWeb) ...[
            const Divider(height: 1),
            MicaGlassSwitchTile(
              secondary: _leadingIcon(Icons.bolt_outlined),
              title: Text(strings.t('notif.keepAlive')),
              value: app.keepAliveEnabled,
              onChanged: (v) => app.setKeepAliveEnabled(v),
            ),
            const Divider(height: 1),
            MicaGlassSwitchTile(
              secondary: _leadingIcon(Icons.reply_outlined),
              title: Text(strings.t('notif.quickReply')),
              value: app.notificationQuickReplyEnabled,
              onChanged: (v) => app.setNotificationQuickReplyEnabled(v),
            ),
            if (app.notificationQuickReplyEnabled) ...[
              const Divider(height: 1),
              if (miuix)
                MiuixArrowPreference(
                  title: strings.t('notif.quickReplyCustom'),
                  summary: _quickRepliesSummary(app, strings),
                  startAction: wrapMiuixStartAction(
                    _leadingIcon(Icons.short_text_rounded),
                  ),
                  onClick: () => _openQuickReplies(context),
                )
              else
                ListTile(
                  leading: _leadingIcon(Icons.short_text_rounded),
                  title: Text(strings.t('notif.quickReplyCustom')),
                  subtitle: Text(
                    _quickRepliesSummary(app, strings),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => _openQuickReplies(context),
                ),
            ],
          ],
        ],
      ),
    );
  }
}

class _NotificationQuickRepliesPage extends StatelessWidget {
  const _NotificationQuickRepliesPage();

  Future<void> _editReply(
    BuildContext context,
    AppController app,
    List<String> current, {
    int? index,
  }) async {
    final strings = MicaLocalizations.of(context);
    final result = await showAppTextInput(
      context: context,
      title: index == null
          ? strings.t('notif.quickReplyAdd')
          : strings.t('notif.quickReplyEdit'),
      confirmLabel: strings.t('notif.quickReplySave'),
      cancelLabel: strings.t('settings.cancel'),
      initialText: index == null ? '' : current[index],
      hint: strings.t('notif.quickReplyHint'),
      maxLines: 1,
      maxLength: maxNotificationQuickReplyLength,
    );
    if (result == null) return;
    final normalized = normalizeNotificationQuickReplies([result]);
    if (normalized.isEmpty) return;
    final cleaned = normalized.first;
    final duplicate = [
      for (var i = 0; i < current.length; i++)
        if (i != index && current[i] == cleaned) i,
    ].isNotEmpty;
    if (duplicate) {
      if (context.mounted) {
        TopBanner.show(context, strings.t('notif.quickReplyDuplicate'));
      }
      return;
    }
    final next = List<String>.from(current);
    if (index == null) {
      if (next.length >= maxNotificationQuickReplies) return;
      next.add(cleaned);
    } else {
      next[index] = cleaned;
    }
    await app.setCustomNotificationQuickReplies(next);
  }

  Future<void> _removeReply(
    AppController app,
    List<String> current,
    int index,
  ) async {
    final next = List<String>.from(current)..removeAt(index);
    await app.setCustomNotificationQuickReplies(next);
  }

  Future<void> _reorderReply(
    AppController app,
    List<String> current,
    int oldIndex,
    int newIndex,
  ) async {
    if (oldIndex < 0 || oldIndex >= current.length) return;
    var target = newIndex;
    if (target > oldIndex) target -= 1;
    if (target == oldIndex || target < 0 || target >= current.length) return;
    final next = List<String>.from(current);
    final moved = next.removeAt(oldIndex);
    next.insert(target, moved);
    await app.setCustomNotificationQuickReplies(next);
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppController>();
    final strings = MicaLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final glass = !isLinuxDesktop && maybeIsGlassTheme(context, listen: true);
    final miuix = !isLinuxDesktop && maybeIsMiuixTheme(context, listen: true);
    final miuixTheme = miuix ? MiuixTheme.of(context) : null;
    final replies = app.effectiveNotificationQuickReplies(strings);
    final isCustom = app.customNotificationQuickReplies != null;
    final canAdd = replies.length < maxNotificationQuickReplies;
    final topPad = glass ? micaGlassTopClearance(context, extra: 8) : 16.0;

    return ListView(
      padding: EdgeInsets.fromLTRB(
        miuix ? 12 : 16,
        topPad,
        miuix ? 12 : 16,
        16 + MediaQuery.paddingOf(context).bottom,
      ),
      children: [
        Card(
          child: Column(
            children: [
              if (replies.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 20,
                  ),
                  child: Text(
                    strings.t('notif.quickReplyNone'),
                    style:
                        (miuixTheme?.textStyles.body2 ??
                                Theme.of(context).textTheme.bodyMedium)
                            ?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                )
              else
                ReorderableListView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  buildDefaultDragHandles: false,
                  proxyDecorator: (child, _, _) => Material(
                    elevation: 3,
                    color: Theme.of(context).cardTheme.color ?? scheme.surface,
                    borderRadius: BorderRadius.circular(miuix ? 16 : 12),
                    child: child,
                  ),
                  onReorder: (oldIndex, newIndex) => unawaited(
                    _reorderReply(app, replies, oldIndex, newIndex),
                  ),
                  itemCount: replies.length,
                  itemBuilder: (context, i) {
                    final item = replies[i];
                    return Column(
                      key: ValueKey('quick-reply-row-$i-$item'),
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (i > 0) const Divider(height: 1),
                        InkWell(
                          key: ValueKey('quick-reply-item-$i'),
                          onTap: () => unawaited(
                            _editReply(context, app, replies, index: i),
                          ),
                          child: Padding(
                            padding: EdgeInsets.symmetric(
                              horizontal: miuix ? 14 : 12,
                              vertical: miuix ? 8 : 4,
                            ),
                            child: Row(
                              children: [
                                ReorderableDragStartListener(
                                  index: i,
                                  child: Tooltip(
                                    message: strings.t(
                                      'notif.quickReplyReorder',
                                    ),
                                    child: Padding(
                                      padding: const EdgeInsets.all(8),
                                      child: Icon(
                                        Icons.drag_handle_rounded,
                                        size: 20,
                                        color: scheme.onSurfaceVariant,
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 4),
                                Expanded(
                                  child: Text(
                                    item,
                                    style: miuix
                                        ? miuixTheme!.textStyles.headline1
                                              .copyWith(
                                                color:
                                                    miuixTheme.colors.onSurface,
                                              )
                                        : Theme.of(context).textTheme.bodyLarge,
                                  ),
                                ),
                                IconButton(
                                  key: ValueKey('quick-reply-delete-$i'),
                                  tooltip: strings.t('notif.quickReplyRemove'),
                                  icon: Icon(
                                    Icons.delete_outline_rounded,
                                    color: scheme.onSurfaceVariant,
                                  ),
                                  onPressed: () =>
                                      unawaited(_removeReply(app, replies, i)),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              if (canAdd) ...[
                if (replies.isNotEmpty) const Divider(height: 1),
                InkWell(
                  key: const ValueKey('quick-reply-add'),
                  onTap: () => unawaited(_editReply(context, app, replies)),
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: miuix ? 16 : 16,
                      vertical: miuix ? 14 : 14,
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.add_rounded,
                          size: 22,
                          color: scheme.primary,
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            strings.t('notif.quickReplyAdd'),
                            style:
                                (miuix
                                        ? miuixTheme!.textStyles.headline1
                                        : Theme.of(context).textTheme.bodyLarge)
                                    ?.copyWith(
                                      color: scheme.primary,
                                      fontWeight: FontWeight.w600,
                                    ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 10, 8, 0),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  strings
                      .t('notif.quickReplyCustomSubtitle')
                      .replaceAll('{max}', '$maxNotificationQuickReplies'),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Text(
                '${replies.length}/$maxNotificationQuickReplies',
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
        if (isCustom) ...[
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: miuix
                ? MicaMiuixButton(
                    label: strings.t('notif.quickReplyReset'),
                    onPressed: () =>
                        unawaited(app.setCustomNotificationQuickReplies(null)),
                  )
                : glass
                ? MicaGlassButton(
                    expand: true,
                    height: 46,
                    label: strings.t('notif.quickReplyReset'),
                    onPressed: () =>
                        unawaited(app.setCustomNotificationQuickReplies(null)),
                  )
                : OutlinedButton(
                    onPressed: () =>
                        unawaited(app.setCustomNotificationQuickReplies(null)),
                    child: Text(strings.t('notif.quickReplyReset')),
                  ),
          ),
        ],
      ],
    );
  }
}

/// C31: read-only notification diagnostics — FCM configured/registered,
/// keep-alive, permission, last notification source, last direct-reply result.
/// "Copy" exports the same (no token, no message text).
class _NotificationDiagnosticsTile extends StatelessWidget {
  final AppController app;
  const _NotificationDiagnosticsTile({required this.app});

  List<MapEntry<String, String>> _rows() {
    final isLinux = !kIsWeb && defaultTargetPlatform == TargetPlatform.linux;
    String perm = switch (app.notificationPermission) {
      'granted' => 'granted',
      'denied' => 'denied',
      _ => 'unknown',
    };
    final pushLabel = switch (app.pushProvider) {
      'unifiedpush' => app.pushEndpointHost == 'fcm.googleapis.com'
          ? 'Google Play Web Push'
          : (app.pushEndpointHost != null
              ? 'UnifiedPush (${app.pushEndpointHost})'
              : 'UnifiedPush'),
      'fcm' => 'Self-hosted Firebase (FCM)',
      _ => 'off',
    };
    return [
      if (!isLinux) ...[
        MapEntry('Push service', app.pushConfigured ? pushLabel : 'off'),
        MapEntry(
          'Push token',
          app.pushConfigured ? 'registered (${app.pushProvider})' : 'none',
        ),
      ],
      MapEntry(
        'Device registration',
        app.lastRegisterResult ?? 'not attempted',
      ),
      if (!isLinux) ...[
        MapEntry('Keep-alive', app.keepAliveEnabled ? 'enabled' : 'off'),
        MapEntry('Notification permission', perm),
        MapEntry('Last notification', app.lastNotificationSource ?? '—'),
        MapEntry('Last direct reply', app.lastReplyResult ?? '—'),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows();
    final strings = MicaLocalizations.of(context);
    return ExpansionTile(
      leading: const SizedBox(width: 40, child: Icon(Icons.info_outline)),
      title: Text(strings.t('notif.diagnostics')),
      childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      children: [
        for (final r in rows)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 4, child: Text(r.key)),
                Expanded(
                  flex: 6,
                  child: Text(
                    r.value,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              ],
            ),
          ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (unifiedPushSupported)
              TextButton.icon(
                icon: const Icon(Icons.refresh, size: 18),
                label: Text(strings.t('notif.restartPush')),
                onPressed: () async {
                  final granted = await systemNotificationsEnabled();
                  app.noteNotificationPermission(granted);
                  await UnifiedPushBridge.restart?.call();
                  if (context.mounted) {
                    TopBanner.show(context, strings.t('notif.pushRestarted'));
                  }
                },
              ),
            TextButton.icon(
              icon: const Icon(Icons.copy, size: 18),
              label: Text(strings.t('notif.copyDiagnostics')),
              onPressed: () {
                final text = [
                  'micaGO notification diagnostics',
                  for (final r in rows) '${r.key}: ${r.value}',
                ].join('\n');
                Clipboard.setData(ClipboardData(text: text));
                TopBanner.show(context, strings.t('notif.diagnosticsCopied'));
              },
            ),
          ],
        ),
      ],
    );
  }
}

class _LinuxTrayTile extends StatelessWidget {
  const _LinuxTrayTile({required this.app});

  final AppController app;

  @override
  Widget build(BuildContext context) {
    final strings = MicaLocalizations.of(context);
    return SwitchListTile(
      secondary: const Icon(Icons.notifications_active_outlined),
      title: Text(strings.t('desktop.tray')),
      subtitle: Text(strings.t('desktop.trayHint')),
      value: app.linuxTrayEnabled,
      onChanged: app.linuxTrayBusy
          ? null
          : (enabled) async {
              final success = await app.setLinuxTrayEnabled(enabled);
              if (!success && context.mounted) {
                TopBanner.show(
                  context,
                  strings.t('desktop.trayFailed'),
                  kind: TopBannerKind.error,
                );
              }
            },
    );
  }
}

/// Theme mode, color, and language controls.
/// C20: server-authoritative "Allow SMS sending through Mac" toggle. Reads and
/// writes the server's sync settings — the client never guesses. Default off:
/// SMS chats stay read-only until the user turns this on (and the server's
/// Messages can actually send SMS).
class _SettingsNavRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget? trailingBadge;
  final VoidCallback? onTap;

  const _SettingsNavRow({
    required this.icon,
    required this.title,
    this.subtitle,
    this.trailingBadge,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final miuix = !isLinuxDesktop && maybeIsMiuixTheme(context, listen: true);
    if (miuix) {
      return MiuixArrowPreference(
        title: title,
        summary: subtitle,
        startAction: wrapMiuixStartAction(_leadingIcon(icon)),
        endActions: trailingBadge == null ? null : [trailingBadge!],
        onClick: onTap,
      );
    }
    final glass = !isLinuxDesktop && maybeIsGlassTheme(context, listen: true);
    final chevron = glass
        ? Icon(
            CupertinoIcons.chevron_forward,
            size: 16,
            color: Theme.of(
              context,
            ).colorScheme.onSurfaceVariant.withValues(alpha: 0.6),
          )
        : const Icon(Icons.chevron_right);
    return ListTile(
      leading: _leadingIcon(icon),
      title: Text(title),
      subtitle: subtitle != null ? Text(subtitle!) : null,
      trailing: trailingBadge == null
          ? chevron
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: trailingBadge!,
                ),
                chevron,
              ],
            ),
      onTap: onTap,
    );
  }
}

class _AppLanguageRow extends StatelessWidget {
  final ThemeController theme;

  const _AppLanguageRow({required this.theme});

  @override
  Widget build(BuildContext context) {
    final strings = MicaLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final languages = {
      LanguageChoice.system: strings.t('settings.systemLanguage'),
      LanguageChoice.english: strings.t('settings.english'),
      LanguageChoice.simplifiedChinese: strings.t('settings.zhHans'),
      LanguageChoice.traditionalChinese: strings.t('settings.zhHant'),
    };
    return _SettingsNavRow(
      icon: Icons.language,
      title: strings.t('settings.appLanguage'),
      trailingBadge: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width * 0.32,
        ),
        child: Text(
          languages[theme.language]!,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(
            context,
          ).textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
        ),
      ),
      onTap: () async {
        final choice = await _chooseSetting(
          context,
          title: strings.t('settings.appLanguage'),
          current: theme.language,
          options: languages.entries,
        );
        if (context.mounted && choice != null && choice != theme.language) {
          await theme.setLanguage(choice);
        }
      },
    );
  }
}

class _GeneralSettingsCard extends StatelessWidget {
  final AppController app;
  final void Function(BuildContext context, String title, Widget body) push;

  const _GeneralSettingsCard({required this.app, required this.push});

  @override
  Widget build(BuildContext context) {
    final strings = MicaLocalizations.of(context);
    return Card(
      child: Column(
        children: [
          _SettingsNavRow(
            icon: Icons.palette_outlined,
            title: strings.t('settings.appearance'),
            onTap: () => push(
              context,
              strings.t('settings.appearance'),
              const AppearanceSettingsBody(),
            ),
          ),
          const Divider(height: 1),
          _SettingsNavRow(
            icon: Icons.chat_bubble_outline,
            title: strings.t('settings.messageDisplay'),
            onTap: () => push(
              context,
              strings.t('settings.messageDisplay'),
              const MessageDisplayPage(),
            ),
          ),
          const Divider(height: 1),
          const ServerContactsSyncTile(),
          const Divider(height: 1),
          if (context.watch<ContactsService>().isSupported) ...[
            const ContactsMatchingTile(),
            const Divider(height: 1),
          ],
          _SmsSendingTile(app: app),
        ],
      ),
    );
  }
}

class _SmsSendingTile extends StatefulWidget {
  final AppController app;
  const _SmsSendingTile({required this.app});

  @override
  State<_SmsSendingTile> createState() => _SmsSendingTileState();
}

class _SmsSendingTileState extends State<_SmsSendingTile> {
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    // Pull the current server value when the screen opens (it is also fetched
    // on connect). Best-effort.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (widget.app.syncSettings == null) {
        widget.app.refreshSyncSettings();
      }
    });
  }

  Future<void> _toggle(bool value) async {
    setState(() => _busy = true);
    try {
      final ok = await widget.app.setAllowSmsSend(value);
      if (!mounted) return;
      if (!ok) {
        TopBanner.show(
          context,
          MicaLocalizations.of(context).t('settings.smsUpdateFailed'),
          kind: TopBannerKind.error,
        );
      }
    } on ApiException catch (error) {
      if (mounted) {
        TopBanner.show(
          context,
          error.localizedMessage(),
          kind: TopBannerKind.error,
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppController>();
    final strings = MicaLocalizations.of(context);
    final unreachable = app.syncSettings == null;
    return MicaGlassSwitchTile(
      secondary: _leadingIcon(Icons.sms_outlined),
      title: Text(strings.t('settings.allowSms')),
      subtitle: unreachable ? Text(strings.t('settings.smsUnavailable')) : null,
      value: app.allowSmsSend,
      onChanged: (_busy || unreachable) ? null : _toggle,
    );
  }
}

class _TestContactCard extends StatefulWidget {
  final AppController app;
  const _TestContactCard({required this.app});

  @override
  State<_TestContactCard> createState() => _TestContactCardState();
}

class _TestContactCardState extends State<_TestContactCard> {
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    // Pull the current server value when the screen opens so state stays in
    // sync if the test contact was toggled from Mac Companion.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      widget.app.refreshTestContact();
    });
  }

  Future<void> _toggle(bool value) async {
    setState(() => _busy = true);
    try {
      final ok = await widget.app.setTestContactEnabled(value);
      if (!mounted) return;
      if (!ok) {
        TopBanner.show(
          context,
          MicaLocalizations.of(context).t('settings.testContactUpdateFailed'),
          kind: TopBannerKind.error,
        );
      }
    } on ApiException catch (error) {
      if (mounted) {
        TopBanner.show(
          context,
          error.localizedMessage(),
          kind: TopBannerKind.error,
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppController>();
    final strings = MicaLocalizations.of(context);
    final unreachable = app.api == null || app.testContactEnabled == null;
    final enabled = app.testContactEnabled ?? false;
    return Card(
      child: MicaGlassSwitchTile(
        secondary: _leadingIcon(Icons.science_outlined),
        title: Text(strings.t('settings.testContactTitle')),
        subtitle: Text(
          unreachable
              ? strings.t('settings.testContactUnreachable')
              : strings.t('settings.testContactDesc'),
        ),
        value: enabled,
        onChanged: (_busy || unreachable) ? null : _toggle,
      ),
    );
  }
}

class _SettingsSubPage extends StatelessWidget {
  final String title;
  final Widget child;
  final List<Widget>? actions;

  const _SettingsSubPage({
    required this.title,
    required this.child,
    this.actions,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final theme = context.watch<ThemeController>();
    final glass = theme.useLiquidGlass;
    final miuix = theme.useMiuix && !isLinuxDesktop;
    final headerBg = glass
        ? liquidGlassHeaderColor(context)
        : theme.useLinuxTheme
        ? scheme.surface
        : MicaGoTheme.tintedHeaderSurface(scheme, inkWash: theme.useBlackWhite);
    final pageDecoration = glass
        ? liquidGlassPageDecoration(context)
        : BoxDecoration(
            color: theme.useLinuxTheme
                ? scheme.surface
                : MicaGoTheme.tintedPageSurface(
                    scheme,
                    inkWash: theme.useBlackWhite,
                  ),
          );
    if (miuix) {
      return MicaMiuixScaffold(
        containerColor: MiuixTheme.of(context).colors.surface,
        topBar: MicaMiuixSmallAppBar(
          title: title,
          navigationIcon: Navigator.of(context).canPop()
              ? MicaMiuixIconButton(
                  tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                  icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 20),
                  onPressed: () => Navigator.of(context).maybePop(),
                )
              : null,
          actions: actions,
        ),
        content: (contentPadding) => Padding(
          padding: EdgeInsets.only(top: contentPadding.top),
          child: child,
        ),
      );
    }
    if (glass && !isLinuxDesktop) {
      return MicaGlassScaffold(
        backgroundColor: liquidGlassHeaderColor(context),
        appBar: buildMicaGlassAppBar(
          leading: Navigator.of(context).canPop()
              ? MicaGlassNavButton(
                  tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                  icon: const Icon(CupertinoIcons.back),
                  onPressed: () => Navigator.of(context).maybePop(),
                )
              : null,
          title: Text(
            title,
            style: Theme.of(
              context,
            ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
          ),
          actions: actions,
        ),
        body: SafeArea(top: false, bottom: false, child: child),
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: Text(title),
        backgroundColor: headerBg,
        surfaceTintColor: Colors.transparent,
        actions: actions,
      ),
      body: DecoratedBox(
        decoration: BoxDecoration(color: headerBg),
        child: ClipRRect(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          child: DecoratedBox(
            decoration: pageDecoration,
            child: SafeArea(
              top: false,
              bottom: false,
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}

/// Hidden messages and synced chat visibility.
class _HiddenItemsCard extends StatefulWidget {
  final AppController app;
  const _HiddenItemsCard({required this.app});

  @override
  State<_HiddenItemsCard> createState() => _HiddenItemsCardState();
}

class _HiddenItemsCardState extends State<_HiddenItemsCard> {
  int _hiddenMessages = 0;
  int _hiddenChats = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _refresh());
    widget.app.chatPreferences.addListener(_refreshCounts);
  }

  @override
  void dispose() {
    widget.app.chatPreferences.removeListener(_refreshCounts);
    super.dispose();
  }

  Future<void> _refresh() async {
    await widget.app.chatPreferences.sync();
    await _refreshCounts();
  }

  Future<void> _refreshCounts() async {
    final m = await widget.app.hiddenMessageCount();
    final c = await widget.app.hiddenChatCount();
    if (!mounted) return;
    setState(() {
      _hiddenMessages = m;
      _hiddenChats = c;
    });
  }

  Future<void> _openMessages() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => HiddenMessagesPage(app: widget.app),
      ),
    );
    if (mounted) await _refresh();
  }

  Future<void> _openChats() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => HiddenChatsPage(app: widget.app)),
    );
    if (mounted) await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final strings = MicaLocalizations.of(context);
    return Card(
      child: Column(
        children: [
          _SettingsNavRow(
            icon: Icons.chat_bubble_outline,
            title: strings.t('settings.hiddenMessages'),
            subtitle: strings
                .t('settings.hiddenMessagesCount')
                .replaceAll('{n}', '$_hiddenMessages'),
            onTap: _openMessages,
          ),
          const Divider(height: 1),
          _SettingsNavRow(
            icon: Icons.forum_outlined,
            title: strings.t('settings.hiddenChats'),
            subtitle: strings
                .t('settings.hiddenChatsCount')
                .replaceAll('{n}', '$_hiddenChats'),
            onTap: _openChats,
          ),
          HiddenPreferenceStatus(
            preferences: widget.app.chatPreferences,
            showTopDivider: true,
          ),
        ],
      ),
    );
  }
}

/// One row of a hidden-items list, already resolved for display.
class _HiddenRow {
  final String guid;
  final IconData icon;
  final String title;
  final String subtitle;

  const _HiddenRow({
    required this.guid,
    required this.icon,
    required this.title,
    required this.subtitle,
  });
}

class HiddenMessagesPage extends StatelessWidget {
  final AppController app;
  const HiddenMessagesPage({super.key, required this.app});

  @override
  Widget build(BuildContext context) {
    final strings = MicaLocalizations.of(context);
    return _HiddenItemsPage<HiddenMessageRecord>(
      title: strings.t('settings.hiddenMessages'),
      countKey: 'settings.hiddenMessagesCount',
      emptyIcon: Icons.chat_bubble_outline,
      emptyKey: 'settings.noHiddenMessages',
      restoredKey: 'settings.releasedMessages',
      changes: app.messagePreferences,
      footer: HiddenPreferenceStatus(preferences: app.messagePreferences),
      load: app.hiddenMessages,
      restore: app.releaseHiddenMessages,
      rowOf: (context, item) {
        final chat = item.chat;
        final subtitle = [
          if (chat != null) chat.title,
          _hiddenMessageTime(context, item.message),
        ].where((s) => s.isNotEmpty).join(' · ');
        return _HiddenRow(
          guid: item.guid,
          icon: Icons.chat_bubble_outline,
          title: _hiddenMessageTitle(item.message),
          subtitle: subtitle.isEmpty ? item.guid : subtitle,
        );
      },
    );
  }
}

class HiddenChatsPage extends StatelessWidget {
  final AppController app;
  const HiddenChatsPage({super.key, required this.app});

  @override
  Widget build(BuildContext context) {
    final strings = MicaLocalizations.of(context);
    return _HiddenItemsPage<ChatSummary>(
      title: strings.t('settings.hiddenChats'),
      countKey: 'settings.hiddenChatsCount',
      emptyIcon: Icons.forum_outlined,
      emptyKey: 'settings.noHiddenChats',
      restoredKey: 'settings.releasedChats',
      changes: app.chatPreferences,
      footer: HiddenPreferenceStatus(
        preferences: app.chatPreferences,
        padding: const EdgeInsets.fromLTRB(4, 16, 4, 0),
      ),
      load: app.hiddenChats,
      restore: app.releaseHiddenChats,
      rowOf: (context, chat) => _HiddenRow(
        guid: chat.guid,
        icon: chat.isGroup ? Icons.groups_outlined : Icons.person_outline,
        title: chat.title,
        subtitle: chat.service.label,
      ),
    );
  }
}

class _HiddenItemsPage<T> extends StatefulWidget {
  final Listenable? changes;
  final Widget? footer;
  final String title;
  final String countKey;
  final IconData emptyIcon;
  final String emptyKey;
  final String restoredKey;
  final Future<List<T>> Function() load;
  final Future<int> Function(Set<String>) restore;
  final _HiddenRow Function(BuildContext, T) rowOf;

  const _HiddenItemsPage({
    super.key,
    this.changes,
    this.footer,
    required this.title,
    required this.countKey,
    required this.emptyIcon,
    required this.emptyKey,
    required this.restoredKey,
    required this.load,
    required this.restore,
    required this.rowOf,
  });

  @override
  State<_HiddenItemsPage<T>> createState() => _HiddenItemsPageState<T>();
}

class _HiddenItemsPageState<T> extends State<_HiddenItemsPage<T>> {
  var _items = const <_HiddenRow>[];
  final _selected = <String>{};
  bool _loading = true;
  bool _busy = false;
  bool _selectMode = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
    widget.changes?.addListener(_load);
  }

  @override
  void dispose() {
    widget.changes?.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    final items = await widget.load();
    if (!mounted) return;
    setState(() {
      _items = [for (final item in items) widget.rowOf(context, item)];
      _selected.removeWhere((guid) => !_items.any((e) => e.guid == guid));
      _loading = false;
      if (_items.isEmpty) _selectMode = false;
    });
  }

  Future<void> _restore(Iterable<String> guids) async {
    final ids = guids.where((g) => g.isNotEmpty).toSet();
    if (ids.isEmpty || _busy) return;
    setState(() => _busy = true);
    try {
      final n = await widget.restore(ids);
      if (!mounted) return;
      _selected.clear();
      await _load();
      if (mounted) _toastRestore(context, n, widget.restoredKey);
    } catch (_) {
      if (mounted) {
        TopBanner.show(
          context,
          MicaLocalizations.of(context).t('prefs.connect'),
          kind: TopBannerKind.error,
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _toggle(String guid) {
    setState(() {
      if (!_selected.add(guid)) _selected.remove(guid);
    });
  }

  void _toggleSelectAll() {
    setState(() {
      if (_selected.length == _items.length) {
        _selected.clear();
      } else {
        _selected.addAll(_items.map((e) => e.guid));
      }
    });
  }

  void _exitSelectMode() {
    setState(() {
      _selectMode = false;
      _selected.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final strings = MicaLocalizations.of(context);
    final glass = !isLinuxDesktop && maybeIsGlassTheme(context, listen: true);
    Widget actionButton({
      required String tooltip,
      required IconData icon,
      required VoidCallback? onPressed,
    }) {
      if (glass) {
        return MicaGlassNavButton(
          tooltip: tooltip,
          icon: Icon(icon),
          onPressed: onPressed,
        );
      }
      return IconButton(
        tooltip: tooltip,
        icon: Icon(icon),
        onPressed: onPressed,
      );
    }

    return _SettingsSubPage(
      title: widget.title,
      actions: [
        if (!_loading && _items.isNotEmpty)
          if (_selectMode) ...[
            actionButton(
              tooltip: strings.t('settings.selectAll'),
              icon: Icons.select_all,
              onPressed: _busy ? null : _toggleSelectAll,
            ),
            if (glass) const SizedBox(width: 6),
            actionButton(
              tooltip: strings.t('settings.cancel'),
              icon: Icons.close,
              onPressed: _busy ? null : _exitSelectMode,
            ),
          ] else
            actionButton(
              tooltip: strings.t('settings.select'),
              icon: Icons.checklist,
              onPressed: () => setState(() => _selectMode = true),
            ),
      ],
      child: _loading
          ? const Center(child: CircularProgressIndicator())
          : _items.isEmpty
          ? Column(
              children: [
                Expanded(
                  child: _HiddenEmptyState(
                    icon: widget.emptyIcon,
                    label: strings.t(widget.emptyKey),
                  ),
                ),
                if (widget.footer != null)
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      16,
                      0,
                      16,
                      16 + MediaQuery.paddingOf(context).bottom,
                    ),
                    child: widget.footer,
                  ),
              ],
            )
          : Column(
              children: [
                Expanded(
                  child: Builder(
                    builder: (bodyContext) => _list(bodyContext, strings),
                  ),
                ),
                if (_selectMode) _restoreBar(strings),
              ],
            ),
    );
  }

  Widget _list(BuildContext bodyContext, MicaLocalizations strings) {
    final topPad = !isLinuxDesktop && maybeIsGlassTheme(bodyContext, listen: true)
        ? micaGlassTopClearance(bodyContext, extra: 8)
        : 16.0;
    return ListView(
      padding: EdgeInsets.fromLTRB(
        16,
        topPad,
        16,
        16 + MediaQuery.paddingOf(bodyContext).bottom,
      ),
      children: [
        Text(
          strings.t(widget.countKey).replaceAll('{n}', '${_items.length}'),
          style: Theme.of(context).textTheme.titleSmall,
        ),
        const SizedBox(height: 8),
        Card(
          child: Column(
            children: [
              for (var i = 0; i < _items.length; i++) ...[
                if (i > 0) const Divider(height: 1),
                _tile(_items[i]),
              ],
            ],
          ),
        ),
        ?widget.footer,
      ],
    );
  }

  Widget _tile(_HiddenRow row) {
    final strings = MicaLocalizations.of(context);
    final selected = _selected.contains(row.guid);
    return ListTile(
      leading: _leadingIcon(row.icon),
      title: Text(row.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        row.subtitle,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: _selectMode
          ? Checkbox(
              value: selected,
              onChanged: _busy ? null : (_) => _toggle(row.guid),
            )
          : IconButton(
              tooltip: strings.t('settings.restoreSelected'),
              icon: const Icon(Icons.visibility_outlined),
              onPressed: _busy ? null : () => _restore([row.guid]),
            ),
      onTap: _busy
          ? null
          : () {
              if (_selectMode) {
                _toggle(row.guid);
              } else {
                // Tapping a row outside select mode starts a selection with it.
                setState(() {
                  _selectMode = true;
                  _selected.add(row.guid);
                });
              }
            },
    );
  }

  Widget _restoreBar(MicaLocalizations strings) {
    final label = _selected.isEmpty
        ? strings.t('settings.restoreSelected')
        : '${strings.t('settings.restoreSelected')} (${_selected.length})';
    final glass = !isLinuxDesktop && maybeIsGlassTheme(context, listen: true);
    final miuix = !isLinuxDesktop && maybeIsMiuixTheme(context, listen: true);
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
        child: SizedBox(
          width: double.infinity,
          child: glass
              ? MicaGlassButton(
                  prominent: true,
                  expand: true,
                  height: 48,
                  onPressed: _busy || _selected.isEmpty
                      ? null
                      : () => _restore(_selected),
                  icon: _busy
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(CupertinoIcons.arrow_counterclockwise),
                  label: label,
                )
              : miuix
              ? MicaMiuixButton(
                  primary: true,
                  expand: true,
                  minHeight: 48,
                  onPressed: _busy || _selected.isEmpty
                      ? null
                      : () => _restore(_selected),
                  icon: _busy
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.restore_rounded),
                  label: label,
                )
              : FilledButton.icon(
                  onPressed: _busy || _selected.isEmpty
                      ? null
                      : () => _restore(_selected),
                  icon: _busy
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.restore),
                  label: Text(label),
                ),
        ),
      ),
    );
  }
}

class _HiddenEmptyState extends StatelessWidget {
  final IconData icon;
  final String label;

  const _HiddenEmptyState({required this.icon, required this.label});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 42, color: scheme.onSurfaceVariant),
            const SizedBox(height: 12),
            Text(
              label,
              textAlign: TextAlign.center,
              style: Theme.of(
                context,
              ).textTheme.bodyLarge?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}

String _hiddenMessageTitle(MessageModel? message) {
  if (message == null) return MicaLocalizations.current.t('common.message');
  return displayText(message) ?? messagePreviewText(message);
}

String _hiddenMessageTime(BuildContext context, MessageModel? message) {
  final ts = message?.dateCreated;
  if (ts == null) return '';
  return threadTimestampLabel(
    DateTime.fromMillisecondsSinceEpoch(ts),
    now: DateTime.now(),
    use24h: MediaQuery.alwaysUse24HourFormatOf(context),
    locale: Localizations.maybeLocaleOf(context)?.toLanguageTag() ?? 'en',
  );
}

void _toastRestore(BuildContext context, int n, String key) {
  final strings = MicaLocalizations.of(context);
  final msg = n == 0
      ? strings.t('settings.nothingHidden')
      : strings.t(key).replaceAll('{n}', '$n');
  TopBanner.show(context, msg);
}

class _ChatBackgroundPicker extends StatefulWidget {
  final ThemeController theme;
  const _ChatBackgroundPicker({required this.theme});

  @override
  State<_ChatBackgroundPicker> createState() => _ChatBackgroundPickerState();
}

class _ChatBackgroundPickerState extends State<_ChatBackgroundPicker> {
  String? _checkedPath;
  bool _exists = false;
  int _checkGeneration = 0;

  @override
  void initState() {
    super.initState();
    _syncPathCheck(widget.theme.chatBackgroundPath);
  }

  @override
  void didUpdateWidget(covariant _ChatBackgroundPicker oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncPathCheck(widget.theme.chatBackgroundPath);
  }

  void _syncPathCheck(String? rawPath) {
    final path = (rawPath == null || rawPath.isEmpty) ? null : rawPath;
    if (path == _checkedPath) return;
    _checkedPath = path;
    final gen = ++_checkGeneration;
    if (path == null) {
      _exists = false;
      return;
    }
    _exists = true;
    unawaited(
      File(path).exists().then((found) {
        if (!mounted || gen != _checkGeneration || found == _exists) return;
        setState(() => _exists = found);
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = widget.theme;
    final path = theme.chatBackgroundPath;
    _syncPathCheck(path);
    final file = path == null || path.isEmpty ? null : File(path);
    final exists = file != null && _exists;
    final scheme = Theme.of(context).colorScheme;
    final strings = MicaLocalizations.of(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final useGlass = theme.useLiquidGlass && !isLinuxDesktop;
    final useMiuix = theme.useMiuix && !isLinuxDesktop;

    final defaultCanvas = useGlass
        ? liquidGlassChatCanvasColor(context)
        : (theme.useBlackWhite || theme.useLinuxTheme || useMiuix)
        ? scheme.surface
        : Color.alphaBlend(
            scheme.primary.withValues(alpha: isDark ? 0.08 : 0.05),
            scheme.surface,
          );
    final chatVeil = isDark
        ? Colors.black.withValues(alpha: 0.38)
        : Colors.white.withValues(alpha: 0.30);
    final incomingBg = exists
        ? (isDark
              ? const Color(0xFF2C2C2E).withValues(alpha: 0.90)
              : Colors.white.withValues(alpha: 0.92))
        : (useGlass
              ? (isDark ? const Color(0xFF2C2C2E) : const Color(0xFFE9E9EB))
              : scheme.surfaceContainerHighest);
    final incomingFg = exists
        ? (isDark ? Colors.white : const Color(0xFF1C1C1E))
        : scheme.onSurface;
    final outgoingBg = useGlass ? const Color(0xFF007AFF) : scheme.primary;
    final outgoingFg = useGlass ? Colors.white : scheme.onPrimary;
    final badgeBg = exists
        ? Colors.black.withValues(alpha: 0.48)
        : scheme.surfaceContainerHighest.withValues(alpha: 0.88);
    final badgeFg = exists ? Colors.white : scheme.onSurfaceVariant;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(18),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: exists
                ? () => _recrop(context, path!)
                : () => _pick(context),
            child: Ink(
              height: 176,
              decoration: BoxDecoration(
                color: defaultCanvas,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(
                  color: scheme.outlineVariant.withValues(alpha: 0.55),
                ),
              ),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (exists) ...[
                    Image.file(
                      file,
                      key: ValueKey<String>(path!),
                      fit: BoxFit.cover,
                      gaplessPlayback: true,
                      errorBuilder: (context, error, stackTrace) => Center(
                        child: Icon(
                          Icons.broken_image_outlined,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                    ColoredBox(color: chatVeil),
                  ],
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: badgeBg,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    exists
                                        ? Icons.wallpaper_outlined
                                        : Icons.palette_outlined,
                                    size: 13,
                                    color: badgeFg,
                                  ),
                                  const SizedBox(width: 5),
                                  Text(
                                    strings.t(
                                      exists
                                          ? 'settings.customBackground'
                                          : 'settings.defaultBackground',
                                    ),
                                    style: Theme.of(context)
                                        .textTheme
                                        .labelSmall
                                        ?.copyWith(
                                          color: badgeFg,
                                          fontWeight: FontWeight.w600,
                                        ),
                                  ),
                                ],
                              ),
                            ),
                            const Spacer(),
                            if (exists)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.52),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(
                                      Icons.crop,
                                      size: 13,
                                      color: Colors.white,
                                    ),
                                    const SizedBox(width: 4),
                                    Text(
                                      strings.t('settings.adjustCrop'),
                                      style: Theme.of(context)
                                          .textTheme
                                          .labelSmall
                                          ?.copyWith(
                                            color: Colors.white,
                                            fontWeight: FontWeight.w600,
                                          ),
                                    ),
                                  ],
                                ),
                              ),
                          ],
                        ),
                        const Spacer(),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 7,
                            ),
                            decoration: BoxDecoration(
                              color: incomingBg,
                              borderRadius: const BorderRadius.only(
                                topLeft: Radius.circular(16),
                                topRight: Radius.circular(16),
                                bottomRight: Radius.circular(16),
                                bottomLeft: Radius.circular(6),
                              ),
                            ),
                            child: Text(
                              strings.t('settings.bgPreviewIncoming'),
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(
                                    color: incomingFg,
                                    fontWeight: FontWeight.w500,
                                  ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Align(
                          alignment: Alignment.centerRight,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 7,
                            ),
                            decoration: BoxDecoration(
                              color: outgoingBg,
                              borderRadius: const BorderRadius.only(
                                topLeft: Radius.circular(16),
                                topRight: Radius.circular(16),
                                bottomLeft: Radius.circular(16),
                                bottomRight: Radius.circular(6),
                              ),
                            ),
                            child: Text(
                              strings.t('settings.bgPreviewOutgoing'),
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(
                                    color: outgoingFg,
                                    fontWeight: FontWeight.w500,
                                  ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        if (exists)
          _TwoActionRow(
            primary: useGlass
                ? MicaGlassButton(
                    prominent: true,
                    expand: true,
                    icon: const Icon(CupertinoIcons.photo),
                    label: strings.t('settings.changeImage'),
                    onPressed: () => _pick(context),
                  )
                : useMiuix
                ? MicaMiuixButton(
                    primary: true,
                    expand: true,
                    icon: const Icon(Icons.photo_library_outlined),
                    label: strings.t('settings.changeImage'),
                    onPressed: () => _pick(context),
                  )
                : FilledButton.icon(
                    onPressed: () => _pick(context),
                    icon: const Icon(Icons.photo_library_outlined),
                    label: Text(strings.t('settings.changeImage')),
                  ),
            secondary: useGlass
                ? MicaGlassButton(
                    destructive: true,
                    expand: true,
                    icon: const Icon(CupertinoIcons.trash),
                    label: strings.t('common.remove'),
                    onPressed: () => theme.clearChatBackground(),
                  )
                : useMiuix
                ? MicaMiuixButton(
                    destructive: true,
                    expand: true,
                    icon: const Icon(Icons.delete_outline),
                    label: strings.t('common.remove'),
                    onPressed: () => theme.clearChatBackground(),
                  )
                : OutlinedButton.icon(
                    onPressed: () => theme.clearChatBackground(),
                    icon: const Icon(Icons.delete_outline),
                    label: Text(strings.t('common.remove')),
                  ),
          )
        else
          SizedBox(
            width: double.infinity,
            child: useGlass
                ? MicaGlassButton(
                    prominent: true,
                    expand: true,
                    icon: const Icon(CupertinoIcons.photo),
                    label: strings.t('settings.chooseImage'),
                    onPressed: () => _pick(context),
                  )
                : useMiuix
                ? MicaMiuixButton(
                    primary: true,
                    expand: true,
                    icon: const Icon(Icons.photo_library_outlined),
                    label: strings.t('settings.chooseImage'),
                    onPressed: () => _pick(context),
                  )
                : FilledButton.icon(
                    onPressed: () => _pick(context),
                    icon: const Icon(Icons.photo_library_outlined),
                    label: Text(strings.t('settings.chooseImage')),
                  ),
          ),
      ],
    );
  }

  Future<void> _pick(BuildContext context) async {
    String? pickedPath;
    if (isLinuxDesktop) {
      final result = await FilePicker.platform.pickFiles(type: FileType.image);
      pickedPath = result?.files.singleOrNull?.path;
    } else {
      final image = await ImagePicker().pickImage(source: ImageSource.gallery);
      pickedPath = image?.path;
    }
    if (!context.mounted || pickedPath == null || pickedPath.isEmpty) return;
    await _cropAndSave(context, pickedPath);
  }

  Future<void> _recrop(BuildContext context, String imagePath) async {
    if (!await File(imagePath).exists()) return;
    if (!context.mounted) return;
    await _cropAndSave(context, imagePath);
  }

  Future<void> _cropAndSave(BuildContext context, String imagePath) async {
    final cropped = await ChatBackgroundCropScreen.open(context, imagePath);
    if (!context.mounted || cropped == null || cropped.isEmpty) return;
    try {
      await widget.theme.setChatBackgroundBytes(cropped);
      if (!context.mounted) return;
      TopBanner.show(
        context,
        MicaLocalizations.of(context).t('settings.backgroundUpdated'),
      );
    } catch (_) {
      if (!context.mounted) return;
      TopBanner.show(
        context,
        MicaLocalizations.of(context).t('chat.imageUnusable'),
      );
    }
  }
}

class AppearanceSettingsBody extends StatelessWidget {
  const AppearanceSettingsBody({super.key});

  @override
  Widget build(BuildContext context) {
    final activeTheme = context.watch<ThemeController>();
    final topPad = !isLinuxDesktop && activeTheme.useLiquidGlass
        ? micaGlassTopClearance(context, extra: 8)
        : 16.0;
    final horizontal = isLinuxDesktop
        ? ((MediaQuery.sizeOf(context).width - 820) / 2).clamp(
            16.0,
            double.infinity,
          )
        : 16.0;
    return ListView(
      padding: EdgeInsets.fromLTRB(
        horizontal,
        topPad,
        horizontal,
        16 + MediaQuery.paddingOf(context).bottom,
      ),
      children: [_AppearanceGroups(theme: activeTheme)],
    );
  }
}

class _AppearanceGroups extends StatelessWidget {
  final ThemeController theme;
  const _AppearanceGroups({required this.theme});

  @override
  Widget build(BuildContext context) {
    final strings = MicaLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final useGlass = theme.useLiquidGlass;
    final useMiuix = theme.useMiuix && !theme.useLinuxTheme;
    final textSize = strings.t('display.textSize');
    final textScaleLabel = '${(theme.textScale * 100).round()}%';
    Widget header(String key) => settingsSectionHeader(
      context,
      strings.t(key),
      miuix: useMiuix && !isLinuxDesktop,
      glass: useGlass && !isLinuxDesktop,
    );

    Widget segments<T extends Object>(
      T selected,
      Map<T, String> labels,
      ValueChanged<T> onChanged,
    ) {
      final items = [
        for (final entry in labels.entries)
          (value: entry.key, label: entry.value),
      ];
      if (useMiuix) {
        return MicaMiuixSegmentedControl<T>(
          items: items,
          selected: selected,
          onChanged: onChanged,
        );
      }
      if (useGlass) {
        return MicaGlassSegmentedControl<T>(
          items: items,
          selected: selected,
          onChanged: onChanged,
        );
      }
      return SegmentedButton<T>(
        segments: [
          for (final item in items)
            ButtonSegment(value: item.value, label: Text(item.label)),
        ],
        selected: {selected},
        onSelectionChanged: (values) => onChanged(values.single),
      );
    }

    Widget control(IconData icon, String label, Widget child) => Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              _leadingIcon(icon),
              const SizedBox(width: 16),
              Expanded(
                child: Text(
                  label,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          child,
        ],
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        header('settings.theme'),
        Card(
          child: Column(
            children: [
              control(
                Icons.brightness_6_outlined,
                strings.t('settings.defaultColor'),
                segments(theme.themeMode, {
                  ThemeMode.system: strings.t('settings.system'),
                  ThemeMode.light: strings.t('settings.light'),
                  ThemeMode.dark: strings.t('settings.dark'),
                }, theme.setThemeMode),
              ),
              const Divider(height: 1),
              control(
                Icons.layers_outlined,
                strings.t('settings.interfaceStyle'),
                segments(theme.themeStyle, {
                  AppThemeStyle.md3: strings.t('settings.themeMd3'),
                  AppThemeStyle.liquidGlass: strings.t('settings.themeIos'),
                  AppThemeStyle.miuix: strings.t('settings.themeMiuix'),
                }, theme.setThemeStyle),
              ),
            ],
          ),
        ),
        if (useGlass) ...[
          const SizedBox(height: 20),
          header('settings.glassEffects'),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    strings.t('settings.liquidGlassMaterial'),
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                  const SizedBox(height: 8),
                  MicaGlassSegmentedControl<GlassQuality>(
                    items: [
                      (
                        value: GlassQuality.premium,
                        label: strings.t('settings.glassPremium'),
                      ),
                      (
                        value: GlassQuality.standard,
                        label: strings.t('settings.glassStandard'),
                      ),
                      (
                        value: GlassQuality.minimal,
                        label: strings.t('settings.glassMinimal'),
                      ),
                    ],
                    selected: theme.liquidGlassQuality,
                    onChanged: theme.setLiquidGlassQuality,
                  ),
                  const SizedBox(height: 14),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        strings.t('settings.liquidGlassOpacity'),
                        style: Theme.of(context).textTheme.labelLarge,
                      ),
                      Text(
                        '${(theme.liquidGlassOpacity * 100).round()}%',
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  _GlassBackgroundOpacitySlider(
                    value: theme.liquidGlassOpacity,
                    quality: theme.liquidGlassQuality,
                    activeColor: scheme.primary,
                    onChanged: (value) =>
                        theme.setLiquidGlassOpacity(value, save: false),
                    onChangeEnd: theme.setLiquidGlassOpacity,
                  ),
                ],
              ),
            ),
          ),
        ],
        const SizedBox(height: 20),
        header('settings.personalization'),
        Card(
          child: Column(
            children: [
              if (!useGlass && !useMiuix) ...[
                control(
                  Icons.palette_outlined,
                  strings.t('settings.color'),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final color in theme.availableColorChoices)
                        ChoiceChip(
                          selected: theme.colorChoice == color,
                          onSelected: (_) => theme.setColorChoice(color),
                          avatar: color == ThemeColorChoice.system
                              ? const Icon(Icons.auto_awesome, size: 16)
                              : CircleAvatar(
                                  radius: 8,
                                  backgroundColor: _seedFor(color),
                                ),
                          label: Text(_colorLabel(color, strings)),
                        ),
                    ],
                  ),
                ),
                const Divider(height: 1),
              ],
              control(
                Icons.wallpaper_outlined,
                strings.t('settings.chatBackground'),
                _ChatBackgroundPicker(theme: theme),
              ),
              if (!kIsWeb && Platform.isAndroid) ...[
                const Divider(height: 1),
                control(
                  Icons.apps_outlined,
                  strings.t('settings.appIcon'),
                  const LauncherIconPicker(showTitle: false),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 20),
        header('display.text'),
        Card(
          child: Column(
            children: [
              ListTile(
                leading: _leadingIcon(Icons.format_size_outlined),
                title: Text(textSize),
                trailing: Text(
                  textScaleLabel,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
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
                secondary: _leadingIcon(Icons.format_bold_outlined),
                title: Text(strings.t('display.boldText')),
                value: theme.boldText,
                onChanged: theme.setBoldText,
              ),
            ],
          ),
        ),
      ],
    );
  }

  Color _seedFor(ThemeColorChoice c) {
    switch (c) {
      case ThemeColorChoice.system:
      case ThemeColorChoice.micago:
        return MicaGoThemeSeed.value;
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

  String _colorLabel(ThemeColorChoice c, MicaLocalizations strings) {
    switch (c) {
      case ThemeColorChoice.system:
        return strings.t('themeColor.system');
      case ThemeColorChoice.micago:
        return strings.t('themeColor.micago');
      case ThemeColorChoice.bicao:
        return strings.t('themeColor.bicao');
      case ThemeColorChoice.wisteria:
        return strings.t('themeColor.wisteria');
      case ThemeColorChoice.citrus:
        return strings.t('themeColor.citrus');
      case ThemeColorChoice.blackWhite:
        return strings.t('themeColor.blackWhite');
      case ThemeColorChoice.paleGold:
        return strings.t('themeColor.paleGold');
      case ThemeColorChoice.wineRed:
        return strings.t('themeColor.wineRed');
      case ThemeColorChoice.blueGreen:
        return strings.t('themeColor.blueGreen');
      case ThemeColorChoice.indigo:
        return strings.t('themeColor.indigo');
      case ThemeColorChoice.dianthus:
        return strings.t('themeColor.dianthus');
      case ThemeColorChoice.witheredGrass:
        return strings.t('themeColor.witheredGrass');
      case ThemeColorChoice.amber:
        return strings.t('themeColor.amber');
      case ThemeColorChoice.liquidGlass:
        return strings.t('themeColor.liquidGlass');
      case ThemeColorChoice.linuxDesktop:
        return strings.t('themeColor.linuxDesktop');
    }
  }
}

/// Tiny indirection so the settings swatch can reference the brand seed without
/// importing the app theme here.
class MicaGoThemeSeed {
  static const Color value = Color(0xFF007AFF);
}

class _GlassBackgroundOpacitySlider extends StatefulWidget {
  final double value;
  final GlassQuality quality;
  final Color activeColor;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onChangeEnd;

  const _GlassBackgroundOpacitySlider({
    required this.value,
    required this.quality,
    required this.activeColor,
    required this.onChanged,
    required this.onChangeEnd,
  });

  @override
  State<_GlassBackgroundOpacitySlider> createState() =>
      _GlassBackgroundOpacitySliderState();
}

class _GlassBackgroundOpacitySliderState
    extends State<_GlassBackgroundOpacitySlider> {
  static const double _midNode = 0.50;
  static const double _snapThreshold = 0.025;
  bool _wasAtMidNode = false;

  @override
  void initState() {
    super.initState();
    _wasAtMidNode = (widget.value - _midNode).abs() < 0.005;
  }

  @override
  void didUpdateWidget(covariant _GlassBackgroundOpacitySlider oldWidget) {
    super.didUpdateWidget(oldWidget);
    _wasAtMidNode = (widget.value - _midNode).abs() < 0.005;
  }

  double _snapValue(double raw, {bool haptic = false}) {
    final clamped = raw.clamp(0.0, 1.0);
    if ((clamped - _midNode).abs() <= _snapThreshold) {
      if (haptic && !_wasAtMidNode) {
        unawaited(HapticFeedback.selectionClick());
      }
      _wasAtMidNode = true;
      return _midNode;
    }
    _wasAtMidNode = false;
    return clamped;
  }

  void _jumpTo(double target) {
    unawaited(HapticFeedback.selectionClick());
    _wasAtMidNode = (target - _midNode).abs() < 0.005;
    widget.onChanged(target);
    widget.onChangeEnd(target);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final clamped = widget.value.clamp(0.0, 1.0);
    final pct = (clamped * 100).round();
    final tickColor = clamped >= _midNode
        ? widget.activeColor.withValues(alpha: 0.72)
        : scheme.onSurfaceVariant.withValues(alpha: 0.35);

    Widget stopLabel(String label, double target, {Key? key}) {
      final selected = pct == (target * 100).round();
      return InkWell(
        key: key,
        borderRadius: BorderRadius.circular(8),
        onTap: () => _jumpTo(target),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          child: Text(
            label,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: selected ? widget.activeColor : scheme.onSurfaceVariant,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        ),
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Stack(
          alignment: Alignment.center,
          clipBehavior: Clip.none,
          children: [
            IgnorePointer(
              child: Container(
                key: const ValueKey('glass-opacity-mid-node'),
                width: 3,
                height: 16,
                decoration: BoxDecoration(
                  color: tickColor,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            GlassSlider(
              value: clamped,
              min: 0.0,
              max: 1.0,
              useOwnLayer: true,
              quality: widget.quality,
              activeColor: widget.activeColor,
              onChanged: (value) =>
                  widget.onChanged(_snapValue(value, haptic: true)),
              onChangeEnd: (value) => widget.onChangeEnd(_snapValue(value)),
            ),
          ],
        ),
        const SizedBox(height: 2),
        SizedBox(
          height: 22,
          child: Stack(
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: stopLabel(
                  '0%',
                  0.0,
                  key: const ValueKey('glass-opacity-stop-0'),
                ),
              ),
              Align(
                alignment: Alignment.center,
                child: stopLabel(
                  '50%',
                  0.50,
                  key: const ValueKey('glass-opacity-stop-50'),
                ),
              ),
              Align(
                alignment: Alignment.centerRight,
                child: stopLabel(
                  '100%',
                  1.0,
                  key: const ValueKey('glass-opacity-stop-100'),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _AboutBody extends StatefulWidget {
  const _AboutBody();

  @override
  State<_AboutBody> createState() => _AboutBodyState();
}

class _AboutBodyState extends State<_AboutBody> {
  static const _repository = 'https://github.com/cinmou/micaGO';
  static const int _debugUnlockTaps = 7;

  int _versionTapCount = 0;

  /// Shows the outcome of the last check; tapping runs a new one or opens the
  /// update details dialog when a newer build is already known.
  String _updateValueLabel(AppController app, MicaLocalizations strings) {
    if (app.checkingUpdate) return strings.t('settings.updateChecking');
    final result = app.latestUpdateCheck;
    if (result == null) return strings.t('settings.updateCheckNow');
    switch (result.status) {
      case UpdateCheckStatus.updateAvailable:
        final version = result.latestVersion ?? '';
        if (app.skippedUpdateVersion == version && version.isNotEmpty) {
          return strings
              .t('settings.updateSkippedHint')
              .replaceAll('{version}', version);
        }
        return strings
            .t('settings.updateAvailable')
            .replaceAll('{version}', version);
      case UpdateCheckStatus.upToDate:
        return strings.t('settings.updateUpToDate');
      case UpdateCheckStatus.unknown:
        return strings.t('settings.updateUnknown');
    }
  }

  Future<void> _runUpdateCheck() async {
    final app = context.read<AppController>();
    final result = await app.checkForUpdates(manual: true);
    if (!mounted) return;
    if (result.isUpdateAvailable) {
      await showAppUpdateDialog(context, app, result: result);
    }
  }

  // C61: developer mode lives on (and is persisted by) the AppController, so
  // it survives leaving Settings and app restarts.
  bool get _debugUnlocked => context.read<AppController>().developerModeEnabled;

  @override
  Widget build(BuildContext context) {
    final strings = MicaLocalizations.of(context);
    // Rebuild when developer mode or update check state changes.
    final app = context.watch<AppController>();
    final topPad = !isLinuxDesktop && maybeIsGlassTheme(context, listen: true)
        ? micaGlassTopClearance(context, extra: 8)
        : 16.0;
    return ListView(
      padding: EdgeInsets.fromLTRB(
        16,
        topPad,
        16,
        16 + MediaQuery.paddingOf(context).bottom,
      ),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
            child: Column(
              children: [
                const _FloatingMicaGoLogo(),
                const SizedBox(height: 14),
                Text(
                  'micaGO',
                  style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 6),
                InkWell(
                  onTap: _handleVersionTap,
                  borderRadius: BorderRadius.circular(12),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    child: Text(
                      'v$kAppVersionDisplay Phlogopite',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        Card(
          child: Column(
            children: [
              _AboutInfoTile(
                leading: SizedBox(
                  width: 40,
                  child: Center(
                    child: Image.asset(
                      'lib/Assets/github.png',
                      width: 24,
                      height: 24,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                      excludeFromSemantics: true,
                    ),
                  ),
                ),
                title: 'GitHub',
                value: 'github.com/cinmou/micaGO',
                onTap: () => _openExternal(_repository),
              ),
              const Divider(height: 1),
              // C74: checks GitHub for a newer release and opens the unified
              // update dialog when a newer build is available.
              _AboutInfoTile(
                leading: _leadingIcon(Icons.system_update_alt_outlined),
                title: strings.t('settings.checkUpdates'),
                value: _updateValueLabel(app, strings),
                onTap: app.checkingUpdate ? null : _runUpdateCheck,
              ),
              if (app.latestUpdateCheck?.isUpdateAvailable == true) ...[
                const Divider(height: 1),
                if (!isLinuxDesktop && maybeIsMiuixTheme(context, listen: true))
                  MicaMiuixInfoRow(
                    leading: _leadingIcon(Icons.download_for_offline_outlined),
                    title: strings.t('settings.updateDialogTitle'),
                    summary: strings
                        .t('settings.updateVersionDiff')
                        .replaceAll('{current}', kAppVersion)
                        .replaceAll(
                          '{latest}',
                          app.latestUpdateCheck!.latestVersion ?? '',
                        ),
                    onClick: () => unawaited(
                      showAppUpdateDialog(
                        context,
                        app,
                        result: app.latestUpdateCheck,
                      ),
                    ),
                    endActions: [
                      MicaMiuixButton(
                        primary: true,
                        minHeight: 36,
                        insideMargin: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 6,
                        ),
                        label: strings.t('settings.updateView'),
                        onPressed: () => unawaited(
                          showAppUpdateDialog(
                            context,
                            app,
                            result: app.latestUpdateCheck,
                          ),
                        ),
                      ),
                    ],
                  )
                else
                  ListTile(
                    leading: _leadingIcon(Icons.download_for_offline_outlined),
                    title: Text(
                      strings.t('settings.updateDialogTitle'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text(
                      strings
                          .t('settings.updateVersionDiff')
                          .replaceAll('{current}', kAppVersion)
                          .replaceAll(
                            '{latest}',
                            app.latestUpdateCheck!.latestVersion ?? '',
                          ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onTap: () => unawaited(
                      showAppUpdateDialog(
                        context,
                        app,
                        result: app.latestUpdateCheck,
                      ),
                    ),
                    trailing:
                        !isLinuxDesktop &&
                            maybeIsGlassTheme(context, listen: true)
                        ? MicaGlassButton(
                            prominent: true,
                            height: 36,
                            padding: const EdgeInsets.symmetric(horizontal: 14),
                            label: strings.t('settings.updateView'),
                            onPressed: () => unawaited(
                              showAppUpdateDialog(
                                context,
                                app,
                                result: app.latestUpdateCheck,
                              ),
                            ),
                          )
                        : FilledButton.tonal(
                            // Override global filledButtonTheme minimumSize
                            // (Size.fromHeight(48) has infinite width) so
                            // ListTile.trailing stays compact instead of
                            // squeezing title/subtitle into single-char columns.
                            style: FilledButton.styleFrom(
                              minimumSize: const Size(0, 36),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                              ),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            onPressed: () => unawaited(
                              showAppUpdateDialog(
                                context,
                                app,
                                result: app.latestUpdateCheck,
                              ),
                            ),
                            child: Text(strings.t('settings.updateView')),
                          ),
                  ),
              ],
              const Divider(height: 1),
              MicaGlassSwitchTile(
                secondary: _leadingIcon(Icons.autorenew_rounded),
                title: Text(strings.t('settings.autoCheckUpdates')),
                subtitle: Text(strings.t('settings.autoCheckUpdatesSubtitle')),
                value: app.autoCheckUpdatesEnabled,
                onChanged: (enabled) =>
                    unawaited(app.setAutoCheckUpdatesEnabled(enabled)),
              ),
            ],
          ),
        ),
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 24),
          child: Text('Made with ❤️ for everyone.', textAlign: TextAlign.center),
        ),
      ],
    );
  }

  void _handleVersionTap() {
    if (_debugUnlocked) return;
    setState(() {
      if (_versionTapCount >= _debugUnlockTaps) {
        _versionTapCount = 0;
      }
      _versionTapCount++;
    });
    final remaining = _debugUnlockTaps - _versionTapCount;
    if (remaining <= 0) {
      unawaited(context.read<AppController>().setDeveloperModeEnabled(true));
      TopBanner.show(
        context,
        MicaLocalizations.of(context).t('settings.debugUnlocked'),
      );
      return;
    }
    if (remaining <= 3) {
      TopBanner.show(
        context,
        MicaLocalizations.of(
          context,
        ).t('settings.debugUnlockHint').replaceAll('{n}', '$remaining'),
      );
    }
  }

  Future<void> _openExternal(String url) async {
    final uri = Uri.parse(url);
    if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
      if (!mounted) return;
      TopBanner.show(
        context,
        MicaLocalizations.of(context).t('settings.openLinkFailed'),
        kind: TopBannerKind.error,
      );
    }
  }
}

class _FloatingMicaGoLogo extends StatefulWidget {
  const _FloatingMicaGoLogo();

  @override
  State<_FloatingMicaGoLogo> createState() => _FloatingMicaGoLogoState();
}

class _FloatingMicaGoLogoState extends State<_FloatingMicaGoLogo>
    with SingleTickerProviderStateMixin {
  static const double _logoSize = 104;
  static const double _scrollCancelDistance = 14;

  late final AnimationController _animController;
  ValueNotifier<bool>? _scrollingNotifier;

  bool _pressed = false;
  int? _activePointer;
  Offset? _pointerDownPosition;

  Offset _fromTilt = Offset.zero;
  Offset _targetTilt = Offset.zero;
  double _fromPress = 0;
  double _targetPress = 0;

  @override
  void initState() {
    super.initState();
    _animController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 180),
      value: 1,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final nextNotifier = Scrollable.maybeOf(context)?.position.isScrollingNotifier;
    if (!identical(_scrollingNotifier, nextNotifier)) {
      _scrollingNotifier?.removeListener(_onScrollStateChanged);
      _scrollingNotifier = nextNotifier;
      _scrollingNotifier?.addListener(_onScrollStateChanged);
    }
  }

  @override
  void dispose() {
    _scrollingNotifier?.removeListener(_onScrollStateChanged);
    _animController.dispose();
    super.dispose();
  }

  double get _curvedT => Curves.easeOutCubic.transform(_animController.value);

  Offset get _currentTilt =>
      Offset.lerp(_fromTilt, _targetTilt, _curvedT) ?? _targetTilt;

  double get _currentPress =>
      _fromPress + (_targetPress - _fromPress) * _curvedT;

  void _onScrollStateChanged() {
    if (_scrollingNotifier?.value == true && _pressed) {
      _deactivate();
    }
  }

  Offset _tiltFor(Offset localPosition) {
    final dx = (localPosition.dx - (_logoSize / 2)) / (_logoSize / 2);
    final dy = (localPosition.dy - (_logoSize / 2)) / (_logoSize / 2);
    return Offset(dy.clamp(-1.1, 1.1) * 0.16, -dx.clamp(-1.1, 1.1) * 0.16);
  }

  void _animateTo({
    required Offset tilt,
    required double press,
    required Duration duration,
  }) {
    _fromTilt = _currentTilt;
    _targetTilt = tilt;
    _fromPress = _currentPress;
    _targetPress = press;
    _animController.duration = duration;
    _animController.forward(from: 0);
  }

  void _onPointerDown(PointerDownEvent event) {
    if (_scrollingNotifier?.value == true) return;
    _activePointer = event.pointer;
    _pointerDownPosition = event.position;
    _pressed = true;
    _animateTo(
      tilt: _tiltFor(event.localPosition),
      press: 1,
      duration: const Duration(milliseconds: 140),
    );
  }

  void _onPointerMove(PointerMoveEvent event) {
    if (!_pressed || event.pointer != _activePointer) return;
    if (_scrollingNotifier?.value == true) {
      _deactivate();
      return;
    }
    final down = _pointerDownPosition;
    if (down != null) {
      final delta = event.position - down;
      // Yield cleanly when the user starts dragging vertically to scroll the
      // About page instead of fighting the ListView.
      if (delta.dy.abs() > _scrollCancelDistance &&
          delta.dy.abs() > delta.dx.abs() * 1.2) {
        _deactivate();
        return;
      }
    }
    _animateTo(
      tilt: _tiltFor(event.localPosition),
      press: 1,
      duration: const Duration(milliseconds: 90),
    );
  }

  void _onPointerUp(PointerUpEvent event) {
    if (event.pointer != _activePointer) return;
    _deactivate();
  }

  void _onPointerCancel(PointerCancelEvent event) {
    if (event.pointer != _activePointer) return;
    _deactivate();
  }

  void _deactivate() {
    _activePointer = null;
    _pointerDownPosition = null;
    if (!_pressed && _targetPress == 0 && _targetTilt == Offset.zero) return;
    _pressed = false;
    _animateTo(
      tilt: Offset.zero,
      press: 0,
      duration: const Duration(milliseconds: 220),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final logoChild = ClipRRect(
      borderRadius: BorderRadius.circular(24),
      child: Image.asset(
        'lib/Assets/launcher_icons/default.png',
        width: _logoSize,
        height: _logoSize,
        fit: BoxFit.cover,
      ),
    );
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _onPointerDown,
      onPointerMove: _onPointerMove,
      onPointerUp: _onPointerUp,
      onPointerCancel: _onPointerCancel,
      child: AnimatedBuilder(
        animation: _animController,
        child: logoChild,
        builder: (context, child) {
          final tilt = _currentTilt;
          final press = _currentPress;
          final scale = 1.0 - (0.03 * press);
          return Transform(
            alignment: Alignment.center,
            transform: Matrix4.identity()
              ..setEntry(3, 2, 0.001)
              ..rotateX(tilt.dx)
              ..rotateY(tilt.dy)
              ..scaleByDouble(scale, scale, scale, 1),
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(24),
                boxShadow: [
                  BoxShadow(
                    color: scheme.primary.withValues(
                      alpha: 0.14 + (0.08 * press),
                    ),
                    blurRadius: 18 - (4 * press),
                    offset: Offset(0, 10 - (4 * press)),
                  ),
                ],
              ),
              child: child,
            ),
          );
        },
      ),
    );
  }
}

class _AboutInfoTile extends StatelessWidget {
  final Widget leading;
  final String title;
  final String value;
  final VoidCallback? onTap;

  const _AboutInfoTile({
    required this.leading,
    required this.title,
    required this.value,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    if (!isLinuxDesktop && maybeIsMiuixTheme(context, listen: true)) {
      return MicaMiuixInfoRow(
        leading: leading,
        title: title,
        summary: value,
        onClick: onTap,
      );
    }
    return ListTile(
      leading: leading,
      title: Text(title),
      subtitle: Text(value),
      onTap: onTap,
    );
  }
}
