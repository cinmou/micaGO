import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';

import '../core/app_controller.dart';
import '../features/connection/connection_screen.dart';
import '../features/home/home_screen.dart';
import '../features/home/connection_notice_host.dart';
import '../features/pairing/qr_pairing_screen.dart';
import '../features/settings/settings_screen.dart';

final RouteObserver<PageRoute<dynamic>> appRouteObserver =
    RouteObserver<PageRoute<dynamic>>();

/// Route names/paths for the app.
class Routes {
  Routes._();
  static const connection = '/connection';
  static const pair = '/pair';
  static const home = '/home';
  static const settings = '/settings';
}

/// Builds the app router. Guards send the user to the connection/pairing
/// screens until a complete profile exists; both stay reachable for editing.
GoRouter createRouter(AppController app, {bool settingsOnly = false}) {
  return GoRouter(
    observers: [appRouteObserver],
    initialLocation: settingsOnly
        ? Routes.settings
        : app.hasProfile
        ? Routes.home
        : Routes.connection,
    refreshListenable: _RouterRefreshListenable(app),
    redirect: (context, state) {
      final loc = state.matchedLocation;
      // Editing the connection in this window returns to its settings view.
      if (settingsOnly && loc == Routes.home) return Routes.settings;
      // Wait until persisted state is loaded to avoid a flash of the wrong page.
      if (!app.bootstrapped && !app.tokenRejected.value) return null;
      final onboarding = loc == Routes.connection || loc == Routes.pair;
      if (!app.hasProfile && !onboarding) {
        return Routes.connection;
      }
      return null;
    },
    routes: [
      ShellRoute(
        builder: (context, state, child) => _ShellNavigationBackBridge(
          child: settingsOnly ? child : ConnectionNoticeHost(child: child),
        ),
        routes: [
          if (settingsOnly)
            GoRoute(
              path: Routes.settings,
              builder: (context, state) =>
                  const SettingsScreen(separateWindow: true),
            ),
          GoRoute(
            path: Routes.connection,
            builder: (context, state) => const ConnectionScreen(),
          ),
          GoRoute(
            path: Routes.pair,
            builder: (context, state) => const QrPairingScreen(),
          ),
          GoRoute(
            path: Routes.home,
            builder: (context, state) => const HomeShell(),
          ),
        ],
      ),
    ],
  );
}

/// Mirrors nested [ShellRoute] navigator pop capability onto the shell's root
/// route so popping a root-navigator modal (e.g. [showAppDialog]) does not
/// dispatch `NavigationNotification(canHandlePop: false)` and tell Android's
/// predictive back gesture to exit the app while sub-pages remain open.
class _ShellNavigationBackBridge extends StatefulWidget {
  final Widget child;

  const _ShellNavigationBackBridge({required this.child});

  @override
  State<_ShellNavigationBackBridge> createState() =>
      _ShellNavigationBackBridgeState();
}

class _ShellNavigationBackBridgeState
    extends State<_ShellNavigationBackBridge> {
  bool _shellCanHandlePop = false;

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_shellCanHandlePop,
      child: NotificationListener<NavigationNotification>(
        onNotification: (notification) {
          if (notification.canHandlePop != _shellCanHandlePop) {
            setState(() => _shellCanHandlePop = notification.canHandlePop);
          }
          return false;
        },
        child: widget.child,
      ),
    );
  }
}

/// Narrow [Listenable] for [GoRouter.refreshListenable]: notifies only when
/// redirect-relevant routing state (`bootstrapped`, `hasProfile`, or
/// `tokenRejected`) changes, avoiding router re-evaluation on every unrelated
/// [AppController] update. Attaches/detaches lazily as listeners come and go so
/// disposing the [GoRouter] leaves no subscriptions behind.
class _RouterRefreshListenable extends ChangeNotifier {
  final AppController _app;
  bool _attached = false;
  late bool _bootstrapped = _app.bootstrapped;
  late bool _hasProfile = _app.hasProfile;
  late bool _tokenRejected = _app.tokenRejected.value;

  _RouterRefreshListenable(this._app);

  void _sync() {
    final bootstrapped = _app.bootstrapped;
    final hasProfile = _app.hasProfile;
    final tokenRejected = _app.tokenRejected.value;
    if (bootstrapped == _bootstrapped &&
        hasProfile == _hasProfile &&
        tokenRejected == _tokenRejected) {
      return;
    }
    _bootstrapped = bootstrapped;
    _hasProfile = hasProfile;
    _tokenRejected = tokenRejected;
    notifyListeners();
  }

  @override
  void addListener(VoidCallback listener) {
    super.addListener(listener);
    if (!_attached) {
      _attached = true;
      _bootstrapped = _app.bootstrapped;
      _hasProfile = _app.hasProfile;
      _tokenRejected = _app.tokenRejected.value;
      _app.addListener(_sync);
      _app.tokenRejected.addListener(_sync);
    }
  }

  @override
  void removeListener(VoidCallback listener) {
    super.removeListener(listener);
    if (_attached && !hasListeners) {
      _attached = false;
      _app.removeListener(_sync);
      _app.tokenRejected.removeListener(_sync);
    }
  }

  @override
  void dispose() {
    if (_attached) {
      _attached = false;
      _app.removeListener(_sync);
      _app.tokenRejected.removeListener(_sync);
    }
    super.dispose();
  }
}
