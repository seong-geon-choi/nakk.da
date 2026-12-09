import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nakkda/core/widgets/app_toast.dart';

/// 버튼을 누르면 [onTap]으로 토스트를 띄우는 화면.
Future<void> _pump(WidgetTester tester, void Function(BuildContext) onTap) =>
    tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => onTap(context),
            child: const Text('열기'),
          ),
        ),
      ),
    ));

void main() {
  testWidgets('짧은 글은 1.8초 뒤 사라짐', (tester) async {
    await _pump(tester, (c) => showAppToast(c, '저장됨'));
    await tester.tap(find.text('열기'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('저장됨'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1800));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('저장됨'), findsNothing);
  });

  testWidgets('긴 글은 3.5초 동안 보임', (tester) async {
    const long = '알림 권한이 없어 물때 알림을 보낼 수 없습니다. 설정에서 허용해 주세요.';
    await _pump(tester, (c) => showAppToast(c, long));
    await tester.tap(find.text('열기'));
    await tester.pump(); // 토스트를 그린 순간부터 시간이 흐름
    await tester.pump(const Duration(milliseconds: 2500));
    expect(find.text(long), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1500));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text(long), findsNothing);
  });

  testWidgets('진행 표시는 hideAppToast로 닫힘', (tester) async {
    await _pump(tester, (c) => showAppToast(c, '검색 중...', progress: true));
    await tester.tap(find.text('열기'));
    await tester.pump(const Duration(seconds: 10));
    expect(find.text('검색 중...'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    hideAppToast();
    await tester.pump();
    expect(find.text('검색 중...'), findsNothing);
    // 남은 타이머 정리
    await tester.pump(const Duration(minutes: 1));
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('새 토스트는 이전 것을 바꿈', (tester) async {
    var n = 0;
    await _pump(tester, (c) => showAppToast(c, '알림 ${++n}'));
    await tester.tap(find.text('열기'));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.text('열기'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('알림 1'), findsNothing);
    expect(find.text('알림 2'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
  });
}
