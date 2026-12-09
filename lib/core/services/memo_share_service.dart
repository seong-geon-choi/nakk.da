import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:path_provider/path_provider.dart';
import 'package:lunar/lunar.dart';
import '../../features/memo/domain/models/memo_entry.dart';
import '../../features/location/domain/models/location_status.dart';
import '../../features/weather/data/weather_service.dart';
import '../../features/tide/data/astro_calc.dart';
import '../widgets/media_gallery_screen.dart' show MediaGalleryItem;
import '../widgets/video_player_widget.dart' show resolveVideoPath;
import 'saf_service.dart';
import 'app_channels.dart';

/// 하루치 메모(blocks)를 본문 텍스트 + 사진 파일로 안드로이드 시스템 공유 시트에 내보낸다.
/// 사용자가 공유 시트에서 네이버 카페/블로그 등 원하는 앱을 직접 선택해 발행한다.
class MemoShareService {
  final _saf = SafService();

  static bool _isAbsolute(String path) =>
      path.startsWith('/') || RegExp(r'^[A-Za-z]:[/\\]').hasMatch(path);

  static const _media = AppChannels.media;

  /// 하루 메모를 공유 창으로 보낸다.
  /// [media]: 보낼 사진·영상(메모에서 고른 것). [includeText]: 메모 글을 함께 보낼지.
  /// [extraImages]: 현장정보 카드 이미지 — 사진 앞에 붙인다.
  Future<void> shareDay({
    required List<dynamic> blocks,
    required String displayName,
    required String savePath,
    required List<MediaGalleryItem> media,
    bool includeText = true,
    List<XFile> extraImages = const [],
  }) async {
    final text = includeText ? _buildText(blocks, displayName) : null;
    // 일부 앱(블로그 등)은 다중 사진 공유 시 본문(EXTRA_TEXT)을 무시한다.
    // 그 경우에도 사용자가 붙여넣을 수 있도록 본문을 클립보드에 복사해 둔다.
    if (text != null) await Clipboard.setData(ClipboardData(text: text));
    final paths = <String>[for (final f in extraImages) f.path];
    final mimes = <String>[for (final _ in extraImages) 'image/png'];
    await _addMediaFiles(media, savePath, paths, mimes);
    await _media.invokeMethod('shareFiles', {
      'paths': paths,
      'mimes': mimes,
      'text': text,
      'subject': displayName,
    });
  }

  /// 고른 사진·영상만 공유 창으로 보낸다(사진은 위치정보를 지운 사본). 보낼 파일이 없으면 false.
  Future<bool> shareMediaList(
      List<MediaGalleryItem> media, String savePath) async {
    final paths = <String>[];
    final mimes = <String>[];
    await _addMediaFiles(media, savePath, paths, mimes);
    if (paths.isEmpty) return false;
    await _media.invokeMethod('shareFiles', {'paths': paths, 'mimes': mimes});
    return true;
  }

  /// 사진·영상을 공유 첨부 파일로 바꿔 [paths]·[mimes]에 덧붙인다.
  /// 영상은 원본을 그대로(복사 없이), 사진은 EXIF를 지운 임시 사본.
  Future<void> _addMediaFiles(List<MediaGalleryItem> media, String savePath,
      List<String> paths, List<String> mimes) async {
    var idx = 0;
    for (final m in media) {
      if (m.isVideo) {
        paths.add(resolveVideoPath(m.path, savePath));
        mimes.add('video/mp4');
      } else {
        final f = await photoFileForShare(m.path, savePath, tag: '${idx++}');
        if (f == null) continue;
        paths.add(f.path);
        mimes.add('image/jpeg');
      }
    }
  }

  /// 사진·영상 한 개를 공유 창으로 보낸다(사진은 위치정보를 지운 사본). 파일이 없으면 false.
  Future<bool> shareMedia(MediaGalleryItem item, String savePath) async {
    final String? path = item.isVideo
        ? resolveVideoPath(item.path, savePath)
        : (await photoFileForShare(item.path, savePath))?.path;
    if (path == null) return false;
    await _media.invokeMethod('shareFiles', {
      'paths': [path],
      'mimes': [item.isVideo ? 'video/mp4' : 'image/jpeg'],
    });
    return true;
  }

