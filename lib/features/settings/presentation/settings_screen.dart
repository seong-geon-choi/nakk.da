import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:url_launcher/url_launcher.dart';
import 'settings_provider.dart';
import '../../backup/presentation/backup_provider.dart';
import 'watermark_settings_screen.dart';
import 'watch_settings_screen.dart';
import '../../map/presentation/map_screen.dart';
import '../../species_ai/presentation/species_test_screen.dart';
import '../../permission/presentation/permission_provider.dart';
import '../../permission/presentation/location_disclosure.dart';
import '../../file_list/presentation/file_list_provider.dart';
import '../../file_list/domain/models/file_summary.dart';
import '../../memo/presentation/memo_editor_screen.dart';
import '../../../core/services/saf_service.dart';
import '../../memo/data/md_serializer.dart';
import '../../tide/data/tide_station_data.dart';
import '../../memo/presentation/memo_provider.dart';
import '../../../core/constants/api_keys.dart';
import '../../../core/utils/media_scanner.dart';
import '../../../core/services/tracking_service.dart';
import '../../../core/services/bt_remote_service.dart';
import '../../../core/services/catch_log_service.dart';
import '../../../core/services/video_tools.dart';
import '../../../core/widgets/ad_banner_slot.dart';
import '../../permission/presentation/permission_center.dart';
import '../../location/presentation/location_provider.dart';
import '../../tide/data/tide_alarm_service.dart';
import '../../tide/presentation/tide_alarm_settings_screen.dart';
import '../../permission/presentation/permission_items.dart';

/// 사용 설명서(GitHub Pages, 저장소 docs/).
const _kManualUrl = 'https://seong-geon-choi.github.io/nakk.da/';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen>
    with WidgetsBindingObserver {
  // 블루투스 버튼 연동 / 조과 효과(음성) 사용여부 — 메뉴명 옆 스위치용(BtRemoteService 기반).
  bool _btEnabled = false;
  bool _mediaOffWithWatch = true; // 워치 앱 연결 시 블루투스 버튼 연동(미디어 세션) 끄기
  bool _soundEnabled = false;
  bool _tideAlarmOn = false; // 물때 알림 전체 켜기/끄기(메뉴 옆 스위치)
  DateTime? _tideAlarmUntil; // 켠(바꾼) 때부터 24시간 — 끝나는 시각
  // 동영상 모드(일반/블랙박스)와 블랙박스 저장 길이(분) — 네이티브 설정(워치와 동기화).
  bool _blackbox = false;
  int _bbMinutes = 2;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadToggleStates();
  }

  /// 물때 알림 전체 켜기/끄기. 켤 때 알림 권한이 없으면 요청한다.
  Future<void> _setTideAlarm(bool on) async {
    if (on && !await Permission.notification.isGranted) {
      final r = await Permission.notification.request();
      if (!r.isGranted && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('알림 권한이 없어 물때 알림을 보낼 수 없습니다. 설정에서 알림을 허용해 주세요.'),
          ),
        );
      }
    }
    final s = await TideAlarmSettings.load();
    await s.copyWith(enabled: on).save();
    if (mounted) setState(() => _tideAlarmOn = on);
    final loc = ref.read(locationProvider.notifier).cached;
    await TideAlarmService.reschedule(
      lat: loc?.latitude,
      lng: loc?.longitude,
      restart: true,
    );
    final until = await TideAlarmService.activeUntil();
    if (mounted) setState(() => _tideAlarmUntil = until);
  }

  Future<void> _loadToggleStates() async {
    final bt = await BtRemoteService.getEnabled();
    final mediaOff = await BtRemoteService.getMediaOffWithWatch();
    final snd = await BtRemoteService.getSoundEnabled();
    final video = await VideoTools.settings();
    final tideUntil = await TideAlarmService.activeUntil(); // 24시간 지났으면 꺼짐
    if (!mounted) return;
    setState(() {
      _tideAlarmOn = tideUntil != null;
      _tideAlarmUntil = tideUntil;
      _btEnabled = bt;
      _mediaOffWithWatch = mediaOff;
      _soundEnabled = snd;
      _blackbox = video.blackbox;
      _bbMinutes = video.minutes;
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      ref.invalidate(permissionStatusProvider);
      _loadToggleStates();
    }
  }

  @override
  Widget build(BuildContext context) {
    final settingsAsync = ref.watch(settingsProvider);
    final permAsync = ref.watch(permissionStatusProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('설정'),
      ),
      // 하단 고정 배너(목록·통계와 동일). 하위 설정 화면에는 두지 않는다.
      bottomNavigationBar: const AdBannerSlot(AdPlacement.settings),
      body: settingsAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('오류: $e')),
        data: (settings) => ListTileTheme(
          data: _subtitleTheme(context),
          child: ListView(
          padding: EdgeInsets.only(bottom: MediaQuery.of(context).padding.bottom),
          children: [
            // ── 사진 워터마크 섹션 ───────────────────────
            const _SectionHeader(label: '사진 워터마크'),
            ListTile(
              leading: const Icon(Icons.water_drop),
              title: const Text('워터마크 설정'),
              subtitle: Text(settings.watermark.enabled ? '활성화됨' : '비활성화됨'),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => const WatermarkSettingsScreen(),
                ),
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Switch(
                    value: settings.watermark.enabled,
                    onChanged: (v) => ref
                        .read(settingsProvider.notifier)
                        .updateWatermark(settings.watermark.copyWith(enabled: v)),
                  ),
                  const Icon(Icons.chevron_right),
                ],
              ),
            ),

            // ── 동영상 섹션 ──────────────────────────
            const _SectionHeader(label: '동영상'),
            ListTile(
              leading: const Icon(Icons.videocam_outlined),
              title: const Text('동영상 모드'),
              subtitle: Text(_blackbox
                  ? '블랙박스 · 저장 버튼을 누르면 최근 $_bbMinutes분 저장(녹화는 계속)'
                  : '동영상 · 블랙박스 모드로 바꾸면 녹화를 계속하다 최근 영상만 저장할 수 있습니다'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () async {
                await Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const _VideoModeSubScreen()),
                );
                _loadToggleStates(); // 하위 화면에서 바꾼 값 반영
              },
            ),

            // ── 빠른 실행 섹션 ──────────────────────
            const _SectionHeader(label: '빠른 실행'),
            ListTile(
              leading: const Icon(Icons.flash_on_outlined),
              title: const Text('실행 방법'),
              subtitle: Text(_quickLaunchModeLabel(settings.quickLaunchMode)),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const _QuickLaunchSubScreen()),
              ),
            ),

            // ── 위치 트래킹 섹션 ──────────────────────────
            const _SectionHeader(label: '위치 트래킹'),
            ListTile(
              leading: const Icon(Icons.route_outlined),
              title: const Text('경로 기록'),
              subtitle: Text(
                  '정지·조업 ${settings.trackingIntervalMeters}m · 이동 속도가 빠를수록 간격 자동 확대'),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Switch(
                    value: settings.showTrackingButton,
                    onChanged: (v) => ref
                        .read(settingsProvider.notifier)
                        .updateShowTrackingButton(v),
                  ),
                  const Icon(Icons.chevron_right),
                ],
              ),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const _TrackingIntervalSubScreen()),
              ),
            ),

            // ── 권한 섹션 ─────────────────────────────
            const _SectionHeader(label: '권한'),
            permAsync.when(
              loading: () => const ListTile(
                leading: Icon(Icons.security_outlined),
                title: Text('권한 설정'),
                subtitle: Text('확인 중...'),
              ),
              error: (_, _) => const ListTile(
                leading: Icon(Icons.security_outlined),
                title: Text('권한 설정'),
              ),
              data: (statuses) {
                // 표시 항목 기준(사진/동영상 묶음, 위치는 사용 중 기준)으로 집계 →
                // 권한 점검 화면의 필수 목록과 개수가 일치한다.
                final total = kRequiredPermissionItems.length;
                final granted = kRequiredPermissionItems
                    .where((it) => it.permissions
                        .every((p) => statuses[p]?.isGranted ?? false))
                    .length;
                final allGranted = granted == total;
                return ListTile(
                  leading: Icon(
                    Icons.security_outlined,
                    color: allGranted ? null : Colors.orange,
                  ),
                  title: const Text('권한 점검'),
                  subtitle: Text('$granted / $total 허용됨'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(
                        builder: (_) => const PermissionCenterScreen()),
                  ),
                );
              },
            ),

            // ── 백업 섹션 ─────────────────────────────
            const _SectionHeader(label: '백업 및 동기화'),
            ListTile(
              leading: const Icon(Icons.backup_outlined),
              title: const Text('구글 드라이브 동기화'),
              subtitle: const Text('Wi-Fi 연결 시 메모를 드라이브에 자동 백업합니다'),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Switch(
                    value: ref.watch(backupProvider).valueOrNull?.enabled ?? false,
                    onChanged: (v) async {
                      if (v) {
                        final result = await ref
                            .read(backupProvider.notifier)
                            .enableBackup();
                        if (!result.ok && context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                                content:
                                    Text('구글 로그인 실패: ${result.error}')),
                          );
                        }
                      } else {
                        await ref.read(backupProvider.notifier).disableBackup();
                      }
                    },
                  ),
                  const Icon(Icons.chevron_right),
                ],
              ),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const _BackupSubScreen()),
              ),
            ),

            // ── 고급 섹션 ─────────────────────────────
            // (저장 위치 변경은 '권한 점검' 화면으로 이동)
            const _SectionHeader(label: '고급'),
            ListTile(
              leading: const Icon(Icons.edit_document),
              title: const Text('메모 원본 수정하기'),
              subtitle: const Text('마크다운 파일을 직접 편집합니다'),
              onTap: () => _openMemoEditor(context, ref),
            ),
            ListTile(
              leading: const Icon(Icons.photo_outlined),
              title: const Text('미사용 사진 정리'),
              subtitle: const Text('메모에 포함되지 않은 복사 사진을 삭제합니다'),
              onTap: () => _cleanUnusedPhotos(context, ref),
            ),
            ListTile(
              leading: const Icon(Icons.cleaning_services_outlined),
              title: const Text('빈 기록 정리'),
              subtitle: const Text('메모·카운트·이동 경로가 없는 날의 기록 파일을 삭제합니다'),
              onTap: () => _cleanEmptyDays(context, ref),
            ),

            // ── 조과 카운터 섹션 ─────────────────────────
            const SizedBox(height: 16),
            const _SectionHeader(label: '조과 카운터'),
            ListTile(
              leading: const Icon(Icons.exposure_plus_1),
              title: const Text('카운트할 어종'),
              subtitle: Text(
                settings.catchQuickSpecies
                        .where((s) => s.trim().isNotEmpty)
                        .isEmpty
                    ? '카운터에 표시할 어종을 지정하세요'
                    : settings.catchQuickSpecies
                        .where((s) => s.trim().isNotEmpty)
                        .join(' · '),
              ),
              trailing: const Icon(Icons.edit_outlined),
              onTap: () => _editCatchQuickSpecies(context, ref),
            ),
            ListTile(
              leading: const Icon(Icons.settings_remote_outlined),
              title: const Text('블루투스 버튼 연동'),
              // 워치와 함께 쓸 때의 동작(상세 화면에서 선택)을 부제목에 보여 줘
              // '켰는데 워치 앱 연결 중엔 이어폰 버튼이 안 된다'는 혼동을 막는다.
              subtitle: Text(_btEnabled && _mediaOffWithWatch
                  ? '이어폰·리모컨 버튼으로 카운트 올리기/내리기 · 낚.다 워치 앱 연결 중엔 쉼'
                  : '이어폰·리모컨 버튼으로 카운트 올리기/내리기'),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Switch(
                    value: _btEnabled,
                    onChanged: (v) async {
                      await BtRemoteService.setEnabled(v);
                      if (mounted) setState(() => _btEnabled = v);
                    },
                  ),
                  const Icon(Icons.chevron_right),
                ],
              ),
              onTap: () async {
                await Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => _RemoteKeyMappingScreen(
                    species: settings.catchQuickSpecies
                        .where((s) => s.trim().isNotEmpty)
                        .toList(),
                  ),
                ));
                _loadToggleStates();
              },
            ),
            ListTile(
              leading: const Icon(Icons.record_voice_over_outlined),
              title: const Text('조과 카운트 효과(음성/진동)'),
              subtitle: const Text('카운트 때 음성·진동으로 알림 · 10마리마다 마릿수'),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Switch(
                    value: _soundEnabled,
                    onChanged: (v) async {
                      await BtRemoteService.setSoundEnabled(v);
                      if (mounted) setState(() => _soundEnabled = v);
                    },
                  ),
                  const Icon(Icons.chevron_right),
                ],
              ),
              onTap: () async {
                await Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => const _CatchSoundScreen(),
                ));
                _loadToggleStates();
              },
            ),
            ListTile(
              leading: const Icon(Icons.add_to_home_screen),
              title: const Text('홈화면 바로가기'),
              subtitle: const Text('홈 화면 아이콘으로 카운터를 바로 열기'),
              trailing: const Icon(Icons.add),
              onTap: () => _createCounterShortcut(context),
            ),

            const SizedBox(height: 16),
            const _SectionHeader(label: '물때'),
            ListTile(
              leading: const Icon(Icons.notifications_active_outlined),
              title: const Text('물때 알림'),
                subtitle: Text(
                  _tideAlarmOn && _tideAlarmUntil != null
                      ? '${_tideAlarmUntil!.month}/${_tideAlarmUntil!.day} '
                            '${_tideAlarmUntil!.hour.toString().padLeft(2, '0')}:'
                            '${_tideAlarmUntil!.minute.toString().padLeft(2, '0')}에 자동으로 꺼집니다(켜거나 바꾼 때부터 24시간)'
                      : '만조·간조·일출·일몰 전에 알림 · 켜면 24시간 뒤 자동으로 꺼집니다',
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Switch(
                      value: _tideAlarmOn,
                      onChanged: (v) => _setTideAlarm(v),
                    ),
                    const Icon(Icons.chevron_right),
                  ],
                ),
                onTap: () async {
                  await Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => const TideAlarmSettingsScreen(),
                    ),
                  );
                  _loadToggleStates();
                },
            ),

            const SizedBox(height: 16),
            const _SectionHeader(label: '워치'),
            ListTile(
              leading: const Icon(Icons.watch_outlined),
              title: const Text('워치 앱 설정'),
              subtitle: const Text('밝기·화면 켜짐·카운터 색상·진동·시작 화면·카메라'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => const WatchSettingsScreen(),
              )),
            ),

            const SizedBox(height: 16),
            const _SectionHeader(label: 'About'),
            ListTile(
              leading: const Icon(Icons.menu_book_outlined),
              title: const Text('사용 설명서'),
              subtitle: const Text('기능별 사용법과 문제 해결 (웹)'),
              trailing: const Icon(Icons.open_in_new),
              onTap: () async {
                final ok = await launchUrl(Uri.parse(_kManualUrl),
                    mode: LaunchMode.externalApplication);
                if (!ok && context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('사용 설명서를 열 수 없습니다')));
                }
              },
            ),
            _AboutTile(),
            // 후원하기 기능 숨김(광고로 대체 예정). 복원하려면 아래 블록 주석 해제.
            // const SizedBox(height: 16),
            // const _SectionHeader(label: '개발자 후원'),
            // ListTile(
            //   leading: const Icon(Icons.volunteer_activism_outlined),
            //   title: const Text('개발자 후원하기'),
            //   subtitle: const Text('카카오페이로 소액 후원할 수 있습니다'),
            //   trailing: const Icon(Icons.chevron_right),
            //   onTap: () => _showSupportSheet(context),
            // ),
            const SizedBox(height: 16),
          ],
          ),
        ),
      ),
    );
  }

}

