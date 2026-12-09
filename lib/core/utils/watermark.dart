import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';
import '../../features/settings/domain/models/app_settings.dart';

/// 헤비(번들) 폰트 패밀리명 — pubspec.yaml fonts 등록명과 일치해야 함.
const String kWatermarkHeavyFont = 'BlackHanSans';

/// ── 저장 사진 방향 규약 (단일 기준. 카메라·AR 공용) ─────────────────
/// turns: 0=세로(portrait), 1=가로, 3=가로(1의 반대). _onAccel·accelListener 공통 공식.
///  · 컨트롤/워터마크 제자리 회전(프리뷰): 시계방향 turns×90° (_rot, Kotlin applyUiRotation).
///  · 저장 사진 회전: 아래 값. 카메라·AR 모두 촬영 서피스가 세로로 고정돼 결과가 항상
///    세로로 저장되므로, 실제 방향으로 세우려면 컨트롤 회전의 보각(1→270, 3→90)만큼
///    이미지를 돌린다. 반대로 넣으면 가로 사진이 상하 반전된다.
/// 회전 후 [applyWatermark]가 그 위에 워터마크를 구워 프리뷰와 위치가 일치한다.
int rotateDegreesForTurns(int turns) => switch (turns) {
      1 => 270,
      3 => 90,
      _ => 0,
    };

/// JPEG 파일을 시계방향 [degrees](0/90/180/270)만큼 회전해 새 경로를 반환.
/// [flipHorizontal]이 true면 회전(및 EXIF 보정) 후 좌우 반전(셀카 미러)도 적용.
/// 변경이 없거나 실패하면 원본 경로 그대로 반환.
Future<String> rotateImageFile(String imagePath, int degrees,
    {bool flipHorizontal = false}) async {
  if (degrees % 360 == 0 && !flipHorizontal) return imagePath;
  try {
    final tempDir = await getTemporaryDirectory();
    final outPath = '${tempDir.path}/rot_${DateTime.now().millisecondsSinceEpoch}.jpg';
    // rotate:0이라도 flip이 필요하면 compress를 거쳐 EXIF 방향을 픽셀에 반영(정규화)한 뒤
    // 반전한다(정규화 없이 반전하면 EXIF 방향이 남아 결과가 어긋날 수 있음).
    final out = await FlutterImageCompress.compressAndGetFile(
      imagePath,
      outPath,
      quality: 95,
      rotate: degrees,
    );
    var path = out?.path ?? imagePath;
    if (flipHorizontal) path = await _flipHorizontalFile(path);
    return path;
  } catch (_) {
    return imagePath;
  }
}

/// EXIF 방향이 이미 픽셀에 반영된 JPEG를 좌우 반전해 새 경로를 반환.
/// 실패하면 원본 경로 그대로 반환.
Future<String> _flipHorizontalFile(String path) async {
  try {
    final bytes = await File(path).readAsBytes();
    final decoded = img.decodeImage(bytes);
    if (decoded == null) return path;
    final flipped = img.flipHorizontal(decoded);
    final tempDir = await getTemporaryDirectory();
    final outPath =
        '${tempDir.path}/flip_${DateTime.now().millisecondsSinceEpoch}.jpg';
    await File(outPath).writeAsBytes(img.encodeJpg(flipped, quality: 95));
    return outPath;
  } catch (_) {
    return path;
  }
}

