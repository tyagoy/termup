import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:termup/video_drawer.dart';

void main() {
  test('recognizes video file extensions', () {
    expect(isVideoFile('movie.mp4'), isTrue);
    expect(isVideoFile('CLIP.MKV'), isTrue);
    expect(isVideoFile('archive.webm'), isTrue);
    expect(isVideoFile('clip.m2ts'), isTrue);
    expect(isVideoFile('notes.md'), isFalse);
    expect(isVideoFile('script.ts'), isFalse);
    expect(isVideoFile('photo.png'), isFalse);
  });

  testWidgets('renders full width and explains the remote limitation', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: VideoDrawer(
            title: 'clip.mp4',
            path: '/tmp/clip.mp4',
            remote: true,
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('clip.mp4'), findsOneWidget);
    expect(find.textContaining('SSH'), findsOneWidget);
    expect(tester.getSize(find.byType(VideoDrawer)).width, 800);
  });
}
