part of 'map_screen.dart';

extension _MapFavorites on _MapScreenState {

  /// 숨긴 카테고리를 뺀 즐겨찾기(⭐ 표시가 켜져 있을 때 지도에 보이는 것).
  List<FavoritePoint> get _visibleFavorites =>
      _favorites.where((f) => !_hiddenFavCats.contains(f.category)).toList();

  Future<void> _loadFavorites() async {
    final data = await FavoriteStore().load(_savePath);
    var hidden = <String>{};
    try {
      final prefs = await SharedPreferences.getInstance();
      hidden = (prefs.getStringList(_MapScreenState._kFavHiddenKey) ?? const []).toSet();
    } catch (_) {}
    if (mounted) {
      _setState(() {
        _favData = data;
        _hiddenFavCats = hidden;
      });
    }
  }

  Future<void> _setHiddenFavCats(Set<String> hidden) async {
    if (mounted) _setState(() => _hiddenFavCats = hidden);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_MapScreenState._kFavHiddenKey, hidden.toList());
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
    if (mounted) _setState(() => _favData = data);
    unawaited(ref.read(backupProvider.notifier).syncFavorites(_savePath));
    return true;
  }

  Future<void> _addFavorite(LatLng latlng) async {
    String? last;
    try {
      last = (await SharedPreferences.getInstance()).getString(_MapScreenState._kFavLastCatKey);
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
        _MapScreenState._kFavLastCatKey,
        r.category,
      );
    } catch (_) {}
    // 추가한 카테고리가 숨겨져 있었으면 보이게.
    if (_hiddenFavCats.contains(r.category)) {
      await _setHiddenFavCats({..._hiddenFavCats}..remove(r.category));
    }
    _setState(() => _showFavorites = true);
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
      _setState(() => _showFavorites = true);
      _mapController.move(LatLng(f.lat, f.lng), 16);
      _showFavoriteSheet(i);
      return;
    }
    if (_visibleFavorites.isNotEmpty) {
      _setState(() => _showFavorites = true);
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

  /// 즐겨찾기를 길게 누르면 이동 모드(별이 커짐) — 끌어서 놓으면 그 위치로 저장.
  void _onFavDragStart(int index) {
    _setState(() {
      _draggingFav = index;
      _dragLatLng = null; // 첫 이동 전까지는 저장된 위치 유지
    });
    _showToastMessage('드래그하여 즐겨찾기 위치를 옮기세요');
  }

  Future<void> _onFavDragEnd(int index) async {
    final latlng = _dragLatLng;
    _setState(() {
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
    if (_draggingFav == null) return;
    final box = _mapStackKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return;
    final local = box.globalToLocal(globalPosition);
    final latlng = _mapController.camera.pointToLatLng(
      math.Point(local.dx, local.dy),
    );
    _setState(() => _dragLatLng = latlng);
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
      _setState(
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
    _setState(() => _trackPoints = remaining);
    _showToastMessage('$label를 삭제했습니다');
  }
}
