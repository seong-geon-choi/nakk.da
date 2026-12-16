part of 'settings_screen.dart';

// ── 어종 목록 관리 하위 화면 ──────────────────────────────────────

const _fishHdrStyle =
    TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.grey);

class _FishSpeciesSubScreen extends ConsumerStatefulWidget {
  const _FishSpeciesSubScreen();

  @override
  ConsumerState<_FishSpeciesSubScreen> createState() =>
      _FishSpeciesSubScreenState();
}

class _FishSpeciesSubScreenState extends ConsumerState<_FishSpeciesSubScreen> {
  final _addCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _addCtrl.addListener(() => setState(() {})); // 입력 시 실시간 필터링/중복 표시
  }

  @override
  void dispose() {
    _addCtrl.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    final name = _addCtrl.text.trim();
    if (name.isEmpty) return;
    final list = ref.read(settingsProvider).valueOrNull?.fishSpecies ?? const [];
    if (list.contains(name)) {
      showAppToast(context, '이미 있는 어종입니다: $name');
      return;
    }
    await ref.read(settingsProvider.notifier).addFishSpecies(name);
    _addCtrl.clear();
    if (mounted) {
      showAppToast(context, '추가됨: $name', duration: const Duration(seconds: 1));
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider).valueOrNull;
    final stored = settings?.fishSpecies ?? const <String>[];
    final hidden = settings?.hiddenFishSpecies ?? const <String>[];
    final all = [...stored]..sort(); // 가나다순 정렬
    final query = _addCtrl.text.trim();
    final exactExists = query.isNotEmpty && all.contains(query);
    final filtered =
        query.isEmpty ? all : all.where((s) => s.contains(query)).toList();

    return Scaffold(
      appBar: AppBar(title: Text('어종 목록 관리 (${all.length})')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: TextField(
                    controller: _addCtrl,
                    textInputAction: TextInputAction.done,
                    decoration: InputDecoration(
                      labelText: '어종 추가 / 검색',
                      hintText: '예: 돗돔',
                      isDense: true,
                      border: const OutlineInputBorder(),
                      errorText: exactExists ? '이미 있는 어종입니다' : null,
                    ),
                    onSubmitted: (_) => _add(),
                  ),
                ),
                const SizedBox(width: 8),
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: FilledButton(
                    onPressed: (query.isEmpty || exactExists) ? null : _add,
                    child: const Text('추가'),
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          // 컬럼 헤더 (순번 / 어종 / 표시여부 / 삭제)
          Container(
            color: Theme.of(context).colorScheme.surfaceContainerHighest,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: const Row(
              children: [
                SizedBox(
                    width: 36,
                    child: Text('순번',
                        textAlign: TextAlign.center, style: _fishHdrStyle)),
                SizedBox(width: 8),
                Expanded(child: Text('어종', style: _fishHdrStyle)),
                SizedBox(
                    width: 60,
                    child: Text('표시여부',
                        textAlign: TextAlign.center, style: _fishHdrStyle)),
                SizedBox(
                    width: 44,
                    child: Text('삭제',
                        textAlign: TextAlign.center, style: _fishHdrStyle)),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: filtered.isEmpty
                ? Center(
                    child: Text(
                      query.isEmpty
                          ? '어종이 없습니다. 위에서 추가하세요.'
                          : "'$query' 와 일치하는 어종이 없습니다.\n'추가'로 새로 등록하세요.",
                      textAlign: TextAlign.center,
                    ),
                  )
                : ListView.separated(
                    padding: EdgeInsets.only(
                        bottom: MediaQuery.of(context).padding.bottom),
                    itemCount: filtered.length,
                    separatorBuilder: (_, _) =>
                        const Divider(height: 1, indent: 16, endIndent: 16),
                    itemBuilder: (_, i) {
                      final s = filtered[i];
                      final visible = !hidden.contains(s);
                      return Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 2),
                        child: Row(
                          children: [
                            SizedBox(
                              width: 36,
                              child: Text(
                                '${i + 1}',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 13,
                                  color: Theme.of(context)
                                      .colorScheme
                                      .onSurface
                                      .withValues(alpha: 0.5),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                                child: Text(s,
                                    style: const TextStyle(fontSize: 15))),
                            SizedBox(
                              width: 60,
                              child: Center(
                                child: Checkbox(
                                  value: visible,
                                  visualDensity: VisualDensity.compact,
                                  onChanged: (v) => ref
                                      .read(settingsProvider.notifier)
                                      .setFishSpeciesVisible(s, v ?? true),
                                ),
                              ),
                            ),
                            SizedBox(
                              width: 44,
                              child: IconButton(
                                icon: const Icon(Icons.delete_outline,
                                    color: Colors.red, size: 20),
                                tooltip: '삭제',
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(),
                                onPressed: () => ref
                                    .read(settingsProvider.notifier)
                                    .removeFishSpecies(s),
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

// ── 기록 간격 하위 화면 ───────────────────────────────────────────

class _TrackingIntervalSubScreen extends ConsumerStatefulWidget {
  const _TrackingIntervalSubScreen();

  @override
  ConsumerState<_TrackingIntervalSubScreen> createState() =>
      _TrackingIntervalSubScreenState();
}

class _TrackingIntervalSubScreenState
    extends ConsumerState<_TrackingIntervalSubScreen> {
  double? _sliderValue;

  @override
  Widget build(BuildContext context) {
    final settingsAsync = ref.watch(settingsProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('기록 간격')),
      body: settingsAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('오류: $e')),
        data: (settings) {
          final current =
              _sliderValue ?? settings.trackingIntervalMeters.toDouble();
          return Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '최소 이동 거리(정지·조업): ${current.round()}m',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 16),
                Slider(
                  value: current,
                  min: 5,
                  max: 50,
                  divisions: 9,
                  label: '${current.round()}m',
                  onChanged: (v) => setState(() => _sliderValue = v),
                  onChangeEnd: (v) => ref
                      .read(settingsProvider.notifier)
                      .updateTrackingIntervalMeters(v.round()),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('5m',
                          style: Theme.of(context).textTheme.bodySmall),
                      Text('50m',
                          style: Theme.of(context).textTheme.bodySmall),
                    ],
                  ),
                ),
                const SizedBox(height: 24),
                Text(
                  '정지·조업 중일 때의 최소 이동 거리를 설정합니다.\n'
                  '거리가 짧을수록 더 상세한 경로가 기록됩니다.\n\n'
                  '이동 속도가 빠르면 간격이 자동으로 넓어집니다 — 저속 이동 50m · 순항 150m · 고속 500m.\n'
                  '방향이 크게 꺾이는 코너는 간격과 상관없이 저장해 경로 모양을 보존합니다.\n\n'
                  '메모 작성 화면에서 이동 경로 기록 버튼을 활성화한 경우에만 이동 경로가 기록됩니다.\n\n'
                  '이동 경로 기록은 직접 끌 때까지 계속됩니다(자정이 지나면 다음 날 기록으로 이어서 저장).',
                  style: TextStyle(
                    fontSize: 13,
                    color: Theme.of(context)
                        .colorScheme
                        .onSurface
                        .withValues(alpha: 0.6),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

// ── 권한 설정 하위 화면 ───────────────────────────────────────────

// ── 빠른 메모 실행 하위 화면 ─────────────────────────────────────

String _quickLaunchModeLabel(QuickLaunchMode mode) {
  switch (mode) {
    case QuickLaunchMode.shake:  return '화면 흔들기';
    case QuickLaunchMode.none:   return '사용 안 함';
  }
}

/// 동영상 모드 선택(동영상 / 블랙박스)과 블랙박스 저장 길이.
/// 저장 길이는 블랙박스를 골랐을 때만 활성화된다.
class _VideoModeSubScreen extends StatefulWidget {
  const _VideoModeSubScreen();

  @override
  State<_VideoModeSubScreen> createState() => _VideoModeSubScreenState();
}

class _VideoModeSubScreenState extends State<_VideoModeSubScreen> {
  bool? _blackbox; // null=불러오는 중
  int _minutes = 2;

  @override
  void initState() {
    super.initState();
    VideoTools.settings().then((v) {
      if (mounted) {
        setState(() {
          _blackbox = v.blackbox;
          _minutes = v.minutes;
        });
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final bb = _blackbox;
    return Scaffold(
      appBar: AppBar(title: const Text('동영상 모드')),
      body: bb == null
          ? const Center(child: CircularProgressIndicator())
          : ListTileTheme(
              data: _subtitleTheme(context),
              child: ListView(
                padding: EdgeInsets.only(
                    bottom: MediaQuery.of(context).padding.bottom),
                children: [
                  RadioGroup<bool>(
                    groupValue: bb,
                    onChanged: (v) {
                      if (v == null) return;
                      setState(() => _blackbox = v);
                      VideoTools.setSettings(blackbox: v);
                    },
                    child: const Column(
                      children: [
                        RadioListTile<bool>(
                          secondary: Icon(Icons.videocam_outlined),
                          title: Text('동영상'),
                          subtitle: Text('녹화 시작부터 정지까지 저장합니다'),
                          value: false,
                        ),
                        RadioListTile<bool>(
                          secondary: Icon(Icons.fiber_smart_record_outlined),
                          title: Text('블랙박스'),
                          subtitle: Text(
                              '녹화를 계속하다 저장 버튼을 누르면 최근 영상만 저장하고 녹화는 이어집니다. '
                              '■ 버튼으로 끝냅니다'),
                          value: true,
                        ),
                      ],
                    ),
                  ),
                  const Divider(height: 1),
                  ListTile(
                    enabled: bb,
                    leading: const Icon(Icons.timer_outlined),
                    title: const Text('블랙박스 저장 길이'),
                    subtitle: Text(bb
                        ? '저장 버튼을 누르면 최근 $_minutes분을 남깁니다'
                        : '블랙박스를 선택하면 설정할 수 있습니다'),
                    trailing: DropdownButton<int>(
                      value: _minutes,
                      underline: const SizedBox.shrink(),
                      items: const [
                        DropdownMenuItem(value: 1, child: Text('1분')),
                        DropdownMenuItem(value: 2, child: Text('2분')),
                        DropdownMenuItem(value: 3, child: Text('3분')),
                        DropdownMenuItem(value: 5, child: Text('5분')),
                      ],
                      onChanged: !bb
                          ? null
                          : (v) {
                              if (v == null) return;
                              setState(() => _minutes = v);
                              VideoTools.setSettings(minutes: v);
                            },
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}

class _QuickLaunchSubScreen extends ConsumerWidget {
  const _QuickLaunchSubScreen();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settingsAsync = ref.watch(settingsProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('빠른 실행')),
      body: settingsAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('오류: $e')),
        data: (settings) {
          final mode = settings.quickLaunchMode;
          void setMode(QuickLaunchMode? v) {
            if (v == null) return;
            ref.read(settingsProvider.notifier).updateQuickLaunchMode(v);
          }
          return ListTileTheme(
            data: _subtitleTheme(context),
            child: RadioGroup<QuickLaunchMode>(
              groupValue: mode,
              onChanged: setMode,
              child: ListView(
              padding: EdgeInsets.only(bottom: MediaQuery.of(context).padding.bottom),
              children: [
                RadioListTile<QuickLaunchMode>(
                  secondary: const Icon(Icons.vibration),
                  title: const Text('화면 흔들기'),
                  subtitle: const Text('1.5초 내 3회 흔들면 실행'),
                  value: QuickLaunchMode.shake,
                ),
                if (mode == QuickLaunchMode.shake) ...[
                  _ShakeSensitivitySlider(value: settings.shakeThresholdG),
                  const Divider(height: 1),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text('흔들면 실행할 동작',
                          style: Theme.of(context).textTheme.labelLarge),
                    ),
                  ),
                  _ShakeActionSelector(action: settings.shakeAction),
                  if (settings.shakeAction == ShakeAction.camera ||
                      settings.shakeAction == ShakeAction.counter)
                    const _OverlayPermWarning(),
                ],
                RadioListTile<QuickLaunchMode>(
                  secondary: const Icon(Icons.block),
                  title: const Text('사용 안 함'),
                  subtitle: const Text('빠른 실행을 끕니다'),
                  value: QuickLaunchMode.none,
                ),
              ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// 흔들면 실행할 동작(음성 메모 / 카메라 / 조과 카운터) 선택.
/// 카메라·카운터에 필요한 "다른 앱 위에 표시" 권한 안내는 아래 _OverlayPermWarning
/// 타일이 단독으로 담당한다(선택 시 다이얼로그를 띄우지 않음). 알림 권한은 앱 초기
/// 권한 온보딩에서 이미 요청하므로 여기서 중복 요청하지 않는다.
class _ShakeActionSelector extends ConsumerWidget {
  final ShakeAction action;
  const _ShakeActionSelector({required this.action});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return RadioGroup<ShakeAction>(
      groupValue: action,
      onChanged: (v) {
        if (v == null) return;
        ref.read(settingsProvider.notifier).updateShakeAction(v);
      },
      child: const Column(
        children: [
          RadioListTile<ShakeAction>(
            secondary: Icon(Icons.mic_none),
            title: Text('음성 메모'),
            subtitle: Text('흔들면 음성 인식으로 메모를 남깁니다'),
            value: ShakeAction.voice,
          ),
          RadioListTile<ShakeAction>(
            secondary: Icon(Icons.photo_camera_outlined),
            title: Text('카메라'),
            subtitle: Text('잠금화면에서도 흔들면 카메라가 열립니다'),
            value: ShakeAction.camera,
          ),
          RadioListTile<ShakeAction>(
            secondary: Icon(Icons.plus_one),
            title: Text('조과 카운터'),
            subtitle: Text('잠금화면에서도 흔들면 조과 카운터가 열립니다'),
            value: ShakeAction.counter,
          ),
        ],
      ),
    );
  }
}

/// 카메라·카운터 동작 선택 시, "다른 앱 위에 표시" 권한이 없으면 안내 타일을 띄운다.
/// (기본값이 카운터라 라디오 onChanged를 거치지 않아 권한 요청이 생략되는 경우를 보완.)
/// 권한이 없으면 흔들어도 화면이 바로 뜨지 않고 알림으로만 표시된다.
class _OverlayPermWarning extends ConsumerStatefulWidget {
  const _OverlayPermWarning();

  @override
  ConsumerState<_OverlayPermWarning> createState() =>
      _OverlayPermWarningState();
}

class _OverlayPermWarningState extends ConsumerState<_OverlayPermWarning>
    with WidgetsBindingObserver {
  bool _granted = true; // 확인 전에는 숨김(깜빡임 방지)

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _check();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 시스템 설정에서 권한을 켜고 돌아오면 즉시 반영.
    if (state == AppLifecycleState.resumed) _check();
  }

  Future<void> _check() async {
    final granted = await TrackingService().canDrawOverlays();
    if (mounted && granted != _granted) setState(() => _granted = granted);
  }

  @override
  Widget build(BuildContext context) {
    if (_granted) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      color: scheme.errorContainer,
      child: ListTile(
        leading: Icon(Icons.warning_amber_rounded, color: scheme.onErrorContainer),
        title: Text('"다른 앱 위에 표시" 권한 필요',
            style: TextStyle(color: scheme.onErrorContainer)),
        subtitle: Text(
          '권한이 없으면 흔들어도 화면이 바로 뜨지 않고 알림으로만 표시됩니다.',
          style: TextStyle(color: scheme.onErrorContainer),
        ),
        trailing: TextButton(
          onPressed: () => TrackingService().requestOverlayPermission(),
          child: const Text('권한 허용'),
        ),
      ),
    );
  }
}

/// 흔들기 감지 민감도(가속도 임계값 G) 슬라이더. 2.5~5.0G, 권장 3.5G.
/// 드래그 중에는 라벨만 갱신하고, 손을 떼는 순간(onChangeEnd) 저장·네이티브 반영.
class _ShakeSensitivitySlider extends ConsumerStatefulWidget {
  final double value;
  const _ShakeSensitivitySlider({required this.value});

  @override
  ConsumerState<_ShakeSensitivitySlider> createState() =>
      _ShakeSensitivitySliderState();
}

class _ShakeSensitivitySliderState
    extends ConsumerState<_ShakeSensitivitySlider> {
  late double _value = widget.value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(72, 0, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '감지 민감도: ${_value.toStringAsFixed(1)}G',
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          Slider(
            value: _value,
            min: 2.5,
            max: 5.0,
            divisions: 25,
            label: '${_value.toStringAsFixed(1)}G',
            onChanged: (v) => setState(() => _value = v),
            onChangeEnd: (v) =>
                ref.read(settingsProvider.notifier).updateShakeThresholdG(v),
          ),
          Text(
            '값이 낮을수록 민감합니다(걷기·뛰기에 오작동 가능). 권장 3.5G',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context)
                      .colorScheme
                      .onSurface
                      .withValues(alpha: 0.5),
                ),
          ),
        ],
      ),
    );
  }
}

// ── 유틸리티 ─────────────────────────────────────────────────────

Future<void> _cleanUnusedPhotos(BuildContext context, WidgetRef ref) async {
  final confirmed = await ConfirmDialog.show(
    context,
    title: '미사용 사진 정리',
    content: '메모에 포함되지 않은 복사 사진을 삭제합니다.\n갤러리 원본 사진은 영향을 받지 않습니다.',
    confirmLabel: '정리',
    isDestructive: true,
  );
  if (confirmed != true || !context.mounted) return;

  final settings = ref.read(settingsProvider).valueOrNull;
  if (settings == null) return;

  showAppToast(context, '사진 정리 중...', progress: true);

  final count = await ref
      .read(fileListRepositoryProvider)
      .cleanUnusedPhotos(settings.savePath);

  hideAppToast();
  if (context.mounted) showAppToast(context, '$count개 사진 삭제 완료');
}

/// 홈화면에 '조과 카운터' 고정 바로가기 추가 요청(시스템 확인 대화상자가 뜸).
Future<void> _createCounterShortcut(BuildContext context) async {
  final ok = await CatchLogService().createCounterShortcut();
  if (!context.mounted) return;
  showAppToast(context, ok
        ? '홈화면 추가 요청을 보냈어요. 화면 안내에서 "추가"를 눌러주세요.'
        : '이 기기(런처)에서는 홈화면 바로가기 추가를 지원하지 않아요.');
}

/// 조과 기록 어종 2개를 편집하는 다이얼로그. (카운터 숫자판 스킨은 카운터 화면에서 스와이프로 변경)
Future<void> _editCatchQuickSpecies(BuildContext context, WidgetRef ref) async {
  final settings = ref.read(settingsProvider).valueOrNull;
  if (settings == null) return;
  final cur = settings.catchQuickSpecies;
  final c1 = TextEditingController(text: cur.isNotEmpty ? cur[0] : '');
  final c2 = TextEditingController(text: cur.length > 1 ? cur[1] : '');
  final saved = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('조과 카운터 어종'),
      // 가로모드 등 세로 공간이 좁을 때 넘치지 않도록 스크롤 가능하게 감싼다.
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('알림·카운터에 쓸 어종 2개를 지정합니다.\n'
                '한 칸을 비우면 카운터가 1개만 표시됩니다.',
                style: TextStyle(fontSize: 13)),
            const SizedBox(height: 12),
            TextField(
              controller: c1,
              decoration: const InputDecoration(
                  labelText: '어종 1', border: OutlineInputBorder()),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: c2,
              decoration: const InputDecoration(
                  labelText: '어종 2', border: OutlineInputBorder()),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('취소')),
        FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('저장')),
      ],
    ),
  );
  WidgetsBinding.instance.addPostFrameCallback((_) {
    c1.dispose();
    c2.dispose();
  });
  if (saved == true) {
    await ref
        .read(settingsProvider.notifier)
        .setCatchQuickSpecies([c1.text, c2.text]);
  }
}