Future<void> _showApiKeyDialog(
  BuildContext context,
  WidgetRef ref,
  String? currentKey,
) async {
  final controller = TextEditingController(text: currentKey ?? '');
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (_) => AlertDialog(
      title: const Text('국립해양조사원 API 키'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: controller,
            decoration: const InputDecoration(
              labelText: 'API 키 (디코딩 키)',
              border: OutlineInputBorder(),
              hintText: '비워두면 기본 키 사용',
            ),
          ),
          const SizedBox(height: 8),
          Text(
            '기본 키: ${kDefaultKhoaApiKey.length > 8 ? '${kDefaultKhoaApiKey.substring(0, 8)}...' : kDefaultKhoaApiKey}\n'
            'data.go.kr 마이페이지 → 개발계정 → 디코딩 키',
            style: TextStyle(
              fontSize: 12,
              color: Theme.of(context)
                  .colorScheme
                  .onSurface
                  .withValues(alpha: 0.6),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('취소'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('저장'),
        ),
      ],
    ),
  );
  if (confirmed == true && context.mounted) {
    await ref
        .read(settingsProvider.notifier)
        .updateKhoaApiKey(controller.text.trim());
  }
  controller.dispose();
}

// ── 어종 목록 관리 하위 화면 ──────────────────────────────────────

const _fishHdrStyle =
    TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.grey);

class _FishSpeciesSubScreen extends ConsumerStatefulWidget {
  const _FishSpeciesSubScreen();

  @override
  ConsumerState<_FishSpeciesSubScreen> createState() =>
      _FishSpeciesSubScreenState();
}

