import 'package:flutter_test/flutter_test.dart';
import 'package:nakkda/features/map/domain/compass_heading.dart';

void main() {
  test('normalizeDeg는 0~360으로 맞춘다', () {
    expect(normalizeDeg(-90), 270);
    expect(normalizeDeg(370), 10);
    expect(normalizeDeg(0), 0);
  });

  test('보는 방향 위: 동쪽을 보면 지도를 반시계 90° 돌린다', () {
    expect(mapRotationForHeading(90), -90);
    expect(mapRotationForHeading(0), 0);
    expect(mapRotationForHeading(270), 90);
    expect(mapRotationForHeading(180), 180);
  });

  test('따라가기 아이콘: 움직이면 이동 방향, 멈추면 폰 방향', () {
    expect(
      followMarkerHeading(moveHeading: 10, speedKmh: 20, deviceHeading: 200),
      10,
    );
    expect(
      followMarkerHeading(moveHeading: 10, speedKmh: 1, deviceHeading: 200),
      200,
    );
    expect(
      followMarkerHeading(moveHeading: 10, speedKmh: null, deviceHeading: null),
      10,
    );
    expect(
      followMarkerHeading(moveHeading: null, speedKmh: 0, deviceHeading: null),
      isNull,
    );
  });
}
