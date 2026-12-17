part of 'map_screen.dart';

extension _MapSpeedCompass on _MapScreenState {

  Future<void> _loadSpeedo() async {
    final p = await SharedPreferences.getInstance();
    if (!mounted) return;
    _speedoRight = p.getDouble(_MapScreenState._kSpeedoRight);
    _speedoBottom = p.getDouble(_MapScreenState._kSpeedoBottom);
    _followIcon = (p.getInt(_MapScreenState._kFollowIcon) ?? 0) % _MapScreenState._followIconCount;
    _headingUp = p.getBool(_MapScreenState._kHeadingUp) ?? false;
    _syncCompass();
    _setState(() => _speedKnots = p.getBool(_MapScreenState._kSpeedKnots) ?? false);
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
    _setState(() {
      _followMode = on;
      if (!on) {
        _followPos = null;
        _followHeading = null;
        _movedHeadingAt = null;
      }
    });
    _showToastMessage(on ? '내 위치 따라가기' : '따라가기 해제');
    _syncSpeedStream();
    _syncCompass();
  }

  /// 표시 조건(A·C)에 맞게 위치 받기를 시작·중지한다.
  void _syncSpeedStream() {
    if (_speedoOn) {
      if (_speedSub == null) _startSpeedStream();
    } else {
      _stopSpeedStream();
      if (mounted) _setState(() => _speedKmh = null);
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
      _setState(() => _speedAuto = true);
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
      if (mounted && v != _speedKmh) _setState(() => _speedKmh = v);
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
    _setState(() {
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
    _syncCompass();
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
      _setState(() => _speedAuto = false);
      _syncSpeedStream();
    }
  }


  bool get _needCompass =>
      !_noCompassSensor &&
      _appResumed &&
      (_headingUp ||
          _compassSheetOpen ||
          _followMode || // 내 위치에 '보는 방향' 부채꼴
          _currentLocMarker != null);

  void _syncCompass() {
    if (!mounted) return;
    if (_needCompass) {
      if (_compassSub != null) return;
      final c = _mapController.camera.center;
      _compassSub = CompassService.watch(lat: c.latitude, lng: c.longitude)
          .listen(_onCompass, onError: (Object e) {
        _compassSub = null;
        if (e is PlatformException && e.code == 'no_sensor') {
          _noCompassSensor = true;
          if (mounted) {
            _setState(() => _headingUp = false);
            _showToastMessage('이 폰에는 방향 센서가 없어 나침반 방향을 쓸 수 없어요');
          }
        }
      });
    } else if (_compassSub != null) {
      _compassSub!.cancel();
      _compassSub = null;
      _lastCompassAcc = -1; // 다시 켤 때 첫 값으로 '보정 완료'를 알리지 않게
      if (_deviceHeading != null) _setState(() => _deviceHeading = null);
    }
  }

  void _onCompass(CompassReading r) {
    if (!mounted) return;
    _setState(() => _deviceHeading = r.heading);
    _compassInfo.value = r;
    if (_compassShake.feed(DateTime.now(), r.heading)) {
      // 흔드는 중: 시작 전 정확도를 기억하고, 1.5초 조용하면 끝난 것으로 본다.
      if (_shakeEndTimer == null) _accBeforeShake = _lastCompassAcc;
      _shakeEndTimer?.cancel();
      _shakeEndTimer = Timer(const Duration(milliseconds: 1500), _onShakeEnd);
    } else if (_shakeEndTimer == null &&
        compassCalibrated(_lastCompassAcc, r.accuracy)) {
      // 흔들기로 못 잡은(천천히 돌린) 보정도 '높음'이 되면 알린다.
      _lowAccuracyWarned = false;
      _showToastMessage('나침반 보정 완료 — 정확도 높음');
    }
    if (r.accuracy >= 0) _lastCompassAcc = r.accuracy;
    if (_headingUp && !_rotateManual) _rotateMap(mapRotationForHeading(r.heading));
    if (r.lowAccuracy && !_lowAccuracyWarned) {
      _lowAccuracyWarned = true;
      _showToastMessage('나침반이 부정확해요. 폰을 8자로 몇 번 흔들어 보정해 주세요');
    }
  }

  /// 코드로 돌릴 때는 onPositionChanged가 오지 않을 수 있어 나침반 각도도 직접 맞춘다.
  void _rotateMap(double deg) {
    _mapController.rotate(deg);
    if (mounted) _setState(() => _mapRotation = deg);
  }

  void _vibrate(List<int> pattern) {
    AppChannels.media
        .invokeMethod('vibrate', {'pattern': pattern})
        .catchError((_) => null);
  }

  /// 8자 흔들기가 끝나면 지금 정확도를 알린다(바뀌지 않았어도).
  void _onShakeEnd() {
    _shakeEndTimer = null;
    _compassShake.reset();
    if (!mounted) return;
    final acc = _lastCompassAcc;
    final err = _compassInfo.value?.errorDeg;
    final errText = err == null ? '' : ' (오차 약 ${err.round()}°)';
    // 흔드는 중엔 화면을 보기 어려워 진동으로도 알린다: 높음 = 짧게 두 번, 그 외 = 길게 한 번.
    _vibrate(acc == 3 ? const [0, 150, 120, 150] : const [0, 500]);
    if (compassCalibrated(_accBeforeShake, acc)) {
      _lowAccuracyWarned = false;
      _showToastMessage('나침반 보정 완료 — 정확도 높음$errText');
    } else {
      _showToastMessage('나침반 ${compassAccuracyText(acc)}$errText');
    }
  }

  /// 지도 손 조작마다 부른다. 손으로 돌렸으면 그때부터 조작이 [_kRotateBack] 동안 없을 때
  /// 북쪽 위(또는 보는 방향)로 되돌린다. 그 사이 나침반은 지도를 돌리지 않는다.
  void _onMapGesture(double rotation) {
    if (!_rotateManual && (rotation - _mapRotation).abs() < 1) return;
    _rotateManual = true;
    _rotateBackTimer?.cancel();
    _rotateBackTimer = Timer(_MapScreenState._kRotateBack, _restoreRotation);
  }

  void _restoreRotation() {
    _rotateBackTimer?.cancel();
    if (!mounted || !_rotateManual) return;
    _rotateManual = false;
    final h = _deviceHeading;
    if (!_headingUp) {
      _rotateMap(0);
    } else if (h != null) {
      _rotateMap(mapRotationForHeading(h));
    }
  }

  /// 나침반 길게 누르기: 센서 정확도·8자 보정 안내·센서 다시 시작.
  Future<void> _showCompassCalibrate() async {
    if (_noCompassSensor) {
      _showToastMessage('이 폰에는 방향 센서가 없어 나침반 방향을 쓸 수 없어요');
      return;
    }
    _compassSheetOpen = true;
    _syncCompass();
    await showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
          child: ValueListenableBuilder<CompassReading?>(
            valueListenable: _compassInfo,
            builder: (ctx, r, _) {
              final err = r?.errorDeg;
              return Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('나침반 맞추기', style: Theme.of(ctx).textTheme.titleMedium),
                  const SizedBox(height: 12),
                  Text(
                    r == null ? '센서 연결 중…' : compassAccuracyText(r.accuracy),
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                  ),
                  if (err != null) Text('예상 오차 약 ${err.round()}°'),
                  const SizedBox(height: 16),
                  const Row(
                    children: [
                      Icon(Icons.all_inclusive, size: 40),
                      SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          '폰을 들고 공중에 8자를 그리듯 천천히 몇 번 돌려 주세요. '
                          "정확도가 '높음'이 되면 끝입니다.",
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '그래도 방향이 틀리면 [다시 맞추기]를 눌러 보세요. '
                    '자석 케이스·차 안·배 위 금속 근처에서는 맞춰도 틀어질 수 있어요.',
                    style: TextStyle(fontSize: 12, color: Theme.of(ctx).hintColor),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                        onPressed: () => Navigator.pop(ctx),
                        child: const Text('닫기'),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(
                        onPressed: _restartCompass,
                        child: const Text('다시 맞추기'),
                      ),
                    ],
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
    if (!mounted) return;
    _compassSheetOpen = false;
    _syncCompass();
  }

  /// 센서를 끊었다 다시 연결 — 흔들림 보정값을 새로 시작하고 편각도 지금 위치로 다시 계산.
  void _restartCompass() {
    _compassSub?.cancel();
    _compassSub = null;
    _compassInfo.value = null;
    _lastCompassAcc = -1;
    _lowAccuracyWarned = false;
    _syncCompass();
    _showToastMessage('나침반 센서를 다시 시작했어요');
  }

  void _onCompassTap() {
    _rotateBackTimer?.cancel();
    _rotateManual = false;
    if (_headingUp) {
      _setHeadingUp(false);
      _rotateMap(0);
      _showToastMessage('북쪽을 위로 고정');
    } else if (_noCompassSensor) {
      // 방향 센서가 없으면 돌려 둔 지도를 북쪽 위로 되돌리기만 한다.
      _rotateMap(0);
      _showToastMessage('이 폰에는 방향 센서가 없어 나침반 방향을 쓸 수 없어요');
    } else {
      _setHeadingUp(true);
      _showToastMessage('내가 보는 방향으로 지도 회전');
    }
  }

  void _setHeadingUp(bool on) {
    _setState(() => _headingUp = on);
    SharedPreferences.getInstance().then((p) => p.setBool(_MapScreenState._kHeadingUp, on));
    _syncCompass();
  }

  /// 위쪽 막대(사진 기간·시간대 필터) 아래에 나침반을 붙인다.
  Widget _withCompass(Widget bar) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [bar, const SizedBox(height: 8), _buildCompass()],
      );

  Widget _buildCompass() {
    return GestureDetector(
      onTap: _onCompassTap,
      onLongPress: _showCompassCalibrate,
      child: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.8),
          shape: BoxShape.circle,
          border: Border.all(
            color: _headingUp ? const Color(0xFF1E88E5) : Colors.black26,
            width: _headingUp ? 2.5 : 1,
          ),
          boxShadow: const [BoxShadow(blurRadius: 3, color: Colors.black26)],
        ),
        child: Transform.rotate(
          angle: _mapRotation * math.pi / 180,
          child: const CustomPaint(painter: _CompassPainter()),
        ),
      ),
    );
  }


  void _nextFollowIcon() {
    _setState(() => _followIcon = (_followIcon + 1) % _MapScreenState._followIconCount);
    SharedPreferences.getInstance().then(
      (p) => p.setInt(_MapScreenState._kFollowIcon, _followIcon),
    );
  }

  /// 내 위치 아래 '보는 방향' 부채꼴 — 폰이 향한 실제 방향(진북 기준).
  /// 마커는 지도와 함께 돌므로 지도 북쪽 기준 각도 그대로 돌리면 된다. 센서 값이 없으면 숨김.
  Widget _headingCone(double size) {
    final h = _deviceHeading;
    if (h == null) return SizedBox(width: size, height: size);
    return IgnorePointer(
      child: Transform.rotate(
        angle: h * math.pi / 180,
        child: CustomPaint(
          size: Size(size, size),
          painter: const _HeadingConePainter(),
        ),
      ),
    );
  }

  Widget _buildFollowMarker() {
    const blue = Color(0xFF1E88E5);
    final h = followMarkerHeading(
      moveHeading: _followHeading,
      speedKmh: _speedKmh,
      deviceHeading: _deviceHeading,
    );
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
    // 누르면 다음 모양으로. 아래에 폰이 향한 방향 부채꼴(이동 방향과 따로).
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _nextFollowIcon,
      child: Stack(
        alignment: Alignment.center,
        children: [_headingCone(76), body],
      ),
    );
  }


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
          _setState(() {
            _speedoRight = (cur.dx - d.delta.dx).clamp(0.0, size.width - 80);
            _speedoBottom = (cur.dy - d.delta.dy).clamp(0.0, size.height - 80);
          });
        },
        onPanEnd: (_) async {
          final p = await SharedPreferences.getInstance();
          await p.setDouble(_MapScreenState._kSpeedoRight, _speedoRight ?? 12);
          await p.setDouble(_MapScreenState._kSpeedoBottom, _speedoBottom ?? 12);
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
}
