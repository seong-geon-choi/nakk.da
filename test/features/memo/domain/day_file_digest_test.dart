import 'package:flutter_test/flutter_test.dart';
import 'package:nakkda/core/services/tracking_service.dart';
import 'package:nakkda/features/location/domain/models/location_status.dart';
import 'package:nakkda/features/memo/domain/day_file_digest.dart';
import 'package:nakkda/features/memo/domain/models/day_file.dart';
import 'package:nakkda/features/memo/domain/models/memo_entry.dart';

void main() {
  DateTime at(int h, int m) => DateTime(2026, 10, 22, h, m);
  DayFile day(List<dynamic> blocks,
          {List<TrackPoint> track = const [], List<StayPoint> stays = const []}) =>
      DayFile(
          date: DateTime(2026, 10, 22),
          filePath: '/x/2026-10-22.md',
          blocks: blocks,
          trackPoints: track,
          stayPoints: stays);

  // 서울 강동구(내륙)
  const seoulLat = 37.53, seoulLng = 127.12;

  test('카운터 기록만 있는 날: 메모 0, 카운터 어종별 수·시각 범위, 숨은 기록 줄', () {
    final d = DayFileDigest.of(day([
      for (var i = 0; i < 3; i++)
        MemoEntry(
            timestamp: at(7, 10 + i),
            latitude: seoulLat,
            longitude: seoulLng,
            fishSpecies: '주꾸미',
            quickCatch: true),
      MemoEntry(timestamp: at(15, 42), fishSpecies: '갑오징어', quickCatch: true),
    ]));
    expect(d.memos, 0);
    expect(d.catchTotal, 4);
    expect(d.catches.keys.first, '주꾸미');
    expect(d.lines, contains('🎣 카운터 4개 (07:10~15:42)'));
    expect(d.lines.any((l) => l.contains('주꾸미 3 · 갑오징어 1')), isTrue);
    expect(d.hiddenLine, '🎣 카운터 4개');
    expect(d.isInland, isTrue);
    expect(d.lines.any((l) => l.startsWith('🌊 해안선에서 약')), isTrue);
  });

  test('보이는 메모만 있으면 숨은 기록 줄 없음, 사진 수 셈', () {
    final d = DayFileDigest.of(day([
      MemoEntry(timestamp: at(9, 0), text: '출항'),
      MemoEntry(timestamp: at(9, 5), photoPath: '/p.jpg'),
      MemoEntry(timestamp: at(9, 6), fishSpecies: '광어'), // 직접 입력한 어종 메모
    ]));
    expect(d.memos, 3);
    expect(d.photos, 1);
    expect(d.hasHidden, isFalse);
    expect(d.hiddenLine, isNull);
    expect(d.seaKm, isNull);
  });

  test('이동 경로 거리·시각, 현장 정보 주소, 해안이면 내륙 아님', () {
    final d = DayFileDigest.of(day([
      LocationStatus(
          timestamp: at(6, 0),
          latitude: 36.4137,
          longitude: 126.5006,
          address: '충청남도 보령시'),
    ], track: [
      TrackPoint(lat: 36.40, lng: 126.50, timestamp: at(6, 5)),
      TrackPoint(lat: 36.41, lng: 126.50, timestamp: at(6, 30)),
    ]));
    expect(d.trackPoints, 2);
    expect(d.trackKm, closeTo(1.11, 0.02));
    expect(d.lines, contains('🛰 이동 경로 2지점 · 약 1.1km (06:05~06:30)'));
    expect(d.lines, contains('📍 현장 정보 1개 (충청남도 보령시)'));
    expect(d.isInland, isFalse);
    expect(d.lines, contains('🌊 바다 위 기록 포함'));
    expect(d.hiddenLine, '🛰 경로 1.1km');
  });
}
