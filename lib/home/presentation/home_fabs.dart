part of 'home_screen.dart';

// ── 드래그 가능한 위치 추가 FAB ──────────────────────────────

class _LocationFab extends ConsumerStatefulWidget {
  final VoidCallback onTap;
  const _LocationFab({required this.onTap});

  @override
  ConsumerState<_LocationFab> createState() => _LocationFabState();
}

class _LocationFabState extends ConsumerState<_LocationFab> {
  double _right = 16;
  double _bottom = 100;

  @override
  void initState() {
    super.initState();
    _loadPosition();
  }

  Future<void> _loadPosition() async {
    try {
      final s = await ref.read(settingsProvider.future);
      if (!mounted) return;
      setState(() {
        _right = s.locationFabRight;
        _bottom = s.locationFabBottom;
      });
    } catch (_) {/* 설정 로드 실패 시 기본 위치 유지 */}
  }

  @override
  Widget build(BuildContext context) {
    final p = _fabPlace(context, _right, _bottom, 0);
    return Positioned(
      right: p.right,
      bottom: p.bottom,
      child: GestureDetector(
        onTap: widget.onTap,
        onPanUpdate: p.compact ? null : (details) {
          setState(() {
            _right -= details.delta.dx;
            _bottom -= details.delta.dy;
          });
        },
        onPanEnd: p.compact ? null : (_) {
          ref
              .read(settingsProvider.notifier)
              .updateLocationFabPosition(_right, _bottom);
        },
        child: Container(
          width: 60,
          height: 60,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Color.alphaBlend(
                    const Color(0x70FFFFFF),
                    Theme.of(context).colorScheme.tertiary),
                Color.alphaBlend(
                    const Color(0x55000000),
                    Theme.of(context).colorScheme.tertiary),
              ],
            ),
            boxShadow: const [
              // 선명한 드롭 섀도 — 버튼이 떠 있는 느낌
              BoxShadow(
                blurRadius: 2,
                offset: Offset(0, 4),
                color: Color(0x99000000),
              ),
              // 확산 섀도 — 깊이감
              BoxShadow(
                blurRadius: 12,
                offset: Offset(0, 8),
                color: Color(0x44000000),
              ),
            ],
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                Icons.add_location_alt,
                color: Theme.of(context).colorScheme.onTertiary,
                size: 22,
              ),
              Text(
                '현장 정보',
                // 고정 크기 둥근 버튼: 큰 글자 설정에서도 넘치지 않게 제한
                textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.2),
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onTertiary,
                  fontSize: 9,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ── 이동 경로 기록 토글 FAB ────────────────────────────────

class _TrackingFab extends ConsumerStatefulWidget {
  const _TrackingFab();

  @override
  ConsumerState<_TrackingFab> createState() => _TrackingFabState();
}

class _TrackingFabState extends ConsumerState<_TrackingFab>
    with WidgetsBindingObserver {
  bool _isActive = false;
  int _trackCount = 0;
  // int _markCount = 0; // '좌표 찍기' 지점 수 — 기능 비활성화로 주석 처리
  Timer? _flushTimer;
  double _right = 16;
  double _bottom = 172;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _reconcileTrackingOnStart();
    _loadPosition();
    // 날짜가 바뀐 뒤 처음 열었으면 하루 1회 자동 백업(Wi-Fi일 때만).
    unawaited(ref.read(backupProvider.notifier).autoDailyBackup());
    // 오늘 메모 저장 등으로 갱신될 때 트래킹 카운트도 재조회
    final savePath = ref.read(settingsProvider).valueOrNull?.savePath ?? '';
    ref.listenManual(
        dayFileProvider(todayMemoFilePath(savePath)), (_, _) => _refreshCount());
  }

  Future<void> _loadPosition() async {
    try {
      final s = await ref.read(settingsProvider.future);
      if (!mounted) return;
      setState(() {
        _right = s.trackingFabRight;
        _bottom = s.trackingFabBottom;
      });
    } catch (_) {/* 설정 로드 실패 시 기본 위치 유지 */}
  }

  @override
  void dispose() {
    _flushTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refreshStatus();
      // 날짜가 바뀐 뒤 처음 돌아왔으면 하루 1회 자동 백업(Wi-Fi일 때만).
      unawaited(ref.read(backupProvider.notifier).autoDailyBackup());
    }
  }

