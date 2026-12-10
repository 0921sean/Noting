// '지난주 같은 요일 불러오기' — 요일 템플릿 v0.
//
// 화면(todo_screen)·Supabase와 떼어 둔 이유: 순서·중복 판정·인덱스 부여를
// 네트워크 없이 단위 테스트로 고정해 두려고. 가져오기 순서가 뒤바뀌던 #35가
// 정확히 이 종류의 로직에서 났다.

import '../models/todo.dart';

/// 해당 날짜의 할 일을 읽는 함수 (`SupabaseService.readTodosForDate`).
typedef ReadTodosForDate = Future<List<Todo>> Function(String date);

/// 이름 목록으로 할 일을 한 번에 만드는 함수 (`SupabaseService.createTodosBatch`).
/// 받는 값이 이름·날짜·인덱스뿐이라 완료 상태와 시간은 넘어갈 길이 없다.
typedef CreateTodosBatch = Future<List<Todo>> Function(
    List<String> texts, String date,
    {List<int>? orderIndexes});

/// 지난주 같은 요일(7일 전)의 날짜.
///
/// `subtract(Duration(days: 7))`이 아니라 달력 연산으로 구한다 — Duration은
/// 168시간을 빼는 거라 서머타임이 있는 시간대에서는 하루가 어긋날 수 있다.
DateTime lastWeekSameWeekday(DateTime date) =>
    DateTime(date.year, date.month, date.day - 7);

/// 무엇을 어떤 순서로 복사할지.
class TemplateCopyPlan {
  /// 복사할 이름. 원본 날짜에서 보이던 순서 그대로.
  final List<String> texts;

  /// [texts]와 같은 길이. **행마다 다른 값**이고 대상 날짜의 기존 항목 뒤에 온다.
  final List<int> orderIndexes;

  /// 대상 날짜에 같은 이름이 이미 있어서 건너뛴 개수.
  final int skipped;

  /// 원본 날짜에 있던 (이름이 있는) 할 일의 종류 수. 0이면 불러올 게 아예 없던 것.
  final int sourceCount;

  const TemplateCopyPlan({
    required this.texts,
    required this.orderIndexes,
    required this.skipped,
    required this.sourceCount,
  });
}

/// [source](지난주 같은 요일의 할 일)를 [target](대상 날짜에 이미 있는 할 일)
/// 뒤에 붙일 계획을 세운다.
///
/// - 순서는 넘겨받은 리스트 순서가 아니라 `order_index → created_at → id`로
///   다시 정렬한다. 화면·DB가 쓰는 정렬과 같아야 "지난주에 보던 순서"가 된다.
/// - 대상에 같은 이름이 이미 있으면 건너뛴다. 원본 안에서 이름이 겹치면 한 번만
///   복사한다 — 그래야 두 번 눌러도 같은 이름이 늘지 않는다.
/// - 완료 여부는 보지 않는다. 지난주에 끝낸 일도 이번 주엔 다시 할 일이다.
TemplateCopyPlan planTemplateCopy({
  required List<Todo> source,
  required List<Todo> target,
}) {
  final sorted = List.of(source)..sort(_byDisplayOrder);
  final existing = {for (final t in target) t.text.trim()};
  var next = 0;
  for (final t in target) {
    if (t.orderIndex >= next) next = t.orderIndex + 1;
  }

  final seen = <String>{};
  final texts = <String>[];
  final orderIndexes = <int>[];
  var skipped = 0;
  for (final t in sorted) {
    final name = t.text.trim();
    if (name.isEmpty) continue;
    if (!seen.add(name)) continue;
    if (existing.contains(name)) {
      skipped++;
      continue;
    }
    texts.add(name);
    orderIndexes.add(next++);
  }
  return TemplateCopyPlan(
    texts: texts,
    orderIndexes: orderIndexes,
    skipped: skipped,
    sourceCount: seen.length,
  );
}

int _byDisplayOrder(Todo a, Todo b) {
  final byOrder = a.orderIndex.compareTo(b.orderIndex);
  if (byOrder != 0) return byOrder;
  final byCreated = a.createdAt.compareTo(b.createdAt);
  if (byCreated != 0) return byCreated;
  return (a.id ?? 0).compareTo(b.id ?? 0);
}

/// 복사 결과.
class TemplateCopyResult {
  /// 새로 만든 할 일. `order_index` 순.
  final List<Todo> created;

  /// 대상 날짜에 이미 있어서 건너뛴 개수.
  final int skipped;

  /// 원본 날짜에 할 일이 하나도 없었는지 ("없어요"와 "이미 다 있어요"를 가른다).
  final bool sourceEmpty;

  const TemplateCopyResult({
    required this.created,
    required this.skipped,
    required this.sourceEmpty,
  });
}

/// [sourceKey] 날짜의 할 일을 [targetKey] 날짜로 복사한다.
///
/// 원본·대상 모두 **서버에서 새로 읽는다.** 화면이 들고 있는 목록은 앱을 켠
/// 시점의 것이라, 다른 기기나 외부 비서가 그 뒤에 넣은 할 일을 모른다 — 그걸로
/// 중복을 판정하면 같은 이름이 두 번 들어간다. [localTarget]은 아직 서버에
/// 반영 중일 수 있는 화면 쪽 항목까지 겹치지 않게 하려고 함께 본다.
///
/// 읽기·쓰기 함수를 주입받는 건 테스트에서 가짜 DB로 끝까지 돌려보기 위해서다.
Future<TemplateCopyResult> copyTodosFromDate({
  required String sourceKey,
  required String targetKey,
  required ReadTodosForDate readTodosForDate,
  required CreateTodosBatch createTodosBatch,
  List<Todo> localTarget = const [],
}) async {
  final fetched = await Future.wait([
    readTodosForDate(sourceKey),
    readTodosForDate(targetKey),
  ]);
  final plan = planTemplateCopy(
    source: fetched[0],
    target: [...fetched[1], ...localTarget],
  );
  if (plan.texts.isEmpty) {
    return TemplateCopyResult(
      created: const [],
      skipped: plan.skipped,
      sourceEmpty: plan.sourceCount == 0,
    );
  }
  final created = await createTodosBatch(plan.texts, targetKey,
      orderIndexes: plan.orderIndexes);
  // insert().select()의 행 반환 순서는 Postgres가 보장하지 않는다(#35).
  // 쓰기 함수가 정렬해 준다고 믿지 않고 여기서 한 번 더 맞춘다.
  final ordered = List.of(created)
    ..sort((a, b) => a.orderIndex.compareTo(b.orderIndex));
  return TemplateCopyResult(
    created: ordered,
    skipped: plan.skipped,
    sourceEmpty: false,
  );
}
