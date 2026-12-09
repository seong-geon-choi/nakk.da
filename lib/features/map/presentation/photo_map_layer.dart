import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/widgets/media_gallery_screen.dart';
import '../../../core/widgets/saf_image.dart';
import '../../../core/widgets/share_pick_sheet.dart';
import '../../../core/widgets/video_player_widget.dart';
import '../../file_list/domain/file_list_repository.dart';
import '../../file_list/domain/models/file_summary.dart';
import '../../memo/domain/memo_repository.dart';
import '../../memo/domain/models/memo_entry.dart';

/// 사진 지도: 모든 메모의 사진·영상을 좌표로 모아 지도 위에 썸네일 묶음으로 보여 준다.
/// 어느 확대 수준에서나 같은 방식: 가까운 사진끼리 대표 사진 + 장수로 묶고, 확대할수록
/// 묶음이 쪼개져 하나씩 펼쳐진다. 묶음을 누르면 근처 사진 목록.

/// 메모의 사진 또는 영상 하나. 좌표가 없으면 lat/lng가 null(지도에 못 올리고 장수만 센다).
class GeoMedia {
  final DateTime time;
  final double? lat;
  final double? lng;
  final String path;
  final bool isVideo;
  const GeoMedia({
    required this.time,
    required this.lat,
    required this.lng,
    required this.path,
    required this.isVideo,
  });
  bool get hasGps => lat != null && lng != null;
  LatLng get latLng => LatLng(lat!, lng!);
}

/// 연·월을 하나의 정수로(기간 막대의 칸 번호). 2026년 12월 → 2026*12+11.
int monthKey(DateTime t) => t.year * 12 + t.month - 1;

/// 기간(시작·끝 월 번호, 양끝 포함). null이면 전체.
typedef MonthRange = (int, int);

List<GeoMedia> filterByMonths(List<GeoMedia> items, MonthRange? range) {
  if (range == null) return items;
  final (a, b) = range;
  return [
    for (final m in items)
      if (monthKey(m.time) >= a && monthKey(m.time) <= b) m,
  ];
}

/// 모든 메모 파일에서 사진·영상 항목을 모은다.
/// 메모 파일 하나를 읽는 데 SAF 왕복이 0.2초가량 걸려, 날짜별 결과를 기기에 저장해 두고
/// 항목 수가 바뀐(=수정된) 날짜만 다시 읽는다. 메모 목록 요약 캐시와 같은 방식.
class PhotoMapLoader {
  static const _kCache = 'photo_map_cache_v1';

  static Future<List<GeoMedia>> load(
    FileListRepository files,
    MemoRepository memos,
    String savePath,
  ) async {
    final list = await files.listFiles(savePath);
    final prefs = await SharedPreferences.getInstance();
    Map<String, dynamic> cached = {};
    try {
      final raw = jsonDecode(prefs.getString(_kCache) ?? '{}') as Map;
      if (raw['savePath'] == savePath) {
        cached = (raw['days'] as Map).cast<String, dynamic>();
      }
    } catch (_) {}

    String sig(FileSummary f) =>
        '${f.date.year}-${f.date.month}-${f.date.day}:${f.entryCount}';
    final days = <String, List<dynamic>>{};
    final toRead = <FileSummary>[];
    for (final f in list) {
      final c = cached[sig(f)];
      if (c is List) {
        days[sig(f)] = c;
      } else {
        toRead.add(f);
      }
    }
    final read = await Future.wait(
      toRead.map((f) async {
        final day = await memos.loadDayFile(f.date, savePath);
        return MapEntry(sig(f), [
          for (final b in day?.blocks ?? const [])
            if (b is MemoEntry && (b.photoPath ?? b.videoPath) != null)
              [
                b.timestamp.millisecondsSinceEpoch,
                b.latitude,
                b.longitude,
                b.photoPath ?? b.videoPath,
                b.photoPath == null,
              ],
        ]);
      }),
    );
    days.addEntries(read);
    if (read.isNotEmpty || days.length != cached.length) {
      await prefs.setString(
        _kCache,
        jsonEncode({'savePath': savePath, 'days': days}),
      );
    }

    final out = <GeoMedia>[
      for (final d in days.values)
        for (final e in d.cast<List>())
          GeoMedia(
            time: DateTime.fromMillisecondsSinceEpoch(e[0] as int),
            lat: (e[1] as num?)?.toDouble(),
            lng: (e[2] as num?)?.toDouble(),
            path: e[3] as String,
            isVideo: e[4] as bool,
          ),
    ]..sort((a, b) => a.time.compareTo(b.time));
    return out;
  }
}