  /// 앱 시작 시 트래킹 상태를 정합화한다.
  /// 프로세스가 강제 종료되면 네이티브 서비스는 죽지만 active 플래그는 true로
  /// 남아(onDestroy 미호출) 버튼은 '기록중'인데 실제 수집은 멈춘다.
  /// → 사용자 의도(설정)가 ON이면 서비스를 (재)시작해 수집을 보장한다
  ///   (이미 떠 있으면 onStartCommand 재호출이라 무해, 권한 없으면 네이티브 no-op).
  Future<void> _reconcileTrackingOnStart() async {
    try {
      final settings = await ref.read(settingsProvider.future);
      if (settings.locationTrackingEnabled &&
          await Permission.locationWhenInUse.isGranted) {
        await TrackingService().startTracking(settings.trackingIntervalMeters);
      }
    } catch (_) {/* 설정/권한 조회 실패 시 아래 새로고침으로 폴백 */}
    await _refreshStatus();
  }

  Future<void> _refreshStatus() async {
    final active = await TrackingService().isTracking();
    if (!mounted) return;
    setState(() => _isActive = active);
    final settingsActive =
        ref.read(settingsProvider).valueOrNull?.locationTrackingEnabled ?? false;
    if (settingsActive != active) {
      await ref.read(settingsProvider.notifier).updateLocationTrackingEnabled(active);
    }
    await _refreshCount();
    // 자정 등으로 네이티브가 트래킹을 멈추면 타이머를 정리해 버튼을 비활성화 유지
    if (active) {
      if (_flushTimer == null) _startFlushTimer();
    } else {
      _flushTimer?.cancel();
      _flushTimer = null;
    }
  }

  Future<void> _refreshCount() async {
    final settings = ref.read(settingsProvider).valueOrNull;
    if (settings == null || settings.savePath.isEmpty) return;
    final today = DateTime.now();
    final repo = ref.read(memoRepositoryProvider);
    final pending = await TrackingService().getAndClearTrackPoints();
    if (pending.isNotEmpty) {
      final byDate = <DateTime, List<TrackPoint>>{};
      for (final p in pending) {
        final d = DateTime(p.timestamp.year, p.timestamp.month, p.timestamp.day);
        byDate.putIfAbsent(d, () => []).add(p);
      }
      for (final entry in byDate.entries) {
        await repo.appendTrackPoints(entry.key, entry.value, settings.savePath);
      }
    }
    final pendingStays = await TrackingService().getAndClearStayPoints();
    if (pendingStays.isNotEmpty) {
      final byDateStay = <DateTime, List<StayPoint>>{};
      for (final p in pendingStays) {
        final d = DateTime(p.start.year, p.start.month, p.start.day);
        byDateStay.putIfAbsent(d, () => []).add(p);
      }
      for (final entry in byDateStay.entries) {
        await repo.appendStayPoints(entry.key, entry.value, settings.savePath);
      }
    }
    final dayFile = await repo.loadDayFile(today, settings.savePath);
    if (mounted) {
      setState(() {
        _trackCount = dayFile?.trackPoints.length ?? 0;
        // _markCount =
        //     dayFile?.trackPoints.where((p) => p.marked).length ?? 0;
      });
    }
  }

  void _startFlushTimer() {
    _flushTimer?.cancel();
    // 30초마다 포인트 플러시 + 네이티브 트래킹 상태 재확인(네이티브 종료 반영)
    _flushTimer = Timer.periodic(const Duration(seconds: 30), (_) => _refreshStatus());
  }

  Future<void> _onTap() async {
    if (_isActive) {
      _flushTimer?.cancel();
      _flushTimer = null;
      await TrackingService().stopTracking();
      await ref.read(settingsProvider.notifier).updateLocationTrackingEnabled(false);
      if (mounted) setState(() => _isActive = false);
      await _refreshCount();
      return;
    }

    // 이동경로 기록은 위치 포그라운드 서비스(상단 알림)로 동작하므로, 앱을 내려도
    // "사용 중(while-in-use)" 권한만으로 계속 기록된다. 백그라운드 위치(항상 허용)는
    // 불필요하며, 요청 시 구글플레이 위치 선언 심사로 검토가 크게 늘어나 제거했다.
    if (!await Permission.locationWhenInUse.isGranted) {
      if (!mounted || !await ensureLocationDisclosure(context)) return;
      final status = await Permission.locationWhenInUse.request();
      if (!status.isGranted) return;
    }

    final settings = ref.read(settingsProvider).valueOrNull;
    final interval = settings?.trackingIntervalMeters ?? 20;
    await TrackingService().startTracking(interval);
    await ref.read(settingsProvider.notifier).updateLocationTrackingEnabled(true);
    if (mounted) setState(() => _isActive = true);
    _startFlushTimer();
    // 활성화 즉시 현재 위치를 1포인트 기록 (정지 상태에선 네이티브 첫 픽스가
    // 최소 이동거리 필터로 지연되므로, 클릭 시점에 바로 한 점 남기고 카운트 표시)
    await _recordCurrentPointNow();
  }

