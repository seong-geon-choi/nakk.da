/// 따라가기 중 손으로 지도를 움직이거나 확대·축소하면, 따라가기는 그대로 두고
/// 잠시([hold]) 지도를 내 위치로 되돌리지 않는다. 손을 뗀 뒤 [hold]가 지나면
/// 다음 위치부터 다시 내 위치로 옮긴다(확대 수준은 바꾼 그대로 유지).
class FollowPause {
  FollowPause({this.hold = const Duration(seconds: 8)});

  final Duration hold;
  DateTime? _until;

  /// 지도를 손으로 움직이는 동안 계속 부른다(마지막 손짓부터 [hold]).
  void onGesture(DateTime now) => _until = now.add(hold);

  /// 지금 지도를 내 위치로 옮겨도 되는지.
  bool canRecenter(DateTime now) => _until == null || !now.isBefore(_until!);

  void reset() => _until = null;
}
