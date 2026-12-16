// 목록 사이 네이티브 광고 위치 계산(순수 함수).

/// [isContent]가 true인 항목(실제 메모)이 [after]개 나온 바로 뒤의 위치.
/// 메모가 그보다 적으면 목록 맨 끝, 메모가 하나도 없으면 null(광고 없음).
int? feedAdInsertIndex(
  int length,
  bool Function(int index) isContent, {
  int after = 3,
}) {
  var seen = 0;
  for (var i = 0; i < length; i++) {
    if (isContent(i) && ++seen == after) return i + 1;
  }
  return seen > 0 ? length : null;
}