/// 이미지에 워터마크(배경 컨테이너 + 독립 박스들)를 적용하고 JPEG 경로를 반환.
/// 실패 시 원본 경로 반환.
/// [rotateDegrees]: 워터마크를 굽기 전에 이미지를 시계방향으로 회전(0/90/180/270).
Future<String> applyWatermark(
    String imagePath, WatermarkSettings settings,
    {String? address, int rotateDegrees = 0, bool flipHorizontal = false}) async {
  if (!settings.enabled) return imagePath;

  try {
    final now = DateTime.now();
    // 보이고 내용이 있는 박스만
    final boxes = settings.boxes
        .where((b) => b.visible && _boxText(b, now, address).isNotEmpty)
        .toList();
    if (boxes.isEmpty) {
      // 워터마크가 없어도 방향 보정/좌우 반전은 필요.
      return (rotateDegrees % 360 == 0 && !flipHorizontal)
          ? imagePath
          : await rotateImageFile(imagePath, rotateDegrees,
              flipHorizontal: flipHorizontal);
    }

    final tempDir = await getTemporaryDirectory();
    final ts = DateTime.now().millisecondsSinceEpoch;

    // ui.instantiateImageCodec는 EXIF 방향을 무시하므로,
    // 먼저 EXIF 회전을 픽셀에 반영한 JPEG로 정규화 (autoCorrectionAngle 기본값 true).
    // 기기 방향에 따른 추가 회전(rotateDegrees)도 이 단계에서 함께 적용.
    final rotatedPath = '${tempDir.path}/wm_rot_$ts.jpg';
    final rotated = await FlutterImageCompress.compressAndGetFile(
      imagePath,
      rotatedPath,
      quality: 95,
      rotate: rotateDegrees,
    );
    // 셀카 미러: 워터마크를 굽기 전 원본(방향 정규화된) 이미지에만 좌우 반전 적용.
    // (워터마크를 반전 후 굽으므로 워터마크 글자는 뒤집히지 않는다.)
    final srcPath = flipHorizontal
        ? await _flipHorizontalFile(rotated?.path ?? imagePath)
        : (rotated?.path ?? imagePath);

    // 이미지 로드
    final imageBytes = await File(srcPath).readAsBytes();
    final codec = await ui.instantiateImageCodec(imageBytes);
    final frame = await codec.getNextFrame();
    final src = frame.image;
    final w = src.width.toDouble();
    final h = src.height.toDouble();

    // 이미지 크기 기준 폰트 스케일링 (짧은 쪽 / 480 기준)
    final shortSide = math.min(w, h);

    // 각 박스를 측정해 그릴 파라그래프 + 위치(px)를 준비
    final laid = <_LaidBox>[];
    double maxFont = 0;
    for (final b in boxes) {
      final text = _boxText(b, now, address);
      final scaledFont = b.fontSize * shortSide / 480.0;
      maxFont = math.max(maxFont, scaledFont);
      final fw = _fontWeight(b.weight);
      final fam = _fontFamily(b.fontFamily);
      final color = ui.Color(b.textColor);

      // 측정용: 넓게 레이아웃 후 longestLine으로 박스 너비 확보
      final measure = (ui.ParagraphBuilder(ui.ParagraphStyle(
        fontSize: scaledFont,
        fontWeight: fw,
        fontFamily: fam,
      ))
            ..pushStyle(ui.TextStyle(
              color: color,
              fontSize: scaledFont,
              fontWeight: fw,
              fontFamily: fam,
              fontFamilyFallback: const ['MaterialIcons'],
            ))
            ..addText(text))
          .build()
        ..layout(const ui.ParagraphConstraints(width: 100000));
      final bw = measure.longestLine + 1;

      // 실제 그릴 파라그래프 (정렬 반영, 박스 너비 고정)
      final para = (ui.ParagraphBuilder(ui.ParagraphStyle(
        textAlign: _uiTextAlign(b.alignment),
        fontSize: scaledFont,
        fontWeight: fw,
        fontFamily: fam,
      ))
            ..pushStyle(ui.TextStyle(
              color: color,
              fontSize: scaledFont,
              fontWeight: fw,
              fontFamily: fam,
              fontFamilyFallback: const ['MaterialIcons'],
            ))
            ..addText(text))
          .build()
        ..layout(ui.ParagraphConstraints(width: bw));

      laid.add(_LaidBox(para, b.dx * shortSide, b.dy * shortSide, bw,
          para.height, b.quarterTurns));
    }

    // 박스 그룹의 바운딩 박스
    double minX = double.infinity, minY = double.infinity;
    double maxX = -double.infinity, maxY = -double.infinity;
    for (final l in laid) {
      minX = math.min(minX, l.x);
      minY = math.min(minY, l.y);
      maxX = math.max(maxX, l.x + l.fw);
      maxY = math.max(maxY, l.y + l.fh);
    }

    final pad = maxFont * 0.4; // 컨테이너 안쪽 여백
    final boxW = (maxX - minX) + pad * 2;
    final boxH = (maxY - minY) + pad * 2;
    final margin = shortSide * 0.01; // 사진 가장자리와의 최소 여백(거의 구석까지)

    final boxOffset = _boxOffset(settings.containerPosX, settings.containerPosY,
        w, h, boxW, boxH, margin);

    // 캔버스 그리기
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawImage(src, Offset.zero, Paint());

    // 컨테이너 배경 (프리셋 색 + 투명도)
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(boxOffset.dx, boxOffset.dy, boxW, boxH),
        Radius.circular(maxFont * 0.2),
      ),
      Paint()..color = Color(settings.bgColorArgb),
    );

    // 각 박스 텍스트 그리기 (회전 반영: footprint 중심 기준 시계방향 90°×turns)
    for (final l in laid) {
      final dox = boxOffset.dx + pad + (l.x - minX);
      final doy = boxOffset.dy + pad + (l.y - minY);
      if (l.turns % 4 == 0) {
        canvas.drawParagraph(l.para, Offset(dox, doy));
      } else {
        canvas.save();
        canvas.translate(dox + l.fw / 2, doy + l.fh / 2);
        canvas.rotate(l.turns * math.pi / 2);
        canvas.drawParagraph(l.para, Offset(-l.w / 2, -l.h / 2));
        canvas.restore();
      }
    }

    // PNG 바이트로 렌더링
    final picture = recorder.endRecording();
    final rendered = await picture.toImage(src.width, src.height);
    final byteData = await rendered.toByteData(format: ui.ImageByteFormat.png);
    if (byteData == null || byteData.lengthInBytes == 0) return imagePath;
    final pngBytes = byteData.buffer.asUint8List();

    // 중간 PNG 파일 저장
    final tempPngPath = '${tempDir.path}/wm_src_$ts.png';
    await File(tempPngPath).writeAsBytes(pngBytes);

    // PNG → JPEG 변환: compressAndGetFile(파일→파일)은 compressWithList(바이트→바이트)보다
    // 안정적이며, 결과물이 갤러리/메모 모두에서 올바르게 표시되는 JPEG 파일 생성
    final tempJpegPath = '${tempDir.path}/wm_$ts.jpg';
    final compressed = await FlutterImageCompress.compressAndGetFile(
      tempPngPath,
      tempJpegPath,
      quality: 92,
      format: CompressFormat.jpeg,
    );

    // 중간 임시 파일 정리
    try { await File(tempPngPath).delete(); } catch (_) {}
    try { await File(rotatedPath).delete(); } catch (_) {}

    if (compressed == null) return imagePath;

    final outFile = File(compressed.path);
    if (!await outFile.exists() || await outFile.length() == 0) return imagePath;

    return outFile.path;
  } catch (_) {
    return imagePath;
  }
}

