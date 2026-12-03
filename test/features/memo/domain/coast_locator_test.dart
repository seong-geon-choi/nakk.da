import 'package:flutter_test/flutter_test.dart';
import 'package:nakkda/features/memo/domain/coast_locator.dart';

void main() {
  final loc = CoastLocator.instance;

  test('내륙 도시는 육지·해안선에서 멀다', () {
    expect(loc.coastKm(37.53, 127.12)!, greaterThan(30)); // 서울 강동
    expect(loc.coastKm(36.35, 127.38)!, greaterThan(40)); // 대전
    expect(loc.coastKm(35.18, 129.075)!, greaterThan(3)); // 부산시청
  });

  test('항구·방파제·갯바위는 해안선 3km 안', () {
    expect(loc.coastKm(35.157, 129.16)!, lessThan(3)); // 해운대
    expect(loc.coastKm(37.484, 130.907)!, lessThan(3)); // 울릉 도동항
    expect(loc.coastKm(34.60, 127.78)!, lessThan(3)); // 여수 돌산
  });

  test('바다 위는 0', () {
    expect(loc.coastKm(36.4137, 126.5006), 0); // 보령 오천항 앞
    expect(loc.coastKm(36.3, 125.9), 0); // 서해 먼바다
    expect(loc.coastKm(37.5, 129.6), 0); // 동해 먼바다
  });

  test('데이터 범위 밖은 판정하지 않음', () {
    expect(loc.coastKm(40.0, 127.0), isNull);
    expect(loc.coastKm(35.0, 135.0), isNull);
  });
}
