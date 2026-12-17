import 'package:flutter_test/flutter_test.dart';
import 'package:nakkda/features/map/domain/compass_shake.dart';

void main() {
  final t0 = DateTime(2026, 12, 16, 18);
  DateTime at(int ms) => t0.add(Duration(milliseconds: ms));

  test('3초 안에 방향이 크게 오가면 흔들기로 본다', () {
    final d = CompassShakeDetector();
    var shaking = false;
    // 0.1초마다 ±60°씩 오가기(8자 흔들기)
    for (var i = 0; i < 10; i++) {
      shaking = d.feed(at(i * 100), i.isEven ? 0 : 60);
    }
    expect(shaking, isTrue);
  });

  test('천천히 돌아서는 것은 흔들기가 아니다', () {
    final d = CompassShakeDetector();
    var shaking = false;
    // 1초에 30°씩 한 방향으로 돌기
    for (var i = 0; i < 12; i++) {
      shaking = d.feed(at(i * 1000), i * 30.0);
    }
    expect(shaking, isFalse);
  });

  test('359°↔1° 경계는 2°로 센다', () {
    final d = CompassShakeDetector(thresholdDeg: 10);
    for (var i = 0; i < 4; i++) {
      d.feed(at(i * 100), i.isEven ? 359 : 1);
    }
    expect(d.feed(at(400), 359), isFalse); // 2° × 4 = 8° < 10°
  });
}