class _FishSpeciesSubScreenState extends ConsumerState<_FishSpeciesSubScreen> {
  final _addCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _addCtrl.addListener(() => setState(() {})); // 입력 시 실시간 필터링/중복 표시
  }

  @override
  void dispose() {
    _addCtrl.dispose();
    super.dispose();
  }

  Future<void> _add() async {
    final name = _addCtrl.text.trim();
    if (name.isEmpty) return;
    final list = ref.read(settingsProvider).valueOrNull?.fishSpecies ?? const [];
    if (list.contains(name)) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('이미 있는 어종입니다: $name')),
      );
      return;
    }
    await ref.read(settingsProvider.notifier).addFishSpecies(name);
    _addCtrl.clear();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('추가됨: $name'), duration: const Duration(seconds: 1)),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider).valueOrNull;
    final stored = settings?.fishSpecies ?? const <String>[];
    final hidden = settings?.hiddenFishSpecies ?? const <String>[];
    final all = [...stored]..sort(); // 가나다순 정렬
    final query = _addCtrl.text.trim();
    final exactExists = query.isNotEmpty && all.contains(query);
    final filtered =
        query.isEmpty ? all : all.where((s) => s.contains(query)).toList();

    return Scaffold(
      appBar: AppBar(title: Text('어종 목록 관리 (${all.length})')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: TextField(
                    controller: _addCtrl,
                    textInputAction: TextInputAction.done,
                    decoration: InputDecoration(
                      labelText: '어종 추가 / 검색',
                      hintText: '예: 돗돔',
                      isDense: true,
                      border: const OutlineInputBorder(),
                      errorText: exactExists ? '이미 있는 어종입니다' : null,
                    ),
                    onSubmitted: (_) => _add(),
                  ),
                ),
                const SizedBox(width: 8),
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: FilledButton(
                    onPressed: (query.isEmpty || exactExists) ? null : _add,
                    child: const Text('추가'),
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          // 컬럼 헤더 (순번 / 어종 / 표시여부 / 삭제)
          Container(
            color: Theme.of(context).colorScheme.surfaceContainerHighest,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: const Row(
              children: [
                SizedBox(
                    width: 36,
                    child: Text('순번',
                        textAlign: TextAlign.center, style: _fishHdrStyle)),
                SizedBox(width: 8),
                Expanded(child: Text('어종', style: _fishHdrStyle)),
                SizedBox(
                    width: 60,
                    child: Text('표시여부',
                        textAlign: TextAlign.center, style: _fishHdrStyle)),
                SizedBox(
                    width: 44,
                    child: Text('삭제',
                        textAlign: TextAlign.center, style: _fishHdrStyle)),
              ],
            ),
          ),
          const Divider(height: 1),
          Expanded(
            child: filtered.isEmpty
                ? Center(
                    child: Text(
                      query.isEmpty
                          ? '어종이 없습니다. 위에서 추가하세요.'
                          : "'$query' 와 일치하는 어종이 없습니다.\n'추가'로 새로 등록하세요.",
                      textAlign: TextAlign.center,
                    ),
                  )
                : ListView.separated(
                    padding: EdgeInsets.only(
                        bottom: MediaQuery.of(context).padding.bottom),
                    itemCount: filtered.length,
                    separatorBuilder: (_, _) =>
                        const Divider(height: 1, indent: 16, endIndent: 16),
                    itemBuilder: (_, i) {
                      final s = filtered[i];
                      final visible = !hidden.contains(s);
                      return Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 2),
                        child: Row(
                          children: [
                            SizedBox(
                              width: 36,
                              child: Text(
                                '${i + 1}',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 13,
                                  color: Theme.of(context)
                                      .colorScheme
                                      .onSurface
                                      .withValues(alpha: 0.5),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                                child: Text(s,
                                    style: const TextStyle(fontSize: 15))),
                            SizedBox(
                              width: 60,
                              child: Center(
                                child: Checkbox(
                                  value: visible,
                                  visualDensity: VisualDensity.compact,
                                  onChanged: (v) => ref
                                      .read(settingsProvider.notifier)
                                      .setFishSpeciesVisible(s, v ?? true),
                                ),
                              ),
                            ),
                            SizedBox(
                              width: 44,
                              child: IconButton(
                                icon: const Icon(Icons.delete_outline,
                                    color: Colors.red, size: 20),
                                tooltip: '삭제',
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(),
                                onPressed: () => ref
                                    .read(settingsProvider.notifier)
                                    .removeFishSpecies(s),
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

// ── 기록 간격 하위 화면 ───────────────────────────────────────────

class _TrackingIntervalSubScreen extends ConsumerStatefulWidget {
  const _TrackingIntervalSubScreen();

  @override
  ConsumerState<_TrackingIntervalSubScreen> createState() =>
      _TrackingIntervalSubScreenState();
}

class _TrackingIntervalSubScreenState
    extends ConsumerState<_TrackingIntervalSubScreen> {
  double? _sliderValue;

  @override
  Widget build(BuildContext context) {
    final settingsAsync = ref.watch(settingsProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('기록 간격')),
      body: settingsAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('오류: $e')),
        data: (settings) {
          final current =
              _sliderValue ?? settings.trackingIntervalMeters.toDouble();
          return Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '최소 이동 거리(정지·조업): ${current.round()}m',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 16),
                Slider(
                  value: current,
                  min: 5,
                  max: 50,
                  divisions: 9,
                  label: '${current.round()}m',
                  onChanged: (v) => setState(() => _sliderValue = v),
                  onChangeEnd: (v) => ref
                      .read(settingsProvider.notifier)
                      .updateTrackingIntervalMeters(v.round()),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('5m',
                          style: Theme.of(context).textTheme.bodySmall),
                      Text('50m',
                          style: Theme.of(context).textTheme.bodySmall),
                    ],
                  ),
                ),
                const SizedBox(height: 24),
                Text(
                  '정지·조업 중일 때의 최소 이동 거리를 설정합니다.\n'
                  '거리가 짧을수록 더 상세한 경로가 기록됩니다.\n\n'
                  '이동 속도가 빠르면 간격이 자동으로 넓어집니다 — 저속 이동 50m · 순항 150m · 고속 500m.\n'
                  '방향이 크게 꺾이는 코너는 간격과 상관없이 저장해 경로 모양을 보존합니다.\n\n'
                  '메모 작성 화면에서 이동 경로 기록 버튼을 활성화한 경우에만 이동 경로가 기록됩니다.\n\n'
                  '이동 경로 기록은 자정(0시)이 되면 자동으로 중단됩니다.',
                  style: TextStyle(
                    fontSize: 13,
                    color: Theme.of(context)
                        .colorScheme
                        .onSurface
                        .withValues(alpha: 0.6),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

// ── 권한 설정 하위 화면 ───────────────────────────────────────────

// ── 빠른 메모 실행 하위 화면 ─────────────────────────────────────

String _quickLaunchModeLabel(QuickLaunchMode mode) {
  switch (mode) {
    case QuickLaunchMode.shake:  return '화면 흔들기';
    case QuickLaunchMode.none:   return '사용 안 함';
  }
}

/// 동영상 모드 선택(동영상 / 블랙박스)과 블랙박스 저장 길이.
/// 저장 길이는 블랙박스를 골랐을 때만 활성화된다.
class _VideoModeSubScreen extends StatefulWidget {
  const _VideoModeSubScreen();

  @override
  State<_VideoModeSubScreen> createState() => _VideoModeSubScreenState();
}

class _VideoModeSubScreenState extends State<_VideoModeSubScreen> {
  bool? _blackbox; // null=불러오는 중
  int _minutes = 2;

  @override
  void initState() {
    super.initState();
    VideoTools.settings().then((v) {
      if (mounted) {
        setState(() {
          _blackbox = v.blackbox;
          _minutes = v.minutes;
        });
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final bb = _blackbox;
    return Scaffold(
      appBar: AppBar(title: const Text('동영상 모드')),
      body: bb == null
          ? const Center(child: CircularProgressIndicator())
          : ListTileTheme(
              data: _subtitleTheme(context),
              child: ListView(
                padding: EdgeInsets.only(
                    bottom: MediaQuery.of(context).padding.bottom),
                children: [
                  RadioGroup<bool>(
                    groupValue: bb,
                    onChanged: (v) {
                      if (v == null) return;
                      setState(() => _blackbox = v);
                      VideoTools.setSettings(blackbox: v);
                    },
                    child: const Column(
                      children: [
                        RadioListTile<bool>(
                          secondary: Icon(Icons.videocam_outlined),
                          title: Text('동영상'),
                          subtitle: Text('녹화 시작부터 정지까지 저장합니다'),
                          value: false,
                        ),
                        RadioListTile<bool>(
                          secondary: Icon(Icons.fiber_smart_record_outlined),
                          title: Text('블랙박스'),
                          subtitle: Text(
                              '녹화를 계속하다 저장 버튼을 누르면 최근 영상만 저장하고 녹화는 이어집니다. '
                              '■ 버튼으로 끝냅니다'),
                          value: true,
                        ),
                      ],
                    ),
                  ),
                  const Divider(height: 1),
                  ListTile(
                    enabled: bb,
                    leading: const Icon(Icons.timer_outlined),
                    title: const Text('블랙박스 저장 길이'),
                    subtitle: Text(bb
                        ? '저장 버튼을 누르면 최근 $_minutes분을 남깁니다'
                        : '블랙박스를 선택하면 설정할 수 있습니다'),
                    trailing: DropdownButton<int>(
                      value: _minutes,
                      underline: const SizedBox.shrink(),
                      items: const [
                        DropdownMenuItem(value: 1, child: Text('1분')),
                        DropdownMenuItem(value: 2, child: Text('2분')),
                        DropdownMenuItem(value: 3, child: Text('3분')),
                        DropdownMenuItem(value: 5, child: Text('5분')),
                      ],
                      onChanged: !bb
                          ? null
                          : (v) {
                              if (v == null) return;
                              setState(() => _minutes = v);
                              VideoTools.setSettings(minutes: v);
                            },
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}

class _QuickLaunchSubScreen extends ConsumerWidget {
  const _QuickLaunchSubScreen();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settingsAsync = ref.watch(settingsProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('빠른 실행')),
      body: settingsAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('오류: $e')),
        data: (settings) {
          final mode = settings.quickLaunchMode;
          void setMode(QuickLaunchMode? v) {
            if (v == null) return;
            ref.read(settingsProvider.notifier).updateQuickLaunchMode(v);
          }
          return ListTileTheme(
            data: _subtitleTheme(context),
            child: RadioGroup<QuickLaunchMode>(
              groupValue: mode,
              onChanged: setMode,
              child: ListView(
              padding: EdgeInsets.only(bottom: MediaQuery.of(context).padding.bottom),
              children: [
                RadioListTile<QuickLaunchMode>(
                  secondary: const Icon(Icons.vibration),
                  title: const Text('화면 흔들기'),
                  subtitle: const Text('1.5초 내 3회 흔들면 실행'),
                  value: QuickLaunchMode.shake,
                ),
                if (mode == QuickLaunchMode.shake) ...[
                  _ShakeSensitivitySlider(value: settings.shakeThresholdG),
                  const Divider(height: 1),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text('흔들면 실행할 동작',
                          style: Theme.of(context).textTheme.labelLarge),
                    ),
                  ),
                  _ShakeActionSelector(action: settings.shakeAction),
                  if (settings.shakeAction == ShakeAction.camera ||
                      settings.shakeAction == ShakeAction.counter)
                    const _OverlayPermWarning(),
                ],
                RadioListTile<QuickLaunchMode>(
                  secondary: const Icon(Icons.block),
                  title: const Text('사용 안 함'),
                  subtitle: const Text('빠른 실행을 끕니다'),
                  value: QuickLaunchMode.none,
                ),
              ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// 흔들면 실행할 동작(음성 메모 / 카메라 / 조과 카운터) 선택.
/// 카메라·카운터에 필요한 "다른 앱 위에 표시" 권한 안내는 아래 _OverlayPermWarning
/// 타일이 단독으로 담당한다(선택 시 다이얼로그를 띄우지 않음). 알림 권한은 앱 초기
/// 권한 온보딩에서 이미 요청하므로 여기서 중복 요청하지 않는다.
class _ShakeActionSelector extends ConsumerWidget {
  final ShakeAction action;
  const _ShakeActionSelector({required this.action});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return RadioGroup<ShakeAction>(
      groupValue: action,
      onChanged: (v) {
        if (v == null) return;
        ref.read(settingsProvider.notifier).updateShakeAction(v);
      },
      child: const Column(
        children: [
          RadioListTile<ShakeAction>(
            secondary: Icon(Icons.mic_none),
            title: Text('음성 메모'),
            subtitle: Text('흔들면 음성 인식으로 메모를 남깁니다'),
            value: ShakeAction.voice,
          ),
          RadioListTile<ShakeAction>(
            secondary: Icon(Icons.photo_camera_outlined),
            title: Text('카메라'),
            subtitle: Text('잠금화면에서도 흔들면 카메라가 열립니다'),
            value: ShakeAction.camera,
          ),
          RadioListTile<ShakeAction>(
            secondary: Icon(Icons.plus_one),
            title: Text('조과 카운터'),
            subtitle: Text('잠금화면에서도 흔들면 조과 카운터가 열립니다'),
            value: ShakeAction.counter,
          ),
        ],
      ),
    );
  }
}

/// 카메라·카운터 동작 선택 시, "다른 앱 위에 표시" 권한이 없으면 안내 타일을 띄운다.
/// (기본값이 카운터라 라디오 onChanged를 거치지 않아 권한 요청이 생략되는 경우를 보완.)
/// 권한이 없으면 흔들어도 화면이 바로 뜨지 않고 알림으로만 표시된다.
class _OverlayPermWarning extends ConsumerStatefulWidget {
  const _OverlayPermWarning();

  @override
  ConsumerState<_OverlayPermWarning> createState() =>
      _OverlayPermWarningState();
}

class _OverlayPermWarningState extends ConsumerState<_OverlayPermWarning>
    with WidgetsBindingObserver {
  bool _granted = true; // 확인 전에는 숨김(깜빡임 방지)

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _check();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 시스템 설정에서 권한을 켜고 돌아오면 즉시 반영.
    if (state == AppLifecycleState.resumed) _check();
  }

  Future<void> _check() async {
    final granted = await TrackingService().canDrawOverlays();
    if (mounted && granted != _granted) setState(() => _granted = granted);
  }

  @override
  Widget build(BuildContext context) {
    if (_granted) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      color: scheme.errorContainer,
      child: ListTile(
        leading: Icon(Icons.warning_amber_rounded, color: scheme.onErrorContainer),
        title: Text('"다른 앱 위에 표시" 권한 필요',
            style: TextStyle(color: scheme.onErrorContainer)),
        subtitle: Text(
          '권한이 없으면 흔들어도 화면이 바로 뜨지 않고 알림으로만 표시됩니다.',
          style: TextStyle(color: scheme.onErrorContainer),
        ),
        trailing: TextButton(
          onPressed: () => TrackingService().requestOverlayPermission(),
          child: const Text('권한 허용'),
        ),
      ),
    );
  }
}

/// 흔들기 감지 민감도(가속도 임계값 G) 슬라이더. 2.5~5.0G, 권장 3.5G.
/// 드래그 중에는 라벨만 갱신하고, 손을 떼는 순간(onChangeEnd) 저장·네이티브 반영.
class _ShakeSensitivitySlider extends ConsumerStatefulWidget {
  final double value;
  const _ShakeSensitivitySlider({required this.value});

  @override
  ConsumerState<_ShakeSensitivitySlider> createState() =>
      _ShakeSensitivitySliderState();
}

class _ShakeSensitivitySliderState
    extends ConsumerState<_ShakeSensitivitySlider> {
  late double _value = widget.value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(72, 0, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '감지 민감도: ${_value.toStringAsFixed(1)}G',
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          Slider(
            value: _value,
            min: 2.5,
            max: 5.0,
            divisions: 25,
            label: '${_value.toStringAsFixed(1)}G',
            onChanged: (v) => setState(() => _value = v),
            onChangeEnd: (v) =>
                ref.read(settingsProvider.notifier).updateShakeThresholdG(v),
          ),
          Text(
            '값이 낮을수록 민감합니다(걷기·뛰기에 오작동 가능). 권장 3.5G',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context)
                      .colorScheme
                      .onSurface
                      .withValues(alpha: 0.5),
                ),
          ),
        ],
      ),
    );
  }
}

/// 출퇴근 알림 반경 슬라이더. 50~2000m.
/// 드래그 중에는 라벨만 갱신하고, 손을 떼는 순간(onChangeEnd) 저장·드라이브 업로드.
class _CommuteRadiusSlider extends ConsumerStatefulWidget {
  final int value;
  const _CommuteRadiusSlider({required this.value});

  @override
  ConsumerState<_CommuteRadiusSlider> createState() =>
      _CommuteRadiusSliderState();
}

class _CommuteRadiusSliderState extends ConsumerState<_CommuteRadiusSlider> {
  late double _value = widget.value.toDouble();

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: Text('반경: ${_value.round()}m',
              style: Theme.of(context).textTheme.bodyMedium),
        ),
        Slider(
          min: 50,
          max: 2000,
          divisions: 39, // 50m 단위
          value: _value.clamp(50, 2000),
          label: '${_value.round()}m',
          onChanged: (v) => setState(() => _value = v),
          onChangeEnd: (v) =>
              ref.read(settingsProvider.notifier).updateCommuteRadius(v.round()),
        ),
      ],
    );
  }
}

// ── 유틸리티 ─────────────────────────────────────────────────────

Future<void> _cleanUnusedPhotos(BuildContext context, WidgetRef ref) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (_) => AlertDialog(
      title: const Text('미사용 사진 정리'),
      content: const Text(
        '메모에 포함되지 않은 복사 사진을 삭제합니다.\n갤러리 원본 사진은 영향을 받지 않습니다.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('취소'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('정리'),
        ),
      ],
    ),
  );
  if (confirmed != true || !context.mounted) return;

  final settings = ref.read(settingsProvider).valueOrNull;
  if (settings == null) return;

  ScaffoldMessenger.of(context).showSnackBar(
    const SnackBar(
      content: Text('사진 정리 중...'),
      duration: Duration(minutes: 1),
    ),
  );

  final count = await ref
      .read(fileListRepositoryProvider)
      .cleanUnusedPhotos(settings.savePath);

  if (context.mounted) {
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('$count개 사진 삭제 완료')),
    );
  }
}

/// 메모·카운트·사진, 이동 경로, 출조정보가 없는 날(빈 기록)과, 기록 위치가 모두 바다에서 먼 날
/// (검토 필요: 집·회사 테스트 추정)을 찾아 골라 지운다. 오늘 파일은 제외(카운터·경로 기록이
/// 곧 쓸 수 있음). 지우기 전에 목록을 보여 주고, 검토 필요는 기본으로 체크하지 않는다.
Future<void> _cleanEmptyDays(BuildContext context, WidgetRef ref) async {
  final settings = ref.read(settingsProvider).valueOrNull;
  if (settings == null || settings.savePath.isEmpty) return;
  final messenger = ScaffoldMessenger.of(context);
  messenger.showSnackBar(const SnackBar(
    content: Text('빈 기록 찾는 중...'),
    duration: Duration(minutes: 1),
  ));

  final today = DateUtils.dateOnly(DateTime.now());
  final repo = ref.read(memoRepositoryProvider);
  // review=false: 빈 기록(기본 체크) / review=true: 내륙 기록이라 검토 필요(기본 해제)
  final found = <({FileSummary file, String detail, bool review})>[];
  try {
    final files = await ref.read(fileListProvider.future);
    for (final f in files) {
      if (!DateUtils.dateOnly(f.date).isBefore(today)) continue;
      final day = await repo.loadDayFile(f.date, settings.savePath);
      // 날짜 기본 파일만(이름을 바꾼 복사본 등은 건드리지 않음)
      if (day == null ||
          day.filePath.split('/').last != f.filePath.split('/').last) {
        continue;
      }
      if (day.hasNoRecords) {
        // 앱이 모르는 형식의 글이 한 줄이라도 있으면 지우지 않는다.
        final name = f.filePath.split('/').last;
        final raw = SafService.isSafUri(settings.savePath)
            ? await SafService().readFile(settings.savePath, name)
            : await File(f.filePath).readAsString();
        if (raw == null || !MdSerializer.hasOnlyStatusContent(raw)) continue;
        final n = day.locationBlocks.length;
        found.add((
          file: f,
          detail: n > 0 ? '현장 정보 $n개' : '내용 없음',
          review: false,
        ));
        continue;
      }
      // 검토 필요: 기록 위치가 모두 바다(조위 관측소)에서 멀면 집·회사 등에서 한 테스트로 추정.
      final km = _nearestCoastKm(day.recordPoints);
      if (km == null || km < _inlandKm) continue;
      final catches = day.entries
          .where((e) => (e.fishSpecies ?? '').trim().isNotEmpty)
          .length;
      final memos = day.entries.length - catches;
      found.add((
        file: f,
        detail: [
          '바다에서 ${km.round()}km',
          if (catches > 0) '카운트 $catches',
          if (memos > 0) '메모 $memos',
          if (day.trackPoints.isNotEmpty) '경로',
        ].join(' · '),
        review: true,
      ));
    }
  } catch (_) {/* 읽기 실패한 파일은 건너뜀 */}
  messenger.hideCurrentSnackBar();
  if (!context.mounted) return;
  if (found.isEmpty) {
    messenger.showSnackBar(const SnackBar(content: Text('정리할 빈 기록이 없습니다')));
    return;
  }

  final empties = found.where((e) => !e.review).toList();
  final reviews = found.where((e) => e.review).toList();
  final selected = {for (final e in empties) e.file.filePath};
  String date(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  Widget header(String text, String sub) => Padding(
        padding: const EdgeInsets.only(top: 8, bottom: 2),
        child: Text.rich(TextSpan(
          text: text,
          style: const TextStyle(fontWeight: FontWeight.bold),
          children: [
            TextSpan(
              text: '  $sub',
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.normal),
            ),
          ],
        )),
      );

  final ok = await showDialog<bool>(
    context: context,
    builder: (dctx) => StatefulBuilder(
      builder: (dctx, setLocal) {
        Widget tile(({FileSummary file, String detail, bool review}) e) =>
            CheckboxListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text('${date(e.file.date)} (${e.detail})'),
              value: selected.contains(e.file.filePath),
              onChanged: (v) => setLocal(() {
                if (v == true) {
                  selected.add(e.file.filePath);
                } else {
                  selected.remove(e.file.filePath);
                }
              }),
            );
        return AlertDialog(
          title: const Text('기록 정리'),
          content: SizedBox(
            width: double.maxFinite,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '체크한 날의 기록 파일을 삭제합니다.\n'
                  '• 현장 정보만 있는 날은 그날의 날씨·물때 기록도 함께 지워집니다\n'
                  '• 삭제하면 되돌릴 수 없습니다\n'
                  '• 구글 드라이브 백업본도 다음 백업 때 드라이브 휴지통으로 옮깁니다',
                  style: TextStyle(fontSize: 13),
                ),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      if (empties.isNotEmpty) ...[
                        header('빈 기록 ${empties.length}개',
                            '메모·카운트·이동 경로 없음'),
                        for (final e in empties) tile(e),
                      ],
                      if (reviews.isNotEmpty) ...[
                        header('검토 필요 ${reviews.length}개',
                            '바다에서 먼 곳의 기록(집·회사 테스트 등)'),
                        for (final e in reviews) tile(e),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dctx, false),
              child: const Text('취소'),
            ),
            FilledButton(
              onPressed:
                  selected.isEmpty ? null : () => Navigator.pop(dctx, true),
              child: Text('${selected.length}개 삭제'),
            ),
          ],
        );
      },
    ),
  );
  if (ok != true) return;

  var deleted = 0;
  final notifier = ref.read(fileListProvider.notifier);
  for (final path in selected) {
    try {
      await notifier.delete(path);
      deleted++;
    } catch (_) {/* 실패한 파일은 남김 */}
  }
  messenger.showSnackBar(SnackBar(content: Text('기록 $deleted개 삭제 완료')));
}

/// 이 거리(km)보다 모든 기록 위치가 바다(가장 가까운 조위 관측소)에서 멀면 '검토 필요'.
const _inlandKm = 15.0;

/// 기록 위치들 중 바다(조위 관측소)에 가장 가까운 거리(km). 위치가 없으면 null.
double? _nearestCoastKm(Iterable<({double lat, double lng})> points) {
  double? best;
  for (final p in points) {
    for (final s in kTideStations) {
      final d = _distanceKm(p.lat, p.lng, s.latitude, s.longitude);
      if (best == null || d < best) best = d;
    }
  }
  return best;
}

double _distanceKm(double lat1, double lng1, double lat2, double lng2) {
  const r = 6371.0;
  final dLat = (lat2 - lat1) * math.pi / 180;
  final dLng = (lng2 - lng1) * math.pi / 180;
  final a = math.sin(dLat / 2) * math.sin(dLat / 2) +
      math.cos(lat1 * math.pi / 180) *
          math.cos(lat2 * math.pi / 180) *
          math.sin(dLng / 2) *
          math.sin(dLng / 2);
  return r * 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
}

/// 홈화면에 '조과 카운터' 고정 바로가기 추가 요청(시스템 확인 대화상자가 뜸).
Future<void> _createCounterShortcut(BuildContext context) async {
  final ok = await CatchLogService().createCounterShortcut();
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
    content: Text(ok
        ? '홈화면 추가 요청을 보냈어요. 화면 안내에서 "추가"를 눌러주세요.'
        : '이 기기(런처)에서는 홈화면 바로가기 추가를 지원하지 않아요.'),
  ));
}

/// 조과 기록 어종 2개를 편집하는 다이얼로그. (카운터 숫자판 스킨은 카운터 화면에서 스와이프로 변경)
Future<void> _editCatchQuickSpecies(BuildContext context, WidgetRef ref) async {
  final settings = ref.read(settingsProvider).valueOrNull;
  if (settings == null) return;
  final cur = settings.catchQuickSpecies;
  final c1 = TextEditingController(text: cur.isNotEmpty ? cur[0] : '');
  final c2 = TextEditingController(text: cur.length > 1 ? cur[1] : '');
  final saved = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('조과 카운터 어종'),
      // 가로모드 등 세로 공간이 좁을 때 넘치지 않도록 스크롤 가능하게 감싼다.
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('알림·카운터에 쓸 어종 2개를 지정합니다.\n'
                '한 칸을 비우면 카운터가 1개만 표시됩니다.',
                style: TextStyle(fontSize: 13)),
            const SizedBox(height: 12),
            TextField(
              controller: c1,
              decoration: const InputDecoration(
                  labelText: '어종 1', border: OutlineInputBorder()),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: c2,
              decoration: const InputDecoration(
                  labelText: '어종 2', border: OutlineInputBorder()),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('취소')),
        FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('저장')),
      ],
    ),
  );
  WidgetsBinding.instance.addPostFrameCallback((_) {
    c1.dispose();
    c2.dispose();
  });
  if (saved == true) {
    await ref
        .read(settingsProvider.notifier)
        .setCatchQuickSpecies([c1.text, c2.text]);
  }
}

