part of 'settings_screen.dart';

Future<void> _openMemoEditor(BuildContext context, WidgetRef ref) async {
  final settings = ref.read(settingsProvider).valueOrNull;
  if (settings == null) return;

  final files = await ref
      .read(fileListRepositoryProvider)
      .listFiles(settings.savePath);

  if (!context.mounted) return;

  if (files.isEmpty) {
    showAppToast(context, '저장된 메모 파일이 없습니다');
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

/// '광고 하루 끄기': 보상형 광고를 끝까지 보면 24시간 동안 배너·목록 광고를 숨긴다.
class _AdFreeTile extends ConsumerStatefulWidget {
  const _AdFreeTile();

  @override
  ConsumerState<_AdFreeTile> createState() => _AdFreeTileState();
}

class _AdFreeTileState extends ConsumerState<_AdFreeTile> {
  bool _loading = false;

  Future<void> _watch() async {
    setState(() => _loading = true);
    final earned = await showRewardedAdForAdFree();
    if (!mounted) return;
    setState(() => _loading = false);
    if (earned) {
      await ref
          .read(adPauseProvider.notifier)
          .pauseFor(AdPauseNotifier.rewardDuration);
      if (mounted) showAppToast(context, '24시간 동안 광고가 보이지 않습니다. 감사합니다!');
    } else {
      showAppToast(context, '광고를 끝까지 보지 않았거나 불러오지 못했습니다');
    }
  }

  @override
  Widget build(BuildContext context) {
    final until = ref.watch(adPauseProvider);
    final paused = isAdPaused(until, DateTime.now());
    return ListTile(
      leading: const Icon(Icons.hide_source),
      title: const Text('광고 하루 끄기'),
      subtitle: Text(paused
          ? '광고 꺼짐 · ${until!.month}/${until.day} ${DateFormatter.toTimeString(until)}까지 (한 편 더 보면 24시간 연장)'
          : '광고 한 편을 끝까지 보면 24시간 동안 광고가 보이지 않습니다'),
      trailing: _loading
          ? const SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.play_circle_outline),
      onTap: _loading ? null : _watch,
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
                  final ok = await ConfirmDialog.show(
                    context,
                    title: 'AI 학습용 사진 제공 동의',
                    content: '메모에 어종을 확정해 저장할 때, 그 사진과 어종 이름을 익명으로 '
                        '개발자 서버에 전송해 어종 인식 정확도 개선에만 사용합니다.\n\n'
                        '• 위치정보(EXIF GPS)는 제거 후 전송됩니다\n'
                        '• 사진은 512px로 축소되어 전송됩니다\n'
                        '• 계정·개인 식별정보는 전송하지 않습니다\n'
                        '• 언제든 이 설정을 꺼서 중단할 수 있습니다',
                    confirmLabel: '동의',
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
            showAppToast(context, '카카오페이를 열 수 없습니다');
          }
        }
      },
    );
  }
}
