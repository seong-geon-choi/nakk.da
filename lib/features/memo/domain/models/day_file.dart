import '../../../location/domain/models/location_status.dart';
import '../../../../core/services/tracking_service.dart';
import 'memo_entry.dart';
import 'outing_info.dart';

class DayFile {
  final DateTime date;
  final String filePath;
  final List<dynamic> blocks; // MemoEntry | LocationStatus 순서 유지
  final List<TrackPoint> trackPoints;
  final List<StayPoint> stayPoints; // 자동 감지된 체류지점
  final OutingInfo? outing; // 하루 단위 출조 정보(태클·조과)

  const DayFile({
    required this.date,
    required this.filePath,
    required this.blocks,
    this.trackPoints = const [],
    this.stayPoints = const [],
    this.outing,
  });

  List<MemoEntry> get entries =>
      blocks.whereType<MemoEntry>().toList();

  List<LocationStatus> get locationBlocks =>
      blocks.whereType<LocationStatus>().toList();

  /// 이날 기록된 위치들(메모·카운트 좌표, 현장 정보 좌표, 이동 경로·머문 지점).
  Iterable<({double lat, double lng})> get recordPoints sync* {
    for (final e in entries) {
      if (e.latitude != null && e.longitude != null) {
        yield (lat: e.latitude!, lng: e.longitude!);
      }
    }
    for (final l in locationBlocks) {
      if (l.latitude != null && l.longitude != null) {
        yield (lat: l.latitude!, lng: l.longitude!);
      }
    }
    for (final p in trackPoints) {
      yield (lat: p.lat, lng: p.lng);
    }
    for (final p in stayPoints) {
      yield (lat: p.lat, lng: p.lng);
    }
  }

  /// 메모·카운트·사진, 이동 경로, 출조정보가 하나도 없는 날('빈 기록 정리' 대상).
  /// 현장 정보(날씨·물때 카드)만 있는 날도 여기에 든다.
  bool get hasNoRecords =>
      entries.isEmpty &&
      trackPoints.isEmpty &&
      stayPoints.isEmpty &&
      (outing == null || outing!.isEmpty);
}
