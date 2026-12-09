import 'dart:math' as math;

/// 지도 속도계용 현재 속도 계산(내비게이션처럼 1초마다 들어오는 위치 기준).
///
/// - GPS가 직접 잰 속도(speedAccuracy > 0)를 우선 쓰고, 없으면 직전 위치와의 거리/시간으로 계산.
/// - 정확도가 낮거나 [staleAfter] 동안 쓸 만한 값이 없으면 null(화면엔 `--`).
/// - 숫자가 튀지 않게 지수 평활, 1km/h 미만은 0.
class SpeedMeter {
  SpeedMeter({this.staleAfter = const Duration(seconds: 5)});

  final Duration staleAfter;

  static const double _maxAccuracyM = 50; // 이보다 거친 위치는 속도 계산에 안 씀
  static const double _alpha = 0.5; // 평활 계수(클수록 새 값 비중↑)
  static const double _zeroBelowKmh = 1.0;

  double? _smoothed; // km/h
  DateTime? _lastValidAt;
  ({DateTime t, double lat, double lng})? _prev;

  /// 위치 하나를 넣고 표시할 속도(km/h, 없으면 null)를 돌려준다.
  /// [speedMps]·[speedAccuracyMps]는 위치에 함께 온 GPS 속도(없으면 0).
  double? add({
    required DateTime time,
    required double lat,
    required double lng,
    required double accuracyM,
    double speedMps = 0,
    double speedAccuracyMps = 0,
  }) {
    double? kmh;
    if (accuracyM > 0 && accuracyM <= _maxAccuracyM) {
      if (speedAccuracyMps > 0 && speedMps >= 0) {
        kmh = speedMps * 3.6;
      } else if (_prev != null) {
        final dt = time.difference(_prev!.t).inMilliseconds / 1000.0;
        if (dt >= 0.5 && dt <= 10) {
          kmh = _distanceM(_prev!.lat, _prev!.lng, lat, lng) / dt * 3.6;
        }
      }
      _prev = (t: time, lat: lat, lng: lng);
    }
    if (kmh != null) {
      _smoothed =
          _smoothed == null ? kmh : _smoothed! + _alpha * (kmh - _smoothed!);
      _lastValidAt = time;
    }
    return valueAt(time);
  }

  /// [now] 시점의 표시 속도. 오래된 값이면 null.
  double? valueAt(DateTime now) {
    final at = _lastValidAt;
    if (at == null || _smoothed == null) return null;
    if (now.difference(at) > staleAfter) return null;
    return _smoothed! < _zeroBelowKmh ? 0 : _smoothed;
  }

  void reset() {
    _smoothed = null;
    _lastValidAt = null;
    _prev = null;
  }

  static double _distanceM(double lat1, double lng1, double lat2, double lng2) {
    const r = 6371000.0;
    final dLat = (lat2 - lat1) * math.pi / 180;
    final dLng = (lng2 - lng1) * math.pi / 180;
    final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(lat1 * math.pi / 180) *
            math.cos(lat2 * math.pi / 180) *
            math.sin(dLng / 2) *
            math.sin(dLng / 2);
    return r * 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
  }
}
