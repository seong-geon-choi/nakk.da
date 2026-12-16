import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:url_launcher/url_launcher.dart';
import 'settings_provider.dart';
import '../../backup/presentation/backup_provider.dart';
import 'watermark_settings_screen.dart';
import 'watch_settings_screen.dart';
import '../../species_ai/presentation/species_test_screen.dart';
import '../../permission/presentation/permission_provider.dart';
import '../../file_list/presentation/file_list_provider.dart';
import '../../file_list/domain/models/file_summary.dart';
import '../../memo/presentation/memo_editor_screen.dart';
import '../../../core/constants/api_keys.dart';
import '../../../core/utils/media_scanner.dart';
import '../../../core/services/error_log.dart';
import '../../../core/services/tracking_service.dart';
import '../../../core/services/bt_remote_service.dart';
import '../../../core/services/catch_log_service.dart';
import '../../../core/services/video_tools.dart';
import '../../../core/widgets/ad_banner_slot.dart';
import '../../../core/ads/ad_pause.dart';
import '../../../core/ads/rewarded_ad_free.dart';
import '../../../core/utils/date_formatter.dart';
import '../../permission/presentation/permission_center.dart';
import '../../location/presentation/location_provider.dart';
import '../../tide/data/tide_alarm_service.dart';
import '../../tide/presentation/tide_alarm_settings_screen.dart';
import '../../permission/presentation/permission_items.dart';
import '../../../core/widgets/confirm_dialog.dart';
import '../../../core/widgets/app_toast.dart';

part 'settings_options.dart';
part 'settings_sound_remote.dart';
part 'settings_about_dev.dart';
part 'settings_backup.dart';

/// 사용 설명서(GitHub Pages, 저장소 docs/).
const _kManualUrl = 'https://seong-geon-choi.github.io/nakk.da/';
// 개인정보처리방침에 공개된 문의 주소.
const _kContactEmail = 'sgchoisg@gmail.com';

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
        showAppToast(context, '알림 권한이 없어 물때 알림을 보낼 수 없습니다. 설정에서 알림을 허용해 주세요.');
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
                          showAppToast(context, '구글 로그인 실패: ${result.error}');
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

            // 광고가 켜진 사용자에게만: 보상형 광고 1편 = 24시간 광고 끄기.
            if (settings.adsEnabled) ...[
              const SizedBox(height: 16),
              const _SectionHeader(label: '광고'),
              const _AdFreeTile(),
            ],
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
                  showAppToast(context, '사용 설명서를 열 수 없습니다');
                }
              },
            ),
            ListTile(
              leading: const Icon(Icons.bug_report_outlined),
              title: const Text('문제 보내기'),
              subtitle: const Text('앱 정보와 최근 오류 기록을 메일로 보냅니다'),
              trailing: const Icon(Icons.open_in_new),
              onTap: () => _sendProblemReport(context),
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

/// '문제 보내기': 앱 버전·기기·최근 오류 기록을 담아 메일 앱을 연다.
/// 메일 앱이 없으면 같은 내용을 클립보드에 복사한다.
Future<void> _sendProblemReport(BuildContext context) async {
  final info = await getBuildInfo();
  final log = await ErrorLog.instance.read();
  final body = buildProblemReportBody(
    version: info?.version ?? '-',
    device: info?.device ?? '-',
    log: log,
  );
  final uri = Uri(
    scheme: 'mailto',
    path: _kContactEmail,
    query: 'subject=${Uri.encodeComponent('[낚.다] 문제 신고')}'
        '&body=${Uri.encodeComponent(body)}',
  );
  final ok = await launchUrl(uri, mode: LaunchMode.externalApplication)
      .catchError((_) => false);
  if (ok) return;
  await Clipboard.setData(ClipboardData(text: '받는 사람: $_kContactEmail\n\n$body'));
  if (context.mounted) {
    showAppToast(context, '메일 앱을 열 수 없어 내용을 복사했습니다');
  }
}

/// 문제 신고 메일 본문. 오류 기록은 마지막 약 3,000자만 넣는다.
@visibleForTesting
String buildProblemReportBody({
  required String version,
  required String device,
  required String log,
}) {
  final tail = tailEntries(log.trim(), 3000);
  return '어떤 화면에서 무엇을 했을 때 문제가 생겼는지 적어 주세요.\n\n\n\n'
      '---- 앱 정보 ----\n'
      '버전: $version\n'
      '기기: $device\n\n'
      '---- 최근 오류 기록 ----\n'
      '${tail.isEmpty ? '(기록된 오류 없음)' : tail}\n';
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

/// 하위 메뉴가 없는 토글 행: '>'(24dp) 자리만큼 오른쪽을 비워
/// 하위 메뉴가 있는 행(토글 + '>')과 토글 위치를 맞춘다(M3 기본 끝 여백 24 + 24).
const _kNoChevronPadding = EdgeInsetsDirectional.only(start: 16, end: 48);

ListTileThemeData _subtitleTheme(BuildContext ctx) => ListTileThemeData(
  subtitleTextStyle: TextStyle(
    fontSize: 13,
    color: Theme.of(ctx).colorScheme.onSurface.withValues(alpha: 0.6),
  ),
);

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
