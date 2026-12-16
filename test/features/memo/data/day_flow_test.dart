import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nakkda/core/services/tracking_service.dart';
import 'package:nakkda/features/memo/data/memo_repository_impl.dart';
import 'package:nakkda/features/memo/domain/models/memo_entry.dart';
import 'package:nakkda/features/memo/domain/models/outing_info.dart';

/// '하루 낚시' 핵심 흐름: 메모 추가 → 경로 → 조과 → 수정 → 삭제를 실제 파일로 확인.
void main() {
  late Directory dir;
  final repo = MemoRepositoryImpl();
  final day = DateTime(2026, 12, 1);
  MemoEntry memo(int h, String text) =>
      MemoEntry(timestamp: DateTime(2026, 12, 1, h), text: text);

  setUp(() async => dir = await Directory.systemTemp.createTemp('dayflow'));
  tearDown(() async => dir.delete(recursive: true));

  test('하루 기록이 저장·수정·삭제 후에도 다른 내용을 잃지 않는다', () async {
    final path = dir.path;
    await repo.appendEntry(day, memo(6, '출항'), path);
    await repo.appendEntry(day, memo(7, '첫 입질'), path);
    await repo.appendTrackPoints(day, [
      TrackPoint(lat: 34.5, lng: 126.5, timestamp: DateTime(2026, 12, 1, 6)),
      TrackPoint(lat: 34.6, lng: 126.6, timestamp: DateTime(2026, 12, 1, 7)),
    ], path);
    await repo.saveOuting(
        day, const OutingInfo(catches: [CatchTally(species: '주꾸미', count: 12)]), path);

    var f = (await repo.loadDayFile(day, path))!;
    expect(f.blocks.whereType<MemoEntry>().map((e) => e.text), ['출항', '첫 입질']);
    expect(f.trackPoints.length, 2);
    expect(f.outing?.catches.single.count, 12);

    final idx = f.blocks.indexWhere((b) => b is MemoEntry && b.text == '첫 입질');
    await repo.replaceBlock(day, idx, memo(7, '첫 입질 (수정)'), path);
    final first = f.blocks.indexWhere((b) => b is MemoEntry && b.text == '출항');
    await repo.removeBlock(day, first, path);

    f = (await repo.loadDayFile(day, path))!;
    expect(f.blocks.whereType<MemoEntry>().map((e) => e.text), ['첫 입질 (수정)']);
    expect(f.trackPoints.length, 2, reason: '메모를 고쳐도 경로는 남아야 한다');
    expect(f.outing?.catches.single.species, '주꾸미');
  });

  test('동시에 여러 메모를 추가해도 하나도 잃지 않는다', () async {
    await Future.wait(
        [for (var i = 0; i < 20; i++) repo.appendEntry(day, memo(i % 24, 'm$i'), dir.path)]);
    final f = (await repo.loadDayFile(day, dir.path))!;
    expect(f.blocks.whereType<MemoEntry>().length, 20);
  });
}