/// 편집 중인 추임새 1개(텍스트는 입력 컨트롤러, 오디오는 저장 파일명·표시명).
class _EditSound {
  final String type; // 'text' | 'audio'
  final TextEditingController? ctrl; // text 전용
  final String value; // audio: 저장 파일명
  final String label; // audio: 표시용 원본 파일명
  _EditSound._(this.type, this.ctrl, this.value, this.label);
  factory _EditSound.text([String t = '']) =>
      _EditSound._('text', TextEditingController(text: t), '', '');
  factory _EditSound.audio(String value, String label) =>
      _EditSound._('audio', null, value, label);

  bool get isAudio => type == 'audio';
  SoundItem toItem() => isAudio
      ? SoundItem.audio(value, label)
      : SoundItem.text(ctrl!.text.trim());
  void dispose() => ctrl?.dispose();
}

/// 조과 +1/−1 때 재생할 추임새(텍스트 TTS 또는 오디오 파일) 편집 + on/off 화면.
/// 항목은 네이티브 prefs가 단일 소스이며, 여기서 채널로 읽고/쓴다.
class _CatchSoundScreen extends StatefulWidget {
  const _CatchSoundScreen();

  @override
  State<_CatchSoundScreen> createState() => _CatchSoundScreenState();
}

class _CatchSoundScreenState extends State<_CatchSoundScreen> {
  bool _vibrate = true;
  String _mode = 'both'; // phrase / count / both
  String _order = 'random'; // random / sequential
  bool _loaded = false;
  final List<_EditSound> _items = []; // +1 추임새(텍스트·오디오)
  final List<_EditSound> _delItems = []; // 삭제 멘트(텍스트·오디오)
  double _pitch = 1.0;
  double _rate = 1.0;
  List<String> _voices = const [];
  String _voice = ''; // 빈 문자열 = 엔진 기본
  // 내부 저장소에 실제 존재하는 오디오 파일명(재설치·복원으로 유실된 항목 표시용).
  Set<String> _existingSoundFiles = const {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// 유실 표시용 존재 파일 집합을 새로고침한다(가져오기·재가져오기 후 호출).
  Future<void> _refreshExistingFiles() async {
    final files = await BtRemoteService.listSoundFiles();
    if (mounted) setState(() => _existingSoundFiles = files.toSet());
  }

  Future<void> _load() async {
    final vib = await BtRemoteService.getVibrateEnabled();
    final mode = await BtRemoteService.getSoundMode();
    final order = await BtRemoteService.getSoundOrder();
    final phrases = await BtRemoteService.getSoundPhrases();
    final delPhrases = await BtRemoteService.getSoundDelPhrases();
    final tone = await BtRemoteService.getSoundTone();
    final voices = await BtRemoteService.getSoundVoices();
    final voice = await BtRemoteService.getSoundVoice();
    final existing = await BtRemoteService.listSoundFiles();
    if (!mounted) return;
    setState(() {
      _existingSoundFiles = existing.toSet();
      _vibrate = vib;
      _mode = mode;
      _order = order;
      for (final it in _items) {
        it.dispose();
      }
      for (final it in _delItems) {
        it.dispose();
      }
      _items
        ..clear()
        ..addAll(phrases.map(_toEdit));
      if (_items.isEmpty) _items.add(_EditSound.text());
      _delItems
        ..clear()
        ..addAll(delPhrases.map(_toEdit));
      if (_delItems.isEmpty) _delItems.add(_EditSound.text());
      _pitch = tone.pitch;
      _rate = tone.rate;
      _voices = voices;
      _voice = voices.contains(voice) ? voice : '';
      _loaded = true;
    });
  }

  static _EditSound _toEdit(SoundItem i) =>
      i.isAudio ? _EditSound.audio(i.value, i.label) : _EditSound.text(i.value);

  /// 현재 톤·음성으로 샘플 문구를 들려준다(첫 텍스트 추임새, 없으면 기본).
  void _previewCurrent() {
    final first = _items
        .where((e) => !e.isAudio)
        .map((e) => e.ctrl!.text.trim())
        .firstWhere((t) => t.isNotEmpty, orElse: () => '한 마리!');
    BtRemoteService.previewSound(first);
  }

  Future<void> _setTone() async {
    await BtRemoteService.setSoundTone(_pitch, _rate);
  }

  Future<void> _setVoice(String name) async {
    setState(() => _voice = name);
    await BtRemoteService.setSoundVoice(name);
    _previewCurrent();
  }

  /// 멘트·음성·톤·on/off를 처음 설치 기본값으로 되돌린다(확인 후).
  Future<void> _reset() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('카운트 효과 초기화'),
        content: const Text('멘트(+1·삭제)·음성·진동 설정을 처음 설치 상태로 되돌립니다.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('취소')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('초기화')),
        ],
      ),
    );
    if (ok != true) return;
    await BtRemoteService.resetSound();
    await _load();
  }

  @override
  void dispose() {
    for (final it in _items) {
      it.dispose();
    }
    for (final it in _delItems) {
      it.dispose();
    }
    super.dispose();
  }

  Future<void> _setVibrate(bool v) async {
    setState(() => _vibrate = v);
    await BtRemoteService.setVibrateEnabled(v);
  }

  Future<void> _setMode(String m) async {
    setState(() => _mode = m);
    await BtRemoteService.setSoundMode(m);
  }

  Future<void> _setOrder(String o) async {
    setState(() => _order = o);
    await BtRemoteService.setSoundOrder(o);
  }

  /// 재생 순서 선택(랜덤 / 순차). +1·삭제 공통.
  Widget _orderSelector() {
    const orders = [('random', '랜덤'), ('sequential', '순차')];
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: Row(
        children: [
          const Icon(Icons.reorder, size: 20),
          const SizedBox(width: 8),
          const Text('재생 순서', style: TextStyle(fontSize: 14)),
          const SizedBox(width: 12),
          for (final (v, label) in orders) ...[
            ChoiceChip(
              label: Text(label),
              selected: _order == v,
              onSelected: (_) => _setOrder(v),
            ),
            const SizedBox(width: 8),
          ],
          Expanded(
            child: Text(
              _order == 'sequential' ? '목록 순서대로' : '매번 무작위',
              textAlign: TextAlign.end,
              style: const TextStyle(fontSize: 12, color: Colors.grey),
            ),
          ),
        ],
      ),
    );
  }

  /// +1 안내 방식 선택(추임새만 / 마릿수만 / 추임새+10단위).
  Widget _modeSelector() {
    const modes = [
      ('phrase', '추임새만'),
      ('count', '마릿수만'),
      ('both', '추임새+10단위'),
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('안내 방식',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            children: [
              for (final (v, label) in modes)
                ChoiceChip(
                  label: Text(label),
                  selected: _mode == v,
                  onSelected: (_) => _setMode(v),
                ),
            ],
          ),
        ],
      ),
    );
  }

  /// 항목을 SoundItem으로 변환(빈 텍스트 제외, 오디오는 항상 유지)해 네이티브에 저장.
  List<SoundItem> _toItems(List<_EditSound> list) => [
        for (final e in list)
          if (e.isAudio || e.ctrl!.text.trim().isNotEmpty) e.toItem(),
      ];

  Future<void> _persist() async {
    await BtRemoteService.setSoundPhrases(_toItems(_items));
  }

  Future<void> _persistDel() async {
    await BtRemoteService.setSoundDelPhrases(_toItems(_delItems));
  }

  void _addPhrase() {
    setState(() => _items.add(_EditSound.text()));
  }

  void _removePhrase(int i) {
    _items.removeAt(i).dispose();
    setState(() {});
    _persist();
  }

  void _addDelPhrase() {
    setState(() => _delItems.add(_EditSound.text()));
  }

  void _removeDelPhrase(int i) {
    _delItems.removeAt(i).dispose();
    setState(() {});
    _persistDel();
  }

  /// 미디어를 골라 내부 저장소로 복사한 뒤 항목으로 추가한다(추가 후 행에서 미리듣기 가능).
  Future<void> _addAudio(List<_EditSound> list, Future<void> Function() persist) async {
    final picked = await FilePicker.platform.pickFiles(type: FileType.audio);
    final file = (picked != null && picked.files.isNotEmpty)
        ? picked.files.first
        : null;
    if (file == null || file.path == null) return;
    // 같은 미디어(내용 동일)가 이미 등록돼 있으면 중복 추가하지 않는다.
    final existing = [for (final e in list) if (e.isAudio) e.value];
    final dup = await BtRemoteService.findDuplicateSound(file.path!, existing);
    if (!mounted) return;
    if (dup != null) {
      var dupLabel = '';
      for (final e in list) {
        if (e.isAudio && e.value == dup) {
          dupLabel = e.label;
          break;
        }
      }
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(dupLabel.isNotEmpty
            ? '이미 "$dupLabel"로 등록된 미디어예요.'
            : '이미 등록된 미디어예요.'),
      ));
      return;
    }
    final stored = await BtRemoteService.importSoundFile(file.path!, file.name);
    if (!mounted) return;
    if (stored == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('미디어 파일을 불러오지 못했어요.')),
      );
      return;
    }
    setState(() => list.add(_EditSound.audio(stored, file.name)));
    await persist();
    await _refreshExistingFiles();
  }

  /// 유실된 오디오 항목의 파일을 다시 골라 교체한다(파일명·표시명 갱신).
  Future<void> _reimportAudio(
      List<_EditSound> list, int index, Future<void> Function() persist) async {
    final picked = await FilePicker.platform.pickFiles(type: FileType.audio);
    final file = (picked != null && picked.files.isNotEmpty)
        ? picked.files.first
        : null;
    if (file == null || file.path == null) return;
    final stored = await BtRemoteService.importSoundFile(file.path!, file.name);
    if (!mounted) return;
    if (stored == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('미디어 파일을 불러오지 못했어요.')),
      );
      return;
    }
    if (index < list.length) {
      list[index].dispose();
      list[index] = _EditSound.audio(stored, file.name);
    }
    setState(() {});
    await persist();
    await _refreshExistingFiles();
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded) {
      return Scaffold(
        appBar: AppBar(title: const Text('조과 카운트 효과')),
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('조과 카운트 효과'),
          actions: [
            IconButton(
              icon: const Icon(Icons.restart_alt),
              tooltip: '초기화',
              onPressed: _reset,
            ),
          ],
          bottom: const TabBar(
            tabs: [
              Tab(text: '+1 멘트'),
              Tab(text: '삭제 멘트'),
              Tab(text: '목소리·톤'),
            ],
          ),
        ),
        body: Column(
          children: [
            SwitchListTile(
              dense: true,
              value: _vibrate,
              onChanged: _setVibrate,
              secondary: const Icon(Icons.vibration),
              title: const Text('진동 알림 사용'),
              subtitle: Text(_vibrate
                  ? '카운트마다 짧게 진동합니다 (미디어 볼륨·음성과 무관)'
                  : '꺼져 있으면 진동하지 않습니다'),
            ),
            _orderSelector(),
            const Divider(height: 1),
            Expanded(
              child: TabBarView(
                children: [
                  _phraseTab(
                    items: _items,
                    hint: '멘트',
                    addLabel: '+1 멘트 추가',
                    onAdd: _addPhrase,
                    onAddAudio: () => _addAudio(_items, _persist),
                    onRemove: _removePhrase,
                    onPersist: _persist,
                    header: _modeSelector(),
                    intro: '• 추임새만: 매번 추임새 / 마릿수만: 매번 "어종 N마리" / '
                        '추임새+10단위: 평소 추임새·10마리마다 마릿수.\n'
                        '• 멘트(글자)는 음성으로 읽고, 미디어(mp3·wav 등)는 그 소리를 재생합니다.\n'
                        '• 재생 순서는 위 "재생 순서"(랜덤/순차)를 따릅니다 · 손잡이(≡)를 끌어 순서를 바꿀 수 있어요.',
                  ),
                  _phraseTab(
                    items: _delItems,
                    hint: '삭제 멘트',
                    addLabel: '삭제 멘트 추가',
                    onAdd: _addDelPhrase,
                    onAddAudio: () => _addAudio(_delItems, _persistDel),
                    onRemove: _removeDelPhrase,
                    onPersist: _persistDel,
                    intro: '−1 또는 "최근 1개 삭제" 때 이 중 하나(글자=음성, 미디어=소리)를 재생합니다.\n'
                        '재생 순서는 "재생 순서" 설정을 따르고, 손잡이(≡)를 끌어 순서를 바꿀 수 있어요.',
                  ),
                  _voiceTab(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 드래그로 순서 변경 → 저장(순차 재생 시 이 순서로 읽힌다).
  void _reorder(List<_EditSound> list, int oldIndex, int newIndex,
      Future<void> Function() persist) {
    setState(() {
      if (newIndex > oldIndex) newIndex -= 1;
      final it = list.removeAt(oldIndex);
      list.insert(newIndex, it);
    });
    persist();
  }

  /// +1/삭제 공용 편집 탭(텍스트·오디오 혼합, 드래그로 순서 변경).
  Widget _phraseTab({
    required List<_EditSound> items,
    required String hint,
    required String addLabel,
    required VoidCallback onAdd,
    required Future<void> Function() onAddAudio,
    required void Function(int) onRemove,
    required Future<void> Function() onPersist,
    required String intro,
    Widget? header,
  }) {
    // 헤더(모드선택·도움말)와 하단 추가버튼을 리스트의 header/footer로 넣어
    // 가로(짧은 높이)에서도 전체가 스크롤되게 한다(bottom overflow 방지).
    final headerArea = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ?header,
        // 도움말은 접을 수 있게(기본 접힘) 둔다.
        Theme(
          data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
          child: ExpansionTile(
            tilePadding: const EdgeInsets.symmetric(horizontal: 16),
            childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            leading: const Icon(Icons.info_outline, size: 20, color: Colors.grey),
            title: const Text('도움말',
                style: TextStyle(fontSize: 13, color: Colors.grey)),
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: Text(intro,
                    style: const TextStyle(
                        fontSize: 13, height: 1.5, color: Colors.grey)),
              ),
            ],
          ),
        ),
      ],
    );
    final footerArea = Padding(
      // 하단 추가 버튼이 시스템 내비게이션 바(홈버튼)에 가리지 않도록 여백 확보.
      padding: EdgeInsets.fromLTRB(
          16, 8, 16, 16 + MediaQuery.of(context).padding.bottom),
      child: Row(
        children: [
          Expanded(
            child: OutlinedButton.icon(
              onPressed: onAdd,
              icon: const Icon(Icons.add),
              label: Text(addLabel),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: OutlinedButton.icon(
              onPressed: onAddAudio,
              icon: const Icon(Icons.library_music_outlined),
              label: const Text('미디어 추가'),
            ),
          ),
        ],
      ),
    );
    return ReorderableListView.builder(
      buildDefaultDragHandles: false,
      padding: const EdgeInsets.only(top: 4, bottom: 8),
      header: headerArea,
      footer: footerArea,
      itemCount: items.length,
      onReorder: (o, n) => _reorder(items, o, n, onPersist),
      itemBuilder: (ctx, i) => Padding(
        key: ObjectKey(items[i]),
        padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
        child: _soundRow(items, i, hint, onRemove, onPersist),
      ),
    );
  }

  /// 항목 한 줄: 드래그 핸들 + (텍스트 입력칸 / 오디오 파일명) + 미리듣기·삭제.
  Widget _soundRow(
    List<_EditSound> items,
    int i,
    String hint,
    void Function(int) onRemove,
    Future<void> Function() onPersist,
  ) {
    final item = items[i];
    final canRemove = items.length > 1;
    final cs = Theme.of(context).colorScheme;
    // 오디오인데 내부 저장 파일이 유실된 경우(재설치·복원 등) → 음소거 아이콘·취소선·흐림.
    final bool missing = item.isAudio && !_existingSoundFiles.contains(item.value);
    final Widget content = item.isAudio
        ? InputDecorator(
            decoration: InputDecoration(
              isDense: true,
              border: const OutlineInputBorder(),
              prefixIcon: Icon(
                missing ? Icons.music_off : Icons.audiotrack,
                size: 20,
                color: missing ? cs.error : null,
              ),
            ),
            child: Text(
              (missing ? '(파일 없음) ' : '') +
                  (item.label.isNotEmpty ? item.label : '오디오 파일'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 14,
                color: missing ? cs.error.withValues(alpha: 0.85) : null,
                decoration: missing ? TextDecoration.lineThrough : null,
                decorationColor: missing ? cs.error : null,
              ),
            ),
          )
        : TextField(
            controller: item.ctrl,
            decoration: InputDecoration(
              isDense: true,
              hintText: '$hint ${i + 1}',
              border: const OutlineInputBorder(),
            ),
            onChanged: (_) => onPersist(),
          );
    return Row(
      children: [
        ReorderableDragStartListener(
          index: i,
          child: const Padding(
            padding: EdgeInsets.only(right: 4),
            child: Icon(Icons.drag_handle, color: Colors.grey),
          ),
        ),
        Expanded(child: content),
        if (missing)
          IconButton(
            icon: Icon(Icons.refresh, color: cs.primary),
            tooltip: '다시 가져오기',
            onPressed: () => _reimportAudio(items, i, onPersist),
          )
        else
          IconButton(
            icon: const Icon(Icons.volume_up_outlined),
            tooltip: '미리듣기',
            onPressed: () {
              if (item.isAudio) {
                BtRemoteService.previewAudio(item.value);
              } else {
                final t = item.ctrl!.text.trim();
                if (t.isNotEmpty) BtRemoteService.previewSound(t);
              }
            },
          ),
        IconButton(
          icon: const Icon(Icons.remove_circle_outline),
          tooltip: '삭제',
          onPressed: canRemove ? () => onRemove(i) : null,
        ),
      ],
    );
  }

  /// 음성·톤·속도 탭.
  Widget _voiceTab() {
    return ListView(
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Text(
            '기기 음성(TTS)이라 남성/여성·나이대 구분은 제공되지 않아요. '
            '음성을 골라 바꾸면 바로 들려주고, 톤을 낮추면 굵게·높이면 밝게 들립니다.',
            style: TextStyle(fontSize: 12, color: Colors.grey, height: 1.4),
          ),
        ),
        if (_voices.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
            child: DropdownButtonFormField<String>(
              initialValue: _voice,
              isExpanded: true,
              decoration: const InputDecoration(
                isDense: true,
                labelText: '음성',
                border: OutlineInputBorder(),
              ),
              items: [
                const DropdownMenuItem(value: '', child: Text('기본')),
                for (int i = 0; i < _voices.length; i++)
                  DropdownMenuItem(
                      value: _voices[i], child: Text('음성 ${i + 1}')),
              ],
              onChanged: (v) => _setVoice(v ?? ''),
            ),
          ),
        ListTile(
          dense: true,
          title: const Text('톤(높낮이)'),
          subtitle: Slider(
            value: _pitch,
            min: 0.5,
            max: 2.0,
            divisions: 15,
            label: _pitch.toStringAsFixed(2),
            onChanged: (v) => setState(() => _pitch = v),
            onChangeEnd: (v) {
              _setTone();
              _previewCurrent();
            },
          ),
        ),
        ListTile(
          dense: true,
          title: const Text('속도'),
          subtitle: Slider(
            value: _rate,
            min: 0.5,
            max: 2.0,
            divisions: 15,
            label: _rate.toStringAsFixed(2),
            onChanged: (v) => setState(() => _rate = v),
            onChangeEnd: (v) {
              _setTone();
              _previewCurrent();
            },
          ),
        ),
      ],
    );
  }
}

/// 블루투스 리모컨/이어폰 버튼을 조과 카운트 액션(어종별 +1/−1)에 지정하는 화면.
class _RemoteKeyMappingScreen extends StatefulWidget {
  final List<String> species;
  const _RemoteKeyMappingScreen({required this.species});

  @override
  State<_RemoteKeyMappingScreen> createState() => _RemoteKeyMappingScreenState();
}

class _RemoteKeyMappingScreenState extends State<_RemoteKeyMappingScreen> {
  Map<String, int> _map = {};
  // 워치와 함께 쓸 때: true=낚.다 워치 앱이 연결되면 쉬기(권장), false=계속 켜 두기.
  bool _mediaOffWithWatch = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final m = await BtRemoteService.getKeyMap();
    final mediaOff = await BtRemoteService.getMediaOffWithWatch();
    if (mounted) {
      setState(() {
        _map = m;
        _mediaOffWithWatch = mediaOff;
      });
    }
  }

  static const _mediaCodes = {85, 126, 127, 87, 88, 86, 90, 89, 79};

  /// 화면 꺼짐·백그라운드에서 그 키가 들어올 수 있는지(미디어 키만 가능).
  bool _worksInBackground(int code) => _mediaCodes.contains(code);

  /// 재생/정지 계열(play·pause·play_pause·headsethook)을 하나로 합쳐 비교.
  /// 네이티브 CatchLogService.canonicalKey와 동일 기준이어야 중복 판정이 실제 동작과 맞는다.
  int _canonical(int code) =>
      const {85, 126, 127, 79}.contains(code) ? 85 : code;

  /// 액션 키("add:0"/"rem:1"/"rem:last")를 사람이 읽는 라벨로.
  String _actionLabel(String action) {
    if (action == 'rem:last') return '최근 1개 삭제';
    final idx = int.tryParse(action.split(':').last);
    final name = (idx != null && idx >= 0 && idx < widget.species.length)
        ? widget.species[idx]
        : '어종';
    return action.startsWith('add:') ? '$name +1' : '$name −1';
  }
  String _keyLabel(int code) => switch (code) {
        85 || 126 || 127 || 79 => '재생/정지',
        87 => '다음곡',
        88 => '이전곡',
        86 => '정지(stop)',
        90 => '빨리감기',
        89 => '되감기',
        24 => '볼륨 +',
        25 => '볼륨 −',
        _ => '키 $code',
      };

  Future<void> _register(String action) async {
    int? captured;
    bool isMedia = false;
    BtRemoteService.onKey = (kc, media) {
      if (captured != null) return;
      captured = kc;
      isMedia = media;
      Navigator.of(context, rootNavigator: true).pop();
    };
    await BtRemoteService.captureStart();
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('버튼 등록'),
        content: const Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.radio_button_checked, size: 40, color: Colors.redAccent),
            SizedBox(height: 14),
            Text('지금 리모컨 또는 이어폰 버튼을\n한 번 누르세요', textAlign: TextAlign.center),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('취소')),
        ],
      ),
    );
    BtRemoteService.onKey = null;
    await BtRemoteService.captureStop();
    final code = captured;
    if (code == null || !mounted) return;
    // 중복 방지: 같은 버튼(정규화 기준)이 다른 액션에 이미 걸려 있으면 저장하지 않는다.
    String? dupAction;
    for (final e in _map.entries) {
      if (e.key != action && _canonical(e.value) == _canonical(code)) {
        dupAction = e.key;
        break;
      }
    }
    if (dupAction != null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('이 버튼은 이미 "${_actionLabel(dupAction)}"에 등록되어 있어요. '
            '다른 버튼을 사용하거나, 그 등록을 먼저 해제하세요.'),
        duration: const Duration(seconds: 5),
      ));
      return;
    }
    await BtRemoteService.setKey(action, code);
    if (!mounted) return;
    setState(() => _map[action] = code);
    if (!isMedia) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('이 버튼은 미디어 키가 아니라서 화면이 꺼지면 동작하지 않을 수 있어요. '
            '(카운터 화면이 켜져 있을 때만 동작)'),
        duration: Duration(seconds: 5),
      ));
    }
  }

  Future<void> _clear(String action) async {
    await BtRemoteService.clearKey(action);
    if (mounted) setState(() => _map.remove(action));
  }

  Widget _actionRow(String action, String label, {String? hint}) {
    final code = _map[action];
    final warn = code != null && !_worksInBackground(code);
    return ListTile(
      dense: true,
      leading: Text(label,
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
      title: Text(code != null ? _keyLabel(code) : '미지정',
          style: TextStyle(
              color: code != null ? null : Colors.grey,
              fontWeight: code != null ? FontWeight.w600 : FontWeight.normal)),
      subtitle: (hint != null || warn)
          ? Text(
              [?hint, if (warn) '화면 꺼짐 미동작 가능'].join(' · '),
              style: TextStyle(
                  color: warn ? Colors.orange : Colors.grey, fontSize: 12))
          : null,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (code != null)
            IconButton(
                icon: const Icon(Icons.close),
                tooltip: '해제',
                onPressed: () => _clear(action)),
          TextButton(
              onPressed: () => _register(action),
              child: Text(code != null ? '변경' : '등록')),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('블루투스 리모컨 카운트')),
      body: widget.species.isEmpty
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text('먼저 "조과 카운터"에서 어종을 지정하세요.',
                    textAlign: TextAlign.center),
              ),
            )
          : ListView(
              // 맨 아래 '워치와 함께 쓸 때'가 하단 내비게이션 바에 가리지 않게.
              padding: EdgeInsets.only(
                  bottom: MediaQuery.of(context).padding.bottom + 16),
              children: [
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: Text(
                    '블루투스 이어폰·리모컨의 미디어 버튼(재생/정지·다음곡·이전곡 등)으로 '
                    '조과를 셀 수 있습니다. 화면이 꺼진 백그라운드 상태에서도 동작합니다.',
                    style: TextStyle(fontSize: 13, height: 1.5),
                  ),
                ),
                for (int i = 0; i < widget.species.length; i++) ...[
                  const Divider(height: 1),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
                    child: Text(widget.species[i],
                        style: const TextStyle(
                            fontSize: 15, fontWeight: FontWeight.bold)),
                  ),
                  _actionRow('add:$i', '+1'),
                  _actionRow('rem:$i', '−1'),
                ],
                const Divider(height: 1),
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 14, 16, 4),
                  child: Text('공통(마지막 조과 -1)',
                      style: TextStyle(
                          fontSize: 15, fontWeight: FontWeight.bold)),
                ),
                _actionRow('rem:last', '⤺', hint: '최근 1개 삭제(어종 무관)'),
                const Divider(height: 1),
                const Padding(
                  padding: EdgeInsets.fromLTRB(16, 14, 16, 4),
                  child: Text('워치와 함께 쓸 때',
                      style: TextStyle(
                          fontSize: 15, fontWeight: FontWeight.bold)),
                ),
                // 버튼 연동은 휴대폰을 '음악 재생 중'으로 보이게 해서, 워치에 음악 조작 화면이 뜬다.
                RadioGroup<bool>(
                  groupValue: _mediaOffWithWatch,
                  onChanged: (v) async {
                    if (v == null) return;
                    setState(() => _mediaOffWithWatch = v);
                    await BtRemoteService.setMediaOffWithWatch(v);
                  },
                  child: const Column(
                    children: [
                      RadioListTile<bool>(
                        title: Text('낚.다 워치 앱이 연결되면 쉬기 (권장)'),
                        subtitle: Text(
                            '워치에 음악 조작 화면이 뜨지 않고 배터리를 아낍니다. '
                            '카운트는 낚.다 워치 앱으로 하세요'),
                        value: true,
                      ),
                      RadioListTile<bool>(
                        title: Text('계속 켜 두기'),
                        subtitle: Text(
                            '워치를 찬 채로 이어폰 버튼도 쓸 수 있지만, 워치에 음악 조작 화면이 떠서 '
                            '낚.다 워치 카운터를 가리고 배터리를 더 씁니다'),
                        value: false,
                      ),
                    ],
                  ),
                ),
              ],
            ),
    );
  }
}

