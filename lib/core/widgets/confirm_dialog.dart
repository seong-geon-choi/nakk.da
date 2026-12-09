import 'package:flutter/material.dart';

/// 앱 공용 확인 창(취소 / 확인). 되돌릴 수 없는 동작은 [isDestructive]로 빨간 버튼.
/// 글·입력칸·그래프 등 내용이 특별한 창은 각자 AlertDialog를 쓴다.
class ConfirmDialog extends StatelessWidget {
  final String? title;
  final String content;
  final String confirmLabel;
  final String cancelLabel;
  final bool isDestructive;
  final Widget? extra;

  const ConfirmDialog({
    super.key,
    this.title,
    required this.content,
    this.confirmLabel = '확인',
    this.cancelLabel = '취소',
    this.isDestructive = false,
    this.extra,
  });

  /// 확인을 누르면 true, 취소·바깥 터치·뒤로 가기는 false.
  static Future<bool> show(
    BuildContext context, {
    String? title,
    required String content,
    String confirmLabel = '확인',
    String cancelLabel = '취소',
    bool isDestructive = false,
    bool barrierDismissible = true,
    Widget? extra,
  }) async {
    final result = await showDialog<bool>(
      context: context,
      barrierDismissible: barrierDismissible,
      builder: (_) => ConfirmDialog(
        title: title,
        content: content,
        confirmLabel: confirmLabel,
        cancelLabel: cancelLabel,
        isDestructive: isDestructive,
        extra: extra,
      ),
    );
    return result ?? false;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return AlertDialog(
      title: title == null ? null : Text(title!),
      // 긴 안내문·가로 화면에서도 넘치지 않게 스크롤.
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(content),
            if (extra != null) ...[const SizedBox(height: 12), extra!],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(cancelLabel),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          style: isDestructive
              ? FilledButton.styleFrom(
                  backgroundColor: cs.error,
                  foregroundColor: cs.onError,
                )
              : null,
          child: Text(confirmLabel),
        ),
      ],
    );
  }
}
