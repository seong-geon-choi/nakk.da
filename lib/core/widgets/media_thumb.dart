import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'saf_image.dart';
import 'video_player_widget.dart';

/// 정사각 격자용 사진·영상 썸네일. 사진은 줄여 디코딩해 캐시(PhotoThumbProvider),
/// 영상은 첫 프레임 썸네일(재생 표시 포함). [size]가 없으면 부모 크기를 채운다.
/// 탭 동작은 없다(부모가 처리).
class MediaThumb extends StatelessWidget {
  final String path;
  final bool isVideo;
  final String savePath;
  final double? size;
  const MediaThumb({
    super.key,
    required this.path,
    required this.isVideo,
    required this.savePath,
    this.size,
  });

  @override
  Widget build(BuildContext context) {
    final Widget child = isVideo
        ? VideoPlayerWidget(videoPath: path, height: size, onTap: () {})
        : Image(
            image: PhotoThumbProvider(path, savePath),
            fit: BoxFit.cover,
            width: size,
            height: size,
            gaplessPlayback: true,
            errorBuilder: (_, _, _) => Container(
              color: Theme.of(context).colorScheme.surfaceContainerHighest,
              child: const Icon(Icons.broken_image, size: 24),
            ),
          );
    return size == null
        ? child
        : SizedBox(width: size, height: size, child: child);
  }
}

/// 사진 썸네일(폭 200px로 줄여 디코딩). 경로가 같으면 같은 키라서 Flutter 이미지 캐시에
/// 남아, 목록을 닫았다 다시 열거나 지도를 확대·축소해도 파일을 다시 읽지 않는다.
class PhotoThumbProvider extends ImageProvider<PhotoThumbProvider> {
  final String path;
  final String savePath;
  const PhotoThumbProvider(this.path, this.savePath);

  static const _width = 200;

  @override
  Future<PhotoThumbProvider> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(
    PhotoThumbProvider key,
    ImageDecoderCallback decode,
  ) => MultiFrameImageStreamCompleter(codec: _load(decode), scale: 1);

  Future<ui.Codec> _load(ImageDecoderCallback decode) async {
    final bytes = await SafImage.readBytes(path, savePath);
    if (bytes == null || bytes.isEmpty) {
      throw StateError('사진을 읽지 못함: $path');
    }
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    return decode(
      buffer,
      getTargetSize: (w, h) => w > _width
          ? ui.TargetImageSize(width: _width)
          : ui.TargetImageSize(width: w),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is PhotoThumbProvider &&
      other.path == path &&
      other.savePath == savePath;

  @override
  int get hashCode => Object.hash(path, savePath);
}
