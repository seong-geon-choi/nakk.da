import 'package:flutter/services.dart';

/// 폰이 향한 방향 한 번(진북 기준 도, [lowAccuracy]면 보정 필요).
/// [accuracy]: 센서 정확도 0~3(모르면 -1), [errorDeg]: 예상 방향 오차(도, 모르면 null).
typedef CompassReading = ({
  double heading,
  bool lowAccuracy,
  int accuracy,
  double? errorDeg,
});

/// 네이티브 나침반(Compass.kt). 구독하는 동안에만 센서가 켜진다.
/// 센서가 없는 폰이면 PlatformException(code: 'no_sensor')으로 끝난다.
abstract final class CompassService {
  static const _channel = EventChannel('com.sgchoisg.nakkda/compass');

  /// [lat]·[lng]는 자북→진북 보정용(대략적인 위치면 충분).
  static Stream<CompassReading> watch({double? lat, double? lng}) => _channel
      .receiveBroadcastStream({'lat': lat, 'lng': lng})
      .map((e) {
        final m = e as Map;
        final err = (m['err'] as num?)?.toDouble();
        return (
          heading: (m['h'] as num).toDouble(),
          lowAccuracy: m['low'] == true,
          accuracy: (m['acc'] as num?)?.toInt() ?? -1,
          errorDeg: err == null || err < 0 ? null : err,
        );
      });
}
