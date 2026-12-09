import 'dart:io';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';
import '../services/memo_share_service.dart';
import 'app_toast.dart';
import 'saf_image.dart';
import 'video_player_widget.dart';
import 'video_trim_screen.dart';

/// 갤러리 항목: 사진/동영상 경로와 종류.
class MediaGalleryItem {
  final String path;
  final bool isVideo;
  const MediaGalleryItem({required this.path, required this.isVideo});

  /// 메모 항목의 사진·영상 경로 → 갤러리 항목(사진 우선). 둘 다 없으면 null.
  static MediaGalleryItem? fromPaths(String? photoPath, String? videoPath) =>
      photoPath != null
          ? MediaGalleryItem(path: photoPath, isVideo: false)
          : videoPath != null
              ? MediaGalleryItem(path: videoPath, isVideo: true)
              : null;
}

/// 전체화면 미디어 갤러리. 좌우 스와이프로 이전/다음(사진·동영상), 상단에 위치 표시.
/// 사진은 확대 가능(확대 상태에서만 팬, 기본 배율에선 스와이프로 페이지 전환).
class MediaGalleryScreen extends StatefulWidget {
  final List<MediaGalleryItem> items;
  final int initialIndex;
  final String savePath;

  const MediaGalleryScreen({
    super.key,
    required this.items,
    required this.initialIndex,
    required this.savePath,
  });

  @override
  State<MediaGalleryScreen> createState() => _MediaGalleryScreenState();
}

class _MediaGalleryScreenState extends State<MediaGalleryScreen> {
  late final PageController _pageController;
  late int _index;
  int _edits = 0; // 자르기로 원본이 바뀌면 증가 → 영상 페이지 다시 로드

  @override
  void initState() {
    super.initState();
    _index = widget.initialIndex.clamp(0, widget.items.length - 1);
    _pageController = PageController(initialPage: _index);
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  /// 보고 있는 사진·영상을 공유 창으로 보낸다(카카오톡·밴드·카페·메일 등 선택).
  /// 사진은 위치정보(EXIF)를 지운 사본을 보낸다 — 메모 공유와 같은 보호.
  Future<void> _share() async {
    try {
      final ok = await MemoShareService()
          .shareMedia(widget.items[_index], widget.savePath);
      if (!ok && mounted) showAppToast(context, '파일을 찾을 수 없습니다');
    } catch (_) {
      if (mounted) showAppToast(context, '보내지 못했습니다');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: Colors.white,
        elevation: 0,
        title: Text(
          '${_index + 1} / ${widget.items.length}',
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
        ),
        centerTitle: true,
        actions: [
          IconButton(
            tooltip: '공유',
            icon: const Icon(Icons.share),
            onPressed: _share,
          ),
          if (widget.items[_index].isVideo)
            IconButton(
              tooltip: '자르기',
              icon: const Icon(Icons.content_cut),
              onPressed: () async {
                final changed = await Navigator.of(context).push<bool>(
                  MaterialPageRoute(
                    builder: (_) => VideoTrimScreen(
                      videoPath: resolveVideoPath(
                          widget.items[_index].path, widget.savePath),
                    ),
                  ),
                );
                if (changed == true && mounted) setState(() => _edits++);
              },
            ),
        ],
      ),
      extendBodyBehindAppBar: true,
      body: PageView.builder(
        controller: _pageController,
        itemCount: widget.items.length,
        onPageChanged: (i) => setState(() => _index = i),
        itemBuilder: (context, i) {
          final item = widget.items[i];
          if (item.isVideo) {
            return _GalleryVideoPage(
              key: ValueKey('${item.path}#$_edits'),
              videoPath: resolveVideoPath(item.path, widget.savePath),
              active: i == _index,
            );
          }
          return _GalleryPhotoPage(
            photoPath: item.path,
            savePath: widget.savePath,
          );
        },
      ),
    );
  }
}

