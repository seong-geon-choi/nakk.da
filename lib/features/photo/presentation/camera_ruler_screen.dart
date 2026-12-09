import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:camera/camera.dart';
import 'package:path_provider/path_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:sensors_plus/sensors_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:permission_handler/permission_handler.dart';
import '../../settings/presentation/settings_provider.dart';
import '../../location/presentation/location_provider.dart';
import '../../../core/utils/watermark.dart';
import '../../../core/utils/media_scanner.dart';
import '../../../core/services/video_tools.dart';
import '../../../core/services/app_channels.dart';

/// 촬영 대기열 prefs 키 — camera_lock_host.dart의 kPendingShakePhotosKey와 동일해야 한다
/// (원격 촬영이 흔들기 촬영과 같은 큐를 쓰도록).
const _kPendingShakePhotosKey = 'pending_shake_photos';

/// 독립 카메라를 마지막에 동영상 모드로 썼는지(다시 열 때 그 모드로).
const _kLastVideoModeKey = 'camera_last_video';

/// 워치에서 연 카메라를 마지막에 전면으로 썼는지(없으면 전면으로 시작).
const _kLastFrontKey = 'camera_last_front';

/// 한 번의 촬영 결과(경로·동영상여부·GPS). 화면은 여러 장을 모아 목록으로 반환한다.
typedef ShotResult = ({String path, bool isVideo, ({double lat, double lng})? gps});

class CameraRulerScreen extends ConsumerStatefulWidget {
  final bool initialFront; // true면 전면(셀카) 카메라로 시작(워치 셀카 호출)
  // true면 독립 실행(흔들기·워치·카운터→카메라): '카운터로' 버튼 노출. 메모 첨부는 false.
  final bool standalone;
  // true면 워치에서 연 카메라: 모드·녹화 상태를 워치에 알리고, 워치의 모드 전환·녹화를 받는다.
  final bool watchRemote;
  // true면 저화질 미리보기 프레임을 워치로 보낸다(사진·동영상 모두, 폰의 워치 설정으로 끌 수 있음).
  final bool watchPreview;
  // true면 동영상 모드로 열고 카메라가 준비되는 즉시 녹화 시작(워치 빠른 녹화).
  final bool autoRecord;
  const CameraRulerScreen(
      {super.key,
      this.initialFront = false,
      this.standalone = false,
      this.watchRemote = false,
      this.watchPreview = false,
      this.autoRecord = false});

  @override
  ConsumerState<CameraRulerScreen> createState() => _CameraRulerScreenState();
}