Future<void> _openMemoEditor(BuildContext context, WidgetRef ref) async {
  final settings = ref.read(settingsProvider).valueOrNull;
  if (settings == null) return;

  final files = await ref
      .read(fileListRepositoryProvider)
      .listFiles(settings.savePath);

  if (!context.mounted) return;

  if (files.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('저장된 메모 파일이 없습니다')),
    );
    return;
  }

  await showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    builder: (_) => _MemoFilePicker(
      files: files,
      onSelect: (file) {
        Navigator.of(context).pop(); // 시트 닫기
        Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => MemoEditorScreen(
            filePath: file.filePath,
            displayName: file.displayName,
          ),
        ));
      },
    ),
  );
}

class _MemoFilePicker extends StatelessWidget {
  final List<FileSummary> files;
  final void Function(FileSummary) onSelect;

  const _MemoFilePicker({required this.files, required this.onSelect});

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    return Padding(
      padding: EdgeInsets.only(bottom: mq.padding.bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Row(
              children: [
                Text('파일 선택',
                    style: Theme.of(context).textTheme.titleMedium),
                const Spacer(),
                IconButton(
                  icon: const Icon(Icons.close),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: mq.size.height * 0.5,
            ),
            child: ListTileTheme(
              data: _subtitleTheme(context),
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: files.length,
                itemBuilder: (_, i) {
                  final file = files[i];
                  return ListTile(
                    leading: const Icon(Icons.description_outlined),
                    title: Text(file.displayName),
                    subtitle: Text('메모 ${file.entryCount}개'),
                    onTap: () => onSelect(file),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _AboutTile extends StatefulWidget {
  @override
  State<_AboutTile> createState() => _AboutTileState();
}

class _AboutTileState extends State<_AboutTile> {
  String _version = '-';
  String _buildTime = '-';
  int _tapCount = 0;
  DateTime? _lastTap;

  @override
  void initState() {
    super.initState();
    getBuildInfo().then((info) {
      if (info != null && mounted) {
        setState(() {
          _version   = info.version;
          _buildTime = info.buildTime;
        });
      }
    });
  }

  // 버전 항목 7회 연타 시 개발자 메뉴 진입
  void _onTap() {
    final now = DateTime.now();
    if (_lastTap != null &&
        now.difference(_lastTap!) > const Duration(seconds: 2)) {
      _tapCount = 0; // 연타가 끊기면 리셋
    }
    _lastTap = now;
    _tapCount++;
    if (_tapCount >= 7) {
      _tapCount = 0;
      Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const _DevMenuSubScreen()),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    // 탭 물결(ripple) 등 시각 피드백을 없애 숨은 기능이 드러나지 않게 한다.
    // 7회 연타는 GestureDetector로 감지(ListTile onTap 미사용).
    return GestureDetector(
      onTap: _onTap,
      child: ListTile(
        leading: const Icon(Icons.info_outline),
        title: Text('버전 $_version'),
        subtitle: Text('빌드: $_buildTime'),
      ),
    );
  }
}

// 버전 7회 연타로 진입하는 개발자 메뉴 (광고 노출 토글 등)
class _DevMenuSubScreen extends ConsumerWidget {
  const _DevMenuSubScreen();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider).valueOrNull;
    final adsEnabled = settings?.adsEnabled ?? false;
    final commuteOn = settings?.commuteAlarmEnabled ?? false;
    final notifier = ref.read(settingsProvider.notifier);
    return Scaffold(
      appBar: AppBar(title: const Text('개발자 메뉴')),
      body: ListView(
        padding: EdgeInsets.only(bottom: MediaQuery.of(context).padding.bottom),
        children: [
          SwitchListTile(
            contentPadding: _kNoChevronPadding,
            secondary: const Icon(Icons.ads_click_outlined),
            title: const Text('광고 노출'),
            subtitle: const Text('끄면 목록·통계 하단의 광고 영역이 숨겨집니다'),
            value: adsEnabled,
            onChanged: (v) => notifier.updateAdsEnabled(v),
          ),
          const Divider(),
          // 일반 설정에서 옮겨 온 항목(자주 쓰지 않는 설정)
          if (settings != null) ...[
            ListTile(
              leading: const Icon(Icons.phishing),
              title: const Text('메모 입력 항목'),
              subtitle: Text(switch (settings.memoComplexity) {
                MemoComplexity.simpleFishing => '낚시(최소): 현장정보 + 메모(조과)',
                MemoComplexity.complexFishing => '낚시(상세): + 태클·선사 정보',
                MemoComplexity.general => '일반메모: 어종·길이 제외',
              }),
              trailing: DropdownButton<MemoComplexity>(
                value: settings.memoComplexity,
                underline: const SizedBox.shrink(),
                items: const [
                  DropdownMenuItem(
                    value: MemoComplexity.simpleFishing,
                    child: Text('낚시(최소)'),
                  ),
                  DropdownMenuItem(
                    value: MemoComplexity.complexFishing,
                    child: Text('낚시(상세)'),
                  ),
                  DropdownMenuItem(
                    value: MemoComplexity.general,
                    child: Text('일반메모'),
                  ),
                ],
                onChanged: (v) {
                  if (v != null) {
                    ref.read(settingsProvider.notifier).updateMemoComplexity(v);
                  }
                },
              ),
            ),
            SwitchListTile(
              contentPadding: _kNoChevronPadding,
              secondary: const Icon(Icons.cloud_upload_outlined),
              title: const Text('AI 학습용 사진 제공'),
              subtitle: const Text(
                '확정한 어종 사진을 익명으로 업로드해 인식 개선에 사용(옵트인)\n켜면 사진 추가 시 어종 추천 기능도 사용할 수 있습니다',
              ),
              value: settings.contributeImages,
              onChanged: (v) async {
                if (v) {
                  final ok = await showDialog<bool>(
                    context: context,
                    builder: (dctx) => AlertDialog(
                      title: const Text('AI 학습용 사진 제공 동의'),
                      content: const Text(
                        '메모에 어종을 확정해 저장할 때, 그 사진과 어종 이름을 익명으로 '
                        '개발자 서버에 전송해 어종 인식 정확도 개선에만 사용합니다.\n\n'
                        '• 위치정보(EXIF GPS)는 제거 후 전송됩니다\n'
                        '• 사진은 512px로 축소되어 전송됩니다\n'
                        '• 계정·개인 식별정보는 전송하지 않습니다\n'
                        '• 언제든 이 설정을 꺼서 중단할 수 있습니다',
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.of(dctx).pop(false),
                          child: const Text('취소'),
                        ),
                        FilledButton(
                          onPressed: () => Navigator.of(dctx).pop(true),
                          child: const Text('동의'),
                        ),
                      ],
                    ),
                  );
                  if (ok != true) return;
                }
                ref.read(settingsProvider.notifier).updateContributeImages(v);
              },
            ),
            SwitchListTile(
              contentPadding: _kNoChevronPadding,
              secondary: const Icon(Icons.add_location_alt_outlined),
              title: const Text('현장 정보 추가 버튼 표시'),
              subtitle: const Text('메인 화면 하단에 현장 정보 추가 버튼을 표시합니다'),
              value: settings.showLocationButton,
              onChanged: (v) => ref
                  .read(settingsProvider.notifier)
                  .updateShowLocationButton(v),
            ),
            ListTile(
              leading: const Icon(Icons.set_meal_outlined),
              title: const Text('어종 목록 관리'),
              subtitle: Text(
                '${settings.visibleFishSpecies.length}/${settings.fishSpecies.length} (선택가능/자동인식)',
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => const _FishSpeciesSubScreen(),
                ),
              ),
            ),
            SwitchListTile(
              contentPadding: _kNoChevronPadding,
              secondary: const Icon(Icons.play_circle_outline),
              title: const Text('앱 실행 시 카운터 자동 시작'),
              subtitle: const Text(
                '앱을 열면 조과 카운터 세션을 자동 시작합니다 · 워치·리모컨으로 바로 기록 (알림·위치가 동작)',
              ),
              value: settings.autoStartCounterOnLaunch,
              onChanged: (v) => ref
                  .read(settingsProvider.notifier)
                  .updateAutoStartCounterOnLaunch(v),
            ),
          ],
          const Divider(),
          // 마스터 토글은 스위치에만 반응. 행을 탭하면 상세 설정 화면으로 이동.
          ListTile(
            leading: const Icon(Icons.train_outlined),
            title: const Text('지하철 출퇴근 알림'),
            subtitle: const Text('탭하여 반경·시간대·지점 등 상세 설정'),
            onTap: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => const _CommuteSettingsScreen())),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Switch(
                  value: commuteOn,
                  onChanged: (v) async {
                    if (v) {
                      // 이미 승인된 권한은 다시 묻지 않음(경로기록과 위치 권한 공유)
                      if (!await Permission.locationWhenInUse.isGranted) {
                        // 백그라운드 위치 사용 전 명시적 공개+동의(정책 요건).
                        if (!context.mounted ||
                            !await ensureLocationDisclosure(context)) {
                          return;
                        }
                        await Permission.locationWhenInUse.request();
                      }
                      if (!await Permission.notification.isGranted) {
                        await Permission.notification.request();
                      }
                    }
                    await notifier.updateCommuteEnabled(v);
                  },
                ),
                const Icon(Icons.chevron_right),
              ],
            ),
          ),
          const Divider(),
          ListTile(
            leading: const Icon(Icons.smart_toy_outlined),
            title: const Text('AI 어종 인식 테스트'),
            subtitle: const Text('사진에서 어종 후보를 추론(모델 검증용)'),
            onTap: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => const SpeciesTestScreen())),
          ),
          ListTile(
            leading: const Icon(Icons.vpn_key_outlined),
            title: const Text('국립해양조사원 API 키'),
            subtitle: Text(
              settings?.khoaApiKey?.isNotEmpty == true
                  ? '사용자 키 적용 중'
                  : '기본 키 사용 중',
            ),
            onTap: () => _showApiKeyDialog(context, ref, settings?.khoaApiKey),
          ),
        ],
      ),
    );
  }
}

