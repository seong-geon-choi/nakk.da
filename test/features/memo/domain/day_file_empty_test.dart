import 'package:flutter_test/flutter_test.dart';
import 'package:nakkda/core/services/tracking_service.dart';
import 'package:nakkda/features/location/domain/models/location_status.dart';
import 'package:nakkda/features/memo/data/md_serializer.dart';
import 'package:nakkda/features/memo/domain/models/day_file.dart';
import 'package:nakkda/features/memo/domain/models/memo_entry.dart';
import 'package:nakkda/features/memo/domain/models/outing_info.dart';

void main() {
  final t = DateTime(2026, 12, 1, 9);
  DayFile day({
    List<dynamic> blocks = const [],
    List<TrackPoint> track = const [],
    List<StayPoint> stay = const [],
    OutingInfo? outing,
  }) =>
      DayFile(
        date: DateTime(2026, 12, 1),
        filePath: '/x/2026-12-01.md',
        blocks: blocks,
        trackPoints: track,
        stayPoints: stay,
        outing: outing,
      );

  test('아무것도 없으면 빈 기록', () {
    expect(day().hasNoRecords, isTrue);
  });

  test('현장 정보만 있어도 빈 기록', () {
    expect(day(blocks: [LocationStatus(timestamp: t)]).hasNoRecords, isTrue);
  });

  test('빈 출조정보는 빈 기록', () {
    expect(day(outing: const OutingInfo()).hasNoRecords, isTrue);
  });

  test('메모(카운트 포함)가 있으면 빈 기록 아님', () {
    expect(day(blocks: [MemoEntry(timestamp: t, text: '입질')]).hasNoRecords,
        isFalse);
    expect(
        day(blocks: [MemoEntry(timestamp: t, fishSpecies: '주꾸미')])
            .hasNoRecords,
        isFalse);
  });

  test('이동 경로·머문 지점이 있으면 빈 기록 아님', () {
    expect(day(track: [TrackPoint(lat: 36.4, lng: 126.5, timestamp: t)])
            .hasNoRecords,
        isFalse);
    expect(
        day(stay: [StayPoint(lat: 36.4, lng: 126.5, start: t, end: t)])
            .hasNoRecords,
        isFalse);
  });

  test('출조정보에 조과가 있으면 빈 기록 아님', () {
    expect(
        day(outing: const OutingInfo(catches: [CatchTally(species: '갑오징어')]))
            .hasNoRecords,
        isFalse);
  });

  test('recordPoints는 메모·현장 정보·경로 좌표를 모두 모은다', () {
    final d = day(
      blocks: [
        MemoEntry(timestamp: t, latitude: 37.5, longitude: 127.0, fishSpecies: '주꾸미'),
        MemoEntry(timestamp: t, text: '좌표 없음'),
        LocationStatus(timestamp: t, latitude: 37.6, longitude: 127.1),
      ],
      track: [TrackPoint(lat: 37.7, lng: 127.2, timestamp: t)],
    );
    expect(d.recordPoints.map((p) => p.lat).toList(), [37.5, 37.6, 37.7]);
  });

  group('hasOnlyStatusContent', () {
    test('제목·현장 정보·숨김 주석만 있으면 true', () {
      const md = '# 2026-11-30\n\n## 현황 (22:11)\n- 📍 충청남도 보령시\n'
          '- 🌡 기온: 7.5°C\n[//]: # (meta:gps=36.4,126.5;wx=0)\n'
          '[//]: # (tides:간조 05:00 194)\n---\n';
      expect(MdSerializer.hasOnlyStatusContent(md), isTrue);
      expect(MdSerializer.hasOnlyStatusContent('# 2026-11-29\n'), isTrue);
    });

    test('앱이 모르는 글이 있으면 false', () {
      expect(MdSerializer.hasOnlyStatusContent('# 2026-11-28\n\n## 08:15\n입질 시작\n'),
          isFalse);
      expect(MdSerializer.hasOnlyStatusContent('# 2026-11-28\n메모\n'), isFalse);
      expect(
          MdSerializer.hasOnlyStatusContent(
              '# 2026-11-28\n## 현황\n- 📍 보령\n\n### 08:15\n입질\n'),
          isFalse);
    });
  });
}
