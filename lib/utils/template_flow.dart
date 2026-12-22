// 불러오기 · 되돌리기 · 지우기에서 "무엇을 세어 보내는가"를 한곳에 모은 것 (#90).
//
// todo_screen 안에 두지 않고 뺀 이유는 todo_import_menu와 같다 — 그 화면은 Supabase 없이는
// 뜨지 않아서, 거기 있는 호출은 테스트가 볼 수 없다. 여기 있으면 가짜 DB로 끝까지 돌리면서
// 나가는 이벤트를 한 건씩 대조할 수 있다(test/template_flow_test.dart).
//
// 이 파일이 보내는 이벤트는 둘뿐이다: `template_applied`, `template_todos_deleted`.
// **`time_recorded`는 보내지 않는다** — 불러오기는 이름만 만들고 시간 기록을 만들지 않는다.
// `todo_created`도 보내지 않는다(#44부터 그랬다 — 직접 적은 할 일만 센다).

import 'dart:async';

import '../models/todo.dart';
import '../services/analytics_service.dart';
import 'template_ledger.dart';
import 'weekly_template.dart';

/// [sourceKey] 날짜의 이름을 [targetKey] 날짜로 불러온다. 복사 자체는 [copyTodosFromDate].
///
/// 실제로 들어간 것이 있을 때만 `template_applied`를 보내고, 만든 할 일의 id를 기기의
/// 장부에 적는다(나중에 지우는 것을 세려고).
Future<TemplateCopyResult> applyTemplate({
  required TemplateSource source,
  required String sourceKey,
  required String targetKey,
  required String entry,
  required ReadTodosForDate readTodosForDate,
  required CreateTodosBatch createTodosBatch,
  List<Todo> localTarget = const [],
}) async {
  final result = await copyTodosFromDate(
    sourceKey: sourceKey,
    targetKey: targetKey,
    readTodosForDate: readTodosForDate,
    createTodosBatch: createTodosBatch,
    localTarget: localTarget,
  );
  if (result.created.isEmpty) return result;
  unawaited(AnalyticsService.templateApplied(
    template: source.analyticsName,
    count: result.created.length,
    skipped: result.skipped,
    entry: entry,
  ));
  await TemplateLedger.record(
    ids: [
      for (final t in result.created)
        if (t.id != null) t.id!,
    ],
    source: source,
    targetKey: targetKey,
  );
  return result;
}

/// 스낵바의 '되돌리기' — 방금 불러온 것([created])만 한 번에 지운다. 지우기는 [undoTemplateCopy].
///
/// [created]에는 **아직 목록에 남아 있는 것만** 넘긴다. 그새 밀어서 지운 것은 그때 이미
/// 셌으므로 여기서 또 세면 두 번이 된다.
Future<TemplateUndoResult> undoTemplate({
  required TemplateSource source,
  required List<Todo> created,
  required TodoIdsWithTimeRecords todoIdsWithTimeRecords,
  required DeleteTodosBatch deleteTodosBatch,
}) async {
  final result = await undoTemplateCopy(
    created: created,
    todoIdsWithTimeRecords: todoIdsWithTimeRecords,
    deleteTodosBatch: deleteTodosBatch,
  );
  if (result.deletedIds.isEmpty) return result;
  // 장부에서도 뺀다 — 안 빼면 지워진 id가 다음 날까지 장부에 남는다.
  await TemplateLedger.take(result.deletedIds);
  unawaited(AnalyticsService.templateTodosDeleted(
    template: source.analyticsName,
    count: result.deletedIds.length,
    via: 'undo',
  ));
  return result;
}

/// 할 일 하나를 지웠다고 알린다(밀어서 지우기). 불러와서 만든 것이었으면 센다.
///
/// 직접 적은 할 일이면 아무것도 보내지 않는다 — 장부에 없다.
Future<void> noteTodoDeleted(int todoId) async {
  final taken = await TemplateLedger.take([todoId]);
  for (final entry in taken.entries) {
    unawaited(AnalyticsService.templateTodosDeleted(
      template: entry.key.analyticsName,
      count: entry.value,
      via: 'swipe',
    ));
  }
}
