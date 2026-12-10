// 투두 화면의 "다른 날에서 할 일 들여오기" 진입점 두 개.
//
// todo_screen 안에 두지 않고 뺀 이유: 그 화면은 Supabase 없이는 뜨지 않아서
// 위젯 테스트를 못 건다. 문구 구분과 잠금은 눈으로만 확인하기엔 놓치기 쉬워
// 상태 없는 위젯으로 떼어 테스트로 고정한다.

import 'package:flutter/material.dart';

enum TodoImportAction {
  /// 밀린 할 일 가져오기 — 못 끝낸 일을 **옮긴다**.
  overdue,

  /// 지난주 같은 요일 불러오기 — 그날 목록을 **복사한다**.
  lastWeek,
}

/// 날짜 줄의 가져오기 메뉴 버튼.
///
/// 아이콘을 하나 더 놓지 않고 메뉴로 묶었다. 날짜 줄은 좁은 폰에서 이미
/// 빠듯하고, 아이콘 둘이 나란히 있으면 어느 쪽이 "옮기기"고 어느 쪽이
/// "복사"인지 눌러보기 전엔 알 수 없다. 메뉴에서는 제목과 설명으로 가른다.
class TodoImportMenu extends StatelessWidget {
  /// 가져오는 중 — 아이콘 자리에 스피너를 띄우고 버튼을 잠근다. 진행 중인 게
  /// 안 보이면 사용자가 다시 눌러 중복 복사가 됐다.
  final bool busy;

  /// 예: '지난주 목요일'
  final String lastWeekLabel;

  final ValueChanged<TodoImportAction> onSelected;

  const TodoImportMenu({
    super.key,
    required this.busy,
    required this.lastWeekLabel,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return PopupMenuButton<TodoImportAction>(
      enabled: !busy,
      tooltip: busy ? '가져오는 중...' : '할 일 가져오기',
      position: PopupMenuPosition.under,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      icon: busy
          ? SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: cs.primary,
              ),
            )
          : Icon(Icons.copy_outlined,
              size: 18, color: cs.onSurface.withOpacity(0.38)),
      onSelected: onSelected,
      itemBuilder: (_) => [
        _item(
          cs,
          value: TodoImportAction.overdue,
          icon: Icons.assignment_late_outlined,
          title: '밀린 할 일 가져오기',
          subtitle: '못 끝낸 할 일을 이 날로 옮겨요',
        ),
        _item(
          cs,
          value: TodoImportAction.lastWeek,
          icon: Icons.event_repeat_outlined,
          title: '$lastWeekLabel 불러오기',
          subtitle: '그날 할 일을 미완료로 복사해요',
        ),
      ],
    );
  }

  PopupMenuItem<TodoImportAction> _item(
    ColorScheme cs, {
    required TodoImportAction value,
    required IconData icon,
    required String title,
    required String subtitle,
  }) {
    return PopupMenuItem<TodoImportAction>(
      value: value,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        children: [
          Icon(icon, size: 18, color: cs.onSurface.withOpacity(0.6)),
          const SizedBox(width: 12),
          Flexible(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(title,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: cs.onSurface,
                    )),
                const SizedBox(height: 2),
                Text(subtitle,
                    style: TextStyle(
                      fontSize: 12,
                      color: cs.onSurface.withOpacity(0.55),
                    )),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 할 일이 없는 날의 화면.
///
/// 빈 날은 지난주 목록이 가장 필요한 순간이라, 메뉴를 열지 않아도 되게 버튼을
/// 꺼내 둔다. 지난주 그 요일에 할 일이 없었으면([lastWeekLabel]이 null) 눌러도
/// 소용없으니 버튼을 아예 안 보인다.
class TodoEmptyState extends StatelessWidget {
  /// 예: '지난주 목요일'. null이면 안내 문구만 보인다.
  final String? lastWeekLabel;
  final bool busy;
  final VoidCallback onLoadLastWeek;

  const TodoEmptyState({
    super.key,
    required this.lastWeekLabel,
    required this.busy,
    required this.onLoadLastWeek,
  });

  @override
  Widget build(BuildContext context) {
    final hint = Text('할 일을 추가해봐요',
        style: TextStyle(
          fontSize: 14,
          color: Theme.of(context).colorScheme.onSurface.withOpacity(0.28),
        ));
    final label = lastWeekLabel;
    if (label == null) return Center(child: hint);
    // 스크롤로 감싼 건 키보드가 올라와 자리가 좁아져도 넘치지 않게 하려고.
    return Center(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            hint,
            const SizedBox(height: 8),
            TextButton.icon(
              onPressed: busy ? null : onLoadLastWeek,
              icon: const Icon(Icons.event_repeat_outlined, size: 16),
              label: Text('$label 할 일 불러오기'),
              style: TextButton.styleFrom(
                textStyle:
                    const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
