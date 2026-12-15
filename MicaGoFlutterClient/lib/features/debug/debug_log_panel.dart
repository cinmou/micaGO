import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/app_controller.dart';
import '../../core/l10n/app_localizations.dart';
import '../../core/ui/top_banner.dart';

/// Live connection diagnostics and the bounded realtime event log.
class DebugLogPanel extends StatefulWidget {
  final AppController app;
  const DebugLogPanel({super.key, required this.app});

  @override
  State<DebugLogPanel> createState() => _DebugLogPanelState();
}

class _DebugLogPanelState extends State<DebugLogPanel> {
  bool _busy = false;

  Future<void> _syncNow() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await widget.app.runDeltaSync(reason: 'debug-manual');
      if (mounted) {
        TopBanner.show(context, MicaLocalizations.of(context).t('debug.syncDone'));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _reconnect() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final ok = await widget.app.connectForeground(reason: 'debug-reconnect');
      if (mounted) {
        final strings = MicaLocalizations.of(context);
        TopBanner.show(
          context,
          ok
              ? strings.t('debug.reconnected')
              : strings.t('common.notConnectedServer'),
          kind: ok ? TopBannerKind.info : TopBannerKind.error,
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _copyLog() {
    final ws = widget.app.ws;
    final d = widget.app.realtimeDiagnostics;
    final lines = <String>[
      'micaGO realtime diagnostics',
      'WebSocket: ${ws.status.name}',
      'cursor: ${d.lastAppliedEventCursor ?? '—'}',
      'last event: ${_timestamp(d.lastEventAt)}',
      'last reconnect: ${_timestamp(d.lastReconnectAt)}',
      'catch-up cursor: ${d.lastCatchUpCursor ?? '—'} (count=${d.lastCatchUpResultCount})',
      'patched/reload: ${d.eventsPatchedDirectly}/${d.eventsForcedReload}',
      'chat reloads: ${d.chatListEventReloads}',
      'DB writes from realtime: ${d.localDbWrites}',
      'reconnects: ${d.reconnectCount}',
      '',
      for (final entry in ws.log.reversed)
        '${_timestamp(entry.at)}  ${entry.text}',
    ];
    Clipboard.setData(ClipboardData(text: lines.join('\n')));
    TopBanner.show(context, MicaLocalizations.of(context).t('debug.logCopied'));
  }

  @override
  Widget build(BuildContext context) {
    final app = widget.app;
    final ws = app.ws;
    final strings = MicaLocalizations.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([ws, app]),
      builder: (context, _) => ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('WebSocket: ${ws.status.name}'),
                  const SizedBox(height: 8),
                  _RealtimeDiagnostics(app: app),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.tonalIcon(
                        onPressed: (_busy || app.api == null) ? null : _syncNow,
                        icon: const Icon(Icons.sync, size: 18),
                        label: Text(strings.t('debug.syncNow')),
                      ),
                      OutlinedButton.icon(
                        onPressed: (_busy || !app.hasProfile) ? null : _reconnect,
                        icon: const Icon(Icons.refresh, size: 18),
                        label: Text(strings.t('debug.reconnect')),
                      ),
                      TextButton.icon(
                        onPressed: _copyLog,
                        icon: const Icon(Icons.copy, size: 18),
                        label: Text(strings.t('debug.copyLog')),
                      ),
                      TextButton.icon(
                        onPressed: ws.log.isEmpty ? null : ws.clearLog,
                        icon: const Icon(Icons.clear_all, size: 18),
                        label: Text(strings.t('debug.clearLog')),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          if (ws.log.isEmpty)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(strings.t('debug.noEvents')),
            ),
          for (final entry in ws.log.reversed)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3, horizontal: 8),
              child: SelectableText(
                '${_timestamp(entry.at)}  ${entry.text}',
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(fontFamily: 'monospace'),
              ),
            ),
        ],
      ),
    );
  }
}

class _RealtimeDiagnostics extends StatelessWidget {
  final AppController app;
  const _RealtimeDiagnostics({required this.app});

  @override
  Widget build(BuildContext context) {
    final d = app.realtimeDiagnostics;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: DefaultTextStyle(
        style:
            Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(fontFamily: 'monospace') ??
            const TextStyle(fontFamily: 'monospace', fontSize: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('cursor: ${d.lastAppliedEventCursor ?? '—'}'),
            Text('last event: ${_timestamp(d.lastEventAt)}'),
            Text('last reconnect: ${_timestamp(d.lastReconnectAt)}'),
            Text('catch-up cursor: ${d.lastCatchUpCursor ?? '—'}'),
            Text('catch-up count: ${d.lastCatchUpResultCount}'),
            Text(
              'patched/reload: ${d.eventsPatchedDirectly}/${d.eventsForcedReload}',
            ),
            Text('chat reloads: ${d.chatListEventReloads}'),
            Text(
              'dropped missing chat/malformed: '
              '${d.droppedMissingChatGuid}/${d.droppedMalformedEvents}',
            ),
            Text('DB writes from realtime: ${d.localDbWrites}'),
            Text(
              'reconnects: ${d.reconnectCount}'
              '${app.realtimeCatchingUp ? ' (catching up)' : ''}',
            ),
          ],
        ),
      ),
    );
  }
}

String _timestamp(DateTime? time) {
  if (time == null) return '—';
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(time.hour)}:${two(time.minute)}:${two(time.second)}';
}
