import 'package:flutter_test/flutter_test.dart';
import 'package:nakkda/features/map/domain/speed_meter.dart';

void main() {
  final t0 = DateTime(2026, 12, 8, 9);
  DateTime t(int s) => t0.add(Duration(seconds: s));

  test('GPS 속도가 있으면 그대로 km/h로 (평활)', () {
    final m = SpeedMeter();
    expect(m.add(time: t(0), lat: 37, lng: 127, accuracyM: 5,
        speedMps: 10, speedAccuracyMps: 0.5), closeTo(36, 0.01));
    // 20 m/s(72) 들어오면 절반만 따라감 → 54
    expect(m.add(time: t(1), lat: 37, lng: 127, accuracyM: 5,
        speedMps: 20, speedAccuracyMps: 0.5), closeTo(54, 0.01));
  });

  test('GPS 속도가 없으면 거리/시간으로 계산', () {
    final m = SpeedMeter();
    expect(m.add(time: t(0), lat: 37.0, lng: 127.0, accuracyM: 10), isNull);
    // 위도 0.0001도 ≈ 11.1m / 1초 ≈ 40 km/h
    final v = m.add(time: t(1), lat: 37.0001, lng: 127.0, accuracyM: 10);
    expect(v, closeTo(40.0, 0.5));
  });

  test('정확도가 낮은 위치는 무시, 값이 없으면 null', () {
    final m = SpeedMeter();
    expect(m.add(time: t(0), lat: 37, lng: 127, accuracyM: 300,
        speedMps: 30, speedAccuracyMps: 1), isNull);
  });

  test('1km/h 미만은 0', () {
    final m = SpeedMeter();
    expect(m.add(time: t(0), lat: 37, lng: 127, accuracyM: 5,
        speedMps: 0.2, speedAccuracyMps: 0.3), 0);
  });

  test('5초 넘게 쓸 만한 값이 없으면 null(--)', () {
    final m = SpeedMeter();
    m.add(time: t(0), lat: 37, lng: 127, accuracyM: 5,
        speedMps: 10, speedAccuracyMps: 0.5);
    expect(m.valueAt(t(4)), isNotNull);
    expect(m.valueAt(t(6)), isNull);
  });
}
