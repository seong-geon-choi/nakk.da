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

/// '나침반 맞추기' 창의 정확도 문구. [accuracy]는 안드로이드 센서 정확도 0~3(모르면 -1).
String compassAccuracyText(int accuracy) => switch (accuracy) {
  3 => '정확도: 높음',
  2 => '정확도: 보통',
  1 => '정확도: 낮음 — 8자로 흔들어 맞춰 주세요',
  0 => '정확도: 믿기 어려움 — 8자로 흔들어 맞춰 주세요',
  _ => '정확도 확인 중…',
};

/// 8자 보정이 끝났는지: 센서 정확도가 낮음·보통(0~2)이었다가 높음(3)이 되면 true.
/// 처음 받은 값(이전 -1)은 원래 높았던 것이라 알리지 않는다.
bool compassCalibrated(int before, int now) => before >= 0 && before < 3 && now == 3;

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