  /// 트랙 포인트 기록용 최신 GPS. 촬영/찍기 시점의 '현재' 위치를 새로 측정한다.
  /// 새 fix(5초, high) → 마지막 known 위치 → 캐시된 위치 순으로 폴백.
  /// locationProvider의 값은 앱 실행/마지막 갱신 시점 값이라, 이동 후 기록하면
  /// 이전 장소가 저장되는 문제를 피하려고 새 측정을 우선한다.
  Future<({double lat, double lng})?> _freshTrackGps() async {
    try {
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 5),
        ),
      );
      return (lat: pos.latitude, lng: pos.longitude);
    } catch (_) {}
    try {
      final pos = await Geolocator.getLastKnownPosition();
      if (pos != null) return (lat: pos.latitude, lng: pos.longitude);
    } catch (_) {}
    final cached = ref.read(locationProvider.notifier).cached;
    if (cached?.latitude != null) {
      return (lat: cached!.latitude!, lng: cached.longitude!);
    }
    return null;
  }

  Future<void> _recordCurrentPointNow() async {
    final settings = ref.read(settingsProvider).valueOrNull;
    if (settings == null || settings.savePath.isEmpty) return;
    final gps = await _freshTrackGps();
    if (gps == null) return;
    final now = DateTime.now();
    await ref.read(memoRepositoryProvider).appendTrackPoints(
      DateTime(now.year, now.month, now.day),
      [TrackPoint(lat: gps.lat, lng: gps.lng, timestamp: now)],
      settings.savePath,
    );
    await _refreshCount();
  }

  // '좌표 찍기' 기능 비활성화(추후 '메모 추가'로 대체 예정) — 주석 처리.
  // /// '좌표 찍기': 현재 위치를 사용자가 찍은 지점(marked)으로 기록한다.
  // /// 이동 경로 점과 같은 트랙 주석으로 저장되어 경로/좌표 연결선에 함께 포함되고,
  // /// 지도에서는 체크 표시로 구별해 렌더된다.
  // Future<void> _onMarkTap() async {
  //   final settings = ref.read(settingsProvider).valueOrNull;
  //   if (settings == null || settings.savePath.isEmpty) return;
  //   final gps = await _freshTrackGps();
  //   if (gps == null) {
  //     if (mounted) showAppToast(context, '현재 위치를 확인할 수 없습니다');
  //     return;
  //   }
  //   final now = DateTime.now();
  //   await ref.read(memoRepositoryProvider).appendTrackPoints(
  //     DateTime(now.year, now.month, now.day),
  //     [TrackPoint(lat: gps.lat, lng: gps.lng, timestamp: now, marked: true)],
  //     settings.savePath,
  //   );
  //   await _refreshCount();
  //   if (mounted) showAppToast(context, '좌표를 찍었습니다');
  // }

  @override
  Widget build(BuildContext context) {
    final p = _fabPlace(context, _right, _bottom, 1);
    return Positioned(
      right: p.right,
      bottom: p.bottom,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          // '좌표 찍기' 버튼: 별도 메모 없이는 용도를 알기 어려워 비활성화(주석).
          // 추후 '메모 추가'로 대체 예정. 관련 구현(_buildMarkButton/_onMarkTap/
          // _markCount)도 아래에서 함께 주석 처리해 사용되는 곳이 없도록 한다.
          // if (_isActive) ...[
          //   _buildMarkButton(context),
          //   const SizedBox(height: 10),
          // ],
          // (카운터 버튼은 따로 옮길 수 있도록 별도 위젯으로 분리 — _CatchLogButton)
          GestureDetector(
            onTap: _onTap,
            onPanUpdate: p.compact ? null : (details) {
              setState(() {
                _right -= details.delta.dx;
                _bottom -= details.delta.dy;
              });
            },
            onPanEnd: p.compact ? null : (_) {
              ref
                  .read(settingsProvider.notifier)
                  .updateTrackingFabPosition(_right, _bottom);
            },
            child: Container(
              width: 60,
              height: 60,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: _isActive
                      ? [
                          Color.alphaBlend(const Color(0x70FFFFFF), Colors.green.shade600),
                          Color.alphaBlend(const Color(0x55000000), Colors.green.shade600),
                        ]
                      : [
                          Color.alphaBlend(
                              const Color(0x70FFFFFF),
                              Theme.of(context).colorScheme.secondary),
                          Color.alphaBlend(
                              const Color(0x55000000),
                              Theme.of(context).colorScheme.secondary),
                        ],
                ),
                boxShadow: const [
                  BoxShadow(blurRadius: 2, offset: Offset(0, 4), color: Color(0x99000000)),
                  BoxShadow(blurRadius: 12, offset: Offset(0, 8), color: Color(0x44000000)),
                ],
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    _isActive ? Icons.route : Icons.route_outlined,
                    color: _isActive ? Colors.white : Theme.of(context).colorScheme.onSecondary,
                    size: 22,
                  ),
                  Text(
                    _isActive ? '기록 중' : '경로 기록',
                    // 고정 크기 둥근 버튼: 큰 글자 설정에서도 넘치지 않게 제한
                    textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.2),
                    style: TextStyle(
                      color: _isActive ? Colors.white : Theme.of(context).colorScheme.onSecondary,
                      fontSize: 9,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (_trackCount > 0)
                    Text(
                      '$_trackCount',
                      // 고정 크기 둥근 버튼: 큰 글자 설정에서도 넘치지 않게 제한
                      textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.2),
                      style: TextStyle(
                        color: _isActive ? Colors.white70 : Theme.of(context).colorScheme.onSecondary.withValues(alpha: 0.7),
                        fontSize: 8,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  // '좌표 찍기' 버튼 위젯 — 기능 비활성화로 주석 처리(추후 '메모 추가'로 대체 예정).
  // /// 경로 기록 중 현재 위치를 좌표로 찍는 버튼(경로 기록 버튼 위에 배치).
  // Widget _buildMarkButton(BuildContext context) {
  //   return GestureDetector(
  //     onTap: _onMarkTap,
  //     child: Container(
  //       width: 60,
  //       height: 60,
  //       decoration: BoxDecoration(
  //         shape: BoxShape.circle,
  //         gradient: LinearGradient(
  //           begin: Alignment.topCenter,
  //           end: Alignment.bottomCenter,
  //           colors: [
  //             Color.alphaBlend(const Color(0x70FFFFFF), Colors.deepPurple.shade400),
  //             Color.alphaBlend(const Color(0x55000000), Colors.deepPurple.shade400),
  //           ],
  //         ),
  //         boxShadow: const [
  //           BoxShadow(blurRadius: 2, offset: Offset(0, 4), color: Color(0x99000000)),
  //           BoxShadow(blurRadius: 12, offset: Offset(0, 8), color: Color(0x44000000)),
  //         ],
  //       ),
  //       child: Column(
  //         mainAxisAlignment: MainAxisAlignment.center,
  //         children: [
  //           const CheckMark(size: 22, strokeWidth: 3.2),
  //           const Text(
  //             '좌표 찍기',
  //             style: TextStyle(
  //               color: Colors.white,
  //               fontSize: 9,
  //               fontWeight: FontWeight.w600,
  //             ),
  //           ),
  //           if (_markCount > 0)
  //             Text(
  //               '$_markCount',
  //               style: const TextStyle(color: Colors.white70, fontSize: 8),
  //             ),
  //         ],
  //       ),
  //     ),
  //   );
  // }
}

// ── 조과 기록 세션 토글 버튼 (경로 기록 버튼과 동일 형태, 따로 끌어서 옮김) ──

class _CatchLogButton extends ConsumerStatefulWidget {
  const _CatchLogButton();

  @override
  ConsumerState<_CatchLogButton> createState() => _CatchLogButtonState();
}

class _CatchLogButtonState extends ConsumerState<_CatchLogButton>
    with WidgetsBindingObserver {
  double _right = 16;
  double _bottom = 244;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadPosition();
  }

  Future<void> _loadPosition() async {
    try {
      final s = await ref.read(settingsProvider.future);
      if (!mounted) return;
      setState(() {
        _right = s.counterFabRight;
        _bottom = s.counterFabBottom;
      });
    } catch (_) {/* 설정 로드 실패 시 기본 위치 유지 */}
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      // 카운터 화면에서 네이티브가 MD를 직접 수정했을 수 있으므로 오늘 메모/지도 갱신
      final savePath = ref.read(settingsProvider).valueOrNull?.savePath ?? '';
      if (savePath.isNotEmpty) {
        ref.invalidate(dayFileProvider(todayMemoFilePath(savePath)));
      }
    }
  }

  Future<void> _onTap() async {
    final settings = ref.read(settingsProvider).valueOrNull;
    final species = (settings?.catchQuickSpecies ?? const [])
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    if (species.isEmpty) {
      if (mounted) showAppToast(context, '설정에서 기록할 어종을 먼저 지정하세요');
      return;
    }
    // 기록마다 현재 위치가 필요하므로 '사용 중' 위치 권한을 확보한다(경로 기록과 동일).
    if (!await Permission.locationWhenInUse.isGranted) {
      if (!mounted || !await ensureLocationDisclosure(context)) return;
      final status = await Permission.locationWhenInUse.request();
      if (!status.isGranted) return;
    }
    // 카운터가 쓸 어종·저장경로를 네이티브에 동기화.
    await CatchLogService().syncConfig(species, settings!.savePath);
    // 워치 그래프 배경용 오늘 조위를 네이티브로 push(best-effort, 블로킹하지 않음).
    unawaited(ref.read(locationProvider.notifier).pushTodayTideToWatch());
    await _maybeAutoAddLocation(); // 첫 진입 시 현장 정보 자동 추가(옵션)
    // 알림창 카운터(포그라운드 세션)를 띄운 뒤 잠금화면 카운터 화면을 연다.
    // 세션은 스와이프로 닫거나 자정(날짜 변경)에 자동 종료된다.
    await CatchLogService().startCatchSession(species);
    await CatchLogService().openCounter();
  }

  /// 옵션이 켜져 있고 오늘 파일에 현장 정보가 없으면, 카운터 시작 시 1회 자동 수집.
  /// (메모 첫 기록 자동추가와 동일 동작을 카운터 시작에도 적용 — next.txt 4)
  Future<void> _maybeAutoAddLocation() async {
    final settings = ref.read(settingsProvider).valueOrNull;
    if (settings == null ||
        !settings.autoLocationOnFirstEntry ||
        settings.savePath.isEmpty) {
      return;
    }
    final path = todayMemoFilePath(settings.savePath);
    try {
      final dayFile = await ref.read(dayFileProvider(path).future);
      if ((dayFile?.blocks ?? const []).any((b) => b is LocationStatus)) return;
      if (!await Permission.locationWhenInUse.status.isGranted) return;
      final loc = await ref
          .read(locationProvider.notifier)
          .buildEnrichedLocation(isMove: false);
      await ref.read(dayFileProvider(path).notifier).addLocationBlock(loc);
    } catch (_) {/* 실패는 조용히 무시(카운터 시작은 계속 진행) */}
  }

  @override
  Widget build(BuildContext context) {
    final base = Colors.orange.shade700;
    final p = _fabPlace(context, _right, _bottom, 2);
    return Positioned(
      right: p.right,
      bottom: p.bottom,
      child: GestureDetector(
      onTap: _onTap,
      onPanUpdate: p.compact ? null : (details) {
        setState(() {
          _right -= details.delta.dx;
          _bottom -= details.delta.dy;
        });
      },
      onPanEnd: p.compact ? null : (_) {
        ref
            .read(settingsProvider.notifier)
            .updateCounterFabPosition(_right, _bottom);
      },
      child: Container(
        width: 60,
        height: 60,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Color.alphaBlend(const Color(0x70FFFFFF), base),
              Color.alphaBlend(const Color(0x55000000), base),
            ],
          ),
          boxShadow: const [
            BoxShadow(blurRadius: 2, offset: Offset(0, 4), color: Color(0x99000000)),
            BoxShadow(blurRadius: 12, offset: Offset(0, 8), color: Color(0x44000000)),
          ],
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.exposure_plus_1,
              color: Colors.white,
              size: 22,
            ),
            Text(
              '카운터',
              // 고정 크기 둥근 버튼: 큰 글자 설정에서도 넘치지 않게 제한
              textScaler: MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.2),
              style: const TextStyle(
                color: Colors.white,
                fontSize: 9,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
      ),
    );
  }
}
