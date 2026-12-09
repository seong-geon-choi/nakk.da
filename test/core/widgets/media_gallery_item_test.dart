import 'package:flutter_test/flutter_test.dart';
import 'package:nakkda/core/widgets/media_gallery_screen.dart';

void main() {
  test('사진 경로가 있으면 사진 항목', () {
    final m = MediaGalleryItem.fromPaths('/a.jpg', null)!;
    expect((m.path, m.isVideo), ('/a.jpg', false));
  });

  test('영상만 있으면 영상 항목', () {
    final m = MediaGalleryItem.fromPaths(null, '/b.mp4')!;
    expect((m.path, m.isVideo), ('/b.mp4', true));
  });

  test('둘 다 있으면 사진 우선, 둘 다 없으면 null', () {
    expect(MediaGalleryItem.fromPaths('/a.jpg', '/b.mp4')!.isVideo, false);
    expect(MediaGalleryItem.fromPaths(null, null), isNull);
  });
}