/// 화면 픽셀 격자로 묶은 사진 묶음.
class MediaCluster {
  final List<GeoMedia> items;
  final double x; // 투영 좌표(지도 전체 기준 픽셀) 평균
  final double y;
  const MediaCluster(this.items, this.x, this.y);

  /// 지도에 띄울 대표: 가장 최근 사진(사진이 없으면 가장 최근 영상).
  GeoMedia get cover {
    GeoMedia? photo, any;
    for (final m in items) {
      if (any == null || m.time.isAfter(any.time)) any = m;
      if (!m.isVideo && (photo == null || m.time.isAfter(photo.time))) {
        photo = m;
      }
    }
    return photo ?? any!;
  }

  LatLng get center {
    var lat = 0.0, lng = 0.0;
    for (final m in items) {
      lat += m.lat!;
      lng += m.lng!;
    }
    return LatLng(lat / items.length, lng / items.length);
  }
}

/// 좌표 있는 항목을 [cell]px 격자 칸별로 묶는다. [project]는 항목 → 투영 픽셀 좌표.
/// 결과는 칸 순서로 정렬돼 매 프레임 같은 순서를 유지한다(마커 깜빡임 방지).
List<MediaCluster> clusterByGrid(
  List<GeoMedia> items,
  math.Point<double> Function(GeoMedia) project,
  double cell,
) {
  final cells = <(int, int), List<(GeoMedia, math.Point<double>)>>{};
  for (final m in items) {
    if (!m.hasGps) continue;
    final p = project(m);
    final k = ((p.x / cell).floor(), (p.y / cell).floor());
    (cells[k] ??= []).add((m, p));
  }
  final keys = cells.keys.toList()
    ..sort((a, b) => a.$1 != b.$1 ? a.$1 - b.$1 : a.$2 - b.$2);
  return [
    for (final k in keys)
      () {
        final c = cells[k]!;
        var sx = 0.0, sy = 0.0;
        for (final (_, p) in c) {
          sx += p.x;
          sy += p.y;
        }
        return MediaCluster(
          [for (final (m, _) in c) m],
          sx / c.length,
          sy / c.length,
        );
      }(),
  ];
}

const _thumbCell = 84.0; // 썸네일 묶음 격자(px)

/// 0(적음)~1(많음)을 파랑→청록→초록→노랑→빨강으로(기간 막대 색).
Color heatColor(double t) =>
    HSVColor.fromAHSV(1, 240 * (1 - t.clamp(0.0, 1.0)), 0.9, 1).toColor();

