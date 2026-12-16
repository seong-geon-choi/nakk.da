import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../core/router/app_router.dart';
import '../../core/widgets/action_button.dart';
import '../../core/widgets/ad_banner_slot.dart';
import '../../core/services/accessibility_service.dart';
import '../../core/services/tracking_service.dart';
import '../../core/services/catch_log_service.dart';
import '../../core/widgets/confirm_dialog.dart';
import '../../core/widgets/empty_state_view.dart';
import '../../core/widgets/media_gallery_screen.dart';
import '../../core/widgets/memo_entry_card.dart';
import '../../core/widgets/location_status_card.dart';
import '../../core/widgets/location_share_card.dart';
import '../../core/utils/widget_capture.dart';
import '../../core/utils/date_formatter.dart';
import '../../features/memo/domain/models/memo_entry.dart';
import '../../features/memo/domain/models/day_file.dart';
import '../../features/location/domain/models/location_status.dart';
import '../../features/permission/presentation/location_disclosure.dart';
import '../../features/tide/domain/models/tide_station.dart';
import '../../features/tide/data/tide_alarm_service.dart';
import '../../features/memo/presentation/memo_provider.dart';
import '../../features/backup/presentation/backup_provider.dart';
import '../../features/memo/presentation/memo_input_sheet.dart';
import '../../features/memo/presentation/location_edit_sheet.dart';
import '../../features/memo/presentation/outing_edit_sheet.dart';
import '../../features/settings/presentation/settings_provider.dart';
import '../../features/location/presentation/location_provider.dart';
import '../../features/file_list/presentation/file_list_provider.dart';
import '../../features/file_list/domain/models/file_summary.dart';
import '../../core/utils/file_name_parser.dart';
import '../../core/utils/media_scanner.dart';
import '../../core/utils/species_detector.dart';
import '../../core/utils/exif_utils.dart';
import '../../core/widgets/memo_date_picker_dialog.dart';
import '../../core/services/saf_service.dart';
import '../../core/services/memo_share_service.dart';
import '../../core/services/app_update_service.dart';
import '../../core/widgets/app_toast.dart';
import '../../core/widgets/share_pick_sheet.dart';
import '../../core/widgets/catch_tide_chart.dart';
import '../../features/memo/domain/day_file_digest.dart';
import '../../features/memo/presentation/day_file_digest_view.dart';
import '../../core/services/watch_settings_service.dart';
// import '../../core/widgets/check_mark.dart'; // '좌표 찍기' 비활성화로 미사용
import 'dart:io';
import 'package:geolocator/geolocator.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:share_plus/share_plus.dart';

part 'home_fabs.dart';
part 'day_memo_screen.dart';

/// 당일 현황 블록 중 물때가 가장 많은 것을 조위 그래프용으로 선택(물때명 포함).
({List<TideEvent> tides, String? name}) _outingTideInfo(DayFile? dayFile) {
  if (dayFile == null) return (tides: const [], name: null);
  List<TideEvent> best = const [];
  String? name;
  for (final loc in dayFile.locationBlocks) {
    if (loc.tides.length > best.length) {
      best = loc.tides;
      name = loc.tideName;
    }
  }
  return (tides: best, name: name);
}

/// 하루치 메모를 시스템 공유 시트로 내보낸다(블로그/카페 등 사용자가 앱 선택).
/// 떠 있는 버튼(현장 정보·경로 기록·카운터)이 놓이는 영역(제목 줄과 아래 메뉴 사이)의 높이.
class _FabArea extends InheritedWidget {
  final double height;
  const _FabArea({required this.height, required super.child});

  static double of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_FabArea>()?.height ??
      double.infinity;

  @override
  bool updateShouldNotify(_FabArea old) => old.height != height;
}

