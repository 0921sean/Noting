// 한 줄 입력(#65) — 미리보기에서 확인한 계획을 DB에 쓴다.
//
// 읽기·쓰기 함수를 주입받는 건 weekly_template.dart와 같은 이유다: 가짜 DB로 끝까지
// 돌려 보려고(test/one_line_plan_test.dart). TodoScreen은 Supabase 없이는 뜨지 않는다.
//
// 여기서 나가는 것은 **사용자가 확인한 할 일 이름과 시각**이고, 가는 곳은 지금까지와 같은
// 사용자 본인의 Supabase 행이다. 적은 문장 원문은 어디에도 보내지 않는다.

import '../models/time_record.dart';
import '../models/todo.dart';
import 'one_line_parser.dart';
import 'one_line_plan.dart';
import 'weekly_template.dart' show CreateTodosBatch, ReadTodosForDate;

/// 끝 시각까지 정해진 시간 기록 한 건 (`SupabaseService.createTimeRecordsBatch`의 입력).
typedef NewTimeRecord = ({int todoId, String start, String end});

/// 시간 기록 여러 건을 한 번에 넣는 함수 (`SupabaseService.createTimeRecordsBatch`).
typedef CreateTimeRecordsBatch = Future<List<TimeRecord>> Function(
    List<NewTimeRecord> rows);

/// 저장 결과.
class OneLineSaveResult {
  /// 이번 저장이 닿은 할 일 — 새로 만든 것과, 이름이 같아 시간만 붙인 기존 것. 화면 순서.
  final List<Todo> todos;

  /// 그중 새로 만든 할 일 수.
  final int createdCount;

  /// 저장된 시간 기록 수.
  final int recordCount;

  const OneLineSaveResult({
    required this.todos,
    required this.createdCount,
    required this.recordCount,
  });
}

/// 할 일은 만들어졌는데 시간 기록을 넣다가 실패했다.
///
/// 두 번의 요청 사이에서 끊기면 생긴다. 화면은 "저장 안 됨"이 아니라 이 상태를 그대로
/// 알려야 하고, 만들어진 할 일을 투두 화면에 넘겨야 한다(안 넘기면 앱을 다시 켤 때까지
/// 안 보인다). 다시 저장하면 같은 이름의 할 일에 시간만 붙으므로 할 일이 두 벌 생기지 않는다.
class OneLinePartialSave implements Exception {
  final List<Todo> createdTodos;
  final Object cause;

  const OneLinePartialSave(this.createdTodos, this.cause);

  @override
  String toString() => 'OneLinePartialSave(${createdTodos.length} todos): $cause';
}

int _byDisplayOrder(Todo a, Todo b) {
  final byOrder = a.orderIndex.compareTo(b.orderIndex);
  if (byOrder != 0) return byOrder;
  final byCreated = a.createdAt.compareTo(b.createdAt);
  if (byCreated != 0) return byCreated;
  return (a.id ?? 0).compareTo(b.id ?? 0);
}

/// [plan]을 [dateKey] 날짜에 저장한다.
///
/// - 그 날짜에 **같은 이름의 할 일이 이미 있으면 거기에 시간만 붙인다**(여럿이면 화면에서
///   가장 위의 것). 없으면 목록 맨 뒤에 새로 만든다. 외부 비서 경로(`openclaw.log_time`)와
///   같은 규칙이라 어느 쪽으로 넣어도 결과가 같다.
/// - 기존 할 일은 **서버에서 새로 읽는다.** 화면이 들고 있는 목록은 앱을 켠 시점의
///   것이라, 그걸로 판정하면 다른 기기가 넣은 같은 이름이 두 번 생긴다.
/// - 시간 기록은 한 번의 insert로 넣는다 — 전부 들어가거나 전부 안 들어간다.
Future<OneLineSaveResult> saveOneLinePlan({
  required OneLineSavePlan plan,
  required String dateKey,
  required ReadTodosForDate readTodosForDate,
  required CreateTodosBatch createTodosBatch,
  required CreateTimeRecordsBatch createTimeRecords,
}) async {
  final existing = List.of(await readTodosForDate(dateKey))
    ..sort(_byDisplayOrder);
  final byName = <String, Todo>{};
  var nextOrder = 0;
  for (final t in existing) {
    byName.putIfAbsent(t.text.trim(), () => t);
    if (t.orderIndex >= nextOrder) nextOrder = t.orderIndex + 1;
  }

  final newNames = <String>[];
  final newOrders = <int>[];
  for (final todo in plan.todos) {
    if (byName.containsKey(todo.name) || newNames.contains(todo.name)) continue;
    newNames.add(todo.name);
    newOrders.add(nextOrder++);
  }

  var created = const <Todo>[];
  if (newNames.isNotEmpty) {
    // insert().select()의 행 반환 순서는 Postgres가 보장하지 않는다(#35) —
    // 순서에 기대지 않고 이름으로 다시 짝짓는다.
    created = List.of(
        await createTodosBatch(newNames, dateKey, orderIndexes: newOrders))
      ..sort(_byDisplayOrder);
    for (final t in created) {
      byName[t.text.trim()] = t;
    }
  }

  final rows = <NewTimeRecord>[];
  final touched = <Todo>[];
  for (final planned in plan.todos) {
    final todo = byName[planned.name];
    final id = todo?.id;
    if (todo == null || id == null) {
      throw StateError('할 일 "${planned.name}"이 만들어지지 않았다');
    }
    if (!touched.contains(todo)) touched.add(todo);
    for (final b in planned.blocks) {
      rows.add((
        todoId: id,
        start: formatClock(b.start),
        end: formatClock(b.end),
      ));
    }
  }

  var recordCount = 0;
  if (rows.isNotEmpty) {
    try {
      recordCount = (await createTimeRecords(rows)).length;
    } catch (e) {
      if (created.isEmpty) rethrow; // 아무것도 안 들어갔다 — 그냥 실패다.
      throw OneLinePartialSave(created, e);
    }
  }
  return OneLineSaveResult(
    todos: touched..sort(_byDisplayOrder),
    createdCount: created.length,
    recordCount: recordCount,
  );
}
