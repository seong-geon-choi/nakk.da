import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:http/http.dart' as http;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../memo/domain/models/memo_entry.dart';
import '../domain/follow_pause.dart';
import '../domain/speed_meter.dart';
import '../../memo/presentation/memo_provider.dart';
import '../../location/domain/models/location_status.dart';
import '../../location/presentation/location_provider.dart';
import '../../tide/domain/models/tide_station.dart';
import '../../../core/widgets/catch_tide_chart.dart';
import '../../settings/presentation/settings_provider.dart';
import '../../../core/vworld_key.dart';
import '../../../core/utils/date_formatter.dart';
import '../../../core/utils/file_name_parser.dart';
import '../../../core/services/saf_service.dart';
import '../data/favorite_store.dart';
import 'favorite_category_ui.dart';
import 'photo_map_layer.dart';
import '../../file_list/presentation/file_list_provider.dart';
import '../../backup/presentation/backup_provider.dart';
import '../../../core/services/tracking_service.dart';
import '../../../core/services/catch_events_service.dart';
import '../../../core/services/watch_settings_service.dart';
import '../../../core/widgets/media_gallery_screen.dart';
import '../../../core/widgets/memo_date_picker_dialog.dart';
import '../../../core/widgets/saf_image.dart';
import '../../../core/widgets/video_player_widget.dart';
import '../../../core/widgets/app_toast.dart';
import '../../../core/widgets/ad_banner_slot.dart';
import '../../../core/widgets/check_mark.dart';
import '../../../core/utils/geo.dart';
import '../../../core/widgets/confirm_dialog.dart';

class MapScreen extends ConsumerStatefulWidget {
  final String? filePath;
  final double? targetLat; // 지정 시 해당 위치로 카메라 이동(출퇴근 지점 보기)
  final double? targetLng;
  const MapScreen({super.key, this.filePath, this.targetLat, this.targetLng});

  @override
  ConsumerState<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends ConsumerState<MapScreen>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  StreamSubscription<void>? _catchSub; // 조과 집계 변경 이벤트 구독
  List<_GpsPoint> _points = [];
  List<TrackPoint> _trackPoints = [];
  List<StayPoint> _stayPoints = [];
  _GpsPoint? _selected;
  bool _showLines = false;
  bool _showTimes = false;
  // 거리 측정(자) 도구: 측정 모드 + 찍은 점들 + 구간거리 라벨.
  // _measureTimes/_measureIdx는 _measurePoints와 1:1. 경로 점에 스냅되면 그 점의
  // 시각과 경로 인덱스(fTrack 기준), 빈 지점이면 각각 null.
  bool _measureMode = false;
  final List<LatLng> _measurePoints = [];
  final List<DateTime?> _measureTimes = [];
  final List<int?> _measureIdx = [];
  bool _measureShowSeg = false;
  bool _speedKnots = false; // 속도 단위: false=km/h, true=kt(노트). 탭으로 전환, 마지막 값 저장
  static const _kSpeedKnots = 'map_speed_knots';

  void _toggleSpeedUnit() {
    setState(() => _speedKnots = !_speedKnots);
    SharedPreferences.getInstance().then(
      (p) => p.setBool(_kSpeedKnots, _speedKnots),
    );
  }