class _CameraRulerScreenState extends ConsumerState<CameraRulerScreen>
    with WidgetsBindingObserver {
  CameraController? _ctrl;
  String? _error;
  bool _permissionDenied = false; // _error가 권한 문제일 때 '설정 열기' 노출용
  bool _initializing = false; // 권한 다이얼로그 resume 등으로 인한 중복 초기화 방지
  bool _capturing = false;
  // 폰 셔터로 찍은 결과 누적(여러 장). '돌아가기'/뒤로가기 시 이 목록을 반환한다.
  final List<ShotResult> _captured = [];
  // 워치 원격 조작 채널(네이티브 CameraLockActivity → remoteShoot/remoteFlip).
  static const _remoteChannel = AppChannels.cameraLock;
  int? _countdown; // 워치 셔터 셀프타이머 남은 초(화면 표시용). null=비표시.
  // 워치 미리보기: 워치 화면이 켜져 있는 동안만 전송(워치가 remotePreview로 on/off).
  bool _watchPreviewOn = true;
  bool _frameBusy = false; // 이전 프레임 변환·전송 중이면 건너뜀
  DateTime _lastFrameAt = DateTime.fromMillisecondsSinceEpoch(0);
  static const _kFrameInterval = Duration(milliseconds: 250); // 초당 약 4장
  double _minZoom = 1.0;
  double _maxZoom = 1.0;
  double _currentZoom = 1.0;
  double _baseZoom = 1.0;
  bool _useFrontCamera = false; // 셀카(전면 카메라) 사용 여부(initState에서 initialFront 반영)
  bool _mirrorSelfie = true; // 전면 촬영 시 좌우 반전(미러) 저장 여부(사용자 토글)
  // 한 손가락 가로 스와이프로 사진/동영상 모드 전환을 판정하기 위한 누적값.
  // 핀치 줌과의 제스처 충돌을 없애려고 가로 드래그 대신 scale 콜백에서 처리한다.
  double _scaleSwipeDx = 0;
  double _scaleSwipeDy = 0; // 세로 스와이프 누적(전면/후면 전환 판정용)
  int _scaleMaxPointers = 0;
  String? _toastMsg;
  bool _toastVisible = false;
  Timer? _toastTimer;

  // 동영상 모드
  bool _isVideoMode = false;
  bool _autoRecordPending = false; // 첫 초기화 성공 시 자동 녹화 시작(1회)
  bool _isRecording = false;
  int _recordSeconds = 0;
  Timer? _recordTimer;
  ResolutionPreset _videoResolution = ResolutionPreset.high; // 720p

  // 블랙박스: 녹화를 조각 파일로 이어 가다가 '저장'을 누르면 마지막 N분만 잘라 저장하고
  // 녹화는 계속한다. 다음 저장은 직전 저장 이후만 담는다(같은 장면 중복 저장 방지).
  bool _blackbox = false;
  int _bbMinutes = 2;
  final List<String> _bbSegs = []; // 끝난 조각(시간순, 최근 것만 유지)
  DateTime? _bbSince; // 다음 저장에 담을 수 있는 가장 이른 시각
  Timer? _bbSegTimer;
  bool _bbBusy = false; // 조각 교체 중
  bool _bbSaving = false; // 잘라 저장 중(버튼 표시용)
  Timer? _dimTimer; // 조작 없으면 창 밝기를 최저로
  static const _kDimBrightness = 0.03;
  bool get _bbRecording => _blackbox && _isRecording;

  // 화면은 세로 고정, 기기 방향에 따라 컨트롤만 회전
  int _uiQuarterTurns = 0; // 0=세로, 1/3=가로
  StreamSubscription<AccelerometerEvent>? _accelSub;

  // 워터마크 주소를 촬영 전에 미리 받아두는 작업(사용자가 구도를 잡는 동안 진행).
  // 셔터 순간의 GPS+역지오코딩(≈1.3초) 대기를 없애기 위함.
  Future<String?>? _wmAddressFuture;
  String? _wmAddress; // 조회 완료된 주소(미리보기에 실시간 반영)

  // 촬영 위치 GPS를 프리뷰 동안 미리 받아둔다(촬영 시 getCurrentPosition 5초 대기 제거).
  Future<({double lat, double lng})?>? _gpsFuture;
  ({double lat, double lng})? _prefetchedGps;

  @override
  void initState() {
    super.initState();
    _useFrontCamera = widget.initialFront; // 워치 셀카 호출이면 전면으로 시작
    _isVideoMode = widget.autoRecord; // 빠른 녹화면 처음부터 동영상 모드로 초기화
    _autoRecordPending = widget.autoRecord;
    _remoteChannel.setMethodCallHandler(_onRemote); // 워치 셔터/전환 수신
    WidgetsBinding.instance.addObserver(this);
    // 레이아웃이 화면과 같이 돌지 않도록 세로로 고정
    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    _accelSub = accelerometerEventStream(
      samplingPeriod: const Duration(milliseconds: 200),
    ).listen(_onAccel);
    _prefetchWmAddress();
    _prefetchGps();
    _loadPrefsAndInit();
  }

  /// 프리뷰 동안 GPS를 미리 확보. 마지막 known 위치를 즉시 임시값으로 두고,
  /// 동시에 새 fix를 받아 더 정확한 값으로 교체한다. 촬영 시엔 이 값을 바로 사용한다.
  void _prefetchGps() {
    Geolocator.getLastKnownPosition().then((p) {
      if (p != null && _prefetchedGps == null) {
        _prefetchedGps = (lat: p.latitude, lng: p.longitude);
      }
    }).catchError((_) {});
    _gpsFuture = Geolocator.getCurrentPosition(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.high,
        timeLimit: Duration(seconds: 8),
      ),
    ).then<({double lat, double lng})?>((pos) {
      final g = (lat: pos.latitude, lng: pos.longitude);
      _prefetchedGps = g;
      return g;
    }).catchError((_) => _prefetchedGps);
  }

  /// 촬영 시점 GPS: 미리 받아둔 값 우선, 없으면 진행 중 fix를 짧게(≤1.5초)만 기다린다.
  Future<({double lat, double lng})?> _captureGps() async {
    if (_prefetchedGps != null) return _prefetchedGps;
    final f = _gpsFuture;
    if (f == null) return null;
    try {
      return await f.timeout(const Duration(milliseconds: 1500));
    } catch (_) {
      return _prefetchedGps;
    }
  }

  /// 워터마크에 주소 박스가 켜져 있으면 화면 진입 시 미리 주소를 조회해둔다.
  void _prefetchWmAddress() {
    final wm = ref.read(settingsProvider).valueOrNull?.watermark;
    if (wm == null || !wm.enabled) return;
    final needsAddress = wm.boxes.any(
        (b) => b.visible && b.textContent == WatermarkTextContent.address);
    if (!needsAddress) return;
    final future =
        ref.read(locationProvider.notifier).resolveWatermarkAddress();
    _wmAddressFuture = future;
    // 조회가 끝나면 미리보기의 자리표시자(시/군/구/동)를 실제 주소로 교체.
    future.then((addr) {
      if (mounted && addr != null && addr.trim().isNotEmpty) {
        setState(() => _wmAddress = addr);
      }
    });
  }

  void _onAccel(AccelerometerEvent e) {
    final ax = e.x, ay = e.y;
    // 거의 평평하면(테이블 위 등) 방향 판단 보류
    if (ax.abs() < 3 && ay.abs() < 3) return;
    int turns;
    if (ay.abs() >= ax.abs()) {
      turns = 0; // 세로(위/아래 뒤집힘은 무시)
    } else {
      turns = ax >= 0 ? 1 : 3; // 가로 좌/우
    }
    if (turns != _uiQuarterTurns && mounted) {
      setState(() => _uiQuarterTurns = turns);
    }
  }

  // 저장 사진 회전 각도는 rotateDegreesForTurns(watermark.dart)에 규약으로 일원화.
  // camera 플러그인 lockCaptureOrientation은 프리뷰까지 회전시켜 촬영 순간 화면이
  // 깜빡이므로 쓰지 않고, 세로로 저장된 파일을 그 규약대로 직접 회전한다.

  /// 기기 방향에 맞춰 컨트롤(아이콘/텍스트)만 제자리에서 회전
  Widget _rot(Widget child) => AnimatedRotation(
        turns: _uiQuarterTurns / 4,
        duration: const Duration(milliseconds: 250),
        child: child,
      );

  /// 우측 메뉴용 원형 아이콘 토글 버튼(워터마크·좌우 반전 공용)
  Widget _circleIconBtn({
    required IconData icon,
    required bool active,
    required VoidCallback onTap,
  }) =>
      GestureDetector(
        onTap: onTap,
        child: Container(
          width: 48,
          height: 48,
          padding: const EdgeInsets.all(10),
          decoration: const BoxDecoration(
            color: Color(0x99000000),
            shape: BoxShape.circle,
          ),
          child: _rot(Icon(
            icon,
            color:
                active ? const Color(0xFF40C4FF) : const Color(0x80FFFFFF),
          )),
        ),
      );

  Future<void> _loadPrefsAndInit() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString('video_resolution') ?? '720p';
    final video = await VideoTools.settings();
    // 독립 카메라(워치·흔들기·카운터→카메라)는 마지막에 쓰던 사진/동영상 모드로 연다.
    final lastVideo =
        widget.standalone && (prefs.getBool(_kLastVideoModeKey) ?? false);
    // 워치 카메라는 마지막에 쓰던 렌즈(전면/후면)로 연다.
    final lastFront = widget.watchRemote ? prefs.getBool(_kLastFrontKey) : null;
    if (mounted) {
      setState(() {
        if (lastVideo) _isVideoMode = true;
        if (lastFront != null) _useFrontCamera = lastFront;
        _videoResolution = saved == '1080p' ? ResolutionPreset.veryHigh : ResolutionPreset.high;
        _blackbox = video.blackbox;
        _bbMinutes = video.minutes;
      });
    }
    await _initCamera();
  }

  @override
  void dispose() {
    _toastTimer?.cancel();
    _recordTimer?.cancel();
    _bbSegTimer?.cancel();
    _dimTimer?.cancel();
    if (_bbRecording) VideoTools.screen(keepOn: false);
    for (final p in _bbSegs) {
      _deleteQuiet(p);
    }
    _accelSub?.cancel();
    _remoteChannel.setMethodCallHandler(null);
    // 화면 방향 잠금 해제 (앱 기본값 복구)
    SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    WidgetsBinding.instance.removeObserver(this);
    _ctrl?.dispose();
    super.dispose();
  }

  void _showToast(String text) {
    _toastTimer?.cancel();
    setState(() {
      _toastMsg = text;
      _toastVisible = true;
    });
    _toastTimer = Timer(const Duration(milliseconds: 1500), () {
      if (!mounted) return;
      setState(() => _toastVisible = false);
      _toastTimer = Timer(const Duration(milliseconds: 300), () {
        if (mounted) setState(() => _toastMsg = null);
      });
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive) {
      // 알림창 내림·홈버튼 등으로 화면을 벗어나면 카메라 리소스를 해제한다.
      final ctrl = _ctrl;
      if (ctrl == null || !ctrl.value.isInitialized) return;
      if (_isRecording) _blackbox ? _bbEnd() : _stopRecording();
      ctrl.dispose();
      _ctrl = null;
    } else if (state == AppLifecycleState.resumed) {
      // 복귀 시 해제돼 있으면 재초기화한다. inactive에서 _ctrl을 null로 비웠으므로
      // 여기서 null 여부로만 판단해야 한다(가드를 위로 두면 재초기화가 막힌다).
      if (_ctrl == null) _initCamera();
    }
  }

  Future<void> _initCamera() async {
    if (_initializing) return; // 권한 다이얼로그 전후 resume으로 인한 중복 진입 방지
    _initializing = true;
    try {
      // 카메라 권한을 먼저 확인·요청한다. 거부 상태면 원시 예외 대신 안내를 띄운다
      // (잠금 흔들기 카메라 등 사전 요청 없이 진입하는 경로 포함).
      var camStatus = await Permission.camera.status;
      if (!camStatus.isGranted) camStatus = await Permission.camera.request();
      if (!camStatus.isGranted) {
        if (mounted) {
          setState(() {
            _permissionDenied = true;
            _error = '카메라 권한이 필요합니다.\n설정에서 카메라 권한을 허용해 주세요.';
          });
        }
        return;
      }
      // 권한을 방금 허용한 직후엔 카메라 HAL 준비 지연으로 첫 초기화가 실패할 수
      // 있어, 짧게 재시도한다(오류 노출 없이 자동 복구).
      for (var attempt = 1; attempt <= 3; attempt++) {
        try {
          final cameras = await availableCameras();
          if (cameras.isEmpty) {
            if (mounted) setState(() => _error = '카메라를 찾을 수 없습니다');
            return;
          }
          final wantDir = _useFrontCamera
              ? CameraLensDirection.front
              : CameraLensDirection.back;
          final selected = cameras.firstWhere(
            (c) => c.lensDirection == wantDir,
            orElse: () => cameras.firstWhere(
              (c) => c.lensDirection == CameraLensDirection.back,
              orElse: () => cameras.first,
            ),
          );
          // 요청한 방향이 없으면 실제 선택에 맞춰 토글 상태를 되돌린다.
          _useFrontCamera =
              selected.lensDirection == CameraLensDirection.front;
          final ctrl = CameraController(
            selected,
            _isVideoMode ? _videoResolution : ResolutionPreset.high,
            enableAudio: _isVideoMode,
            imageFormatGroup: ImageFormatGroup.jpeg,
          );
          await ctrl.initialize();
          _minZoom = await ctrl.getMinZoomLevel();
          _maxZoom = await ctrl.getMaxZoomLevel();
          // 기본 배율은 1.0x(울트라와이드 0.6x가 아닌 표준 화각). 지원 범위로 제한.
          final initialZoom = 1.0.clamp(_minZoom, _maxZoom).toDouble();
          try {
            await ctrl.setZoomLevel(initialZoom);
          } catch (_) {}
          if (!mounted) {
            ctrl.dispose();
            return;
          }
          setState(() {
            _ctrl = ctrl;
            _currentZoom = initialZoom;
            _error = null;
            _permissionDenied = false;
          });
          // 빠른 녹화: 미리보기 스트림을 따로 켜지 않고 바로 녹화(녹화가 프레임을 함께 받음).
          if (_autoRecordPending && _isVideoMode) {
            _autoRecordPending = false;
            _startRecording();
          } else {
            _syncWatchStream();
            _reportState();
          }
          return; // 성공
        } catch (e) {
          if (attempt < 3) {
            await Future.delayed(const Duration(milliseconds: 400));
            continue; // 재시도
          }
          if (!mounted) return;
          if (!await Permission.camera.isGranted) {
            setState(() {
              _permissionDenied = true;
              _error = '카메라 권한이 필요합니다.\n설정에서 카메라 권한을 허용해 주세요.';
            });
          } else {
            setState(() => _error = '카메라를 열 수 없습니다. 잠시 후 다시 시도해 주세요.');
          }
        }
      }
    } finally {
      _initializing = false;
    }
  }

  Future<void> _switchMode(bool toVideo) async {
    if (_isRecording) return;
    _reportState(busy: true, video: toVideo); // 워치: 전환 중 표시
    final oldCtrl = _ctrl;
    setState(() {
      _isVideoMode = toVideo;
      _ctrl = null;
    });
    if (widget.standalone) {
      SharedPreferences.getInstance()
          .then((p) => p.setBool(_kLastVideoModeKey, toVideo));
    }
    await oldCtrl?.dispose();
    await _initCamera();
    if (_ctrl == null) _reportState(); // 초기화 실패 시에도 워치의 '전환 중' 해제
    _showToast(toVideo ? '동영상 모드' : '사진 모드');
  }

  /// 전면/후면 카메라 전환(세로 스와이프). 녹화 중에는 무시.
  Future<void> _flipCamera() async {
    if (_isRecording) return;
    final oldCtrl = _ctrl;
    setState(() {
      _useFrontCamera = !_useFrontCamera;
      _ctrl = null;
    });
    await oldCtrl?.dispose();
    await _initCamera(); // 전면 미지원이면 내부에서 후면으로 폴백하며 상태 복구
    if (widget.watchRemote) {
      final front = _useFrontCamera;
      SharedPreferences.getInstance()
          .then((p) => p.setBool(_kLastFrontKey, front));
    }
    if (mounted) _showToast(_useFrontCamera ? '전면 카메라' : '후면 카메라');
  }

  /// 워치(네이티브)에서 오는 원격 명령: 셔터(remoteShoot)·전후면 전환(remoteFlip).
  Future<dynamic> _onRemote(MethodCall call) async {
    switch (call.method) {
      case 'remoteShoot':
        final args = call.arguments;
        final delay = (args is Map && args['delay'] is int) ? args['delay'] as int : 0;
        await _remoteShoot(delay);
        break;
      case 'remoteFlip':
        await _flipCamera();
        break;
      case 'remotePreview':
        _watchPreviewOn = call.arguments != false;
        _syncWatchStream();
        break;
      case 'remoteMode':
        final toVideo = call.arguments == true;
        if (_isRecording || _countdown != null || toVideo == _isVideoMode) {
          _reportState(); // 바꿀 수 없거나 이미 그 모드면 현재 상태만 다시 알림
        } else {
          await _switchMode(toVideo);
        }
        break;
      // 워치에서 동영상 탭을 다시 누름: 동영상 ↔ 블랙박스 전환.
      case 'remoteBlackbox':
        if (_isRecording || _countdown != null || !_isVideoMode) {
          _reportState();
        } else {
          await _toggleBlackbox();
        }
        break;
      case 'remoteRecord':
        final args = call.arguments;
        final start = args is Map && args['start'] == true;
        final delay = (args is Map && args['delay'] is int) ? args['delay'] as int : 0;
        if (args is Map && args['end'] == true) {
          await _bbEnd(); // 워치 ■: 블랙박스 끝내기(저장 안 함)
        } else if (start) {
          await _remoteRecordStart(delay);
        } else {
          _blackbox ? await _bbSave() : await _stopRecording();
        }
        break;
      // 워치에서 카메라 닫기: 녹화 중이면 정지·저장한 뒤 닫는다(찍어 둔 결과도 함께 반환).
      // 블랙박스는 저장하지 않고 끝낸다(저장은 저장 버튼으로만).
      case 'remoteClose':
        if (_isRecording) _blackbox ? await _bbEnd() : await _stopRecording();
        _finishWithCaptured();
        break;
    }
    return null;
  }

  /// 워치에 현재 카메라 상태(동영상 모드·녹화 중·전환 중)를 알린다.
  void _reportState({bool busy = false, bool? video}) {
    if (!widget.watchRemote) return;
    _remoteChannel.invokeMethod('cameraState', {
      'video': video ?? _isVideoMode,
      'recording': _isRecording,
      'busy': busy,
      'blackbox': _blackbox,
    }).catchError((_) => null);
  }

  /// 워치 녹화 시작: 동영상 모드가 아니면 먼저 전환, [delaySec]초 카운트다운 뒤 녹화.
  Future<void> _remoteRecordStart(int delaySec) async {
    if (_isRecording || _countdown != null) return;
    if (!_isVideoMode) await _switchMode(true);
    for (var s = delaySec; s > 0; s--) {
      if (!mounted) return;
      setState(() => _countdown = s);
      await Future.delayed(const Duration(seconds: 1));
    }
    if (!mounted) return;
    if (_countdown != null) setState(() => _countdown = null);
    await _startRecording();
  }

  /// 워치 미리보기 프레임 스트림을 워치 화면 켜짐에 맞춰 켜고 끈다.
  /// 녹화 중에는 녹화와 함께 시작한 스트림을 유지한다(중간에 켜고 끌 수 없음).
  void _syncWatchStream() {
    final ctrl = _ctrl;
    if (!widget.watchPreview || ctrl == null || !ctrl.value.isInitialized) return;
    if (ctrl.value.isRecordingVideo) return;
    final want = _watchPreviewOn;
    if (want && !ctrl.value.isStreamingImages) {
      ctrl.startImageStream(_onPreviewFrame).catchError((_) {});
    } else if (!want && ctrl.value.isStreamingImages) {
      ctrl.stopImageStream().catchError((_) {});
    }
  }

  /// 초당 약 4장만 골라 YUV 평면을 네이티브로 넘긴다(축소·JPEG·워치 전송은 네이티브).
  void _onPreviewFrame(CameraImage img) {
    if (!_watchPreviewOn) return; // 녹화 중 워치 화면이 꺼졌으면 보내지 않음
    final now = DateTime.now();
    if (_frameBusy || now.difference(_lastFrameAt) < _kFrameInterval) return;
    if (img.planes.length < 3) return;
    _frameBusy = true;
    _lastFrameAt = now;
    final p = img.planes;
    // 저장 사진과 같은 규약으로 회전: 센서 방향(세로 정립) + 기기 가로 거치 회전
    // (전면은 부호 반전), 좌우 반전은 '셀카 반전 저장' 설정을 따른다(_capture와 동일).
    var extra = rotateDegreesForTurns(_uiQuarterTurns);
    if (_useFrontCamera) extra = (360 - extra) % 360;
    final sensor = _ctrl?.description.sensorOrientation ?? 0;
    _remoteChannel.invokeMethod('previewFrame', {
      'width': img.width,
      'height': img.height,
      'y': p[0].bytes,
      'u': p[1].bytes,
      'v': p[2].bytes,
      'yRowStride': p[0].bytesPerRow,
      'uvRowStride': p[1].bytesPerRow,
      'uvPixelStride': p[1].bytesPerPixel ?? 1,
      'rotation': (sensor + extra) % 360,
      'front': _useFrontCamera && _mirrorSelfie,
    }).catchError((_) => null).whenComplete(() => _frameBusy = false);
  }

  /// 워치 셔터: [delaySec]초 카운트다운을 화면에 표시한 뒤 촬영(0이면 즉시).
  Future<void> _remoteShoot(int delaySec) async {
    if (_capturing || _countdown != null) return;
    if (delaySec <= 0) {
      await _remoteCapture();
      return;
    }
    for (var s = delaySec; s > 0; s--) {
      if (!mounted) return;
      setState(() => _countdown = s);
      await Future.delayed(const Duration(seconds: 1));
    }
    if (!mounted) return;
    setState(() => _countdown = null);
    await _remoteCapture();
  }

  Future<void> _toggleResolution() async {
    if (_isRecording) return;
    final next = _videoResolution == ResolutionPreset.high
        ? ResolutionPreset.veryHigh
        : ResolutionPreset.high;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('video_resolution', next == ResolutionPreset.veryHigh ? '1080p' : '720p');
    final oldCtrl = _ctrl;
    setState(() {
      _videoResolution = next;
      _ctrl = null;
    });
    await oldCtrl?.dispose();
    await _initCamera();
    _showToast(next == ResolutionPreset.veryHigh ? '1080p' : '720p');
  }

  /// 폰 셔터: 촬영 → 결과 누적 → "추가 촬영?" 팝업. 화면은 유지하고, '돌아가기'를
  /// 누르면 그동안 누적한 사진 목록을 반환하며 닫는다.
  Future<void> _capture() async {
    final r = await _processPhoto();
    if (r == null || !mounted) return;
    _captured.add(r);
    await _askContinue();
  }

  /// 촬영 후 추가 촬영 여부를 묻는다. '돌아가기'면 누적 목록을 반환하며 화면을 닫는다.
  Future<void> _askContinue() async {
    final again = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        content: Text('사진 ${_captured.length}장 추가됨.\n더 찍으시겠어요?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('돌아가기'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('추가 촬영'),
          ),
        ],
      ),
    );
    if (again == true) return; // 계속 촬영(화면 유지)
    _finishWithCaptured();
  }

  /// 뒤로가기: 저장 중이면 기다리게 하고, 녹화 중이면 끝낸 뒤 찍어 둔 것과 함께 닫는다.
  Future<void> _onBack() async {
    if (_bbSaving) {
      _showToast('저장 중입니다. 잠시 후 다시 눌러 주세요');
      return;
    }
    if (_isRecording) {
      if (!_blackbox) return _stopRecording(); // 일반 동영상: 저장하고 닫힌다
      await _bbEnd();
    }
    _finishWithCaptured();
  }

  // 누적한 촬영 목록을 반환하며 화면을 닫는다(비어 있어도 목록으로 반환).
  void _finishWithCaptured() {
    if (mounted) Navigator.of(context).pop<List<ShotResult>>(_captured);
  }

  /// 카메라를 닫고 조과 카운터로 이동(독립 모드 전용). 네이티브가 카메라 액티비티를
  /// 종료하고 카운터를 띄운다. pop이 아니라 액티비티 종료라, 찍어둔 사진은 여기서
  /// 대기열에 저장해 유실을 막는다.
  Future<void> _goToCounter() async {
    for (final r in _captured) {
      await _queuePhotoLocal(r);
    }
    _captured.clear();
    try {
      await _remoteChannel.invokeMethod('openCounter');
    } catch (_) {}
  }

  /// 워치 원격 셔터: 촬영 결과를 대기열에 저장하고 카메라는 그대로 유지(연속 촬영).
  Future<void> _remoteCapture() async {
    final r = await _processPhoto();
    if (r == null) return;
    await _queuePhotoLocal(r);
    if (mounted) _showToast('촬영됨');
  }

  /// 원격 촬영 결과를 흔들기 촬영과 동일한 대기열(prefs)에 저장한다(메인 앱이 메모에 등록).
  Future<void> _queuePhotoLocal(
      ({String path, bool isVideo, ({double lat, double lng})? gps}) r) async {
    try {
      final docs = await getApplicationDocumentsDirectory();
      final pendingDir = Directory('${docs.path}/pending_shake');
      await pendingDir.create(recursive: true);
      final ts = DateTime.now();
      final ext = r.isVideo ? 'mp4' : 'jpg';
      final dest = '${pendingDir.path}/${ts.millisecondsSinceEpoch}.$ext';
      await File(r.path).copy(dest);
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      final list = prefs.getStringList(_kPendingShakePhotosKey) ?? [];
      list.add(jsonEncode({
        'path': dest,
        'isVideo': r.isVideo,
        'ts': ts.toIso8601String(),
        'lat': r.gps?.lat,
        'lng': r.gps?.lng,
      }));
      await prefs.setStringList(_kPendingShakePhotosKey, list);
    } catch (_) {}
  }

  /// 사진을 찍고 워터마크·회전까지 처리한 결과를 반환(pop 안 함, 화면 유지). 실패 시 null.
  Future<({String path, bool isVideo, ({double lat, double lng})? gps})?>
      _processPhoto() async {
    final ctrl = _ctrl;
    if (ctrl == null || !ctrl.value.isInitialized || _capturing) return null;
    setState(() => _capturing = true);
    try {
      // 촬영 방향은 셔터 누른 시점 값으로 고정(캡처 중 방향이 바뀌어도 일관되게).
      // 전면(셀카)은 센서가 거울상이라 같은 물리 회전에도 장면이 반대로 담긴다.
      // 후면 기준 회전 규약(rotateDegreesForTurns)을 그대로 쓰면 가로에서 180°
      // 어긋나 상하 반전되므로, 전면은 회전 부호를 반전(90↔270, 0은 유지)한다.
      var rotateDeg = rotateDegreesForTurns(_uiQuarterTurns);
      if (_useFrontCamera) rotateDeg = (360 - rotateDeg) % 360;
      final file = await ctrl.takePicture();
      if (!mounted) return null;

      final wmSettings = ref.read(settingsProvider).valueOrNull?.watermark;
      // 화면 진입 시 미리 받아둔 주소를 재사용(대개 이미 완료됨). 없으면 즉석 조회.
      final wmAddress =
          await (_wmAddressFuture ?? _resolveWmAddress(wmSettings));
      // applyWatermark는 이미지를 rotateDeg로 회전한 '뒤' 그 위에 굽는데,
      // containerPosX/Y는 세로 프리뷰 좌표계 기준이라 그대로 두면 가로에서 축이
      // 회전만큼 어긋난다(AR 경로와 동일 문제). 저장 회전과 같은 회전을 위치에도
      // 적용해 프리뷰 위치와 맞춘다. 세로(turns=0)는 그대로.
      var bakeWm = wmSettings;
      if (wmSettings != null) {
        final px = wmSettings.containerPosX, py = wmSettings.containerPosY;
        final (double bpx, double bpy) = switch (_uiQuarterTurns) {
          1 => (py, 1 - px),
          3 => (1 - py, px),
          _ => (px, py),
        };
        bakeWm = wmSettings.copyWith(containerPosX: bpx, containerPosY: bpy);
      }
      // 세로로 저장된 캡처를 실제 기기 방향으로 회전. 워터마크 경로는
      // applyWatermark 내부 재인코딩 단계에서 함께 회전해 추가 비용이 없다.
      // 전면(셀카) 촬영 시 사용자가 켠 경우에만 좌우 반전(미러) 저장.
      final mirror = _useFrontCamera && _mirrorSelfie;
      final photoPath = (bakeWm != null && bakeWm.enabled)
          ? await applyWatermark(file.path, bakeWm,
              address: wmAddress, rotateDegrees: rotateDeg, flipHorizontal: mirror)
          : ((rotateDeg != 0 || mirror)
              ? await rotateImageFile(file.path, rotateDeg, flipHorizontal: mirror)
              : file.path);

      final gps = await _captureGps();
      if (!mounted) return null;
      return (path: photoPath, isVideo: false, gps: gps);
    } finally {
      if (mounted) setState(() => _capturing = false);
    }
  }

  /// 워터마크에 주소 박스가 켜져 있을 때만 역지오코딩해 주소를 반환.
  Future<String?> _resolveWmAddress(WatermarkSettings? wm) async {
    if (wm == null || !wm.enabled) return null;
    final needsAddress = wm.boxes.any(
        (b) => b.visible && b.textContent == WatermarkTextContent.address);
    if (!needsAddress) return null;
    return ref.read(locationProvider.notifier).resolveWatermarkAddress();
  }

  Future<void> _startRecording() async {
    final ctrl = _ctrl;
    if (ctrl == null || !ctrl.value.isInitialized || _isRecording) return;
    if (_blackbox) {
      final st = await VideoTools.status();
      if (st.freeBytes < 2 * 1024 * 1024 * 1024) {
        _showToast('저장 공간이 2GB 미만이라 블랙박스를 시작할 수 없습니다');
        _reportState();
        return;
      }
    }
    try {
      // 워치 미리보기: 녹화와 함께 프레임을 받는다(동시 지원 기기만 — 아니면 프레임 없이 녹화).
      if (ctrl.value.isStreamingImages) await ctrl.stopImageStream();
      await ctrl.startVideoRecording(
          onAvailable: widget.watchPreview ? _onPreviewFrame : null);
      setState(() {
        _isRecording = true;
        _recordSeconds = 0;
      });
      _recordTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() => _recordSeconds++);
        if (_bbRecording && _recordSeconds % 60 == 0) _bbCheckBattery();
      });
      if (_blackbox) {
        _bbSince = DateTime.now();
        _bbArmSegTimer();
        _bbScreen();
      }
      _reportState();
    } catch (e) {
      _showToast('녹화 오류: $e');
      _syncWatchStream();
      _reportState();
    }
  }

  Future<void> _stopRecording() async {
    final ctrl = _ctrl;
    if (ctrl == null || !_isRecording) return;
    _recordTimer?.cancel();
    _recordTimer = null;
    try {
      final file = await ctrl.stopVideoRecording();
      if (mounted) setState(() => _isRecording = false);
      _reportState();
      if (!mounted) return;
      final savedPath = await _saveVideo(file.path);
      final gps = await _captureGps();
      if (!mounted) return;
      final r = (path: savedPath ?? file.path, isVideo: true, gps: gps);
      if (widget.watchRemote) {
        // 워치 원격 세션: 사진처럼 대기열에 저장하고 카메라는 유지(연속 촬영).
        await _queuePhotoLocal(r);
        if (!mounted) return;
        _showToast('녹화 저장됨');
        _syncWatchStream(); // 녹화와 함께 멈춘 미리보기 재개
        return;
      }
      // 동영상은 한 번 녹화로 끝 — 누적 목록에 더해 바로 반환(팝업 없음).
      _captured.add(r);
      _finishWithCaptured();
    } catch (e) {
      if (mounted) {
        setState(() => _isRecording = false);
        _showToast('저장 오류: $e');
      }
      _reportState();
    }
  }

  // ── 블랙박스 ──────────────────────────────────────────────

  static const _kStopTimeout = Duration(seconds: 8);

  /// 조각 길이: 저장 길이 이상이어야 '끝난 조각 1개 + 현재 조각'으로 N분을 덮는다.
  Duration get _bbSegLen => Duration(minutes: math.max(5, _bbMinutes));

  void _bbArmSegTimer() {
    _bbSegTimer?.cancel();
    _bbSegTimer = Timer(_bbSegLen, _bbRotate);
  }

  /// 현재 조각을 닫고 곧바로 새 조각 녹화를 시작한다(약 1초 공백). 실패하면 블랙박스 종료.
  Future<bool> _bbRotate() async {
    final ctrl = _ctrl;
    if (ctrl == null || !_bbRecording || _bbBusy) return false;
    _bbBusy = true;
    _bbSegTimer?.cancel();
    try {
      // 카메라가 녹화를 끝내지 못하면(오류) 응답이 영영 없어 '저장 중'에 멈추므로 시간 제한.
      final f = await ctrl.stopVideoRecording().timeout(_kStopTimeout);
      _bbSegs.add(f.path);
      await ctrl.startVideoRecording(
          onAvailable: widget.watchPreview ? _onPreviewFrame : null);
      // 끝난 조각 1개(≥N분)와 현재 조각이면 충분 — 더 오래된 것은 지운다.
      // 저장 중에는 잘라 붙이는 조각을 지우지 않는다(저장이 끝나면 직접 정리).
      while (!_bbSaving && _bbSegs.length > 1) {
        _deleteQuiet(_bbSegs.removeAt(0));
      }
      _bbArmSegTimer();
      _bbBusy = false;
      return true;
    } catch (e) {
      _bbBusy = false;
      await _bbEnd();
      if (mounted) _showToast('블랙박스 오류: $e');
      return false;
    }
  }

  /// 저장: 직전 저장(또는 시작) 이후 최대 N분을 잘라 저장하고 녹화는 계속한다.
  Future<void> _bbSave() async {
    if (!_bbRecording || _bbBusy || _bbSaving) return;
    final now = DateTime.now();
    final keepMs = math.min(
        _bbMinutes * 60000, now.difference(_bbSince ?? now).inMilliseconds);
    if (keepMs < 1000) {
      _showToast('저장할 새 영상이 없습니다');
      return;
    }
    setState(() => _bbSaving = true);
    _reportState(busy: true); // 워치: 저장 중
    try {
      if (!await _bbRotate()) return;
      final segs = List<String>.of(_bbSegs);
      _bbSince = now;
      final tmp = await getTemporaryDirectory();
      final out = '${tmp.path}/bb_${now.millisecondsSinceEpoch}.mp4';
      final ms = await VideoTools.trimTail(segs, keepMs, out);
      // 저장 시점 이전 조각은 다음 저장에 쓰이지 않는다.
      for (final p in segs) {
        _bbSegs.remove(p);
        _deleteQuiet(p);
      }
      final savedPath = await _saveVideo(out);
      final gps = await _captureGps();
      final r = (path: savedPath ?? out, isVideo: true, gps: gps);
      if (widget.watchRemote) {
        await _queuePhotoLocal(r);
        if (savedPath != null) _deleteQuiet(out);
      } else {
        _captured.add(r);
      }
      if (mounted) _showToast('${_fmtDuration(ms)} 영상 저장됨');
      if (widget.watchRemote) {
        _remoteChannel.invokeMethod('bbSaved').catchError((_) => null);
      }
    } catch (e) {
      if (mounted) _showToast('저장 오류: $e');
    } finally {
      if (mounted) setState(() => _bbSaving = false);
      _reportState();
    }
  }

  /// 블랙박스 끝내기: 저장하지 않고 녹화를 멈추고 조각을 지운다.
  Future<void> _bbEnd() async {
    if (!_isRecording) return;
    _bbSegTimer?.cancel();
    _recordTimer?.cancel();
    _recordTimer = null;
    _dimTimer?.cancel();
    VideoTools.screen(keepOn: false);
    if (mounted) setState(() => _isRecording = false);
    try {
      final f = await _ctrl?.stopVideoRecording().timeout(_kStopTimeout);
      if (f != null) _deleteQuiet(f.path);
    } catch (_) {}
    for (final p in _bbSegs) {
      _deleteQuiet(p);
    }
    _bbSegs.clear();
    _reportState();
    _syncWatchStream();
  }

  /// 배터리 10% 이하: 마지막 구간을 저장하고 끝낸다.
  Future<void> _bbCheckBattery() async {
    final st = await VideoTools.status();
    if (st.battery > 10 || !_bbRecording) return;
    await _bbSave();
    await _bbEnd();
    if (mounted) _showToast('배터리 부족으로 블랙박스를 종료했습니다');
  }

  /// 화면 켜짐 유지 + 10초간 조작이 없으면 창 밝기를 최저로(버튼은 보이게).
  void _bbScreen() {
    _dimTimer?.cancel();
    VideoTools.screen(keepOn: true);
    _dimTimer = Timer(const Duration(seconds: 10), () {
      if (_bbRecording) {
        VideoTools.screen(keepOn: true, brightness: _kDimBrightness);
      }
    });
  }

  Future<void> _toggleBlackbox() async {
    if (_isRecording) return;
    final next = !_blackbox;
    setState(() => _blackbox = next);
    _reportState();
    await VideoTools.setSettings(blackbox: next);
    _showToast(next ? '블랙박스: 저장 시 최근 $_bbMinutes분' : '동영상');
  }

  void _deleteQuiet(String path) {
    File(path).delete().catchError((_) => File(path));
  }

  String _fmtDuration(int ms) {
    final s = (ms / 1000).round();
    return s >= 60 ? '${s ~/ 60}분 ${s % 60}초' : '$s초';
  }

  Future<String?> _saveVideo(String tempPath) async {
    return await saveToGallery(tempPath, relativePath: 'DCIM/nakkda');
  }

  String get _timerLabel {
    final m = (_recordSeconds ~/ 60).toString().padLeft(2, '0');
    final s = (_recordSeconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    if (_error != null) {
      return Scaffold(
        backgroundColor: Colors.black,
        body: SafeArea(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.error_outline, color: Colors.white, size: 48),
              const SizedBox(height: 16),
              Text(_error!,
                  style: const TextStyle(color: Colors.white),
                  textAlign: TextAlign.center),
              const SizedBox(height: 16),
              if (_permissionDenied)
                FilledButton(
                  onPressed: () => openAppSettings(),
                  child: const Text('설정 열기'),
                ),
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('돌아가기',
                    style: TextStyle(color: Colors.white)),
              ),
            ],
          ),
        ),
      );
    }

    final ctrl = _ctrl;
    if (ctrl == null || !ctrl.value.isInitialized) {
      return const Scaffold(
        backgroundColor: Colors.black,
        body: Center(child: CircularProgressIndicator(color: Colors.white)),
      );
    }

    final wm = ref.watch(settingsProvider).valueOrNull?.watermark;
    final wmEnabled = wm?.enabled ?? false;

    // 전면 프리뷰는 플러그인이 기본 미러로 표시한다. 반전 OFF면 프리뷰를 역으로
    // 뒤집어 미러를 해제해, 저장 이미지(반전 OFF=미러 안 함)와 화면을 일치시킨다.
    final previewFlipX = _useFrontCamera && !_mirrorSelfie;

    // 커버 핏 프레임: 프리뷰·워터마크를 왜곡 없이 화면에 채운다(종횡비 유지).
    // 프리뷰와 워터마크를 같은 ClipRect+FittedBox(cover) 프레임에 넣어 좌표계를 공유
    // → 라이브 미리보기가 저장 사진과 일치한다.
    final ps = ctrl.value.previewSize!;
    final isPortrait =
        MediaQuery.of(context).orientation == Orientation.portrait;
    final frameSize = isPortrait
        ? Size(math.min(ps.width, ps.height), math.max(ps.width, ps.height))
        : Size(math.max(ps.width, ps.height), math.min(ps.width, ps.height));
    Widget coverBox(Widget child) => ClipRect(
          child: FittedBox(
            fit: BoxFit.cover,
            child: SizedBox(
              width: frameSize.width,
              height: frameSize.height,
              child: child,
            ),
          ),
        );

    return PopScope(
      // 녹화 중이거나 찍어 둔 것이 있으면 뒤로가기를 가로채 정리한 뒤 결과와 함께 닫는다
      // (그냥 닫으면 블랙박스 녹화가 멈추지 않고 남아 다음 녹화·저장이 멈추고, 저장분이 메모에 안 들어감).
      canPop: !_isRecording && !_bbSaving && _captured.isEmpty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _onBack();
      },
      child: Scaffold(
      backgroundColor: Colors.black,
      body: Listener(
        // 블랙박스 녹화 중 화면을 만지면 밝기 복구(10초 뒤 다시 최저).
        onPointerDown: (_) {
          if (_bbRecording) _bbScreen();
        },
        child: Stack(
        fit: StackFit.expand,
        children: [
          GestureDetector(
            onTapDown: (d) async {
              final size = context.size;
              if (size == null) return;
              var x = (d.localPosition.dx / size.width).clamp(0.0, 1.0);
              final y = (d.localPosition.dy / size.height).clamp(0.0, 1.0);
              // 프리뷰를 뒤집어 보여줄 땐 포커스 x도 뒤집어 실제 지점에 맞춘다.
              if (previewFlipX) x = 1.0 - x;
              try {
                await _ctrl?.setFocusPoint(Offset(x, y));
                await _ctrl?.setExposurePoint(Offset(x, y));
              } catch (_) {}
            },
            onScaleStart: (d) {
              _baseZoom = _currentZoom;
              _scaleSwipeDx = 0;
              _scaleSwipeDy = 0;
              _scaleMaxPointers = d.pointerCount;
            },
            onScaleUpdate: (d) {
              _scaleMaxPointers = math.max(_scaleMaxPointers, d.pointerCount);
              if (d.pointerCount >= 2) {
                // 두 손가락: 핀치 줌
                final newZoom =
                    (_baseZoom * d.scale).clamp(_minZoom, _maxZoom);
                if (newZoom != _currentZoom) {
                  setState(() => _currentZoom = newZoom);
                  _ctrl?.setZoomLevel(newZoom);
                }
              } else {
                // 한 손가락: 가로/세로 이동 누적(가로=모드 전환, 세로=카메라 전환)
                _scaleSwipeDx += d.focalPointDelta.dx;
                _scaleSwipeDy += d.focalPointDelta.dy;
              }
            },
            onScaleEnd: (d) {
              if (_isRecording) return;
              // 핀치(2손가락)였으면 스와이프 처리 안 함
              if (_scaleMaxPointers >= 2) return;
              final adx = _scaleSwipeDx.abs();
              final ady = _scaleSwipeDy.abs();
              if (adx < 80 && ady < 80) return;
              if (ady > adx) {
                // 세로 스와이프: 전면/후면 카메라 전환(일반 카메라와 동일)
                _flipCamera();
                return;
              }
              // 가로 스와이프: 사진/동영상 모드 전환
              if (_scaleSwipeDx < 0 && !_isVideoMode) {
                _switchMode(true);
              } else if (_scaleSwipeDx > 0 && _isVideoMode) {
                _switchMode(false);
              }
            },
            child: coverBox(
              previewFlipX
                  ? Transform.flip(flipX: true, child: CameraPreview(ctrl))
                  : CameraPreview(ctrl),
            ),
          ),
          // 워터마크 프리뷰 (사진 모드에서만) — 프리뷰와 같은 커버 프레임 좌표계.
          if (!_isVideoMode && wmEnabled && wm != null)
            coverBox(Stack(children: [
              _WatermarkOverlay(
                wm: wm,
                previewSize: ctrl.value.previewSize!,
                frameSize: frameSize,
                quarterTurns: _uiQuarterTurns,
                address: _wmAddress,
                onMove: (x, y) => ref
                    .read(settingsProvider.notifier)
                    .updateWatermark(
                        wm.copyWith(containerPosX: x, containerPosY: y)),
              ),
            ])),
          // 녹화 중 인디케이터
          if (_isRecording)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: SafeArea(
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                    margin: const EdgeInsets.only(top: 4),
                    decoration: BoxDecoration(
                      color: Colors.black54,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: _rot(Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.circle, color: Colors.red, size: 10),
                        const SizedBox(width: 6),
                        Text(
                          _blackbox
                              ? '블랙박스  $_timerLabel · 저장 시 최근 $_bbMinutes분'
                              : 'REC  $_timerLabel',
                          style: const TextStyle(
                            color: Colors.white, fontSize: 13, fontWeight: FontWeight.bold),
                        ),
                      ],
                    )),
                  ),
                ),
              ),
            ),
          // 상단 바
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: SafeArea(
              child: Row(
                children: [
                  IconButton(
                    icon: _rot(const Icon(Icons.arrow_back, color: Colors.white)),
                    onPressed: _isRecording ? null : _finishWithCaptured,
                  ),
                  // 독립 실행일 때만: 카메라 닫고 조과 카운터로 이동.
                  if (widget.standalone && !_isRecording)
                    GestureDetector(
                      onTap: _goToCounter,
                      child: Container(
                        padding:
                            const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: Colors.black54,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: _rot(const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.exposure_plus_1,
                                color: Colors.white, size: 16),
                            SizedBox(width: 4),
                            Text('카운터',
                                style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 13,
                                    fontWeight: FontWeight.bold)),
                          ],
                        )),
                      ),
                    ),
                  const Spacer(),
                  // 동영상 모드: 일반/블랙박스 전환 버튼(녹화 중엔 위쪽 녹화 표시와 겹치므로 숨김)
                  if (_isVideoMode && !_isRecording)
                    GestureDetector(
                      onTap: _isRecording ? null : _toggleBlackbox,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        margin: const EdgeInsets.only(right: 8),
                        decoration: BoxDecoration(
                          color: Colors.black54,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: _rot(Text(
                          _blackbox ? '블랙박스 $_bbMinutes분' : '동영상',
                          style: TextStyle(
                            color: _isRecording ? Colors.white60 : Colors.white,
                            fontSize: 13,
                            fontWeight: FontWeight.bold,
                          ),
                        )),
                      ),
                    ),
                  // 동영상 모드: 해상도 버튼
                  if (_isVideoMode)
                    GestureDetector(
                      onTap: _isRecording ? null : _toggleResolution,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: Colors.black54,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: _rot(Text(
                          _videoResolution == ResolutionPreset.veryHigh ? '1080p' : '720p',
                          style: TextStyle(
                            color: _isRecording ? Colors.white38 : Colors.white,
                            fontSize: 13,
                            fontWeight: FontWeight.bold,
                          ),
                        )),
                      ),
                    ),
                  const SizedBox(width: 8),
                ],
              ),
            ),
          ),
          // 우측 중앙 메뉴: (셀카일 때) 좌우 반전 토글 + 워터마크 토글
          if (!_isVideoMode && (_useFrontCamera || wm != null))
            Positioned(
              top: 0,
              bottom: 0,
              right: 8,
              child: SafeArea(
                child: Align(
                  alignment: Alignment.centerRight,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // 전면(셀카)일 때만: 좌우 반전(미러) 저장 토글
                      if (_useFrontCamera)
                        _circleIconBtn(
                          icon: Icons.flip,
                          active: _mirrorSelfie,
                          onTap: () {
                            setState(() => _mirrorSelfie = !_mirrorSelfie);
                            _showToast(
                                _mirrorSelfie ? '좌우 반전 ON' : '좌우 반전 OFF');
                          },
                        ),
                      if (_useFrontCamera && wm != null)
                        const SizedBox(height: 12),
                      if (wm != null)
                        _circleIconBtn(
                          icon: Icons.water_drop,
                          active: wmEnabled,
                          onTap: () {
                            final next = !wmEnabled;
                            ref
                                .read(settingsProvider.notifier)
                                .updateWatermark(wm.copyWith(enabled: next));
                            _showToast(next ? '워터마크 ON' : '워터마크 OFF');
                          },
                        ),
                    ],
                  ),
                ),
              ),
            ),
          // 하단: 모드 선택 + 촬영 버튼
          Positioned(
            bottom: 0,
            left: 0,
            right: 0,
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.only(bottom: 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // 현재 줌 배율 표시 (기기가 줌을 지원할 때만)
                    if (_maxZoom > _minZoom + 0.01) ...[
                      _rot(Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 5),
                        decoration: BoxDecoration(
                          color: Colors.black54,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Text(
                          '${_currentZoom.toStringAsFixed(1)}x',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 13,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      )),
                      const SizedBox(height: 10),
                    ],
                    // 모드 선택 탭
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        GestureDetector(
                          onTap: _isVideoMode && !_isRecording
                              ? () => _switchMode(false)
                              : null,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                            child: _rot(Text(
                              '사진',
                              style: TextStyle(
                                color: !_isVideoMode ? Colors.white : Colors.white38,
                                fontSize: 14,
                                fontWeight: !_isVideoMode
                                    ? FontWeight.bold
                                    : FontWeight.normal,
                              ),
                            )),
                          ),
                        ),
                        GestureDetector(
                          onTap: !_isVideoMode && !_isRecording
                              ? () => _switchMode(true)
                              : null,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                            child: _rot(Text(
                              '동영상',
                              style: TextStyle(
                                color: _isVideoMode ? Colors.white : Colors.white38,
                                fontSize: 14,
                                fontWeight: _isVideoMode
                                    ? FontWeight.bold
                                    : FontWeight.normal,
                              ),
                            )),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    // 촬영 버튼(블랙박스 녹화 중: 가운데=저장, 왼쪽=끝내기)
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        SizedBox(
                          width: 92,
                          child: _bbRecording
                              ? Center(
                                  child: GestureDetector(
                                    onTap: _bbSaving ? null : _bbEnd,
                                    child: Container(
                                      width: 48,
                                      height: 48,
                                      decoration: const BoxDecoration(
                                        color: Color(0x99000000),
                                        shape: BoxShape.circle,
                                      ),
                                      child: _rot(const Icon(Icons.stop,
                                          color: Colors.white, size: 26)),
                                    ),
                                  ),
                                )
                              : null,
                        ),
                    GestureDetector(
                      onTap: _isVideoMode
                          ? (_isRecording
                              ? (_blackbox ? _bbSave : _stopRecording)
                              : _startRecording)
                          : (_capturing ? null : _capture),
                      child: Container(
                        width: 68,
                        height: 68,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: Colors.white,
                          border: Border.all(color: Colors.grey.shade400, width: 4),
                        ),
                        child: Center(
                          child: _bbRecording
                              ? (_bbSaving
                                  ? const Padding(
                                      padding: EdgeInsets.all(18),
                                      child: CircularProgressIndicator(
                                          strokeWidth: 3, color: Colors.red),
                                    )
                                  : Container(
                                      width: 52,
                                      height: 52,
                                      alignment: Alignment.center,
                                      decoration: const BoxDecoration(
                                        color: Colors.red,
                                        shape: BoxShape.circle,
                                      ),
                                      child: _rot(const Text('저장',
                                          style: TextStyle(
                                              color: Colors.white,
                                              fontSize: 15,
                                              fontWeight: FontWeight.w900))),
                                    ))
                              : _isVideoMode
                              ? AnimatedContainer(
                                  duration: const Duration(milliseconds: 200),
                                  width: _isRecording ? 24 : 52,
                                  height: _isRecording ? 24 : 52,
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: Colors.red,
                                    borderRadius: BorderRadius.circular(
                                        _isRecording ? 5 : 26),
                                  ),
                                  // 워치와 같은 표기: 녹화 전엔 REC.
                                  child: _isRecording
                                      ? null
                                      : _rot(const Text('REC',
                                          style: TextStyle(
                                              color: Colors.white,
                                              fontSize: 14,
                                              fontWeight: FontWeight.w900))),
                                )
                              : (_capturing
                                  ? const Padding(
                                      padding: EdgeInsets.all(18),
                                      child: CircularProgressIndicator(strokeWidth: 3),
                                    )
                                  : null),
                        ),
                      ),
                    ),
                        const SizedBox(width: 92),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
          // 워치 셀프타이머 카운트다운(피사체가 보도록 크게 중앙 표시)
          if (_countdown != null)
            Positioned.fill(
              child: IgnorePointer(
                child: Container(
                  color: Colors.black.withValues(alpha: 0.25),
                  alignment: Alignment.center,
                  child: Text(
                    '$_countdown',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 120,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
              ),
            ),
          // 토스트
          if (_toastMsg != null)
            Positioned(
              left: 24,
              right: 24,
              bottom: 0,
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 140),
                  child: IgnorePointer(
                    child: AnimatedOpacity(
                      opacity: _toastVisible ? 1.0 : 0.0,
                      duration: const Duration(milliseconds: 300),
                      child: Center(
                        child: _rot(Container(
                          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
                          decoration: BoxDecoration(
                            color: Colors.black87,
                            borderRadius: BorderRadius.circular(24),
                          ),
                          child: Text(
                            _toastMsg!,
                            style: const TextStyle(
                              color: Colors.white, fontSize: 14, fontWeight: FontWeight.w500),
                          ),
                        )),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
      ),
    ));
  }
}

