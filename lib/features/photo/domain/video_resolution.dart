import 'package:camera/camera.dart';

/// 동영상·블랙박스 화질 단계(카메라 화면 버튼으로 차례로 바꿈). 기본은 720p.
/// 카메라 플러그인이 비트레이트 지정을 받지 않고, 녹화 품질은 480p(SD)가 가장 낮아서
/// 더 작은 용량은 초당 프레임 수(fps)를 낮춰 만든다(CameraX가 fps에 비례해 비트레이트를 줄임).
class VideoQuality {
  const VideoQuality(this.label, this.preset, [this.fps]);

  /// 화면 표시이자 저장 값.
  final String label;
  final ResolutionPreset preset;

  /// null이면 기기 기본(보통 30fps).
  final int? fps;
}

const videoQualities = [
  VideoQuality('480p·15fps', ResolutionPreset.medium, 15),
  VideoQuality('480p', ResolutionPreset.medium),
  VideoQuality('720p', ResolutionPreset.high),
  VideoQuality('1080p', ResolutionPreset.veryHigh),
];

const _defaultQuality = 2; // 720p

/// 저장 값 → 화질. 모르는 값·없음은 720p.
VideoQuality videoQualityFrom(String? saved) => videoQualities.firstWhere(
    (q) => q.label == saved,
    orElse: () => videoQualities[_defaultQuality]);

/// 다음 단계(1080p 다음은 가장 낮은 단계).
VideoQuality nextVideoQuality(VideoQuality q) =>
    videoQualities[(videoQualities.indexOf(q) + 1) % videoQualities.length];
