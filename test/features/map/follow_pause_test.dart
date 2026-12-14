import 'package:flutter_test/flutter_test.dart';
import 'package:nakkda/features/map/domain/follow_pause.dart';

void main() {
  final t0 = DateTime(2026, 12, 14, 9);

  test('손짓 전에는 바로 내 위치로 옮김', () {
    expect(FollowPause().canRecenter(t0), isTrue);
  });

  test('손짓 뒤 8초 동안은 멈추고, 지나면 다시 옮김', () {
    final f = FollowPause()..onGesture(t0);
    expect(f.canRecenter(t0.add(const Duration(seconds: 7))), isFalse);
    expect(f.canRecenter(t0.add(const Duration(seconds: 8))), isTrue);
  });

  test('계속 움직이면 마지막 손짓부터 다시 셈', () {
    final f = FollowPause()
      ..onGesture(t0)
      ..onGesture(t0.add(const Duration(seconds: 6)));
    expect(f.canRecenter(t0.add(const Duration(seconds: 10))), isFalse);
    expect(f.canRecenter(t0.add(const Duration(seconds: 14))), isTrue);
  });

  test('reset 하면 바로 옮김', () {
    final f = FollowPause()..onGesture(t0);
    f.reset();
    expect(f.canRecenter(t0), isTrue);
  });
}