// 지하철 출퇴근 알림 상세 설정 (하위 화면)
class _CommuteSettingsScreen extends ConsumerWidget {
  const _CommuteSettingsScreen();

  static String _hhmm(int minutes) =>
      '${(minutes ~/ 60).toString().padLeft(2, '0')}:${(minutes % 60).toString().padLeft(2, '0')}';

  static const _soundLabels = {
    CommuteSoundMode.vibrateOnly: '진동만',
    CommuteSoundMode.vibrateBell: '진동+벨',
    CommuteSoundMode.bell: '벨',
    CommuteSoundMode.silent: '무음',
    CommuteSoundMode.systemDefault: '안드로이드 설정 따름',
  };

  static const _windowLabels = {
    CommuteWindow.am: '출근',
    CommuteWindow.pm: '퇴근',
    CommuteWindow.custom: '지정',
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(settingsProvider).valueOrNull;
    final notifier = ref.read(settingsProvider.notifier);
    if (s == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    Future<void> pickRange(
        int start, int end, void Function(int, int) onPicked) async {
      final st = await showTimePicker(
        context: context,
        helpText: '시작 시간',
        initialTime: TimeOfDay(hour: start ~/ 60, minute: start % 60),
      );
      if (st == null) return;
      if (!context.mounted) return;
      final en = await showTimePicker(
        context: context,
        helpText: '종료 시간',
        initialTime: TimeOfDay(hour: end ~/ 60, minute: end % 60),
      );
      if (en == null) return;
      onPicked(st.hour * 60 + st.minute, en.hour * 60 + en.minute);
    }

    Future<void> goToPinOnMap(CommutePin p) async {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('지도로 이동'),
          content: const Text('지도상의 GPS 위치로 이동합니다.'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('취소')),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('확인')),
          ],
        ),
      );
      if (ok != true || !context.mounted) return;
      Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => MapScreen(targetLat: p.lat, targetLng: p.lng),
      ));
    }

    Widget windowTile({
      required String name,
      required IconData icon,
      required bool enabled,
      required int start,
      required int end,
      required ValueChanged<bool> onToggle,
      required void Function(int, int) onTime,
    }) {
      return ListTile(
        leading: Icon(icon),
        title: Text(name),
        subtitle: Text('${_hhmm(start)} ~ ${_hhmm(end)}'),
        onTap: () => pickRange(start, end, onTime),
        trailing: Switch(value: enabled, onChanged: onToggle),
      );
    }

    return Scaffold(
      appBar: AppBar(title: const Text('지하철 출퇴근 알림')),
      body: ListView(
        padding: EdgeInsets.only(bottom: MediaQuery.of(context).padding.bottom),
        children: [
          _CommuteRadiusSlider(value: s.commuteRadius),
          ListTile(
            leading: const Icon(Icons.volume_up_outlined),
            title: const Text('알림음'),
            trailing: DropdownButton<CommuteSoundMode>(
              value: s.commuteSoundMode,
              onChanged: (m) {
                if (m != null) notifier.updateCommuteSound(m);
              },
              items: CommuteSoundMode.values
                  .map((m) =>
                      DropdownMenuItem(value: m, child: Text(_soundLabels[m]!)))
                  .toList(),
            ),
          ),
          SwitchListTile(
            secondary: const Icon(Icons.calendar_today_outlined),
            title: const Text('평일만 감시'),
            value: s.commuteWeekdaysOnly,
            onChanged: (v) => notifier.updateCommuteWeekdaysOnly(v),
          ),
          const Divider(),
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Text('감시 시간대 (각각 켜고/끄기, 탭하여 시간 변경)',
                style: TextStyle(fontWeight: FontWeight.w600)),
          ),
          windowTile(
            name: '출근',
            icon: Icons.wb_sunny_outlined,
            enabled: s.commuteAmEnabled,
            start: s.commuteAmStart,
            end: s.commuteAmEnd,
            onToggle: (v) => notifier.updateCommuteWindowEnabled(am: v),
            onTime: (a, b) => notifier.updateCommuteWindow(amStart: a, amEnd: b),
          ),
          windowTile(
            name: '퇴근',
            icon: Icons.nightlight_outlined,
            enabled: s.commutePmEnabled,
            start: s.commutePmStart,
            end: s.commutePmEnd,
            onToggle: (v) => notifier.updateCommuteWindowEnabled(pm: v),
            onTime: (a, b) => notifier.updateCommuteWindow(pmStart: a, pmEnd: b),
          ),
          windowTile(
            name: '사용자지정',
            icon: Icons.more_time_outlined,
            enabled: s.commuteCustomEnabled,
            start: s.commuteCustomStart,
            end: s.commuteCustomEnd,
            onToggle: (v) => notifier.updateCommuteWindowEnabled(custom: v),
            onTime: (a, b) =>
                notifier.updateCommuteWindow(customStart: a, customEnd: b),
          ),
          const Divider(),
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: Text('알림 지점 (최대 3개)',
                style: TextStyle(fontWeight: FontWeight.w600)),
          ),
          if (s.commutePins.isEmpty)
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Text('지도 화면에서 위치를 길게 눌러 지점을 추가하세요.',
                  style: TextStyle(fontSize: 13, color: Colors.grey)),
            )
          else
            ...List.generate(s.commutePins.length, (i) {
              final p = s.commutePins[i];
              return ListTile(
                dense: true,
                leading: IconButton(
                  icon: const Icon(Icons.place_outlined),
                  tooltip: '지도에서 위치 보기',
                  onPressed: () => goToPinOnMap(p),
                ),
                title: Text(p.label.isNotEmpty ? p.label : '지점 ${i + 1}'),
                subtitle: Text(
                    '${p.lat.toStringAsFixed(5)}, ${p.lng.toStringAsFixed(5)}'),
                onTap: () => _editPinLabel(context, ref, i, p.label),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    DropdownButton<CommuteWindow>(
                      value: p.window,
                      isDense: true,
                      underline: const SizedBox.shrink(),
                      onChanged: (w) {
                        if (w != null) {
                          notifier.updateCommutePinWindow(i, w);
                        }
                      },
                      items: CommuteWindow.values
                          .map((w) => DropdownMenuItem(
                              value: w, child: Text(_windowLabels[w]!)))
                          .toList(),
                    ),
                    IconButton(
                      icon: const Icon(Icons.delete_outline),
                      tooltip: '삭제',
                      onPressed: () => notifier.removeCommutePin(i),
                    ),
                  ],
                ),
              );
            }),
        ],
      ),
    );
  }

  Future<void> _editPinLabel(
      BuildContext context, WidgetRef ref, int index, String current) async {
    final ctrl = TextEditingController(text: current);
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('지점 명칭'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: '예: 집, 회사, 강남역',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('취소')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
              child: const Text('저장')),
        ],
      ),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) => ctrl.dispose());
    if (result != null) {
      await ref.read(settingsProvider.notifier).updateCommutePinLabel(index, result);
    }
  }
}

