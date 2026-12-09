import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:nakkda/features/settings/domain/models/app_settings.dart';
import 'package:nakkda/features/settings/presentation/settings_provider.dart';
import 'package:nakkda/features/permission/presentation/permission_provider.dart';
import 'package:nakkda/features/settings/presentation/settings_screen.dart';
import 'package:nakkda/features/permission/presentation/permission_items.dart';

/// 테스트용 SettingsNotifier — 실제 SharedPreferences/파일 시스템 없이 동작
class _FakeSettingsNotifier extends SettingsNotifier {
  final AppSettings _initial;
  _FakeSettingsNotifier(this._initial);

  @override
  Future<AppSettings> build() async => _initial;
}

/// 테스트용 PermissionStatusNotifier
class _FakePermissionNotifier
    extends PermissionStatusNotifier {
  final Map<Permission, PermissionStatus> _statuses;
  _FakePermissionNotifier(this._statuses);

  @override
  Future<Map<Permission, PermissionStatus>> build() async => _statuses;
}

Widget _buildSubject({
  required AppSettings settings,
  required Map<Permission, PermissionStatus> permStatuses,
}) {
  return ProviderScope(
    overrides: [
      settingsProvider.overrideWith(() => _FakeSettingsNotifier(settings)),
      permissionStatusProvider
          .overrideWith(() => _FakePermissionNotifier(permStatuses)),
    ],
    child: const MaterialApp(
      home: SettingsScreen(),
    ),
  );
}

/// 권한 점검 화면은 provider가 아니라 권한 플러그인을 직접 읽는다 → 채널 가짜 응답.
void _mockPermissionChannel({required bool granted}) {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
          const MethodChannel('flutter.baseflow.com/permissions/methods'),
          (call) async => call.method == 'checkPermissionStatus'
              ? (granted ? 1 : 0)
              : null);
}

/// 긴 설정 목록이 스크롤 없이 한 화면에 들어오도록 큰 화면으로 고정.
Future<void> _tallSurface(WidgetTester tester) async {
  await tester.binding.setSurfaceSize(const Size(1080, 6000));
  addTearDown(() => tester.binding.setSurfaceSize(null));
}

void main() {
  final defaultSettings = AppSettings(
    savePath: '/test/save/path',
    photoSavePath: '/test/photos',
    showLocationButton: true,
  );

  Map<Permission, PermissionStatus> statuses(PermissionStatus st) => {
        for (final it in kRequiredPermissionItems)
          for (final p in it.permissions) p: st,
      };
  final allGranted = statuses(PermissionStatus.granted);
  final allDenied = statuses(PermissionStatus.denied);

  group('SettingsScreen', () {
    testWidgets('권한 점검 항목에 허용 개수가 표시된다', (tester) async {
      await _tallSurface(tester);
      await tester.pumpWidget(
        _buildSubject(settings: defaultSettings, permStatuses: allGranted),
      );
      await tester.pumpAndSettle();

      expect(find.text('권한 점검'), findsOneWidget);
      expect(find.text('5 / 5 허용됨'), findsOneWidget);
    });

    testWidgets('권한이 모두 거부되면 허용 개수가 0이다', (tester) async {
      await _tallSurface(tester);
      await tester.pumpWidget(
        _buildSubject(settings: defaultSettings, permStatuses: allDenied),
      );
      await tester.pumpAndSettle();

      expect(find.text('0 / 5 허용됨'), findsOneWidget);
    });

    testWidgets('권한 점검 화면에 권한 항목과 메모 저장 위치가 표시된다', (tester) async {
      _mockPermissionChannel(granted: true);
      await _tallSurface(tester);
      await tester.pumpWidget(
        _buildSubject(settings: defaultSettings, permStatuses: allGranted),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('권한 점검'));
      await tester.pumpAndSettle();

      for (final t in ['마이크', '위치', '카메라', '사진/동영상', '알림']) {
        expect(find.text(t), findsOneWidget, reason: t);
      }
      expect(find.text('메모 저장 위치'), findsOneWidget);
      expect(find.text('/test/save/path'), findsOneWidget);
    });

    testWidgets('권한이 허용되면 권한 점검 화면에 체크 표시가 나온다', (tester) async {
      _mockPermissionChannel(granted: true);
      await _tallSurface(tester);
      await tester.pumpWidget(
        _buildSubject(settings: defaultSettings, permStatuses: allGranted),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('권한 점검'));
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.check_circle), findsWidgets);
      expect(find.byIcon(Icons.cancel_outlined), findsNothing);
    });

    testWidgets('권한이 거부되면 권한 점검 화면에 거부 표시가 나온다', (tester) async {
      _mockPermissionChannel(granted: false);
      await _tallSurface(tester);
      await tester.pumpWidget(
        _buildSubject(settings: defaultSettings, permStatuses: allDenied),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('권한 점검'));
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.cancel_outlined), findsWidgets);
      expect(find.byIcon(Icons.check_circle), findsNothing);
    });

    testWidgets('개발자 메뉴의 현장 정보 버튼 스위치가 설정값과 일치한다', (tester) async {
      await _tallSurface(tester);
      await tester.pumpWidget(
        _buildSubject(
          settings: AppSettings(
              savePath: '/path', photoSavePath: '/photos', showLocationButton: false),
          permStatuses: allGranted,
        ),
      );
      await tester.pumpAndSettle();

      // 버전 항목 7회 연타 → 개발자 메뉴
      final version = find.textContaining('버전');
      for (var i = 0; i < 7; i++) {
        await tester.tap(version);
        await tester.pump();
      }
      await tester.pumpAndSettle();

      final tile = find.widgetWithText(SwitchListTile, '현장 정보 추가 버튼 표시');
      expect(tile, findsOneWidget);
      expect(tester.widget<SwitchListTile>(tile).value, false);
    });

    testWidgets('로딩 중에는 CircularProgressIndicator가 표시된다', (tester) async {
      // Completer를 이용해 타이머 없이 로딩 상태를 재현한다
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            settingsProvider.overrideWith(
              () => _NeverCompleteSettingsNotifier(),
            ),
            permissionStatusProvider
                .overrideWith(() => _FakePermissionNotifier(allGranted)),
          ],
          child: const MaterialApp(home: SettingsScreen()),
        ),
      );
      // pumpAndSettle 없이 pump 1프레임 — 로딩 상태 확인
      await tester.pump();

      expect(find.byType(CircularProgressIndicator), findsOneWidget);
    });
  });
}

/// 절대 완료되지 않는 Completer로 로딩 상태를 유지하는 notifier
class _NeverCompleteSettingsNotifier extends SettingsNotifier {
  @override
  Future<AppSettings> build() {
    // ignore: return_of_do_not_store
    return Completer<AppSettings>().future;
  }
}
