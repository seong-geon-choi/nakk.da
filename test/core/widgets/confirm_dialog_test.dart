import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nakkda/core/widgets/confirm_dialog.dart';

/// 버튼을 눌러 창을 열고, 결과를 [out]에 담는다.
Future<void> _open(WidgetTester tester, List<bool> out,
    {String? title, bool destructive = false, bool barrier = true}) async {
  await tester.pumpWidget(MaterialApp(
    home: Builder(
      builder: (context) => TextButton(
        onPressed: () async => out.add(await ConfirmDialog.show(context,
            title: title,
            content: '본문',
            confirmLabel: '삭제',
            isDestructive: destructive,
            barrierDismissible: barrier)),
        child: const Text('열기'),
      ),
    ),
  ));
  await tester.tap(find.text('열기'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('확인은 true, 취소는 false', (tester) async {
    final out = <bool>[];
    await _open(tester, out, title: '제목');
    expect(find.text('제목'), findsOneWidget);
    await tester.tap(find.text('삭제'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('열기'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('취소'));
    await tester.pumpAndSettle();
    expect(out, [true, false]);
  });

  testWidgets('바깥을 누르면 false, 막으면 닫히지 않음', (tester) async {
    final out = <bool>[];
    await _open(tester, out);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(out, [false]);

    final out2 = <bool>[];
    await _open(tester, out2, barrier: false);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(out2, isEmpty);
    expect(find.text('본문'), findsOneWidget);
  });

  testWidgets('되돌릴 수 없는 동작은 빨간(error) 버튼', (tester) async {
    await _open(tester, [], destructive: true);
    final btn = tester.widget<FilledButton>(find.byType(FilledButton));
    final ctx = tester.element(find.byType(FilledButton));
    expect(btn.style?.backgroundColor?.resolve({}),
        Theme.of(ctx).colorScheme.error);
  });
}