// ── 카메라 뷰 워터마크 오버레이 ───────────────────────────────

class _WatermarkOverlay extends StatefulWidget {
  final WatermarkSettings wm;
  final Size previewSize;
  final Size frameSize; // 커버 프레임(표시 프레임) px — 화면 대신 이 기준으로 배치·크기
  final void Function(double, double)? onMove;
  final int quarterTurns; // 기기 방향에 맞춘 박스 회전
  final String? address; // 조회 완료된 주소(null이면 자리표시자 표시)
  const _WatermarkOverlay(
      {required this.wm,
      required this.previewSize,
      required this.frameSize,
      this.onMove,
      this.quarterTurns = 0,
      this.address});

  @override
  State<_WatermarkOverlay> createState() => _WatermarkOverlayState();
}

class _WatermarkOverlayState extends State<_WatermarkOverlay> {
  late DateTime _now;
  late Timer _timer;
  // 드래그 중 로컬 위치(즉시 반영). 커밋되면 didUpdateWidget에서 해제.
  double? _dragX;
  double? _dragY;
  final _areaKey = GlobalKey();
  final _boxKey = GlobalKey();
  // 잡은 지점과 박스 좌상단의 오프셋(AR과 동일한 상대 이동)
  double _grabDX = 0;
  double _grabDY = 0;

