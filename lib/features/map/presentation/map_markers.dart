part of 'map_screen.dart';

// ── 분산 배치 포인트 모델 ──────────────────────────────────

class _PlacedPoint {
  final _GpsPoint point;
  final double lat;
  final double lng;
  const _PlacedPoint(this.point, this.lat, this.lng);
}

// 연결선 진행 방향 화살촉(오목 밑변, 흰색). 기본은 오른쪽(+x)을 향하고,
// 배치 시 Transform.rotate로 진행 방향에 맞춘다.
class _DirectionArrowPainter extends CustomPainter {
  const _DirectionArrowPainter();
  @override
  void paint(Canvas canvas, Size s) {
    final w = s.width, h = s.height;
    final path = ui.Path()
      ..moveTo(w * 0.94, h * 0.5) // 끝(tip)
      ..lineTo(w * 0.10, h * 0.10) // 뒤 위
      ..lineTo(w * 0.36, h * 0.5) // 밑변 오목(진행 방향으로 파임)
      ..lineTo(w * 0.10, h * 0.90) // 뒤 아래
      ..close();
    canvas.drawPath(path, Paint()..color = Colors.white);
    canvas.drawPath(
      path,
      Paint()
        ..color = const Color(0x66000000)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.6
        ..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(covariant _DirectionArrowPainter oldDelegate) => false;
}

/// 현재위치 역펄스: 바깥 원 하나가 중심으로 붕괴하다 마지막에 중심 점이 번쩍.
/// [t]는 0~1(AnimationController.value). 웹 시안(implode)과 동일한 키프레임.
/// 따라가기 현위치의 위에서 본 모양(앞머리가 위). 1 배 · 2 자동차 · 3 물고기.
/// 24×24 좌표로 그려 크기에 맞게 늘린다.
class _TopViewPainter extends CustomPainter {
  const _TopViewPainter(this.kind);
  final int kind;

  static ui.Path _poly(List<Offset> pts) => ui.Path()..addPolygon(pts, true);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24, size.height / 24);
    const blueC = Color(0xFF1E88E5);
    final white = Paint()..color = Colors.white;
    final blue = Paint()..color = blueC;
    final outline = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.1
      ..strokeJoin = StrokeJoin.round;
    final glass = Paint()..color = const Color(0xFF90CAF9);
    switch (kind) {
      case 1: // 배: 뾰족한 뱃머리 + 갑판 + 흰 선실(앞창) + 선외기
        final hull = _poly(const [
          Offset(12, 0.5),
          Offset(16, 4),
          Offset(18.3, 9),
          Offset(18.6, 15),
          Offset(17.8, 22.5),
          Offset(6.2, 22.5),
          Offset(5.4, 15),
          Offset(5.7, 9),
          Offset(8, 4),
        ]);
        canvas.drawShadow(hull, Colors.black, 1.5, false);
        canvas.drawPath(hull, blue);
        canvas.drawPath(hull, outline);
        canvas.drawPath(
          _poly(const [
            Offset(12, 3),
            Offset(15, 6),
            Offset(16.6, 10),
            Offset(16.8, 15),
            Offset(16.2, 21),
            Offset(7.8, 21),
            Offset(7.2, 15),
            Offset(7.4, 10),
            Offset(9, 6),
          ]),
          Paint()..color = const Color(0xFFBBDEFB),
        );
        canvas.drawRRect(
          RRect.fromLTRBR(8.6, 10, 15.4, 16.5, const Radius.circular(1)),
          white,
        );
        canvas.drawRect(
          const Rect.fromLTRB(9.4, 10.8, 14.6, 12.2),
          Paint()..color = const Color(0xFF0D47A1),
        );
        canvas.drawRRect(
          RRect.fromLTRBR(10.5, 22.3, 13.5, 24, const Radius.circular(0.5)),
          Paint()..color = const Color(0xFF3C3C3C),
        );
      case 2: // 자동차: 바퀴 + 차체 + 앞유리·지붕·뒷유리 + 사이드미러 + 전조등
        final tire = Paint()..color = const Color(0xFF282828);
        for (final o in const [
          Offset(4.2, 5),
          Offset(17.6, 5),
          Offset(4.2, 16.5),
          Offset(17.6, 16.5),
        ]) {
          canvas.drawRRect(
            RRect.fromLTRBR(
              o.dx,
              o.dy,
              o.dx + 2.2,
              o.dy + 4,
              const Radius.circular(0.8),
            ),
            tire,
          );
        }
        final body = RRect.fromLTRBR(
          5.5,
          1,
          18.5,
          23,
          const Radius.circular(4),
        );
        canvas.drawShadow(ui.Path()..addRRect(body), Colors.black, 1.5, false);
        canvas.drawRRect(body, blue);
        canvas.drawRRect(body, outline);
        canvas.drawPath(
          _poly(const [
            Offset(7, 8),
            Offset(17, 8),
            Offset(15.8, 11),
            Offset(8.2, 11),
          ]),
          glass,
        );
        canvas.drawPath(
          _poly(const [
            Offset(8.2, 17.4),
            Offset(15.8, 17.4),
            Offset(16.6, 19.6),
            Offset(7.4, 19.6),
          ]),
          glass,
        );
        canvas.drawPath(
          _poly(const [Offset(5.6, 9), Offset(3.8, 9.6), Offset(5.6, 10.6)]),
          white,
        );
        canvas.drawPath(
          _poly(const [Offset(18.4, 9), Offset(20.2, 9.6), Offset(18.4, 10.6)]),
          white,
        );
        final lamp = Paint()..color = const Color(0xFFFFEB3B);
        canvas.drawRect(const Rect.fromLTRB(7, 2, 9, 3), lamp);
        canvas.drawRect(const Rect.fromLTRB(15, 2, 17, 3), lamp);
      default: // 물고기: 머리(위) + 꼬리지느러미(아래) + 눈
        canvas.drawPath(
          ui.Path()
            ..moveTo(12, 1)
            ..cubicTo(17.5, 5, 17, 13, 12, 18.5)
            ..cubicTo(7, 13, 6.5, 5, 12, 1)
            ..close(),
          white,
        );
        canvas.drawPath(
          ui.Path()
            ..moveTo(12, 16.5)
            ..lineTo(17.5, 23)
            ..lineTo(12, 21)
            ..lineTo(6.5, 23)
            ..close(),
          white,
        );
        canvas.drawCircle(const Offset(10, 6), 1.2, blue);
        canvas.drawCircle(const Offset(14, 6), 1.2, blue);
    }
  }