  // ── 본문 평문 구성 ─────────────────────────────────────────
  String _buildText(List<dynamic> blocks, String displayName) {
    final sb = StringBuffer()..writeln(displayName);
    for (final b in blocks) {
      if (b is MemoEntry) {
        final line = _entryLine(b);
        if (line != null) sb.writeln('${b.timeLabel}  $line');
      } else if (b is LocationStatus) {
        final detail = _envDetail(b);
        if (detail != null) sb.writeln(detail);
      }
    }
    return sb.toString().trimRight();
  }

  /// 메모 항목의 텍스트 부분(어종/길이/메모). 사진뿐이고 텍스트 없으면 null.
  String? _entryLine(MemoEntry b) {
    final parts = <String>[];
    final species = b.fishSpecies?.trim();
    if (species != null && species.isNotEmpty) {
      final len = b.fishLength != null ? ' ${_fmtLen(b.fishLength!)}cm' : '';
      parts.add('$species$len');
    }
    final t = b.text?.trim();
    if (t != null && t.isNotEmpty) parts.add(t);
    if (parts.isEmpty) return null;
    return parts.join('  ');
  }

  String _fmtLen(double v) =>
      v % 1 == 0 ? v.toStringAsFixed(0) : v.toStringAsFixed(1);

  /// 현장 정보를 상세보기 카드와 동일한 포맷으로 구성.
  /// 물때 자료가 있으면 음력·일출몰·조차·만조/간조 표까지 덧붙인다(상세 팝업과 동일).
  String? _envDetail(LocationStatus s) {
    final lines = <String>[];

    // 카드 1행: 시각 + 주소
    final addr = s.address?.trim();
    final addrText = (addr != null && addr.isNotEmpty)
        ? addr
        : (s.latitude != null
            ? '${s.latitude!.toStringAsFixed(4)}, ${s.longitude!.toStringAsFixed(4)}'
            : '-');
    final h = s.timestamp.hour.toString().padLeft(2, '0');
    final m = s.timestamp.minute.toString().padLeft(2, '0');
    lines.add('$h:$m  📍 $addrText');

    // 카드 2행: 기온 | 수온
    final temp = s.temperature != null ? '기온: ${s.temperature}°C' : '기온: -°C';
    final water = s.waterTemp != null ? '수온 ${s.waterTemp}°C' : '수온 -°C';
    lines.add('🌡 $temp | 💧 $water');

    // 카드 3행: 관측소 | 물때
    final station = (s.stationName != null && s.stationDistance != null)
        ? '${s.stationName} (${s.stationDistance!.toStringAsFixed(1)}km)'
        : '- (-.--km)';
    final tide = (s.tideName != null && s.tideTime != null)
        ? '${s.tideName} (${s.tideTime})'
        : '-물 (- --:--)';
    lines.add('관측소: $station | 🌊 $tide');

    // 카드 4행(있을 때): 바람 | 날씨
    final wx = _weatherLine(s);
    if (wx != null) lines.add(wx);

    // 물때 상세(자료 있을 때만 — 상세 팝업과 동일)
    if (s.tides.isNotEmpty) {
      lines.add('—');
      lines.addAll(_tideDetail(s));
    }

    return lines.join('\n');
  }

  String? _weatherLine(LocationStatus s) {
    final parts = <String>[];
    if (s.windSpeed != null && s.windDeg != null) {
      parts.add(
          '🌬 ${windDegToDirection(s.windDeg!)} ${s.windSpeed!.toStringAsFixed(1)}m/s');
    }
    if (s.weatherCode != null) {
      parts.add('⛅ ${weatherCodeToDesc(s.weatherCode!)}');
    }
    return parts.isEmpty ? null : parts.join(' | ');
  }

