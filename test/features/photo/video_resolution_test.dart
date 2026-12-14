import 'package:camera/camera.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nakkda/features/photo/domain/video_resolution.dart';

void main() {
  test('저장 값을 화질로(예전 값 그대로, 모르는 값은 720p)', () {
    expect(videoQualityFrom('720p').preset, ResolutionPreset.high);
    expect(videoQualityFrom('1080p').preset, ResolutionPreset.veryHigh);
    expect(videoQualityFrom('480p').fps, isNull);
    expect(videoQualityFrom('480p·15fps').fps, 15);
    expect(videoQualityFrom(null).label, '720p');
    expect(videoQualityFrom('4k').label, '720p');
  });

  test('버튼을 누르면 낮은 단계부터 차례로, 1080p 다음은 처음으로', () {
    var q = videoQualities.first;
    final seen = <String>[];
    for (var i = 0; i < 5; i++) {
      seen.add(q.label);
      q = nextVideoQuality(q);
    }
    expect(seen, ['480p·15fps', '480p', '720p', '1080p', '480p·15fps']);
  });
}
