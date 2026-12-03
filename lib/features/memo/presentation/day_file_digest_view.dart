import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../core/router/app_router.dart';
import '../domain/models/day_file.dart';

import '../domain/day_file_digest.dart';

/// 날짜 파일 내용 요약 표시. 바다에서 먼 곳의 기록이면 테스트 기록일 수 있다고 강조한다.
class DayFileDigestView extends StatelessWidget {
  final DayFileDigest digest;
  const DayFileDigestView(this.digest, {super.key});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final l in digest.lines)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(l, style: const TextStyle(fontSize: 13)),
          ),
        if (digest.isInland)
          Text('바다에서 먼 곳의 기록입니다 — 테스트한 기록일 수 있습니다',
              style: TextStyle(fontSize: 12, color: cs.error)),
      ],
    );
  }
}

/// 확인 창 아래 버튼 줄: [지도에서 보기] [취소] [삭제]처럼 한 줄에 버튼 모양으로.
/// 창 폭이 좁아도 줄바꿈되지 않게 칸을 나눠 쓴다.
class DigestActionRow extends StatelessWidget {
  final VoidCallback? onMap;
  final String cancelLabel;
  final VoidCallback onCancel;
  final String? confirmLabel;
  final VoidCallback? onConfirm;

  const DigestActionRow({
    super.key,
    this.onMap,
    this.cancelLabel = '취소',
    required this.onCancel,
    this.confirmLabel,
    this.onConfirm,
  });

  @override
  Widget build(BuildContext context) {
    final style = ButtonStyle(
      padding: WidgetStateProperty.all(const EdgeInsets.symmetric(horizontal: 4)),
      visualDensity: VisualDensity.compact,
      textStyle: WidgetStateProperty.all(const TextStyle(fontSize: 13)),
    );
    Widget fit(String t) => FittedBox(fit: BoxFit.scaleDown, child: Text(t));
    return Row(
      children: [
        if (onMap != null) ...[
          Expanded(
            flex: 3,
            child: OutlinedButton(
                style: style, onPressed: onMap, child: fit('지도에서 보기')),
          ),
          const SizedBox(width: 6),
        ],
        Expanded(
          flex: 2,
          child: OutlinedButton(
              style: style, onPressed: onCancel, child: fit(cancelLabel)),
        ),
        if (confirmLabel != null) ...[
          const SizedBox(width: 6),
          Expanded(
            flex: 2,
            child: FilledButton(
              style: style.copyWith(
                  backgroundColor: WidgetStateProperty.all(Colors.red.shade700),
                  foregroundColor: WidgetStateProperty.all(Colors.white)),
              onPressed: onConfirm,
              child: fit(confirmLabel!),
            ),
          ),
        ],
      ],
    );
  }
}

/// 그날 기록을 지도 화면으로 연다(오늘이면 실시간 지도, 지난 날짜면 그 파일).
/// 지도를 닫을 때까지 기다린다.
Future<void> openDayOnMap(BuildContext context, DayFile day) async {
  final n = DateTime.now();
  final d = day.date;
  final today = d.year == n.year && d.month == n.month && d.day == n.day;
  await context.push(AppRoutes.map, extra: today ? null : day.filePath);
}

/// 파일 내용 요약을 창으로 보여 준다(메모 화면 아래 숨은 기록 줄을 눌렀을 때).
Future<void> showDayFileDigest(BuildContext context, DayFile day) async {
  final digest = DayFileDigest.of(day);
  final d = day.date;
  final title = '${d.year}-${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')} 기록 내용';
  final map = await showDialog<bool>(
    context: context,
    builder: (dctx) => AlertDialog(
      title: Text(title),
      content: SingleChildScrollView(child: DayFileDigestView(digest)),
      actions: [
        DigestActionRow(
          onMap: digest.hasLocation ? () => Navigator.pop(dctx, true) : null,
          cancelLabel: '닫기',
          onCancel: () => Navigator.pop(dctx),
        ),
      ],
    ),
  );
  if (map == true && context.mounted) await openDayOnMap(context, day);
}
