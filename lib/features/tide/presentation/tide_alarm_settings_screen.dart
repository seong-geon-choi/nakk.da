import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../location/presentation/location_provider.dart';
import '../data/tide_alarm_service.dart';
import '../domain/models/tide_station.dart';
import 'station_picker.dart';

/// 설정 › 물때 알림: 전체 켜기/끄기 + 만조·간조·일출·일몰 선택 + 몇 분 전 + 기준 관측소.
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
  }

  Future<void> _apply(TideAlarmSettings s) async {
    setState(() => _s = s);
    await s.save();
    await _reschedule();
  }

  Future<void> _reschedule() async {
    final loc = ref.read(locationProvider.notifier).cached;
    await TideAlarmService.reschedule(lat: loc?.latitude, lng: loc?.longitude);
  }

  Future<void> _toggle(bool on) async {
    if (on && !await Permission.notification.isGranted) {
      final r = await Permission.notification.request();
      if (!r.isGranted && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('알림 권한이 없어 물때 알림을 보낼 수 없습니다. 설정에서 알림을 허용해 주세요.')));
      }
    }
    await _apply(_s!.copyWith(enabled: on));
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
                  SwitchListTile(
                    secondary: const Icon(Icons.notifications_active_outlined),
                    title: const Text('물때 알림'),
                    subtitle: const Text('선택한 관측소의 만조·간조, 일출·일몰 전에 알림'),
                    value: s.enabled,
                    onChanged: _toggle,
                  ),
                  const Divider(height: 1),
                  CheckboxListTile(
                    title: const Text('만조'),
                    value: s.high,
                    onChanged: s.enabled
                        ? (v) => _apply(s.copyWith(high: v ?? false))
                        : null,
                  ),
                  CheckboxListTile(
                    title: const Text('간조'),
                    value: s.low,
                    onChanged: s.enabled
                        ? (v) => _apply(s.copyWith(low: v ?? false))
                        : null,
                  ),
                  CheckboxListTile(
                    title: const Text('일출'),
                    value: s.sunrise,
                    onChanged: s.enabled
                        ? (v) => _apply(s.copyWith(sunrise: v ?? false))
                        : null,
                  ),
                  CheckboxListTile(
                    title: const Text('일몰'),
                    value: s.sunset,
                    onChanged: s.enabled
                        ? (v) => _apply(s.copyWith(sunset: v ?? false))
                        : null,
                  ),
                  const Divider(height: 1),
                  ListTile(
                    enabled: s.enabled,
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
                      onChanged: s.enabled
                          ? (v) {
                              if (v != null) _apply(s.copyWith(leadMin: v));
                            }
                          : null,
                    ),
                  ),
                  ListTile(
                    enabled: s.enabled,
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
                    onTap: s.enabled ? _changeStation : null,
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                    child: Text(
                      '앞으로 30일치 알림을 예약하고, 앱을 열 때마다 새로 맞춥니다. '
                      '절전 상태에서는 알림이 몇 분 늦을 수 있습니다.',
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
