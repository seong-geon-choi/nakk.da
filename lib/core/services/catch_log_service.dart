import 'app_channels.dart';
import 'error_log.dart';

/// 조과 기록(알림/잠금화면 카운터)의 Flutter 측 래퍼.
/// 기록은 네이티브가 MD 파일을 **직접** 추가/삭제하므로(캐시·flush 없음),
/// Flutter는 세션 제어와 설정 동기화(어종·저장경로)만 담당한다. 트래킹과 동일 채널.
class CatchLogService {
  static const _channel = AppChannels.tracking;

  Future<void> startCatchSession(List<String> species) async {
    try {
      await _channel.invokeMethod('startCatchSession', {'species': species});
    } catch (e, st) {
      ErrorLog.instance.record(e, st, where: 'counter');
    }
  }

  Future<void> stopCatchSession() async {
    try {
      await _channel.invokeMethod('stopCatchSession');
    } catch (e, st) {
      ErrorLog.instance.record(e, st, where: 'counter');
    }
  }

  /// 카운터/알림이 쓸 어종 목록 + 저장 경로를 네이티브에 동기화.
  /// (네이티브가 그 경로의 그날 MD 파일을 직접 읽고/쓴다.)
  Future<void> syncConfig(List<String> species, String savePath) async {
    try {
      await _channel.invokeMethod(
          'catchSyncConfig', {'species': species, 'savePath': savePath});
    } catch (e, st) {
      ErrorLog.instance.record(e, st, where: 'counter');
    }
  }

  /// 그날(yyyy-MM-dd) 메모의 카운터 기록(🎣)과 조과 요약을 모두 지운다(직접 쓴 글·사진은 남김).
  Future<void> clearCatches(String date) async {
    try {
      await _channel.invokeMethod('clearCatches', {'date': date});
    } catch (e, st) {
      ErrorLog.instance.record(e, st, where: 'counter');
    }
  }

  /// 그날(yyyy-MM-dd) 메모에 낚시 종료 때와 같은 '🏁 조과 요약'을 넣는다(기존 요약은 교체).
  /// 조과가 없거나 실패하면 false.
  Future<bool> writeCatchSummary(String date) async {
    try {
      return await _channel.invokeMethod<bool>('writeCatchSummary', {'date': date}) ??
          false;
    } catch (e, st) {
      ErrorLog.instance.record(e, st, where: 'counter');
      return false;
    }
  }

  Future<bool> isCatchSession() async {
    try {
      return await _channel.invokeMethod<bool>('isCatchSession') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// 오늘 조위 극값(만조/간조)을 네이티브에 저장(워치 그래프 배경용).
  /// [points] = [{'t': 'HH:mm', 'l': 조위cm(int)}]. 네이티브가 그날 날짜와 함께 보관하고
  /// 워치가 그래프를 요청할 때 시간당 조과와 함께 push한다. best-effort(실패는 무시).
  Future<void> pushTideToday(List<Map<String, dynamic>> points) async {
    try {
      await _channel.invokeMethod('catchPushTide', {'points': points});
    } catch (_) {}
  }

  /// 잠금화면 카운터 화면(CatchCounterActivity)을 직접 띄운다.
  Future<void> openCounter() async {
    try {
      await _channel.invokeMethod('openCatchCounter');
    } catch (_) {}
  }

  /// 홈화면에 '조과 카운터' 고정 바로가기 추가를 요청한다(시스템 확인 대화상자).
  /// 지원/수락되면 true. (사용자 최종 확인 여부는 비동기라 알 수 없음)
  Future<bool> createCounterShortcut() async {
    try {
      return await _channel.invokeMethod<bool>('createCounterShortcut') ?? false;
    } catch (_) {
      return false;
    }
  }
}