/// 떠 있는 버튼의 위치. [slot]: 0=현장 정보, 1=경로 기록, 2=카운터.
/// - 가로 화면 등 영역이 낮아 세 버튼을 세로로 쌓을 수 없으면(compact) 오른쪽 아래에 가로로 나란히 둔다
///   (이때는 끌어 옮기기를 막아 세로 화면에서 정한 위치를 보존).
/// - 내비게이션 바(왼쪽·오른쪽)에 가리지 않게 시스템 바 폭을 더하고, 영역 안에 들어오게 제한한다.
({double right, double bottom, bool compact}) _fabPlace(
    BuildContext context, double right, double bottom, int slot) {
  final mq = MediaQuery.of(context);
  final l = mq.viewPadding.left;
  final r = mq.viewPadding.right;
  final area = _FabArea.of(context);
  const size = 60.0, gap = 12.0;
  if (area < 3 * (size + gap) + 16) {
    return (right: r + 16 + slot * (size + gap), bottom: 12.0, compact: true);
  }
  final maxRight = (mq.size.width - 64.0 - l - r).clamp(0.0, double.infinity);
  final maxBottom = (area - 64.0).clamp(0.0, double.infinity);
  return (
    right: r + right.clamp(0.0, maxRight).toDouble(),
    bottom: bottom.clamp(0.0, maxBottom).toDouble(),
    compact: false,
  );
}

Future<void> _shareDayMemo(
  BuildContext context, {
  required List<dynamic> blocks,
  required String displayName,
  required String savePath,
}) async {
  if (blocks.isEmpty) {
    showAppToast(context, '공유할 메모가 없습니다');
    return;
  }
  // 보낼 사진·영상과 글·현장정보 카드 포함 여부를 고른다(기본 전체).
  final media = <MediaGalleryItem>[
    for (final b in blocks)
      if (b is MemoEntry) ?MediaGalleryItem.fromPaths(b.photoPath, b.videoPath),
  ];
  final pick = await SharePickSheet.show(
    context,
    items: media,
    savePath: savePath,
    hasEnvCards: blocks.any((b) => b is LocationStatus),
  );
  if (pick == null || !context.mounted) return;
  // 공유 시트가 뜨는 즉시(카페 앱으로 넘어가기 직전) 안내가 보이도록 share 호출 전에 표시.
  // 공유 시트로 배경이 어두워지므로 강조형으로 띄운다.
  if (pick.withText) {
    showAppToast(
      context,
      '본문은 클립보드에 복사됨 · 사진 위치를 조정해 주세요',
      duration: const Duration(seconds: 3),
      emphasized: true,
    );
  }
  // 현장정보 블록을 카드 이미지로 캡처해 함께 첨부
  final envCards = pick.withEnvCards
      ? await _captureEnvCards(context, blocks)
      : const <XFile>[];
  await MemoShareService().shareDay(
    blocks: blocks,
    displayName: displayName,
    savePath: savePath,
    media: pick.media,
    includeText: pick.withText,
    extraImages: envCards,
  );
}

/// 현장정보(LocationStatus) 블록을 상세 카드 이미지(PNG)로 캡처한다.
/// 실패한 카드는 건너뛰고, 사진보다 앞에 첨부되도록 순서대로 반환한다.
Future<List<XFile>> _captureEnvCards(
    BuildContext context, List<dynamic> blocks) async {
  final result = <XFile>[];
  Directory? tmp;
  var idx = 0;
  for (final b in blocks) {
    if (b is! LocationStatus) continue;
    if (!context.mounted) break;
    final png = await captureWidgetToPng(context, LocationShareCard(status: b));
    if (png == null) continue;
    tmp ??= await getTemporaryDirectory();
    final file = File('${tmp.path}/env_card_${idx++}.png');
    await file.writeAsBytes(png);
    result.add(XFile(file.path, mimeType: 'image/png'));
  }
  return result;
}

