import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

import '../ads/ad_config.dart';
import '../ads/ad_pause.dart';

/// 목록 사이에 끼우는 네이티브 광고(Google 기본 '작은' 템플릿).
///
/// 광고 표시('광고' 배지)는 템플릿이 넣어 준다. 광고를 꺼 두었거나 불러오지 못하면
/// 자리를 차지하지 않는다(빈 칸이 남지 않게 SizedBox.shrink).
class NativeAdCard extends ConsumerStatefulWidget {
  const NativeAdCard({super.key});

  /// 작은 템플릿에 필요한 높이(권장 최소 90).
  static const double height = 100;

  @override
  ConsumerState<NativeAdCard> createState() => _NativeAdCardState();
}

class _NativeAdCardState extends ConsumerState<NativeAdCard> {
  NativeAd? _ad;
  bool _loaded = false;
  bool _requested = false;

  void _load(ColorScheme cs) {
    if (_requested) return;
    _requested = true;
    final ad = NativeAd(
      adUnitId: nativeAdUnitId,
      request: const AdRequest(),
      nativeTemplateStyle: NativeTemplateStyle(
        templateType: TemplateType.small,
        mainBackgroundColor: cs.surface,
        cornerRadius: 8,
        callToActionTextStyle: NativeTemplateTextStyle(
          textColor: cs.onPrimary,
          backgroundColor: cs.primary,
          size: 14,
        ),
        primaryTextStyle: NativeTemplateTextStyle(
          textColor: cs.onSurface,
          size: 15,
        ),
        secondaryTextStyle: NativeTemplateTextStyle(
          textColor: cs.onSurfaceVariant,
          size: 13,
        ),
        tertiaryTextStyle: NativeTemplateTextStyle(
          textColor: cs.onSurfaceVariant,
          size: 13,
        ),
      ),
      listener: NativeAdListener(
        onAdLoaded: (_) {
          if (mounted) setState(() => _loaded = true);
        },
        onAdFailedToLoad: (ad, _) {
          ad.dispose();
          _ad = null;
        },
      ),
    );
    _ad = ad;
    ad.load();
  }

  @override
  void dispose() {
    _ad?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!ref.watch(adsVisibleProvider)) return const SizedBox.shrink();
    final cs = Theme.of(context).colorScheme;
    if (!_requested) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _load(cs);
      });
    }
    if (!_loaded || _ad == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: SizedBox(
        height: NativeAdCard.height,
        child: AdWidget(ad: _ad!),
      ),
    );
  }
}
