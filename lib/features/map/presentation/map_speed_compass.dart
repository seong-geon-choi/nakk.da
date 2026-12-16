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
      (_headingUp || (_followMode && (_speedKmh ?? 0) < 3));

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
      if (_deviceHeading != null) _setState(() => _deviceHeading = null);
    }
  }

  void _onCompass(CompassReading r) {
    if (!mounted) return;
    _setState(() => _deviceHeading = r.heading);
    if (_headingUp) _rotateMap(mapRotationForHeading(r.heading));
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

  void _onCompassTap() {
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
    // 누르면 다음 모양으로.
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _nextFollowIcon,
      child: body,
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
