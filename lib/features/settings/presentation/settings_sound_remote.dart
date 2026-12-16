part of 'settings_screen.dart';

/// 편집 중인 추임새 1개(텍스트는 입력 컨트롤러, 오디오는 저장 파일명·표시명).
class _EditSound {
  final String type; // 'text' | 'audio'
  final TextEditingController? ctrl; // text 전용
  final String value; // audio: 저장 파일명
  final String label; // audio: 표시용 원본 파일명
  _EditSound._(this.type, this.ctrl, this.value, this.label);
  factory _EditSound.text([String t = '']) =>
      _EditSound._('text', TextEditingController(text: t), '', '');
  factory _EditSound.audio(String value, String label) =>
      _EditSound._('audio', null, value, label);

  bool get isAudio => type == 'audio';
  SoundItem toItem() => isAudio
      ? SoundItem.audio(value, label)
      : SoundItem.text(ctrl!.text.trim());
  void dispose() => ctrl?.dispose();
}

/// 조과 +1/−1 때 재생할 추임새(텍스트 TTS 또는 오디오 파일) 편집 + on/off 화면.
/// 항목은 네이티브 prefs가 단일 소스이며, 여기서 채널로 읽고/쓴다.
class _CatchSoundScreen extends StatefulWidget {
  const _CatchSoundScreen();

  @override
  State<_CatchSoundScreen> createState() => _CatchSoundScreenState();
}

class _CatchSoundScreenState extends State<_CatchSoundScreen> {
  bool _vibrate = true;
  String _mode = 'both'; // phrase / count / both
  String _order = 'random'; // random / sequential
  bool _loaded = false;
  final List<_EditSound> _items = []; // +1 추임새(텍스트·오디오)
  final List<_EditSound> _delItems = []; // 삭제 멘트(텍스트·오디오)
  double _pitch = 1.0;
  double _rate = 1.0;
  List<String> _voices = const [];
  String _voice = ''; // 빈 문자열 = 엔진 기본
  // 내부 저장소에 실제 존재하는 오디오 파일명(재설치·복원으로 유실된 항목 표시용).
  Set<String> _existingSoundFiles = const {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// 유실 표시용 존재 파일 집합을 새로고침한다(가져오기·재가져오기 후 호출).
  Future<void> _refreshExistingFiles() async {
    final files = await BtRemoteService.listSoundFiles();
    if (mounted) setState(() => _existingSoundFiles = files.toSet());
  }

  Future<void> _load() async {
    final vib = await BtRemoteService.getVibrateEnabled();
    final mode = await BtRemoteService.getSoundMode();
    final order = await BtRemoteService.getSoundOrder();
    final phrases = await BtRemoteService.getSoundPhrases();
    final delPhrases = await BtRemoteService.getSoundDelPhrases();
    final tone = await BtRemoteService.getSoundTone();
    final voices = await BtRemoteService.getSoundVoices();
    final voice = await BtRemoteService.getSoundVoice();
    final existing = await BtRemoteService.listSoundFiles();
    if (!mounted) return;
    setState(() {
      _existingSoundFiles = existing.toSet();
      _vibrate = vib;
      _mode = mode;
      _order = order;
      for (final it in _items) {
        it.dispose();
      }
      for (final it in _delItems) {
        it.dispose();
      }
      _items
        ..clear()
        ..addAll(phrases.map(_toEdit));
      if (_items.isEmpty) _items.add(_EditSound.text());
      _delItems
        ..clear()
        ..addAll(delPhrases.map(_toEdit));
      if (_delItems.isEmpty) _delItems.add(_EditSound.text());
      _pitch = tone.pitch;
      _rate = tone.rate;
      _voices = voices;
      _voice = voices.contains(voice) ? voice : '';
      _loaded = true;
    });
  }

  static _EditSound _toEdit(SoundItem i) =>
      i.isAudio ? _EditSound.audio(i.value, i.label) : _EditSound.text(i.value);

  /// 현재 톤·음성으로 샘플 문구를 들려준다(첫 텍스트 추임새, 없으면 기본).
  void _previewCurrent() {
    final first = _items
        .where((e) => !e.isAudio)
        .map((e) => e.ctrl!.text.trim())
        .firstWhere((t) => t.isNotEmpty, orElse: () => '한 마리!');
    BtRemoteService.previewSound(first);
  }

  Future<void> _setTone() async {
    await BtRemoteService.setSoundTone(_pitch, _rate);
  }

  Future<void> _setVoice(String name) async {
    setState(() => _voice = name);
    await BtRemoteService.setSoundVoice(name);
    _previewCurrent();
  }

  /// 멘트·음성·톤·on/off를 처음 설치 기본값으로 되돌린다(확인 후).
  Future<void> _reset() async {
    final ok = await ConfirmDialog.show(
      context,
      title: '카운트 효과 초기화',
      content: '멘트(+1·삭제)·음성·진동 설정을 처음 설치 상태로 되돌립니다.',
      confirmLabel: '초기화',
      isDestructive: true,
    );
    if (ok != true) return;
    await BtRemoteService.resetSound();
    await _load();
  }

  @override
  void dispose() {
    for (final it in _items) {
      it.dispose();
    }
    for (final it in _delItems) {
      it.dispose();
    }
    super.dispose();
  }

  Future<void> _setVibrate(bool v) async {
    setState(() => _vibrate = v);
    await BtRemoteService.setVibrateEnabled(v);
  }

  Future<void> _setMode(String m) async {
    setState(() => _mode = m);
    await BtRemoteService.setSoundMode(m);
  }

  Future<void> _setOrder(String o) async {
    setState(() => _order = o);
    await BtRemoteService.setSoundOrder(o);
  }

  /// 재생 순서 선택(랜덤 / 순차). +1·삭제 공통.
  Widget _orderSelector() {
    const orders = [('random', '랜덤'), ('sequential', '순차')];
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: Row(
        children: [
          const Icon(Icons.reorder, size: 20),
          const SizedBox(width: 8),
          const Text('재생 순서', style: TextStyle(fontSize: 14)),
          const SizedBox(width: 12),
          for (final (v, label) in orders) ...[
            ChoiceChip(
              label: Text(label),
              selected: _order == v,
              onSelected: (_) => _setOrder(v),
            ),
            const SizedBox(width: 8),
          ],
          Expanded(
            child: Text(
              _order == 'sequential' ? '목록 순서대로' : '매번 무작위',
              textAlign: TextAlign.end,
              style: const TextStyle(fontSize: 12, color: Colors.grey),
            ),
          ),
        ],
      ),
    );
  }

