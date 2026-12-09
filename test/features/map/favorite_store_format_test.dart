import 'package:flutter_test/flutter_test.dart';
import 'package:nakkda/features/map/data/favorite_store.dart';

void main() {
  test('즐겨찾기 저장 일시는 yyyy-MM-dd HH:mm (파일 기록 형식 고정)', () {
    expect(FavoriteStore.formatCreated(DateTime(2026, 3, 5, 7, 9)),
        '2026-03-05 07:09');
  });
}
