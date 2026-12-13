// 하루치 입력(JSON) → PlannerScreen이 받는 값.
//
// 행을 객체로 바꾸는 일은 앱의 Todo.fromMap / TimeRecord.fromMap에 맡긴다 — 여기서 따로
// 해석하면 앱과 어긋날 수 있다. 이 파일이 하는 일은 앱이 화면에 넘길 때와 같은 순서로
// 줄 세우는 것과, 입력이 그 날짜 것이 맞는지 확인하는 것뿐이다.

import 'dart:convert';

import 'package:noting/models/time_record.dart';
import 'package:noting/models/todo.dart';

/// 플래너 체크리스트의 칸 수. planner_screen.dart가 12칸으로 고정해 그린다.
/// (그 값을 읽어 올 길이 없어 경고 문구용으로만 적어 둔다 — 그림에는 영향이 없다.)
const kPlannerChecklistSlots = 12;

class DayData {
  final DateTime date;
  final List<Todo> todos;
  final Map<int, List<TimeRecord>> timeRecords;

  const DayData({
    required this.date,
    required this.todos,
    required this.timeRecords,
  });

  /// `{"date": "YYYY-MM-DD", "todos": [...], "time_records": [...]}`
  /// 행의 열 이름은 Supabase 테이블과 같다(= fromMap이 읽는 이름).
  factory DayData.fromJson(String source) {
    final root = jsonDecode(source);
    if (root is! Map<String, dynamic>) {
      throw const FormatException('최상위가 객체가 아니다');
    }
    final dateText = root['date'];
    if (dateText is! String) throw const FormatException('date가 없다');
    final date = parseDay(dateText);

    final todos = [
      for (final row in (root['todos'] as List? ?? const []))
        Todo.fromMap(row as Map<String, dynamic>),
    ];
    for (final t in todos) {
      // 다른 날짜의 할 일이 섞여 들어오면 조용히 그리지 않고 멈춘다.
      if (t.date != dateText) {
        throw FormatException('할 일 ${t.id}의 날짜(${t.date})가 $dateText 이 아니다');
      }
      if (t.id == null) throw const FormatException('id 없는 할 일이 있다');
    }
    // 앱이 목록을 읽는 순서: order_index → created_at (SupabaseService.readAllTodos).
    // id는 둘 다 같을 때 실행마다 결과가 달라지지 않게 하는 마지막 기준.
    todos.sort((a, b) {
      final byOrder = a.orderIndex.compareTo(b.orderIndex);
      if (byOrder != 0) return byOrder;
      final byCreated = a.createdAt.compareTo(b.createdAt);
      if (byCreated != 0) return byCreated;
      return a.id!.compareTo(b.id!);
    });

    final ids = {for (final t in todos) t.id!};
    final records = <int, List<TimeRecord>>{};
    for (final row in (root['time_records'] as List? ?? const [])) {
      final r = TimeRecord.fromMap(row as Map<String, dynamic>);
      if (!ids.contains(r.todoId)) {
        throw FormatException('시간 기록 ${r.id}가 이 날짜에 없는 할 일(${r.todoId})을 가리킨다');
      }
      records.putIfAbsent(r.todoId, () => []).add(r);
    }
    // 앱과 같은 정렬 (SupabaseService.readTimeRecordsForDate).
    for (final list in records.values) {
      list.sort((a, b) => a.startTime.compareTo(b.startTime));
    }
    return DayData(date: date, todos: todos, timeRecords: records);
  }

  /// 그림은 앱과 똑같이 나오지만 보는 사람이 놀랄 수 있는 것들.
  List<String> get notes {
    final out = <String>[];
    if (todos.isEmpty) out.add('이 날짜에 할 일이 없다 — 빈 플래너가 나온다');
    if (todos.length > kPlannerChecklistSlots) {
      out.add('할 일이 ${todos.length}개다 — 체크리스트에는 앞의 '
          '$kPlannerChecklistSlots개만 나온다(앱도 같다)');
    }
    final open = timeRecords.values
        .expand((l) => l)
        .where((r) => r.endTime == null)
        .length;
    if (open > 0) {
      out.add('끝나지 않은 시간 기록이 $open건 있다 — 앱과 같이 시작부터 60분으로 그려진다');
    }
    if (timeRecords.isEmpty && todos.every((t) => t.startTime == null)) {
      // 그 문구는 글꼴 이름 없이 그려져서 한글이 OS의 대체 글꼴로 나온다(기기와 맥이 다르다).
      out.add("시간 기록이 없다 — 시간표에 앱의 안내 문구('▶ 탭하면 시간 기록')가 나오고, "
          '그 글자 모양은 기기와 다르다');
    }
    return out;
  }
}

/// 'YYYY-MM-DD'만 받는다. 2026-02-31처럼 없는 날짜는 거부한다.
DateTime parseDay(String text) {
  final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(text);
  if (m == null) throw FormatException('날짜 형식이 YYYY-MM-DD가 아니다: $text');
  final y = int.parse(m[1]!), mo = int.parse(m[2]!), d = int.parse(m[3]!);
  final date = DateTime(y, mo, d);
  if (date.year != y || date.month != mo || date.day != d) {
    throw FormatException('없는 날짜다: $text');
  }
  return date;
}

/// 앱의 공유 파일 이름과 같은 꼴(planner_YYYYMMDD) — planner_screen.dart `_exportImage`.
String plannerFileStem(DateTime date) {
  final mm = date.month.toString().padLeft(2, '0');
  final dd = date.day.toString().padLeft(2, '0');
  return 'planner_${date.year}$mm$dd';
}
