import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// 앱 오류를 기기 안 파일에 쌓아 두는 기록장.
///
/// 외부 서버로 보내지 않는다. 사용자가 설정 › '문제 보내기'를 누를 때만
/// 메일 본문에 붙어 나간다. 파일이 [maxBytes]를 넘으면 앞쪽 절반을 버린다.
class ErrorLog {
  ErrorLog._();
  static final ErrorLog instance = ErrorLog._();

  static const maxBytes = 64 * 1024;
  static const _fileName = 'error_log.txt';

  /// 테스트에서 저장 폴더를 바꿀 때만 쓴다.
  @visibleForTesting
  Directory? dirOverride;

  Future<void> _pending = Future.value();

  Future<File> _file() async {
    final dir = dirOverride ?? await getApplicationSupportDirectory();
    return File('${dir.path}/$_fileName');
  }

  /// 처리되지 않은 Flutter·비동기 오류를 기록하도록 연결한다(기존 처리는 그대로 둔다).
  static void install() {
    final prevFlutter = FlutterError.onError;
    FlutterError.onError = (details) {
      instance.record(details.exception, details.stack,
          where: details.library ?? 'flutter');
      (prevFlutter ?? FlutterError.presentError)(details);
    };
    final prevPlatform = PlatformDispatcher.instance.onError;
    PlatformDispatcher.instance.onError = (error, stack) {
      instance.record(error, stack, where: 'async');
      return prevPlatform?.call(error, stack) ?? false;
    };
  }

  /// 오류 한 건을 기록한다. [where]는 어디서 났는지(예: 'backup').
  /// 기록 자체가 실패해도 앱 동작에는 영향을 주지 않는다.
  void record(Object error, StackTrace? stack, {String where = ''}) {
    final entry = formatEntry(DateTime.now(), where, error, stack);
    debugPrint(entry);
    _pending = _pending.then((_) => _append(entry)).catchError((_) {});
  }

  Future<void> _append(String entry) async {
    final f = await _file();
    var text = await f.exists() ? await f.readAsString() : '';
    text = trimLog(text + entry, maxBytes);
    await f.writeAsString(text, flush: true);
  }

  /// 쌓인 기록 전체(없으면 빈 문자열).
  Future<String> read() async {
    await _pending;
    final f = await _file();
    return await f.exists() ? f.readAsString() : '';
  }

  Future<void> clear() async {
    await _pending;
    final f = await _file();
    if (await f.exists()) await f.delete();
  }
}

/// 기록 한 건의 문자열. 스택은 앞 8줄만 남긴다.
@visibleForTesting
String formatEntry(DateTime at, String where, Object error, StackTrace? stack) {
  final head = '[${at.toIso8601String().substring(0, 19)}]'
      '${where.isEmpty ? '' : ' ($where)'} $error';
  final lines = (stack?.toString() ?? '')
      .split('\n')
      .where((l) => l.trim().isNotEmpty)
      .take(8)
      .map((l) => '    $l');
  return '${[head, ...lines].join('\n')}\n';
}

/// [text]가 [max]자를 넘으면 뒤쪽 절반만 남긴다(넘을 때마다 줄이지 않도록 여유를 둠).
@visibleForTesting
String trimLog(String text, int max) =>
    text.length <= max ? text : tailEntries(text, max ~/ 2);

/// [text]의 마지막 [maxChars]자 안에 온전히 들어가는 기록들만 돌려준다.
String tailEntries(String text, int maxChars) {
  if (text.length <= maxChars) return text;
  final cut = text.substring(text.length - maxChars);
  final i = cut.indexOf('\n[');
  return i >= 0 ? cut.substring(i + 1) : cut;
}
