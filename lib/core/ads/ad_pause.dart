import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../features/settings/presentation/settings_provider.dart';

/// 보상형 광고로 얻은 '광고 끄기' 기간. 끝나는 시각(없으면 null)을 기기에 저장한다.
class AdPauseNotifier extends Notifier<DateTime?> {
  static const _key = 'ads_paused_until';

  /// 광고 1편을 끝까지 보면 꺼 주는 기간.
  static const rewardDuration = Duration(hours: 24);

  @override
  DateTime? build() {
    SharedPreferences.getInstance().then((p) {
      final ms = p.getInt(_key);
      if (ms != null) state = DateTime.fromMillisecondsSinceEpoch(ms);
    });
    return null;
  }

  /// 지금부터 [d] 동안 광고를 끈다. 이미 꺼져 있으면 남은 기간 뒤에 이어 붙인다.
  Future<void> pauseFor(Duration d, {DateTime? now}) async {
    final t = now ?? DateTime.now();
    state = pausedUntilAfterReward(state, t, d);
    final p = await SharedPreferences.getInstance();
    await p.setInt(_key, state!.millisecondsSinceEpoch);
  }
}

/// 보상 뒤 끝나는 시각: 아직 꺼져 있으면 남은 기간에 더하고, 아니면 지금부터.
DateTime pausedUntilAfterReward(DateTime? current, DateTime now, Duration d) =>
    (current != null && current.isAfter(now) ? current : now).add(d);

/// 지금 광고가 꺼져 있는지.
bool isAdPaused(DateTime? until, DateTime now) =>
    until != null && until.isAfter(now);

final adPauseProvider =
    NotifierProvider<AdPauseNotifier, DateTime?>(AdPauseNotifier.new);

/// 광고를 보여도 되는지: 설정에서 켜져 있고(개발자 메뉴), 보상으로 꺼 둔 기간이 아닐 때.
final adsVisibleProvider = Provider<bool>((ref) {
  final enabled = ref.watch(
    settingsProvider.select((s) => s.valueOrNull?.adsEnabled ?? false),
  );
  final until = ref.watch(adPauseProvider);
  return enabled && !isAdPaused(until, DateTime.now());
});