  @override
  bool shouldRepaint(covariant _TopViewPainter old) => old.kind != kind;
}

class _PulsePainter extends CustomPainter {
  final double t;
  final Color color;
  const _PulsePainter(this.t, this.color);

  double _lerp(double a, double b, double x) => a + (b - a) * x.clamp(0.0, 1.0);

  @override
  void paint(Canvas canvas, Size s) {
    final c = Offset(s.width / 2, s.height / 2);
    const baseR = 23.0; // 스케일 1일 때 반지름(지름 46px)

    // 붕괴하는 링: 스케일 2.0→0.3, 불투명도는 나타났다 마지막에 사라짐.
    final ringScale = t <= 0.78 ? _lerp(2.0, 0.3, t / 0.78) : 0.3;
    double ringOpacity;
    if (t <= 0.2) {
      ringOpacity = _lerp(0.0, 0.9, t / 0.2);
    } else if (t <= 0.78) {
      ringOpacity = _lerp(0.9, 1.0, (t - 0.2) / 0.58);
    } else if (t <= 0.82) {
      ringOpacity = _lerp(1.0, 0.0, (t - 0.78) / 0.04);
    } else {
      ringOpacity = 0.0;
    }
    if (ringOpacity > 0.01) {
      canvas.drawCircle(
        c,
        baseR * ringScale,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3
          ..color = color.withValues(alpha: ringOpacity),
      );
    }

    // 중심 점: 붕괴 직후(74~82%) 번쩍 커졌다 원래대로.
    double dotScale = 1.0;
    double glow = 0.0;
    if (t >= 0.74 && t < 0.82) {
      final x = (t - 0.74) / 0.08;
      dotScale = _lerp(1.0, 1.7, x);
      glow = _lerp(0.0, 0.5, x);
    } else if (t >= 0.82) {
      dotScale = _lerp(1.7, 1.0, (t - 0.82) / 0.18);
    }
    final dotR = 6.5 * dotScale;
    if (glow > 0.01) {
      canvas.drawCircle(
        c,
        dotR + 5,
        Paint()
          ..color = color.withValues(alpha: glow)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4),
      );
    }
    canvas.drawCircle(c, dotR + 2, Paint()..color = Colors.white);
    canvas.drawCircle(c, dotR, Paint()..color = color);
  }

  @override
  bool shouldRepaint(covariant _PulsePainter old) => old.t != t;
}