  bool _showTrack = false;
  bool _showMemoPoints = true; // 메모 지점(파란 마커) 표시 여부. 끄면 숨김
  FavoriteData _favData = const FavoriteData(); // 즐겨찾기(저장 폴더 즐겨찾기.md)
  Set<String> _hiddenFavCats = {}; // 지도에서 숨긴 즐겨찾기 카테고리
  bool _showFavorites = true; // 즐겨찾기 표시 여부
  bool _toolbarCollapsed = false; // 우측 버튼바 접기(지도 넓게 보기)
  // 지도 베이스맵: 0=표준(OSM) 1=위성(Esri) 2=해양·수심(Esri Ocean). prefs 저장.
  int _baseMap = 0;
  static const _baseMapNames = ['표준', '위성', '해양'];
  bool _showCatchChart = false; // 조과 보기: 조위+시간당 조과 차트 패널
  // 사진 지도: 모든 메모의 사진·영상을 좌표로 모아 열지도·썸네일로 표시(날짜와 무관).
  bool _showPhotoMap = false;
  bool _photoLoading = false;
  List<GeoMedia> _photoAll = const [];
  MonthRange? _photoRange; // null = 전체 기간
  static const _kPhotoRange = 'map_photo_range';
  bool _showCatchPoints = false; // 조과 마커 표시(그래프 창과 독립)
  Set<String> _hiddenCatchSpecies = {}; // 차트 범례에서 숨긴 어종(지도 마커도 숨김)
  // 조과 차트 패널 위치(드래그 이동, prefs 저장). left=null이면 기본(하단 중앙),
  // bottom=0이면 광고 바로 위에 붙음. 위로 드래그하면 bottom 증가.
  double? _chartLeft;
  double? _chartBottom;
  // 우측 세로 툴바: 가로는 우측 가장자리 고정, 세로 위치만 드래그·저장. null이면 기본(상단).
  double? _toolTop;
  static const double _toolW = 40; // 툴바 폭(_toolBtn SizedBox 폭과 동일)
  List<TideEvent> _dayTides = const []; // 그날 현황 블록의 만조/간조(조위 곡선용)
  bool _tideFetchTried = false; // 물때 자동 수집 1회 시도 플래그(날짜 바뀌면 리셋)
  Map<String, List<DateTime>> _catchBySpecies =
      const {}; // 어종별 기록 시각(시간당 조과 막대)
  Map<String, Color> _counterColors = const {}; // 카운터 어종 → 워치 카운터 색
  Timer? _noGpsTimer;
  bool _dismissedNoGpsCard = false;
  DateTime _loadedDate = DateTime.now();
  int _reloadSeq = 0; // 같은 날짜 새로고침에도 맵을 remount시켜 initialCameraFit 재적용
  MapController _mapController = MapController();
  double _zoom = 14;
  String _savePath = '';
  // 출퇴근 지점 드래그 이동 상태: 길게 눌러 이동 모드에 들어간 핀의 인덱스와
  // 드래그 중 실시간 위치. 지도 위젯 좌표 변환용 키.
  final GlobalKey _mapStackKey = GlobalKey();
  int? _draggingPin;
  int? _draggingFav; // 길게 눌러 옮기는 중인 즐겨찾기 인덱스(위치는 _dragLatLng 공용)
  LatLng? _dragLatLng;
  // 시간대 필터: 하루 중 [시작, 종료] 분(0~1440)에 해당하는 지점만 표시.
  // null이면 필터 없음(전체 표시). _showTimeFilter로 상단 바를 접고 편다.
  RangeValues? _timeFilter;
  bool _showTimeFilter = false;
  // 현재위치 버튼: 내 위치에 역펄스(바깥 원이 중심으로 붕괴)를 3초간 표시.
  LatLng? _currentLocMarker;
  Timer? _currentLocTimer;
  late final AnimationController _pulseCtrl;

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _catchSub?.cancel();
    _noGpsTimer?.cancel();
    _currentLocTimer?.cancel();
    _trackRefreshTimer?.cancel();
    _stopSpeedStream();
    _pulseCtrl.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    );
    _loadFromToday();
    _loadTrackPoints();
    _loadPanelPositions();
    // 지도를 켜 둔 동안에도 경로가 늘어나도록 주기적으로 모아 둔 위치를 받아 갱신.
    _trackRefreshTimer = Timer.periodic(_kTrackRefresh, (_) {
      _autoRefreshTrack();
      _maybeAutoSpeedo();
    });
    _loadSpeedo();
    // 알림 +1·블루투스 리모컨으로 집계가 바뀌면(네이티브) 지도/차트 즉시 갱신.
    _catchSub = CatchEventsService.instance.onCountsChanged.listen(
      (_) => _onCatchCountsChanged(),
    );
    ref.read(settingsProvider.future).then((s) {
      if (mounted) setState(() => _savePath = s.savePath);
      _loadFavorites();
    });
  }

  static const _kTrackRefresh = Duration(seconds: 30);
  Timer? _trackRefreshTimer;
  bool _trackRefreshing = false;
  bool _appResumed = true;

  /// 오늘 경로를 보고 있고 경로 기록 중일 때만, 보던 화면은 그대로 두고 경로를 다시 읽는다.
  Future<void> _autoRefreshTrack() async {
    if (!mounted || !_appResumed || _trackRefreshing) return;
    if (!_isToday(_trackDate())) return;
    if (!await TrackingService().isTracking()) return;
    _trackRefreshing = true;
    try {
      await _loadTrackPoints(fit: false);
    } finally {
      _trackRefreshing = false;
    }
  }

  /// 지금 지도에 표시 중인 날짜(달력으로 바꾼 날짜 포함). 지도를 연 날짜가 아니다 —
  /// 그걸 쓰면 다른 날짜를 보는 중에 오늘 경로가 덮어 그려진다.
  DateTime _trackDate() => _loadedDate;

  static bool _isToday(DateTime d) {
    final n = DateTime.now();
    return d.year == n.year && d.month == n.month && d.day == n.day;
  }

  // 화면 꺼진 동안(백그라운드) 눌린 분은 복귀(resume) 시 반영.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appResumed = state == AppLifecycleState.resumed;
    // 속도계: 앱이 뒤로 가거나 화면이 꺼지면 위치 받기를 멈추고, 돌아오면 다시 받는다.
    if (!_appResumed) {
      _stopSpeedStream();
    } else if (_speedoOn) {
      _syncSpeedStream();
    } else {
      _maybeAutoSpeedo();
    }
    if (state == AppLifecycleState.resumed) {
      _onCatchCountsChanged();
      // 돌아왔을 때도 모아 둔 위치를 받아 최신 경로 반영(보던 화면 위치는 유지).
      _loadTrackPoints(fit: false);
    }
  }

  // 조과 집계 변경 반영: 오늘 날짜를 보고 있을 때만 조용히 다시 읽는다
  // (블루투스/알림 기록은 항상 '오늘' 파일에 적재되므로).
  void _onCatchCountsChanged() {
    final n = DateTime.now();
    final d = _loadedDate;
    if (d.year == n.year && d.month == n.month && d.day == n.day) {
      _reloadCurrentDate(silent: true);
    }
  }

  // ── 속도계 ─────────────────────────────────────────────
  // 따로 켜는 버튼 없이 두 가지 경우에만 1초마다 위치를 받아 속도를 보여 준다.
  //  A. 자동: 경로 기록 중이고 시속 5km 이상으로 움직이면 표시, 30초 넘게 멈추면 숨김.
  //  C. 따라가기: 현재 위치 버튼을 한 번 더 누르면 지도가 내 위치를 따라가며 속도 표시
  //     (멈춰 있으면 5초 주기로 낮춤). 버튼을 다시 누르면 해제. 손으로 지도를 움직이거나
  //     확대·축소하면 따라가기는 유지하고 잠시(8초) 되돌리기만 멈춤(FollowPause).
  bool _speedAuto = false;
  bool _followMode = false;
  DateTime? _lastLocateTap; // 현재 위치로 이동한 시각(곧 한 번 더 누르면 따라가기)
  bool get _speedoOn => _speedAuto || _followMode;
  LatLng? _followPos; // 따라가기 중 내 위치(지도에 진행 방향 화살표로 표시)
  double? _followHeading; // 진행 방향(도, 북=0). 움직이기 전엔 null → 점으로 표시
  DateTime? _movedHeadingAt; // 이동으로 방향을 계산한 시각(5초 동안은 GPS 방향보다 우선)
  final _followPause = FollowPause();
  bool _speedSlow = false;
  DateTime? _stillSince;
  double? _speedKmh;
  final _speedMeter = SpeedMeter();
  StreamSubscription<Position>? _speedSub;
  Timer? _speedStaleTimer;

  Future<void> _loadSpeedo() async {
    final p = await SharedPreferences.getInstance();
    if (!mounted) return;
    _speedoRight = p.getDouble(_kSpeedoRight);
    _speedoBottom = p.getDouble(_kSpeedoBottom);
    _followIcon = (p.getInt(_kFollowIcon) ?? 0) % _followIconCount;
    setState(() => _speedKnots = p.getBool(_kSpeedKnots) ?? false);
    _maybeAutoSpeedo();
  }

  /// 현재 위치 버튼: 한 번 = 현재 위치로 이동, 10초 안에 한 번 더 = 따라가기(+속도),
  /// 따라가기 중 = 해제.
  void _onLocateButton() {
    if (_followMode) {
      _setFollow(false);
      return;
    }
    final last = _lastLocateTap;
    if (last != null &&
        DateTime.now().difference(last) < const Duration(seconds: 10)) {
      _setFollow(true);
      return;
    }
    _lastLocateTap = DateTime.now();
    _moveToCurrentLocation();
  }

  void _setFollow(bool on) {
    _lastLocateTap = null;
    _followPause.reset();
    setState(() {
      _followMode = on;
      if (!on) {
        _followPos = null;
        _followHeading = null;
        _movedHeadingAt = null;
      }
    });
    _showToastMessage(on ? '내 위치 따라가기' : '따라가기 해제');
    _syncSpeedStream();
  }

  /// 표시 조건(A·C)에 맞게 위치 받기를 시작·중지한다.
  void _syncSpeedStream() {
    if (_speedoOn) {
      if (_speedSub == null) _startSpeedStream();
    } else {
      _stopSpeedStream();
      if (mounted) setState(() => _speedKmh = null);
    }
  }

  /// 경로 기록 중이고 최근 위치가 시속 5km 이상이면 속도를 자동으로 보여 준다.
  Future<void> _maybeAutoSpeedo() async {
    if (_speedAuto || !_appResumed) return;
    if (!await TrackingService().isTracking()) return;
    final pos = await Geolocator.getLastKnownPosition();
    if (pos == null || !mounted || _speedAuto) return;
    final fresh =
        DateTime.now().difference(pos.timestamp) < const Duration(seconds: 60);
    if (fresh && pos.speedAccuracy > 0 && pos.speed * 3.6 >= 5) {
      setState(() => _speedAuto = true);
      _syncSpeedStream();
    }
  }

  void _startSpeedStream({bool slow = false}) {
    if (!_appResumed) return;
    _speedSub?.cancel();
    _speedSlow = slow;
    _speedSub = Geolocator.getPositionStream(
      locationSettings: AndroidSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: 0,
        intervalDuration: Duration(seconds: slow ? 5 : 1),
      ),
    ).listen(_onSpeedPos, onError: (_) {});
    // 위치가 끊겨도 오래된 숫자가 남지 않게 주기적으로 다시 확인('--').
    _speedStaleTimer ??= Timer.periodic(const Duration(seconds: 2), (_) {
      final v = _speedMeter.valueAt(DateTime.now());
      if (mounted && v != _speedKmh) setState(() => _speedKmh = v);
      _adjustSpeedRate(v);
    });
  }

  void _stopSpeedStream() {
    _speedSub?.cancel();
    _speedSub = null;
    _speedStaleTimer?.cancel();
    _speedStaleTimer = null;
    _speedMeter.reset();
    _stillSince = null;
    _speedSlow = false;
  }

  void _onSpeedPos(Position p) {
    final v = _speedMeter.add(
      time: p.timestamp,
      lat: p.latitude,
      lng: p.longitude,
      accuracyM: p.accuracy,
      speedMps: p.speed,
      speedAccuracyMps: p.speedAccuracy,
    );
    if (!mounted) return;
    final here = LatLng(p.latitude, p.longitude);
    setState(() {
      _speedKmh = v;
      if (_followMode) {
        // 시속 3km 이상으로 움직일 때만 방향을 갱신(멈추면 마지막 방향 유지).
        // 직전 위치에서 5m 이상 움직였으면 그 이동 방향. 아니면(느릴 때) GPS가 준 방향을
        // 쓰되, 최근 5초 안에 이동으로 계산한 방향이 있으면 그대로 둔다.
        final prev = _followPos;
        final now = DateTime.now();
        if (v != null && v >= 3) {
          if (prev != null &&
              Geolocator.distanceBetween(
                    prev.latitude,
                    prev.longitude,
                    here.latitude,
                    here.longitude,
                  ) >=
                  5) {
            _followHeading = Geolocator.bearingBetween(
              prev.latitude,
              prev.longitude,
              here.latitude,
              here.longitude,
            );
            _movedHeadingAt = now;
          } else if (p.headingAccuracy > 0 &&
              (_movedHeadingAt == null ||
                  now.difference(_movedHeadingAt!) >
                      const Duration(seconds: 5))) {
            _followHeading = p.heading;
          }
        }
        _followPos = here;
      }
    });
    if (_followMode && _followPause.canRecenter(DateTime.now())) {
      _mapController.move(here, _mapController.camera.zoom);
    }
    _adjustSpeedRate(v);
  }

  /// 움직이면(시속 3km 이상) 1초. 30초 넘게 멈춰 있거나 위치가 끊기면
  /// 자동 표시는 숨기고(위치 받기 중지), 따라가기는 5초 주기로 낮춘다.
  void _adjustSpeedRate(double? v) {
    if (_speedSub == null) return;
    if (v != null && v >= 3) {
      _stillSince = null;
      if (_speedSlow) _startSpeedStream();
      return;
    }
    final now = DateTime.now();
    _stillSince ??= now;
    if (now.difference(_stillSince!) < const Duration(seconds: 30)) return;
    if (_followMode) {
      if (!_speedSlow) _startSpeedStream(slow: true);
    } else if (_speedAuto) {
      setState(() => _speedAuto = false);
      _syncSpeedStream();
    }
  }

  // 따라가기 현위치 아이콘 모양(누를 때마다 다음 모양, 마지막 선택을 기억).
  // 0 화살표 · 1 배 · 2 자동차 · 3 물고기 · 4 나침반 (배·자동차·물고기는 위에서 본 모양)
  static const _kFollowIcon = 'map_follow_icon';
  static const _followIconCount = 5;
  int _followIcon = 0;

  void _nextFollowIcon() {
    setState(() => _followIcon = (_followIcon + 1) % _followIconCount);
    SharedPreferences.getInstance().then(
      (p) => p.setInt(_kFollowIcon, _followIcon),
    );
  }

  Widget _buildFollowMarker() {
    const blue = Color(0xFF1E88E5);
    final h = _followHeading;
    final rad = (h ?? 0) * math.pi / 180;
    final circle = BoxDecoration(
      color: blue,
      shape: BoxShape.circle,
      border: Border.all(color: Colors.white, width: 3),
      boxShadow: const [BoxShadow(blurRadius: 4, color: Colors.black45)],
    );
    Widget body;
    switch (_followIcon) {
      case 0: // 화살표: 아이콘 자체가 진행 방향으로 돈다. 방향을 모르면 점.
        if (h == null) {
          body = Center(
            child: Container(width: 20, height: 20, decoration: circle),
          );
        } else {
          body = Center(
            child: Container(
              width: 40,
              height: 40,
              decoration: circle,
              child: Transform.rotate(
                angle: rad,
                child: const Icon(
                  Icons.navigation,
                  color: Colors.white,
                  size: 24,
                ),
              ),
            ),
          );
        }
      case 4: // 나침반: 바늘(아이콘 기본 방향 북동 45°)을 진행 방향으로.
        body = Center(
          child: Container(
            width: 40,
            height: 40,
            decoration: circle,
            child: Transform.rotate(
              angle: rad - math.pi / 4,
              child: const Icon(Icons.explore, color: Colors.white, size: 30),
            ),
          ),
        );
      case 1 || 2: // 배·자동차: 원 없이 위에서 본 모양 자체를 크게(앞머리가 진행 방향).
        body = Center(
          child: SizedBox(
            width: 50,
            height: 50,
            child: Transform.rotate(
              angle: rad,
              child: CustomPaint(painter: _TopViewPainter(_followIcon)),
            ),
          ),
        );
      default: // 물고기: 파란 원 안에 위에서 본 모양(머리가 진행 방향).
        body = Center(
          child: Container(
            width: 40,
            height: 40,
            decoration: circle,
            padding: const EdgeInsets.all(5),
            child: Transform.rotate(
              angle: rad,
              child: CustomPaint(painter: _TopViewPainter(_followIcon)),
            ),
          ),
        );
    }
    // 누르면 다음 모양으로.
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _nextFollowIcon,
      child: body,
    );
  }

  // 속도 표시 위치(오른쪽·아래 여백). null이면 기본(오른쪽 아래).
  static const _kSpeedoRight = 'map_speedo_right';
  static const _kSpeedoBottom = 'map_speedo_bottom';
  double? _speedoRight;
  double? _speedoBottom;

  /// 속도 표시(반투명 배경, 숫자 가운데 정렬). 누르면 단위 전환, 끌면 옮기고 위치를 기억한다.
  Widget _buildSpeedoPanel(BuildContext context) {
    final v = _speedKmh;
    final text = v == null
        ? '--'
        : (_speedKnots ? v / 1.852 : v).toStringAsFixed(0);
    final size = _stackSize(context);
    return Positioned(
      right: _speedoRight ?? 12,
      bottom: _speedoBottom ?? 12,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        // 누르면 단위 전환(km/h ↔ kt, 평균 속도 표시와 같은 설정).
        onTap: _toggleSpeedUnit,
        // 끌어서 옮기기(손을 떼면 위치 저장).
        onPanUpdate: (d) {
          final cur = Offset(_speedoRight ?? 12, _speedoBottom ?? 12);
          setState(() {
            _speedoRight = (cur.dx - d.delta.dx).clamp(0.0, size.width - 80);
            _speedoBottom = (cur.dy - d.delta.dy).clamp(0.0, size.height - 80);
          });
        },
        onPanEnd: (_) async {
          final p = await SharedPreferences.getInstance();
          await p.setDouble(_kSpeedoRight, _speedoRight ?? 12);
          await p.setDouble(_kSpeedoBottom, _speedoBottom ?? 12);
        },
        child: Container(
          padding: const EdgeInsets.fromLTRB(14, 6, 14, 8),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.45),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                text,
                style: const TextStyle(
                  fontSize: 46,
                  fontWeight: FontWeight.bold,
                  height: 1.1,
                  color: Colors.white,
                ),
              ),
              Text(
                _speedKnots ? 'kt' : 'km/h',
                style: const TextStyle(
                  fontSize: 21,
                  fontWeight: FontWeight.w600,
                  height: 1.0,
                  color: Colors.white,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ── 패널/툴바 위치 저장·복원 ─────────────────────────────
  static const _kToolLeft = 'map_tool_left';
  static const _kToolTop = 'map_tool_top';
  static const _kChartLeft = 'map_chart_left';
  static const _kChartBottom = 'map_chart_bottom';
  static const _kBaseMap = 'map_base_mode';

  Future<void> _loadPanelPositions() async {
    final p = await SharedPreferences.getInstance();
    await p.remove(_kToolLeft); // 가로 위치는 더 이상 쓰지 않음(우측 고정) — 옛 값 정리
    if (!mounted) return;
    setState(() {
      _toolTop = p.getDouble(_kToolTop);
      _chartLeft = p.getDouble(_kChartLeft);
      _chartBottom = p.getDouble(_kChartBottom);
      _baseMap = (p.getInt(_kBaseMap) ?? 0).clamp(0, 2);
    });
  }

  Future<void> _savePanelPositions() async {
    final p = await SharedPreferences.getInstance();
    Future<void> put(String k, double? v) async =>
        v == null ? p.remove(k) : p.setDouble(k, v);
    await put(_kToolTop, _toolTop);
    await put(_kChartLeft, _chartLeft);
    await put(_kChartBottom, _chartBottom);
  }

  Future<void> _saveBaseMap() async {
    final p = await SharedPreferences.getInstance();
    await p.setInt(_kBaseMap, _baseMap);
  }

  /// 지도 스택(_mapStackKey)의 실제 크기. 첫 프레임 등 미측정 시 화면 크기로 근사.
  Size _stackSize(BuildContext context) {
    final box = _mapStackKey.currentContext?.findRenderObject() as RenderBox?;
    if (box != null && box.hasSize) return box.size;
    return MediaQuery.of(context).size;
  }

  void _loadFromToday() {
    final fp = widget.filePath;
    if (fp != null) {
      final file = ref.read(dayFileProvider(fp)).valueOrNull;
      final date =
          FileNameParser.parseDate(fp.split('/').last.split('\\').last) ??
          DateTime.now();
      _applyBlocks(file?.blocks ?? [], date);
    } else {
      final savePath = ref.read(settingsProvider).valueOrNull?.savePath ?? '';
      final file = ref
          .read(dayFileProvider(todayMemoFilePath(savePath)))
          .valueOrNull;
      _applyBlocks(file?.blocks ?? [], DateTime.now());
    }
  }

  // 좌표·시각이 같은 지점을 찾아 되돌린다(재적용 후 선택 유지용).
  _GpsPoint? _findPoint(List<_GpsPoint> pts, _GpsPoint t) {
    for (final p in pts) {
      if (p.timestamp == t.timestamp && p.lat == t.lat && p.lng == t.lng) {
        return p;
      }
    }
    return null;
  }

  void _applyBlocks(
    List<dynamic> blocks,
    DateTime date, {
    bool resetToggles = true,
    bool keepCamera = false,
    bool preserveSelection = false,
  }) {
    // 재적용 후에도 열린 팝업을 유지하려면 이전 선택을 좌표·시각으로 되찾는다.
    final prevSel = preserveSelection ? _selected : null;
    final pts = <_GpsPoint>[];
    final catchBySpecies = <String, List<DateTime>>{};
    List<TideEvent> dayTides = const [];
    for (final b in blocks) {
      if (b is MemoEntry) {
        if (b.hasGps) pts.add(_GpsPoint.fromMemo(b));
        // 조과(어종 기록): 수동 입력·알림 기록 모두 어종별 시간당 집계 대상
        final sp = b.fishSpecies?.trim();
        if (sp != null && sp.isNotEmpty) {
          catchBySpecies.putIfAbsent(sp, () => []).add(b.timestamp);
        }
      }
      if (b is LocationStatus) {
        // 현장정보 수집(위치상태) 지점은 지도 마커로 표시하지 않는다(요청).
        // 조위 곡선용 tides만 추출해 사용한다.
        if (dayTides.isEmpty && b.tides.isNotEmpty) dayTides = b.tides;
      }
    }
    pts.sort((a, b) => a.timestamp.compareTo(b.timestamp));
    // 어종 색을 워치 카운터 색과 맞춘다(워치·폰 어디서 바꿔도 다시 불러올 때 반영).
    WatchSettingsService.counterColors().then((c) {
      if (mounted) setState(() => _counterColors = c);
    });
    _noGpsTimer?.cancel();
    setState(() {
      _points = pts;
      _catchBySpecies = catchBySpecies;
      // 파일에 물때가 있으면 그걸 쓰고, 없으면 같은 날 재적용(리로드) 시엔 자동
      // 수집해 둔 _dayTides를 보존한다. 날짜가 바뀌면(keepCamera=false) 비운다.
      _dayTides = dayTides.isNotEmpty
          ? dayTides
          : (keepCamera ? _dayTides : const <TideEvent>[]);
      _trackPoints = [];
      _stayPoints = [];
      _selected = prevSel == null ? null : _findPoint(pts, prevSel);
      _timeFilter = null; // 날짜 변경/새로고침 시 시간 필터 초기화
      if (resetToggles) {
        _showLines = false;
        _showTimes = false;
        _measureMode = false;
        _measureClear();
        _measureShowSeg = false;
        _showTrack = false;
        _showMemoPoints = true;
        _showCatchChart = false;
        _showCatchPoints = false;
        _tideFetchTried = false; // 새 날짜 → 물때 자동 수집 재시도 허용
      }
      _dismissedNoGpsCard = false;
      _loadedDate = date;
      // 새로고침(keepCamera)일 땐 맵을 remount하지 않아 현재 카메라 위치를 유지
      if (!keepCamera) {
        _reloadSeq++;
        _mapController = MapController();
        _zoom = 14;
      }
    });
    if (pts.isEmpty) {
      _noGpsTimer = Timer(const Duration(seconds: 4), () {
        if (mounted) setState(() => _dismissedNoGpsCard = true);
      });
    }
  }

  Future<void> _loadTrackPoints({bool fit = true}) async {
    final settings = await ref.read(settingsProvider.future);
    if (settings.savePath.isEmpty) return;

    final currentDate = _trackDate();

    // 모아 둔(일괄 전달 대기) 위치를 먼저 받아 최신 경로까지 반영.
    await TrackingService().flushTracking();
    // 대기 중인 트래킹 포인트를 MD 파일에 플러시
    final pending = await TrackingService().getAndClearTrackPoints();
    if (pending.isNotEmpty) {
      final repo = ref.read(memoRepositoryProvider);
      final byDate = <DateTime, List<TrackPoint>>{};
      for (final p in pending) {
        final d = DateTime(
          p.timestamp.year,
          p.timestamp.month,
          p.timestamp.day,
        );
        byDate.putIfAbsent(d, () => []).add(p);
      }
      for (final entry in byDate.entries) {
        await repo.appendTrackPoints(entry.key, entry.value, settings.savePath);
      }
    }

    final pendingStays = await TrackingService().getAndClearStayPoints();
    if (pendingStays.isNotEmpty) {
      final repo = ref.read(memoRepositoryProvider);
      final byDateStay = <DateTime, List<StayPoint>>{};
      for (final p in pendingStays) {
        final d = DateTime(p.start.year, p.start.month, p.start.day);
        byDateStay.putIfAbsent(d, () => []).add(p);
      }
      for (final entry in byDateStay.entries) {
        await repo.appendStayPoints(entry.key, entry.value, settings.savePath);
      }
    }

    if (!mounted) return;

    // 현재 날짜의 트래킹 포인트 로드
    final repo = ref.read(memoRepositoryProvider);
    final dayFile = await repo.loadDayFile(currentDate, settings.savePath);
    // 튄 점 판정으로 저장 보류 중인 최신 점은 표시에만 덧붙인다(경로 끝이 한 점 늦지 않게).
    final held = _isToday(currentDate)
        ? await TrackingService().getHeldTrackPoint()
        : null;
    // 읽는 사이 사용자가 다른 날짜로 바꿨으면 이 결과는 버린다(다른 날 경로가 섞이지 않게).
    final shown = _trackDate();
    if (shown.year != currentDate.year ||
        shown.month != currentDate.month ||
        shown.day != currentDate.day) {
      return;
    }
    if (mounted) {
      final pts = [...?dayFile?.trackPoints];
      pts.sort((a, b) => a.timestamp.compareTo(b.timestamp));
      if (held != null &&
          _isToday(held.timestamp) &&
          (pts.isEmpty || held.timestamp.isAfter(pts.last.timestamp))) {
        pts.add(held);
      }
      setState(() {
        _trackPoints = pts;
        _stayPoints = dayFile?.stayPoints ?? [];
      });
      if (fit) _fitAllPoints();
    }
  }

  Future<Set<DateTime>> _loadExistingDates(String savePath) async {
    if (savePath.isEmpty) return {};
    final dates = <DateTime>{};
    if (SafService.isSafUri(savePath)) {
      final names = await SafService().listMdFiles(savePath);
      for (final name in names) {
        final date = FileNameParser.parseDate(name);
        if (date != null) dates.add(date);
      }
    } else {
      final dir = Directory(savePath);
      if (!await dir.exists()) return {};
      await for (final entity in dir.list()) {
        if (entity is File) {
          final name = entity.uri.pathSegments.last;
          final date = FileNameParser.parseDate(name);
          if (date != null) dates.add(date);
        }
      }
    }
    return dates;
  }

  // 현재 표시 중인 날짜의 메모를 디스크에서 다시 읽어옴.
  // silent=true면 토스트 없이(자동 갱신), 선택(팝업)은 유지한다.
  Future<void> _reloadCurrentDate({bool silent = false}) async {
    final settings = await ref.read(settingsProvider.future);
    if (settings.savePath.isEmpty) return;
    final date = _loadedDate;
    final repo = ref.read(memoRepositoryProvider);
    final dayFile = await repo.loadDayFile(date, settings.savePath);
    if (!mounted) return;
    _applyBlocks(
      dayFile?.blocks ?? [],
      date,
      resetToggles: false,
      keepCamera: true,
      preserveSelection: true,
    );
    final pts = dayFile?.trackPoints ?? [];
    pts.sort((a, b) => a.timestamp.compareTo(b.timestamp));
    final stays = dayFile?.stayPoints ?? [];
    setState(() {
      _trackPoints = pts;
      _stayPoints = stays;
    });
    if (!silent) _showToastMessage('새로고침 완료');
  }

  // 조위 그래프에 쓸 물때가 없으면(현장정보 미기록 등) 자동으로 수집한다.
  // 기준 위치: 그날 지점(GPS) 우선, 없으면 현재 위치. 날짜당 1회만 시도.
  Future<void> _ensureDayTides() async {
    if (!mounted || _dayTides.isNotEmpty || _tideFetchTried) return;
    _tideFetchTried = true;
    double? lat;
    double? lng;
    if (_points.isNotEmpty) {
      lat = _points.first.lat;
      lng = _points.first.lng;
    } else {
      try {
        final pos =
            await Geolocator.getLastKnownPosition() ??
            await Geolocator.getCurrentPosition();
        lat = pos.latitude;
        lng = pos.longitude;
      } catch (_) {}
    }
    if (lat == null || lng == null) return;
    try {
      // 메모 현장정보와 동일한 수집(역지오코딩·기온/바람·물때·수온·관측소).
      final fresh = await ref
          .read(locationProvider.notifier)
          .buildEnrichedAt(lat: lat, lng: lng, date: _loadedDate);
      if (!mounted || fresh.tides.isEmpty) return;
      setState(() => _dayTides = fresh.tides);
      await _persistDayTides(fresh);
    } catch (_) {}
  }

  // 자동 수집한 현장정보를 그날 파일에 저장(다음에 열 때 재수집 불필요).
  // 현장정보가 있으면 비어있는 항목만 채워 교체(기존값 보존), 없으면 새로 만든다.
  Future<void> _persistDayTides(LocationStatus fresh) async {
    try {
      final savePath = ref.read(settingsProvider).valueOrNull?.savePath ?? '';
      if (savePath.isEmpty) return;
      final repo = ref.read(memoRepositoryProvider);
      final dayFile = await repo.loadDayFile(_loadedDate, savePath);
      final blocks = dayFile?.blocks ?? const [];
      var locIdx = -1;
      for (var i = 0; i < blocks.length; i++) {
        if (blocks[i] is LocationStatus) {
          locIdx = i;
          break;
        }
      }
      if (locIdx >= 0) {
        final e = blocks[locIdx] as LocationStatus;
        if (e.tides.isNotEmpty) return; // 이미 물때가 있으면 건드리지 않음
        // 기존 비어있는 항목만 수집값으로 채운다(기존 주소/시각 등 보존).
        final merged = LocationStatus(
          timestamp: e.timestamp,
          latitude: e.latitude ?? fresh.latitude,
          longitude: e.longitude ?? fresh.longitude,
          address: e.address ?? fresh.address,
          temperature: e.temperature ?? fresh.temperature,
          tideName: e.tideName ?? fresh.tideName,
          tideTime: e.tideTime ?? fresh.tideTime,
          waterTemp: e.waterTemp ?? fresh.waterTemp,
          stationName: e.stationName ?? fresh.stationName,
          stationDistance: e.stationDistance ?? fresh.stationDistance,
          isMove: e.isMove,
          windSpeed: e.windSpeed ?? fresh.windSpeed,
          windDeg: e.windDeg ?? fresh.windDeg,
          weatherCode: e.weatherCode ?? fresh.weatherCode,
          tides: fresh.tides,
        );
        await repo.replaceBlock(_loadedDate, locIdx, merged, savePath);
      } else {
        await repo.appendLocationBlock(_loadedDate, fresh, savePath);
      }
    } catch (_) {}
  }

  Future<void> _pickDate() async {
    final settings = await ref.read(settingsProvider.future);
    final markedDates = await _loadExistingDates(settings.savePath);
    if (!mounted) return;

    final picked = await showDialog<DateTime>(
      context: context,
      builder: (_) => MemoDatePickerDialog(
        initialDate: _loadedDate,
        firstDate: DateTime(2020),
        lastDate: DateTime.now(),
        markedDates: markedDates,
      ),
    );
    if (picked == null || !mounted) return;
    await _showDate(picked);
  }

  // 날짜 이동 요청 순번 — 빠르게 여러 번 누르면 마지막 요청 결과만 반영한다.
  int _dateSeq = 0;
  DateTime? _targetDate; // 읽는 중인 날짜(연속 < > 누름의 기준)

  /// 지도를 [date]의 메모·경로로 바꾼다.
  Future<void> _showDate(DateTime date) async {
    final seq = ++_dateSeq;
    _targetDate = date;
    final settings = await ref.read(settingsProvider.future);
    final repo = ref.read(memoRepositoryProvider);
    final dayFile = await repo.loadDayFile(date, settings.savePath);
    if (!mounted || seq != _dateSeq) return;
    _targetDate = null;
    _applyBlocks(dayFile?.blocks ?? [], date);
    final pts = dayFile?.trackPoints ?? [];
    pts.sort((a, b) => a.timestamp.compareTo(b.timestamp));
    final stays = dayFile?.stayPoints ?? [];
    setState(() {
      _trackPoints = pts;
      _stayPoints = stays;
    });
  }

  /// 이전날(-1)·다음날(+1)로 이동. 오늘 이후로는 가지 않는다.
  void _shiftDay(int delta) {
    final base = _targetDate ?? _loadedDate;
    final next = DateTime(base.year, base.month, base.day + delta);
    if (next.isAfter(DateTime.now())) return;
    _showDate(next);
  }

  CameraFit? _cameraFit() {
    if (_points.length < 2) return null;

    final lats = _points.map((p) => p.lat);
    final lngs = _points.map((p) => p.lng);
    final minLat = lats.reduce(math.min);
    final maxLat = lats.reduce(math.max);
    final minLng = lngs.reduce(math.min);
    final maxLng = lngs.reduce(math.max);

    // 좌표가 비유효하거나 모든 점이 동일 위치인 경우
    // → CameraFit.bounds가 0÷0=NaN → toInt() 크래시 방지
    if (!minLat.isFinite ||
        !minLng.isFinite ||
        !maxLat.isFinite ||
        !maxLng.isFinite) {
      return null;
    }
    if (minLat == maxLat && minLng == maxLng) return null;

    return CameraFit.bounds(
      bounds: LatLngBounds.fromPoints(
        _points.map((p) => LatLng(p.lat, p.lng)).toList(),
      ),
      padding: const EdgeInsets.all(52),
      maxZoom: 18,
    );
  }

  // 모든 포인트(메모+트래킹)가 한 화면에 보이도록 fit; 없으면 현재 위치
  void _fitAllPoints() {
    final allLats = [
      ..._points.map((p) => p.lat),
      ..._trackPoints.map((p) => p.lat),
    ];
    final allLngs = [
      ..._points.map((p) => p.lng),
      ..._trackPoints.map((p) => p.lng),
    ];
    if (allLats.isEmpty) {
      _moveToCurrentLocation();
      return;
    }
    if (allLats.length == 1) {
      _mapController.move(LatLng(allLats[0], allLngs[0]), 15);
      return;
    }
    final minLat = allLats.reduce(math.min);
    final maxLat = allLats.reduce(math.max);
    final minLng = allLngs.reduce(math.min);
    final maxLng = allLngs.reduce(math.max);
    if (!minLat.isFinite ||
        !minLng.isFinite ||
        !maxLat.isFinite ||
        !maxLng.isFinite) {
      return;
    }
    if (minLat == maxLat && minLng == maxLng) {
      _mapController.move(LatLng(minLat, minLng), 15);
      return;
    }
    _mapController.fitCamera(
      CameraFit.bounds(
        bounds: LatLngBounds(LatLng(minLat, minLng), LatLng(maxLat, maxLng)),
        padding: const EdgeInsets.all(52),
        maxZoom: 18,
      ),
    );
  }

  // 모든 즐겨찾기가 한 화면에 보이도록 위치·배율 조정(1개면 그 위치를 줌 15로).
  /// 사진 지도 켜기/끄기. 켤 때 전체 메모에서 사진·영상을 모으고 보이는 범위로 맞춘다.
  Future<void> _togglePhotoMap() async {
    if (_showPhotoMap) {
      setState(() => _showPhotoMap = false);
      _showToastMessage('사진 지도 숨김');
      return;
    }
    if (_photoLoading) return;
    setState(() {
      _photoLoading = true;
      _showTimeFilter = false; // 위쪽 자리를 기간 막대가 쓴다
    });
    _showToastMessage('사진·영상을 모으는 중…');
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString(_kPhotoRange)?.split('-');
      final all = await PhotoMapLoader.load(
        ref.read(fileListRepositoryProvider),
        ref.read(memoRepositoryProvider),
        _savePath,
      );
      if (!mounted) return;
      MonthRange? range = saved != null && saved.length == 2
          ? (int.parse(saved[0]), int.parse(saved[1]))
          : null;
      // 저장된 기간에 사진이 없으면(그 메모를 지운 경우 등) 전체로 시작.
      if (range != null && filterByMonths(all, range).isEmpty) range = null;
      setState(() {
        _photoAll = all;
        _photoRange = range;
        _showPhotoMap = true;
      });
      if (all.isEmpty) {
        _showToastMessage('사진·영상이 있는 메모가 없습니다');
      } else {
        _fitPhotos();
      }
    } catch (_) {
      if (mounted) _showToastMessage('사진을 불러오지 못했습니다');
    } finally {
      if (mounted) setState(() => _photoLoading = false);
    }
  }

  void _setPhotoRange(MonthRange? r) {
    setState(() => _photoRange = r);
    SharedPreferences.getInstance().then(
      (p) => r == null
          ? p.remove(_kPhotoRange)
          : p.setString(_kPhotoRange, '${r.$1}-${r.$2}'),
    );
    _fitPhotos();
  }

  /// 고른 기간의 좌표 있는 사진이 한 화면에 들어오게 맞춘다.
  void _fitPhotos() {
    final pts = [
      for (final m in filterByMonths(_photoAll, _photoRange))
        if (m.hasGps) m.latLng,
    ];
    if (pts.isEmpty) return;
    _mapController.fitCamera(
      CameraFit.coordinates(
        coordinates: pts,
        // 위쪽은 기간 막대(약 130) 아래로.
        padding: const EdgeInsets.fromLTRB(60, 170, 70, 60),
        maxZoom: 15,
      ),
    );
  }

  void _fitFavorites() {
    final favs = _visibleFavorites;
    if (favs.isEmpty) return;
    final lats = favs.map((f) => f.lat);
    final lngs = favs.map((f) => f.lng);
    final minLat = lats.reduce(math.min), maxLat = lats.reduce(math.max);
    final minLng = lngs.reduce(math.min), maxLng = lngs.reduce(math.max);
    if (!minLat.isFinite ||
        !minLng.isFinite ||
        !maxLat.isFinite ||
        !maxLng.isFinite) {
      return;
    }
    if (minLat == maxLat && minLng == maxLng) {
      _mapController.move(LatLng(minLat, minLng), 15);
      return;
    }
    _mapController.fitCamera(
      CameraFit.bounds(
        bounds: LatLngBounds(LatLng(minLat, minLng), LatLng(maxLat, maxLng)),
        // 아래쪽은 마커 이름표만큼 더 띄운다.
        padding: const EdgeInsets.fromLTRB(60, 60, 60, 80),
        maxZoom: 16,
      ),
    );
  }

  Future<void> _moveToCurrentLocation() async {
    try {
      // 이동경로 기록이 모아 둔 위치를 먼저 받아 마지막 위치를 최신으로.
      await TrackingService().flushTracking();
      Position? pos = await Geolocator.getLastKnownPosition();
      pos ??= await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.low,
        ),
      );
      if (!mounted) return;
      final here = LatLng(pos.latitude, pos.longitude);
      // 보던 배율은 그대로 두고 위치만 옮긴다.
      _mapController.move(here, _mapController.camera.zoom);
      _showToastMessage('현재 위치로 이동했습니다');
      _showCurrentLocPulse(here);
    } catch (_) {
      if (mounted) _showToastMessage('현재 위치를 가져올 수 없습니다');
    }
  }

  /// 현재위치에 역펄스 애니메이션을 3초간 띄우고 자동으로 사라지게 한다.
  void _showCurrentLocPulse(LatLng at) {
    _currentLocTimer?.cancel();
    setState(() => _currentLocMarker = at);
    _pulseCtrl
      ..reset()
      ..repeat();
    _currentLocTimer = Timer(const Duration(seconds: 3), () {
      if (!mounted) return;
      _pulseCtrl.stop();
      setState(() => _currentLocMarker = null);
    });
  }

  /// 지도에 표시된 그날 지점들의 미디어(사진·동영상)를 시간순으로 모은다.
  /// 좌표 팝업에서 사진을 탭하면 이 목록으로 전체화면 갤러리를 연다.
  List<MediaGalleryItem> _dayMediaItems() {
    final sorted = _points.toList()
      ..sort((a, b) => a.timestamp.compareTo(b.timestamp));
    return [
      for (final p in sorted)
        ?MediaGalleryItem.fromPaths(p.photoPath, p.videoPath),
    ];
  }

  void _showToastMessage(String msg) => showAppToast(context, msg);

  LatLng get _initialCenter => _points.isNotEmpty
      ? LatLng(_points.first.lat, _points.first.lng)
      : const LatLng(37.5665, 126.9780);

  // zoom 레벨 기준 겹침 판정 거리 (도 단위)
  double _thresholdDeg() => 0.0003 * math.pow(2.0, 15.0 - _zoom);

  // 분 범위 [startMin, endMin]에 드는 이동경로 점들의 최초~최종 누적 이동거리(km).
  // 시각 순으로 정렬해 연속한 점 사이 거리를 합산한다.
  double _filteredTrackDistanceKm(double startMin, double endMin) {
    final pts = _trackPoints.where((p) {
      final m = p.timestamp.hour * 60 + p.timestamp.minute;
      return m >= startMin && m <= endMin;
    }).toList()..sort((a, b) => a.timestamp.compareTo(b.timestamp));
    var total = 0.0;
    for (var i = 1; i < pts.length; i++) {
      total += distanceKm(
        pts[i - 1].lat,
        pts[i - 1].lng,
        pts[i].lat,
        pts[i].lng,
      );
    }
    return total;
  }

  // 거리 표기: 1km 미만은 m, 이상은 km(소수 2자리).
  String _fmtDistanceKm(double km) =>
      km < 1.0 ? '${(km * 1000).round()} m' : '${km.toStringAsFixed(2)} km';

  // 거리 측정 점들의 연속 구간(직선·Haversine) 합산 총 거리(km).
  // 구간 i의 거리(km): 양 끝이 모두 경로 점이면 그 사이 실제 이동경로를 따라 합산,
  // 아니면 직선(Haversine).
  double _measureSegKm(List<TrackPoint> track, int i) {
    final ia = _measureIdx[i], ib = _measureIdx[i + 1];
    if (ia != null && ib != null && ia < track.length && ib < track.length) {
      return _alongTrackKm(track, ia, ib);
    }
    return distanceKm(
      _measurePoints[i].latitude,
      _measurePoints[i].longitude,
      _measurePoints[i + 1].latitude,
      _measurePoints[i + 1].longitude,
    );
  }

  // 경로 인덱스 a~b 사이 이동경로를 따라 거리 합산(km).
  double _alongTrackKm(List<TrackPoint> track, int a, int b) {
    if (a > b) {
      final t = a;
      a = b;
      b = t;
    }
    double sum = 0;
    for (var i = a; i < b; i++) {
      sum += distanceKm(
        track[i].lat,
        track[i].lng,
        track[i + 1].lat,
        track[i + 1].lng,
      );
    }
    return sum;
  }

  double _measureTotalKm(List<TrackPoint> track) {
    double total = 0;
    for (var i = 0; i < _measurePoints.length - 1; i++) {
      total += _measureSegKm(track, i);
    }
    return total;
  }

  // 측정선 그릴 좌표: 경로 점 두 개 사이 구간은 실제 경로 점들을 끼워 넣어
  // 이동경로를 따라 그린다(직선 구간은 두 끝점만).
  List<LatLng> _measurePathPoints(List<TrackPoint> track) {
    if (_measurePoints.isEmpty) return const [];
    final out = <LatLng>[_measurePoints.first];
    for (var i = 0; i < _measurePoints.length - 1; i++) {
      final ia = _measureIdx[i], ib = _measureIdx[i + 1];
      if (ia != null && ib != null && ia < track.length && ib < track.length) {
        // 경로를 따라 ia→ib 사이 점들을 끼워 넣는다(방향에 맞춰).
        final step = ia <= ib ? 1 : -1;
        for (var k = ia + step; k != ib + step; k += step) {
          out.add(LatLng(track[k].lat, track[k].lng));
        }
      } else {
        out.add(_measurePoints[i + 1]);
      }
    }
    return out;
  }

  // 거리 측정 점/시각/경로인덱스를 1:1로 함께 다룬다.
  void _measureAdd(LatLng pt, DateTime? t, int? idx) {
    _measurePoints.add(pt);
    _measureTimes.add(t);
    _measureIdx.add(idx);
  }

  void _measureClear() {
    _measurePoints.clear();
    _measureTimes.clear();
    _measureIdx.clear();
  }

  void _measureUndo() {
    if (_measurePoints.isNotEmpty) {
      _measurePoints.removeLast();
      _measureTimes.removeLast();
      _measureIdx.removeLast();
    }
  }

  // 탭 위치에서 화면상 ≈44px 이내로 가장 가까운 경로 점의 인덱스(없으면 -1). 스냅용.
  int _nearestTrackIdx(LatLng tapped, List<TrackPoint> track) {
    if (track.isEmpty) return -1;
    final MapCamera cam;
    try {
      cam = _mapController.camera;
    } catch (_) {
      return -1;
    }
    final tapSp = cam.latLngToScreenPoint(tapped);
    double best = double.infinity;
    int nearest = -1;
    for (var i = 0; i < track.length; i++) {
      final sp = cam.latLngToScreenPoint(LatLng(track[i].lat, track[i].lng));
      final dx = sp.x - tapSp.x, dy = sp.y - tapSp.y;
      final d2 = dx * dx + dy * dy;
      if (d2 < best) {
        best = d2;
        nearest = i;
      }
    }
    return (nearest >= 0 && best <= 44 * 44) ? nearest : -1;
  }

  // 측정 시작/끝 점에 시각이 있으면 경과시간과 평균속도(km/h)를 계산. 없으면 null.
  ({Duration elapsed, double kmh})? _measureSpeed(List<TrackPoint> track) {
    if (_measurePoints.length < 2) return null;
    final t0 = _measureTimes.first, t1 = _measureTimes.last;
    if (t0 == null || t1 == null) return null;
    final secs = (t1.difference(t0)).inMilliseconds.abs() / 1000.0;
    if (secs <= 0) return null;
    final km = _measureTotalKm(track);
    return (
      elapsed: Duration(seconds: secs.round()),
      kmh: km / (secs / 3600.0),
    );
  }

  String _fmtDuration(Duration d) {
    final h = d.inHours, m = d.inMinutes % 60, s = d.inSeconds % 60;
    if (h > 0) return '$h시간 $m분';
    if (m > 0) return '$m분 $s초';
    return '$s초';
  }

  // 메모 지점을 '화면 픽셀' 기준으로 클러스터링. 가까운(≈34px 이내) 지점들을 한
  // 묶음으로 통합해, 축소 시 겹쳐 뭉치며 흰 테두리만 남는 문제를 막는다. 각 묶음은
  // 원본 _GpsPoint 목록(단독이면 1개). 연결선·이동경로는 실제 좌표로 그리므로 이
  // 통합과 무관하게 그대로 유지된다. 줌이 바뀌면(기존 리빌드) 다시 계산된다.
  // 클러스터 병합 키: 같은 키끼리만 하나의 묶음으로 합친다.
  // 조과는 어종별로(어종이 다르면 안 합쳐짐), 메모는 메모끼리, 현장정보는 그들끼리.
  String _clusterKey(_GpsPoint p) {
    if (p.isCatch) return 'c:${p.species ?? ''}';
    return p.isMemo ? 'm' : 'l';
  }

  List<List<_GpsPoint>> _clusterMemoPoints(List<_GpsPoint> pts) {
    if (pts.isEmpty) return const [];
    final MapCamera cam;
    try {
      cam = _mapController.camera;
    } catch (_) {
      return [
        for (final p in pts) [p],
      ]; // 카메라 미준비: 개별 표시
    }
    const clusterPx = 34.0;
    final sp = [
      for (final p in pts) cam.latLngToScreenPoint(LatLng(p.lat, p.lng)),
    ];
    final used = List<bool>.filled(pts.length, false);
    final clusters = <List<_GpsPoint>>[];
    for (var i = 0; i < pts.length; i++) {
      if (used[i]) continue;
      used[i] = true;
      final group = <_GpsPoint>[pts[i]];
      final key = _clusterKey(pts[i]);
      for (var j = i + 1; j < pts.length; j++) {
        if (used[j]) continue;
        if (_clusterKey(pts[j]) != key) continue; // 같은 종류만 병합
        final dx = sp[j].x - sp[i].x, dy = sp[j].y - sp[i].y;
        if (dx * dx + dy * dy <= clusterPx * clusterPx) {
          used[j] = true;
          group.add(pts[j]);
        }
      }
      clusters.add(group);
    }
    return clusters;
  }

  // 묶음의 시간 라벨: 단독이면 그 시각, 여러 개면 "첫~막" 범위(같으면 단일).
  // [off]는 펼친 마커의 부채꼴 이동량(라벨도 같이 이동).
  _TimeLabel _groupLabel(List<_GpsPoint> g, [Offset off = Offset.zero]) {
    final lat = g.map((p) => p.lat).reduce((a, b) => a + b) / g.length;
    final lng = g.map((p) => p.lng).reduce((a, b) => a + b) / g.length;
    if (g.length == 1) return _TimeLabel(lat, lng, g.first.timeLabel, off);
    final sorted = g.toList()
      ..sort((a, b) => a.timestamp.compareTo(b.timestamp));
    final first = sorted.first.timeLabel, last = sorted.last.timeLabel;
    return _TimeLabel(lat, lng, first == last ? first : '$first~$last', off);
  }

  /// 같은 자리에 겹친 서로 다른 '묶음'들을 항상 부채꼴로 펼쳐 마커를 만든다.
  /// (같은 어종은 이미 하나의 묶음이므로, 펼침 대상은 서로 다른 종류/어종뿐.)
  /// [labelOut]에는 단독·묶음·펼친 지점 모두 시간 라벨을 담는다(펼친 건 오프셋 포함).
  void _layoutClusters(
    List<List<_GpsPoint>> clusters,
    List<Marker> out,
    List<_TimeLabel> labelOut,
  ) {
    MapCamera? cam;
    try {
      cam = _mapController.camera;
    } catch (_) {}
    if (cam == null) {
      for (final g in clusters) {
        out.add(g.length == 1 ? _memoMarker(g.first) : _clusterMarker(g));
        labelOut.add(_groupLabel(g));
      }
      return;
    }
    final centers = [
      for (final g in clusters)
        cam.latLngToScreenPoint(LatLng(g.first.lat, g.first.lng)),
    ];
    const px = 34.0;
    final used = List<bool>.filled(clusters.length, false);
    for (var i = 0; i < clusters.length; i++) {
      if (used[i]) continue;
      used[i] = true;
      final bundle = <int>[i];
      for (var j = i + 1; j < clusters.length; j++) {
        if (used[j]) continue;
        final dx = centers[j].x - centers[i].x,
            dy = centers[j].y - centers[i].y;
        if (dx * dx + dy * dy <= px * px) {
          used[j] = true;
          bundle.add(j);
        }
      }
      if (bundle.length == 1) {
        final g = clusters[i];
        out.add(g.length == 1 ? _memoMarker(g.first) : _clusterMarker(g));
        labelOut.add(_groupLabel(g));
        continue;
      }
      // 겹친 서로 다른 종류: 항상 부채꼴로 분리해 각 색이 보이게 한다.
      const r = 22.0;
      for (var b = 0; b < bundle.length; b++) {
        final ang = -math.pi / 2 + 2 * math.pi * b / bundle.length;
        final off = Offset(r * math.cos(ang), r * math.sin(ang));
        final g = clusters[bundle[b]];
        out.add(
          g.length == 1 ? _memoMarker(g.first, off) : _clusterMarker(g, off),
        );
        labelOut.add(_groupLabel(g, off)); // 펼친 마커 위에 시각/범위 라벨
      }
    }
  }

  // 자동 경로 점이 메모/찍은 좌표와 사실상 같은 지점이면 표시를 생략한다(메모 밑에
  // 숨김). 연결선은 실제 좌표로 그대로 통과하므로 궤적에는 영향 없다.
  bool _routePointHidden(
    TrackPoint p,
    double threshold,
    List<_GpsPoint> points,
    List<TrackPoint> track,
  ) {
    for (final m in points) {
      if ((m.lat - p.lat).abs() < threshold &&
          (m.lng - p.lng).abs() < threshold) {
        return true;
      }
    }
    for (final m in track) {
      if (m.marked &&
          (m.lat - p.lat).abs() < threshold &&
          (m.lng - p.lng).abs() < threshold) {
        return true;
      }
    }
    return false;
  }

  // 경로 점의 시간 라벨이 메모/조과 지점과 같은 위치(threshold)·같은 시각(±1분)에
  // 겹치면 true. 중복 라벨을 피하려 이 경우 경로(주황) 라벨을 생략한다.
  bool _trackLabelRedundant(
    TrackPoint p,
    List<_GpsPoint> points,
    double threshold,
  ) {
    final pMin = p.timestamp.hour * 60 + p.timestamp.minute;
    for (final m in points) {
      if ((m.lat - p.lat).abs() < threshold &&
          (m.lng - p.lng).abs() < threshold &&
          (m.timestamp.hour * 60 + m.timestamp.minute - pMin).abs() <= 1) {
        return true;
      }
    }
    return false;
  }

  // 시간 표시용 경로 라벨을 솎고, 왕복 등으로 겹치는 라벨은 세로로 어긋트려 둘 다
  // 보이게 한다. 각 결과는 (경로점 tp, 세로 어긋트림 yOff). 카메라 미준비 시 빈 목록.
  //  (1) 진행 방향 솎기: 직전에 남긴 라벨과 너무 가까우면(seqMin) 생략 → 직선 구간은
  //      일정 간격으로만 표시.
  //  (2) 겹침 회피: 남은 라벨이 '이미 배치한 모든 라벨'과 박스로 겹치면(minX·minY),
  //      세로로 ±step씩 어긋트려 빈 자리를 찾는다(끝내 없으면 생략).
  List<({TrackPoint tp, double yOff})> _spacedTrackLabels(
    List<TrackPoint> track,
    List<_GpsPoint> points,
    double threshold,
  ) {
    if (track.isEmpty) return const [];
    final MapCamera cam;
    try {
      cam = _mapController.camera;
    } catch (_) {
      return const [];
    }
    const seqMin = 46.0; // 진행 방향 최소 간격(픽셀)
    const minX = 46.0; // 라벨 가로 겹침 기준
    const minY = 16.0; // 라벨 세로 겹침 기준
    const offsets = [0.0, -16.0, 16.0, -32.0, 32.0]; // 세로 어긋트림 후보
    final out = <({TrackPoint tp, double yOff})>[];
    final kept = <math.Point<double>>[]; // 배치된 라벨 슬롯(x, y+offset)
    math.Point<double>? last; // 직전에 남긴 라벨의 기준 위치(진행 간격용)
    for (final tp in track) {
      if (_trackLabelRedundant(tp, points, threshold)) continue;
      final sp = cam.latLngToScreenPoint(LatLng(tp.lat, tp.lng));
      // (1) 진행 방향 솎기
      if (last != null) {
        final dx = sp.x - last.x, dy = sp.y - last.y;
        if (dx * dx + dy * dy < seqMin * seqMin) continue;
      }
      // (2) 겹침 회피: 세로 어긋트림으로 빈 자리 찾기
      double? chosen;
      for (final off in offsets) {
        final cy = sp.y + off;
        final clash = kept.any(
          (k) => (sp.x - k.x).abs() < minX && (cy - k.y).abs() < minY,
        );
        if (!clash) {
          chosen = off;
          break;
        }
      }
      if (chosen == null) continue; // 어긋트려도 자리 없음 → 생략
      kept.add(math.Point(sp.x, sp.y + chosen));
      last = sp;
      out.add((tp: tp, yOff: chosen));
    }
    return out;
  }

  // 연결선 진행 방향 화살표: 선을 '화면 픽셀' 기준 균일 간격(≈64px)으로 걸으며
  // 다음 지점 방향으로 회전한 화살촉을 놓는다. 픽셀 기준이라 확대/축소해도 화면상
  // 밀도가 일정해 지저분해지지 않는다. 너무 축소돼 경로가 짧게 뭉치면 생략.
  List<Marker> _directionArrows(List<LatLng> pts) {
    if (pts.length < 2) return const [];
    // 첫 프레임 등 카메라 미준비 시 예외가 날 수 있어 방어(다음 리빌드에 표시됨).
    final MapCamera cam;
    try {
      cam = _mapController.camera;
    } catch (_) {
      return const [];
    }
    final sp = [for (final p in pts) cam.latLngToScreenPoint(p)];
    const spacing = 64.0;
    double total = 0;
    for (var i = 0; i < sp.length - 1; i++) {
      final dx = sp[i + 1].x - sp[i].x, dy = sp[i + 1].y - sp[i].y;
      total += math.sqrt(dx * dx + dy * dy);
    }
    if (total < 90) return const []; // 과도한 축소: 화살표 숨김
    final markers = <Marker>[];
    double acc = spacing * 0.5;
    for (var i = 0; i < sp.length - 1; i++) {
      final ax = sp[i].x, ay = sp[i].y;
      final dx = sp[i + 1].x - ax, dy = sp[i + 1].y - ay;
      final len = math.sqrt(dx * dx + dy * dy);
      if (len < 0.5) continue;
      final ang = math.atan2(dy, dx);
      var d = acc;
      while (d <= len) {
        final t = d / len;
        final ll = cam.pointToLatLng(math.Point(ax + dx * t, ay + dy * t));
        markers.add(
          Marker(
            point: ll,
            width: 16,
            height: 16,
            child: Center(
              child: Transform.rotate(
                angle: ang,
                child: const CustomPaint(
                  size: Size(9, 9),
                  painter: _DirectionArrowPainter(),
                ),
              ),
            ),
          ),
        );
        d += spacing;
      }
      acc = d - len;
    }
    return markers;
  }

  // 조과 어종 색: 조위·조과 차트 범례와 동일(카운터 어종=워치 카운터 색, 그 외=팔레트).
  // 어종 순서 = _catchBySpecies의 비어있지 않은 키 순서(차트의 allSpecies와 일치).
  Color _catchColor(String? species) {
    final ordered = _catchBySpecies.keys
        .where((s) => (_catchBySpecies[s] ?? const []).isNotEmpty)
        .toList();
    final i = species == null ? -1 : ordered.indexOf(species);
    if (i < 0) return Colors.red.shade600; // 매칭 안 되면 기본 조과색
    return CatchTideChart.colorOf(species!, ordered, _counterColors);
  }

  // 지점 종류별 색: 조과(🎣)=어종별(차트 범례색), 메모=파랑, 현장정보(위치)=청록.
  Color _pointColor(_GpsPoint pt) {
    if (pt.isCatch) return _catchColor(pt.species);
    return pt.isMemo ? Colors.blue.shade700 : Colors.teal.shade600;
  }

  // 단독 지점 마커(번호 없음, 색으로 종류 구분). 탭하면 팝업 선택.
  // [off]가 주어지면 겹침 펼침용으로 화면 픽셀만큼 이동(줌/이동과 무관).
  Marker _memoMarker(_GpsPoint pt, [Offset off = Offset.zero]) {
    final isSelected = _selected == pt;
    final size = isSelected ? 26.0 : 18.0;
    final box = off == Offset.zero ? size : 2 * (off.distance + size);
    return Marker(
      point: LatLng(pt.lat, pt.lng),
      width: box,
      height: box,
      child: Center(
        child: Transform.translate(
          offset: off,
          child: GestureDetector(
            onTap: () => setState(() => _selected = pt),
            child: Container(
              width: size,
              height: size,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: _pointColor(pt),
                border: Border.all(
                  color: isSelected ? Colors.orange : Colors.white,
                  width: isSelected ? 3 : 2,
                ),
                boxShadow: const [
                  BoxShadow(blurRadius: 4, color: Color(0x55000000)),
                ],
              ),
              // 메모 지점은 사진 모양으로 구분(조과·현장정보는 색 원 그대로).
              child: pt.isMemo && !pt.isCatch
                  ? Icon(Icons.photo, size: size * 0.6, color: Colors.white)
                  : null,
            ),
          ),
        ),
      ),
    );
  }

  // 통합 묶음(클러스터) 마커: 개수 표시. 탭하면 목록 시트.
  // 같은 종류만 묶이므로 색은 그 종류색(조과=어종색, 메모=파랑, 현장정보=청록).
  Marker _clusterMarker(List<_GpsPoint> group, [Offset off = Offset.zero]) {
    final lat = group.map((p) => p.lat).reduce((a, b) => a + b) / group.length;
    final lng = group.map((p) => p.lng).reduce((a, b) => a + b) / group.length;
    final first = group.first;
    final clusterColor = first.isCatch
        ? _catchColor(first.species)
        : (first.isMemo ? Colors.blue.shade800 : Colors.teal.shade700);
    const base = 36.0;
    final box = off == Offset.zero ? base : 2 * (off.distance + base);
    return Marker(
      point: LatLng(lat, lng),
      width: box,
      height: box,
      child: Center(
        child: Transform.translate(
          offset: off,
          child: GestureDetector(
            onTap: () => _showClusterSheet(group),
            child: Container(
              width: base,
              height: base,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: clusterColor,
                border: Border.all(color: Colors.white, width: 2.5),
                boxShadow: const [
                  BoxShadow(blurRadius: 5, color: Color(0x66000000)),
                ],
              ),
              child: Center(
                child: Text(
                  '${group.length}',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  // 클러스터에 묶인 지점들의 목록 시트. 항목을 누르면 그 지점으로 이동·확대하고 선택.
  /// 클러스터 목록의 지점 설명: 조과면 어종, 메모면 그 내용(없으면 사진/동영상/주소).
  String _pointSubtitle(_GpsPoint p) {
    if (p.isCatch) {
      final sp = p.species?.trim();
      return (sp != null && sp.isNotEmpty) ? sp : '조과';
    }
    if (p.text != null && p.text!.trim().isNotEmpty) return p.text!.trim();
    if (p.photoPath != null) return '사진';
    if (p.videoPath != null) return '동영상';
    return p.address ?? '메모';
  }

  void _showClusterSheet(List<_GpsPoint> group) {
    final sorted = List<_GpsPoint>.from(group)
      ..sort((a, b) => a.timestamp.compareTo(b.timestamp));
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
              child: Text(
                '이 위치의 지점 ${sorted.length}개',
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 15,
                ),
              ),
            ),
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: sorted.length,
                itemBuilder: (_, i) {
                  final p = sorted[i];
                  final sub = _pointSubtitle(p);
                  return ListTile(
                    dense: true,
                    leading: CircleAvatar(
                      radius: 8,
                      backgroundColor: _pointColor(p),
                    ),
                    title: Text(
                      '${p.timeLabel}  $sub',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    onTap: () {
                      Navigator.pop(ctx);
                      setState(() => _selected = p);
                      _mapController.move(
                        LatLng(p.lat, p.lng),
                        math.max(_zoom, 16.0),
                      );
                    },
                  );
                },
              ),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  // 시간대 필터: ts의 시:분이 [start, end] 범위에 드는지. 필터 없으면 항상 true.
  bool _passMinute(DateTime ts) {
    final f = _timeFilter;
    if (f == null) return true;
    final m = ts.hour * 60 + ts.minute;
    return m >= f.start && m <= f.end;
  }

  // 현재 날짜 데이터(메모+트랙)의 시:분 최소·최대(분 단위). 데이터가 없거나
  // 한 시각뿐이면 null(필터 바를 띄우지 않음).
  (double, double)? _dataMinuteRange() {
    final mins = <int>[
      for (final p in _points) p.timestamp.hour * 60 + p.timestamp.minute,
      for (final p in _trackPoints) p.timestamp.hour * 60 + p.timestamp.minute,
    ];
    if (mins.isEmpty) return null;
    final lo = mins.reduce(math.min).toDouble();
    final hi = mins.reduce(math.max).toDouble();
    if (hi <= lo) return null;
    return (lo, hi);
  }

  static String _minToHm(double m) {
    final t = m.round();
    return '${(t ~/ 60).toString().padLeft(2, '0')}:'
        '${(t % 60).toString().padLeft(2, '0')}';
  }

  // 시간대 필터의 시작/종료 시각을 수동 입력(시간 선택기)으로 지정. 선택값은 데이터
  // 구간[lo,hi]으로 제한하고 시작<=종료를 유지한다. 슬라이더는 _timeFilter를 그대로
  // 반영하므로 위치도 자동으로 맞춰진다.
  Future<void> _pickFilterTime(bool isStart, double lo, double hi) async {
    final cur = _timeFilter ?? RangeValues(lo, hi);
    final base = (isStart ? cur.start : cur.end).round();
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: base ~/ 60, minute: base % 60),
      initialEntryMode: TimePickerEntryMode.input, // 키보드 수동 입력 우선
      builder: (ctx, child) => MediaQuery(
        data: MediaQuery.of(ctx).copyWith(alwaysUse24HourFormat: true),
        child: child!,
      ),
    );
    if (picked == null || !mounted) return;
    final m = (picked.hour * 60 + picked.minute).toDouble().clamp(lo, hi);
    var start = cur.start, end = cur.end;
    if (isStart) {
      start = m;
      if (start > end) end = start;
    } else {
      end = m;
      if (end < start) start = end;
    }
    setState(() => _timeFilter = RangeValues(start, end));
  }

  // 지도 길게 누르기 → 즐겨찾기 추가. 출퇴근 알림이 켜져 있으면 둘 중 고르게 한다.
  Future<void> _onMapLongPress(LatLng latlng) async {
    final s = ref.read(settingsProvider).valueOrNull;
    if (s == null || !s.commuteAlarmEnabled) {
      await _addFavorite(latlng);
      return;
    }
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.star, color: Color(0xFFFFB300)),
              title: const Text('즐겨찾기 추가'),
              onTap: () => Navigator.pop(ctx, 'fav'),
            ),
            ListTile(
              leading: const Icon(Icons.notifications_active_outlined),
              title: const Text('출퇴근 알림 지점 추가'),
              onTap: () => Navigator.pop(ctx, 'commute'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || choice == null) return;
    if (choice == 'fav') {
      await _addFavorite(latlng);
    } else {
      await _addCommutePin(latlng);
    }
  }

  // 출퇴근 알림 지점 추가(최대 3개)
  Future<void> _addCommutePin(LatLng latlng) async {
    final s = ref.read(settingsProvider).valueOrNull;
    if (s == null) return;
    if (!s.commuteAlarmActive) {
      _showToastMessage('지도의 알림 버튼을 켜야 지점을 추가할 수 있습니다');
      return;
    }
    if (s.commutePins.length >= 3) {
      _showToastMessage('지점은 최대 3개까지입니다');
      return;
    }
    final label = await _askPinLabel();
    if (label == null) return; // 취소
    await ref
        .read(settingsProvider.notifier)
        .addCommutePin(latlng.latitude, latlng.longitude, label: label);
    _showToastMessage('출퇴근 알림 지점 추가됨');
  }

  // ── 즐겨찾기 ─────────────────────────────────────────────
  static const _kFavHiddenKey = 'fav_hidden_cats'; // 지도에서 숨긴 카테고리(기기 저장)
  static const _kFavLastCatKey = 'fav_last_cat'; // 마지막으로 고른 카테고리

  List<FavoritePoint> get _favorites => _favData.points;

  /// 숨긴 카테고리를 뺀 즐겨찾기(⭐ 표시가 켜져 있을 때 지도에 보이는 것).
  List<FavoritePoint> get _visibleFavorites =>
      _favorites.where((f) => !_hiddenFavCats.contains(f.category)).toList();

  Future<void> _loadFavorites() async {
    final data = await FavoriteStore().load(_savePath);
    var hidden = <String>{};
    try {
      final prefs = await SharedPreferences.getInstance();
      hidden = (prefs.getStringList(_kFavHiddenKey) ?? const []).toSet();
    } catch (_) {}
    if (mounted) {
      setState(() {
        _favData = data;
        _hiddenFavCats = hidden;
      });
    }
  }

  Future<void> _setHiddenFavCats(Set<String> hidden) async {
    if (mounted) setState(() => _hiddenFavCats = hidden);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_kFavHiddenKey, hidden.toList());
    } catch (_) {}
  }

  /// 즐겨찾기 파일 저장 + 화면 반영 + 백업. 성공하면 true.
  Future<bool> _saveFavData(FavoriteData data) async {
    // '미지정'은 항상 맨 아래(새 카테고리를 추가해도).
    data = data.copyWith(categories: FavoriteStore.ordered(data.categories));
    if (_savePath.isEmpty) {
      _showToastMessage('저장 폴더를 먼저 지정하세요');
      return false;
    }
    try {
      await FavoriteStore().save(_savePath, data);
    } catch (_) {
      _showToastMessage('즐겨찾기 저장 실패');
      return false;
    }
    if (mounted) setState(() => _favData = data);
    unawaited(ref.read(backupProvider.notifier).syncFavorites(_savePath));
    return true;
  }

  Future<void> _addFavorite(LatLng latlng) async {
    String? last;
    try {
      last = (await SharedPreferences.getInstance()).getString(_kFavLastCatKey);
    } catch (_) {}
    // 마지막으로 고른 카테고리, 없으면 '미지정'.
    final cat = (last != null && _favData.category(last) != null)
        ? last
        : FavoriteStore.defaultCategory;
    final r = await _askFavorite(
      title: '즐겨찾기 추가',
      okLabel: '추가',
      name: '포인트 ${_favorites.length + 1}',
      category: cat,
    );
    if (r == null) return;
    final ok = await _saveFavData(
      r.data.copyWith(
        points: [
          ...r.data.points,
          FavoritePoint(
            name: r.name,
            memo: r.memo,
            lat: latlng.latitude,
            lng: latlng.longitude,
            created: DateTime.now(),
            category: r.category,
          ),
        ],
      ),
    );
    if (!ok) return;
    try {
      await (await SharedPreferences.getInstance()).setString(
        _kFavLastCatKey,
        r.category,
      );
    } catch (_) {}
    // 추가한 카테고리가 숨겨져 있었으면 보이게.
    if (_hiddenFavCats.contains(r.category)) {
      await _setHiddenFavCats({..._hiddenFavCats}..remove(r.category));
    }
    setState(() => _showFavorites = true);
    _showToastMessage('즐겨찾기 추가됨');
  }

  Future<void> _editFavorite(int i) async {
    final f = _favorites[i];
    final r = await _askFavorite(
      title: '즐겨찾기 수정',
      okLabel: '저장',
      name: f.name,
      memo: f.memo,
      category: f.category,
    );
    if (r == null) return;
    final points = [...r.data.points];
    points[i] = f.copyWith(name: r.name, memo: r.memo, category: r.category);
    await _saveFavData(r.data.copyWith(points: points));
  }

  Future<void> _deleteFavorite(int i) async {
    final ok = await ConfirmDialog.show(
      context,
      title: '즐겨찾기 삭제',
      content: '\'${_favorites[i].name}\'을(를) 삭제할까요?',
      confirmLabel: '삭제',
      isDestructive: true,
    );
    if (ok != true) return;
    if (await _saveFavData(
      _favData.copyWith(points: [..._favorites]..removeAt(i)),
    )) {
      _showToastMessage('즐겨찾기 삭제됨');
    }
  }

  /// ⭐ 길게 누르기: 즐겨찾기 시트(카테고리별 표시·목록·편집).
  /// 즐겨찾기를 고르면 그 위치로, 그냥 닫으면 보이는 즐겨찾기가 한 화면에 들어오게.
  Future<void> _openFavCategorySheet() async {
    int? goTo;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => FavoriteBrowserSheet(
        data: () => _favData,
        hidden: _hiddenFavCats,
        onHiddenChanged: _setHiddenFavCats,
        onDataChanged: _saveFavData,
        onDeleteFavorite: _deleteFavorite,
        onGoTo: (i) {
          goTo = i;
          Navigator.pop(ctx);
        },
      ),
    );
    if (!mounted) return;
    final i = goTo;
    if (i != null && i < _favorites.length) {
      final f = _favorites[i];
      if (_hiddenFavCats.contains(f.category)) {
        await _setHiddenFavCats({..._hiddenFavCats}..remove(f.category));
      }
      setState(() => _showFavorites = true);
      _mapController.move(LatLng(f.lat, f.lng), 16);
      _showFavoriteSheet(i);
      return;
    }
    if (_visibleFavorites.isNotEmpty) {
      setState(() => _showFavorites = true);
      _fitFavorites();
    }
  }

  /// 즐겨찾기 마커를 누르면: 이름·카테고리·메모·저장 일시 + 수정/삭제.
  void _showFavoriteSheet(int i) {
    final f = _favorites[i];
    final color = Color(_favData.colorOf(f.category));
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.star, color: color),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      f.name,
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 16,
                      ),
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: color.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      f.category,
                      style: TextStyle(fontSize: 12, color: color),
                    ),
                  ),
                ],
              ),
              if (f.memo.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(f.memo),
              ],
              // 저장 일시: 메모 아래·버튼 위(좌표는 표시하지 않음).
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: Text(
                  '저장 ${FavoriteStore.formatCreated(f.created)}',
                  style: TextStyle(
                    fontSize: 12,
                    color: Theme.of(ctx).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton.icon(
                    icon: const Icon(Icons.delete_outline),
                    label: const Text('삭제'),
                    onPressed: () {
                      Navigator.pop(ctx);
                      _deleteFavorite(i);
                    },
                  ),
                  TextButton.icon(
                    icon: const Icon(Icons.edit_outlined),
                    label: const Text('수정'),
                    onPressed: () {
                      Navigator.pop(ctx);
                      _editFavorite(i);
                    },
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 즐겨찾기 이름·메모·카테고리 입력. 취소 시 null. 이름을 비우면 기본 이름.
  /// 창에서 새로 만든 카테고리는 반환 data에 들어 있다(저장은 호출 쪽에서).
  Future<({String name, String memo, String category, FavoriteData data})?>
  _askFavorite({
    required String title,
    required String okLabel,
    required String category,
    String name = '',
    String memo = '',
  }) async {
    const newCat = '\u0000new';
    final nameCtrl = TextEditingController(text: name);
    final memoCtrl = TextEditingController(text: memo);
    final defaultName = name;
    var data = _favData;
    if (data.category(category) == null) {
      data = data.copyWith(
        categories: [
          ...data.categories,
          FavoriteCategory(category, data.nextColor()),
        ],
      );
    }
    var selected = category;
    var resetTick = 0; // 새 카테고리 취소 시 선택칸을 원래 값으로 다시 그리기용
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text(title),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: nameCtrl,
                  autofocus: true,
                  decoration: const InputDecoration(
                    labelText: '이름',
                    hintText: '예: 삼길포 방파제 끝',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: selected,
                  decoration: const InputDecoration(
                    labelText: '카테고리',
                    border: OutlineInputBorder(),
                  ),
                  items: [
                    for (final c in FavoriteStore.ordered(data.categories))
                      DropdownMenuItem(
                        value: c.name,
                        child: Row(
                          children: [
                            CircleAvatar(
                              radius: 7,
                              backgroundColor: Color(c.color),
                            ),
                            const SizedBox(width: 8),
                            Text(c.name),
                          ],
                        ),
                      ),
                    const DropdownMenuItem(
                      value: newCat,
                      child: Text('+ 새 카테고리'),
                    ),
                  ],
                  onChanged: (v) async {
                    if (v == null) return;
                    if (v != newCat) {
                      setLocal(() => selected = v);
                      return;
                    }
                    final n = await askCategoryName(
                      ctx,
                      existing: data.categories,
                    );
                    if (n == null) {
                      setLocal(() => resetTick++); // 선택을 원래대로 되돌려 그림
                      return;
                    }
                    setLocal(() {
                      data = data.copyWith(
                        categories: [
                          ...data.categories,
                          FavoriteCategory(n, data.nextColor()),
                        ],
                      );
                      selected = n;
                    });
                  },
                  // 새 카테고리를 만들면 다시 그려 선택값을 반영.
                  key: ValueKey(
                    '${data.categories.length}-$selected-$resetTick',
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: memoCtrl,
                  maxLines: 3,
                  minLines: 1,
                  decoration: const InputDecoration(
                    labelText: '메모 (선택)',
                    hintText: '예: 갑오징어, 들물 때 좋음',
                    border: OutlineInputBorder(),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('취소'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(okLabel),
            ),
          ],
        ),
      ),
    );
    final n = FavoriteStore.clean(nameCtrl.text);
    final m = FavoriteStore.clean(memoCtrl.text);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      nameCtrl.dispose();
      memoCtrl.dispose();
    });
    if (ok != true) return null;
    return (
      name: n.isEmpty ? (defaultName.isEmpty ? '포인트' : defaultName) : n,
      memo: m,
      category: selected,
      data: data,
    );
  }

  // 지점 추가 시 이름 입력 다이얼로그. 취소 시 null, 비워두면 빈 문자열.
  Future<String?> _askPinLabel() async {
    final ctrl = TextEditingController();
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('지점 이름'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: '예: 집, 회사, 강남역',
            border: OutlineInputBorder(),
          ),
          onSubmitted: (v) => Navigator.pop(ctx, v.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('취소'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('추가'),
          ),
        ],
      ),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) => ctrl.dispose());
    return result;
  }

  Future<void> _removeCommutePin(int index) async {
    final ok = await ConfirmDialog.show(
      context,
      title: '지점 삭제',
      content: '이 출퇴근 알림 지점을 삭제할까요?',
      confirmLabel: '삭제',
      isDestructive: true,
    );
    if (ok == true) {
      await ref.read(settingsProvider.notifier).removeCommutePin(index);
    }
  }

  /// 드래그 중이면 실시간 위치, 아니면 저장된 지점 위치를 반환.
  LatLng _pinLatLng(int index, CommutePin pin) =>
      (index == _draggingPin && _dragLatLng != null)
      ? _dragLatLng!
      : LatLng(pin.lat, pin.lng);

  /// 지점 핀을 길게 누르면 이동 모드 진입(핀이 커지고 빨간색으로 표시됨).
  void _onPinDragStart(int index) {
    setState(() {
      _draggingPin = index;
      _dragLatLng = null; // 첫 이동 전까지는 저장된 위치 유지
    });
    _showToastMessage('드래그하여 지점 위치를 옮기세요');
  }

  /// 즐겨찾기를 길게 누르면 이동 모드(별이 커짐) — 끌어서 놓으면 그 위치로 저장.
  void _onFavDragStart(int index) {
    setState(() {
      _draggingFav = index;
      _dragLatLng = null; // 첫 이동 전까지는 저장된 위치 유지
    });
    _showToastMessage('드래그하여 즐겨찾기 위치를 옮기세요');
  }

  Future<void> _onFavDragEnd(int index) async {
    final latlng = _dragLatLng;
    setState(() {
      _draggingFav = null;
      _dragLatLng = null;
    });
    if (latlng == null || index >= _favorites.length) return;
    final points = [..._favorites];
    points[index] = points[index].copyWith(
      lat: latlng.latitude,
      lng: latlng.longitude,
    );
    if (await _saveFavData(_favData.copyWith(points: points)) && mounted) {
      _showToastMessage('즐겨찾기 위치를 이동했습니다');
    }
  }

  /// 드래그 중: 손가락 화면 좌표를 지도 위경도로 변환해 핀을 따라 이동.
  void _onPinDragUpdate(Offset globalPosition) {
    if (_draggingPin == null && _draggingFav == null) return;
    final box = _mapStackKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return;
    final local = box.globalToLocal(globalPosition);
    final latlng = _mapController.camera.pointToLatLng(
      math.Point(local.dx, local.dy),
    );
    setState(() => _dragLatLng = latlng);
  }

  /// 드래그 종료: 변경된 위치를 저장하고 이동 모드 해제.
  Future<void> _onPinDragEnd(int index) async {
    final latlng = _dragLatLng;
    setState(() {
      _draggingPin = null;
      _dragLatLng = null;
    });
    if (latlng != null) {
      await ref
          .read(settingsProvider.notifier)
          .updateCommutePinLocation(index, latlng.latitude, latlng.longitude);
      if (mounted) _showToastMessage('지점 위치를 이동했습니다');
    }
  }

  /// 이동경로/찍은 좌표를 누르면 저장 시각을 토스트로 표시한다.
  void _showTrackTime(TrackPoint p) {
    final t = p.timestamp;
    final hh = t.hour.toString().padLeft(2, '0');
    final mm = t.minute.toString().padLeft(2, '0');
    final ss = t.second.toString().padLeft(2, '0');
    final label = p.marked ? '찍은 좌표' : '이동경로';
    _showToastMessage('$label 저장 시각 $hh:$mm:$ss');
  }

  // 경로 마커 탭: 측정 모드면 그 점에 스냅해 측정 점 추가(거리·시간·속도용),
  // 아니면 저장 시각 토스트.
  void _onTrackMarkerTap(TrackPoint p, List<TrackPoint> track) {
    if (_measureMode) {
      final idx = track.indexOf(p);
      setState(
        () => _measureAdd(
          LatLng(p.lat, p.lng),
          p.timestamp,
          idx >= 0 ? idx : null,
        ),
      );
      return;
    }
    _showTrackTime(p);
  }

  /// 체류지점을 누르면 머문 시간대와 체류 시간을 토스트로 표시한다.
  void _showStayInfo(StayPoint p) {
    final mins = p.dwell.inMinutes;
    final dur = mins >= 60 ? '${mins ~/ 60}시간 ${mins % 60}분' : '$mins분';
    _showToastMessage(
      '체류 ${DateFormatter.toTimeString(p.start)}~${DateFormatter.toTimeString(p.end)} ($dur)',
    );
  }

  /// 경로 표시 중, 탭 위치에서 화면상 가장 가까운 이동지점의 시각을 토스트로 표시.
  /// 확대하지 않아 점이 안 보이는 상태에서도 경로 선을 눌러 시간을 확인할 수 있다.
  /// 가까운 지점이 있어 표시했으면 true.
  bool _showNearestTrackTime(LatLng tapped, List<TrackPoint> track) {
    if (track.isEmpty || !_showTrack) return false;
    final MapCamera cam;
    try {
      cam = _mapController.camera;
    } catch (_) {
      return false;
    }
    final tapSp = cam.latLngToScreenPoint(tapped);
    double best = double.infinity;
    TrackPoint? nearest;
    for (final p in track) {
      final sp = cam.latLngToScreenPoint(LatLng(p.lat, p.lng));
      final dx = sp.x - tapSp.x, dy = sp.y - tapSp.y;
      final d2 = dx * dx + dy * dy;
      if (d2 < best) {
        best = d2;
        nearest = p;
      }
    }
    if (nearest != null && best <= 44 * 44) {
      _showTrackTime(nearest);
      return true;
    }
    return false;
  }

  /// 이동경로/찍은 좌표를 길게 누르면 삭제 여부를 확인하고 MD 파일에서 제거한다.
  Future<void> _confirmDeleteTrackPoint(TrackPoint p) async {
    final label = p.marked ? '찍은 좌표' : '이동경로 좌표';
    final time = DateFormatter.toTimeString(p.timestamp);
    final ok = await ConfirmDialog.show(
      context,
      title: '$label 삭제',
      content: '$time 좌표를 삭제할까요?',
      confirmLabel: '삭제',
      isDestructive: true,
    );
    if (ok != true || !mounted) return;
    final savePath = ref.read(settingsProvider).valueOrNull?.savePath ?? '';
    if (savePath.isEmpty) return;
    final remaining = _trackPoints
        .where(
          (q) =>
              !(q.lat == p.lat &&
                  q.lng == p.lng &&
                  q.timestamp == p.timestamp &&
                  q.marked == p.marked),
        )
        .toList();
    await ref
        .read(memoRepositoryProvider)
        .replaceTrackPoints(_loadedDate, remaining, savePath);
    if (!mounted) return;
    setState(() => _trackPoints = remaining);
    _showToastMessage('$label를 삭제했습니다');
  }

  @override
  Widget build(BuildContext context) {
    final showTrackingButton =
        ref.watch(settingsProvider).valueOrNull?.showTrackingButton ?? true;
    final commuteEnabled = ref.watch(
      settingsProvider.select(
        (s) => s.valueOrNull?.commuteAlarmEnabled ?? false,
      ),
    );
    final commutePins = ref.watch(
      settingsProvider.select(
        (s) => s.valueOrNull?.commutePins ?? const <CommutePin>[],
      ),
    );
    final commuteRadius = ref.watch(
      settingsProvider.select((s) => s.valueOrNull?.commuteRadius ?? 200),
    );
    final commuteActive = ref.watch(
      settingsProvider.select((s) => s.valueOrNull?.commuteAlarmActive ?? true),
    );
    // 시간대 필터 적용된 지점 목록(렌더링 전반에서 이 목록을 사용).
    final dataRange = _dataMinuteRange();
    // 메모 지점 숨김 시 isMemo 지점 제외. 시간대 필터도 함께 적용.
    // 조과(🎣) 지점은 '조과 마커'(_showCatchPoints) 토글로 표시 — 그래프 창과 독립.
    final fPoints = _points.where((p) {
      if (p.isCatch &&
          (!_showCatchPoints || _hiddenCatchSpecies.contains(p.species))) {
        return false;
      }
      // 조과 카운트 지점은 isMemo=true이기도 하므로, 메모 토글은 순수 메모에만 적용
      // (조과 지점은 위의 _showCatchPoints 조건만 따른다).
      if (!_showMemoPoints && p.isMemo && !p.isCatch) return false;
      return _passMinute(p.timestamp);
    }).toList();
    final fTrack = _timeFilter == null
        ? _trackPoints
        : _trackPoints.where((p) => _passMinute(p.timestamp)).toList();
    // 라인·거리용 메모 배치는 실제 좌표 그대로(분산 없음). 마커 표시는 클러스터로.
    final placed = [for (final p in fPoints) _PlacedPoint(p, p.lat, p.lng)];
    final memoClusters = _clusterMemoPoints(fPoints);
    // 사진 지도에 올릴 항목(고른 기간)
    final photoShown = _showPhotoMap
        ? filterByMonths(_photoAll, _photoRange)
        : const <GeoMedia>[];
    // 같은 자리에 겹친 서로 다른 종류는 항상 부채꼴로 펼친다. labelPoints = 겹치지
    // 않은 단독 지점(시간 라벨 대상).
    final clusterMarkers = <Marker>[];
    final labelPoints = <_TimeLabel>[];
    _layoutClusters(memoClusters, clusterMarkers, labelPoints);
    final markerThreshold = _thresholdDeg();
    final placedSorted = List<_PlacedPoint>.from(placed)
      ..sort((a, b) => a.point.timestamp.compareTo(b.point.timestamp));
    final markedCount = fTrack.where((p) => p.marked).length;
    // 메모 타임스탬프를 파일명 날짜 + HH:mm 으로 재구성해 트래킹과 동일한 기준으로 비교
    DateTime memoFullTs(_PlacedPoint p) => DateTime(
      _loadedDate.year,
      _loadedDate.month,
      _loadedDate.day,
      p.point.timestamp.hour,
      p.point.timestamp.minute,
    );
    // 연결선: 현재 '보이는' 모든 마커(메모·조과·현황 + 이동경로)를 시간순 단일 선으로.
    // 이동경로 점·체류지점은 route 토글(_showTrack) ON일 때만 노드로 포함(찍은 좌표는 항상 포함).
    final lineNodes = <MapEntry<DateTime, LatLng>>[
      for (final p in placedSorted)
        MapEntry(memoFullTs(p), LatLng(p.point.lat, p.point.lng)),
      for (final p in fTrack)
        if (_showTrack || p.marked) MapEntry(p.timestamp, LatLng(p.lat, p.lng)),
      // 체류지점도 도착 시각 기준으로 연결(기준점이 경로 점과 다를 수 있음). 표시 조건은 마커와 동일.
      if (_showTrack)
        for (final p in _stayPoints)
          if (_timeFilter == null || _passMinute(p.start))
            MapEntry(p.start, LatLng(p.lat, p.lng)),
    ]..sort((a, b) => a.key.compareTo(b.key));
    final linePoints = lineNodes.map((e) => e.value).toList();
    final lineNodeCount = lineNodes.length; // 연결 가능한 보이는 노드 수
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        // < 날짜 > : 화살표로 이전날·다음날, 날짜를 누르면 달력.
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              icon: const Icon(Icons.chevron_left),
              tooltip: '이전날',
              visualDensity: VisualDensity.compact,
              onPressed: () => _shiftDay(-1),
            ),
            InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: _pickDate,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
                child: Text(DateFormatter.toDateString(_loadedDate)),
              ),
            ),
            IconButton(
              icon: const Icon(Icons.chevron_right),
              tooltip: '다음날',
              visualDensity: VisualDensity.compact,
              // 오늘이면 다음날로 갈 수 없다.
              onPressed: _isToday(_loadedDate) ? null : () => _shiftDay(1),
            ),
          ],
        ),
        actions: [
          // 지도 전환(표준→위성→해양 순환). 비표준일 때 강조색. (날짜 선택은 날짜를 누름)
          IconButton(
            icon: Icon(
              _baseMap == 1
                  ? Icons.satellite_alt
                  : _baseMap == 2
                  ? Icons.waves
                  : Icons.map,
              color: _baseMap == 0
                  ? null
                  : Theme.of(context).colorScheme.primary,
            ),
            tooltip: '지도 종류',
            onPressed: () {
              setState(() => _baseMap = (_baseMap + 1) % 3);
              _saveBaseMap();
              _showToastMessage('지도: ${_baseMapNames[_baseMap]}');
            },
          ),
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: '새로고침',
            onPressed: _reloadCurrentDate,
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: Stack(
              key: _mapStackKey,
              children: [
                FlutterMap(
                  key: ValueKey('${_loadedDate.toIso8601String()}#$_reloadSeq'),
                  mapController: _mapController,
                  options: MapOptions(
                    initialCameraFit: widget.targetLat != null
                        ? null
                        : _cameraFit(),
                    initialCenter: widget.targetLat != null
                        ? LatLng(widget.targetLat!, widget.targetLng!)
                        : _initialCenter,
                    initialZoom: widget.targetLat != null ? 16 : 15,
                    onMapReady: () {
                      if (widget.targetLat != null && mounted) {
                        _mapController.move(
                          LatLng(widget.targetLat!, widget.targetLng!),
                          16,
                        );
                      }
                    },
                    onTap: (_, latlng) {
                      // 측정 모드일 때만 거리 측정 점 추가. 경로 점 근처면 스냅해 시각도 기록
                      // (시작/끝 점 시각으로 시간·평균속도 계산). 그 외엔 좌표만(거리만).
                      if (_measureMode) {
                        // 경로가 보일 때만 경로 점에 스냅(마커를 눌러 선택하는 개념).
                        final idx = _showTrack
                            ? _nearestTrackIdx(latlng, fTrack)
                            : -1;
                        setState(() {
                          if (idx >= 0) {
                            final tp = fTrack[idx];
                            _measureAdd(
                              LatLng(tp.lat, tp.lng),
                              tp.timestamp,
                              idx,
                            );
                          } else {
                            _measureAdd(latlng, null, null);
                          }
                        });
                        return;
                      }
                      _showNearestTrackTime(latlng, fTrack);
                    },
                    onLongPress: (_, latlng) => _onMapLongPress(latlng),
                    onPositionChanged: (camera, hasGesture) {
                      // 손으로 움직이거나 확대·축소해도 따라가기는 유지, 잠시 되돌리기만 멈춤.
                      if (hasGesture && _followMode) {
                        _followPause.onGesture(DateTime.now());
                      }
                      if ((camera.zoom - _zoom).abs() >= 0.5) {
                        setState(() => _zoom = camera.zoom);
                      }
                    },
                  ),
                  children: [
                    ..._baseMapLayers(),
                    // 출퇴근 알림 지점: 반경 원 + 핀(탭하면 삭제, 길게 눌러 드래그 이동)
                    if (commuteEnabled &&
                        commuteActive &&
                        commutePins.isNotEmpty) ...[
                      CircleLayer(
                        circles: [
                          for (var i = 0; i < commutePins.length; i++)
                            CircleMarker(
                              point: _pinLatLng(i, commutePins[i]),
                              radius: commuteRadius.toDouble(),
                              useRadiusInMeter: true,
                              color: const Color(0x2218A0FF),
                              borderColor: const Color(0xFF1976D2),
                              borderStrokeWidth: 2,
                            ),
                        ],
                      ),
                      MarkerLayer(
                        markers: [
                          for (var i = 0; i < commutePins.length; i++)
                            Marker(
                              point: _pinLatLng(i, commutePins[i]),
                              width: 40,
                              height: 40,
                              child: GestureDetector(
                                onTap: () => _removeCommutePin(i),
                                onLongPressStart: (_) => _onPinDragStart(i),
                                onLongPressMoveUpdate: (d) =>
                                    _onPinDragUpdate(d.globalPosition),
                                onLongPressEnd: (_) => _onPinDragEnd(i),
                                child: Icon(
                                  Icons.train,
                                  color: _draggingPin == i
                                      ? const Color(0xFFD32F2F)
                                      : const Color(0xFF1976D2),
                                  size: _draggingPin == i ? 40 : 32,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                    // 연결(_showLines): 보이는 모든 마커를 시간순 단일 선으로 연결.
                    // 이동경로만 켜진 경우엔 트랙 점들을 잇는 기존 경로선과 동일해진다.
                    if (_showLines && linePoints.length >= 2) ...[
                      PolylineLayer(
                        polylines: [
                          Polyline(
                            points: linePoints,
                            color: const Color(0xFFFF6D00),
                            strokeWidth: 6.0,
                          ),
                        ],
                      ),
                      // 진행 방향 화살표(선 안, 화면 픽셀 균일 간격)
                      MarkerLayer(markers: _directionArrows(linePoints)),
                    ],
                    // 이동경로 좌표: 길게 누르면 삭제할 수 있게 마커로 렌더(투명한 큰
                    // 히트 영역 안에 작은 점). 겹칠 때 선 모양이 흐트러지지 않도록 충분히
                    // 확대(줌 ≥ 15)했을 때만 표시하고, 축소 상태에선 선만 깔끔히 보인다.
                    if ((_showTrack || _showTimes) &&
                        fTrack.isNotEmpty &&
                        _zoom >= 13.0)
                      MarkerLayer(
                        markers: [
                          for (final p in fTrack)
                            if (!p.marked &&
                                !_routePointHidden(
                                  p,
                                  markerThreshold,
                                  fPoints,
                                  fTrack,
                                ))
                              Marker(
                                point: LatLng(p.lat, p.lng),
                                width: 24,
                                height: 24,
                                child: GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: () => _onTrackMarkerTap(p, fTrack),
                                  onLongPress: () =>
                                      _confirmDeleteTrackPoint(p),
                                  child: Center(
                                    child: Container(
                                      width: 9,
                                      height: 9,
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: const Color(0xCCFF6D00),
                                        border: Border.all(
                                          color: Colors.white,
                                          width: 1,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                        ],
                      ),
                    // 사용자가 '좌표 찍기'로 남긴 지점: 항상 눈에 띄는 체크 표시로 렌더.
                    // 연결선(폴리라인)보다 뒤에 두어 선이 체크 표시를 덮지 않게 한다.
                    if (markedCount > 0)
                      MarkerLayer(
                        markers: [
                          for (final p in fTrack)
                            if (p.marked)
                              Marker(
                                point: LatLng(p.lat, p.lng),
                                width: 30,
                                height: 30,
                                child: GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: () => _onTrackMarkerTap(p, fTrack),
                                  onLongPress: () =>
                                      _confirmDeleteTrackPoint(p),
                                  child: Container(
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: const Color(0xFF6A1B9A),
                                      border: Border.all(
                                        color: Colors.white,
                                        width: 2,
                                      ),
                                      boxShadow: const [
                                        BoxShadow(
                                          blurRadius: 4,
                                          color: Color(0x66000000),
                                        ),
                                      ],
                                    ),
                                    child: const Center(
                                      child: CheckMark(
                                        size: 20,
                                        strokeWidth: 3.0,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                        ],
                      ),
                    // 즐겨찾기 포인트: ⭐ 마커, 확대(줌 12 이상)하면 이름도 표시. 탭하면 정보·수정·삭제,
                    // 길게 눌러 끌면 위치 이동.
                    if (_showFavorites && _favorites.isNotEmpty)
                      MarkerLayer(
                        markers: [
                          for (var i = 0; i < _favorites.length; i++)
                            if (!_hiddenFavCats.contains(
                              _favorites[i].category,
                            ))
                              Marker(
                                point:
                                    (i == _draggingFav && _dragLatLng != null)
                                    ? _dragLatLng!
                                    : LatLng(
                                        _favorites[i].lat,
                                        _favorites[i].lng,
                                      ),
                                // 별(26)이 좌표 정중앙에 오도록 위 26 빈칸 + 별 + 아래 이름칸(26).
                                width: 120,
                                height: 78,
                                child: GestureDetector(
                                  behavior: HitTestBehavior.deferToChild,
                                  onTap: () => _showFavoriteSheet(i),
                                  onLongPressStart: (_) => _onFavDragStart(i),
                                  onLongPressMoveUpdate: (d) =>
                                      _onPinDragUpdate(d.globalPosition),
                                  onLongPressEnd: (_) => _onFavDragEnd(i),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const SizedBox(height: 26),
                                      Container(
                                        width: 26,
                                        height: 26,
                                        decoration: BoxDecoration(
                                          shape: BoxShape.circle,
                                          color: Color(
                                            _favData.colorOf(
                                              _favorites[i].category,
                                            ),
                                          ),
                                          // 이동 중이면 빨간 굵은 테두리.
                                          border: _draggingFav == i
                                              ? Border.all(
                                                  color: const Color(
                                                    0xFFD32F2F,
                                                  ),
                                                  width: 3,
                                                )
                                              : Border.all(
                                                  color: Colors.white,
                                                  width: 1.5,
                                                ),
                                          boxShadow: const [
                                            BoxShadow(
                                              blurRadius: 3,
                                              color: Color(0x66000000),
                                            ),
                                          ],
                                        ),
                                        child: const Icon(
                                          Icons.star,
                                          color: Colors.white,
                                          size: 16,
                                        ),
                                      ),
                                      if (_zoom >= 12)
                                        Container(
                                          margin: const EdgeInsets.only(top: 2),
                                          constraints: const BoxConstraints(
                                            maxHeight: 22,
                                          ),
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 4,
                                            vertical: 1,
                                          ),
                                          decoration: BoxDecoration(
                                            color: const Color(0xCCFFFFFF),
                                            borderRadius: BorderRadius.circular(
                                              4,
                                            ),
                                          ),
                                          child: Text(
                                            _favorites[i].name,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 11,
                                              color: Colors.black87,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                        ],
                      ),
                    // 자동 감지된 체류지점: 이동경로(route) 토글과 함께 노출. 탭하면 체류 시간 표시.
                    if (_showTrack && _stayPoints.isNotEmpty)
                      MarkerLayer(
                        markers: [
                          for (final p in _stayPoints)
                            if (_timeFilter == null || _passMinute(p.start))
                              Marker(
                                point: LatLng(p.lat, p.lng),
                                width: 34,
                                height: 34,
                                child: GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: () => _showStayInfo(p),
                                  // 터치 영역(34)은 유지하고 보이는 아이콘만 2/3(23), 이동경로와 같은 색.
                                  child: Center(
                                    child: Container(
                                      width: 23,
                                      height: 23,
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: const Color(0xFFFF6D00),
                                        border: Border.all(
                                          color: Colors.white,
                                          width: 1.5,
                                        ),
                                        boxShadow: const [
                                          BoxShadow(
                                            blurRadius: 3,
                                            color: Color(0x66000000),
                                          ),
                                        ],
                                      ),
                                      child: const Center(
                                        child: Icon(
                                          Icons.pause,
                                          color: Colors.white,
                                          size: 12,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                        ],
                      ),
                    // ── 거리 측정 자: 연결선 + 번호 점 + (옵션) 구간거리 라벨 ──
                    if (_measurePoints.length >= 2)
                      PolylineLayer(
                        polylines: [
                          Polyline(
                            points: _measurePathPoints(fTrack),
                            color: const Color(0xFFFFC107),
                            strokeWidth: 3,
                          ),
                        ],
                      ),
                    if (_measureShowSeg && _measurePoints.length >= 2)
                      MarkerLayer(
                        markers: [
                          for (int i = 0; i < _measurePoints.length - 1; i++)
                            Marker(
                              point: LatLng(
                                (_measurePoints[i].latitude +
                                        _measurePoints[i + 1].latitude) /
                                    2,
                                (_measurePoints[i].longitude +
                                        _measurePoints[i + 1].longitude) /
                                    2,
                              ),
                              width: 72,
                              height: 20,
                              child: Container(
                                alignment: Alignment.center,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 4,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(0xCC6A1B9A),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text(
                                  _fmtDistanceKm(_measureSegKm(fTrack, i)),
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 10,
                                  ),
                                  textAlign: TextAlign.center,
                                ),
                              ),
                            ),
                        ],
                      ),
                    if (_measurePoints.isNotEmpty)
                      MarkerLayer(
                        markers: [
                          for (int i = 0; i < _measurePoints.length; i++)
                            Marker(
                              point: _measurePoints[i],
                              width: 22,
                              height: 22,
                              child: Container(
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: const Color(0xFFFFC107),
                                  border: Border.all(
                                    color: Colors.white,
                                    width: 2,
                                  ),
                                ),
                                child: Text(
                                  '${i + 1}',
                                  style: const TextStyle(
                                    color: Colors.black,
                                    fontSize: 10,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    // 지점 마커: 같은 종류는 묶음(개수), 겹친 다른 종류는 부채꼴로 펼침.
                    MarkerLayer(markers: clusterMarkers),
                    // 사진 지도: 썸네일 묶음(확대할수록 펼쳐짐, 누르면 그 묶음 + 화면 안 사진 목록).
                    if (_showPhotoMap)
                      PhotoClusterLayer(
                        items: photoShown,
                        savePath: _savePath,
                        onTap: (tapped, others) => showPhotoListSheet(
                          context,
                          tapped,
                          _savePath,
                          others: others,
                        ),
                      ),
                    // 시간 표시: 겹치지 않은 단독 지점에만(묶음·펼침 지점은 시트/선택으로 확인)
                    if (_showTimes)
                      MarkerLayer(
                        markers: [
                          for (final p in labelPoints)
                            Marker(
                              point: LatLng(p.lat, p.lng),
                              width: 220,
                              height: 160,
                              alignment: Alignment.center,
                              // 단독은 마커 위(−26px). 펼친 마커는 그 부채꼴 '방향 바깥쪽'으로
                              // 더 밀어(×2.5) 라벨끼리 마커처럼 벌어지게 한다(겹침 방지).
                              child: Center(
                                child: Transform.translate(
                                  offset: p.offset == Offset.zero
                                      ? const Offset(0, -26)
                                      : p.offset * 2.5,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 3,
                                      vertical: 1,
                                    ),
                                    decoration: BoxDecoration(
                                      color: const Color(0xCC000000),
                                      borderRadius: BorderRadius.circular(3),
                                    ),
                                    child: Text(
                                      p.text,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 10,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    if (_showTimes && fTrack.isNotEmpty)
                      MarkerLayer(
                        markers: [
                          // 메모·조과 겹침 생략 + 라벨 솎기 + 왕복 겹침 세로 어긋트림.
                          for (final e in _spacedTrackLabels(
                            fTrack,
                            fPoints,
                            markerThreshold,
                          ))
                            Marker(
                              point: LatLng(e.tp.lat, e.tp.lng),
                              width: 60,
                              height: 100,
                              alignment: Alignment.center,
                              // Align으로 Container가 내용 크기로 줄게 한 뒤 세로 이동
                              // (Transform은 제약을 완화하지 않아 바로 쓰면 박스 전체로 커진다).
                              child: Align(
                                alignment: Alignment.center,
                                child: Transform.translate(
                                  // 포인트 위(-16) + 겹침 회피용 세로 어긋트림(yOff).
                                  offset: Offset(0, -16 + e.yOff),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 3,
                                      vertical: 1,
                                    ),
                                    decoration: BoxDecoration(
                                      color: const Color(0xCCFF6D00),
                                      borderRadius: BorderRadius.circular(3),
                                    ),
                                    child: Text(
                                      '${e.tp.timestamp.hour.toString().padLeft(2, '0')}'
                                      ':${e.tp.timestamp.minute.toString().padLeft(2, '0')}',
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 10,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    // 현재위치 역펄스: 바깥 원이 중심으로 붕괴 후 점이 번쩍(3초).
                    // 따라가기 중 내 위치: 진행 방향 화살표(방향을 모르면 점).
                    if (_followMode && _followPos != null)
                      MarkerLayer(
                        markers: [
                          Marker(
                            point: _followPos!,
                            width: 76,
                            height: 76,
                            child: _buildFollowMarker(),
                          ),
                        ],
                      ),
                    if (_currentLocMarker != null)
                      MarkerLayer(
                        markers: [
                          Marker(
                            point: _currentLocMarker!,
                            width: 96,
                            height: 96,
                            child: IgnorePointer(
                              child: AnimatedBuilder(
                                animation: _pulseCtrl,
                                builder: (_, _) => CustomPaint(
                                  painter: _PulsePainter(
                                    _pulseCtrl.value,
                                    const Color(0xFFFF6D00),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    // 지도 출처 표기(베이스맵별). 우하단 작은 배지.
                    RichAttributionWidget(
                      alignment: AttributionAlignment.bottomLeft,
                      showFlutterMapAttribution: false,
                      attributions: [
                        TextSourceAttribution(_baseMapAttribution()),
                      ],
                    ),
                  ],
                ),
                // 조과 보기 패널: 조위 사인곡선 + 시간당 조과 막대. 제목줄을 잡고 드래그 이동.
                if (_showCatchChart) _buildChartPanel(context),
                // 선택된 마커 팝업
                if (_selected != null)
                  Positioned(
                    left: 12,
                    right: 12,
                    // 이 Stack은 광고배너(=내비바 inset 예약) 위에 있으므로 여기서 inset을
                    // 또 더하면 이중이 된다. 12만 띄운다.
                    bottom: 12,
                    child: _PointPopup(
                      point: _selected!,
                      savePath: _savePath,
                      galleryItems: _dayMediaItems(),
                      onClose: () => setState(() => _selected = null),
                    ),
                  ),
                // 거리 측정 패널(측정 모드) — 총 거리 + [구간거리 표시][되돌리기][종료].
                if (_measureMode)
                  Positioned(
                    left: 12,
                    right: 12,
                    bottom: 12,
                    child: Material(
                      elevation: 4,
                      borderRadius: BorderRadius.circular(12),
                      color: Theme.of(context)
                          .colorScheme
                          .surfaceContainerHighest
                          .withValues(alpha: 0.96),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(14, 8, 8, 6),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Icon(
                                  Icons.straighten,
                                  size: 18,
                                  color: Theme.of(context).colorScheme.primary,
                                ),
                                const SizedBox(width: 6),
                                const Text(
                                  '거리 측정',
                                  style: TextStyle(fontWeight: FontWeight.bold),
                                ),
                                const Spacer(),
                                Text(
                                  _measurePoints.length < 2
                                      ? '점 ${_measurePoints.length}개'
                                      : '총 ${_fmtDistanceKm(_measureTotalKm(fTrack))}',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 15,
                                    color: Theme.of(
                                      context,
                                    ).colorScheme.primary,
                                  ),
                                ),
                              ],
                            ),
                            Row(
                              children: [
                                TextButton.icon(
                                  onPressed: _measurePoints.length >= 2
                                      ? () => setState(
                                          () => _measureShowSeg =
                                              !_measureShowSeg,
                                        )
                                      : null,
                                  icon: Icon(
                                    _measureShowSeg
                                        ? Icons.visibility_off
                                        : Icons.straighten,
                                    size: 16,
                                  ),
                                  label: Text(
                                    _measureShowSeg ? '구간 숨김' : '거리 표시',
                                  ),
                                ),
                                TextButton.icon(
                                  onPressed: _measurePoints.isNotEmpty
                                      ? () => setState(_measureUndo)
                                      : null,
                                  icon: const Icon(Icons.undo, size: 16),
                                  label: const Text('되돌리기'),
                                ),
                                const Spacer(),
                                TextButton(
                                  onPressed: () => setState(() {
                                    _measureMode = false;
                                    _measureClear();
                                    _measureShowSeg = false;
                                  }),
                                  child: const Text('종료'),
                                ),
                              ],
                            ),
                            if (_measurePoints.length < 2)
                              Text(
                                '지도를 탭해 점을 찍으세요(경로 점은 자동 스냅)',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: Theme.of(
                                    context,
                                  ).colorScheme.onSurfaceVariant,
                                ),
                              )
                            else if (_measureSpeed(fTrack) case final s?)
                              GestureDetector(
                                onTap: _toggleSpeedUnit,
                                child: Text(
                                  '시간 ${_fmtDuration(s.elapsed)} · 평균 '
                                  '${(_speedKnots ? s.kmh / 1.852 : s.kmh).toStringAsFixed(1)}'
                                  ' ${_speedKnots ? 'kt' : 'km/h'}',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: Theme.of(
                                      context,
                                    ).colorScheme.primary,
                                  ),
                                ),
                              )
                            else
                              Text(
                                '시작·끝을 경로 점에 맞추면 시간·속도도 표시돼요',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: Theme.of(
                                    context,
                                  ).colorScheme.onSurfaceVariant,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                // GPS 없음 안내 (메모 GPS + 트래킹 포인트 모두 없을 때만 표시)
                if (_points.isEmpty &&
                    _trackPoints.isEmpty &&
                    !_dismissedNoGpsCard)
                  Center(
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        Card(
                          margin: const EdgeInsets.all(24),
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(
                                      Icons.location_off_outlined,
                                      size: 22,
                                    ),
                                    const SizedBox(width: 8),
                                    const Text('GPS 정보가 있는 메모가 없습니다'),
                                  ],
                                ),
                                TextButton(
                                  onPressed: _pickDate,
                                  child: const Text('다른 날짜 불러오기'),
                                ),
                              ],
                            ),
                          ),
                        ),
                        Positioned(
                          top: 12,
                          right: 12,
                          child: GestureDetector(
                            onTap: () =>
                                setState(() => _dismissedNoGpsCard = true),
                            child: Container(
                              width: 24,
                              height: 24,
                              decoration: const BoxDecoration(
                                shape: BoxShape.circle,
                                color: Color(0xFF9E9E9E),
                              ),
                              child: const Icon(
                                Icons.close,
                                size: 14,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                // 시간대 필터 바(상단): 하나의 RangeSlider로 시작·종료 시간 동시 설정.
                // 사진 지도 기간 막대(첫 기록 달 ~ 이번 달)
                if (_showPhotoMap)
                  Positioned(
                    top: 8,
                    left: 8,
                    right: 56,
                    child: PhotoPeriodBar(
                      all: _photoAll,
                      range: _photoRange,
                      onChanged: _setPhotoRange,
                    ),
                  ),
                if (_showTimeFilter && dataRange != null && !_showPhotoMap)
                  Positioned(
                    top: 8,
                    left: 8,
                    right: 56,
                    child: Material(
                      elevation: 3,
                      borderRadius: BorderRadius.circular(10),
                      color: Theme.of(context)
                          .colorScheme
                          .surfaceContainerHighest
                          .withValues(alpha: 0.95),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(12, 4, 6, 4),
                        child: () {
                          final lo = dataRange.$1;
                          final hi = dataRange.$2;
                          final cur = _timeFilter ?? RangeValues(lo, hi);
                          final start = cur.start.clamp(lo, hi);
                          final end = cur.end.clamp(lo, hi);
                          final divisions = (hi - lo).round().clamp(1, 1440);
                          final cs = Theme.of(context).colorScheme;

                          // 탭하면 시간 선택기(수동 입력)로 시각 지정하는 필드
                          Widget field(
                            String label,
                            double val,
                            bool isStart,
                          ) => InkWell(
                            onTap: () => _pickFilterTime(isStart, lo, hi),
                            borderRadius: BorderRadius.circular(8),
                            child: Container(
                              padding: const EdgeInsets.fromLTRB(9, 5, 7, 5),
                              decoration: BoxDecoration(
                                color: cs.surface.withValues(alpha: 0.55),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(color: cs.outlineVariant),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    '$label ',
                                    style: TextStyle(
                                      fontSize: 11,
                                      color: cs.onSurfaceVariant,
                                    ),
                                  ),
                                  Text(
                                    _minToHm(val),
                                    style: const TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  const SizedBox(width: 3),
                                  Icon(
                                    Icons.edit,
                                    size: 12,
                                    color: cs.onSurfaceVariant,
                                  ),
                                ],
                              ),
                            ),
                          );

                          return Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Row(
                                children: [
                                  field('시작', start, true),
                                  const Padding(
                                    padding: EdgeInsets.symmetric(
                                      horizontal: 5,
                                    ),
                                    child: Text('~'),
                                  ),
                                  field('종료', end, false),
                                  const Spacer(),
                                  if (_timeFilter != null)
                                    TextButton(
                                      onPressed: () =>
                                          setState(() => _timeFilter = null),
                                      style: TextButton.styleFrom(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 6,
                                        ),
                                        minimumSize: const Size(0, 30),
                                        tapTargetSize:
                                            MaterialTapTargetSize.shrinkWrap,
                                      ),
                                      child: const Text(
                                        '전체',
                                        style: TextStyle(fontSize: 12),
                                      ),
                                    ),
                                  GestureDetector(
                                    onTap: () =>
                                        setState(() => _showTimeFilter = false),
                                    child: const Padding(
                                      padding: EdgeInsets.all(4),
                                      child: Icon(Icons.close, size: 18),
                                    ),
                                  ),
                                ],
                              ),
                              // 현재 필터 구간의 최초~최종 누적 이동거리.
                              Align(
                                alignment: Alignment.centerLeft,
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.straighten,
                                      size: 13,
                                      color: cs.primary,
                                    ),
                                    const SizedBox(width: 4),
                                    Text(
                                      '이동거리 '
                                      '${_fmtDistanceKm(_filteredTrackDistanceKm(start, end))}',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        color: cs.primary,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              // 아래 슬라이더(양쪽 핸들)로 드래그 조정 — 입력값과 동기화됨
                              SizedBox(
                                height: 30,
                                child: RangeSlider(
                                  min: lo,
                                  max: hi,
                                  divisions: divisions,
                                  values: RangeValues(start, end),
                                  labels: RangeLabels(
                                    _minToHm(start),
                                    _minToHm(end),
                                  ),
                                  onChanged: (v) =>
                                      setState(() => _timeFilter = v),
                                ),
                              ),
                            ],
                          );
                        }(),
                      ),
                    ),
                  ),
                // 현재 속도(기본 오른쪽 아래, 끌어서 이동).
                if (_speedoOn) _buildSpeedoPanel(context),
                // 우측 세로 툴바. 가로는 화면 우측 가장자리에 고정(세이프에어리어 반영).
                // 핸들을 끌면 세로 위치만 이동하고 저장·재사용. 미측정 첫 프레임은 화면 크기로 근사.
                Positioned(
                  right: 4 + MediaQuery.of(context).padding.right,
                  top: (_toolTop ?? (8 + MediaQuery.of(context).padding.top))
                      .clamp(0.0, _stackSize(context).height - 40),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Material(
                      color: Theme.of(context)
                          .colorScheme
                          .surfaceContainerHighest
                          .withValues(alpha: 0.92),
                      elevation: 2,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          // 드래그 핸들: 탭하면 버튼바 접기/펼치기, 끌면 위/아래로 이동(위치 저장).
                          GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () => setState(
                              () => _toolbarCollapsed = !_toolbarCollapsed,
                            ),
                            onPanUpdate: (d) {
                              final ts = _stackSize(context);
                              final curTop =
                                  _toolTop ??
                                  (8 + MediaQuery.of(context).padding.top);
                              setState(() {
                                _toolTop = (curTop + d.delta.dy).clamp(
                                  0.0,
                                  ts.height - 40,
                                );
                              });
                            },
                            onPanEnd: (_) => _savePanelPositions(),
                            child: SizedBox(
                              width: _toolW,
                              height: 22,
                              child: Icon(
                                Icons.drag_indicator,
                                size: 16,
                                color: Theme.of(context)
                                    .colorScheme
                                    .onSurfaceVariant
                                    .withValues(alpha: 0.7),
                              ),
                            ),
                          ),
                          if (!_toolbarCollapsed) ...[
                            const Divider(
                              height: 1,
                              thickness: 1,
                              indent: 6,
                              endIndent: 6,
                            ),
                            // 출퇴근 알림: 설정 마스터 토글이 켜진 경우에만 노출, 추적 켜고/끄기
                            if (commuteEnabled) ...[
                              _toolBtn(
                                commuteActive
                                    ? Icons.notifications_active
                                    : Icons.notifications_off_outlined,
                                commuteActive
                                    ? Theme.of(context).colorScheme.primary
                                    : Theme.of(context).colorScheme.onSurface
                                          .withValues(alpha: 0.4),
                                () {
                                  final next = !commuteActive;
                                  ref
                                      .read(settingsProvider.notifier)
                                      .updateCommuteActive(next);
                                  _showToastMessage(
                                    next ? '출퇴근 알림 켜짐' : '출퇴근 알림 꺼짐',
                                  );
                                },
                              ),
                              _divider(),
                            ],
                            // 현재 위치: 한 번 = 이동, 한 번 더 = 따라가기(+속도), 따라가기 중 = 해제
                            _toolBtn(
                              _followMode
                                  ? Icons.navigation
                                  : Icons.my_location,
                              _followMode
                                  ? Theme.of(context).colorScheme.primary
                                  : null,
                              _onLocateButton,
                            ),
                            _divider(),
                            // (지도 종류는 상단 바로 옮김)
                            // ── 마커 표시(종류별 켜기) ─────────────────
                            _toolBtn(
                              onLongPress: _openFavCategorySheet,
                              _showFavorites ? Icons.star : Icons.star_border,
                              _favorites.isNotEmpty
                                  ? (_showFavorites
                                        ? const Color(0xFFFFB300)
                                        : null)
                                  : Theme.of(context).colorScheme.onSurface
                                        .withValues(alpha: 0.3),
                              _favorites.isNotEmpty
                                  ? () {
                                      setState(
                                        () => _showFavorites = !_showFavorites,
                                      );
                                      // 켤 때: 모든 즐겨찾기가 한 화면에 보이게.
                                      if (_showFavorites) _fitFavorites();
                                      _showToastMessage(
                                        _showFavorites ? '즐겨찾기 표시' : '즐겨찾기 숨김',
                                      );
                                    }
                                  : () => _showToastMessage(
                                      '지도를 길게 눌러 즐겨찾기를 추가하세요',
                                    ),
                            ),
                            _toolBtn(
                              _showMemoPoints
                                  ? Icons.sticky_note_2
                                  : Icons.sticky_note_2_outlined,
                              _points.any((p) => p.isMemo && !p.isCatch)
                                  ? (_showMemoPoints
                                        ? Theme.of(context).colorScheme.primary
                                        : null)
                                  : Theme.of(context).colorScheme.onSurface
                                        .withValues(alpha: 0.3),
                              _points.any((p) => p.isMemo && !p.isCatch)
                                  ? () {
                                      setState(
                                        () =>
                                            _showMemoPoints = !_showMemoPoints,
                                      );
                                      _showToastMessage(
                                        _showMemoPoints
                                            ? '메모 지점 표시'
                                            : '메모 지점 숨김',
                                      );
                                    }
                                  : () => _showToastMessage('메모 지점이 없습니다'),
                            ),
                            if (showTrackingButton)
                              _toolBtn(
                                Icons.route, // 이동경로 점 표시(선은 '연결'로 그림)
                                _trackPoints.isNotEmpty
                                    ? (_showTrack
                                          ? Theme.of(
                                              context,
                                            ).colorScheme.primary
                                          : null)
                                    : Theme.of(context).colorScheme.onSurface
                                          .withValues(alpha: 0.3),
                                _trackPoints.isNotEmpty
                                    ? () {
                                        final nowOn = !_showTrack;
                                        setState(() => _showTrack = nowOn);
                                        _showToastMessage(
                                          nowOn ? '이동 경로 표시중' : '이동 경로 숨김',
                                        );
                                      }
                                    : () => _showToastMessage('이동 경로 기록이 없습니다'),
                              ),
                            // 사진 지도(모든 메모의 사진·영상, 기간 선택)
                            _toolBtn(
                              _showPhotoMap
                                  ? Icons.photo_library
                                  : Icons.photo_library_outlined,
                              _showPhotoMap
                                  ? Theme.of(context).colorScheme.primary
                                  : null,
                              _togglePhotoMap,
                            ),
                            _divider(),
                            // ── 연결(보이는 마커를 시간순 한 줄로) + 거리 ──
                            _toolBtn(
                              _showLines
                                  ? Icons.timeline
                                  : Icons.timeline_outlined,
                              lineNodeCount >= 2
                                  ? (_showLines
                                        ? Theme.of(context).colorScheme.primary
                                        : null)
                                  : Theme.of(context).colorScheme.onSurface
                                        .withValues(alpha: 0.3),
                              lineNodeCount >= 2
                                  ? () {
                                      setState(() => _showLines = !_showLines);
                                      _showToastMessage(
                                        _showLines ? '마커 연결 켜짐' : '마커 연결 꺼짐',
                                      );
                                    }
                                  : () => _showToastMessage(
                                      '연결할 마커가 2개 이상 필요합니다',
                                    ),
                            ),
                            // 거리 측정(자) 모드 토글. 지도를 탭해 점을 찍으면 구간·총 거리 계산.
                            _toolBtn(
                              Icons.straighten,
                              _measureMode
                                  ? Theme.of(context).colorScheme.primary
                                  : null,
                              () => setState(() {
                                _measureMode = !_measureMode;
                                _selected = null;
                                _measureClear();
                                _measureShowSeg = false;
                                _showToastMessage(
                                  _measureMode
                                      ? '거리 측정: 지도를 탭해 점을 찍으세요'
                                      : '거리 측정 종료',
                                );
                              }),
                            ),
                            _divider(),
                            // ── 오버레이(그래프·필터·시간) ─────────────
                            // 그래프 = 조과 마커 토글 겸용. 활성 표시는 '마커 표시' 기준이라
                            // 패널 ×로 닫아도(_showCatchChart=false) 마커가 켜져 있으면 활성 유지.
                            // 패널을 다시 보려면 버튼을 2번(끄기→켜기) 누르면 된다.
                            _toolBtn(
                              Icons.bar_chart, // 조위+시간당 조과 그래프 패널 + 조과 마커
                              // 조과가 없어도 물때·조위는 볼 수 있어야 하므로 항상 활성.
                              _showCatchPoints
                                  ? Theme.of(context).colorScheme.primary
                                  : null,
                              () {
                                final opening = !_showCatchPoints;
                                setState(() {
                                  _showCatchPoints = opening; // 조과 마커
                                  _showCatchChart = opening; // 그래프 패널
                                  _hiddenCatchSpecies = {}; // 켤/끌 때 숨김 초기화
                                });
                                // 열 때 물때가 없으면 자동 수집해 곡선을 채운다.
                                // (조과가 없어도 조위 곡선은 표시된다.)
                                if (opening) _ensureDayTides();
                              },
                            ),
                            _toolBtn(
                              Icons.filter_alt,
                              dataRange != null
                                  ? (_showTimeFilter || _timeFilter != null
                                        ? Theme.of(context).colorScheme.primary
                                        : null)
                                  : Theme.of(context).colorScheme.onSurface
                                        .withValues(alpha: 0.3),
                              dataRange != null
                                  ? () => setState(
                                      () => _showTimeFilter = !_showTimeFilter,
                                    )
                                  : () => _showToastMessage('필터할 시간 정보가 없습니다'),
                            ),
                            _toolBtn(
                              Icons.schedule,
                              (placed.isNotEmpty || _trackPoints.isNotEmpty)
                                  ? (_showTimes
                                        ? Theme.of(context).colorScheme.primary
                                        : null)
                                  : Theme.of(context).colorScheme.onSurface
                                        .withValues(alpha: 0.3),
                              (placed.isNotEmpty || _trackPoints.isNotEmpty)
                                  ? () {
                                      setState(() => _showTimes = !_showTimes);
                                      _showToastMessage(
                                        _showTimes ? '시간 표시 켜짐' : '시간 표시 꺼짐',
                                      );
                                    }
                                  : () => _showToastMessage('표시할 위치 정보가 없습니다'),
                            ),
                          ], // if (!_toolbarCollapsed)
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const AdBannerSlot(AdPlacement.map),
        ],
      ),
    );
  }

  bool get _hasVworld =>
      kVworldKey.isNotEmpty && !kVworldKey.startsWith('YOUR_');

  /// 위성 이미지 베이스(라벨 제외) — VWorld 위성, 키 없으면 Esri 위성.
  TileLayer _satelliteBase() => _hasVworld
      ? TileLayer(
          urlTemplate:
              'https://api.vworld.kr/req/wmts/1.0.0/$kVworldKey/Satellite/{z}/{y}/{x}.jpeg',
          userAgentPackageName: 'com.sgchoisg.nakkda',
          maxNativeZoom: 19,
        )
      : TileLayer(
          urlTemplate:
              'https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}',
          userAgentPackageName: 'com.sgchoisg.nakkda',
          maxNativeZoom: 19,
        );

  /// 베이스맵 타일 레이어(모드별).
  List<Widget> _baseMapLayers() {
    switch (_baseMap) {
      case 1: // 위성 + 한글 라벨
        return [_satelliteBase(), if (_hasVworld) _vworldHybridLayer()];
      case 2: // 해양·수심
        // 위성 베이스 위에 Esri Ocean 수심을 올린다. Esri Ocean은 데이터가 없는
        // 곳에 'Map data not yet available' placeholder 타일을 내보내므로,
        // 커스텀 TileProvider로 placeholder를 투명 처리해 아래 위성(지형)이 보이게 한다.
        return [
          _satelliteBase(),
          TileLayer(
            urlTemplate:
                'https://server.arcgisonline.com/ArcGIS/rest/services/Ocean/World_Ocean_Base/MapServer/tile/{z}/{y}/{x}',
            tileProvider: _OceanMaskTileProvider(),
            userAgentPackageName: 'com.sgchoisg.nakkda',
            // 한국 연안은 확대 10까지만 수심 데이터가 있고 11부터는 '데이터 없음' 타일이라
            // (투명 처리되어 위성만 보임) 10까지 받고 그 이상은 늘려서 보여준다.
            maxNativeZoom: 10,
          ),
          if (_hasVworld) _vworldHybridLayer(),
        ];
      default: // 표준(OSM)
        return [
          TileLayer(
            urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
            userAgentPackageName: 'com.sgchoisg.nakkda',
          ),
        ];
    }
  }

  /// VWorld Hybrid: 한글 지명·섬 이름·항로 라벨만 담긴 투명 오버레이.
  TileLayer _vworldHybridLayer() => TileLayer(
    urlTemplate:
        'https://api.vworld.kr/req/wmts/1.0.0/$kVworldKey/Hybrid/{z}/{y}/{x}.png',
    userAgentPackageName: 'com.sgchoisg.nakkda',
    maxNativeZoom: 19,
  );

  String _baseMapAttribution() {
    switch (_baseMap) {
      case 1:
        return (kVworldKey.isEmpty || kVworldKey.startsWith('YOUR_'))
            ? 'Esri · Maxar · Earthstar'
            : 'VWorld · 국토교통부';
      case 2:
        return 'Esri · VWorld';
      default:
        return '© OpenStreetMap';
    }
  }

  Widget _toolBtn(
    IconData icon,
    Color? color,
    VoidCallback? onPressed, {
    VoidCallback? onLongPress,
  }) {
    final btn = SizedBox(
      width: 40,
      height: 36, // 버튼 세로 간격 10% 축소(40→36)
      child: IconButton(
        iconSize: 20,
        padding: EdgeInsets.zero,
        icon: Icon(icon, color: color),
        onPressed: onPressed,
      ),
    );
    return onLongPress == null
        ? btn
        : GestureDetector(onLongPress: onLongPress, child: btn);
  }

  Widget _divider() =>
      const Divider(height: 1, thickness: 1, indent: 6, endIndent: 6);

  /// 조과 차트 패널. 제목줄을 드래그해 이동, ×로 닫기. 위치는 화면 안으로 클램프.
  Widget _buildChartPanel(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ts = _stackSize(context);
    final panelW = math.min(ts.width - 16, 520.0);
    final defLeft = (ts.width - panelW) / 2;
    final left = (_chartLeft ?? defLeft).clamp(0.0, ts.width - panelW);
    // bottom=0 → 광고(스택 하단) 바로 위에 붙음. 위로 드래그하면 bottom 증가.
    final maxBottom = (ts.height - 48).clamp(0.0, double.infinity);
    final bottom = (_chartBottom ?? 0.0).clamp(0.0, maxBottom);
    return Positioned(
      left: left,
      bottom: bottom,
      width: panelW,
      child: Material(
        elevation: 4,
        borderRadius: BorderRadius.circular(12),
        color: cs.surfaceContainerHighest.withValues(alpha: 0.96),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 4, 10, 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 드래그 핸들 겸 제목줄
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onPanUpdate: (d) => setState(() {
                  _chartLeft = (left + d.delta.dx).clamp(
                    0.0,
                    ts.width - panelW,
                  );
                  _chartBottom = (bottom - d.delta.dy).clamp(0.0, maxBottom);
                }),
                onPanEnd: (_) => _savePanelPositions(),
                child: Row(
                  children: [
                    Icon(
                      Icons.drag_indicator,
                      size: 16,
                      color: cs.onSurfaceVariant.withValues(alpha: 0.7),
                    ),
                    const SizedBox(width: 2),
                    Text(
                      '조위 · 시간당 조과',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                    const Spacer(),
                    GestureDetector(
                      onTap: () => setState(() => _showCatchChart = false),
                      child: const Padding(
                        padding: EdgeInsets.all(4),
                        child: Icon(Icons.close, size: 18),
                      ),
                    ),
                  ],
                ),
              ),
              CatchTideChart(
                tides: _dayTides,
                catchesBySpecies: _catchBySpecies,
                counterColors: _counterColors,
                onHiddenChanged: (h) => setState(() => _hiddenCatchSpecies = h),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ── 분산 배치 포인트 모델 ──────────────────────────────────

class _PlacedPoint {
  final _GpsPoint point;
  final double lat;
  final double lng;
  const _PlacedPoint(this.point, this.lat, this.lng);
}

// 연결선 진행 방향 화살촉(오목 밑변, 흰색). 기본은 오른쪽(+x)을 향하고,
// 배치 시 Transform.rotate로 진행 방향에 맞춘다.
class _DirectionArrowPainter extends CustomPainter {
  const _DirectionArrowPainter();
  @override
  void paint(Canvas canvas, Size s) {
    final w = s.width, h = s.height;
    final path = ui.Path()
      ..moveTo(w * 0.94, h * 0.5) // 끝(tip)
      ..lineTo(w * 0.10, h * 0.10) // 뒤 위
      ..lineTo(w * 0.36, h * 0.5) // 밑변 오목(진행 방향으로 파임)
      ..lineTo(w * 0.10, h * 0.90) // 뒤 아래
      ..close();
    canvas.drawPath(path, Paint()..color = Colors.white);
    canvas.drawPath(
      path,
      Paint()
        ..color = const Color(0x66000000)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.6
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(covariant _DirectionArrowPainter oldDelegate) => false;
}

/// 현재위치 역펄스: 바깥 원 하나가 중심으로 붕괴하다 마지막에 중심 점이 번쩍.
/// [t]는 0~1(AnimationController.value). 웹 시안(implode)과 동일한 키프레임.
/// 따라가기 현위치의 위에서 본 모양(앞머리가 위). 1 배 · 2 자동차 · 3 물고기.
/// 24×24 좌표로 그려 크기에 맞게 늘린다.
class _TopViewPainter extends CustomPainter {
  const _TopViewPainter(this.kind);
  final int kind;

  static ui.Path _poly(List<Offset> pts) => ui.Path()..addPolygon(pts, true);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24, size.height / 24);
    const blueC = Color(0xFF1E88E5);
    final white = Paint()..color = Colors.white;
    final blue = Paint()..color = blueC;
    final outline = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.1
      ..strokeJoin = StrokeJoin.round;
    final glass = Paint()..color = const Color(0xFF90CAF9);
    switch (kind) {
      case 1: // 배: 뾰족한 뱃머리 + 갑판 + 흰 선실(앞창) + 선외기
        final hull = _poly(const [
          Offset(12, 0.5),
          Offset(16, 4),
          Offset(18.3, 9),
          Offset(18.6, 15),
          Offset(17.8, 22.5),
          Offset(6.2, 22.5),
          Offset(5.4, 15),
          Offset(5.7, 9),
          Offset(8, 4),
        ]);
        canvas.drawShadow(hull, Colors.black, 1.5, false);
        canvas.drawPath(hull, blue);
        canvas.drawPath(hull, outline);
        canvas.drawPath(
          _poly(const [
            Offset(12, 3),
            Offset(15, 6),
            Offset(16.6, 10),
            Offset(16.8, 15),
            Offset(16.2, 21),
            Offset(7.8, 21),
            Offset(7.2, 15),
            Offset(7.4, 10),
            Offset(9, 6),
          ]),
          Paint()..color = const Color(0xFFBBDEFB),
        );
        canvas.drawRRect(
          RRect.fromLTRBR(8.6, 10, 15.4, 16.5, const Radius.circular(1)),
          white,
        );
        canvas.drawRect(
          const Rect.fromLTRB(9.4, 10.8, 14.6, 12.2),
          Paint()..color = const Color(0xFF0D47A1),
        );
        canvas.drawRRect(
          RRect.fromLTRBR(10.5, 22.3, 13.5, 24, const Radius.circular(0.5)),
          Paint()..color = const Color(0xFF3C3C3C),
        );
      case 2: // 자동차: 바퀴 + 차체 + 앞유리·지붕·뒷유리 + 사이드미러 + 전조등
        final tire = Paint()..color = const Color(0xFF282828);
        for (final o in const [
          Offset(4.2, 5),
          Offset(17.6, 5),
          Offset(4.2, 16.5),
          Offset(17.6, 16.5),
        ]) {
          canvas.drawRRect(
            RRect.fromLTRBR(
              o.dx,
              o.dy,
              o.dx + 2.2,
              o.dy + 4,
              const Radius.circular(0.8),
            ),
            tire,
          );
        }
        final body = RRect.fromLTRBR(
          5.5,
          1,
          18.5,
          23,
          const Radius.circular(4),
        );
        canvas.drawShadow(ui.Path()..addRRect(body), Colors.black, 1.5, false);
        canvas.drawRRect(body, blue);
        canvas.drawRRect(body, outline);
        canvas.drawPath(
          _poly(const [
            Offset(7, 8),
            Offset(17, 8),
            Offset(15.8, 11),
            Offset(8.2, 11),
          ]),
          glass,
        );
        canvas.drawPath(
          _poly(const [
            Offset(8.2, 17.4),
            Offset(15.8, 17.4),
            Offset(16.6, 19.6),
            Offset(7.4, 19.6),
          ]),
          glass,
        );
        canvas.drawPath(
          _poly(const [Offset(5.6, 9), Offset(3.8, 9.6), Offset(5.6, 10.6)]),
          white,
        );
        canvas.drawPath(
          _poly(const [Offset(18.4, 9), Offset(20.2, 9.6), Offset(18.4, 10.6)]),
          white,
        );
        final lamp = Paint()..color = const Color(0xFFFFEB3B);
        canvas.drawRect(const Rect.fromLTRB(7, 2, 9, 3), lamp);
        canvas.drawRect(const Rect.fromLTRB(15, 2, 17, 3), lamp);
      default: // 물고기: 머리(위) + 꼬리지느러미(아래) + 눈
        canvas.drawPath(
          ui.Path()
            ..moveTo(12, 1)
            ..cubicTo(17.5, 5, 17, 13, 12, 18.5)
            ..cubicTo(7, 13, 6.5, 5, 12, 1)
            ..close(),
          white,
        );
        canvas.drawPath(
          ui.Path()
            ..moveTo(12, 16.5)
            ..lineTo(17.5, 23)
            ..lineTo(12, 21)
            ..lineTo(6.5, 23)
            ..close(),
          white,
        );
        canvas.drawCircle(const Offset(10, 6), 1.2, blue);
        canvas.drawCircle(const Offset(14, 6), 1.2, blue);
    }
  }

  @override
  bool shouldRepaint(covariant _TopViewPainter old) => old.kind != kind;
}

class _PulsePainter extends CustomPainter {
  final double t;
  final Color color;
  const _PulsePainter(this.t, this.color);

  double _lerp(double a, double b, double x) => a + (b - a) * x.clamp(0.0, 1.0);

  @override
  void paint(Canvas canvas, Size s) {
    final c = Offset(s.width / 2, s.height / 2);
    const baseR = 23.0; // 스케일 1일 때 반지름(지름 46px)

    // 붕괴하는 링: 스케일 2.0→0.3, 불투명도는 나타났다 마지막에 사라짐.
    final ringScale = t <= 0.78 ? _lerp(2.0, 0.3, t / 0.78) : 0.3;
    double ringOpacity;
    if (t <= 0.2) {
      ringOpacity = _lerp(0.0, 0.9, t / 0.2);
    } else if (t <= 0.78) {
      ringOpacity = _lerp(0.9, 1.0, (t - 0.2) / 0.58);
    } else if (t <= 0.82) {
      ringOpacity = _lerp(1.0, 0.0, (t - 0.78) / 0.04);
    } else {
      ringOpacity = 0.0;
    }
    if (ringOpacity > 0.01) {
      canvas.drawCircle(
        c,
        baseR * ringScale,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3
          ..color = color.withValues(alpha: ringOpacity),
      );
    }

    // 중심 점: 붕괴 직후(74~82%) 번쩍 커졌다 원래대로.
    double dotScale = 1.0;
    double glow = 0.0;
    if (t >= 0.74 && t < 0.82) {
      final x = (t - 0.74) / 0.08;
      dotScale = _lerp(1.0, 1.7, x);
      glow = _lerp(0.0, 0.5, x);
    } else if (t >= 0.82) {
      dotScale = _lerp(1.7, 1.0, (t - 0.82) / 0.18);
    }
    final dotR = 6.5 * dotScale;
    if (glow > 0.01) {
      canvas.drawCircle(
        c,
        dotR + 5,
        Paint()
          ..color = color.withValues(alpha: glow)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
      );
    }
    canvas.drawCircle(c, dotR + 2, Paint()..color = Colors.white);
    canvas.drawCircle(c, dotR, Paint()..color = color);
  }

  @override
  bool shouldRepaint(covariant _PulsePainter old) => old.t != t;
}

// 시간표시용 라벨(위치 + 문구 + 화면 오프셋). 단독은 "HH:mm", 묶음은 "첫~막" 범위.
// offset: 겹쳐 펼친 마커의 부채꼴 이동량(라벨도 같이 이동해 해당 마커 위에 붙게 함).
class _TimeLabel {
  final double lat;
  final double lng;
  final String text;
  final Offset offset;
  const _TimeLabel(this.lat, this.lng, this.text, [this.offset = Offset.zero]);
}

// ── GPS 포인트 모델 ─────────────────────────────────────────

class _GpsPoint {
  final DateTime timestamp;
  final double lat;
  final double lng;
  final bool isMemo;
  final String? text;
  final String? photoPath;
  final String? videoPath;
  final double? fishLength;
  final String? address;
  final bool isCatch; // 알림/카운터로 적재된 조과 기록(🎣) — 조과 보기 ON일 때만 마커 표시
  final String? species; // 조과 마커 색(어종별)용 어종명

  _GpsPoint.fromMemo(MemoEntry e)
    : timestamp = e.timestamp,
      lat = e.latitude!,
      lng = e.longitude!,
      isMemo = true,
      text = e.text,
      photoPath = e.photoPath,
      videoPath = e.videoPath,
      fishLength = e.fishLength,
      address = null,
      isCatch = e.quickCatch,
      species = e.fishSpecies;

  String get timeLabel {
    final h = timestamp.hour.toString().padLeft(2, '0');
    final m = timestamp.minute.toString().padLeft(2, '0');
    return '$h:$m';
  }
}

// ── Esri Ocean placeholder 마스킹 ─────────────────────────────
// Esri Ocean은 데이터가 없는 타일에 'Map data not yet available' 안내 이미지를
// 내보낸다(모든 경우 길이 14226 바이트로 동일). 그 타일을 투명 처리해 아래 베이스
// (위성)가 비치게 한다.
const int _kOceanPlaceholderLen = 14226;
final _kTransparentTile = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYPgPAAEEAQB9ssjfAAAAAElFTkSuQmCC',
);

class _OceanMaskTileProvider extends TileProvider {
  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) =>
      _OceanMaskImage(getTileUrl(coordinates, options));
}

class _OceanMaskImage extends ImageProvider<_OceanMaskImage> {
  final String url;
  _OceanMaskImage(this.url);

  @override
  Future<_OceanMaskImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture<_OceanMaskImage>(this);

  @override
  ImageStreamCompleter loadImage(
    _OceanMaskImage key,
    ImageDecoderCallback decode,
  ) => MultiFrameImageStreamCompleter(
    codec: _loadCodec(decode),
    scale: 1.0,
    debugLabel: url,
  );

  Future<ui.Codec> _loadCodec(ImageDecoderCallback decode) async {
    var bytes = _kTransparentTile;
    try {
      final res = await http.get(
        Uri.parse(url),
        headers: const {'User-Agent': 'com.sgchoisg.nakkda'},
      );
      if (res.statusCode == 200 &&
          res.bodyBytes.length != _kOceanPlaceholderLen) {
        bytes = res.bodyBytes;
      }
    } catch (_) {
      // 실패 시 투명 타일 유지
    }
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    return decode(buffer);
  }

  @override
  bool operator ==(Object other) =>
      other is _OceanMaskImage && other.url == url;

  @override
  int get hashCode => url.hashCode;
}

// ── 팝업 ──────────────────────────────────────────────────

class _PointPopup extends StatelessWidget {
  final _GpsPoint point;
  final String savePath;
  final VoidCallback onClose;
  // 그날 지점들의 미디어 목록. 사진/동영상 탭 시 이 목록으로 전체화면 갤러리를 연다.
  final List<MediaGalleryItem> galleryItems;

  const _PointPopup({
    required this.point,
    required this.savePath,
    required this.onClose,
    this.galleryItems = const [],
  });

  /// 이 지점의 미디어를 갤러리 목록에서 찾아 그 인덱스로 전체화면을 연다.
  VoidCallback? _openGallery(BuildContext context) {
    final path = point.photoPath ?? point.videoPath;
    final idx = galleryItems.indexWhere((m) => m.path == path);
    if (idx < 0) return null;
    return () => Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => MediaGalleryScreen(
          items: galleryItems,
          initialIndex: idx,
          savePath: savePath,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final mediaTap = _openGallery(context);
    return Card(
      elevation: 8,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 10, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            // 헤더
            Row(
              children: [
                Icon(
                  point.isMemo ? Icons.chat_bubble : Icons.location_on,
                  size: 15,
                  color: point.isMemo
                      ? Colors.blue.shade700
                      : Colors.teal.shade600,
                ),
                const SizedBox(width: 6),
                Text(
                  point.timeLabel,
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 14,
                  ),
                ),
                const Spacer(),
                GestureDetector(
                  onTap: onClose,
                  child: const Icon(Icons.close, size: 18),
                ),
              ],
            ),
            const SizedBox(height: 6),
            // 내용
            if (point.address != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  '📍 ${point.address}',
                  style: const TextStyle(fontSize: 13),
                ),
              ),
            if (point.photoPath != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: SafImage(
                  photoPath: point.photoPath!,
                  savePath: savePath,
                  height: 80,
                  fit: BoxFit.cover,
                  onTap: mediaTap,
                ),
              ),
            if (point.videoPath != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: VideoPlayerWidget(
                  videoPath: point.videoPath!,
                  height: 80,
                  onTap: mediaTap,
                ),
              ),
            if (point.text != null && point.text!.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  point.text!,
                  style: const TextStyle(fontSize: 14),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            if (point.fishLength != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  '📏 ${point.fishLength!.toStringAsFixed(1)}cm',
                  style: TextStyle(
                    fontSize: 13,
                    color: Theme.of(context).colorScheme.primary,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
