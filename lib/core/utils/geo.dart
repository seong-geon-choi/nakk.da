import 'dart:math' as math;

const _earthRadiusKm = 6371.0;

/// 두 위경도 사이의 거리(km, 하버사인). 앱 전체에서 이 함수 하나만 쓴다.
double distanceKm(double lat1, double lng1, double lat2, double lng2) {
  final dLat = (lat2 - lat1) * math.pi / 180;
  final dLng = (lng2 - lng1) * math.pi / 180;
  final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
      math.cos(lat1 * math.pi / 180) *
          math.cos(lat2 * math.pi / 180) *
          math.sin(dLng / 2) *
          math.sin(dLng / 2);
  return _earthRadiusKm * 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
}

/// 두 위경도 사이의 거리(m).
double distanceM(double lat1, double lng1, double lat2, double lng2) =>
    distanceKm(lat1, lng1, lat2, lng2) * 1000;
