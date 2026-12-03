import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/router/app_router.dart';
import '../../../core/services/watch_settings_service.dart';
import '../../../core/widgets/catch_tide_chart.dart';
import '../../../core/widgets/location_status_card.dart';
import '../../file_list/domain/models/file_summary.dart';
import '../../file_list/presentation/file_list_provider.dart';
import '../../location/domain/models/location_status.dart';
import '../../location/presentation/location_provider.dart';
import '../../memo/domain/models/memo_entry.dart';
import '../../memo/presentation/memo_provider.dart';
import '../../settings/presentation/settings_provider.dart';
import '../data/tide_alarm_service.dart';
import '../data/tide_service.dart';
import '../domain/models/tide_station.dart';
import 'station_picker.dart';

const _highTideColor = Color(0xFFD32F2F);
const _lowTideColor = Color(0xFF1976D2);

/// 물때 달력 화면(물때 창의 '물때 달력' 버튼에서 연다).
class TideCalendarScreen extends StatelessWidget {
  final DateTime? initialMonth;
  const TideCalendarScreen({super.key, this.initialMonth});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('물때 달력')),
      body: SafeArea(
        top: false,
        child: TideCalendarView(initialMonth: initialMonth),
      ),
    );
  }
}

/// 한 달 달력. 칸마다 물때 이름과 조위 곡선(근사)을 그리고, 메모가 있는 날을 표시한다.
/// 메모에 조과(어종) 기록이 있으면 시간대별 마릿수를 막대로 겹쳐 그린다.
/// 조위는 CDN에 있는 날만 그린다(없으면 빈칸, KHOA 직접 조회 안 함).
/// - 메모가 있는 오늘·지난 날을 누르면 그 메모, 그 밖의 날은 그날 물때 창을 연다.
/// - 길게 누르면 메모가 있어도 물때 창.
/// - 위쪽에서 관측소를 바꾸면 물때 알림 기준 관측소도 함께 바뀐다.
class TideCalendarView extends ConsumerStatefulWidget {
  final DateTime? initialMonth;
  const TideCalendarView({super.key, this.initialMonth});

  @override
  ConsumerState<TideCalendarView> createState() => _TideCalendarViewState();
}

class _TideCalendarViewState extends ConsumerState<TideCalendarView> {
  late DateTime _month; // 그 달 1일
  TideStation? _station;
  Map<String, List<TideEvent>> _tides = {};
  Map<String, List<int>> _catches = {}; // 'yyyyMMdd' → 24시간 마릿수
  // 'yyyyMMdd' → 어종 → 기록 시각(물때 창의 조위·시간당 조과 그래프용)
  Map<String, Map<String, List<DateTime>>> _catchTimes = {};
  Map<String, Color> _counterColors = const {}; // 카운터 어종 → 워치 카운터 색
  bool _loading = false;
  int _loadToken = 0;

  @override
  void initState() {
    super.initState();
    final m = widget.initialMonth ?? DateTime.now();
    _month = DateTime(m.year, m.month);
    _init();
  }

  Future<void> _init() async {
    final loc = ref.read(locationProvider.notifier).cached;
    final station =
        await TideStationPref.load(lat: loc?.latitude, lng: loc?.longitude);
    if (!mounted) return;
    setState(() => _station = station);
    _load();
    WatchSettingsService.counterColors().then((c) {
      if (mounted) setState(() => _counterColors = c);
    });
  }

  Future<void> _load() async {
    final station = _station;
    if (station == null) return;
    final token = ++_loadToken;
    setState(() => _loading = true);
    final service = TideService();
    final prev = DateTime(_month.year, _month.month - 1);
    final next = DateTime(_month.year, _month.month + 1);
    // 앞뒤 달은 달 경계 칸의 곡선을 이어 그리는 데 쓴다.
    final catches = _loadCatches(_month);
    final res = await Future.wait([
      service.getMonthTides(station.code, _month.year, _month.month),
      service.getMonthTides(station.code, prev.year, prev.month),
      service.getMonthTides(station.code, next.year, next.month),
    ]);
    final c = await catches;
    if (!mounted || token != _loadToken) return;
    setState(() {
      _tides = {...res[1], ...res[2], ...res[0]};
      _catchTimes = c;
      _catches = {
        for (final e in c.entries)
          e.key: () {
            final hours = List<int>.filled(24, 0);
            for (final times in e.value.values) {
              for (final t in times) {
                hours[t.hour]++;
              }
            }
            return hours;
          }(),
      };
      _loading = false;
    });
  }

