import 'dart:io';

import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';

/// 테스트용 기기 저장소 경로. 기본 구현은 Android에서만 동작해 테스트에서 예외가 난다.
class FakePathProvider extends PathProviderPlatform
    with MockPlatformInterfaceMixin {
  final String root = Directory.systemTemp.path;

  @override
  Future<String?> getTemporaryPath() async => '$root/tmp';
  @override
  Future<String?> getApplicationDocumentsPath() async => '$root/docs';
  @override
  Future<String?> getApplicationSupportPath() async => '$root/support';
  @override
  Future<String?> getExternalStoragePath() async =>
      '$root/storage/emulated/0/Android/data/test/files';
}

/// 테스트 시작 시 호출: path_provider를 가짜로 바꾼다.
void useFakePathProvider() => PathProviderPlatform.instance = FakePathProvider();
