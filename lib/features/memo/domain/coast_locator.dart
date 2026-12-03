import 'dart:math' as math;
import 'dart:typed_data';

import '../data/korea_land_data.dart';

/// 좌표가 바다인지, 육지라면 해안선에서 몇 km인지 판정(앱에 넣은 한반도 남쪽 해안선 데이터 사용).
/// 해안선 데이터는 수백 m 오차가 있어 방파제·갯바위는 '육지·해안 가까움'으로 나올 수 있다.
class CoastLocator {
  CoastLocator._();
  static final CoastLocator instance = CoastLocator._();

  static const _cell = 0.1; // 격자 칸(도)
  static const _maxKm = 60.0; // 이보다 먼 거리는 이 값으로

  late final _Index _ix = _Index.build();

  /// 바다 위면 0, 육지면 가장 가까운 해안선까지 km(최대 60), 데이터 범위 밖이면 null.
  double? coastKm(double lat, double lng) {
    final (w, s, e, n) = kLandBox;
    if (lng <= w || lng >= e || lat <= s || lat >= n) return null;
    if (!_ix.isLand(lat, lng)) return 0;
    return _ix.nearestCoastKm(lat, lng);
  }
}

class _Index {
  final Float64List x1, y1, x2, y2; // 경도·위도
  final List<bool> coast; // 데이터 범위 경계를 따라 잘린 변은 해안선이 아님
  final Map<int, List<int>> rows; // 위도 칸 → 그 칸을 지나는 변
  final Map<int, List<int>> cells; // (경도 칸, 위도 칸) → 해안선 변

  _Index(this.x1, this.y1, this.x2, this.y2, this.coast, this.rows, this.cells);

  static int _c(double v) => (v / CoastLocator._cell).floor();
  static int _key(int cx, int cy) => cx * 10000 + cy;

  factory _Index.build() {
    final (w, s, e, n) = kLandBox;
    bool onBox(double x, double y) =>
        (x - w).abs() < 1e-6 ||
        (x - e).abs() < 1e-6 ||
        (y - s).abs() < 1e-6 ||
        (y - n).abs() < 1e-6;
    var count = 0;
    for (final r in kKoreaLandRings) {
      count += r.length ~/ 2 - 1;
    }
    final x1 = Float64List(count), y1 = Float64List(count);
    final x2 = Float64List(count), y2 = Float64List(count);
    final coast = List<bool>.filled(count, true);
    final rows = <int, List<int>>{};
    final cells = <int, List<int>>{};
    var k = 0;
    for (final r in kKoreaLandRings) {
      for (var i = 0; i + 3 < r.length; i += 2) {
        final ax = r[i] / kLandScale, ay = r[i + 1] / kLandScale;
        final bx = r[i + 2] / kLandScale, by = r[i + 3] / kLandScale;
        x1[k] = ax;
        y1[k] = ay;
        x2[k] = bx;
        y2[k] = by;
        coast[k] = !(onBox(ax, ay) && onBox(bx, by));
        final r0 = _c(math.min(ay, by)), r1 = _c(math.max(ay, by));
        for (var cy = r0; cy <= r1; cy++) {
          (rows[cy] ??= []).add(k);
        }
        if (coast[k]) {
          final c0 = _c(math.min(ax, bx)), c1 = _c(math.max(ax, bx));
          for (var cx = c0; cx <= c1; cx++) {
            for (var cy = r0; cy <= r1; cy++) {
              (cells[_key(cx, cy)] ??= []).add(k);
            }
          }
        }
        k++;
      }
    }
    return _Index(x1, y1, x2, y2, coast, rows, cells);
  }

  /// 동쪽으로 반직선을 그어 육지 경계를 홀수 번 지나면 육지.
  bool isLand(double lat, double lng) {
    var inside = false;
    for (final k in rows[_c(lat)] ?? const <int>[]) {
      final ay = y1[k], by = y2[k];
      if ((ay > lat) == (by > lat)) continue;
      final x = x1[k] + (lat - ay) * (x2[k] - x1[k]) / (by - ay);
      if (x > lng) inside = !inside;
    }
    return inside;
  }

  double nearestCoastKm(double lat, double lng) {
    final kx = 111.32 * math.cos(lat * math.pi / 180), ky = 110.57;
    final cellKm = CoastLocator._cell * math.min(kx, ky);
    final cx = _c(lng), cy = _c(lat);
    var best = CoastLocator._maxKm;
    final seen = <int>{};
    for (var ring = 0; ring * cellKm < CoastLocator._maxKm; ring++) {
      for (var dx = -ring; dx <= ring; dx++) {
        for (var dy = -ring; dy <= ring; dy++) {
          if (dx.abs() != ring && dy.abs() != ring) continue;
          for (final k in cells[_key(cx + dx, cy + dy)] ?? const <int>[]) {
            if (!seen.add(k)) continue;
            final d = _segKm(lng, lat, k, kx, ky);
            if (d < best) best = d;
          }
        }
      }
      // 아직 안 본 변은 모두 ring칸 이상 떨어져 있다.
      if (best <= ring * cellKm) break;
    }
    return best;
  }

  double _segKm(double px, double py, int k, double kx, double ky) {
    final ax = (x1[k] - px) * kx, ay = (y1[k] - py) * ky;
    final bx = (x2[k] - px) * kx, by = (y2[k] - py) * ky;
    final dx = bx - ax, dy = by - ay;
    final len2 = dx * dx + dy * dy;
    var t = len2 == 0 ? 0.0 : -(ax * dx + ay * dy) / len2;
    t = t.clamp(0.0, 1.0);
    final qx = ax + t * dx, qy = ay + t * dy;
    return math.sqrt(qx * qx + qy * qy);
  }
}
