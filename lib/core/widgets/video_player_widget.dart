import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:video_player/video_player.dart';
import 'package:video_thumbnail/video_thumbnail.dart';
import '../../features/settings/presentation/settings_provider.dart';
import '../services/video_tools.dart';

/// 영상 파일이 수정(자르기로 원본 바꾸기)되면 증가 — 썸네일을 다시 만든다.
final videoEdits = ValueNotifier<int>(0);

/// 상대경로(videos/filename) 또는 절대경로를 받아 썸네일 표시 + 전체화면 재생.
class VideoPlayerWidget extends ConsumerStatefulWidget {
  final String videoPath;
  final double? height;
  // 지정 시 썸네일 탭 동작을 대체(예: 갤러리 열기). null이면 기본 전체화면 재생.
  final VoidCallback? onTap;

  const VideoPlayerWidget({
    super.key,
    required this.videoPath,
    this.height,
    this.onTap,
  });

  @override
  ConsumerState<VideoPlayerWidget> createState() => _VideoPlayerWidgetState();
}

class _VideoPlayerWidgetState extends ConsumerState<VideoPlayerWidget> {
  late Future<Uint8List?> _thumbnailFuture;
  late Future<int?> _durationFuture; // 재생 시간(ms) — 썸네일 좌측 하단 표시

  @override
  void initState() {
    super.initState();
    _loadThumbnail();
    videoEdits.addListener(_onVideoEdited);
  }

  void _loadThumbnail() {
    final absPath = resolveVideoPath(widget.videoPath,
        ref.read(settingsProvider).valueOrNull?.savePath ?? '');
    _thumbnailFuture = _getThumbnail(absPath);
    _durationFuture = VideoTools.durationMs(absPath);
  }

  void _onVideoEdited() {
    if (mounted) setState(_loadThumbnail);
  }

