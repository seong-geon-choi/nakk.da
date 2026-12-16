import 'dart:async';

import 'package:google_mobile_ads/google_mobile_ads.dart';

import 'ad_config.dart';

/// '광고 하루 끄기' 보상형 광고를 불러와 보여 준다.
/// 사용자가 끝까지 봐서 보상을 받으면 true, 닫거나 불러오지 못하면 false.
Future<bool> showRewardedAdForAdFree() async {
  final loaded = Completer<RewardedAd?>();
  RewardedAd.load(
    adUnitId: rewardedAdUnitId,
    request: const AdRequest(),
    rewardedAdLoadCallback: RewardedAdLoadCallback(
      onAdLoaded: loaded.complete,
      onAdFailedToLoad: (_) => loaded.complete(null),
    ),
  );
  final ad = await loaded.future.timeout(
    const Duration(seconds: 15),
    onTimeout: () => null,
  );
  if (ad == null) return false;

  var earned = false;
  final closed = Completer<void>();
  ad.fullScreenContentCallback = FullScreenContentCallback(
    onAdDismissedFullScreenContent: (a) {
      a.dispose();
      if (!closed.isCompleted) closed.complete();
    },
    onAdFailedToShowFullScreenContent: (a, _) {
      a.dispose();
      if (!closed.isCompleted) closed.complete();
    },
  );
  await ad.show(onUserEarnedReward: (_, _) => earned = true);
  await closed.future;
  return earned;
}