/// 측정 완료된 박스 (그릴 파라그래프 + 위치/크기 px)
class _LaidBox {
  final ui.Paragraph para;
  final double x;
  final double y;
  final double w; // 파라그래프 자연 너비
  final double h; // 파라그래프 높이
  final int turns; // 시계방향 90°×turns
  _LaidBox(this.para, this.x, this.y, this.w, this.h, this.turns);
  bool get _swapped => turns % 2 != 0;
  double get fw => _swapped ? h : w; // 회전 반영 footprint 너비
  double get fh => _swapped ? w : h; // 회전 반영 footprint 높이
}

String _boxText(WatermarkBox b, DateTime now, String? address) {
  switch (b.type) {
    case WatermarkLineType.date:
      return formatWatermarkDate(now, b.dateFormat);
    case WatermarkLineType.time:
      return b.timeFormat.isEmpty ? '' : formatWatermarkTime(now, b.timeFormat);
    case WatermarkLineType.customText:
    case WatermarkLineType.customText2:
      return switch (b.textContent) {
        WatermarkTextContent.text => b.customText.trim(),
        WatermarkTextContent.year => '${now.year}',
        WatermarkTextContent.address =>
          (address != null && address.trim().isNotEmpty)
              ? '${String.fromCharCode(Icons.location_on.codePoint)} ${address.trim()}'
              : '',
      };
  }
}

