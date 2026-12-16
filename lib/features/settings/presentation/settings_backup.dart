part of 'settings_screen.dart';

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
      showAppToast(context, '먼저 메모 저장 위치를 설정해 주세요');
      return;
    }
    final confirmed = await ConfirmDialog.show(
      context,
      title: '백업',
      content: '${_scopeLabel(scope)}을(를) 구글 드라이브에 올립니다.\nWi-Fi 연결이 필요합니다.',
      confirmLabel: '백업',
    );
    if (confirmed != true || !context.mounted) return;

    final notifier = ref.read(backupProvider.notifier);
    if (scope == _SyncScope.settings) {
      final r = await notifier.backupSettingsOnly();
      if (!context.mounted) return;
      showAppToast(context, r.skippedNoWifi
            ? 'Wi-Fi에 연결되지 않아 백업을 건너뜁니다'
            : (r.ok ? '설정 백업 완료' : '백업 실패'));
      return;
    }
    final result = await notifier.backupAll(savePath);
    if (!context.mounted) return;
    if (result.skippedNoWifi) {
      showAppToast(context, 'Wi-Fi에 연결되지 않아 백업을 건너뜁니다');
    } else {
      showAppToast(context, result.skipped > 0
              ? '${result.succeeded}개 업로드, ${result.skipped}개 이미 최신 상태'
              : '${result.succeeded}/${result.total}개 파일 백업 완료');
    }
  }

  Future<void> _showRestoreDialog(
      BuildContext context, WidgetRef ref, _SyncScope scope, String savePath) async {
    if (scope != _SyncScope.settings && savePath.isEmpty) {
      showAppToast(context, '먼저 메모 저장 위치를 설정해 주세요');
      return;
    }
    final confirmed = await ConfirmDialog.show(
      context,
      title: '복원',
      content: scope == _SyncScope.settings
            ? '메모·사진은 그대로 두고\n설정(프리셋·카운터·워터마크)만\n드라이브 백업에서 복원합니다.'
            : '드라이브의 ${_scopeLabel(scope)}을(를) 로컬과 날짜 기준으로 병합합니다.\n'
                '로컬에만 있는 데이터는 유지됩니다.',
      confirmLabel: '복원',
    );
    if (confirmed != true || !context.mounted) return;

    final notifier = ref.read(backupProvider.notifier);
    try {
      if (scope == _SyncScope.settings) {
        final r = await notifier.restoreSettingsOnly();
        if (!context.mounted) return;
        if (!r.any) {
          showAppToast(context, '복원할 설정 백업이 없습니다');
          return;
        }
        final parts = <String>[];
        if (r.presetRestored) parts.add('프리셋');
        if (r.counterRestored) parts.add('카운터');
        if (r.watermarkRestored) parts.add('워터마크');
        showAppToast(context, '${parts.join(', ')} 설정 복원 완료');
        return;
      }
      final result = await notifier.restore(savePath);
      if (!context.mounted) return;
      final mediaAlreadyLocal = result.mediaDriveTotal - result.mediaRestored;
      final parts = <String>[];
      if (result.mediaRestored > 0) parts.add('미디어 ${result.mediaRestored}개 복원');
      if (mediaAlreadyLocal > 0) parts.add('$mediaAlreadyLocal개 이미 로컬');
      if (result.presetRestored) parts.add('프리셋 복원');
      if (result.counterRestored) parts.add('카운터 설정 복원');
      if (result.watermarkRestored) parts.add('워터마크 복원');
      final extra = parts.isNotEmpty ? ', ${parts.join(', ')}' : '';
      showAppToast(context, '메모 ${result.filesRestored}개 복원$extra');
    } catch (e) {
      if (context.mounted) {
        showAppToast(context, '복원 실패: $e');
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
