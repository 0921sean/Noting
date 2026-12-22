// 다른 날의 할 일 이름 불러오기 — '어제'(#90)와 '지난주 같은 요일'(#44).
//
// 화면(todo_screen)·Supabase와 떼어 둔 이유: 순서·중복 판정·인덱스 부여를
// 네트워크 없이 단위 테스트로 고정해 두려고. 가져오기 순서가 뒤바뀌던 #35가
// 정확히 이 종류의 로직에서 났다.
//
// 두 출처가 하는 일은 같다: 그날 목록의 **이름과 순서만** 미완료로 복사한다. 원본 날짜는
// 읽기만 한다(옮기기가 아니다). 시간 기록은 복사하지 않는다 — "실제로 한 일"이라 미리
// 넣으면 플래너에 하지 않은 블록이 생긴다.

import '../models/todo.dart';

/// 해당 날짜의 할 일을 읽는 함수 (`SupabaseService.readTodosForDate`).
typedef ReadTodosForDate = Future<List<Todo>> Function(String date);

/// 이름 목록으로 할 일을 한 번에 만드는 함수 (`SupabaseService.createTodosBatch`).
/// 받는 값이 이름·날짜·인덱스뿐이라 완료 상태와 시간은 넘어갈 길이 없다.
typedef CreateTodosBatch = Future<List<Todo>> Function(
    List<String> texts, String date,
    {List<int>? orderIndexes});

/// 주어진 할 일들 중 시간 기록이 달린 것의 id (`SupabaseService.todoIdsWithTimeRecords`).
typedef TodoIdsWithTimeRecords = Future<Set<int>> Function(List<int> todoIds);

/// 할 일 여러 개를 한 번에 지우는 함수 (`SupabaseService.deleteTodosBatch`).
typedef DeleteTodosBatch = Future<void> Function(List<int> todoIds);

/// 지난주 같은 요일(7일 전)의 날짜.
///
/// `subtract(Duration(days: 7))`이 아니라 달력 연산으로 구한다 — Duration은
/// 168시간을 빼는 거라 서머타임이 있는 시간대에서는 하루가 어긋날 수 있다.
DateTime lastWeekSameWeekday(DateTime date) =>
    DateTime(date.year, date.month, date.day - 7);

/// 하루 전의 날짜. 같은 이유로 달력 연산이다.
DateTime dayBefore(DateTime date) =>
    DateTime(date.year, date.month, date.day - 1);

/// 어디서 불러오나.
enum TemplateSource {
  /// 보고 있는 날짜의 하루 전.
  yesterday('yesterday'),

  /// 7일 전 — 지난주 같은 요일.
  lastWeek('last_week');

  const TemplateSource(this.analyticsName);

  /// PostHog `template_applied`의 `template` 값.
  /// ⚠️ 'last_week'는 #44부터 쌓여 온 값이다 — 바꾸면 그날부터 숫자가 끊긴다.
  final String analyticsName;
}

/// [date]에 [source]로 불러올 때 읽는 날짜.
DateTime templateSourceDate(DateTime date, TemplateSource source) =>
    switch (source) {
      TemplateSource.yesterday => dayBefore(date),
      TemplateSource.lastWeek => lastWeekSameWeekday(date),
    };

/// 요일별 기본 출처 — 빈 날 버튼이 이 출처로 불러온다. 메뉴에서는 둘 다 고를 수 있다.
///
/// 이슈 #90 1단계의 결과다(창업자 기록 2026-07-07 ~ 12-11, 155일). 먼저 적어 둔 규칙 —
/// "이름을 불러온 뒤 실제 하루가 되기까지의 조작 수 중앙값이 작은 쪽, 같으면 평균" — 으로
/// 고르면 **일곱 요일 모두 어제**다. 어제 / 7일 전의 중앙값(평균):
///
///   월 9.5(9.7) / 10.0(9.9)   화 8.0(7.2) / 9.0(8.2)   수 7.0(7.1) / 9.0(8.7)
///   목 6.0(6.2) / 7.0(6.7)    금 5.0(5.0) / 5.0(5.5)   토 5.5(6.1) / 7.0(6.3)
///   일 6.0(6.5) / 7.0(7.3)
///
/// 월요일은 이름 일치율로만 보면 7일 전이 낫지만(39.5% 대 23.3%), 지난 월요일은 목록이
/// 길어 지울 것이 많다. 차이는 작다(22일, 중앙값 0.5) — 뒤집으려면 월요일 한 줄만 바꾸면
/// 되고, `test/weekly_template_test.dart`의 표를 같이 고친다.
///
/// ⚠️ 이 표는 "어느 출처가 덜 고치나"이지 "불러오는 편이 직접 적는 것보다 낫다"가 아니다.
/// 같은 자료에서 직접 입력보다 중앙값이 작은 요일은 수요일 하나였다(이슈 #90).
const Map<int, TemplateSource> kDefaultTemplateSourceByWeekday = {
  DateTime.monday: TemplateSource.yesterday,
  DateTime.tuesday: TemplateSource.yesterday,
  DateTime.wednesday: TemplateSource.yesterday,
  DateTime.thursday: TemplateSource.yesterday,
  DateTime.friday: TemplateSource.yesterday,
  DateTime.saturday: TemplateSource.yesterday,
  DateTime.sunday: TemplateSource.yesterday,
};