/// 지정 날짜(scanDate)에 촬영된 갤러리 사진을 스캔해 메모에 일괄 추가한다.
/// targetDate를 주면 그 날짜 메모에 저장(미지정 시 scanDate와 동일).
/// 진행률·확인 다이얼로그·결과 스낵바를 자체 처리하고, 추가된 장수를 반환한다(취소·없음=0).
/// 사진 권한은 호출하는 쪽에서 먼저 확인한다.
Future<int> _runPhotoImport(
    BuildContext context, WidgetRef ref, DateTime scanDate,
    {DateTime? targetDate}) async {
  final date = scanDate; // 스캔(촬영) 날짜
  final target = targetDate ?? scanDate; // 저장 대상 메모 날짜
  final settings = ref.read(settingsProvider).valueOrNull;
  if (settings == null) return 0;

  // 스캔 중 안내
  showAppToast(context, '사진 검색 중...', progress: true);
  final photos = await scanGalleryPhotosByDate(date);
  hideAppToast();
  if (!context.mounted) return 0;

  if (photos.isEmpty) {
    showAppToast(context, '해당 날짜에 촬영된 사진이 없습니다');
    return 0;
  }

  final dateStr = DateFormatter.toDateString(date);

  // 50장 이상 추가 확인
  if (photos.length >= 50) {
    final ok = await ConfirmDialog.show(
      context,
      title: '사진이 많습니다',
      content: '${photos.length}장의 사진이 검색됐습니다. 모두 추가하시겠습니까?',
      confirmLabel: '추가',
    );
    if (ok != true || !context.mounted) return 0;
  }

  // 확인 다이얼로그
  final confirmed = await ConfirmDialog.show(
    context,
    title: '사진 일괄 추가',
    content: '$dateStr에 촬영된 사진 ${photos.length}장을\n메모에 추가하시겠습니까?',
    confirmLabel: '추가',
  );
  if (confirmed != true || !context.mounted) return 0;

  final savePath = settings.savePath;

  // 진행률 다이얼로그
  final progress = ValueNotifier<int>(0);
  showDialog(
    context: context,
    barrierDismissible: false,
    builder: (_) => _ImportProgressDialog(progress: progress, total: photos.length),
  );

  // 기존 사진 타임스탬프 수집 (중복 방지) — 초 단위 비교, 구 HH:mm 형식 하위 호환
  DateTime toSecond(DateTime dt) =>
      DateTime(dt.year, dt.month, dt.day, dt.hour, dt.minute, dt.second);

  final existing = await ref.read(memoRepositoryProvider).loadDayFile(target, savePath);
  final existingPhotoSeconds = existing?.entries
      .where((e) => e.isPhoto)
      .map((e) => toSecond(e.timestamp))
      .toSet() ?? <DateTime>{};

  // 사진 처리
  final entries = <MemoEntry>[];
  int skipped = 0;
  for (int i = 0; i < photos.length; i++) {
    final photo = photos[i];
    final photoSec = toSecond(photo.timestamp);
    final photoMin = DateTime(photo.timestamp.year, photo.timestamp.month,
        photo.timestamp.day, photo.timestamp.hour, photo.timestamp.minute);
    if (existingPhotoSeconds.contains(photoSec) || existingPhotoSeconds.contains(photoMin)) {
      skipped++;
      progress.value = i + 1;
      continue;
    }
    final ts = photo.timestamp.millisecondsSinceEpoch;
    final originPath = photo.path;
    if (originPath != null && originPath.isNotEmpty) {
      // 갤러리 원본 경로 직접 참조 (복사 없음 — 단건 추가와 동일 방식)
      entries.add(MemoEntry(
        timestamp: photo.timestamp,
        latitude: photo.lat,
        longitude: photo.lng,
        photoPath: originPath,
      ));
    } else {
      // 절대경로를 얻지 못한 경우에만 photos/로 복사 (폴백)
      final cachePath = await copyContentUriToCache(photo.contentUri);
      if (cachePath != null) {
        final ext = cachePath.contains('.') ? cachePath.split('.').last.toLowerCase() : 'jpg';
        final dest = await MemoInputSheet.copyGalleryPhoto(
          cachePath, savePath,
          filenameOverride: 'import_${ts}_$i.$ext',
        );
        if (dest != null) {
          entries.add(MemoEntry(
            timestamp: photo.timestamp,
            latitude: photo.lat,
            longitude: photo.lng,
            photoPath: dest,
          ));
        }
      }
    }
    progress.value = i + 1;
  }

  // 벌크 저장 (저장 대상은 target 메모)
  if (entries.isNotEmpty) {
    await ref.read(memoRepositoryProvider).appendEntries(target, entries, savePath);
    ref.invalidate(
        dayFileProvider(FileNameParser.memoFilePath(savePath, target)));
    // 백업 동기화 — 단건 추가와 동일하게 md 1회 + 사진별 1회 (백그라운드)
    final backup = ref.read(backupProvider.notifier);
    unawaited(backup.syncMdFile(target, savePath));
    for (final entry in entries) {
      if (entry.photoPath != null) {
        unawaited(backup.syncMediaFile(entry.photoPath!));
      }
    }
  }

  if (!context.mounted) return entries.length;
  Navigator.of(context).pop(); // 진행률 다이얼로그 닫기

  showAppToast(context, skipped > 0
          ? '${entries.length}개 사진 추가, $skipped개 중복 건너뜀'
          : '${entries.length}개 사진을 메모에 추가했습니다');
  return entries.length;
}

