// 지도 나침반 계산(순수 함수). 각도는 모두 도, 북=0, 시계 방향 증가.

/// 0 이상 360 미만으로 맞춘다.
double normalizeDeg(double d) {
  final r = d % 360;
  return r < 0 ? r + 360 : r;
}

/// '보는 방향 위' 모드의 지도 회전값. flutter_map은 양수 회전이 시계 방향이라
/// 폰이 향한 방향을 위로 올리려면 그만큼 반시계(-)로 돌린다. 결과는 -180 초과 ~ 180 이하.
double mapRotationForHeading(double heading) {
  final r = -normalizeDeg(heading);
  return r <= -180 ? r + 360 : r;
}

/// 따라가기 현위치 아이콘 방향: 시속 3km 이상으로 움직이면 이동 방향,
/// 멈춰 있거나 느리면 폰 방향(나침반), 둘 다 없으면 null(점으로 표시).
double? followMarkerHeading({
  required double? moveHeading,
  required double? speedKmh,
  required double? deviceHeading,
}) {
  if (moveHeading != null && (speedKmh ?? 0) >= 3) return moveHeading;
  return deviceHeading ?? moveHeading;
}