// 시간표시용 라벨(위치 + 문구 + 화면 오프셋). 단독은 "HH:mm", 묶음은 "첫~막" 범위.
// offset: 겹쳐 펼친 마커의 부채꼴 이동량(라벨도 같이 이동해 해당 마커 위에 붙게 함).
class _TimeLabel {
  final double lat;
  final double lng;
  final String text;
  final Offset offset;
  const _TimeLabel(this.lat, this.lng, this.text, [this.offset = Offset.zero]);
}

// ── GPS 포인트 모델 ─────────────────────────────────────────

class _GpsPoint {
  final DateTime timestamp;
  final double lat;
  final double lng;
  final bool isMemo;
  final String? text;
  final String? photoPath;
  final String? videoPath;
  final double? fishLength;
  final String? address;
  final bool isCatch; // 알림/카운터로 적재된 조과 기록(🎣) — 조과 보기 ON일 때만 마커 표시
  final String? species; // 조과 마커 색(어종별)용 어종명

  _GpsPoint.fromMemo(MemoEntry e)
    : timestamp = e.timestamp,
      lat = e.latitude!,
      lng = e.longitude!,
      isMemo = true,
      text = e.text,
      photoPath = e.photoPath,
      videoPath = e.videoPath,
      fishLength = e.fishLength,
      address = null,
      isCatch = e.quickCatch,
      species = e.fishSpecies;

  String get timeLabel {
    final h = timestamp.hour.toString().padLeft(2, '0');
    final m = timestamp.minute.toString().padLeft(2, '0');
    return '$h:$m';
  }
}

// ── Esri Ocean placeholder 마스킹 ─────────────────────────────
// Esri Ocean은 데이터가 없는 타일에 'Map data not yet available' 안내 이미지를
// 내보낸다(모든 경우 길이 14226 바이트로 동일). 그 타일을 투명 처리해 아래 베이스
// (위성)가 비치게 한다.
const int _kOceanPlaceholderLen = 14226;
final _kTransparentTile = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYPgPAAEEAQB9ssjfAAAAAElFTkSuQmCC',
);

class _OceanMaskTileProvider extends TileProvider {
  @override
  ImageProvider getImage(TileCoordinates coordinates, TileLayer options) =>
      _OceanMaskImage(getTileUrl(coordinates, options));
}

class _OceanMaskImage extends ImageProvider<_OceanMaskImage> {
  final String url;
  _OceanMaskImage(this.url);

  @override
  Future<_OceanMaskImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture<_OceanMaskImage>(this);

  @override
  ImageStreamCompleter loadImage(
    _OceanMaskImage key,
    ImageDecoderCallback decode,
  ) => MultiFrameImageStreamCompleter(
    codec: _loadCodec(decode),
    scale: 1.0,
    debugLabel: url,
  );

  Future<ui.Codec> _loadCodec(ImageDecoderCallback decode) async {
    var bytes = _kTransparentTile;
    try {
      final res = await http.get(
        Uri.parse(url),
        headers: const {'User-Agent': 'com.sgchoisg.nakkda'},
      );
      if (res.statusCode == 200 &&
          res.bodyBytes.length != _kOceanPlaceholderLen) {
        bytes = res.bodyBytes;
      }
    } catch (_) {
      // 실패 시 투명 타일 유지
    }
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    return decode(buffer);
  }

  @override
  bool operator ==(Object other) =>
      other is _OceanMaskImage && other.url == url;

  @override
  int get hashCode => url.hashCode;
}

// ── 팝업 ──────────────────────────────────────────────────

class _PointPopup extends StatelessWidget {
  final _GpsPoint point;
  final String savePath;
  final VoidCallback onClose;
  // 그날 지점들의 미디어 목록. 사진/동영상 탭 시 이 목록으로 전체화면 갤러리를 연다.
  final List<MediaGalleryItem> galleryItems;

