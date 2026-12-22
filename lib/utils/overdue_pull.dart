// '밀린 할 일 가져오기'의 고르기 · 나누기 — 화면(todo_screen) 밖으로 뺀 순수 로직.
//
// 뺀 이유: 이 기능과 '어제 불러오기'는 같은 날짜들을 서로 다른 규칙으로 건드린다(이쪽은
// 옮기고 저쪽은 복사한다). 어느 쪽을 먼저 누르느냐에 따라 결과가 달라지는지를 화면 없이
// 가짜 DB로 끝까지 돌려 보려면, 화면 안에 있던 판정이 밖에 있어야 한다(#90).
// 동작은 화면에 있을 때와 같다 — 옮겨 적기만 했다.

import '../models/todo.dart';
import 'weekly_template.dart' show CreateTodosBatch, TodoIdsWithTimeRecords;

/// 그 날짜 목록 맨 끝에 붙일 order_index (`SupabaseService.nextOrderIndex`).
typedef NextOrderIndex = Future<int> Function(String date);

/// 할 일들의 날짜를 옮긴다 (`SupabaseService.moveTodosToDate`).
typedef MoveTodosToDate = Future<List<Todo>> Function(
    List<int> todoIds, String date,
    {List<int>? orderIndexes});

/// [targetKey]보다 앞선 날짜 키들, 오래된 날부터.
/// 날짜 키(YYYY-MM-DD)는 사전순 = 시간순이다.
List<String> pastDateKeys(Map<String, List<Todo>> byDate, String targetKey) =>
    byDate.keys.where((k) => k.compareTo(targetKey) < 0).toList()..sort();

/// [targetKey] 이전의 미완료 할 일을 오래된 날부터 모은다.
///
/// 같은 내용이 여러 날에 밀려 있으면 가장 오래된 것 하나만 고르고, 대상 날짜에 이미
/// 같은 내용이 있으면 건너뛴다(반복해서 눌러도 늘지 않게).
///
/// ⚠️ 건너뛴 것은 **원래 날짜에 미완료로 그대로 남는다.** '어제 불러오기'로 이름을 먼저
/// 복사해 두면 이 함수는 그 이름을 전부 건너뛰므로, 어제의 미완료는 어제에 남는다(#90
/// PR의 '누르는 순서' 절).
List<Todo> collectOverdue(Map<String, List<Todo>> byDate, String targetKey) {
  final existing = (byDate[targetKey] ?? const <Todo>[]).map((t) => t.text).toSet();
  final seen = <String>{};
  final overdue = <Todo>[];
  for (final k in pastDateKeys(byDate, targetKey)) {
    for (final t in (byDate[k] ?? const <Todo>[])) {
      if (t.done || t.id == null) continue;
      if (existing.contains(t.text)) continue;
      if (!seen.add(t.text)) continue;
      overdue.add(t);
    }
  }
  return overdue;
}

/// 가져온 결과.
class OverduePullResult {
  /// 날짜를 옮긴 할 일 (원래 날짜에서는 빠진다).
  final List<Todo> moved;

  /// 시간 기록이 달려 있어 옮기지 않고 새로 만든 사본 (원본은 그 날에 남는다).
  final List<Todo> created;

  const OverduePullResult({required this.moved, required this.created});

  /// 대상 날짜에 붙일 순서 — DB 정렬(order_index)과 같게.
  List<Todo> get merged => [...moved, ...created]
    ..sort((a, b) => a.orderIndex.compareTo(b.orderIndex));
}

/// [overdue]([collectOverdue]가 고른 것)를 [targetKey] 날짜로 가져온다.
///
/// **시간 기록이 달린 할 일은 옮기지 않고 복사한다.** 시간 기록은 자체 날짜가 없고
/// 할 일의 date를 따라가서, 옮기면 그 날 플래너에서 시간 블록이 사라지고 오늘 하지도
/// 않은 블록이 생긴다. 실제로 일한 기록은 그 날에 남긴다.
///
/// 옮기는 것과 복사하는 것이 섞여도 **원래 보던 순서**가 유지되도록, [overdue]에서의
/// 위치를 그대로 order_index로 쓴다(둘을 따로 매기면 옮긴 게 전부 앞으로, 복사한 게
/// 전부 뒤로 몰려 순서가 뒤바뀐다).
Future<OverduePullResult> pullOverdueTodos({
  required List<Todo> overdue,
  required String targetKey,
  required TodoIdsWithTimeRecords todoIdsWithTimeRecords,
  required NextOrderIndex nextOrderIndex,
  required MoveTodosToDate moveTodosToDate,
  required CreateTodosBatch createTodosBatch,
}) async {
  final withRecords =
      await todoIdsWithTimeRecords(overdue.map((t) => t.id!).toList());
  final base = await nextOrderIndex(targetKey);
  final moveIds = <int>[], moveOrders = <int>[];
  final copyTexts = <String>[], copyOrders = <int>[];
  for (int i = 0; i < overdue.length; i++) {
    final t = overdue[i];
    if (withRecords.contains(t.id)) {
      copyTexts.add(t.text);
      copyOrders.add(base + i);
    } else {
      moveIds.add(t.id!);
      moveOrders.add(base + i);
    }
  }
  final moved =
      await moveTodosToDate(moveIds, targetKey, orderIndexes: moveOrders);
  final created =
      await createTodosBatch(copyTexts, targetKey, orderIndexes: copyOrders);
  return OverduePullResult(moved: moved, created: created);
}
