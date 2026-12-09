import 'package:flutter/material.dart';
import '../services/memo_share_service.dart';
import 'app_toast.dart';
import 'media_gallery_screen.dart';
import 'saf_image.dart';
import 'video_player_widget.dart';

/// 메모 내보내기 전에 보낼 항목을 고른 결과.
class SharePickResult {
  /// 보낼 사진·영상(고른 순서가 아니라 메모 순서).
  final List<MediaGalleryItem> media;
  final bool withText;
  final bool withEnvCards;
  const SharePickResult(this.media, this.withText, this.withEnvCards);
}

/// 사진·영상 중 보낼 것을 고르는 시트. 메모 내보내기는 메모 글·현장정보 카드 포함 여부도 정한다.
/// 기본은 전체 선택(예전처럼 그대로 보내려면 '보내기'만 누르면 된다).
class SharePickSheet extends StatefulWidget {
  final List<MediaGalleryItem> items;
  final String savePath;
  final bool hasEnvCards;

  /// 메모 글 함께 보내기 선택을 보일지(사진·영상만 보낼 때는 false).
  final bool showTextOption;

  /// 처음 선택해 둘 항목의 번호. null이면 전체.
  final Set<int>? initialPicked;

  const SharePickSheet({
    super.key,
    required this.items,
    required this.savePath,
    required this.hasEnvCards,
    this.showTextOption = true,
    this.initialPicked,
  });

  static Future<SharePickResult?> show(
    BuildContext context, {
    required List<MediaGalleryItem> items,
    required String savePath,
    required bool hasEnvCards,
    bool showTextOption = true,
    Set<int>? initialPicked,
  }) =>
      showModalBottomSheet<SharePickResult>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (_) => SharePickSheet(
          items: items,
          savePath: savePath,
          hasEnvCards: hasEnvCards,
          showTextOption: showTextOption,
          initialPicked: initialPicked,
        ),
      );

  @override
  State<SharePickSheet> createState() => _SharePickSheetState();
}

class _SharePickSheetState extends State<SharePickSheet> {
  late final Set<int> _picked = widget.initialPicked != null
      ? {...widget.initialPicked!}
      : {for (var i = 0; i < widget.items.length; i++) i};
  late bool _withText = widget.showTextOption;
  late bool _withEnv = widget.hasEnvCards;

  bool get _allPicked => _picked.length == widget.items.length;
  bool get _canSend => _picked.isNotEmpty || _withText || _withEnv;

  void _toggle(int i) => setState(() => _picked.contains(i) ? _picked.remove(i) : _picked.add(i));

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final mq = MediaQuery.of(context);
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: mq.size.height * 0.85),
      child: Padding(
        // 하단 내비게이션 바에 가리지 않게.
        padding: EdgeInsets.only(bottom: mq.padding.bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 8, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text('공유할 항목 고르기',
                        style: Theme.of(context).textTheme.titleMedium),
                  ),
                  if (widget.items.isNotEmpty)
                    TextButton(
                      onPressed: () => setState(() => _allPicked
                          ? _picked.clear()
                          : _picked.addAll(List.generate(widget.items.length, (i) => i))),
                      child: Text(_allPicked ? '전체 해제' : '전체 선택'),
                    ),
                ],
              ),
            ),
            if (widget.items.isNotEmpty)
              Flexible(
                child: GridView.builder(
                  shrinkWrap: true,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 3,
                    mainAxisSpacing: 6,
                    crossAxisSpacing: 6,
                  ),
                  itemCount: widget.items.length,
                  itemBuilder: (context, i) => _tile(context, i, cs),
                ),
              ),
            if (widget.showTextOption)
              SwitchListTile(
                title: const Text('메모 글 함께 보내기'),
                subtitle: const Text('본문은 클립보드에도 복사됩니다'),
                value: _withText,
                onChanged: (v) => setState(() => _withText = v),
              ),
            if (widget.hasEnvCards)
              SwitchListTile(
                title: const Text('현장정보 카드 함께 보내기'),
                value: _withEnv,
                onChanged: (v) => setState(() => _withEnv = v),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: FilledButton(
                onPressed: _canSend
                    ? () => Navigator.of(context).pop(SharePickResult(
                          [for (var i = 0; i < widget.items.length; i++)
                            if (_picked.contains(i)) widget.items[i]],
                          _withText,
                          _withEnv,
                        ))
                    : null,
                child: Text(widget.items.isEmpty
                    ? '보내기'
                    : '보내기 (사진·영상 ${_picked.length}개)'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _tile(BuildContext context, int i, ColorScheme cs) {
    final item = widget.items[i];
    final on = _picked.contains(i);
    return GestureDetector(
      onTap: () => _toggle(i),
      child: Stack(
        fit: StackFit.expand,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            // 썸네일 자체의 탭(전체 화면 보기 등)은 막고 선택만 바꾼다.
            child: AbsorbPointer(
              child: item.isVideo
                  ? VideoPlayerWidget(videoPath: item.path, onTap: () {})
                  : SafImage(
                      photoPath: item.path,
                      savePath: widget.savePath,
                      fit: BoxFit.cover,
                    ),
            ),
          ),
          if (!on)
            Container(
              decoration: BoxDecoration(
                color: Colors.black54,
                borderRadius: BorderRadius.circular(6),
              ),
            ),
          Positioned(
            top: 4,
            right: 4,
            child: Icon(
              on ? Icons.check_circle : Icons.radio_button_unchecked,
              color: on ? cs.primary : Colors.white70,
            ),
          ),
        ],
      ),
    );
  }
}

/// 사진·영상을 골라 공유 창으로 보낸다(메모 글 없이). [initialPicked]: 처음 선택해 둘 번호(null=전체).
Future<void> pickAndShareMedia(
  BuildContext context, {
  required List<MediaGalleryItem> items,
  required String savePath,
  Set<int>? initialPicked,
}) async {
  if (items.isEmpty) return;
  final pick = await SharePickSheet.show(
    context,
    items: items,
    savePath: savePath,
    hasEnvCards: false,
    showTextOption: false,
    initialPicked: initialPicked,
  );
  if (pick == null || pick.media.isEmpty) return;
  final ok = await MemoShareService().shareMediaList(pick.media, savePath);
  if (!ok && context.mounted) showAppToast(context, '보낼 수 있는 파일이 없습니다');
}
