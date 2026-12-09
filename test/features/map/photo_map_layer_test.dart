import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:nakkda/features/map/presentation/photo_map_layer.dart';

GeoMedia _m(int y, int mo, {double? lat = 35.0, double? lng = 129.0, bool video = false}) =>
    GeoMedia(
        time: DateTime(y, mo, 10),
        lat: lat,
        lng: lng,
        path: 'p$y$mo$lat$lng',
        isVideo: video);

void main() {
  test('기간 필터는 시작·끝 달을 포함한다', () {
    final items = [_m(2026, 1), _m(2026, 3), _m(2026, 5)];
    final r = (monthKey(DateTime(2026, 3)), monthKey(DateTime(2026, 5)));
    expect(filterByMonths(items, r).length, 2);
    expect(filterByMonths(items, null).length, 3);
  });

  test('격자로 묶고 좌표 없는 항목은 제외한다', () {
    final items = [
      _m(2026, 1, lat: 0, lng: 0),
      _m(2026, 2, lat: 0, lng: 10),
      _m(2026, 3, lat: 0, lng: 200),
      _m(2026, 4, lat: null, lng: null),
    ];
    // 위도·경도를 그대로 픽셀로 쓰는 단순 투영
    final c = clusterByGrid(items, (m) => math.Point(m.lng!, m.lat!), 100);
    expect(c.length, 2);
    expect(c.first.items.length, 2);
    expect(c.last.items.length, 1);
  });

  test('대표는 가장 최근 사진, 사진이 없으면 최근 영상', () {
    final c = MediaCluster(
        [_m(2026, 1), _m(2026, 2), _m(2026, 3, video: true)], 0, 0);
    expect(c.cover.time.month, 2);
    final v = MediaCluster([_m(2026, 1, video: true), _m(2026, 4, video: true)], 0, 0);
    expect(v.cover.time.month, 4);
  });
}