  const _PointPopup({
    required this.point,
    required this.savePath,
    required this.onClose,
    this.galleryItems = const [],
  });

  /// 이 지점의 미디어를 갤러리 목록에서 찾아 그 인덱스로 전체화면을 연다.
  VoidCallback? _openGallery(BuildContext context) {
    final path = point.photoPath ?? point.videoPath;
    final idx = galleryItems.indexWhere((m) => m.path == path);
    if (idx < 0) return null;
    return () => Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => MediaGalleryScreen(
          items: galleryItems,
          initialIndex: idx,
          savePath: savePath,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final mediaTap = _openGallery(context);
    return Card(
      elevation: 8,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 10, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            // 헤더
            Row(
              children: [
                Icon(
                  point.isMemo ? Icons.chat_bubble : Icons.location_on,
                  size: 15,
                  color: point.isMemo
                      ? Colors.blue.shade700
                      : Colors.teal.shade600,
                ),
                const SizedBox(width: 6),
                Text(
                  point.timeLabel,
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 14,
                  ),
                ),
                const Spacer(),
                GestureDetector(
                  onTap: onClose,
                  child: const Icon(Icons.close, size: 18),
                ),
              ],
            ),
            const SizedBox(height: 6),
            // 내용
            if (point.address != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  '📍 ${point.address}',
                  style: const TextStyle(fontSize: 13),
                ),
              ),
            if (point.photoPath != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: SafImage(
                  photoPath: point.photoPath!,
                  savePath: savePath,
                  height: 80,
                  fit: BoxFit.cover,
                  onTap: mediaTap,
                ),
              ),
            if (point.videoPath != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: VideoPlayerWidget(
                  videoPath: point.videoPath!,
                  height: 80,
                  onTap: mediaTap,
                ),
              ),
            if (point.text != null && point.text!.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  point.text!,
                  style: const TextStyle(fontSize: 14),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            if (point.fishLength != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  '📏 ${point.fishLength!.toStringAsFixed(1)}cm',
                  style: TextStyle(
                    fontSize: 13,
                    color: Theme.of(context).colorScheme.primary,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 나침반 바늘: 위쪽 빨강(북)·아래 회색(남), 위에 작은 N.
/// 위쪽(북)을 향한 반투명 부채꼴(60°). 돌려서 폰이 향한 방향을 나타낸다.
class _HeadingConePainter extends CustomPainter {
  const _HeadingConePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.shortestSide / 2;
    final rect = Rect.fromCircle(center: c, radius: r);
    const sweep = math.pi / 3;
    final paint = Paint()
      ..shader = RadialGradient(
        colors: [
          const Color(0xFF1E88E5).withValues(alpha: 0.55),
          const Color(0xFF1E88E5).withValues(alpha: 0.0),
        ],
      ).createShader(rect);
    canvas.drawArc(rect, -math.pi / 2 - sweep / 2, sweep, true, paint);
  }

  @override
  bool shouldRepaint(covariant _HeadingConePainter oldDelegate) => false;
}

class _CompassPainter extends CustomPainter {
  const _CompassPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.shortestSide / 2;
    final w = r * 0.28;
    final north = ui.Path()
      ..moveTo(c.dx, c.dy - r * 0.62)
      ..lineTo(c.dx + w, c.dy)
      ..lineTo(c.dx - w, c.dy)
      ..close();
    final south = ui.Path()
      ..moveTo(c.dx, c.dy + r * 0.62)
      ..lineTo(c.dx + w, c.dy)
      ..lineTo(c.dx - w, c.dy)
      ..close();
    canvas.drawPath(north, Paint()..color = const Color(0xFFE53935));
    canvas.drawPath(south, Paint()..color = const Color(0xFF9E9E9E));
    final tp = TextPainter(
      text: const TextSpan(
        text: 'N',
        style: TextStyle(
          fontSize: 9,
          fontWeight: FontWeight.bold,
          color: Color(0xFFE53935),
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, Offset(c.dx - tp.width / 2, c.dy - r * 0.98));
  }

  @override
  bool shouldRepaint(covariant _CompassPainter oldDelegate) => false;
}