/// 사진 페이지: 확대 가능. 확대 상태(배율>1)에서만 팬을 켜서, 기본 배율에서는
/// 부모 PageView가 좌우 스와이프(이전/다음)를 받도록 한다.
class _GalleryPhotoPage extends StatefulWidget {
  final String photoPath;
  final String savePath;
  const _GalleryPhotoPage({required this.photoPath, required this.savePath});

  @override
  State<_GalleryPhotoPage> createState() => _GalleryPhotoPageState();
}

class _GalleryPhotoPageState extends State<_GalleryPhotoPage> {
  final _tc = TransformationController();
  bool _zoomed = false;

  @override
  void initState() {
    super.initState();
    _tc.addListener(_onTransform);
  }

  void _onTransform() {
    final z = _tc.value.getMaxScaleOnAxis() > 1.01;
    if (z != _zoomed) setState(() => _zoomed = z);
  }

  @override
  void dispose() {
    _tc.removeListener(_onTransform);
    _tc.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return InteractiveViewer(
      transformationController: _tc,
      panEnabled: _zoomed,
      minScale: 1,
      maxScale: 5,
      child: Center(
        child: SafImage(
          photoPath: widget.photoPath,
          savePath: widget.savePath,
          fit: BoxFit.contain,
          fullScreen: true,
        ),
      ),
    );
  }
}

/// 동영상 페이지: 현재 페이지일 때만 자동 재생, 벗어나면 정지. 탭으로 재생/일시정지.
class _GalleryVideoPage extends StatefulWidget {
  final String videoPath; // 절대 경로 또는 content:// (이미 resolve된 값)
  final bool active;
  const _GalleryVideoPage(
      {super.key, required this.videoPath, required this.active});

  @override
  State<_GalleryVideoPage> createState() => _GalleryVideoPageState();
}

class _GalleryVideoPageState extends State<_GalleryVideoPage> {
  VideoPlayerController? _controller;
  bool _initialized = false;

  @override
  void initState() {
    super.initState();
    final c = widget.videoPath.startsWith('content://')
        ? VideoPlayerController.contentUri(Uri.parse(widget.videoPath))
        : VideoPlayerController.file(File(widget.videoPath));
    _controller = c;
    c.setLooping(true);
    c.initialize().then((_) {
      if (!mounted) return;
      setState(() => _initialized = true);
      if (widget.active) c.play();
    });
    c.addListener(_onUpdate);
  }

  void _onUpdate() {
    if (mounted) setState(() {});
  }

  @override
  void didUpdateWidget(covariant _GalleryVideoPage old) {
    super.didUpdateWidget(old);
    if (old.active != widget.active && _initialized) {
      widget.active ? _controller?.play() : _controller?.pause();
    }
  }

  @override
  void dispose() {
    _controller?.removeListener(_onUpdate);
    _controller?.dispose();
    super.dispose();
  }

  void _toggle() {
    final c = _controller;
    if (c == null || !_initialized) return;
    setState(() => c.value.isPlaying ? c.pause() : c.play());
  }

  @override
  Widget build(BuildContext context) {
    final c = _controller;
    return GestureDetector(
      onTap: _toggle,
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (_initialized && c != null)
            Center(
              child: AspectRatio(
                aspectRatio: c.value.aspectRatio,
                child: VideoPlayer(c),
              ),
            )
          else
            const Center(child: CircularProgressIndicator(color: Colors.white)),
          // 일시정지 상태에서만 재생 아이콘 표시
          if (_initialized && c != null && !c.value.isPlaying)
            Container(
              width: 56,
              height: 56,
              decoration: const BoxDecoration(
                color: Colors.black54,
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.play_arrow, color: Colors.white, size: 36),
            ),
          if (_initialized && c != null)
            Positioned(
              bottom: 0,
              left: 0,
              right: 0,
              child: SafeArea(
                top: false,
                child: VideoProgressIndicator(
                  c,
                  allowScrubbing: true,
                  colors: const VideoProgressColors(
                    playedColor: Colors.white,
                    bufferedColor: Colors.white38,
                    backgroundColor: Colors.white12,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
