import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mica_go/core/l10n/app_localizations.dart';
import 'package:mica_go/features/settings/chat_background_crop_screen.dart';

Future<ui.Image> _makeSolidImage(int width, int height) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(
    Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    Paint()..color = const Color(0xFF336699),
  );
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  picture.dispose();
  return image;
}

void main() {
  test('computeBackgroundCoverSize always covers the crop frame', () {
    final landscapeInPortrait = computeBackgroundCoverSize(
      const Size(2000, 1000),
      const Size(200, 400),
    );
    expect(landscapeInPortrait.width, closeTo(800, 0.001));
    expect(landscapeInPortrait.height, closeTo(400, 0.001));

    final portraitInLandscape = computeBackgroundCoverSize(
      const Size(1000, 2000),
      const Size(400, 200),
    );
    expect(portraitInLandscape.width, closeTo(400, 0.001));
    expect(portraitInLandscape.height, closeTo(800, 0.001));
  });

  test('computeBackgroundCropRect maps centered, panned, and zoomed crops', () {
    const imageSize = Size(2000, 1000);
    const frameSize = Size(200, 400);
    final cover = computeBackgroundCoverSize(imageSize, frameSize);

    final centered = computeBackgroundCropRect(
      imageSize: imageSize,
      frameSize: frameSize,
      transform: computeCenteredBackgroundTransform(cover, frameSize),
    );
    expect(centered.left, closeTo(750, 0.5));
    expect(centered.top, closeTo(0, 0.5));
    expect(centered.width, closeTo(500, 0.5));
    expect(centered.height, closeTo(1000, 0.5));

    final pannedLeft = computeBackgroundCropRect(
      imageSize: imageSize,
      frameSize: frameSize,
      transform: Matrix4.identity(),
    );
    expect(pannedLeft.left, closeTo(0, 0.5));
    expect(pannedLeft.width, closeTo(500, 0.5));

    final zoomed = Matrix4.identity()
      ..translateByDouble(-700, -200, 0, 1)
      ..scaleByDouble(2, 2, 1, 1);
    final zoomedRect = computeBackgroundCropRect(
      imageSize: imageSize,
      frameSize: frameSize,
      transform: zoomed,
    );
    expect(zoomedRect.left, closeTo(875, 0.5));
    expect(zoomedRect.top, closeTo(250, 0.5));
    expect(zoomedRect.width, closeTo(250, 0.5));
    expect(zoomedRect.height, closeTo(500, 0.5));
  });

  test('computeBackgroundOutputSize caps long edge without upscaling', () {
    final small = computeBackgroundOutputSize(
      const Rect.fromLTWH(0, 0, 400, 800),
      maxLongEdge: 1920,
    );
    expect(small.width, 400);
    expect(small.height, 800);

    final large = computeBackgroundOutputSize(
      const Rect.fromLTWH(0, 0, 2000, 4000),
      maxLongEdge: 1920,
    );
    expect(large.width, 960);
    expect(large.height, 1920);
  });

  test('cropBackgroundImage exports cropped PNG with target aspect ratio', () async {
    final source = await _makeSolidImage(320, 160);
    try {
      const frameSize = Size(100, 200);
      final cover = computeBackgroundCoverSize(const Size(320, 160), frameSize);
      final bytes = await cropBackgroundImage(
        source,
        frameSize: frameSize,
        transform: computeCenteredBackgroundTransform(cover, frameSize),
      );
      expect(bytes, isNotNull);
      expect(bytes!.sublist(0, 4), [0x89, 0x50, 0x4E, 0x47]);

      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      expect(frame.image.width, 80);
      expect(frame.image.height, 160);
      frame.image.dispose();
      codec.dispose();
    } finally {
      source.dispose();
    }
  });

  testWidgets(
    'ChatBackgroundCropScreen renders loaded image and toggles bubbles',
    (tester) async {
      late ui.Image source;
      await tester.runAsync(() async {
        source = await _makeSolidImage(320, 160);
      });
      addTearDown(source.dispose);

      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: const [
            MicaLocalizations.delegate,
            DefaultMaterialLocalizations.delegate,
            DefaultWidgetsLocalizations.delegate,
          ],
          supportedLocales: const [Locale('en')],
          locale: const Locale('en'),
          home: ChatBackgroundCropScreen(
            imagePath: '/unused/sample.png',
            targetAspectRatio: 0.5,
            initialImage: source,
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Crop background'), findsOneWidget);
      expect(find.byType(InteractiveViewer), findsOneWidget);
      expect(find.text('Looks great!'), findsOneWidget);

      await tester.tap(find.text('Preview bubbles'));
      await tester.pump();
      expect(find.text('Looks great!'), findsNothing);
    },
  );
}
