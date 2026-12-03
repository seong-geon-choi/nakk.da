import 'dart:convert';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../domain/models/tide_station.dart';
import 'astro_calc.dart';
import 'tide_service.dart';
import 'tide_station_data.dart';

/// 물때 알림 설정(전체 켜기/끄기 + 만조·간조·일출·일몰 선택 + 몇 분 전).
class TideAlarmSettings {
  final bool enabled;
  final bool high;
  final bool low;
  final bool sunrise;
  final bool sunset;
  final int leadMin;

  static const leadOptions = [0, 10, 30, 60];

  const TideAlarmSettings({
    this.enabled = false,
    this.high = true,
    this.low = true,
    this.sunrise = false,
    this.sunset = false,
    this.leadMin = 30,
  });

  TideAlarmSettings copyWith({
    bool? enabled,
    bool? high,
    bool? low,
    bool? sunrise,
    bool? sunset,
    int? leadMin,
  }) =>
      TideAlarmSettings(
        enabled: enabled ?? this.enabled,
        high: high ?? this.high,
        low: low ?? this.low,
        sunrise: sunrise ?? this.sunrise,
        sunset: sunset ?? this.sunset,
        leadMin: leadMin ?? this.leadMin,
      );

  static Future<TideAlarmSettings> load() async {
    final p = await SharedPreferences.getInstance();
    const d = TideAlarmSettings();
    return TideAlarmSettings(
      enabled: p.getBool('tide_alarm_enabled') ?? d.enabled,
      high: p.getBool('tide_alarm_high') ?? d.high,
      low: p.getBool('tide_alarm_low') ?? d.low,
      sunrise: p.getBool('tide_alarm_sunrise') ?? d.sunrise,
      sunset: p.getBool('tide_alarm_sunset') ?? d.sunset,
      leadMin: p.getInt('tide_alarm_lead_min') ?? d.leadMin,
    );
  }

  Future<void> save() async {
    final p = await SharedPreferences.getInstance();
    await p.setBool('tide_alarm_enabled', enabled);
    await p.setBool('tide_alarm_high', high);
    await p.setBool('tide_alarm_low', low);
    await p.setBool('tide_alarm_sunrise', sunrise);
    await p.setBool('tide_alarm_sunset', sunset);
    await p.setInt('tide_alarm_lead_min', leadMin);
  }
}

/// 물때 달력·알림의 기준 관측소(달력 위에서 바꾸면 알림도 따라 바뀐다).
class TideStationPref {
  static const _key = 'tide_selected_station';

  /// 저장된 관측소. 없으면 [lat]/[lng]에서 가장 가까운 곳, 좌표도 없으면 인천.
  static Future<TideStation> load({double? lat, double? lng}) async {
    final p = await SharedPreferences.getInstance();
    final code = p.getString(_key);
    for (final s in kTideStations) {
      if (s.code == code) return s;
    }
    if (lat != null && lng != null) return nearest(lat, lng);
    return kTideStations.first;
  }

  static Future<void> save(TideStation station) async {
    final p = await SharedPreferences.getInstance();
    await p.setString(_key, station.code);
  }

  static TideStation nearest(double lat, double lng) {
    var best = kTideStations.first;
    var bestD = double.infinity;
    for (final s in kTideStations) {
      // 가까운 순 비교만 하면 되므로 평면 근사로 충분
      final dLat = s.latitude - lat;
      final dLng = (s.longitude - lng) * cos(lat * pi / 180);
      final d = dLat * dLat + dLng * dLng;
      if (d < bestD) {
        bestD = d;
        best = s;
      }
    }
    return best;
  }
}

/// 물때 알림 예약. 앞으로 [_days]일치 알림 목록을 만들어 네이티브(AlarmManager)에 넘긴다.
/// 네이티브는 목록을 저장해 두고 하나씩 울리며, 재부팅 뒤에도 이어 간다.
/// 목록은 앱을 열 때마다 새로 만든다(앱을 [_days]일 넘게 안 열면 알림이 끝난다).
class TideAlarmService {
  static const _channel = MethodChannel('nakkda/tide_alarm');
  static const _days = 30;

  static Future<void> reschedule({double? lat, double? lng}) async {
    try {
      final settings = await TideAlarmSettings.load();
      if (!settings.enabled ||
          !(settings.high || settings.low || settings.sunrise || settings.sunset)) {
        await _channel.invokeMethod('cancel');
        return;
      }
      final station = await TideStationPref.load(lat: lat, lng: lng);
      final items = await _buildItems(settings, station);
      await _channel.invokeMethod('schedule', {'items': jsonEncode(items)});
    } catch (_) {/* best-effort: 실패해도 앱 동작엔 영향 없음 */}
  }

  static Future<List<Map<String, dynamic>>> _buildItems(
    TideAlarmSettings s,
    TideStation station,
  ) async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final lead = Duration(minutes: s.leadMin);
    final items = <Map<String, dynamic>>[];

    void add(String kind, DateTime at, String detail) {
      final fire = at.subtract(lead);
      if (!fire.isAfter(now)) return;
      final when = s.leadMin == 0 ? '' : ' ${_leadLabel(s.leadMin)}';
      items.add({
        'at': fire.millisecondsSinceEpoch,
        'title': '$kind$when · ${station.name}',
        'text': detail,
      });
    }

    // 조석: 이번 달·다음 달(CDN 60일 창·월 파일, 없는 날은 알림 없음)
    if (s.high || s.low) {
      final service = TideService();
      final tides = <String, List<TideEvent>>{};
      for (var i = 0; i < 2; i++) {
        final m = DateTime(today.year, today.month + i);
        tides.addAll(await service.getMonthTides(station.code, m.year, m.month));
      }
      for (var d = 0; d < _days; d++) {
        final day = today.add(Duration(days: d));
        for (final e in tides[_ymd(day)] ?? const <TideEvent>[]) {
          final high = e.type == '만조';
          if (high ? !s.high : !s.low) continue;
          final parts = e.time.split(':');
          final h = int.tryParse(parts.first);
          final mi = parts.length > 1 ? int.tryParse(parts[1]) : null;
          if (h == null || mi == null) continue;
          final at = DateTime(day.year, day.month, day.day, h, mi);
          final lvl = e.level != null ? ' (${e.level}cm)' : '';
          add(e.type, at, '${e.type} ${e.time}$lvl · ${TideService.mulTaeOf(day)}');
        }
      }
    }

    // 일출·일몰: 관측소 좌표로 계산
    if (s.sunrise || s.sunset) {
      for (var d = 0; d < _days; d++) {
        final day = today.add(Duration(days: d));
        final rs = sunRiseSet(day, station.latitude, station.longitude);
        if (s.sunrise && rs.rise != null) {
          add('일출', rs.rise!, '일출 ${_hm(rs.rise!)}');
        }
        if (s.sunset && rs.set != null) {
          add('일몰', rs.set!, '일몰 ${_hm(rs.set!)}');
        }
      }
    }

    items.sort((a, b) => (a['at'] as int).compareTo(b['at'] as int));
    return items;
  }

  static String _leadLabel(int min) =>
      min >= 60 && min % 60 == 0 ? '${min ~/ 60}시간 전' : '$min분 전';

  static String leadOptionLabel(int min) => min == 0 ? '정각' : _leadLabel(min);

  static String _ymd(DateTime d) =>
      '${d.year}${d.month.toString().padLeft(2, '0')}${d.day.toString().padLeft(2, '0')}';

  static String _hm(DateTime d) =>
      '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}
