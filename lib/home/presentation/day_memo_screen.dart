part of 'home_screen.dart';

// ── 파일 목록에서 특정 날짜 파일을 홈 화면처럼 편집하는 화면 ─────

class DayMemoScreen extends ConsumerStatefulWidget {
  final String? filePath;   // 진입점(앱 홈)이면 null → 내부에서 오늘 경로 계산
  final String? displayName;

  const DayMemoScreen({
    super.key,
    this.filePath,
    this.displayName,
  });

  @override
  ConsumerState<DayMemoScreen> createState() => _DayMemoScreenState();
}

class _DayMemoScreenState extends ConsumerState<DayMemoScreen>
    with WidgetsBindingObserver {
  // ── 통합 화면: 오늘 / 특정 날짜 공용 ──────────────────────
  /// 좌우 스와이프로 이동한 날짜 파일 경로(라우트 이동 없이 화면 안에서 전환).
  /// null이면 widget.filePath(또는 오늘)를 사용.
  String? _navPath;

  /// 앱 진입점(라우터 '/')인지 — 홈 전용 1회성 기능은 여기서만 실행.
  bool get _isEntryPoint => widget.filePath == null;

  /// 대상 날짜가 오늘인지(UI 분기용) — 현재 표시 경로의 날짜로 판정.
  bool get _isToday {
    final d = FileNameParser.parseDate(
        _filePath.replaceAll('\\', '/').split('/').last);
    if (d == null) return false;
    final n = DateTime.now();
    return d.year == n.year && d.month == n.month && d.day == n.day;
  }

  /// 현재 표시 중인 파일 경로
  /// (스와이프 이동값 > 생성자 지정값 > 진입점이면 오늘 경로)
  String get _filePath {
    if (_navPath != null) return _navPath!;
    final explicit = widget.filePath;
    if (explicit != null) return explicit;
    final sp = ref.read(settingsProvider).valueOrNull?.savePath ?? '';
    return FileNameParser.memoFilePath(sp, DateTime.now());
  }

  String get _displayName {
    if (_navPath != null) {
      final d = FileNameParser.parseDate(
          _navPath!.replaceAll('\\', '/').split('/').last);
      if (d != null) return DateFormatter.toDateString(d);
    }
    return widget.displayName ?? DateFormatter.toDateString(DateTime.now());
  }

  @override
  void initState() {
    super.initState();
    if (_isEntryPoint) {
      // 홈 전용: 음성 접근성 결과 수신 + 앱 시작 시 폴더설정·업데이트 안내
      WidgetsBinding.instance.addObserver(this);
      setVoiceResultHandler(_handleVoiceResult);
      // 저장 폴더가 설정되는 순간(빈→설정) 대기 중인 흔들기 사진을 즉시 처리.
      ref.listenManual(
        settingsProvider.select((s) => s.valueOrNull?.savePath ?? ''),
        (prev, next) {
          if ((prev == null || prev.isEmpty) && next.isNotEmpty) {
            _checkPendingShakePhotos();
          }
        },
      );
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _checkPendingVoiceResult();
        _checkPendingShakePhotos();
        _autoSetupSaveFolderIfNeeded();
        _maybePromptUpdate();
        _maybeAutoStartCounter();
        _rescheduleTideAlarms();
      });
    }
  }

  @override
  void dispose() {
    if (_isEntryPoint) WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_isEntryPoint && state == AppLifecycleState.resumed) {
      _checkPendingVoiceResult();
      _checkPendingShakePhotos();
    }
  }

  // ── 홈 전용 로직(isToday일 때만 호출) ─────────────────────

  /// 설정이 켜져 있으면 앱 실행(홈 진입) 시 조과 카운터 세션을 자동 시작한다.
  /// 어종·저장경로가 있어야 하고, 이미 실행 중이면 그대로 둔다.
  /// (앱이 포그라운드라 이 시점엔 포그라운드 서비스 시작이 허용된다.)
  Future<void> _maybeAutoStartCounter() async {
    final settings = await ref.read(settingsProvider.future);
    if (!settings.autoStartCounterOnLaunch) return;
    final species = settings.catchQuickSpecies
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    if (species.isEmpty || settings.savePath.isEmpty) return;
    if (await CatchLogService().isCatchSession()) return; // 이미 실행 중이면 유지
    await CatchLogService().syncConfig(species, settings.savePath);
    await CatchLogService().startCatchSession(species);
    // 워치 그래프 배경용 오늘 조위도 함께 push(best-effort).
    unawaited(ref.read(locationProvider.notifier).pushTodayTideToWatch());
  }

  /// 물때 알림이 켜져 있으면 앞으로 30일치를 다시 예약한다(꺼져 있으면 해제만).
  Future<void> _rescheduleTideAlarms() async {
    final loc = ref.read(locationProvider.notifier).cached;
    await TideAlarmService.reschedule(lat: loc?.latitude, lng: loc?.longitude);
  }

  Future<void> _maybePromptUpdate() async {
    if (!await AppUpdateService.isUpdateAvailable()) return;
    if (!mounted) return;
    final ok = await ConfirmDialog.show(
      context,
      title: '업데이트 안내',
      content: '새로운 버전이 있습니다. 지금 업데이트할까요?',
    );
    if (!mounted) return;
    if (ok == true) {
      await AppUpdateService.performImmediateUpdate();
    } else {
      showAppToast(context, '플레이스토어에서 업데이트를 받을 수 있습니다',
          duration: const Duration(seconds: 3));
    }
  }

  Future<void> _autoSetupSaveFolderIfNeeded() async {
    // 콜드 스타트 시 설정이 아직 로드 전이면 valueOrNull이 null이라 안내를 놓친다.
    // future로 로드를 기다린 뒤 확인한다.
    late final bool needsSetup;
    try {
      needsSetup = (await ref.read(settingsProvider.future)).needsFolderSetup;
    } catch (_) {
      return;
    }
    if (!needsSetup || !mounted) return;
    // 왜 필요한지 안내한 뒤 폴더 선택을 연다(무음으로 시스템 폴더 피커만 뜨면 혼란).
    final ok = await ConfirmDialog.show(
      context,
      title: '저장 폴더 설정 필요',
      content: '메모와 사진을 저장할 폴더를 먼저 지정해야 합니다.\n'
          '지정하지 않으면 메모·사진이 저장되지 않습니다.',
      confirmLabel: '폴더 선택',
      cancelLabel: '나중에',
      barrierDismissible: false,
    );
    if (ok == true && mounted) {
      await ref.read(settingsProvider.notifier).pickSaveFolder();
    }
  }

  void _handleVoiceResult(String text) {
    if (!mounted) return;
    final autoSave = ref.read(settingsProvider).valueOrNull?.autoSaveVoice ?? false;
    if (autoSave) {
      _saveVoiceDirectly(text);
    } else {
      MemoInputSheet.show(context,
          initialText: text,
          onAddSave: (entry) =>
              ref.read(dayFileProvider(_filePath).notifier).addEntry(entry));
    }
  }

  Future<void> _checkPendingVoiceResult() async {
    final text = await getPendingVoiceResult();
    if (text != null && mounted) {
      await clearPendingVoiceResult();
      if (!mounted) return;
      _handleVoiceResult(text);
    }
  }

  /// 잠금화면 흔들기 카메라(별도 엔진)가 대기열에 넣은 촬영을 처리한다.
  /// 갤러리 저장 + 해당 날짜 메모 등록은 채널이 모두 있는 메인 앱에서 수행.
  Future<void> _checkPendingShakePhotos() async {
    final prefs = await SharedPreferences.getInstance();
    // 흔들기 카메라는 별도 엔진(CameraLockActivity)에서 큐를 디스크에 쓴다.
    // 메인 앱의 prefs 인메모리 캐시는 시작 시점 값(빈 큐)이라, reload로 디스크를
    // 다시 읽지 않으면 별도 엔진이 방금 쓴 촬영을 못 본다.
    await prefs.reload();
    final list = prefs.getStringList('pending_shake_photos') ?? [];
    if (list.isEmpty) return;
    final settings = ref.read(settingsProvider).valueOrNull;
    final savePath = settings?.savePath ?? '';
    if (settings == null || savePath.isEmpty) {
      // 저장 폴더 미설정: 큐를 지우지 않고, 폴더 설정 후 다시 처리되게 남겨둔다.
      if (mounted) {
        showAppToast(context, '저장 폴더를 설정하면 흔들기 사진이 메모에 등록됩니다');
      }
      return;
    }
    await prefs.remove('pending_shake_photos');
    final relPath = _shakePhotoRelPath(settings.photoSavePath);
    final repo = ref.read(memoRepositoryProvider);
    final backup = ref.read(backupProvider.notifier);
    int added = 0;
    for (final s in list) {
      try {
        final j = jsonDecode(s) as Map<String, dynamic>;
        final srcPath = j['path'] as String;
        final isVideo = j['isVideo'] as bool? ?? false;
        final ts = DateTime.tryParse(j['ts'] as String? ?? '') ?? DateTime.now();
        final lat = (j['lat'] as num?)?.toDouble();
        final lng = (j['lng'] as num?)?.toDouble();
        final stored = await saveToGallery(srcPath,
                relativePath: relPath,
                timestampMillis: ts.millisecondsSinceEpoch) ??
            srcPath;
        final day = DateTime(ts.year, ts.month, ts.day);
        await repo.appendEntry(
          day,
          MemoEntry(
            timestamp: ts,
            latitude: lat,
            longitude: lng,
            photoPath: isVideo ? null : stored,
            videoPath: isVideo ? stored : null,
          ),
          savePath,
        );
        unawaited(backup.syncMdFile(day, savePath));
        unawaited(backup.syncMediaFile(stored));
        try { await File(srcPath).delete(); } catch (_) {}
        added++;
      } catch (_) {/* 개별 실패는 건너뜀 */}
    }
    if (added > 0 && mounted) {
      ref.invalidate(dayFileProvider(_filePath));
      ref.invalidate(fileListProvider);
      showAppToast(context, '흔들기 사진 $added장을 메모에 추가했습니다');
    }
  }

  /// photoSavePath에서 MediaStore 상대 경로 추출(memo_input_sheet와 동일 규칙).
  String _shakePhotoRelPath(String photoSavePath) {
    final lower = photoSavePath.toLowerCase();
    for (final marker in ['dcim/', 'pictures/', 'downloads/']) {
      final idx = lower.indexOf(marker);
      if (idx >= 0) return photoSavePath.substring(idx);
    }
    return 'DCIM/nakkda';
  }

  Future<void> _saveVoiceDirectly(String text) async {
    double? lat = ref.read(locationProvider).valueOrNull?.latitude;
    double? lng = ref.read(locationProvider).valueOrNull?.longitude;
    if (lat == null) {
      final cached = ref.read(locationProvider.notifier).cached;
      lat = cached?.latitude;
      lng = cached?.longitude;
    }
    if (lat == null) {
      try {
        final pos = await Geolocator.getLastKnownPosition();
        if (pos != null) { lat = pos.latitude; lng = pos.longitude; }
      } catch (_) {}
    }
    await ref.read(dayFileProvider(_filePath).notifier).addEntry(MemoEntry(
          timestamp: DateTime.now(),
          latitude: lat,
          longitude: lng,
          text: text,
          fishSpecies: detectFishSpecies(
              text, ref.read(settingsProvider).valueOrNull?.fishSpecies),
          fishLength: detectFishLength(text),
        ));
    if (mounted) {
      final preview = text.length > 30 ? '${text.substring(0, 30)}…' : text;
      showAppToast(context, '저장됨: $preview', duration: const Duration(seconds: 2));
    }
  }

  // ── 공통 헬퍼 ────────────────────────────────────────────
  Future<bool> _requirePermission(Permission perm, String label) async {
    if (await perm.status.isGranted) return true;
    // 위치 권한은 요청 전 명시적 공개+동의(정책 요건).
    if (perm == Permission.locationWhenInUse || perm == Permission.locationAlways) {
      if (!mounted || !await ensureLocationDisclosure(context)) return false;
    }
    final result = await perm.request();
    if (result.isGranted) return true;
    if (result.isPermanentlyDenied && mounted) {
      final goSettings = await ConfirmDialog.show(
        context,
        title: '$label 권한 필요',
        content: '$label 권한이 거부되었습니다.\n설정에서 권한을 허용한 후 다시 시도해주세요.',
        confirmLabel: '설정 열기',
      );
      if (goSettings == true) openAppSettings();
    }
    return false;
  }

  Future<bool> _requireFolderSetup() async {
    if (ref.read(settingsProvider).valueOrNull?.needsFolderSetup != true) return true;
    final confirmed = await ConfirmDialog.show(
      context,
      title: '저장 폴더 설정 필요',
      content: '이 기능을 사용하려면 메모 저장 폴더를 먼저 설정해야 합니다.',
      confirmLabel: '폴더 설정',
    );
    if (confirmed != true) return false;
    await ref.read(settingsProvider.notifier).pickSaveFolder();
    return ref.read(settingsProvider).valueOrNull?.needsFolderSetup == false;
  }

  Future<void> _onFileListTap() async {
    if (!await _requireFolderSetup()) return;
    if (mounted) context.push(AppRoutes.fileList);
  }

  Future<void> _onMapTap() async {
    if (!await _requireFolderSetup()) return;
    if (!await _requirePermission(Permission.locationWhenInUse, '위치')) return;
    if (mounted) context.push(AppRoutes.map, extra: _isToday ? null : _filePath);
  }

  Future<Set<DateTime>> _loadMarkedDates(String savePath) async {
    if (savePath.isEmpty) return {};
    final dates = <DateTime>{};
    if (SafService.isSafUri(savePath)) {
      final names = await SafService().listMdFiles(savePath);
      for (final name in names) {
        final d = FileNameParser.parseDate(name);
        if (d != null) dates.add(d);
      }
    } else {
      final dir = Directory(savePath);
      if (!await dir.exists()) return {};
      await for (final entity in dir.list()) {
        if (entity is File) {
          final d = FileNameParser.parseDate(entity.uri.pathSegments.last);
          if (d != null) dates.add(d);
        }
      }
    }
    return dates;
  }

  /// 날짜 선택 후 사진 일괄 추가(오늘 화면 전용 진입점).
  Future<void> _importPickDayPhotos() async {
    if (!await _requireFolderSetup()) return;
    if (!await _requirePermission(Permission.photos, '사진')) return;
    final settings = ref.read(settingsProvider).valueOrNull;
    if (settings == null) return;
    final markedDates = await _loadMarkedDates(settings.savePath);
    if (!mounted) return;
    final now = DateTime.now();
    final screenName = _filePath.replaceAll('\\', '/').split('/').last;
    final screenDate = FileNameParser.parseDate(screenName) ?? now;
    final date = await showDialog<DateTime>(
      context: context,
      builder: (_) => MemoDatePickerDialog(
        initialDate: screenDate.isAfter(now) ? now : screenDate,
        firstDate: DateTime(2020),
        lastDate: now,
        markedDates: markedDates,
        title: '사진 일괄 추가하기',
      ),
    );
    if (date == null || !mounted) return;

    // 저장 위치 선택: 선택한 날짜(D)가 현재 화면 날짜와 다르면
    // "D 날짜 메모 vs 현재 메모" 중 선택 (같으면 바로 추가)
    final sameDay = date.year == screenDate.year &&
        date.month == screenDate.month &&
        date.day == screenDate.day;
    DateTime targetDate = date;
    if (!sameDay) {
      final choice = await _showPhotoDateDialog(context, date, _displayName);
      if (!mounted || choice == _PhotoDateChoice.cancel) return;
      targetDate = choice == _PhotoDateChoice.photoDate ? date : screenDate;
    }

    final added =
        await _runPhotoImport(context, ref, date, targetDate: targetDate);
    if (added <= 0 || !mounted) return;

    // 저장 대상이 현재 화면과 다른 날짜면 그 메모로 이동
    final toCurrent = targetDate.year == screenDate.year &&
        targetDate.month == screenDate.month &&
        targetDate.day == screenDate.day;
    if (toCurrent) {
      ref.invalidate(dayFileProvider(_filePath));
    } else {
      final savePath = ref.read(settingsProvider).valueOrNull?.savePath ?? '';
      final y = targetDate.year;
      final m = targetDate.month.toString().padLeft(2, '0');
      final d = targetDate.day.toString().padLeft(2, '0');
      final filePath = FileNameParser.memoFilePath(savePath, targetDate);
      ref.invalidate(dayFileProvider(filePath));
      context.push(
          '${AppRoutes.fileList}/${Uri.encodeComponent(filePath)}?name=${Uri.encodeComponent('$y-$m-$d')}');
    }
  }

  @override
  Widget build(BuildContext context) {
    final path = _filePath;
    final asyncFile = ref.watch(dayFileProvider(path));
    final settingsAsync = ref.watch(settingsProvider);
    final showLocationButton =
        settingsAsync.valueOrNull?.showLocationButton ?? true;
    final notifier = ref.read(dayFileProvider(path).notifier);
    ref.watch(fileListProvider); // 날짜 스와이프 이동용 목록 미리 로드
    // 폴더 미설정(경로 비어있음) 또는 SAF 권한 유실(경로는 있으나 쓰기 불가) 모두 감지.
    final folderMissing = settingsAsync.valueOrNull?.needsFolderSetup ?? false;
    final savePathValid =
        ref.watch(savePathPermissionValidProvider).valueOrNull ?? true;
    final permissionLost = !folderMissing && !savePathValid;
    final needsSetup = _isToday && (folderMissing || permissionLost);

    final content = asyncFile.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (e, _) => EmptyStateView(
        icon: Icons.error_outline,
        message: '불러오기 실패',
        subMessage: e.toString(),
      ),
      data: (dayFile) {
        final body = GestureDetector(
          // 카드가 없는 빈 영역 가로 스와이프 → 이전/이후 날짜 메모 이동
          // (카드 위 가로 스와이프는 자식 _SwipeItem이 우선 처리: 편집/삭제)
          behavior: HitTestBehavior.translucent,
          onHorizontalDragEnd: (details) {
            final v = details.primaryVelocity;
            if (v == null) return;
            if (v < -250) {
              _navigateDay(1); // 왼쪽 스와이프 → 이후(미래) 날짜
            } else if (v > 250) {
              _navigateDay(-1); // 오른쪽 스와이프 → 이전(과거) 날짜
            }
          },
          child: _Body(
            dayFile: dayFile,
            onEditMemoSave: (idx, entry) => notifier.editBlock(idx, entry),
            onEditLocationSave: (idx, loc) => notifier.editBlock(idx, loc),
            onRemoveBlock: (idx) => notifier.removeBlock(idx),
            onRefresh: () async {
              ref.invalidate(dayFileProvider(path));
              ref.invalidate(fileListProvider);
              await ref.read(dayFileProvider(path).future);
            },
            onBlankLongPress: () => _onBlankLongPress(dayFile),
          ),
        );
        // 낚시-복잡 모드: 상단에 출조 정보(태클·조과) 카드 노출
        if (!(settingsAsync.valueOrNull?.showComplexInput ?? false)) {
          return body;
        }
        final outingDate = FileNameParser.parseDate(
            path.replaceAll('\\', '/').split('/').last);
        return Column(
          children: [
            OutingSummaryCard(
              outing: dayFile?.outing,
              onTap: () {
                final t = _outingTideInfo(dayFile);
                OutingEditSheet.show(
                  context,
                  initial: dayFile?.outing,
                  date: outingDate,
                  tides: t.tides,
                  tideName: t.name,
                  onSave: (o) => notifier.updateOuting(o),
                );
              },
            ),
            Expanded(child: body),
          ],
        );
      },
    );

    return Scaffold(
      appBar: AppBar(
        title: GestureDetector(
          onTap: _onFileListTap,
          child: Text(
            _displayName,
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
          ),
        ),
        actions: [
          if (settingsAsync.valueOrNull?.shareEnabled ?? false)
            IconButton(
              icon: const Icon(Icons.share),
              tooltip: '공유',
              onPressed: () => _shareDayMemo(
                context,
                blocks: asyncFile.valueOrNull?.blocks ?? const [],
                displayName: _displayName,
                savePath: settingsAsync.valueOrNull?.savePath ?? '',
              ),
            ),
          IconButton(
            icon: const Icon(Icons.add_photo_alternate_outlined),
            tooltip: '사진 일괄 추가',
            onPressed: _importPickDayPhotos,
          ),
          if (!_isToday)
            TextButton(
              // 진입점(홈)에서 스와이프로 과거를 보는 중이면 화면 안에서 오늘로 복귀,
              // 목록에서 진입한 화면이면 홈으로 이동
              onPressed: () {
                if (_isEntryPoint) {
                  setState(() => _navPath = null);
                } else {
                  context.go(AppRoutes.home);
                }
              },
              child: const Text('오늘'),
            ),
        ],
      ),
      body: Column(
        children: [
          if (needsSetup)
            MaterialBanner(
              content: Text(permissionLost
                  ? '저장 폴더 권한이 없습니다. 폴더를 다시 선택해 주세요 '
                      '(권한이 없으면 카운트·메모가 저장되지 않습니다)'
                  : '저장 폴더가 설정되지 않았습니다. 폴더를 선택해 주세요 '
                      '(설정하지 않으면 카운트·메모가 저장되지 않습니다)'),
              actions: [
                TextButton(
                  onPressed: () async {
                    await ref.read(settingsProvider.notifier).pickSaveFolder();
                  },
                  child: Text(permissionLost ? '폴더 다시 선택' : '폴더 선택'),
                ),
              ],
            ),
          Expanded(
            // 떠 있는 버튼이 영역 높이에 맞춰 놓이도록(가로 화면에서 위로 넘치지 않게) 높이를 알려 준다.
            child: LayoutBuilder(
              builder: (context, box) => _FabArea(
                height: box.maxHeight,
                child: Stack(
                  children: [
                    content,
                    if (showLocationButton) _LocationFab(onTap: _onLocationTap),
                    if (settingsAsync.valueOrNull?.showTrackingButton ?? true)
                      const _TrackingFab(),
                    // 카운터는 경로 기록 버튼 표시 여부와 상관없이 항상(따로 끌어서 옮김).
                    const _CatchLogButton(),
                  ],
                ),
              ),
            ),
          ),
          // 지난 날짜(돌아보기)에만 배너. 오늘(낚시 중) 화면엔 두지 않는다.
          // 목록 끝이 아니라 여기(본문 아래)에 두는 이유: 목록 끝은 떠 있는
          // 버튼(현장 정보·경로 기록·카운터)에 가려질 수 있어 광고 정책 위반 소지.
          if (!_isToday) const AdBannerSlot(AdPlacement.memoPast, inline: true, gap: 0),
        ],
      ),
      bottomNavigationBar: _ActionBar(
        onVoiceTap: () {
          unawaited(_maybeAutoAddLocation());
          _openMemoSheet();
        },
        onPhotoTap: _onPhotoTap,
        onMapTap: _onMapTap,
        onSettingsTap: () => context.push(AppRoutes.settings),
      ),
    );
  }

  /// 빈 영역 가로 스와이프로 이전/이후 날짜의 기존 메모 파일로 이동.
  /// direction: +1 = 이후(미래), -1 = 이전(과거). 빈 날짜는 건너뛰고 다음 파일로.
  /// 메모 화면 아래 빈 곳 길게 누르기: 조과 요약 추가 / 파일 삭제.
  Future<void> _onBlankLongPress(DayFile? day) async {
    final catches = _catchesBySpecies(day);
    final catchCount = catches.values.fold<int>(0, (a, l) => a + l.length);
    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (sheetCtx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.bar_chart),
              title: const Text('조과 요약 추가'),
              subtitle: Text(catches.isEmpty
                  ? '이날 카운터 기록이 없습니다'
                  : '낚시 종료 때처럼 어종별 수·조위 그래프를 메모로 추가합니다'),
              enabled: catches.isNotEmpty,
              onTap: () => Navigator.of(sheetCtx).pop('summary'),
            ),
            ListTile(
              leading: const Icon(Icons.restart_alt),
              title: const Text('카운터 기록 초기화'),
              subtitle: Text(catchCount == 0
                  ? '이날 카운터 기록이 없습니다'
                  : '카운트 $catchCount개와 조과 요약을 지웁니다(직접 쓴 메모는 남음)'),
              enabled: catchCount > 0,
              onTap: () => Navigator.of(sheetCtx).pop('reset'),
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline, color: Colors.red),
              title: const Text('파일 삭제', style: TextStyle(color: Colors.red)),
              enabled: day != null,
              onTap: () => Navigator.of(sheetCtx).pop('delete'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || day == null) return;
    if (action == 'summary') await _addCounterSummary(day, catches);
    if (action == 'reset') await _resetCounterRecords(catches);
    if (action == 'delete') await _deleteCurrentFile(day);
  }

  /// 카운터 조과(🎣) 어종별 기록 시각 — 낚시 종료 '조과 요약'과 같은 집계 기준.
  Map<String, List<DateTime>> _catchesBySpecies(DayFile? day) {
    final m = <String, List<DateTime>>{};
    for (final e in day?.entries ?? const <MemoEntry>[]) {
      final sp = e.fishSpecies?.trim();
      if (e.quickCatch && sp != null && sp.isNotEmpty) {
        m.putIfAbsent(sp, () => []).add(e.timestamp);
      }
    }
    return m;
  }

  /// 낚시 종료 때 들어가는 '🏁 조과 요약'(네이티브 CatchSummary)을 지금 넣는다.
  /// 미리보기로 확인한 뒤 추가하며, 이미 있는 요약은 새것으로 바뀐다(하루 1개 유지).
  Future<void> _addCounterSummary(
      DayFile day, Map<String, List<DateTime>> catches) async {
    final tides = day.locationBlocks
        .map((l) => l.tides)
        .firstWhere((t) => t.isNotEmpty, orElse: () => const []);
    final colors = await WatchSettingsService.counterColors();
    final all = [for (final l in catches.values) ...l]..sort();
    final species = catches.keys.toList()
      ..sort((a, b) => catches[b]!.length.compareTo(catches[a]!.length));
    final hasSummary = day.entries.any((e) => (e.text ?? '').contains('🏁 조과 요약'));
    if (!mounted) return;

    final ok = await showDialog<bool>(
      context: context,
      builder: (dctx) => AlertDialog(
        title: const Text('조과 요약 추가'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CatchTideChart(
                  tides: tides, catchesBySpecies: catches, counterColors: colors),
              const SizedBox(height: 8),
              Text(
                '${DateFormatter.toTimeString(all.first)}~${DateFormatter.toTimeString(all.last)}\n'
                '${species.map((s) => '$s ${catches[s]!.length}').join(' · ')} '
                '(총 ${all.length}마리)',
                style: const TextStyle(fontSize: 13),
              ),
              if (hasSummary) ...[
                const SizedBox(height: 8),
                Text('이미 있는 조과 요약은 새것으로 바뀝니다.',
                    style: TextStyle(
                        fontSize: 12,
                        color: Theme.of(dctx)
                            .colorScheme
                            .onSurface
                            .withValues(alpha: 0.6))),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dctx, false),
              child: const Text('취소')),
          FilledButton(
              onPressed: () => Navigator.pop(dctx, true),
              child: const Text('메모로 추가')),
        ],
      ),
    );
    if (ok != true || !mounted) return;

    final path = _filePath;
    final name = path.replaceAll('\\', '/').split('/').last.replaceAll('.md', '');
    final added = await CatchLogService().writeCatchSummary(name);
    ref.invalidate(dayFileProvider(path));
    ref.invalidate(fileListProvider);
    final savePath = ref.read(settingsProvider).valueOrNull?.savePath ?? '';
    final date = FileNameParser.parseDate('$name.md');
    if (added && date != null && savePath.isNotEmpty) {
      unawaited(ref.read(backupProvider.notifier).syncMdFile(date, savePath));
    }
    if (mounted) {
      showAppToast(context, added ? '조과 요약을 추가했습니다' : '조과 요약을 만들지 못했습니다');
    }
  }

  /// 그날 카운터 기록(🎣)과 조과 요약을 지운다. 직접 쓴 메모·사진·현장 정보·경로는 남는다.
  Future<void> _resetCounterRecords(Map<String, List<DateTime>> catches) async {
    final total = catches.values.fold<int>(0, (a, l) => a + l.length);
    final species = catches.keys.toList()
      ..sort((a, b) => catches[b]!.length.compareTo(catches[a]!.length));
    final ok = await ConfirmDialog.show(
      context,
      title: '카운터 기록 초기화',
      content: '$_displayName의 카운트 $total개'
          '(${species.map((s) => '$s ${catches[s]!.length}').join(' · ')})와 '
          '조과 요약을 지울까요? 복구할 수 없습니다.\n직접 쓴 메모·사진·현장 정보·이동 경로는 남습니다.',
      confirmLabel: '초기화',
      isDestructive: true,
    );
    if (!ok || !mounted) return;
    final path = _filePath;
    final name =
        path.replaceAll('\\', '/').split('/').last.replaceAll('.md', '');
    await CatchLogService().clearCatches(name);
    ref.invalidate(dayFileProvider(path));
    ref.invalidate(fileListProvider);
    final savePath = ref.read(settingsProvider).valueOrNull?.savePath ?? '';
    final date = FileNameParser.parseDate('$name.md');
    if (date != null && savePath.isNotEmpty) {
      unawaited(ref.read(backupProvider.notifier).syncMdFile(date, savePath));
    }
    if (mounted) showAppToast(context, '카운터 기록을 초기화했습니다');
  }

  /// 지금 보고 있는 날짜 파일 삭제(드라이브 백업본은 다음 백업 때 휴지통으로).
  Future<void> _deleteCurrentFile(DayFile day) async {
    final digest = DayFileDigest.of(day);
    // '지도에서 보기'로 지도를 보고 돌아오면 확인 창을 다시 띄운다.
    String? action;
    do {
      if (!mounted) return;
      action = await showDialog<String>(
        context: context,
        builder: (dctx) => AlertDialog(
          title: const Text('파일 삭제'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('$_displayName 기록 파일을 삭제할까요? 메모·카운트·이동 경로가 모두 '
                    '지워지고 복구할 수 없습니다.\n구글 드라이브 백업본은 다음 백업 때 '
                    '드라이브 휴지통으로 옮깁니다.'),
                const SizedBox(height: 12),
                DayFileDigestView(digest),
              ],
            ),
          ),
          actions: [
            DigestActionRow(
              onMap: digest.hasLocation ? () => Navigator.pop(dctx, 'map') : null,
              onCancel: () => Navigator.pop(dctx),
              confirmLabel: '삭제',
              onConfirm: () => Navigator.pop(dctx, 'delete'),
            ),
          ],
        ),
      );
      if (action == 'map' && mounted) await openDayOnMap(context, day);
    } while (action == 'map' && mounted);
    if (action != 'delete' || !mounted) return;
    final path = _filePath;
    try {
      await ref.read(fileListProvider.notifier).delete(path);
    } catch (_) {
      if (mounted) showAppToast(context, '삭제하지 못했습니다');
      return;
    }
    ref.invalidate(dayFileProvider(path));
    if (!mounted) return;
    showAppToast(context, '$_displayName 파일을 삭제했습니다');
    // 남은 날짜 파일 중 지운 날과 가장 가까운 날로 이동(같은 거리면 이전 날짜).
    final deleted = FileNameParser.parseDate(path.replaceAll('\\', '/').split('/').last);
    FileSummary? target;
    if (deleted != null) {
      final files = await ref.read(fileListProvider.future);
      final dateOnly = RegExp(r'^\d{4}-\d{2}-\d{2}$');
      var best = 1 << 30;
      for (final f in files) {
        if (!dateOnly.hasMatch(f.displayName)) continue; // 이름 바꾼 복사본 제외
        final diff = f.date.difference(deleted).inDays.abs();
        if (diff < best || (diff == best && f.date.isBefore(deleted))) {
          best = diff;
          target = f;
        }
      }
    }
    if (!mounted) return;
    if (target != null) {
      setState(() => _navPath = target!.filePath);
    } else if (!_isEntryPoint && context.canPop()) {
      context.pop();
    } else if (_navPath != null) {
      setState(() => _navPath = null); // 남은 파일이 없으면 오늘로
    }
  }

  void _navigateDay(int direction) {
    final files = ref.read(fileListProvider).valueOrNull;
    if (files == null || files.isEmpty) return;
    final currentName = _filePath.replaceAll('\\', '/').split('/').last;
    final currentDate = FileNameParser.parseDate(currentName);
    if (currentDate == null) return;
    final sorted = [...files]..sort((a, b) => a.date.compareTo(b.date));
    FileSummary? target;
    if (direction > 0) {
      for (final f in sorted) {
        if (f.date.isAfter(currentDate)) {
          target = f;
          break;
        }
      }
    } else {
      for (final f in sorted.reversed) {
        if (f.date.isBefore(currentDate)) {
          target = f;
          break;
        }
      }
    }
    if (target == null) {
      showAppToast(context, direction > 0 ? '다음 메모가 없습니다' : '이전 메모가 없습니다');
      return;
    }
    // 라우트 이동 없이 화면 안에서 표시 날짜만 전환(뒤로가기 스택 영향 없음)
    setState(() => _navPath = target!.filePath);
  }

  /// 옵션이 켜져 있고 이 파일(오늘 날짜)에 현장 정보가 없으면 첫 기록 시 1회 자동 수집.
  /// 과거 날짜 파일엔 현재 위치를 넣지 않으므로 오늘 파일일 때만 동작한다.
  bool _autoLocTriggered = false;
  Future<void> _maybeAutoAddLocation() async {
    if (_autoLocTriggered) return;
    final settings = ref.read(settingsProvider).valueOrNull;
    if (settings == null || !settings.autoLocationOnFirstEntry) return;
    final filename = _filePath.replaceAll('\\', '/').split('/').last;
    final date = FileNameParser.parseDate(filename);
    final now = DateTime.now();
    if (date == null ||
        date.year != now.year ||
        date.month != now.month ||
        date.day != now.day) {
      return;
    }
    _autoLocTriggered = true; // 동시 탭 중복 방지용 in-flight 가드
    try {
      // 최신 상태로 확인: 삭제 직후 stale 데이터(삭제된 현황)로 인한 오판 방지
      final dayFile = await ref.read(dayFileProvider(_filePath).future);
      final blocks = dayFile?.blocks ?? const [];
      if (blocks.any((b) => b is LocationStatus)) return;
      if (!await Permission.locationWhenInUse.status.isGranted) {
        if (mounted) {
          showAppToast(context, '현장 정보 추가에 실패했습니다. 위치 권한을 추가해 주세요',
              duration: const Duration(seconds: 3));
        }
        return;
      }
      final loc = await ref
          .read(locationProvider.notifier)
          .buildEnrichedLocation(isMove: false);
      await ref
          .read(dayFileProvider(_filePath).notifier)
          .addLocationBlock(loc);
    } finally {
      // 성공·실패 무관하게 해제 → 메모 전체 삭제 후 재추가 시 다시 동작
      _autoLocTriggered = false;
    }
  }

  /// 이 화면의 날짜에 촬영된 사진을 일괄 추가한다(날짜 고정 → 선택 없이 바로).
  void _openMemoSheet({bool voiceMode = false}) {
    MemoInputSheet.show(
      context,
      voiceMode: voiceMode,
      onAddSave: (entry) =>
          ref.read(dayFileProvider(_filePath).notifier).addEntry(entry),
    );
  }

  Future<void> _onPhotoTap() async {
    unawaited(_maybeAutoAddLocation());
    final result = await MemoInputSheet.pickMedia(context, ref);
    if (result == null || !mounted) return;

    // 갤러리 멀티 선택: 편집 시트 없이 현재 메모에 일괄 추가
    if (result.multi != null) {
      await _addMultiToCurrent(result.multi!);
      return;
    }

    Future<void> Function(MemoEntry) addSave =
        (entry) => ref.read(dayFileProvider(_filePath).notifier).addEntry(entry);
    bool savedToPhotoDate = false;
    String? photoFilePath;

    if (result.timestamp != null) {
      final filename = _filePath.replaceAll('\\', '/').split('/').last;
      final screenDate = FileNameParser.parseDate(filename);
      final photoDate = result.timestamp!;
      if (screenDate != null &&
          (photoDate.year != screenDate.year ||
           photoDate.month != screenDate.month ||
           photoDate.day != screenDate.day)) {
        final sy = screenDate.year;
        final sm = screenDate.month.toString().padLeft(2, '0');
        final sd = screenDate.day.toString().padLeft(2, '0');
        final choice = await _showPhotoDateDialog(
          context, photoDate, '$sy-$sm-$sd');
        if (!mounted || choice == _PhotoDateChoice.cancel) return;
        if (choice == _PhotoDateChoice.photoDate) {
          final savePath = ref.read(settingsProvider).valueOrNull?.savePath ?? '';
          final repo = ref.read(memoRepositoryProvider);
          photoFilePath = FileNameParser.memoFilePath(savePath, photoDate);
          addSave = (entry) async {
            await repo.appendEntry(photoDate, entry, savePath);
            savedToPhotoDate = true;
          };
        }
      }
    }

    if (!mounted) return;
    await MemoInputSheet.show(
      context,
      initialPhotoPath: result.isVideo ? null : result.path,
      initialVideoPath: result.isVideo ? result.path : null,
      initialFishLength: result.length,
      initialLatitude: result.gps?.lat,
      initialLongitude: result.gps?.lng,
      initialTimestamp: result.timestamp,
      onAddSave: addSave,
    );

    if (savedToPhotoDate && photoFilePath != null && mounted) {
      final name = photoFilePath.split('/').last.replaceAll('.md', '');
      context.push(
        '${AppRoutes.fileList}/${Uri.encodeComponent(photoFilePath)}?name=${Uri.encodeComponent(name)}',
      );
    }
  }

  /// 갤러리에서 멀티 선택한 사진/동영상을 현재 보는 메모에 일괄 추가한다.
  /// 사진 시각·GPS는 각 파일 EXIF에서 읽고(없으면 현재시각), 편집 시트는 거치지 않는다.
  Future<void> _addMultiToCurrent(
      List<({String path, bool isVideo, ({double lat, double lng})? gps})>
          items) async {
    final savePath = ref.read(settingsProvider).valueOrNull?.savePath ?? '';
    if (savePath.isEmpty) return;
    final screenName = _filePath.replaceAll('\\', '/').split('/').last;
    final screenDate = FileNameParser.parseDate(screenName) ?? DateTime.now();
    final repo = ref.read(memoRepositoryProvider);

    final entries = <MemoEntry>[];
    for (final it in items) {
      DateTime ts = DateTime.now();
      // 제공된 gps(카메라 프리뷰) 우선, 없으면 파일 EXIF에서 읽는다.
      double? lat = it.gps?.lat;
      double? lng = it.gps?.lng;
      if (!it.isVideo) {
        ts = await readExifTimestamp(it.path) ?? ts;
        if (lat == null || lng == null) {
          final gps = await readExifGps(it.path);
          lat = gps?.lat;
          lng = gps?.lng;
        }
      } else {
        ts = await readVideoTimestamp(it.path) ?? ts;
        if (lat == null || lng == null) {
          final gps = await readVideoGps(it.path);
          lat = gps?.lat;
          lng = gps?.lng;
        }
      }
      entries.add(MemoEntry(
        timestamp: ts,
        latitude: lat,
        longitude: lng,
        photoPath: it.isVideo ? null : it.path,
        videoPath: it.isVideo ? it.path : null,
      ));
    }
    if (entries.isEmpty) return;

    await repo.appendEntries(screenDate, entries, savePath);
    ref.invalidate(dayFileProvider(_filePath));
    ref.invalidate(fileListProvider);
    final backup = ref.read(backupProvider.notifier);
    unawaited(backup.syncMdFile(screenDate, savePath));
    for (final e in entries) {
      if (e.photoPath != null) unawaited(backup.syncMediaFile(e.photoPath!));
      if (e.videoPath != null) unawaited(backup.syncMediaFile(e.videoPath!));
    }
    if (mounted) {
      showAppToast(context, '${entries.length}장을 추가했습니다');
    }
  }

  Future<void> _onLocationTap() async {
    showAppToast(context, '현장 정보 수집 중...', progress: true);

    final loc = await ref
        .read(locationProvider.notifier)
        .buildEnrichedLocation(isMove: true);

    hideAppToast();
    if (!mounted) return;

    final confirmed = await showModalBottomSheet<bool>(
      context: context,
      builder: (_) => _LocationPreviewSheet(location: loc),
    );
    if (confirmed == true && mounted) {
      await ref
          .read(dayFileProvider(_filePath).notifier)
          .addLocationBlock(loc);
    }
  }

}