  @override
  void initState() {
    super.initState();
    _now = DateTime.now();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _now = DateTime.now());
    });
  }

  @override
  void didUpdateWidget(covariant _WatermarkOverlay old) {
    super.didUpdateWidget(old);
    if (old.wm.containerPosX != widget.wm.containerPosX ||
        old.wm.containerPosY != widget.wm.containerPosY) {
      _dragX = null;
      _dragY = null;
    }
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final wm = widget.wm;
    final now = _now;
    final visible = wm.boxes
        .where((b) => b.visible && _boxText(b, now).isNotEmpty)
        .toList();
    if (visible.isEmpty) return const SizedBox.shrink();

    // 화면이 아니라 커버 프레임(표시 프레임, 사진 종횡비) 기준으로 배치·크기 계산.
    // 이 오버레이는 프리뷰와 동일한 ClipRect+FittedBox(cover) 안에 있어, 프레임 좌표가
    // 곧 저장 사진 좌표계와 일치한다(미리보기=저장 결과).
    final screenW = widget.frameSize.width;
    final screenH = widget.frameSize.height;

    final sensor = widget.previewSize;
    final photoAspect = math.max(sensor.width, sensor.height) /
        math.min(sensor.width, sensor.height);

    // 사진 px → 화면 px 스케일 (폰트·위치 공통). bake의 shortSide/480 비례와 일치.
    final fontScale =
        math.min(screenW / 480.0, screenH / (480.0 * photoAspect));
    final shortSidePx = fontScale * 480.0;

    // 각 박스 측정
    final sizes = <Size>[];
    final positions = <Offset>[];
    final fonts = <double>[];
    double maxFont = 0;
    for (final b in visible) {
      // 클램프 없이 bake와 동일 공식: 라이브 미리보기 = 저장 사진 크기 일치
      final f = b.fontSize * fontScale;
      fonts.add(f);
      maxFont = math.max(maxFont, f);
      final tp = TextPainter(
        text: TextSpan(
          text: _boxText(b, now),
          style: TextStyle(
            fontSize: f,
            fontWeight: _fontWeight(b.weight),
            fontFamily: _fontFam(b.fontFamily),
            height: 1.25,
          ),
        ),
        textDirection: TextDirection.ltr,
        textAlign: _align(b.alignment),
        textScaler: TextScaler.noScaling,
      )..layout();
      // +2px: 시스템 글꼴 배율 무시(noScaling)와 함께 서브픽셀 줄바꿈 방지
      final nat = Size(tp.width + 2, tp.height);
      // 박스 90°/270° 회전 시 footprint 가로·세로가 뒤바뀜
      sizes.add(b.quarterTurns % 2 != 0 ? Size(nat.height, nat.width) : nat);
      positions.add(Offset(b.dx * shortSidePx, b.dy * shortSidePx));
    }

    double minX = double.infinity, minY = double.infinity;
    double maxX = -double.infinity, maxY = -double.infinity;
    for (var i = 0; i < visible.length; i++) {
      final p = positions[i], s = sizes[i];
      minX = math.min(minX, p.dx);
      minY = math.min(minY, p.dy);
      maxX = math.max(maxX, p.dx + s.width);
      maxY = math.max(maxY, p.dy + s.height);
    }

    final pad = maxFont * 0.4;
    final containerSize =
        Size((maxX - minX) + pad * 2, (maxY - minY) + pad * 2);

    final boxColor = Color(wm.bgColorArgb);
    final draggable = widget.onMove != null;

    // 컨테이너 = 배경 + 그 안에 자유 배치된 박스들. 카메라에선 컨테이너 전체만 이동.
    final box = Container(
      key: _boxKey,
      width: containerSize.width,
      height: containerSize.height,
      decoration: BoxDecoration(
        color: boxColor,
        borderRadius: BorderRadius.circular(pad * 0.5),
        border: (draggable && !wm.hideContainerBorder)
            ? Border.all(color: Colors.white.withValues(alpha: 0.5), width: 1)
            : null,
      ),
      child: Stack(
        children: [
          for (var i = 0; i < visible.length; i++)
            Positioned(
              left: pad + (positions[i].dx - minX),
              top: pad + (positions[i].dy - minY),
              child: Builder(builder: (_) {
                final turns = visible[i].quarterTurns;
                final swapped = turns % 2 != 0;
                // footprint(sizes[i])에서 회전 전 자연 크기 복원
                final natW = swapped ? sizes[i].height : sizes[i].width;
                final natH = swapped ? sizes[i].width : sizes[i].height;
                final t = SizedBox(
                  width: natW,
                  height: natH,
                  child: Text(
                    _boxText(visible[i], now),
                    textAlign: _align(visible[i].alignment),
                    textScaler: TextScaler.noScaling,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.visible,
                    style: TextStyle(
                      color: Color(visible[i].textColor),
                      fontSize: fonts[i],
                      fontWeight: _fontWeight(visible[i].weight),
                      fontFamily: _fontFam(visible[i].fontFamily),
                      fontFamilyFallback: const ['MaterialIcons'],
                      shadows: const [Shadow(blurRadius: 2)],
                      height: 1.25,
                    ),
                  ),
                );
                return turns % 4 == 0
                    ? t
                    : RotatedBox(quarterTurns: turns, child: t);
              }),
            ),
        ],
      ),
    );

    final margin = shortSidePx * 0.01;
    final posX = _dragX ?? wm.containerPosX;
    final posY = _dragY ?? wm.containerPosY;

    // 가로 회전 시 박스의 화면 점유 footprint는 가로/세로가 뒤바뀐다.
    // 이를 반영하지 않으면 가로에서 한 축(사용자 기준 상하) 이동 범위가 크게 줄어든다.
    final landscape = widget.quarterTurns.isOdd;
    final footW = landscape ? containerSize.height : containerSize.width;
    final footH = landscape ? containerSize.width : containerSize.height;

    // 자유 위치: posX/posY(0~1). 사진 가장자리(거의 구석)까지 배치.
    // 시스템 바 안전영역(viewPadding) 미적용 → 저장 사진과 동일하게 구석까지 이동 가능.
    return Positioned.fill(
      child: Padding(
        padding: EdgeInsets.all(margin),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final availW = constraints.maxWidth;
            final availH = constraints.maxHeight;
            // footprint(회전 반영) 기준 자유 이동 범위
            final freeW = (availW - footW).clamp(0.0, double.infinity);
            final freeH = (availH - footH).clamp(0.0, double.infinity);

            Offset? areaLocal(Offset global) {
              final rb =
                  _areaKey.currentContext?.findRenderObject() as RenderBox?;
              return rb?.globalToLocal(global);
            }

            // 잡은 지점 기준 상대 이동(점프 없음) — footprint 중심 기준
            void onStart(Offset global) {
              final local = areaLocal(global);
              if (local == null) return;
              final cx = footW / 2 + (_dragX ?? wm.containerPosX) * freeW;
              final cy = footH / 2 + (_dragY ?? wm.containerPosY) * freeH;
              _grabDX = cx - local.dx;
              _grabDY = cy - local.dy;
            }

            void onMove(Offset global) {
              final local = areaLocal(global);
              if (local == null) return;
              final cx = local.dx + _grabDX;
              final cy = local.dy + _grabDY;
              setState(() {
                _dragX =
                    freeW > 0 ? ((cx - footW / 2) / freeW).clamp(0.0, 1.0) : 0.0;
                _dragY =
                    freeH > 0 ? ((cy - footH / 2) / freeH).clamp(0.0, 1.0) : 0.0;
              });
            }

            // footprint 중심 → 회전 전 박스 좌상단(중심 정렬 후 회전)
            final centerX = footW / 2 + posX * freeW;
            final centerY = footH / 2 + posY * freeH;

            return SizedBox(
              key: _areaKey,
              width: availW,
              height: availH,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned(
                    left: centerX - containerSize.width / 2,
                    top: centerY - containerSize.height / 2,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onPanStart:
                          !draggable ? null : (d) => onStart(d.globalPosition),
                      onPanUpdate:
                          !draggable ? null : (d) => onMove(d.globalPosition),
                      onPanEnd: !draggable
                          ? null
                          : (_) {
                              if (_dragX != null && _dragY != null) {
                                widget.onMove!(_dragX!, _dragY!);
                              }
                            },
                      child: AnimatedRotation(
                        turns: widget.quarterTurns / 4,
                        duration: const Duration(milliseconds: 250),
                        child: box,
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  String _fontFam(WatermarkFont f) => switch (f) {
        WatermarkFont.monospace => 'monospace',
        WatermarkFont.serif => 'serif',
        WatermarkFont.sansSerif => 'sans-serif',
        WatermarkFont.heavy => kWatermarkHeavyFont,
      };

  FontWeight _fontWeight(WatermarkWeight w) => switch (w) {
        WatermarkWeight.normal => FontWeight.w400,
        WatermarkWeight.bold => FontWeight.w700,
        WatermarkWeight.black => FontWeight.w900,
      };

  TextAlign _align(WatermarkAlign a) => switch (a) {
        WatermarkAlign.left => TextAlign.left,
        WatermarkAlign.center => TextAlign.center,
        WatermarkAlign.right => TextAlign.right,
      };

  String _boxText(WatermarkBox b, DateTime now) {
    switch (b.type) {
      case WatermarkLineType.date:
        return _fmtDate(now, b.dateFormat);
      case WatermarkLineType.time:
        return b.timeFormat.isEmpty ? '' : _fmtTime(now, b.timeFormat);
      case WatermarkLineType.customText:
      case WatermarkLineType.customText2:
        // 주소는 조회 완료 전엔 자리표시자, 완료되면 실제 주소를 표시.
        final addr = widget.address?.trim();
        return switch (b.textContent) {
          WatermarkTextContent.text => b.customText.trim(),
          WatermarkTextContent.year => '${now.year}',
          WatermarkTextContent.address =>
            '${String.fromCharCode(Icons.location_on.codePoint)} '
                '${addr != null && addr.isNotEmpty ? addr : '시/군/구/동'}',
        };
    }
  }

  String _fmtDate(DateTime dt, String fmt) {
    final y = dt.year.toString();
    final yy = (dt.year % 100).toString().padLeft(2, '0');
    final mm = dt.month.toString().padLeft(2, '0');
    final dd = dt.day.toString().padLeft(2, '0');
    final hh = dt.hour.toString().padLeft(2, '0');
    final min = dt.minute.toString().padLeft(2, '0');
    final sec = dt.second.toString().padLeft(2, '0');
    final mmm = _monthAbbr[dt.month - 1];
    switch (fmt) {
      case 'yy/MM/dd': return '$yy/$mm/$dd';
      case 'MM/dd': return '$mm/$dd';
      case 'MMM/dd': return '$mmm/$dd';
      case 'yyyy MMM dd': return '$y $mmm $dd';
      case 'yyyy-MM-dd HH:mm:ss': return '$y-$mm-$dd $hh:$min:$sec';
      case 'yyyy-MM-dd HH:mm': return '$y-$mm-$dd $hh:$min';
      default: return '$y-$mm-$dd';
    }
  }

  static const _monthAbbr = [
    'JAN', 'FEB', 'MAR', 'APR', 'MAY', 'JUN',
    'JUL', 'AUG', 'SEP', 'OCT', 'NOV', 'DEC',
  ];

  String _fmtTime(DateTime dt, String fmt) {
    final hh = dt.hour.toString().padLeft(2, '0');
    final min = dt.minute.toString().padLeft(2, '0');
    final sec = dt.second.toString().padLeft(2, '0');
    return fmt == 'HH:mm:ss' ? '$hh:$min:$sec' : '$hh:$min';
  }
}
