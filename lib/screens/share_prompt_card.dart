// 하루 끝 "오늘 한 장" 카드(#99) — 투두 목록 맨 위에 놓이는 작은 카드.
//
// 글자만 있는 카드다. 플래너의 작은 미리보기는 넣지 않았다: 미리보기를 그리려면 플래너를 그리는
// 코드(planner_screen.dart — 출력 불변 대상)를 화면 밖에서 한 번 더 돌릴 길을 새로 내야 하고,
// [공유]를 누르면 어차피 플래너 화면이 실제 크기로 먼저 뜬다.
//
// 띄울지 말지는 이 위젯이 모른다(lib/services/share_prompt_service.dart). 여기는 보여 주고,
// 눌린 것을 알려 줄 뿐이다 — 그래서 서버 없이 띄워 볼 수 있다.

import 'package:flutter/material.dart';

/// 카드의 한 줄 제목. 연구 문서(제안 2)의 문구 그대로다.
const kSharePromptTitle = '오늘 한 장이 완성됐어요';

class SharePromptCard extends StatelessWidget {
  const SharePromptCard({
    super.key,
    required this.recordedMinutes,
    required this.onShare,
    required this.onClose,
  });

  /// 지금까지 오늘 기록의 합계(분) — 제목 아래 한 줄로 보여 준다.
  final int recordedMinutes;
  final VoidCallback onShare;
  final VoidCallback onClose;

  /// 125 → '2시간 5분', 120 → '2시간', 45 → '45분'.
  static String formatMinutes(int minutes) {
    final h = minutes ~/ 60;
    final m = minutes % 60;
    if (h == 0) return '$m분';
    if (m == 0) return '$h시간';
    return '$h시간 $m분';
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(top: 8, bottom: 6),
      padding: const EdgeInsets.fromLTRB(14, 12, 8, 8),
      decoration: BoxDecoration(
        color: cs.primary.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(Icons.grid_view_rounded, size: 16, color: cs.primary),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              // 내용만큼만 — 기본값(max)이면 높이가 정해진 자리에서 카드가 그 높이를 다 차지한다.
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  kSharePromptTitle,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: cs.onSurface,
                  ),
                ),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '오늘 기록 ${formatMinutes(recordedMinutes)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: cs.onSurface.withValues(alpha: 0.5),
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: onClose,
                      style: TextButton.styleFrom(
                        foregroundColor: cs.onSurface.withValues(alpha: 0.5),
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        minimumSize: const Size(0, 36),
                        visualDensity: VisualDensity.compact,
                        textStyle: const TextStyle(fontSize: 13),
                      ),
                      child: const Text('닫기'),
                    ),
                    const SizedBox(width: 2),
                    FilledButton(
                      onPressed: onShare,
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        minimumSize: const Size(0, 36),
                        visualDensity: VisualDensity.compact,
                        textStyle: const TextStyle(
                            fontSize: 13, fontWeight: FontWeight.w600),
                      ),
                      child: const Text('공유'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
