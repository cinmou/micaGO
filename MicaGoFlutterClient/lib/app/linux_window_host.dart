import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../core/app_controller.dart';
import '../core/network/api_client.dart';
import '../core/platform/linux_desktop.dart';
import '../features/chats/models/message_model.dart';

class LinuxMediaRequest {
  final ApiClient api;
  final List<AttachmentModel> images;
  final int initialIndex;
  final int revision;

  const LinuxMediaRequest({
    required this.api,
    required this.images,
    required this.initialIndex,
    required this.revision,
  });
}

/// Coordinates the independent Linux GTK media viewer window with
/// [LinuxWindowHost].
class LinuxMediaWindow {
  LinuxMediaWindow._();

  static final ValueNotifier<LinuxMediaRequest?> current =
      ValueNotifier<LinuxMediaRequest?>(null);
  static final ValueNotifier<int?> viewId = ValueNotifier<int?>(null);
  static int _revision = 0;

  static Future<bool> open({
    required ApiClient api,
    required List<AttachmentModel> images,
    int initialIndex = 0,
  }) async {
    if (!isLinuxDesktop || images.isEmpty) return false;
    final clamped = initialIndex.clamp(0, images.length - 1);
    final title = formatTitle(images, clamped);
    current.value = LinuxMediaRequest(
      api: api,
      images: List<AttachmentModel>.unmodifiable(images),
      initialIndex: clamped,
      revision: ++_revision,
    );
    try {
      final id = await LinuxDesktop.openMedia(title);
      if (id == null || id < 0) return false;
      viewId.value = id;
      return true;
    } catch (_) {
      return false;
    }
  }

  static String formatTitle(List<AttachmentModel> images, int index) {
    final name = images[index].displayName;
    if (images.length > 1) {
      return '$name (${index + 1} / ${images.length}) — micaGO';
    }
    return '$name — micaGO';
  }

  static void handleClosed() {
    viewId.value = null;
    current.value = null;
  }

  static Future<void> close() async {
    handleClosed();
    try {
      await LinuxDesktop.closeMedia();
    } catch (_) {}
  }
}

/// Native Linux windows share one engine and the same application controllers.
class LinuxWindowHost extends StatefulWidget {
  const LinuxWindowHost({
    super.key,
    required this.controller,
    required this.mainApp,
    required this.settingsApp,
    this.mediaApp,
  });

  final AppController controller;
  final Widget mainApp;
  final Widget settingsApp;
  final Widget? mediaApp;

  @override
  State<LinuxWindowHost> createState() => _LinuxWindowHostState();
}

class _LinuxWindowHostState extends State<LinuxWindowHost>
    with WidgetsBindingObserver {
  int? _focusedViewId;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    LinuxDesktop.attachWindowFocusHandler(
      _handleWindowFocus,
      onViewShown: _handleViewShown,
      onMediaClosed: _handleMediaClosed,
    );
    LinuxMediaWindow.viewId.addListener(_onMediaViewChanged);
    widget.controller.addListener(_checkSession);
  }

  void _onMediaViewChanged() {
    if (mounted) setState(() {});
  }

  void _handleMediaClosed() {
    LinuxMediaWindow.handleClosed();
    if (mounted) setState(() {});
  }

  void _handleViewShown(int viewId) {
    if (!mounted ||
        !ui.PlatformDispatcher.instance.views.any(
          (view) => view.viewId == viewId,
        )) {
      return;
    }
    final binding = WidgetsBinding.instance;
    if (binding.lifecycleState == AppLifecycleState.hidden ||
        binding.lifecycleState == AppLifecycleState.paused) {
      binding.handleAppLifecycleStateChanged(
        _focusedViewId == viewId
            ? AppLifecycleState.resumed
            : AppLifecycleState.inactive,
      );
    }
    binding.scheduleForcedFrame();
  }

  void _handleWindowFocus(ui.ViewFocusEvent event) {
    if (event.state == ui.ViewFocusState.focused) {
      _focusedViewId = event.viewId;
    } else if (_focusedViewId == event.viewId) {
      _focusedViewId = null;
    }
    final binding = WidgetsBinding.instance;
    binding.handleViewFocusChanged(event);
    if (_focusedViewId != null) {
      scheduleMicrotask(_restoreFocusedView);
    } else if (binding.lifecycleState == AppLifecycleState.resumed) {
      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    }
  }

  // The Linux embedder's lifecycle monitor follows the main GTK window. Keep
  // the app active while the settings window owns focus, and restore its scope.
  void _restoreFocusedView() {
    final viewId = _focusedViewId;
    if (!mounted ||
        viewId == null ||
        !ui.PlatformDispatcher.instance.views.any(
          (view) => view.viewId == viewId,
        )) {
      return;
    }
    final binding = WidgetsBinding.instance;
    if (binding.lifecycleState != AppLifecycleState.resumed) {
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    }
    binding.handleViewFocusChanged(
      ui.ViewFocusEvent(
        viewId: viewId,
        state: ui.ViewFocusState.focused,
        direction: ui.ViewFocusDirection.undefined,
      ),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed && _focusedViewId != null) {
      scheduleMicrotask(_restoreFocusedView);
    }
  }

  void _checkSession() {
    if (widget.controller.hasProfile &&
        !widget.controller.tokenRejected.value) {
      return;
    }
    if (ui.PlatformDispatcher.instance.views.length > 1) {
      unawaited(LinuxDesktop.closeSettings());
      unawaited(LinuxMediaWindow.close());
    }
  }

  @override
  void didChangeMetrics() {
    if (!ui.PlatformDispatcher.instance.views.any(
      (view) => view.viewId == _focusedViewId,
    )) {
      _focusedViewId = null;
    }
    final mediaId = LinuxMediaWindow.viewId.value;
    if (mediaId != null &&
        !ui.PlatformDispatcher.instance.views.any(
          (view) => view.viewId == mediaId,
        )) {
      LinuxMediaWindow.handleClosed();
    }
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    LinuxDesktop.detachWindowFocusHandler();
    LinuxMediaWindow.viewId.removeListener(_onMediaViewChanged);
    widget.controller.removeListener(_checkSession);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dispatcher = ui.PlatformDispatcher.instance;
    final mediaViewId = LinuxMediaWindow.viewId.value;
    return ViewCollection(
      views: [
        for (final view in dispatcher.views)
          View(
            key: ValueKey(view.viewId),
            view: view,
            child: view.viewId == dispatcher.implicitView?.viewId
                ? widget.mainApp
                : (widget.mediaApp != null && view.viewId == mediaViewId)
                ? widget.mediaApp!
                : widget.settingsApp,
          ),
      ],
    );
  }
}
