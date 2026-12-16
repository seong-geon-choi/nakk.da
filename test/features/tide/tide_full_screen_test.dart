import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nakkda/features/tide/data/tide_alarm_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('nakkda/tide_alarm');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('전체 화면 알림이 꺼져 있으면 false', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'canFullScreen') return false;
      return null;
    });
    expect(await TideAlarmService.canFullScreen(), isFalse);
  });

  test('네이티브가 답하지 않으면 묻지 않도록 true', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      throw PlatformException(code: 'x');
    });
    expect(await TideAlarmService.canFullScreen(), isTrue);
  });
}