  @override
  void dispose() {
    videoEdits.removeListener(_onVideoEdited);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final savePath = ref.read(settingsProvider).valueOrNull?.savePath ?? '';
    final absPath = resolveVideoPath(widget.videoPath, savePath);
    final h = widget.height ?? 120.0;
    return GestureDetector(
      onTap: widget.onTap ??
          () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => _VideoFullScreenPage(videoPath: absPath),
                ),
              ),
      child: Stack(
        alignment: Alignment.center,
        children: [
          FutureBuilder<Uint8List?>(
            future: _thumbnailFuture,
            builder: (context, snapshot) {
              if (snapshot.hasData && snapshot.data != null) {
                return ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Image.memory(
                    snapshot.data!,
                    height: h,
                    width: double.infinity,
                    fit: BoxFit.cover,
                  ),
                );
              }
              return Container(
                height: h,
                width: double.infinity,
                decoration: BoxDecoration(
                  color: Colors.black87,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: snapshot.connectionState == ConnectionState.waiting
                    ? const Center(
                        child: CircularProgressIndicator(
                            color: Colors.white54, strokeWidth: 2))
                    : const Icon(Icons.videocam, color: Colors.white38, size: 40),
              );
            },
          ),
          Container(
            width: 48,
            height: 48,
            decoration: const BoxDecoration(
              color: Colors.black54,
              shape: BoxShape.circle,
            ),
            child: const Icon(Icons.play_arrow, color: Colors.white, size: 32),
          ),
          Positioned(
            left: 6,
            bottom: 6,
            child: FutureBuilder<int?>(
              future: _durationFuture,
              builder: (context, snap) {
                final ms = snap.data;
                if (ms == null || ms <= 0) return const SizedBox.shrink();
                final s = (ms / 1000).round();
                final h = s ~/ 3600, m = (s % 3600) ~/ 60, sec = s % 60;
                final txt = h > 0
                    ? '$h:${m.toString().padLeft(2, '0')}:${sec.toString().padLeft(2, '0')}'
                    : '$m:${sec.toString().padLeft(2, '0')}';
                return Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: Colors.black54,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(txt,
                      style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w600)),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// videoPath가 상대경로(videos/...)면 savePath와 합쳐 절대경로로 반환.
/// content:// URI는 그대로 반환.
String resolveVideoPath(String videoPath, String savePath) {
  if (videoPath.startsWith('/') || videoPath.startsWith('content://')) return videoPath;
  if (savePath.isNotEmpty && !savePath.startsWith('content://')) {
    return '$savePath/$videoPath';
  }
  return videoPath;
}

/// 만든 썸네일을 기억해 같은 영상을 다시 그릴 때(목록 다시 열기 등) 추출을 반복하지 않는다.
/// 최근 200개까지(썸네일 하나 수십 KB). 실패(null)는 기억하지 않는다.
final _thumbCache = <String, Future<Uint8List?>>{};

Future<Uint8List?> _getThumbnail(String videoPath) {
  final hit = _thumbCache.remove(videoPath);
  if (hit != null) return _thumbCache[videoPath] = hit; // 최근 사용으로 뒤로
  if (_thumbCache.length >= 200) _thumbCache.remove(_thumbCache.keys.first);
  final f = _makeThumbnail(videoPath);
  _thumbCache[videoPath] = f;
  f.then((b) {
    if (b == null && identical(_thumbCache[videoPath], f)) {
      _thumbCache.remove(videoPath);
    }
  });
  return f;
}

/// content:// URI는 photo_manager로 썸네일 생성, 그 외는 VideoThumbnail 사용.
Future<Uint8List?> _makeThumbnail(String videoPath) async {
  if (videoPath.startsWith('content://')) {
    try {
      final id = videoPath.split('/').last;
      final asset = AssetEntity(id: id, typeInt: 2, width: 0, height: 0, duration: 0);
      return await asset.thumbnailDataWithSize(const ThumbnailSize(300, 300));
    } catch (_) {
      return null;
    }
  }
  return VideoThumbnail.thumbnailData(
    video: videoPath,
    imageFormat: ImageFormat.JPEG,
    maxHeight: 300,
    quality: 75,
  );
}

class _VideoFullScreenPage extends StatefulWidget {
  final String videoPath;
  const _VideoFullScreenPage({required this.videoPath});

  @override
  State<_VideoFullScreenPage> createState() => _VideoFullScreenPageState();
}

class _VideoFullScreenPageState extends State<_VideoFullScreenPage> {
  late VideoPlayerController _controller;
  bool _initialized = false;

  @override
  void initState() {
    super.initState();
    _controller = widget.videoPath.startsWith('content://')
        ? VideoPlayerController.contentUri(Uri.parse(widget.videoPath))
        : VideoPlayerController.file(File(widget.videoPath));
    _controller.initialize().then((_) {
      if (mounted) {
        setState(() => _initialized = true);
        _controller.play();
      }
    });
    _controller.setLooping(true);
    _controller.addListener(_onUpdate);
  }

  void _onUpdate() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _controller.removeListener(_onUpdate);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Stack(
          children: [
            if (_initialized)
              Center(
                child: AspectRatio(
                  aspectRatio: _controller.value.aspectRatio,
                  child: VideoPlayer(_controller),
                ),
              )
            else
              const Center(child: CircularProgressIndicator(color: Colors.white)),
            Positioned(
              top: 0,
              left: 0,
              child: IconButton(
                icon: const Icon(Icons.arrow_back, color: Colors.white),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ),
            if (_initialized)
              Positioned(
                bottom: 0,
                left: 0,
                right: 0,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    VideoProgressIndicator(
                      _controller,
                      allowScrubbing: true,
                      colors: const VideoProgressColors(
                        playedColor: Colors.white,
                        bufferedColor: Colors.white38,
                        backgroundColor: Colors.white12,
                      ),
                    ),
                    IconButton(
                      icon: Icon(
                        _controller.value.isPlaying
                            ? Icons.pause
                            : Icons.play_arrow,
                        color: Colors.white,
                        size: 40,
                      ),
                      onPressed: () {
                        _controller.value.isPlaying
                            ? _controller.pause()
                            : _controller.play();
                      },
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