  List<String> _tideDetail(LocationStatus s) {
    final ts = s.timestamp;
    final day = DateTime(ts.year, ts.month, ts.day);
    final out = <String>[];

    // 음력·물때·월령
    final lunar = Solar.fromYmd(ts.year, ts.month, ts.day).getLunar();
    final phase = moonPhase(day);
    final summary = StringBuffer('음력 ${lunar.getMonth()}.${lunar.getDay()}');
    if (s.tideName != null) summary.write(' · ${s.tideName}');
    summary.write(' · ${phase.name} ${(phase.illumination * 100).round()}%');
    out.add(summary.toString());

    // 일출몰·월출몰(위경도 있을 때만)
    if (s.latitude != null && s.longitude != null) {
      final sun = sunRiseSet(day, s.latitude!, s.longitude!);
      final moon = moonRiseSet(day, s.latitude!, s.longitude!);
      out.add('🌅 ${_hm(sun.rise)}   🌇 ${_hm(sun.set)}');
      out.add('🌙 출 ${_hm(moon.rise)}   몰 ${_hm(moon.set)}');
    }

    // 조차·날씨
    final range = tidalRange(s.tides);
    final flowWx = [
      if (range != null) '🌊 조차 ${range.rangeCm}cm (약 ${range.percent}%)',
      if (s.weatherCode != null) '⛅ ${weatherCodeToDesc(s.weatherCode!)}',
    ].join('   ');
    if (flowWx.isNotEmpty) out.add(flowWx);

    // 만조/간조 표
    final tides = s.tides;
    for (var i = 0; i < tides.length; i++) {
      final t = tides[i];
      final arrow = t.type == '만조' ? '▲' : '▼';
      final buf = StringBuffer('$arrow ${t.type} ${t.time}');
      if (t.level != null) buf.write('  ${t.level}cm');
      if (i > 0 && t.level != null && tides[i - 1].level != null) {
        final diff = t.level! - tides[i - 1].level!;
        buf.write('  ${diff >= 0 ? '+' : ''}$diff');
      }
      out.add(buf.toString());
    }
    return out;
  }

  String _hm(DateTime? dt) => dt == null
      ? '-'
      : '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';

  // ── 사진 파일 해석 (공유 첨부용) ───────────────────────────
  /// 공유용 사진 파일 — 메타정보(EXIF: GPS·촬영시각·기기)를 지운 임시 사본. 없으면 null.
  Future<File?> photoFileForShare(String photoPath, String savePath,
      {String tag = '0'}) async {
    var eff = photoPath;
    if (_isAbsolute(photoPath) && !File(photoPath).existsSync()) {
      eff = 'photos/${photoPath.split('/').last}';
    }

    // 원본 바이트 확보
    Uint8List? bytes;
    if (_isAbsolute(eff)) {
      final f = File(eff);
      if (f.existsSync()) bytes = await f.readAsBytes();
    } else if (SafService.isSafUri(savePath)) {
      bytes = await _saf.readSafImage(savePath, eff);
    } else {
      final f = File('$savePath/$eff');
      if (f.existsSync()) bytes = await f.readAsBytes();
    }
    if (bytes == null) return null;

    final stripped = await _stripExif(bytes);
    final tmp = await getTemporaryDirectory();
    final file = File('${tmp.path}/share_${tag}_${eff.split('/').last}');
    await file.writeAsBytes(stripped);
    return file;
  }

  /// 사진 메타정보(EXIF) 제거 — 재인코딩(해상도는 유지). 실패 시 원본 반환.
  Future<Uint8List> _stripExif(Uint8List bytes) async {
    try {
      final out = await FlutterImageCompress.compressWithList(
        bytes,
        minWidth: 100000, // 큰 값으로 두어 다운스케일 방지(재인코딩만)
        minHeight: 100000,
        quality: 95,
        keepExif: false,
      );
      return out.isNotEmpty ? out : bytes;
    } catch (_) {
      return bytes;
    }
  }
}
