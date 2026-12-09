import 'package:flutter_test/flutter_test.dart';
import 'package:nakkda/core/services/app_channels.dart';

/// 채널 이름은 네이티브(MainActivity.kt 등)와 짝이 맞아야 한다. 바뀌면 기능이 조용히 멈춘다.
void main() {
  test('공용 채널 이름이 네이티브와 같다', () {
    expect(AppChannels.tracking.name, 'com.sgchoisg.nakkda/tracking');
    expect(AppChannels.media.name, 'com.sgchoisg.nakkda/media');
    expect(AppChannels.accessibility.name, 'com.sgchoisg.nakkda/accessibility');
    expect(AppChannels.cameraLock.name, 'nakkda/cameraLock');
  });
}