/// [date]의 기본 출처.
TemplateSource defaultTemplateSource(DateTime date) =>
    kDefaultTemplateSourceByWeekday[date.weekday]!;

/// 빈 날 버튼이 쓸 출처. **버튼은 하나만** 보인다.
///
/// 기본 출처의 날에 할 일이 있으면 그것, 없으면 다른 출처, 둘 다 비었으면 null(버튼 없음).
/// 기본 출처가 비었다고 버튼을 숨기면, 하루 건너 쓴 사람은 불러올 것이 있는데도 버튼을
/// 못 본다. 어느 날에서 불러오는지는 버튼에 날짜로 적히므로 바뀌어도 속지 않는다.
///
/// [hasTodos]는 화면이 아는 범위에서 답한다(네트워크 없음). 실제 복사는 서버에서 다시 읽는다.
TemplateSource? pickEmptyDaySource(
    DateTime date, bool Function(DateTime sourceDate) hasTodos) {
  final first = defaultTemplateSource(date);
  if (hasTodos(templateSourceDate(date, first))) return first;
  for (final other in TemplateSource.values) {
    if (other == first) continue;
    if (hasTodos(templateSourceDate(date, other))) return other;
  }
  return null;
}

const _weekdayKo = ['월', '화', '수', '목', '금', '토', '일'];

/// 버튼 · 메뉴 · 스낵바에 적는 출처 이름. **출처 날짜를 같이 적는다.**
///
///  - 어제: `어제(12/22 화)`. 오늘이 아닌 날짜를 보고 있으면 `전날(12/22 화)` — 내일 목록을
///    미리 짤 때 그 '하루 전'은 어제가 아니라 오늘이다.
///  - 7일 전: `지난주 화요일(12/16)`.
String templateSourceLabel({
  required DateTime date,
  required TemplateSource source,
  required DateTime today,
}) {
  final from = templateSourceDate(date, source);
  final md = '${from.month}/${from.day}';
  final wd = _weekdayKo[from.weekday - 1];
  switch (source) {
    case TemplateSource.yesterday:
      final isToday = date.year == today.year &&
          date.month == today.month &&
          date.day == today.day;
      return '${isToday ? '어제' : '전날'}($md $wd)';
    case TemplateSource.lastWeek:
      return '지난주 $wd요일($md)';
  }
}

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

/// [source](불러올 날의 할 일)를 [target](대상 날짜에 이미 있는 할 일)
/// 뒤에 붙일 계획을 세운다.
///
/// - 순서는 넘겨받은 리스트 순서가 아니라 `order_index → created_at → id`로
///   다시 정렬한다. 화면·DB가 쓰는 정렬과 같아야 "그날 보던 순서"가 된다.
/// - 대상에 같은 이름이 이미 있으면 건너뛴다. 원본 안에서 이름이 겹치면 한 번만
///   복사한다 — 그래야 두 번 눌러도 같은 이름이 늘지 않는다.
/// - 완료 여부는 보지 않는다. 그날 끝낸 일도 이 날엔 다시 할 일이다.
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

/// 되돌리기 결과.
class TemplateUndoResult {
  /// 지운 할 일의 id.
  final List<int> deletedIds;

  /// 불러온 뒤 시간 기록이 생겨서 지우지 않고 남긴 개수.
  final int kept;

  const TemplateUndoResult({required this.deletedIds, required this.kept});
}

/// 방금 불러온 것([created])을 한 번에 지운다 — 스낵바의 '되돌리기'.
///
/// **이번에 만든 것만** 지운다. 대상 날짜에 원래 있던 할 일과 원본 날짜는 건드리지 않는다.
///
/// 불러온 뒤 그새 시간 기록이 생긴 할 일은 지우지 않고 남긴다. 할 일을 지우면 시간 기록도
/// 같이 지워지는데(DB의 ON DELETE CASCADE), 그건 "실제로 한 일"이라 되돌리기 한 번에
/// 사라지면 안 된다. ▶를 눌러 둔 진행 중 타이머도 기록이 있는 것으로 잡힌다.
///
/// 지우기는 요청 한 번이다 — 일부만 지워진 채 끝나지 않는다.
Future<TemplateUndoResult> undoTemplateCopy({
  required List<Todo> created,
  required TodoIdsWithTimeRecords todoIdsWithTimeRecords,
  required DeleteTodosBatch deleteTodosBatch,
}) async {
  final ids = [
    for (final t in created)
      if (t.id != null) t.id!,
  ];
  if (ids.isEmpty) return const TemplateUndoResult(deletedIds: [], kept: 0);
  final timed = await todoIdsWithTimeRecords(ids);
  final toDelete = [
    for (final id in ids)
      if (!timed.contains(id)) id,
  ];
  if (toDelete.isNotEmpty) await deleteTodosBatch(toDelete);
  return TemplateUndoResult(
    deletedIds: toDelete,
    kept: ids.length - toDelete.length,
  );
}
