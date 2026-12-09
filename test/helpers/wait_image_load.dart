import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// 사진은 비동기로 읽는다(파일 → MediaStore → 백업 사본). 테스트 환경에는 MediaStore·권한
/// 채널이 없어 응답이 오지 않으므로, 가짜 응답(사진 없음·권한 허용)을 등록한다.
void mockImageChannels() {
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(
      const MethodChannel('com.sgchoisg.nakkda/saf'), (_) async => null);
  messenger.setMockMethodCallHandler(
      const MethodChannel('flutter.baseflow.com/permissions/methods'),
      (_) async => 1); // granted → 권한 안내 팝업 없음
}

/// 로딩 표시가 끝날 때까지 몇 프레임 진행한다.
Future<void> waitImageLoad(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 50));
    if (find.byType(CircularProgressIndicator).evaluate().isEmpty) return;
  }
}
