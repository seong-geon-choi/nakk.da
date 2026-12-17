// 나침반 8자 흔들기 감지(순수 로직). 방향 값만으로 판단한다:
// 짧은 시간([window]) 안에 방향이 크게([thresholdDeg] 이상) 오가면 흔드는 중으로 본다.

class CompassShakeDetector {
  CompassShakeDetector({
    this.window = const Duration(seconds: 3),
    this.thresholdDeg = 270,
  });

  final Duration window;
  final double thresholdDeg;

  final _moves = <({DateTime at, double deg})>[];
  double? _last;

  /// 방향 값 하나를 넣는다. 지금 흔드는 중이면 true.
  bool feed(DateTime at, double heading) {
    final last = _last;
    _last = heading;
    if (last != null) {
      var d = (heading - last).abs() % 360;
      if (d > 180) d = 360 - d;
      _moves.add((at: at, deg: d));
    }
    _moves.removeWhere((m) => at.difference(m.at) > window);
    final sum = _moves.fold<double>(0, (s, m) => s + m.deg);
    return sum >= thresholdDeg;
  }

  void reset() {
    _moves.clear();
    _last = null;
  }
}
