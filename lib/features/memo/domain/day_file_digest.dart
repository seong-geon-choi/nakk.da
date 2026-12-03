import 'dart:math' as math;

import 'coast_locator.dart';
import 'models/day_file.dart';

/// 날짜 파일에 든 내용 요약 — 메모 화면에 안 보이는 카운터 기록·이동 경로까지 숫자로 보여 주어
/// 지워도 되는 파일인지 판단하게 한다(파일 삭제 확인 창·메모 화면 아래 한 줄).
class DayFileDigest {
  /// 기록 위치가 모두 육지이고 해안선에서 이만큼(km) 넘게 떨어져 있으면 테스트 기록일 수 있다고 표시.
  /// (해안선 데이터 오차를 감안해 방파제·갯바위·항구는 이 안에 들어오게 둔 여유)
  static const inlandKm = 3.0;

  final int memos; // 메모 화면에 보이는 메모(카운터 기록 제외)
  final int photos;
  final int videos;
  final Map<String, int> catches; // 카운터 기록(🎣) 어종별 수, 많은 순
  final DateTime? catchFrom, catchTo;
  final int trackPoints;
  final double trackKm;
  final DateTime? trackFrom, trackTo;
  final int stays;
  final int locations;
  final String? address; // 첫 현장 정보 주소
  final List<(double, double)> _points; // 기록 위치(위도, 경도) — 바다 판정용

  /// 기록 위치 중 바다에 가장 가까운 것의 해안선 거리(바다 위 기록이 있으면 0).
  /// 위치가 없거나 모두 해안선 데이터 범위 밖이면 null. 처음 쓸 때 계산.
  late final double? seaKm = _seaKm();

  double? _seaKm() {
    double? best;
    final done = <(int, int)>{};
    for (final (lat, lng) in _points) {
      // 1km 안팎의 가까운 점은 한 번만 판정(경로 점이 많아도 빠르게)
      if (!done.add(((lat * 100).round(), (lng * 100).round()))) continue;
      final d = CoastLocator.instance.coastKm(lat, lng);
      if (d == null) continue;
      if (best == null || d < best) best = d;
      if (best == 0) break;
    }
    return best;
  }

  DayFileDigest._({
    required this.memos,
    required this.photos,
    required this.videos,
    required this.catches,
    required this.catchFrom,
    required this.catchTo,
    required this.trackPoints,
    required this.trackKm,
    required this.trackFrom,
    required this.trackTo,
    required this.stays,
    required this.locations,
    required this.address,
    required List<(double, double)> points,
  }) : _points = points;

  /// 지도에서 볼 위치(메모·현장 정보 좌표, 이동 경로)가 있는지.
  bool get hasLocation => _points.isNotEmpty;

  int get catchTotal => catches.values.fold(0, (a, b) => a + b);
  bool get isInland => seaKm != null && seaKm! > inlandKm;

  /// 메모 화면에서 안 보이는 기록이 있는지(카운터 기록·이동 경로·머문 지점).
  bool get hasHidden => catchTotal > 0 || trackPoints > 0 || stays > 0;

  factory DayFileDigest.of(DayFile day) {
    final entries = day.entries;
    final catchTimes = <DateTime>[];
    final catches = <String, int>{};
    final points = <(double, double)>[];
    var memos = 0, photos = 0, videos = 0;
    for (final e in entries) {
      final sp = e.fishSpecies?.trim();
      if (e.quickCatch && sp != null && sp.isNotEmpty) {
        catches[sp] = (catches[sp] ?? 0) + 1;
        catchTimes.add(e.timestamp);
      } else if (!e.quickCatch) {
        memos++;
      }
      if (e.photoPath != null) photos++;
      if (e.videoPath != null) videos++;
      if (e.latitude != null && e.longitude != null) {
        points.add((e.latitude!, e.longitude!));
      }
    }
    String? address;
    for (final l in day.locationBlocks) {
      address ??= l.address;
      if (l.latitude != null && l.longitude != null) {
        points.add((l.latitude!, l.longitude!));
      }
    }
    final track = [...day.trackPoints]
      ..sort((a, b) => a.timestamp.compareTo(b.timestamp));
    var km = 0.0;
    for (var i = 0; i < track.length; i++) {
      points.add((track[i].lat, track[i].lng));
      if (i > 0) {
        km += distanceKm(
            track[i - 1].lat, track[i - 1].lng, track[i].lat, track[i].lng);
      }
    }
    for (final s in day.stayPoints) {
      points.add((s.lat, s.lng));
    }
    catchTimes.sort();
    final sorted = catches.keys.toList()
      ..sort((a, b) => catches[b]!.compareTo(catches[a]!));
    return DayFileDigest._(
      memos: memos,
      photos: photos,
      videos: videos,
      catches: {for (final k in sorted) k: catches[k]!},
      catchFrom: catchTimes.firstOrNull,
      catchTo: catchTimes.lastOrNull,
      trackPoints: track.length,
      trackKm: km,
      trackFrom: track.firstOrNull?.timestamp,
      trackTo: track.lastOrNull?.timestamp,
      stays: day.stayPoints.length,
      locations: day.locationBlocks.length,
      address: address,
      points: points,
    );
  }

  static String _hm(DateTime d) =>
      '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

  static String _km(double km) =>
      km < 10 ? km.toStringAsFixed(1) : km.round().toString();

  /// 메모 화면 아래에 흐리게 보여 줄 숨은 기록 한 줄. 없으면 null.
  String? get hiddenLine {
    if (!hasHidden) return null;
    return [
      if (catchTotal > 0) '🎣 카운터 $catchTotal개',
      if (trackPoints > 0) '🛰 경로 ${_km(trackKm)}km',
      if (trackPoints == 0 && stays > 0) '🛰 머문 지점 $stays곳',
    ].join(' · ');
  }

  /// 파일 내용 요약 줄(삭제 확인 창 등).
  List<String> get lines => [
        '📝 메모 $memos개'
            '${photos > 0 ? ' · 사진 $photos장' : ''}'
            '${videos > 0 ? ' · 영상 $videos개' : ''}',
        if (catchTotal > 0) ...[
          '🎣 카운터 $catchTotal개 (${_hm(catchFrom!)}~${_hm(catchTo!)})',
          '    ${catches.entries.map((e) => '${e.key} ${e.value}').join(' · ')}',
        ],
        if (trackPoints > 0)
          '🛰 이동 경로 $trackPoints지점 · 약 ${_km(trackKm)}km '
              '(${_hm(trackFrom!)}~${_hm(trackTo!)})',
        if (stays > 0) '⏸ 머문 지점 $stays곳',
        if (locations > 0)
          '📍 현장 정보 $locations개${address != null ? ' ($address)' : ''}',
        if (seaKm == 0) '🌊 바다 위 기록 포함',
        if (seaKm != null && seaKm! > 0) '🌊 해안선에서 약 ${_km(seaKm!)}km(육지)',
      ];
}

double distanceKm(double lat1, double lng1, double lat2, double lng2) {
  const r = 6371.0;
  final dLat = (lat2 - lat1) * math.pi / 180;
  final dLng = (lng2 - lng1) * math.pi / 180;
  final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
      math.cos(lat1 * math.pi / 180) *
          math.cos(lat2 * math.pi / 180) *
          math.sin(dLng / 2) *
          math.sin(dLng / 2);
  return r * 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
}