// ── 사진 날짜 선택 다이얼로그 헬퍼 ────────────────────────────

enum _PhotoDateChoice { photoDate, current, cancel }

Future<_PhotoDateChoice> _showPhotoDateDialog(
  BuildContext context,
  DateTime photoDate,
  String currentLabel,
) async {
  final py = photoDate.year;
  final pm = photoDate.month.toString().padLeft(2, '0');
  final pd = photoDate.day.toString().padLeft(2, '0');
  final photoLabel = '$py-$pm-$pd';
  final result = await showDialog<_PhotoDateChoice>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('메모 날짜 선택'),
      content: Text('사진 촬영 날짜: $photoLabel\n어느 날짜의 메모에 추가하겠습니까?'),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(_PhotoDateChoice.cancel),
          child: const Text('취소'),
        ),
        OutlinedButton(
          onPressed: () => Navigator.of(ctx).pop(_PhotoDateChoice.current),
          child: Text(currentLabel),
        ),
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(_PhotoDateChoice.photoDate),
          child: Text(photoLabel),
        ),
      ],
    ),
  );
  return result ?? _PhotoDateChoice.cancel;
}

class _ImportProgressDialog extends StatelessWidget {
  final ValueNotifier<int> progress;
  final int total;
  const _ImportProgressDialog({required this.progress, required this.total});

  @override
  Widget build(BuildContext context) {
    return Dialog(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: ValueListenableBuilder<int>(
          valueListenable: progress,
          builder: (_, current, _) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('사진 추가 중...', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 16),
              LinearProgressIndicator(value: total > 0 ? current / total : 0),
              const SizedBox(height: 8),
              Text('$current / $total'),
            ],
          ),
        ),
      ),
    );
  }
}