// ignore: unused_element
Future<void> _showSupportSheet(BuildContext context) async {
  await showModalBottomSheet(
    context: context,
    builder: (_) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Text('개발자 후원하기',
                style: Theme.of(context).textTheme.titleMedium),
          ),
          const Divider(height: 1),
          _SupportItem(
            icon: Icons.coffee_outlined,
            label: '커피 한 잔 후원하기',
            amount: '3,000원',
            url: 'https://qr.kakaopay.com/FLGjWrHDR5dc08966',
          ),
          _SupportItem(
            icon: Icons.set_meal_outlined,
            label: '낚시 미끼 한 봉지 후원하기',
            amount: '5,000원',
            url: 'https://qr.kakaopay.com/FLGjWrHDR9c404708',
          ),
          _SupportItem(
            icon: Icons.edit_outlined,
            label: '후원금 직접 입력하기',
            amount: '직접 입력',
            url: 'https://qr.kakaopay.com/FLGjWrHDR',
          ),
          const SizedBox(height: 8),
        ],
      ),
    ),
  );
}

class _SupportItem extends StatelessWidget {
  final IconData icon;
  final String label;
  final String amount;
  final String url;

  const _SupportItem({
    required this.icon,
    required this.label,
    required this.amount,
    required this.url,
  });

