import 'package:flutter_test/flutter_test.dart';
import 'package:nakkda/core/utils/geo.dart';

void main() {
  test('같은 지점은 0', () {
    expect(distanceKm(36.33, 126.51, 36.33, 126.51), 0);
  });

  test('서울시청~부산시청 약 325km', () {
    final km = distanceKm(37.5663, 126.9779, 35.1798, 129.0750);
    expect(km, closeTo(325, 3));
  });

  test('위도 0.001도 ≈ 111m, distanceM = distanceKm × 1000', () {
    final m = distanceM(36.0, 127.0, 36.001, 127.0);
    expect(m, closeTo(111.2, 0.5));
    expect(m, closeTo(distanceKm(36.0, 127.0, 36.001, 127.0) * 1000, 1e-9));
  });
}
