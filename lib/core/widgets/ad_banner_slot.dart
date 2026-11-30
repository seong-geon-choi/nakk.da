import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import '../ads/ad_config.dart';
export '../ads/ad_config.dart' show AdPlacement;
import '../../features/settings/presentation/settings_provider.dart';

/// 배너 광고 슬롯.
///
/// 설정의 `adsEnabled`가 켜진 경우에만 노출하며, 꺼져 있으면 공간을
/// 차지하지 않는다(개발자 메뉴의 '광고 노출' 토글로 제어).
///
/// AdMob **적응형 배너**(화면 폭 기준)를 요청한다. 적응형 크기는 '최대' 높이라
/// 실제 광고가 더 낮을 수 있으므로, 로드 전/실패 시에는 표준 높이(50)만 예약하고
/// 로드 후에는 실제 받은 광고 크기(getPlatformAdSize)에 영역을 맞춘다
/// — dev-docs/ad-mediation-plan.md 부록.
///
/// - 기본: 화면 하단 고정용. 하단 시스템 바 인셋만큼 띄운다.
/// - [inline]: 목록 끝에 넣는 용도. 인셋 없이 위아래 여백만 둔다(버튼과 붙지 않게).
class AdBannerSlot extends ConsumerStatefulWidget {
  const AdBannerSlot(this.placement,
      {super.key, this.inline = false, this.gap = 16});

  /// 어느 화면의 배너인지(화면별 광고 단위).
  final AdPlacement placement;

  final bool inline;

  /// [inline]일 때 위아래 여백. 하단 메뉴 바로 위에 붙일 때는 0.
  final double gap;

  /// 표준 배너 높이(320x50) — 적응형 크기를 구하기 전 예약 높이.
  static const double height = 50;

  @override
  ConsumerState<AdBannerSlot> createState() => _AdBannerSlotState();
}

class _AdBannerSlotState extends ConsumerState<AdBannerSlot> {
  BannerAd? _ad;
  AdSize? _size;
  bool _loaded = false;
  bool _requested = false;

  /// 광고가 켜졌을 때 1회만: 폭에 맞는 적응형 크기를 구한 뒤 배너를 로드한다.
  Future<void> _loadAd(int width) async {
    if (_requested) return;
    _requested = true;
    final adaptive = await AdSize.getLargeAnchoredAdaptiveBannerAdSize(width);
    if (!mounted) return;
    final size = adaptive ?? AdSize.banner;
    final ad = BannerAd(
      adUnitId: bannerAdUnitId(widget.placement),
      size: size,
      request: const AdRequest(),
      listener: BannerAdListener(
        onAdLoaded: (loaded) async {
          // 요청 크기(최대치)가 아니라 실제 표시되는 광고 크기로 영역을 맞춘다.
          final actual = await (loaded as BannerAd).getPlatformAdSize();
          if (!mounted) return;
          setState(() {
            _size = actual ?? size;
            _loaded = true;
          });
        },
        onAdFailedToLoad: (ad, error) {
          ad.dispose();
          _ad = null; // 실패 시 자리(높이)만 유지
        },
      ),
    );
    _ad = ad;
    await ad.load();
  }

  @override
  void dispose() {
    _ad?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final adsEnabled = ref.watch(
      settingsProvider.select((s) => s.valueOrNull?.adsEnabled ?? false),
    );
    // 하단 내비게이션 바(제스처/버튼)에 가려지지 않도록 시스템 인셋만큼 띄운다.
    final bottomInset =
        widget.inline ? 0.0 : MediaQuery.of(context).padding.bottom;
    // 광고가 꺼져 있어도 하단 시스템 바 영역은 예약해 본문이 가려지지 않게 한다.
    if (!adsEnabled) return SizedBox(height: bottomInset);

    final cs = Theme.of(context).colorScheme;
    final slotHeight = _size?.height.toDouble() ?? AdBannerSlot.height;
    return LayoutBuilder(builder: (context, constraints) {
      final width = constraints.maxWidth.isFinite
          ? constraints.maxWidth
          : MediaQuery.of(context).size.width;
      if (!_requested) {
        WidgetsBinding.instance
            .addPostFrameCallback((_) => _loadAd(width.truncate()));
      }
      return Container(
        width: double.infinity,
        color: widget.inline
            ? null
            : cs.surfaceContainerHighest.withValues(alpha: 0.4),
        margin: widget.inline ? EdgeInsets.symmetric(vertical: widget.gap) : null,
        padding: EdgeInsets.only(bottom: bottomInset),
        child: Container(
          height: slotHeight,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: cs.surfaceContainerHighest,
            border: Border.symmetric(
              horizontal: BorderSide(color: cs.outline.withValues(alpha: 0.6)),
            ),
          ),
          child: (_loaded && _ad != null)
              ? SizedBox(
                  width: _size!.width.toDouble(),
                  height: slotHeight,
                  child: AdWidget(ad: _ad!),
                )
              : SizedBox(height: slotHeight),
        ),
      );
    });
  }
}