  @override
  Widget build(BuildContext context) {
    return ListTile(
      leading: Icon(icon),
      title: Text(label),
      subtitle: Text(amount, style: _subtitleTheme(context).subtitleTextStyle),
      onTap: () async {
        Navigator.of(context).pop();
        final uri = Uri.parse(url);
        if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('카카오페이를 열 수 없습니다')),
            );
          }
        }
      },
    );
  }
}

/// 하위 메뉴가 없는 토글 행: '>'(24dp) 자리만큼 오른쪽을 비워
/// 하위 메뉴가 있는 행(토글 + '>')과 토글 위치를 맞춘다(M3 기본 끝 여백 24 + 24).
const _kNoChevronPadding = EdgeInsetsDirectional.only(start: 16, end: 48);

ListTileThemeData _subtitleTheme(BuildContext ctx) => ListTileThemeData(
  subtitleTextStyle: TextStyle(
    fontSize: 13,
    color: Theme.of(ctx).colorScheme.onSurface.withValues(alpha: 0.6),
  ),
);

// ── 백업 하위 화면 ───────────────────────────────────────────────

/// 백업/복원 동기화 범위. 설정만 ⊂ 설정+메모 ⊂ 설정+메모+사진.
enum _SyncScope { settings, memo, photo }

String _scopeLabel(_SyncScope s) => switch (s) {
      _SyncScope.settings => '설정만',
      _SyncScope.memo => '설정 + 메모',
      _SyncScope.photo => '설정 + 메모 + 사진',
    };

class _BackupSubScreen extends ConsumerWidget {
  const _BackupSubScreen();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final backupAsync = ref.watch(backupProvider);
    final settingsAsync = ref.watch(settingsProvider);
    final backupProgress = ref.watch(backupProgressProvider);
    final isBacking = backupProgress != null;
    final restoreProgress = ref.watch(restoreProgressProvider);
    final isRestoring = restoreProgress != null;

    return Scaffold(
      appBar: AppBar(title: const Text('백업 및 동기화')),
      body: backupAsync.when(
        skipLoadingOnReload: true,
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('오류: $e')),
        data: (backup) {
          final settings = settingsAsync.valueOrNull;
          final scope = !backup.memoIncluded
              ? _SyncScope.settings
              : (backup.includeMedia ? _SyncScope.photo : _SyncScope.memo);
          return ListTileTheme(
            data: _subtitleTheme(context),
            child: ListView(
              padding: EdgeInsets.only(bottom: MediaQuery.of(context).padding.bottom),
              children: [
                ListTile(
                  leading: const Icon(Icons.cloud_outlined),
                  title: const Text('구글 드라이브 동기화'),
                  subtitle: Text(
                    backup.enabled && backup.accountEmail != null
                        ? backup.accountEmail!
                        : '설정 화면에서 동기화를 켜면 계정·범위가 표시됩니다',
                  ),
                ),
                if (backup.enabled) ...[
                  const Divider(indent: 16, endIndent: 16),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                    child: Text('동기화 범위',
                        style: Theme.of(context).textTheme.labelMedium),
                  ),
                  RadioGroup<_SyncScope>(
                    groupValue: scope,
                    onChanged: (v) {
                      if (v == null) return;
                      ref.read(backupProvider.notifier).setScope(
                            memoIncluded: v != _SyncScope.settings,
                            includeMedia: v == _SyncScope.photo,
                          );
                    },
                    child: const Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        RadioListTile<_SyncScope>(
                          title: Text('설정만'),
                          subtitle: Text('추임새·워터마크 등 앱 설정만 (가장 빠름)'),
                          value: _SyncScope.settings,
                        ),
                        RadioListTile<_SyncScope>(
                          title: Text('설정 + 메모'),
                          subtitle: Text('설정과 메모(.md) 기록까지'),
                          value: _SyncScope.memo,
                        ),
                        RadioListTile<_SyncScope>(
                          title: Text('설정 + 메모 + 사진'),
                          subtitle: Text('사진·동영상까지 전부 (가장 느림)'),
                          value: _SyncScope.photo,
                        ),
                      ],
                    ),
                  ),
                  const Divider(indent: 16, endIndent: 16),
                  SwitchListTile(
                    secondary: const Icon(Icons.wifi),
                    title: const Text('Wi-Fi에서만 백업'),
                    subtitle: Text((settings?.driveBackupWifiOnly ?? true)
                        ? '모바일 데이터에서는 백업하지 않습니다'
                        : '모바일 데이터에서도 백업합니다 (사진·동영상은 데이터 사용량이 클 수 있음)'),
                    value: settings?.driveBackupWifiOnly ?? true,
                    onChanged: (v) =>
                        ref.read(backupProvider.notifier).setWifiOnly(v),
                  ),
                  const Divider(indent: 16, endIndent: 16),
                  ListTile(
                    leading: Icon(
                      backup.lastSyncSuccess == false
                          ? Icons.sync_problem_outlined
                          : Icons.check_circle_outline,
                      color: backup.lastSyncSuccess == false ? Colors.orange : null,
                    ),
                    title: const Text('마지막 동기화'),
                    subtitle: Text(backup.lastSyncAt != null
                        ? _fmtDateTime(backup.lastSyncAt!)
                            + (backup.lastSyncSuccess == false ? ' (실패)' : ' ✓')
                        : '없음'),
                  ),
                  ListTile(
                    leading: Icon(Icons.cloud_upload_outlined,
                        color: isBacking ? Theme.of(context).disabledColor : null),
                    title: const Text('이 범위로 백업'),
                    subtitle: isBacking
                        ? Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const SizedBox(height: 4),
                              LinearProgressIndicator(
                                value: backupProgress.$2 > 0
                                    ? backupProgress.$1 / backupProgress.$2
                                    : null,
                              ),
                              const SizedBox(height: 4),
                              Text(backupProgress.$2 > 0
                                  ? '${backupProgress.$1} / ${backupProgress.$2} 파일'
                                  : '준비 중...'),
                            ],
                          )
                        : Text('${_scopeLabel(scope)}을(를) 드라이브에 올립니다'),
                    trailing: isBacking ? null : const Icon(Icons.chevron_right),
                    onTap: isBacking
                        ? null
                        : () => _showBackupDialog(
                            context, ref, scope, settings?.savePath ?? ''),
                  ),
                  ListTile(
                    leading: Icon(Icons.restore_outlined,
                        color: isRestoring ? Theme.of(context).disabledColor : null),
                    title: const Text('이 범위로 복원'),
                    subtitle: isRestoring
                        ? Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const SizedBox(height: 4),
                              LinearProgressIndicator(
                                value: restoreProgress.$2 > 0
                                    ? restoreProgress.$1 / restoreProgress.$2
                                    : null,
                              ),
                              const SizedBox(height: 4),
                              Text(restoreProgress.$2 > 0
                                  ? '${restoreProgress.$1} / ${restoreProgress.$2} 파일'
                                  : '준비 중...'),
                            ],
                          )
                        : Text('드라이브에서 ${_scopeLabel(scope)}을(를) 가져옵니다'),
                    trailing: isRestoring ? null : const Icon(Icons.chevron_right),
                    onTap: isRestoring
                        ? null
                        : () => _showRestoreDialog(
                            context, ref, scope, settings?.savePath ?? ''),
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }

  Future<void> _showBackupDialog(
      BuildContext context, WidgetRef ref, _SyncScope scope, String savePath) async {
    if (scope != _SyncScope.settings && savePath.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('먼저 메모 저장 위치를 설정해 주세요')),
      );
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('백업'),
        content: Text(
          '${_scopeLabel(scope)}을(를) 구글 드라이브에 올립니다.\nWi-Fi 연결이 필요합니다.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('취소'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('백업'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;

    final notifier = ref.read(backupProvider.notifier);
    if (scope == _SyncScope.settings) {
      final r = await notifier.backupSettingsOnly();
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(r.skippedNoWifi
            ? 'Wi-Fi에 연결되지 않아 백업을 건너뜁니다'
            : (r.ok ? '설정 백업 완료' : '백업 실패')),
      ));
      return;
    }
    final result = await notifier.backupAll(savePath);
    if (!context.mounted) return;
    if (result.skippedNoWifi) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Wi-Fi에 연결되지 않아 백업을 건너뜁니다')),
      );
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(
          result.skipped > 0
              ? '${result.succeeded}개 업로드, ${result.skipped}개 이미 최신 상태'
              : '${result.succeeded}/${result.total}개 파일 백업 완료',
        )),
      );
    }
  }

  Future<void> _showRestoreDialog(
      BuildContext context, WidgetRef ref, _SyncScope scope, String savePath) async {
    if (scope != _SyncScope.settings && savePath.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('먼저 메모 저장 위치를 설정해 주세요')),
      );
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('복원'),
        content: Text(scope == _SyncScope.settings
            ? '메모·사진은 그대로 두고\n설정(출퇴근·카운터·워터마크)만\n드라이브 백업에서 복원합니다.'
            : '드라이브의 ${_scopeLabel(scope)}을(를) 로컬과 날짜 기준으로 병합합니다.\n'
                '로컬에만 있는 데이터는 유지됩니다.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('취소'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('복원'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;

    final notifier = ref.read(backupProvider.notifier);
    try {
      if (scope == _SyncScope.settings) {
        final r = await notifier.restoreSettingsOnly();
        if (!context.mounted) return;
        if (!r.any) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('복원할 설정 백업이 없습니다')),
          );
          return;
        }
        final parts = <String>[];
        if (r.commuteRestored) parts.add('출퇴근');
        if (r.counterRestored) parts.add('카운터');
        if (r.watermarkRestored) parts.add('워터마크');
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('${parts.join(', ')} 설정 복원 완료')),
        );
        return;
      }
      final result = await notifier.restore(savePath);
      if (!context.mounted) return;
      final mediaAlreadyLocal = result.mediaDriveTotal - result.mediaRestored;
      final parts = <String>[];
      if (result.mediaRestored > 0) parts.add('미디어 ${result.mediaRestored}개 복원');
      if (mediaAlreadyLocal > 0) parts.add('$mediaAlreadyLocal개 이미 로컬');
      if (result.commuteRestored) parts.add('출퇴근 지점 복원');
      if (result.counterRestored) parts.add('카운터 설정 복원');
      if (result.watermarkRestored) parts.add('워터마크 복원');
      final extra = parts.isNotEmpty ? ', ${parts.join(', ')}' : '';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('메모 ${result.filesRestored}개 복원$extra')),
      );
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('복원 실패: $e')),
        );
      }
    }
  }

  String _fmtDateTime(DateTime dt) {
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    final h = dt.hour.toString().padLeft(2, '0');
    final mi = dt.minute.toString().padLeft(2, '0');
    return '${dt.year}-$m-$d $h:$mi';
  }
}

class _SectionHeader extends StatelessWidget {
  final String label;
  const _SectionHeader({required this.label});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: Theme.of(context).colorScheme.primary,
          letterSpacing: 0.5,
        ),
      ),
    );
  }
}