/// 워터마크 날짜 형식(사진·설정 미리보기·카메라 미리보기 공용).
String formatWatermarkDate(DateTime dt, String format) {
  final y = dt.year.toString();
  final yy = (dt.year % 100).toString().padLeft(2, '0');
  final mm = dt.month.toString().padLeft(2, '0');
  final dd = dt.day.toString().padLeft(2, '0');
  final hh = dt.hour.toString().padLeft(2, '0');
  final min = dt.minute.toString().padLeft(2, '0');
  final sec = dt.second.toString().padLeft(2, '0');
  final mmm = _monthAbbr[dt.month - 1];
  switch (format) {
    case 'yy/MM/dd':
      return '$yy/$mm/$dd';
    case 'MM/dd':
      return '$mm/$dd';
    case 'MMM/dd':
      return '$mmm/$dd';
    case 'yyyy MMM dd':
      return '$y $mmm $dd';
    case 'yyyy-MM-dd HH:mm:ss':
      return '$y-$mm-$dd $hh:$min:$sec';
    case 'yyyy-MM-dd HH:mm':
      return '$y-$mm-$dd $hh:$min';
    default:
      return '$y-$mm-$dd';
  }
}

const _monthAbbr = [
  'JAN', 'FEB', 'MAR', 'APR', 'MAY', 'JUN',
  'JUL', 'AUG', 'SEP', 'OCT', 'NOV', 'DEC',
];

/// 워터마크 시각 형식(HH:mm / HH:mm:ss).
String formatWatermarkTime(DateTime dt, String format) {
  final hh = dt.hour.toString().padLeft(2, '0');
  final min = dt.minute.toString().padLeft(2, '0');
  final sec = dt.second.toString().padLeft(2, '0');
  switch (format) {
    case 'HH:mm:ss':
      return '$hh:$min:$sec';
    default:
      return '$hh:$min';
  }
}

String _fontFamily(WatermarkFont f) {
  switch (f) {
    case WatermarkFont.monospace:
      return 'monospace';
    case WatermarkFont.serif:
      return 'serif';
    case WatermarkFont.sansSerif:
      return 'sans-serif';
    case WatermarkFont.heavy:
      return kWatermarkHeavyFont;
  }
}

ui.FontWeight _fontWeight(WatermarkWeight w) {
  switch (w) {
    case WatermarkWeight.normal:
      return ui.FontWeight.w400;
    case WatermarkWeight.bold:
      return ui.FontWeight.w700;
    case WatermarkWeight.black:
      return ui.FontWeight.w900;
  }
}

ui.TextAlign _uiTextAlign(WatermarkAlign a) {
  switch (a) {
    case WatermarkAlign.left:
      return ui.TextAlign.left;
    case WatermarkAlign.center:
      return ui.TextAlign.center;
    case WatermarkAlign.right:
      return ui.TextAlign.right;
  }
}

Offset _boxOffset(double posX, double posY, double w, double h, double boxW,
    double boxH, double margin) {
  final freeW = math.max(0.0, w - boxW - margin * 2);
  final freeH = math.max(0.0, h - boxH - margin * 2);
  return Offset(margin + posX * freeW, margin + posY * freeH);
}
