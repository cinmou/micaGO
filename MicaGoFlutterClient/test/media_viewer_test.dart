import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mica_go/core/l10n/app_localizations.dart';
import 'package:mica_go/core/network/api_client.dart';
import 'package:mica_go/core/storage/media_cache.dart';
import 'package:mica_go/features/chats/media_viewer.dart';
import 'package:mica_go/features/chats/models/message_model.dart';

// 1x1 opaque PNG bytes so Image.memory decodes cleanly in widget tests.
final Uint8List _tinyPng = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

class _FakeMediaApi extends ApiClient {
  _FakeMediaApi() : super(baseUrl: 'https://relay.example', token: 't');

  @override
  Future<Uint8List> getAttachmentPreviewBytes(
    AttachmentModel attachment, {
    int? maxDim,
  }) async => _tinyPng;

  @override
  Future<Uint8List> getAttachmentBytes(String guid) async => _tinyPng;
}

Widget _wrapViewer(Widget child) => MaterialApp(
  localizationsDelegates: const [
    MicaLocalizations.delegate,
    DefaultMaterialLocalizations.delegate,
    DefaultWidgetsLocalizations.delegate,
  ],
  supportedLocales: const [Locale('en')],
  locale: const Locale('en'),
  home: child,
);

void main() {
  const images = [
    AttachmentModel(
      guid: 'att-img-1',
      transferName: 'photo-1.png',
      mimeType: 'image/png',
      downloadUrl: '/api/v1/attachments/att-img-1/download',
    ),
    AttachmentModel(
      guid: 'att-img-2',
      transferName: 'photo-2.png',
      mimeType: 'image/png',
      downloadUrl: '/api/v1/attachments/att-img-2/download',
    ),
  ];

  setUp(() {
    MediaCache.instance.clear();
  });

  testWidgets('supports two-finger pinch-to-zoom and pinch-out back to 1x', (
    tester,
  ) async {
    await tester.pumpWidget(
      _wrapViewer(MediaGalleryViewer(api: _FakeMediaApi(), images: images)),
    );
    await tester.pumpAndSettle();

    final viewerFinder = find.byType(InteractiveViewer);
    expect(viewerFinder, findsOneWidget);
    final controller = tester
        .widget<InteractiveViewer>(viewerFinder)
        .transformationController!;
    expect(controller.value.getMaxScaleOnAxis(), closeTo(1.0, 0.01));

    // Simulate two-finger pinch-out gesture.
    final center = tester.getCenter(viewerFinder);
    final g1 = await tester.startGesture(center + const Offset(-30, 0));
    final g2 = await tester.startGesture(center + const Offset(30, 0));
    await tester.pump();
    await g1.moveBy(const Offset(-90, 0));
    await g2.moveBy(const Offset(90, 0));
    await tester.pump();
    await g1.up();
    await g2.up();
    await tester.pumpAndSettle();

    expect(controller.value.getMaxScaleOnAxis(), greaterThan(1.5));

    // Simulate two-finger pinch-in back to 1x.
    final g3 = await tester.startGesture(center + const Offset(-140, 0));
    final g4 = await tester.startGesture(center + const Offset(140, 0));
    await tester.pump();
    await g3.moveBy(const Offset(110, 0));
    await g4.moveBy(const Offset(-110, 0));
    await tester.pump();
    await g3.up();
    await g4.up();
    await tester.pumpAndSettle();

    expect(controller.value.getMaxScaleOnAxis(), closeTo(1.0, 0.05));
  });

  testWidgets('supports double-tap zoom toggle and single-tap chrome toggle', (
    tester,
  ) async {
    await tester.pumpWidget(
      _wrapViewer(MediaGalleryViewer(api: _FakeMediaApi(), images: images)),
    );
    await tester.pumpAndSettle();

    final viewerFinder = find.byType(InteractiveViewer);
    final controller = tester
        .widget<InteractiveViewer>(viewerFinder)
        .transformationController!;
    final center = tester.getCenter(viewerFinder);

    // Single tap hides top chrome; second tap restores it.
    final chromeFinder = find.byKey(const ValueKey('media-viewer-chrome'));
    expect(tester.widget<AnimatedOpacity>(chromeFinder).opacity, 1.0);
    await tester.tapAt(center);
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(tester.widget<AnimatedOpacity>(chromeFinder).opacity, 0.0);

    await tester.tapAt(center);
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(tester.widget<AnimatedOpacity>(chromeFinder).opacity, 1.0);

    // Double-tap zooms to ~2.5x; another double-tap resets to 1x.
    await tester.tapAt(center);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tapAt(center);
    await tester.pumpAndSettle();
    expect(controller.value.getMaxScaleOnAxis(), greaterThan(2.0));

    await tester.tapAt(center);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tapAt(center);
    await tester.pumpAndSettle();
    expect(controller.value.getMaxScaleOnAxis(), closeTo(1.0, 0.02));
  });

  testWidgets(
    'supports horizontal swipe between images and vertical swipe to dismiss',
    (tester) async {
      await tester.pumpWidget(
        _wrapViewer(
          Builder(
            builder: (context) => TextButton(
              onPressed: () => MediaGalleryViewer.open(
                context,
                api: _FakeMediaApi(),
                images: images,
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.text('1 / 2'), findsOneWidget);

      // Horizontal swipe advances to second image.
      await tester.fling(
        find.byType(PageView),
        const Offset(-400, 0),
        1000,
      );
      await tester.pumpAndSettle();
      expect(find.text('2 / 2'), findsOneWidget);

      // Vertical swipe down dismisses viewer back to opener.
      await tester.fling(
        find.byType(PageView),
        const Offset(0, 260),
        1200,
      );
      await tester.pumpAndSettle();
      expect(find.byType(MediaGalleryViewer), findsNothing);
      expect(find.text('Open'), findsOneWidget);
    },
  );
}