/// 썸네일 묶음 레이어. 묶음을 누르면 [onTap]에 그 묶음의 사진과, 지금 화면에 보이는
/// 나머지 사진을 넘긴다(지도를 원하는 범위로 맞춘 뒤 눌러 그 범위를 모아 보기).
class PhotoClusterLayer extends StatelessWidget {
  final List<GeoMedia> items;
  final String savePath;
  final void Function(List<GeoMedia> tapped, List<GeoMedia> others) onTap;
  const PhotoClusterLayer({
    super.key,
    required this.items,
    required this.savePath,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final camera = MapCamera.of(context);
    if (items.isEmpty) return const SizedBox.shrink();
    final z = camera.zoom.floorToDouble();
    // 줌은 정수 단위로 묶어 화면을 움직이는 동안 묶음이 바뀌지 않게 한다.
    final proj = {
      for (final m in items)
        if (m.hasGps) m: camera.project(m.latLng, z),
    };
    final clusters = clusterByGrid(items, (m) => proj[m]!, _thumbCell);

    void tap(MediaCluster c) {
      final inCluster = c.items.toSet();
      final bounds = camera.visibleBounds;
      onTap(c.items, [
        for (final m in proj.keys)
          if (!inCluster.contains(m) && bounds.contains(m.latLng)) m,
      ]);
    }

    return MarkerLayer(
      markers: [
        for (final c in clusters)
          Marker(
            point: c.center,
            width: 64,
            height: 64,
            child: _ClusterThumb(
              key: ValueKey(c.cover.path),
              cluster: c,
              savePath: savePath,
              onTap: () => tap(c),
            ),
          ),
      ],
    );
  }
}

class _ClusterThumb extends StatelessWidget {
  final MediaCluster cluster;
  final String savePath;
  final VoidCallback onTap;
  const _ClusterThumb({
    super.key,
    required this.cluster,
    required this.savePath,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cover = cluster.cover;
    final n = cluster.items.length;
    return GestureDetector(
      onTap: onTap,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: Container(
              padding: const EdgeInsets.all(2),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(10),
                boxShadow: const [
                  BoxShadow(color: Color(0x66000000), blurRadius: 4),
                ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                // 썸네일 자체의 탭(전체화면)은 막고 묶음 탭으로 통일.
                child: IgnorePointer(child: _MediaThumb(cover, savePath, 60)),
              ),
            ),
          ),
          if (n > 1)
            Positioned(
              right: -7,
              top: -7,
              // 어느 사진·지도 위에서도 읽히게 알림 배지처럼 진한 빨강 + 굵은 흰 숫자.
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                constraints: const BoxConstraints(minWidth: 24),
                decoration: BoxDecoration(
                  color: const Color(0xFFD32F2F),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.white, width: 2),
                  boxShadow: const [
                    BoxShadow(color: Color(0x66000000), blurRadius: 3),
                  ],
                ),
                child: Text(
                  '$n',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13,
                    fontWeight: FontWeight.w900,
                    height: 1.1,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 사진은 줄여 디코딩한 이미지, 영상은 첫 프레임 썸네일(재생 표시 포함).
class _MediaThumb extends StatelessWidget {
  final GeoMedia m;
  final String savePath;
  final double size;
  const _MediaThumb(this.m, this.savePath, this.size);

  @override
  Widget build(BuildContext context) {
    if (m.isVideo) {
      return SizedBox(
        width: size,
        height: size,
        child: VideoPlayerWidget(videoPath: m.path, height: size),
      );
    }
    return SizedBox(
      width: size,
      height: size,
      child: Image(
        image: PhotoThumbProvider(m.path, savePath),
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => Container(
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          child: const Icon(Icons.broken_image, size: 24),
        ),
      ),
    );
  }
}

/// 사진 썸네일(폭 200px로 줄여 디코딩). 경로가 같으면 같은 키라서 Flutter 이미지 캐시에
/// 남아, 목록을 닫았다 다시 열거나 지도를 확대·축소해도 파일을 다시 읽지 않는다.
class PhotoThumbProvider extends ImageProvider<PhotoThumbProvider> {
  final String path;
  final String savePath;
  const PhotoThumbProvider(this.path, this.savePath);

  static const _width = 200;

  @override
  Future<PhotoThumbProvider> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(
    PhotoThumbProvider key,
    ImageDecoderCallback decode,
  ) => MultiFrameImageStreamCompleter(codec: _load(decode), scale: 1);

  Future<ui.Codec> _load(ImageDecoderCallback decode) async {
    final bytes = await SafImage.readBytes(path, savePath);
    if (bytes == null || bytes.isEmpty) {
      throw StateError('사진을 읽지 못함: $path');
    }
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    return decode(
      buffer,
      getTargetSize: (w, h) => w > _width
          ? ui.TargetImageSize(width: _width)
          : ui.TargetImageSize(width: w),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is PhotoThumbProvider &&
      other.path == path &&
      other.savePath == savePath;

  @override
  int get hashCode => Object.hash(path, savePath);
}

String _ymd(DateTime t) => '${t.year}.${t.month}.${t.day}';

/// 사진 미리보기 목록. 누른 묶음([tapped])을 맨 위에, 화면의 다른 사진([others])을 그 아래에
/// 각각 최근 순으로. 누르면 전체화면 갤러리(두 묶음을 이어서 넘겨 볼 수 있음).
Future<void> showPhotoListSheet(
  BuildContext context,
  List<GeoMedia> tapped,
  String savePath, {
  List<GeoMedia> others = const [],
}) {
  int newest(GeoMedia a, GeoMedia b) => b.time.compareTo(a.time);
  final first = [...tapped]..sort(newest);
  final rest = [...others]..sort(newest);
  final all = [...first, ...rest];
  final gallery = [
    for (final m in all) MediaGalleryItem(path: m.path, isVideo: m.isVideo),
  ];
  final times = all.map((m) => m.time).toList()..sort();

  return showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) {
      Widget label(String text) => SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 6),
          child: Text(
            text,
            style: Theme.of(ctx).textTheme.labelLarge,
          ),
        ),
      );
      Widget grid(List<GeoMedia> list, int offset) => SliverGrid.builder(
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 3,
          mainAxisSpacing: 4,
          crossAxisSpacing: 4,
        ),
        itemCount: list.length,
        itemBuilder: (ctx, i) {
          final m = list[i];
          return GestureDetector(
            // 썸네일은 IgnorePointer라 칸 전체에서 탭을 받게 opaque.
            behavior: HitTestBehavior.opaque,
            onTap: () => Navigator.of(ctx).push(
              MaterialPageRoute(
                builder: (_) => MediaGalleryScreen(
                  items: gallery,
                  initialIndex: offset + i,
                  savePath: savePath,
                ),
              ),
            ),
            child: Stack(
              fit: StackFit.expand,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: IgnorePointer(
                    child: LayoutBuilder(
                      builder: (_, c) => _MediaThumb(m, savePath, c.maxWidth),
                    ),
                  ),
                ),
                Positioned(
                  left: 4,
                  bottom: 3,
                  child: Text(
                    _ymd(m.time),
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 10,
                      shadows: [Shadow(blurRadius: 3)],
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      );

      return DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.5,
        minChildSize: 0.3,
        maxChildSize: 0.92,
        builder: (ctx, scroll) => Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 12, 6),
              child: Row(
                children: [
                  const Icon(Icons.photo_library, size: 18),
                  const SizedBox(width: 6),
                  // 제목 아래에 기간(좁은 화면에서도 공유 버튼 자리 확보).
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          rest.isEmpty
                              ? '사진·영상 ${all.length}개'
                              : '화면 안 사진·영상 ${all.length}개',
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 15,
                          ),
                        ),
                        Text(
                          times.length > 1
                              ? '${_ymd(times.first)} ~ ${_ymd(times.last)}'
                              : _ymd(times.first),
                          style: Theme.of(ctx).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  // 공유: 메모 공유와 같은 고르기 화면(누른 묶음을 미리 선택).
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                    ),
                    icon: const Icon(Icons.share, size: 18),
                    label: const Text('공유'),
                    onPressed: () => pickAndShareMedia(
                      ctx,
                      items: gallery,
                      savePath: savePath,
                      initialPicked: {for (var i = 0; i < first.length; i++) i},
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: CustomScrollView(
                  controller: scroll,
                  slivers: [
                    if (rest.isNotEmpty) label('누른 묶음 ${first.length}개'),
                    grid(first, 0),
                    if (rest.isNotEmpty) ...[
                      label('화면의 다른 사진·영상 ${rest.length}개'),
                      grid(rest, first.length),
                    ],
                    // 하단 내비게이션 바에 가리지 않게.
                    SliverToBoxAdapter(
                      child: SizedBox(
                        height: 8 + MediaQuery.of(ctx).viewPadding.bottom,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
    },
  );
}

/// 상단 기간 막대(두 줄). 윗줄 = 전체·연도 버튼(그해 장수 막대), 아랫줄 = 고른 연도의 12달.
/// 연도를 누르면 그해 전체, 이어서 다른 연도를 누르면 그 사이 여러 해.
/// 달을 누르면 그 달, 이어서 다른 달을 누르면 그 사이 기간(같은 해 안).
class PhotoPeriodBar extends StatefulWidget {
  final List<GeoMedia> all; // 좌표 없는 것 포함 전체
  final MonthRange? range;
  final ValueChanged<MonthRange?> onChanged;
  const PhotoPeriodBar({
    super.key,
    required this.all,
    required this.range,
    required this.onChanged,
  });

  @override
  State<PhotoPeriodBar> createState() => _PhotoPeriodBarState();
}

class _PhotoPeriodBarState extends State<PhotoPeriodBar> {
  late int _year; // 아랫줄에 보이는 연도
  bool _pickingMonth = false; // 시작 달만 고른 상태(다음 달 탭이 끝 달)
  int? _pickingYear; // 시작 연도만 고른 상태(다음 연도 탭이 끝 연도)
  final _yearScroll = ScrollController();
  bool _moreLeft = false; // 왼쪽(예전 연도)에 더 있음
  bool _moreRight = false; // 오른쪽(최근 연도)에 더 있음

  void _updateArrows(ScrollMetrics m) {
    final l = m.pixels > 1;
    final r = m.pixels < m.maxScrollExtent - 1;
    if (l != _moreLeft || r != _moreRight) {
      // 레이아웃 중에 올 수 있어 다음 프레임에 반영.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          setState(() {
            _moreLeft = l;
            _moreRight = r;
          });
        }
      });
    }
  }

  Widget _arrow({required bool left, required ColorScheme cs}) => Positioned(
    left: left ? 0 : null,
    right: left ? null : 0,
    top: 0,
    bottom: 0,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        final pos = _yearScroll.position;
        _yearScroll.animateTo(
          (pos.pixels + (left ? -1 : 1) * pos.viewportDimension * 0.8).clamp(
            0.0,
            pos.maxScrollExtent,
          ),
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
        );
      },
      child: Container(
        width: 22,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: cs.surfaceContainerHighest.withValues(alpha: 0.9),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Icon(
          left ? Icons.chevron_left : Icons.chevron_right,
          size: 20,
          color: cs.onSurface,
        ),
      ),
    ),
  );

  @override
  void initState() {
    super.initState();
    final r = widget.range;
    _year = r != null ? r.$2 ~/ 12 : DateTime.now().year;
    // 연도가 많으면 처음엔 최근 연도가 보이게 오른쪽 끝으로.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_yearScroll.hasClients) {
        _yearScroll.jumpTo(_yearScroll.position.maxScrollExtent);
      }
    });
  }

  @override
  void dispose() {
    _yearScroll.dispose();
    super.dispose();
  }

  void _tapYear(int y) {
    final from = _pickingYear;
    setState(() {
      _year = y;
      _pickingMonth = false;
      _pickingYear = from != null && from != y ? null : y;
    });
    if (from != null && from != y) {
      final a = math.min(from, y), b = math.max(from, y);
      widget.onChanged((a * 12, b * 12 + 11));
    } else {
      widget.onChanged((y * 12, y * 12 + 11));
    }
  }

  void _tapMonth(int k) {
    final r = widget.range;
    final ending = _pickingMonth && r != null && r.$1 == r.$2;
    setState(() {
      _pickingYear = null;
      _pickingMonth = !ending;
    });
    if (ending) {
      widget.onChanged(k < r.$1 ? (k, r.$1) : (r.$1, k));
    } else {
      widget.onChanged((k, k));
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final nowYear = DateTime.now().year;
    final firstYear = widget.all.isEmpty ? nowYear : widget.all.first.time.year;
    final monthCounts = <int, int>{};
    final yearCounts = <int, int>{};
    for (final m in widget.all) {
      monthCounts.update(monthKey(m.time), (v) => v + 1, ifAbsent: () => 1);
      yearCounts.update(m.time.year, (v) => v + 1, ifAbsent: () => 1);
    }
    final maxMonth = monthCounts.values.fold(1, math.max);
    final maxYear = yearCounts.values.fold(1, math.max);
    final shown = filterByMonths(widget.all, widget.range);
    final onMap = shown.where((m) => m.hasGps).length;
    final noGps = shown.length - onMap;
    final r = widget.range;
    final hint = _pickingMonth
        ? ' · 끝 달을 누르세요'
        : _pickingYear != null
        ? ' · 다른 연도를 누르면 여러 해'
        : '';

    Color barColor(int c, int max) => c == 0
        ? cs.outlineVariant
        : heatColor(math.log(c + 1) / math.log(max + 1));

    return Material(
      elevation: 3,
      borderRadius: BorderRadius.circular(10),
      color: cs.surfaceContainerHighest.withValues(alpha: 0.95),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(6, 4, 6, 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(left: 4, bottom: 3),
              child: Text(
                '지도에 $onMap개'
                '${noGps > 0 ? ' · 위치 없는 사진·영상 $noGps개' : ''}$hint',
                style: const TextStyle(fontSize: 12),
              ),
            ),
            // 윗줄: 전체(고정) + 연도(가로 스크롤)
            SizedBox(
              height: 34,
              child: Row(
                children: [
                  _chip('전체', r == null, () {
                    setState(() {
                      _pickingMonth = false;
                      _pickingYear = null;
                    });
                    widget.onChanged(null);
                  }, cs),
                  Expanded(
                    // 넘길 연도가 더 있으면 그쪽 가장자리에 작은 화살표(누르면 한 화면씩 이동).
                    child: NotificationListener<ScrollMetricsNotification>(
                      onNotification: (n) {
                        _updateArrows(n.metrics);
                        return false;
                      },
                      child: NotificationListener<ScrollNotification>(
                        onNotification: (n) {
                          _updateArrows(n.metrics);
                          return false;
                        },
                        child: Stack(
                          children: [
                            ListView(
                              controller: _yearScroll,
                              scrollDirection: Axis.horizontal,
                              children: [
                                for (var y = firstYear; y <= nowYear; y++)
                                  _yearChip(
                                    y,
                                    yearCounts[y] ?? 0,
                                    maxYear,
                                    selected:
                                        r != null &&
                                        r.$1 <= y * 12 + 11 &&
                                        r.$2 >= y * 12,
                                    shown: y == _year,
                                    cs: cs,
                                    barColor: barColor,
                                  ),
                              ],
                            ),
                            if (_moreLeft) _arrow(left: true, cs: cs),
                            if (_moreRight) _arrow(left: false, cs: cs),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 4),
            // 아랫줄: 고른 연도의 12달(스크롤 없음)
            SizedBox(
              height: 34,
              child: Row(
                children: [
                  for (var mo = 1; mo <= 12; mo++)
                    Expanded(
                      child: () {
                        final k = _year * 12 + mo - 1;
                        final c = monthCounts[k] ?? 0;
                        final sel = r != null && k >= r.$1 && k <= r.$2;
                        return GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => _tapMonth(k),
                          child: Container(
                            margin: const EdgeInsets.symmetric(horizontal: 1),
                            decoration: BoxDecoration(
                              color: sel
                                  ? cs.primary.withValues(alpha: 0.25)
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(5),
                            ),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.end,
                              children: [
                                Container(
                                  width: 12,
                                  height: c == 0 ? 2 : 3 + 11 * c / maxMonth,
                                  decoration: BoxDecoration(
                                    color: barColor(c, maxMonth),
                                    borderRadius: BorderRadius.circular(2),
                                  ),
                                ),
                                const SizedBox(height: 1),
                                Text(
                                  '$mo월',
                                  maxLines: 1,
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: sel
                                        ? FontWeight.bold
                                        : FontWeight.normal,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      }(),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _yearChip(
    int y,
    int c,
    int maxC, {
    required bool selected,
    required bool shown,
    required ColorScheme cs,
    required Color Function(int, int) barColor,
  }) => GestureDetector(
    onTap: () => _tapYear(y),
    child: Container(
      width: 56,
      margin: const EdgeInsets.only(left: 4),
      decoration: BoxDecoration(
        color: selected ? cs.primary.withValues(alpha: 0.25) : cs.surface,
        borderRadius: BorderRadius.circular(8),
        border: shown ? Border.all(color: cs.primary, width: 1.5) : null,
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            '$y',
            style: TextStyle(
              fontSize: 12,
              fontWeight: shown ? FontWeight.bold : FontWeight.normal,
            ),
          ),
          const SizedBox(height: 2),
          // 그해 장수 막대(가로 길이 = 장수)
          Container(
            width: c == 0 ? 6 : 6 + 34 * c / maxC,
            height: 3,
            decoration: BoxDecoration(
              color: barColor(c, maxC),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ],
      ),
    ),
  );

  Widget _chip(
    String label,
    bool selected,
    VoidCallback onTap,
    ColorScheme cs,
  ) => GestureDetector(
    onTap: onTap,
    child: Container(
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: selected ? cs.primary : cs.surface,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.bold,
          color: selected ? cs.onPrimary : cs.onSurface,
        ),
      ),
    ),
  );
}