  /// 그 달 메모들에서 조과(어종) 기록 시각을 날짜별·어종별로 모은다.
  Future<Map<String, Map<String, List<DateTime>>>> _loadCatches(
      DateTime month) async {
    final out = <String, Map<String, List<DateTime>>>{};
    try {
      final settings = await ref.read(settingsProvider.future);
      final files = await ref.read(fileListProvider.future);
      final repo = ref.read(memoRepositoryProvider);
      final days = <DateTime>{
        for (final f in files)
          if (f.date.year == month.year && f.date.month == month.month)
            DateUtils.dateOnly(f.date),
      };
      for (final d in days) {
        final file = await repo.loadDayFile(d, settings.savePath);
        final bySpecies = <String, List<DateTime>>{};
        for (final b in file?.blocks ?? const []) {
          if (b is! MemoEntry) continue;
          final sp = b.fishSpecies?.trim();
          if (sp == null || sp.isEmpty) continue;
          bySpecies.putIfAbsent(sp, () => []).add(b.timestamp);
        }
        if (bySpecies.isNotEmpty) out[_key(d)] = bySpecies;
      }
    } catch (_) {/* 조과 막대는 부가 정보 — 실패해도 달력은 그대로 */}
    return out;
  }

  void _moveMonth(int delta) {
    setState(() {
      _month = DateTime(_month.year, _month.month + delta);
      _tides = {};
    });
    _load();
  }

