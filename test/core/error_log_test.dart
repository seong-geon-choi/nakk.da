import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nakkda/core/services/error_log.dart';
import 'package:nakkda/features/settings/presentation/settings_screen.dart';

void main() {
  test('기록 한 건은 시각·위치·오류와 스택 앞 8줄', () {
    final st = StackTrace.fromString(List.generate(12, (i) => '#$i f$i').join('\n'));
    final e = formatEntry(DateTime(2026, 12, 16, 9, 5, 7), 'backup', 'Boom', st);
    expect(e.startsWith('[2026-12-16T09:05:07] (backup) Boom\n'), isTrue);
    expect('\n'.allMatches(e).length, 9); // 머리 1 + 스택 8
  });

  test('너무 길면 뒤쪽 기록만 온전히 남긴다', () {
    final log = List.generate(50, (i) => '[t$i] e$i\n    s\n').join();
    final cut = trimLog(log, 200);
    expect(cut.length, lessThanOrEqualTo(100));
    expect(cut.startsWith('['), isTrue);
    expect(cut.endsWith('[t49] e49\n    s\n'), isTrue);
    expect(trimLog('짧음', 200), '짧음');
  });

  test('파일에 쌓고 읽고 지운다', () async {
    final dir = await Directory.systemTemp.createTemp('errlog');
    ErrorLog.instance.dirOverride = dir;
    await ErrorLog.instance.clear();
    ErrorLog.instance.record(StateError('a'), null, where: 'x');
    ErrorLog.instance.record(StateError('b'), null);
    final text = await ErrorLog.instance.read();
    expect(text, contains('(x) Bad state: a'));
    expect(text, contains('Bad state: b'));
    await ErrorLog.instance.clear();
    expect(await ErrorLog.instance.read(), '');
    await dir.delete(recursive: true);
  });

  test('문제 신고 본문에 버전·기기·기록(없으면 안내)', () {
    final b = buildProblemReportBody(version: '3.17.0', device: 'SM-S918N', log: '');
    expect(b, contains('버전: 3.17.0'));
    expect(b, contains('기기: SM-S918N'));
    expect(b, contains('(기록된 오류 없음)'));
  });
}
