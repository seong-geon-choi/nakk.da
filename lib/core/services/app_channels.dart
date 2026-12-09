import 'package:flutter/services.dart';

/// 여러 파일이 함께 쓰는 네이티브 채널. 이름은 MainActivity.kt 등 네이티브 쪽과
/// 짝이 맞아야 하므로 바꾸지 말고 여기서만 선언한다.
abstract final class AppChannels {
  static const tracking = MethodChannel('com.sgchoisg.nakkda/tracking');
  static const media = MethodChannel('com.sgchoisg.nakkda/media');
  static const accessibility =
      MethodChannel('com.sgchoisg.nakkda/accessibility');
  static const cameraLock = MethodChannel('nakkda/cameraLock');
}