  Future<void> _pickMonth() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _month,
      firstDate: DateTime(2020),
      lastDate: DateTime(DateTime.now().year + 2, 12, 31),
      initialEntryMode: DatePickerEntryMode.calendarOnly,
      helpText: '이동할 날짜',
    );
    if (picked == null) return;
    setState(() {
      _month = DateTime(picked.year, picked.month);
      _tides = {};
    });
    _load();
  }

  Future<void> _changeStation() async {
    final station = _station;
    if (station == null) return;
    final loc = ref.read(locationProvider.notifier).cached;
    final picked = await StationPicker.show(
      context,
      lat: loc?.latitude ?? station.latitude,
      lng: loc?.longitude ?? station.longitude,
      currentName: station.name,
    );
    if (picked == null || !mounted) return;
    await TideStationPref.save(picked);
    setState(() {
      _station = picked;
      _tides = {};
    });
    _load();
    // 물때 알림도 새 관측소 기준으로 다시 예약
    final loc2 = ref.read(locationProvider.notifier).cached;
    await TideAlarmService.reschedule(
        lat: loc2?.latitude, lng: loc2?.longitude, restart: true);
  }

  static String _key(DateTime d) =>
      '${d.year}${d.month.toString().padLeft(2, '0')}${d.day.toString().padLeft(2, '0')}';

  void _onTap(DateTime day, List<FileSummary> memos) {
    final today = DateUtils.dateOnly(DateTime.now());
    if (memos.isNotEmpty && !day.isAfter(today)) {
      _openMemo(memos);
    } else {
      _showTide(day);
    }
  }

  Future<void> _openMemo(List<FileSummary> memos) async {
    FileSummary? file = memos.length == 1 ? memos.first : null;
    file ??= await showModalBottomSheet<FileSummary>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final f in memos)
              ListTile(
                leading: const Icon(Icons.description_outlined),
                title: Text(f.displayName),
                subtitle: f.address != null ? Text(f.address!) : null,
                onTap: () => Navigator.pop(ctx, f),
              ),
          ],
        ),
      ),
    );
    if (file == null || !mounted) return;
    final encoded = Uri.encodeComponent(file.filePath);
    context.push(
      '${AppRoutes.fileList}/$encoded?name=${Uri.encodeComponent(file.displayName)}',
    );
  }

  void _showTide(DateTime day) {
    final station = _station;
    if (station == null) return;
    final tides = _tides[_key(day)] ?? const <TideEvent>[];
    final catches = _catchTimes[_key(day)] ?? const <String, List<DateTime>>{};
    final status = LocationStatus(
      timestamp: DateTime(day.year, day.month, day.day, 12),
      latitude: station.latitude,
      longitude: station.longitude,
      stationName: station.name,
      tideName: TideService.mulTaeOf(day),
      tides: tides,
    );
    // 지도 메뉴와 같은 '조위 · 시간당 조과' 그래프를 물때 정보 아래에 붙인다.
    LocationStatusCard(
      status: status,
      showCalendarButton: false,
      popupFooter: tides.isEmpty && catches.isEmpty
          ? null
          : CatchTideChart(
              tides: tides,
              catchesBySpecies: catches,
              counterColors: _counterColors,
            ),
    ).showTides(context);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final files = ref.watch(fileListProvider).valueOrNull ?? const [];
    final memosByDay = <String, List<FileSummary>>{};
    for (final f in files) {
      (memosByDay[_key(f.date)] ??= []).add(f);
    }

    // 달 전체 조위 범위(칸마다 같은 높이 기준으로 그려 사리·조금 차이가 보이게)
    var minL = 1 << 30, maxL = -(1 << 30);
    final last = DateTime(_month.year, _month.month + 1, 0).day;
    for (var d = 1; d <= last; d++) {
      for (final e in _tides[_key(DateTime(_month.year, _month.month, d))] ??
          const <TideEvent>[]) {
        if (e.level == null) continue;
        minL = math.min(minL, e.level!);
        maxL = math.max(maxL, e.level!);
      }
    }
    final hasRange = maxL > minL;
    // 조과 막대 높이 기준: 그 달 시간당 최대 마릿수
    var maxCatch = 0;
    _catches.forEach((k, hours) {
      if (!k.startsWith('${_month.year}${_month.month.toString().padLeft(2, '0')}')) return;
      for (final n in hours) {
        maxCatch = math.max(maxCatch, n);
      }
    });

    final firstWeekday = DateTime(_month.year, _month.month, 1).weekday % 7; // 일=0
    final cells = firstWeekday + last;
    final rows = (cells / 7).ceil();
    final today = DateUtils.dateOnly(DateTime.now());

    return Column(
      children: [
        // 월 이동 + 관측소
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 4, 8, 0),
          child: Row(
            children: [
              IconButton(
                icon: const Icon(Icons.chevron_left),
                tooltip: '이전 달',
                onPressed: () => _moveMonth(-1),
              ),
              InkWell(
                onTap: _pickMonth,
                borderRadius: BorderRadius.circular(6),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                  child: Text('${_month.year}년 ${_month.month}월',
                      style: const TextStyle(
                          fontSize: 16, fontWeight: FontWeight.bold)),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.chevron_right),
                tooltip: '다음 달',
                onPressed: () => _moveMonth(1),
              ),
              if (_loading)
                const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2)),
              const Spacer(),
              ActionChip(
                avatar: const Icon(Icons.place_outlined, size: 16),
                label: Text(_station?.name ?? '관측소'),
                onPressed: _changeStation,
                tooltip: '관측소 변경',
              ),
            ],
          ),
        ),
        // 요일
        Row(
          children: [
            for (var i = 0; i < 7; i++)
              Expanded(
                child: Center(
                  child: Text('일월화수목금토'[i],
                      style: TextStyle(
                          fontSize: 12,
                          color: i == 0
                              ? _highTideColor
                              : i == 6
                                  ? _lowTideColor
                                  : cs.onSurface.withValues(alpha: 0.7))),
                ),
              ),
          ],
        ),
        const SizedBox(height: 2),
        Expanded(
          child: GestureDetector(
            // 좌우로 밀어 달 이동
            onHorizontalDragEnd: (d) {
              final v = d.primaryVelocity ?? 0;
              if (v.abs() < 200) return;
              _moveMonth(v < 0 ? 1 : -1);
            },
            // 가로 화면 등 높이가 모자라면 칸 최소 높이를 지키고 세로로 스크롤
            child: LayoutBuilder(builder: (context, box) {
              const minRowH = 54.0;
              final rowH = math.max(minRowH, box.maxHeight / rows);
              Widget row(int r) => SizedBox(
                    height: rowH,
                    child: Row(
                      children: [
                        for (var c = 0; c < 7; c++)
                          Expanded(
                            child: _buildCell(
                              context,
                              r * 7 + c - firstWeekday + 1,
                              last,
                              c,
                              today,
                              memosByDay,
                              hasRange ? minL : null,
                              hasRange ? maxL : null,
                              maxCatch,
                            ),
                          ),
                      ],
                    ),
                  );
              return SingleChildScrollView(
                physics: rowH * rows > box.maxHeight + 0.5
                    ? null
                    : const NeverScrollableScrollPhysics(),
                child: Column(children: [for (var r = 0; r < rows; r++) row(r)]),
              );
            }),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
          child: Text(
            '곡선: 근사 조위 · 막대: 시간대별 조과 · 메모가 있는 날을 누르면 메모, 길게 누르면 물때',
            style: TextStyle(
                fontSize: 11, color: cs.onSurface.withValues(alpha: 0.55)),
          ),
        ),
      ],
    );
  }

  Widget _buildCell(
    BuildContext context,
    int dayNum,
    int lastDay,
    int weekday,
    DateTime today,
    Map<String, List<FileSummary>> memosByDay,
    int? minL,
    int? maxL,
    int maxCatch,
  ) {
    if (dayNum < 1 || dayNum > lastDay) return const SizedBox.shrink();
    final cs = Theme.of(context).colorScheme;
    final day = DateTime(_month.year, _month.month, dayNum);
    final key = _key(day);
    final memos = memosByDay[key] ?? const <FileSummary>[];
    final isToday = day == today;
    final mulTae = TideService.mulTaeOf(day);
    final spring = mulTae == '7물' || mulTae == '6물' || mulTae == '8물';

    return InkWell(
      onTap: () => _onTap(day, memos),
      onLongPress: () => _showTide(day),
      child: Container(
        margin: const EdgeInsets.all(1),
        decoration: BoxDecoration(
          color: isToday
              ? cs.primaryContainer.withValues(alpha: 0.5)
              : cs.surfaceContainerHighest.withValues(alpha: 0.35),
          border: isToday ? Border.all(color: cs.primary, width: 1.2) : null,
          borderRadius: BorderRadius.circular(4),
        ),
        child: Stack(
          children: [
            Positioned.fill(
              child: CustomPaint(
                painter: _DayCurvePainter(
                  prev: _tides[_key(day.subtract(const Duration(days: 1)))],
                  today: _tides[key],
                  next: _tides[_key(day.add(const Duration(days: 1)))],
                  minL: minL,
                  maxL: maxL,
                  color: cs.primary,
                  catches: _catches[key],
                  maxCatch: maxCatch,
                  catchColor: cs.tertiary,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(3, 2, 3, 2),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '$dayNum',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: isToday ? FontWeight.bold : FontWeight.w500,
                      color: weekday == 0
                          ? _highTideColor
                          : weekday == 6
                              ? _lowTideColor
                              : cs.onSurface,
                    ),
                  ),
                  Text(
                    mulTae,
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: spring ? FontWeight.bold : FontWeight.normal,
                      color: spring
                          ? cs.primary
                          : cs.onSurface.withValues(alpha: 0.6),
                    ),
                  ),
                  const Spacer(),
                  if (memos.isNotEmpty)
                    Icon(Icons.description, size: 12, color: cs.tertiary),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 하루 칸의 조위 곡선. 그날 만조·간조에 앞뒤 날 극값을 이어 코사인 보간한다.
/// [catches](24시간 마릿수)가 있으면 그 아래에 시간대별 조과 막대를 그린다.
class _DayCurvePainter extends CustomPainter {
  final List<TideEvent>? prev;
  final List<TideEvent>? today;
  final List<TideEvent>? next;
  final int? minL;
  final int? maxL;
  final Color color;
  final List<int>? catches;
  final int maxCatch;
  final Color catchColor;

  _DayCurvePainter({
    required this.prev,
    required this.today,
    required this.next,
    required this.minL,
    required this.maxL,
    required this.color,
    this.catches,
    this.maxCatch = 0,
    this.catchColor = Colors.orange,
  });

  static int? _min(String hhmm) {
    final p = hhmm.split(':');
    if (p.length != 2) return null;
    final h = int.tryParse(p[0]);
    final m = int.tryParse(p[1]);
    return h == null || m == null ? null : h * 60 + m;
  }

  List<(int, int)> _points() {
    final pts = <(int, int)>[];
    void addAll(List<TideEvent>? evs, int offset) {
      for (final e in evs ?? const <TideEvent>[]) {
        final m = _min(e.time);
        if (m == null || e.level == null) continue;
        pts.add((m + offset, e.level!));
      }
    }

    addAll(prev, -1440);
    addAll(today, 0);
    addAll(next, 1440);
    pts.sort((a, b) => a.$1.compareTo(b.$1));
    return pts;
  }

  @override
  void paint(Canvas canvas, Size size) {
    // 그림은 칸 아래쪽 60%에(위쪽은 날짜·물때 글자)
    final top = size.height * 0.4;
    final h = size.height - top - 1;
    _paintCatches(canvas, size, top, h);
    if (today == null || today!.isEmpty || minL == null || maxL == null) return;
    final pts = _points();
    if (pts.length < 2) return;
    double y(double level) =>
        top + h * (1 - (level - minL!) / (maxL! - minL!));

    double levelAt(int minute) {
      if (minute <= pts.first.$1) return pts.first.$2.toDouble();
      if (minute >= pts.last.$1) return pts.last.$2.toDouble();
      for (var i = 0; i < pts.length - 1; i++) {
        final a = pts[i], b = pts[i + 1];
        if (minute >= a.$1 && minute <= b.$1) {
          final t = (minute - a.$1) / math.max(1, b.$1 - a.$1);
          return a.$2 + (b.$2 - a.$2) * (1 - math.cos(math.pi * t)) / 2;
        }
      }
      return pts.last.$2.toDouble();
    }

    final line = Path();
    final fill = Path()..moveTo(0, size.height);
    for (var m = 0; m <= 1440; m += 20) {
      final x = size.width * m / 1440;
      final yy = y(levelAt(m));
      if (m == 0) {
        line.moveTo(x, yy);
      } else {
        line.lineTo(x, yy);
      }
      fill.lineTo(x, yy);
    }
    fill
      ..lineTo(size.width, size.height)
      ..close();
    // 배경처럼 옅게(글자·조과 막대가 먼저 보이도록)
    canvas.drawPath(fill, Paint()..color = color.withValues(alpha: 0.06));
    canvas.drawPath(
        line,
        Paint()
          ..color = color.withValues(alpha: 0.28)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.0);
  }

  void _paintCatches(Canvas canvas, Size size, double top, double h) {
    final c = catches;
    if (c == null || maxCatch <= 0) return;
    final slot = size.width / 24;
    final paint = Paint()..color = catchColor.withValues(alpha: 0.75);
    for (var hr = 0; hr < 24; hr++) {
      if (c[hr] <= 0) continue;
      final bh = h * 0.9 * c[hr] / maxCatch;
      canvas.drawRect(
          Rect.fromLTWH(hr * slot + slot * 0.1, top + h - bh, slot * 0.8, bh),
          paint);
    }
  }

  @override
  bool shouldRepaint(_DayCurvePainter old) =>
      old.catches != catches ||
      old.maxCatch != maxCatch ||
      old.today != today ||
      old.prev != prev ||
      old.next != next ||
      old.minL != minL ||
      old.maxL != maxL ||
      old.color != color;
}
