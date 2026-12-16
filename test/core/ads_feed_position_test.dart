import 'package:flutter_test/flutter_test.dart';
import 'package:nakkda/core/ads/ad_pause.dart';
import 'package:nakkda/core/ads/feed_ad_position.dart';

void main() {
  test('메모 3개 뒤에 광고 자리', () {
    // H=헤더, F=메모
    final items = ['H', 'H', 'F', 'F', 'F', 'F'];
    expect(feedAdInsertIndex(items.length, (i) => items[i] == 'F'), 5);
  });

  test('메모가 적으면 맨 끝, 없으면 광고 없음', () {
    final few = ['H', 'F'];
    expect(feedAdInsertIndex(few.length, (i) => few[i] == 'F'), 2);
    final none = ['H', 'H'];
    expect(feedAdInsertIndex(none.length, (i) => none[i] == 'F'), isNull);
  });

  test('광고 끄기: 보상마다 24시간, 꺼져 있으면 이어 붙임', () {
    final now = DateTime(2026, 12, 16, 10);
    const d = Duration(hours: 24);
    expect(pausedUntilAfterReward(null, now, d), DateTime(2026, 12, 17, 10));
    expect(
      pausedUntilAfterReward(DateTime(2026, 12, 16, 20), now, d),
      DateTime(2026, 12, 17, 20),
    );
    expect(
      pausedUntilAfterReward(DateTime(2026, 12, 15), now, d),
      DateTime(2026, 12, 17, 10),
    );
    expect(isAdPaused(DateTime(2026, 12, 16, 11), now), isTrue);
    expect(isAdPaused(DateTime(2026, 12, 16, 9), now), isFalse);
    expect(isAdPaused(null, now), isFalse);
  });
}