  /// +1 안내 방식 선택(추임새만 / 마릿수만 / 추임새+10단위).
  Widget _modeSelector() {
    const modes = [
      ('phrase', '추임새만'),
      ('count', '마릿수만'),
      ('both', '추임새+10단위'),
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('안내 방식',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            children: [
              for (final (v, label) in modes)
                ChoiceChip(
                  label: Text(label),
                  selected: _mode == v,
                  onSelected: (_) => _setMode(v),
                ),
            ],
          ),
        ],
      ),
    );
  }

  /// 항목을 SoundItem으로 변환(빈 텍스트 제외, 오디오는 항상 유지)해 네이티브에 저장.
  List<SoundItem> _toItems(List<_EditSound> list) => [
        for (final e in list)
          if (e.isAudio || e.ctrl!.text.trim().isNotEmpty) e.toItem(),
      ];

  Future<void> _persist() async {
    await BtRemoteService.setSoundPhrases(_toItems(_items));
  }

  Future<void> _persistDel() async {
    await BtRemoteService.setSoundDelPhrases(_toItems(_delItems));
  }

  void _addPhrase() {
    setState(() => _items.add(_EditSound.text()));
  }

  void _removePhrase(int i) {
    _items.removeAt(i).dispose();
    setState(() {});
    _persist();
  }

  void _addDelPhrase() {
    setState(() => _delItems.add(_EditSound.text()));
  }

  void _removeDelPhrase(int i) {
    _delItems.removeAt(i).dispose();
    setState(() {});
    _persistDel();
  }

  /// 미디어를 골라 내부 저장소로 복사한 뒤 항목으로 추가한다(추가 후 행에서 미리듣기 가능).
  Future<void> _addAudio(List<_EditSound> list, Future<void> Function() persist) async {
    final picked = await FilePicker.platform.pickFiles(type: FileType.audio);
    final file = (picked != null && picked.files.isNotEmpty)
        ? picked.files.first
        : null;
    if (file == null || file.path == null) return;
    // 같은 미디어(내용 동일)가 이미 등록돼 있으면 중복 추가하지 않는다.
    final existing = [for (final e in list) if (e.isAudio) e.value];
    final dup = await BtRemoteService.findDuplicateSound(file.path!, existing);
    if (!mounted) return;
    if (dup != null) {
      var dupLabel = '';
      for (final e in list) {
        if (e.isAudio && e.value == dup) {
          dupLabel = e.label;
          break;
        }
      }
      showAppToast(context, dupLabel.isNotEmpty
            ? '이미 "$dupLabel"로 등록된 미디어예요.'
            : '이미 등록된 미디어예요.');
      return;
    }
    final stored = await BtRemoteService.importSoundFile(file.path!, file.name);
    if (!mounted) return;
    if (stored == null) {
      showAppToast(context, '미디어 파일을 불러오지 못했어요.');
      return;
    }
    setState(() => list.add(_EditSound.audio(stored, file.name)));
    await persist();
    await _refreshExistingFiles();
  }

  /// 유실된 오디오 항목의 파일을 다시 골라 교체한다(파일명·표시명 갱신).
  Future<void> _reimportAudio(
      List<_EditSound> list, int index, Future<void> Function() persist) async {
    final picked = await FilePicker.platform.pickFiles(type: FileType.audio);
    final file = (picked != null && picked.files.isNotEmpty)
        ? picked.files.first
        : null;
    if (file == null || file.path == null) return;
    final stored = await BtRemoteService.importSoundFile(file.path!, file.name);
    if (!mounted) return;
    if (stored == null) {
      showAppToast(context, '미디어 파일을 불러오지 못했어요.');
      return;
    }
    if (index < list.length) {
      list[index].dispose();
      list[index] = _EditSound.audio(stored, file.name);
    }
    setState(() {});
    await persist();
    await _refreshExistingFiles();
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded) {
      return Scaffold(
        appBar: AppBar(title: const Text('조과 카운트 효과')),
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('조과 카운트 효과'),
          actions: [
            IconButton(
              icon: const Icon(Icons.restart_alt),
              tooltip: '초기화',
              onPressed: _reset,
            ),
          ],
          bottom: const TabBar(
            tabs: [
              Tab(text: '+1 멘트'),
              Tab(text: '삭제 멘트'),
              Tab(text: '목소리·톤'),
            ],
          ),
        ),
        body: Column(
          children: [
            SwitchListTile(
              dense: true,
              value: _vibrate,
              onChanged: _setVibrate,
              secondary: const Icon(Icons.vibration),
              title: const Text('진동 알림 사용'),
              subtitle: Text(_vibrate
                  ? '카운트마다 짧게 진동합니다 (미디어 볼륨·음성과 무관)'
                  : '꺼져 있으면 진동하지 않습니다'),
            ),
            _orderSelector(),
            const Divider(height: 1),
            Expanded(
              child: TabBarView(
                children: [
                  _phraseTab(
                    items: _items,
                    hint: '멘트',
                    addLabel: '+1 멘트 추가',
                    onAdd: _addPhrase,
                    onAddAudio: () => _addAudio(_items, _persist),
                    onRemove: _removePhrase,
                    onPersist: _persist,
                    header: _modeSelector(),
                    intro: '• 추임새만: 매번 추임새 / 마릿수만: 매번 "어종 N마리" / '
                        '추임새+10단위: 평소 추임새·10마리마다 마릿수.\n'
                        '• 멘트(글자)는 음성으로 읽고, 미디어(mp3·wav 등)는 그 소리를 재생합니다.\n'
                        '• 재생 순서는 위 "재생 순서"(랜덤/순차)를 따릅니다 · 손잡이(≡)를 끌어 순서를 바꿀 수 있어요.',
                  ),
                  _phraseTab(
                    items: _delItems,
                    hint: '삭제 멘트',
                    addLabel: '삭제 멘트 추가',
                    onAdd: _addDelPhrase,
                    onAddAudio: () => _addAudio(_delItems, _persistDel),
                    onRemove: _removeDelPhrase,
                    onPersist: _persistDel,
                    intro: '−1 또는 "최근 1개 삭제" 때 이 중 하나(글자=음성, 미디어=소리)를 재생합니다.\n'
                        '재생 순서는 "재생 순서" 설정을 따르고, 손잡이(≡)를 끌어 순서를 바꿀 수 있어요.',
                  ),
                  _voiceTab(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 드래그로 순서 변경 → 저장(순차 재생 시 이 순서로 읽힌다).
  void _reorder(List<_EditSound> list, int oldIndex, int newIndex,
      Future<void> Function() persist) {
    setState(() {
      if (newIndex > oldIndex) newIndex -= 1;
      final it = list.removeAt(oldIndex);
      list.insert(newIndex, it);
    });
    persist();
  }

  /// +1/삭제 공용 편집 탭(텍스트·오디오 혼합, 드래그로 순서 변경).
  Widget _phraseTab({
    required List<_EditSound> items,
    required String hint,
    required String addLabel,
    required VoidCallback onAdd,
    required Future<void> Function() onAddAudio,
    required void Function(int) onRemove,
    required Future<void> Function() onPersist,
    required String intro,
    Widget? header,
  }) {
    // 헤더(모드선택·도움말)와 하단 추가버튼을 리스트의 header/footer로 넣어
    // 가로(짧은 높이)에서도 전체가 스크롤되게 한다(bottom overflow 방지).
    final headerArea = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ?header,
        // 도움말은 접을 수 있게(기본 접힘) 둔다.
        Theme(
          data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
          child: ExpansionTile(
            tilePadding: const EdgeInsets.symmetric(horizontal: 16),
            childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            leading: const Icon(Icons.info_outline, size: 20, color: Colors.grey),
            title: const Text('도움말',
                style: TextStyle(fontSize: 13, color: Colors.grey)),
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: Text(intro,
                    style: const TextStyle(
                        fontSize: 13, height: 1.5, color: Colors.grey)),
              ),
            ],
          ),
        ),
      ],
    );
    final footerArea = Padding(
      // 하단 추가 버튼이 시스템 내비게이션 바(홈버튼)에 가리지 않도록 여백 확보.
      padding: EdgeInsets.fromLTRB(
          16, 8, 16, 16 + MediaQuery.of(context).padding.bottom),
      child: Row(
        children: [
          Expanded(
            child: OutlinedButton.icon(
              onPressed: onAdd,
              icon: const Icon(Icons.add),
              label: Text(addLabel),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: OutlinedButton.icon(
              onPressed: onAddAudio,
              icon: const Icon(Icons.library_music_outlined),
              label: const Text('미디어 추가'),
            ),
          ),
        ],
      ),
    );
    return ReorderableListView.builder(
      buildDefaultDragHandles: false,
      padding: const EdgeInsets.only(top: 4, bottom: 8),
      header: headerArea,
      footer: footerArea,
      itemCount: items.length,
      onReorder: (o, n) => _reorder(items, o, n, onPersist),
      itemBuilder: (ctx, i) => Padding(
        key: ObjectKey(items[i]),
        padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
        child: _soundRow(items, i, hint, onRemove, onPersist),
      ),
    );
  }

  /// 항목 한 줄: 드래그 핸들 + (텍스트 입력칸 / 오디오 파일명) + 미리듣기·삭제.
  Widget _soundRow(
    List<_EditSound> items,
    int i,
    String hint,
    void Function(int) onRemove,
    Future<void> Function() onPersist,
  ) {
    final item = items[i];
    final canRemove = items.length > 1;
    final cs = Theme.of(context).colorScheme;
    // 오디오인데 내부 저장 파일이 유실된 경우(재설치·복원 등) → 음소거 아이콘·취소선·흐림.
    final bool missing = item.isAudio && !_existingSoundFiles.contains(item.value);
    final Widget content = item.isAudio
        ? InputDecorator(
            decoration: InputDecoration(
              isDense: true,
              border: const OutlineInputBorder(),
              prefixIcon: Icon(
                missing ? Icons.music_off : Icons.audiotrack,
                size: 20,
                color: missing ? cs.error : null,
              ),
            ),
            child: Text(
              (missing ? '(파일 없음) ' : '') +
                  (item.label.isNotEmpty ? item.label : '오디오 파일'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 14,
                color: missing ? cs.error.withValues(alpha: 0.85) : null,
                decoration: missing ? TextDecoration.lineThrough : null,
                decorationColor: missing ? cs.error : null,
              ),
            ),
          )
        : TextField(
            controller: item.ctrl,
            decoration: InputDecoration(
              isDense: true,
              hintText: '$hint ${i + 1}',
              border: const OutlineInputBorder(),
            ),
            onChanged: (_) => onPersist(),
          );
    return Row(
      children: [
        ReorderableDragStartListener(
          index: i,
          child: const Padding(
            padding: EdgeInsets.only(right: 4),
            child: Icon(Icons.drag_handle, color: Colors.grey),
          ),
        ),
        Expanded(child: content),
        if (missing)
          IconButton(
            icon: Icon(Icons.refresh, color: cs.primary),
            tooltip: '다시 가져오기',
            onPressed: () => _reimportAudio(items, i, onPersist),
          )
        else
          IconButton(
            icon: const Icon(Icons.volume_up_outlined),
            tooltip: '미리듣기',
            onPressed: () {
              if (item.isAudio) {
                BtRemoteService.previewAudio(item.value);
              } else {
                final t = item.ctrl!.text.trim();
                if (t.isNotEmpty) BtRemoteService.previewSound(t);
              }
            },
          ),
        IconButton(
          icon: const Icon(Icons.remove_circle_outline),
          tooltip: '삭제',
          onPressed: canRemove ? () => onRemove(i) : null,
        ),
      ],
    );
  }

  /// 음성·톤·속도 탭.
  Widget _voiceTab() {
    return ListView(
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Text(
            '기기 음성(TTS)이라 남성/여성·나이대 구분은 제공되지 않아요. '
            '음성을 골라 바꾸면 바로 들려주고, 톤을 낮추면 굵게·높이면 밝게 들립니다.',
            style: TextStyle(fontSize: 12, color: Colors.grey, height: 1.4),
          ),
        ),
        if (_voices.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
            child: DropdownButtonFormField<String>(
              initialValue: _voice,
              isExpanded: true,
              decoration: const InputDecoration(
                isDense: true,
                labelText: '음성',
                border: OutlineInputBorder(),
              ),
              items: [
                const DropdownMenuItem(value: '', child: Text('기본')),
                for (int i = 0; i < _voices.length; i++)
                  DropdownMenuItem(
                      value: _voices[i], child: Text('음성 ${i + 1}')),
              ],
              onChanged: (v) => _setVoice(v ?? ''),
            ),
          ),
        ListTile(
          dense: true,
          title: const Text('톤(높낮이)'),
          subtitle: Slider(
            value: _pitch,
            min: 0.5,
            max: 2.0,
            divisions: 15,
            label: _pitch.toStringAsFixed(2),
            onChanged: (v) => setState(() => _pitch = v),
            onChangeEnd: (v) {
              _setTone();
              _previewCurrent();
            },
          ),
        ),
        ListTile(
          dense: true,
          title: const Text('속도'),
          subtitle: Slider(
            value: _rate,
            min: 0.5,
            max: 2.0,
            divisions: 15,
            label: _rate.toStringAsFixed(2),
            onChanged: (v) => setState(() => _rate = v),
            onChangeEnd: (v) {
              _setTone();
              _previewCurrent();
            },
          ),
        ),
      ],
    );
  }
}

/// 블루투스 리모컨/이어폰 버튼을 조과 카운트 액션(어종별 +1/−1)에 지정하는 화면.
class _RemoteKeyMappingScreen extends StatefulWidget {
  final List<String> species;
  const _RemoteKeyMappingScreen({required this.species});

  @override
  State<_RemoteKeyMappingScreen> createState() => _RemoteKeyMappingScreenState();
}

class _RemoteKeyMappingScreenState extends State<_RemoteKeyMappingScreen> {
  Map<String, int> _map = {};
  // 워치와 함께 쓸 때: true=낚.다 워치 앱이 연결되면 쉬기(권장), false=계속 켜 두기.
  bool _mediaOffWithWatch = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final m = await BtRemoteService.getKeyMap();
    final mediaOff = await BtRemoteService.getMediaOffWithWatch();
    if (mounted) {
      setState(() {
        _map = m;
        _mediaOffWithWatch = mediaOff;
      });
    }
  }

  static const _mediaCodes = {85, 126, 127, 87, 88, 86, 90, 89, 79};

  /// 화면 꺼짐·백그라운드에서 그 키가 들어올 수 있는지(미디어 키만 가능).
  bool _worksInBackground(int code) => _mediaCodes.contains(code);

  /// 재생/정지 계열(play·pause·play_pause·headsethook)을 하나로 합쳐 비교.
  /// 네이티브 CatchLogService.canonicalKey와 동일 기준이어야 중복 판정이 실제 동작과 맞는다.
  int _canonical(int code) =>
      const {85, 126, 127, 79}.contains(code) ? 85 : code;

  /// 액션 키("add:0"/"rem:1"/"rem:last")를 사람이 읽는 라벨로.
  String _actionLabel(String action) {
    if (action == 'rem:last') return '최근 1개 삭제';
    final idx = int.tryParse(action.split(':').last);
    final name = (idx != null && idx >= 0 && idx < widget.species.length)
        ? widget.species[idx]
        : '어종';
    return action.startsWith('add:') ? '$name +1' : '$name −1';
  }
  String _keyLabel(int code) => switch (code) {
        85 || 126 || 127 || 79 => '재생/정지',
        87 => '다음곡',
        88 => '이전곡',
        86 => '정지(stop)',
        90 => '빨리감기',
        89 => '되감기',
        24 => '볼륨 +',
        25 => '볼륨 −',
        _ => '키 $code',
      };

  Future<void> _register(String action) async {
    int? captured;
    bool isMedia = false;
    BtRemoteService.onKey = (kc, media) {
      if (captured != null) return;
      captured = kc;
      isMedia = media;
      Navigator.of(context, rootNavigator: true).pop();
    };
    await BtRemoteService.captureStart();
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('버튼 등록'),
        content: const Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.radio_button_checked, size: 40, color: Colors.redAccent),
            SizedBox(height: 14),
            Text('지금 리모컨 또는 이어폰 버튼을\n한 번 누르세요', textAlign: TextAlign.center),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('취소')),
        ],
      ),
    );
    BtRemoteService.onKey = null;
    await BtRemoteService.captureStop();
    final code = captured;
    if (code == null || !mounted) return;
    // 중복 방지: 같은 버튼(정규화 기준)이 다른 액션에 이미 걸려 있으면 저장하지 않는다.
    String? dupAction;
    for (final e in _map.entries) {
      if (e.key != action && _canonical(e.value) == _canonical(code)) {
        dupAction = e.key;
        break;
      }
    }
    if (dupAction != null) {
      showAppToast(context, '이 버튼은 이미 "${_actionLabel(dupAction)}"에 등록되어 있어요. '
            '다른 버튼을 사용하거나, 그 등록을 먼저 해제하세요.', duration: const Duration(seconds: 5));
      return;
    }
    await BtRemoteService.setKey(action, code);
    if (!mounted) return;
    setState(() => _map[action] = code);
    if (!isMedia) {
      showAppToast(context, '이 버튼은 미디어 키가 아니라서 화면이 꺼지면 동작하지 않을 수 있어요. '
            '(카운터 화면이 켜져 있을 때만 동작)', duration: const Duration(seconds: 5));
    }
  }

  Future<void> _clear(String action) async {
    await BtRemoteService.clearKey(action);
    if (mounted) setState(() => _map.remove(action));
  }

  Widget _actionRow(String action, String label, {String? hint}) {
    final code = _map[action];
    final warn = code != null && !_worksInBackground(code);
    return ListTile(
      dense: true,
      leading: Text(label,
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
      title: Text(code != null ? _keyLabel(code) : '미지정',
          style: TextStyle(
              color: code != null ? null : Colors.grey,
              fontWeight: code != null ? FontWeight.w600 : FontWeight.normal)),
      subtitle: (hint != null || warn)
          ? Text(
              [?hint, if (warn) '화면 꺼짐 미동작 가능'].join(' · '),
              style: TextStyle(
                  color: warn ? Colors.orange : Colors.grey, fontSize: 12))
          : null,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (code != null)
            IconButton(
                icon: const Icon(Icons.close),
                tooltip: '해제',
                onPressed: () => _clear(action)),
          TextButton(
              onPressed: () => _register(action),
              child: Text(code != null ? '변경' : '등록')),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('블루투스 리모컨 카운트')),
      body: widget.species.isEmpty
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text('먼저 "조과 카운터"에서 어종을 지정하세요.',
                    textAlign: TextAlign.center),
              ),
            )
          : ListView(
              // 맨 아래 '워치와 함께 쓸 때'가 하단 내비게이션 바에 가리지 않게.
              padding: EdgeInsets.only(
                  bottom: MediaQuery.of(context).padding.bottom + 16),
              children: [
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: Text(
                    '블루투스 이어폰·리모컨의 미디어 버튼(재생/정지·다음곡·이전곡 등)으로 '
                    '조과를 셀 수 있습니다. 화면이 꺼진 백그라운드 상태에서도 동작합니다.',
                    style: TextStyle(fontSize: 13, height: 1.5),
                  ),
                ),
                for (int i = 0; i < widget.species.length; i++) ...[
                  const Divider(height: 1),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
                    child: Text(widget.species[i],
                        style: const TextStyle(
                            fontSize: 15, fontWeight: FontWeight.bold)),
                  ),
                  _actionRow('add:$i', '+1'),
                  _actionRow('rem:$i', '−1'),
                ],
                const Divider(height: 1),
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 14, 16, 4),
                  child: Text('공통(마지막 조과 -1)',
                      style: TextStyle(
                          fontSize: 15, fontWeight: FontWeight.bold)),
                ),
                _actionRow('rem:last', '⤺', hint: '최근 1개 삭제(어종 무관)'),
                const Divider(height: 1),
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 14, 16, 4),
                  child: Text('워치와 함께 쓸 때',
                      style: TextStyle(
                          fontSize: 15, fontWeight: FontWeight.bold)),
                ),
                // 버튼 연동은 휴대폰을 '음악 재생 중'으로 보이게 해서, 워치에 음악 조작 화면이 뜬다.
                RadioGroup<bool>(
                  groupValue: _mediaOffWithWatch,
                  onChanged: (v) async {
                    if (v == null) return;
                    setState(() => _mediaOffWithWatch = v);
                    await BtRemoteService.setMediaOffWithWatch(v);
                  },
                  child: const Column(
                    children: [
                      RadioListTile<bool>(
                        title: Text('낚.다 워치 앱이 연결되면 쉬기 (권장)'),
                        subtitle: Text(
                            '워치에 음악 조작 화면이 뜨지 않고 배터리를 아낍니다. '
                            '카운트는 낚.다 워치 앱으로 하세요'),
                        value: true,
                      ),
                      RadioListTile<bool>(
                        title: Text('계속 켜 두기'),
                        subtitle: Text(
                            '워치를 찬 채로 이어폰 버튼도 쓸 수 있지만, 워치에 음악 조작 화면이 떠서 '
                            '낚.다 워치 카운터를 가리고 배터리를 더 씁니다'),
                        value: false,
                      ),
                    ],
                  ),
                ),
              ],
            ),
    );
  }
}