class _Body extends ConsumerStatefulWidget {
  final DayFile? dayFile;
  final Future<void> Function(int, MemoEntry)? onEditMemoSave;
  final Future<void> Function(int, LocationStatus)? onEditLocationSave;
  final Future<void> Function(int)? onRemoveBlock;
  final Future<void> Function()? onRefresh; // 당겨서 새로고침
  final VoidCallback? onBlankLongPress; // 아래 빈 곳 길게 누르기 → 조과 요약·파일 삭제

  const _Body({
    this.dayFile,
    this.onEditMemoSave,
    this.onEditLocationSave,
    this.onRemoveBlock,
    this.onRefresh,
    this.onBlankLongPress,
  });

  @override
  ConsumerState<_Body> createState() => _BodyState();
}

class _BodyState extends ConsumerState<_Body> {
  final _scroll = ScrollController();
  final _openItemKey = ValueNotifier<Key?>(null);
  int _prevCount = 0;

  @override
  void initState() {
    super.initState();
    _prevCount = widget.dayFile?.blocks.length ?? 0;
  }

  @override
  void didUpdateWidget(_Body old) {
    super.didUpdateWidget(old);
    final newCount = widget.dayFile?.blocks.length ?? 0;
    if (newCount > _prevCount) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients) {
          _scroll.animateTo(
            _scroll.position.maxScrollExtent,
            duration: const Duration(milliseconds: 300),
            curve: Curves.easeOut,
          );
        }
      });
    }
    _prevCount = newCount;
  }

  @override
  void dispose() {
    _scroll.dispose();
    _openItemKey.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dayFile = widget.dayFile;
    Widget content;
    if (dayFile == null || dayFile.blocks.isEmpty) {
      // 빈 상태에서도 당겨서 새로고침 되도록 스크롤 가능하게 감쌈
      content = LayoutBuilder(
        builder: (context, c) => SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onLongPress: widget.onBlankLongPress,
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: c.maxHeight),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const EmptyStateView(
                    icon: Icons.edit_note,
                    message: '오늘의 메모가 없습니다',
                    subMessage: "아래 '메모'·'사진'으로 기록하거나\n오른쪽 +1 카운터로 조과를 세어 보세요",
                  ),
                  if (dayFile != null) _hiddenLine(context, dayFile),
                ],
              ),
            ),
          ),
        ),
      );
    } else {
      content = _buildList(dayFile);
    }
    if (widget.onRefresh != null) {
      return RefreshIndicator(onRefresh: widget.onRefresh!, child: content);
    }
    return content;
  }

  Widget _buildList(DayFile dayFile) {
    // 하루치 사진·동영상을 순서대로 모아 전체화면 갤러리(좌우 스와이프)에 넘긴다.
    final galleryItems = <MediaGalleryItem>[
      for (final b in dayFile.blocks)
        if (b is MemoEntry) ?MediaGalleryItem.fromPaths(b.photoPath, b.videoPath),
    ];
    // 알림 조과 기록(quickCatch)은 목록에서 숨긴다. 편집/삭제는 원본 blocks 인덱스를
    // 쓰므로, 숨긴 뒤에도 보이는 항목의 원본 인덱스를 보존한다.
    final visibleIndices = [
      for (var i = 0; i < dayFile.blocks.length; i++)
        if (!(dayFile.blocks[i] is MemoEntry &&
            (dayFile.blocks[i] as MemoEntry).quickCatch))
          i,
    ];
    return ListView.separated(
      controller: _scroll,
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      // 맨 아래 여유 공간 1칸 추가(길게 누르면 조과 요약 추가·파일 삭제 메뉴)
      itemCount: visibleIndices.length + 1,
      separatorBuilder: (context, index) => index < visibleIndices.length - 1
          ? const Divider(height: 24)
          : const SizedBox(height: 8),
      itemBuilder: (context, position) {
        if (position == visibleIndices.length) {
          return _blankArea(context, dayFile);
        }
        final index = visibleIndices[position];
        final block = dayFile.blocks[index];
        final blockKey = block is MemoEntry
            ? 'memo_${block.timestamp.millisecondsSinceEpoch}'
            : block is LocationStatus
                ? 'loc_${block.timestamp.millisecondsSinceEpoch}'
                : 'block_$index';
        return _SwipeItem(
          key: ValueKey(blockKey),
          openNotifier: _openItemKey,
          onEdit: () {
            if (block is MemoEntry) {
              MemoInputSheet.show(context,
                  existingEntry: block,
                  blockIndex: index,
                  onEditSave: widget.onEditMemoSave);
            } else if (block is LocationStatus) {
              LocationEditSheet.show(context,
                  existing: block,
                  blockIndex: index,
                  onEditSave: widget.onEditLocationSave);
            }
          },
          onDelete: () async {
            final ok = await ConfirmDialog.show(
              context,
              title: '항목 삭제',
              content: '이 항목을 삭제할까요? 복구할 수 없습니다.',
              confirmLabel: '삭제',
              isDestructive: true,
            );
            if (ok) {
              if (widget.onRemoveBlock != null) {
                await widget.onRemoveBlock!(index);
              } else {
                final savePath =
                    ref.read(settingsProvider).valueOrNull?.savePath ?? '';
                ref
                    .read(dayFileProvider(todayMemoFilePath(savePath)).notifier)
                    .removeBlock(index);
              }
            }
          },
          child: block is MemoEntry
              ? MemoEntryCard(
                  entry: block,
                  savePath: ref.read(settingsProvider).valueOrNull?.savePath ?? '',
                  galleryItems: galleryItems)
              : block is LocationStatus
                  ? LocationStatusCard(
                      status: block,
                      onStationChanged: (station) async {
                        final updated = await ref
                            .read(locationProvider.notifier)
                            .applyStation(block, station);
                        if (widget.onEditLocationSave != null) {
                          await widget.onEditLocationSave!(index, updated);
                        } else {
                          final savePath = ref
                                  .read(settingsProvider)
                                  .valueOrNull
                                  ?.savePath ??
                              '';
                          await ref
                              .read(dayFileProvider(
                                      todayMemoFilePath(savePath))
                                  .notifier)
                              .editBlock(index, updated);
                        }
                      },
                    )
                  : const SizedBox.shrink(),
        );
      },
    );
  }

  Widget _blankArea(BuildContext context, DayFile dayFile) {
    final cs = Theme.of(context).colorScheme;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onLongPress: widget.onBlankLongPress,
      child: SizedBox(
        height: 200,
        child: Column(
          children: [
            _hiddenLine(context, dayFile),
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: Text(
                '빈 곳을 길게 누르면 메뉴(조과 요약·초기화·삭제)',
                textAlign: TextAlign.center,
                style: TextStyle(
                    fontSize: 12, color: cs.onSurface.withValues(alpha: 0.3)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 메모 화면에 안 보이는 기록(카운터·이동 경로) 한 줄. 누르면 파일 내용 요약 창.
  Widget _hiddenLine(BuildContext context, DayFile dayFile) {
    final line = DayFileDigest.of(dayFile).hiddenLine;
    if (line == null) return const SizedBox.shrink();
    return InkWell(
      onTap: () => showDayFileDigest(context, dayFile),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
        child: Text(
          '$line  ›',
          textAlign: TextAlign.center,
          style: TextStyle(
              fontSize: 13,
              color: Theme.of(context)
                  .colorScheme
                  .onSurface
                  .withValues(alpha: 0.5)),
        ),
      ),
    );
  }
}

class _SwipeItem extends StatefulWidget {
  final Widget child;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final ValueNotifier<Key?> openNotifier;

  const _SwipeItem({
    super.key,
    required this.child,
    required this.onEdit,
    required this.onDelete,
    required this.openNotifier,
  });

  @override
  State<_SwipeItem> createState() => _SwipeItemState();
}

class _SwipeItemState extends State<_SwipeItem> {
  static const double _actionWidth = 130.0;
  bool _open = false;

  @override
  void initState() {
    super.initState();
    widget.openNotifier.addListener(_onOpenChanged);
  }

  @override
  void dispose() {
    widget.openNotifier.removeListener(_onOpenChanged);
    super.dispose();
  }

  void _onOpenChanged() {
    if (_open && widget.openNotifier.value != widget.key) {
      setState(() => _open = false);
    }
  }

  void _toggle(bool open) {
    setState(() => _open = open);
    if (open) {
      widget.openNotifier.value = widget.key;
    } else if (widget.openNotifier.value == widget.key) {
      widget.openNotifier.value = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: _open ? () => _toggle(false) : null,
      onHorizontalDragEnd: (details) {
        if (details.primaryVelocity == null) return;
        if (details.primaryVelocity! < -200) {
          _toggle(true);
        } else if (details.primaryVelocity! > 200) {
          _toggle(false);
        }
      },
      child: Stack(
        children: [
          Positioned(
            right: 0,
            top: 4,
            bottom: 4,
            width: _actionWidth,
            child: Row(
              children: [
                Expanded(
                  child: _ActionBtn(
                    icon: Icons.edit_outlined,
                    label: '수정',
                    color: Colors.blue.shade600,
                    borderRadius: const BorderRadius.horizontal(
                        left: Radius.circular(8)),
                    onTap: () {
                      _toggle(false);
                      widget.onEdit();
                    },
                  ),
                ),
                Expanded(
                  child: _ActionBtn(
                    icon: Icons.delete_outline,
                    label: '삭제',
                    color: Colors.red.shade500,
                    borderRadius: const BorderRadius.horizontal(
                        right: Radius.circular(8)),
                    onTap: () {
                      _toggle(false);
                      widget.onDelete();
                    },
                  ),
                ),
              ],
            ),
          ),
          AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOut,
            width: double.infinity,
            margin: EdgeInsets.only(right: _open ? _actionWidth : 0),
            color: Theme.of(context).colorScheme.surface,
            child: widget.child,
          ),
        ],
      ),
    );
  }
}

class _LocationPreviewSheet extends StatelessWidget {
  final LocationStatus location;

  const _LocationPreviewSheet({required this.location});

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 8, 16, 16 + mq.viewInsets.bottom + mq.padding.bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Center(
            child: Container(
              width: 36,
              height: 4,
              margin: const EdgeInsets.only(bottom: 16),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.outlineVariant,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: Text(
              '위치 정보 확인',
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          const SizedBox(height: 12),
          LocationStatusCard(status: location),
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('취소'),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: const Text('저장'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ActionBtn extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final BorderRadius borderRadius;
  final VoidCallback onTap;

  const _ActionBtn({
    required this.icon,
    required this.label,
    required this.color,
    required this.borderRadius,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        decoration: BoxDecoration(
          color: color,
          borderRadius: borderRadius,
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, color: Colors.white, size: 22),
            const SizedBox(height: 4),
            Text(label,
                style: const TextStyle(color: Colors.white, fontSize: 12)),
          ],
        ),
      ),
    );
  }
}

class _ActionBar extends StatelessWidget {
  final VoidCallback onVoiceTap;
  final VoidCallback onPhotoTap;
  final VoidCallback onMapTap;
  final VoidCallback onSettingsTap;

  const _ActionBar({
    required this.onVoiceTap,
    required this.onPhotoTap,
    required this.onMapTap,
    required this.onSettingsTap,
  });

  @override
  Widget build(BuildContext context) {
    final bottomPadding = MediaQuery.of(context).padding.bottom;
    return Container(
      height: 80 + bottomPadding,
      padding: EdgeInsets.fromLTRB(12, 0, 12, bottomPadding),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        border: Border(
          top: BorderSide(
            color: Theme.of(context).colorScheme.outlineVariant,
          ),
        ),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceAround,
        children: [
          ActionButton(icon: Icons.edit_note, label: '메모', onTap: onVoiceTap),
          ActionButton(icon: Icons.camera_alt, label: '사진', onTap: onPhotoTap),
          ActionButton(icon: Icons.map_outlined, label: '지도', onTap: onMapTap),
          ActionButton(
              icon: Icons.settings_outlined, label: '설정', onTap: onSettingsTap),
        ],
      ),
    );
  }
}
