import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../location/presentation/location_provider.dart';
import '../data/astro_calc.dart';
import '../data/tide_alarm_service.dart';
import '../data/tide_service.dart';
import '../domain/models/tide_station.dart';
import 'station_picker.dart';
import '../../../core/utils/date_formatter.dart';
import '../../../core/widgets/confirm_dialog.dart';

/// 설정 › 물때 알림 상세: 만조·간조·일출·일몰 선택 + 몇 분 전 + 기준 관측소.
/// 전체 켜기/끄기는 설정 화면의 메뉴 옆 스위치에서 한다.
class TideAlarmSettingsScreen extends ConsumerStatefulWidget {
  const TideAlarmSettingsScreen({super.key});

  @override
  ConsumerState<TideAlarmSettingsScreen> createState() =>
      _TideAlarmSettingsScreenState();
}

class _TideAlarmSettingsScreenState
    extends ConsumerState<TideAlarmSettingsScreen> {
  TideAlarmSettings? _s;
  TideStation? _station;
  // 기준 관측소의 오늘 시각(체크 항목 옆 괄호 표시): 만조·간조·일출·일몰
  String? _highTimes, _lowTimes, _sunrise, _sunset;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final loc = ref.read(locationProvider.notifier).cached;
    final s = await TideAlarmSettings.load();
    final st =
        await TideStationPref.load(lat: loc?.latitude, lng: loc?.longitude);
    if (!mounted) return;
    setState(() {
      _s = s;
      _station = st;
    });
    _loadTimes(st);
  }

  /// 오늘 그 관측소의 만조·간조(CDN에 있을 때)와 일출·일몰 시각을 읽어 둔다.
  Future<void> _loadTimes(TideStation st) async {
    final now = DateTime.now();
    final key =
        '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}';
    final rs = sunRiseSet(now, st.latitude, st.longitude);
    String hm(DateTime? d) => d == null
        ? '-'
        : DateFormatter.toTimeString(d);
    setState(() {
      _sunrise = hm(rs.rise);
      _sunset = hm(rs.set);
      _highTimes = null;
      _lowTimes = null;
    });
    final month = await TideService().getMonthTides(st.code, now.year, now.month);
    final evs = month[key] ?? const <TideEvent>[];
    String join(String type) {
      final t = [for (final e in evs) if (e.type == type) e.time];
      return t.isEmpty ? '-' : t.join(', ');
    }

    if (!mounted || _station?.code != st.code) return;
    setState(() {
      _highTimes = join('만조');
      _lowTimes = join('간조');
    });
  }

  // 체크 항목 제목: '만조 (05:12, 17:40)'처럼 오늘 시각을 괄호로
  Widget _title(String label, String? times) => Text.rich(TextSpan(
        text: label,
        children: [
          if (times != null)
            TextSpan(
              text: '  ($times)',
              style: TextStyle(
                  fontSize: 13,
                  color: Theme.of(context)
                      .colorScheme
                      .onSurface
                      .withValues(alpha: 0.6)),
            ),
        ],
      ));

  Future<void> _apply(TideAlarmSettings s) async {
    setState(() => _s = s);
    await s.save();
    await _reschedule();
    if (s.enabled) await _checkFullScreen();
  }

  bool _fullScreenAsked = false; // 이 화면에서 한 번만 묻는다

  /// 전체 화면 알림이 꺼져 있으면 허용 화면으로 안내(안 해도 일반 알림으로는 울림).
  Future<void> _checkFullScreen() async {
    if (_fullScreenAsked || await TideAlarmService.canFullScreen()) return;
    _fullScreenAsked = true;
    if (!mounted) return;
    final go = await ConfirmDialog.show(
      context,
      title: '전체 화면 알림 허용',
      content: '물때 알림을 잠금 화면에서도 알람처럼 크게 띄우려면 '
          "'전체 화면 알림' 허용이 필요합니다. 허용하지 않으면 일반 알림으로만 표시됩니다.",
      confirmLabel: '설정 열기',
      cancelLabel: '나중에',
    );
    if (go) await TideAlarmService.openFullScreenSettings();
  }

  Future<void> _test() async {
    await _checkFullScreen();
    await TideAlarmService.test();
  }

  Future<void> _reschedule() async {
    final loc = ref.read(locationProvider.notifier).cached;
    await TideAlarmService.reschedule(
        lat: loc?.latitude, lng: loc?.longitude, restart: true);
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
    setState(() => _station = picked);
    _loadTimes(picked);
    await _reschedule();
  }

  @override
  Widget build(BuildContext context) {
    final s = _s;
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('물때 알림')),
      body: s == null
          ? const Center(child: CircularProgressIndicator())
          : SafeArea(
              top: false,
              child: ListView(
                children: [
                  ListTile(
                    leading: Icon(Icons.info_outline, color: cs.primary),
                    title: const Text(
                      '물때 알림은 켜거나 설정을 바꾼 때부터 24시간 뒤 자동으로 꺼집니다.',
                      style: TextStyle(fontSize: 13),
                    ),
                  ),
                  const Divider(height: 1),
                  CheckboxListTile(
                    title: _title('만조', _highTimes),
                    value: s.high,
                    onChanged: (v) => _apply(s.copyWith(high: v ?? false)),
                  ),
                  CheckboxListTile(
                    title: _title('간조', _lowTimes),
                    value: s.low,
                    onChanged: (v) => _apply(s.copyWith(low: v ?? false)),
                  ),
                  CheckboxListTile(
                    title: _title('일출', _sunrise),
                    value: s.sunrise,
                    onChanged: (v) => _apply(s.copyWith(sunrise: v ?? false)),
                  ),
                  CheckboxListTile(
                    title: _title('일몰', _sunset),
                    value: s.sunset,
                    onChanged: (v) => _apply(s.copyWith(sunset: v ?? false)),
                  ),
                  const Divider(height: 1),
                  ListTile(
                    leading: const Icon(Icons.timer_outlined),
                    title: const Text('알림 시각'),
                    trailing: DropdownButton<int>(
                      value: s.leadMin,
                      underline: const SizedBox.shrink(),
                      items: [
                        for (final m in TideAlarmSettings.leadOptions)
                          DropdownMenuItem(
                            value: m,
                            child: Text(TideAlarmService.leadOptionLabel(m)),
                          ),
                      ],
                      onChanged: (v) {
                        if (v != null) _apply(s.copyWith(leadMin: v));
                      },
                    ),
                  ),
                  ListTile(
                    leading: const Icon(Icons.place_outlined),
                    title: const Text('기준 관측소'),
                    subtitle: const Text('물때 달력 위에서 바꿔도 같이 바뀝니다'),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(_station?.name ?? '-'),
                        const Icon(Icons.chevron_right),
                      ],
                    ),
                    onTap: _changeStation,
                  ),
                  ListTile(
                    leading: const Icon(Icons.notifications_active_outlined),
                    title: const Text('알림 시험'),
                    subtitle: const Text('실제 알림처럼 지금 한 번 울립니다'),
                    onTap: _test,
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                    child: Text(
                      '괄호 안은 기준 관측소의 오늘 시각입니다. 출조할 때마다 다시 켜 주세요. '
                      '절전 상태에서는 알림이 몇 분 늦을 수 있습니다. '
                      '알림은 휴대폰 소리 모드를 따라 알람음(진동 모드면 진동)이 '
                      '끄기를 누르거나 1분이 지날 때까지 반복됩니다.',
                      style: TextStyle(
                          fontSize: 12,
                          color: cs.onSurface.withValues(alpha: 0.6)),
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}
