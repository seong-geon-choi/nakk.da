import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nakkda/core/widgets/media_thumb.dart';
import 'package:nakkda/core/widgets/video_player_widget.dart';

import '../../helpers/wait_image_load.dart';

Widget _wrap(Widget w) => ProviderScope(
    child: MaterialApp(home: Scaffold(body: Center(child: w))));

void main() {
  setUp(mockImageChannels);

  testWidgets('크기를 주면 그 크기의 정사각형', (tester) async {
    await tester.pumpWidget(_wrap(const MediaThumb(
        path: '/none/a.jpg', isVideo: false, savePath: '', size: 60)));
    expect(tester.getSize(find.byType(MediaThumb)), const Size(60, 60));
  });

  testWidgets('영상은 영상 썸네일 위젯', (tester) async {
    await tester.pumpWidget(_wrap(const MediaThumb(
        path: '/none/b.mp4', isVideo: true, savePath: '', size: 60)));
    expect(find.byType(VideoPlayerWidget), findsOneWidget);
  });

  testWidgets('사진 경로가 없으면 깨진 그림 아이콘', (tester) async {
    await tester.pumpWidget(_wrap(const MediaThumb(
        path: '/none/a.jpg', isVideo: false, savePath: '', size: 60)));
    await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 200)));
    await tester.pump();
    expect(find.byIcon(Icons.broken_image), findsOneWidget);
  });
}
