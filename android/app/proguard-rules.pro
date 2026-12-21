# R8/ProGuard keep 규칙 — 릴리스 코드 축소 시 JNI·리플렉션으로 참조되는
# 클래스가 제거돼 릴리스 전용 크래시가 나지 않도록 보존한다.
# (대부분의 Flutter 플러그인은 자체 consumer 규칙을 AAR에 포함하지만,
#  네이티브 의존성은 안전차원에서 명시적으로 keep 한다.)

# ── Flutter 엔진/임베딩 ───────────────────────────────
# 필요한 보존 규칙은 Flutter 빌드 도구(flutter_proguard_rules.pro)와 각 플러그인이 넣는다.
# 전체 보존은 Play 'DEX 코드 최적화 기준점 미만' 경고의 원인이라 두지 않는다.
-dontwarn io.flutter.**

# ── ARCore (com.google.ar:core) — 네이티브 ────────────
-keep class com.google.ar.** { *; }
-dontwarn com.google.ar.**

# ── TensorFlow Lite (tflite_flutter) — JNI ────────────
-keep class org.tensorflow.** { *; }
-keep class org.tensorflow.lite.** { *; }
-dontwarn org.tensorflow.**

# ── Google Play Core (in_app_update) — 라이브러리 자체 규칙 사용 ──
-dontwarn com.google.android.play.core.**

# ── 앱 Kotlin 코드: 리플렉션을 쓰지 않고 Activity/Service/Receiver는 매니페스트 참조로
#    자동 보존되므로 패키지 전체 보존은 두지 않는다. ──

# ── 공통 방어 규칙(리플렉션·JNI·enum 관련 릴리스 크래시 예방) ──
-keepattributes *Annotation*, Signature, InnerClasses, EnclosingMethod
-keepclassmembers class * {
    native <methods>;
}
-keepclassmembers enum * {
    public static **[] values();
    public static ** valueOf(java.lang.String);
}
