/// 광고 환경 분기와 광고 단위 ID.
///
/// 비공개 테스트 빌드도 release 빌드라 `kReleaseMode`로 구분 불가 → 명시적 분기.
/// 프로덕션 출시 빌드에만 `--dart-define=ADS_ENV=prod`를 주입한다.
/// 그 외(테스트/개발)에는 Google 공식 테스트 광고 ID를 써서 실클릭 위험을 없앤다.
library;

const String _adsEnv = String.fromEnvironment('ADS_ENV', defaultValue: 'test');

/// 프로덕션(실광고) 여부. `--dart-define=ADS_ENV=prod`일 때만 true.
bool get adsIsProd => _adsEnv == 'prod';

/// 배너 광고 단위 ID.
/// - test: Google 공식 테스트 배너 단위 ID(항상 테스트 광고 → 정지 위험 0)
/// - prod: 화면별 실제 AdMob 배너 단위 ID(AdMob 보고서에서 화면별 성과 구분)
String bannerAdUnitId(AdPlacement p) => adsIsProd
    ? 'ca-app-pub-5653160308014888/${p.unitId}'
    : 'ca-app-pub-3940256099942544/6300978111';

/// 배너가 놓이는 화면. 광고 단위 이름은 AdMob의 `nakkda-banner-*`.
enum AdPlacement {
  memoList('4615860409'), // nakkda-banner-memo-bottom (3.15까지는 모든 배너가 사용)
  stats('5997081956'), // nakkda-banner-stats
  map('8010156722'), // nakkda-banner-map
  search('1726277412'), // nakkda-banner-search
  dogam('1483121878'), // nakkda-banner-dogam
  memoPast('7090284736'), // nakkda-banner-memo-past
  settings('2736106756'); // nakkda-banner-settings

  const AdPlacement(this.unitId);
  final String unitId;
}

/// 메모 목록 사이에 끼우는 네이티브 광고 단위(nakkda-native-memo-list).
String get nativeAdUnitId => adsIsProd
    ? 'ca-app-pub-5653160308014888/$_nativeMemoListUnit'
    : 'ca-app-pub-3940256099942544/2247696110';

/// '광고 하루 끄기' 보상형 광고 단위(nakkda-rewarded-ad-free).
String get rewardedAdUnitId => adsIsProd
    ? 'ca-app-pub-5653160308014888/$_rewardedAdFreeUnit'
    : 'ca-app-pub-3940256099942544/5224354917';

// AdMob에서 만든 실제 단위 번호.
const _nativeMemoListUnit = '9298940242';
const _rewardedAdFreeUnit = '1747899076';

