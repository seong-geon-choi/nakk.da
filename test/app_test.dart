import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:nakkda/app.dart';

import 'helpers/fake_path_provider.dart';

void main() {
  group('App 라우팅', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      useFakePathProvider();
    });

    testWidgets('앱이 예외 없이 빌드에 성공한다', (tester) async {
      await tester.pumpWidget(
        _appScope(),
      );
      // 첫 화면에 계속 도는 로딩 표시가 있어 settle 대신 몇 프레임만 진행.
      await tester.pump(const Duration(seconds: 1));

      expect(find.byType(MaterialApp), findsOneWidget);
    });

    testWidgets('다크 테마가 적용된다', (tester) async {
      await tester.pumpWidget(
        _appScope(),
      );
      // 첫 화면에 계속 도는 로딩 표시가 있어 settle 대신 몇 프레임만 진행.
      await tester.pump(const Duration(seconds: 1));

      final MaterialApp app = tester.widget(find.byType(MaterialApp));
      expect(app.theme?.brightness, Brightness.dark);
    });
  });
}

/// 앱 위젯. 컨테이너를 위젯이 정리하지 않게 한다(실제 앱처럼 프로세스가 끝날 때까지 유지).
/// riverpod 2.6의 selectAsync는 컨테이너 dispose 시 이미 정리된 컨테이너를 읽어
/// 'already disposed' 오류를 내는데, 앱 실행 중에는 일어나지 않는 테스트 종료 단계의 문제다.
Widget _appScope() =>
    UncontrolledProviderScope(container: ProviderContainer(), child: const App());
