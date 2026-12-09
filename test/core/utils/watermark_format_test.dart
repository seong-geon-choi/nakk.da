import 'package:flutter_test/flutter_test.dart';
import 'package:nakkda/core/utils/watermark.dart';

/// 워터마크 형식은 실제 사진·설정 미리보기·카메라 미리보기가 함께 쓴다.
void main() {
  final dt = DateTime(2026, 3, 5, 7, 9, 4);

  test('날짜 형식별 출력', () {
    final cases = {
      'yy/MM/dd': '26/03/05',
      'MM/dd': '03/05',
      'MMM/dd': 'MAR/05',
      'yyyy MMM dd': '2026 MAR 05',
      'yyyy-MM-dd HH:mm:ss': '2026-03-05 07:09:04',
      'yyyy-MM-dd HH:mm': '2026-03-05 07:09',
      'yyyy-MM-dd': '2026-03-05',
      '알 수 없음': '2026-03-05',
    };
    cases.forEach((f, want) => expect(formatWatermarkDate(dt, f), want, reason: f));
  });

  test('시각 형식별 출력', () {
    expect(formatWatermarkTime(dt, 'HH:mm:ss'), '07:09:04');
    expect(formatWatermarkTime(dt, 'HH:mm'), '07:09');
  });
}
