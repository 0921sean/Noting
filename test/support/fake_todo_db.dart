// 할 일 · 시간 기록을 메모리에 두는 가짜 DB. 실제 Supabase는 건드리지 않는다.
//
// 불러오기(#90) · 밀린 할 일 가져오기 · 되돌리기를 **진짜 로직으로** 끝까지 돌려 보려고 둔다.
// 함수 모양은 SupabaseService의 것과 같아서 그 자리에 그대로 꽂힌다.
//
// 일부러 하는 것: 읽기와 만들기가 행을 **뒤집어** 돌려준다. 호출부가 돌려받은 순서에 기대면
// 여기서 깨진다(#35가 정확히 그 결함이었다).

import 'dart:convert';

import 'package:noting/models/time_record.dart';
import 'package:noting/models/todo.dart';

class FakeTodoDb {
  final List<Todo> _todos = [];
  final Map<int, List<TimeRecord>> _records = {};
  int _nextId = 1;
  int _nextRecordId = 1;
  int _clock = 1000; // created_at(ms). 만들 때마다 1씩 늘어난다.

  /// 서버로 간 요청을 차례로 적는다 — "읽기만 했다", "지우기는 한 번이었다"를 대조한다.
  final List<String> requests = [];
  bool failReads = false;
  bool failWrites = false;

  int _maxOrder(String date) {
    var max = -1;
    for (final t in _todos) {
      if (t.date == date && t.orderIndex > max) max = t.orderIndex;
    }
    return max;
  }

  Todo _moved(Todo t, {required String date, required int order}) => Todo(
        id: t.id,
        text: t.text,
        date: date,
        done: t.done,
        createdAt: t.createdAt,
        orderIndex: order,
        startTime: t.startTime,
        endTime: t.endTime,
      );

  // ── 미리 넣어 두기 (요청으로 적히지 않는다) ─────────────────────────────────

  /// 할 일 하나를 넣는다. [times]는 `['09:00', '18:00']` 꼴의 시간 기록들(끝이 null이면 진행 중).
  Todo seed(String text, String date,
      {bool done = false, int? order, List<List<String?>> times = const []}) {
    final todo = Todo(
      id: _nextId++,
      text: text,
      date: date,
      done: done,
      createdAt: DateTime.fromMillisecondsSinceEpoch(_clock++),
      orderIndex: order ?? _maxOrder(date) + 1,
    );
    _todos.add(todo);
    for (final t in times) {
      addRecord(todo.id!, t[0]!, t.length > 1 ? t[1] : null);
    }
    return todo;
  }

  TimeRecord addRecord(int todoId, String start, String? end) {
    final record = TimeRecord(
        id: _nextRecordId++, todoId: todoId, startTime: start, endTime: end);
    _records.putIfAbsent(todoId, () => []).add(record);
    return record;
  }

  /// 완료로 바꾼다(앱의 체크 한 번).
  void markDone(int todoId) {
    final i = _todos.indexWhere((t) => t.id == todoId);
    _todos[i] = _todos[i].copyWith(done: true);
  }

  // ── SupabaseService와 같은 모양 ─────────────────────────────────────────────

  Future<List<Todo>> readTodosForDate(String date) async {
    requests.add('read $date');
    if (failReads) throw StateError('network down');
    return day(date).reversed.toList();
  }

  /// `SupabaseService.createTodosBatch` — 이름 · 날짜 · 인덱스만 받아 미완료로 만든다.
  Future<List<Todo>> createTodosBatch(List<String> texts, String date,
      {List<int>? orderIndexes}) async {
    if (texts.isEmpty) return [];
    requests.add('create $date ${texts.length}');
    if (failWrites) throw StateError('network down');
    var next = _maxOrder(date) + 1;
    final now = _clock++; // 한 요청의 행은 created_at이 같다(실제와 같다)
    final made = [
      for (int i = 0; i < texts.length; i++)
        Todo(
          id: _nextId++,
          text: texts[i],
          date: date,
          createdAt: DateTime.fromMillisecondsSinceEpoch(now),
          orderIndex: orderIndexes?[i] ?? next++,
        ),
    ];
    _todos.addAll(made);
    return made.reversed.toList();
  }

  /// `SupabaseService.createTodo` — 그 날짜 맨 끝에 하나.
  Future<Todo> createTodo(String text, String date) async {
    requests.add('create $date 1');
    if (failWrites) throw StateError('network down');
    final todo = Todo(
      id: _nextId++,
      text: text,
      date: date,
      createdAt: DateTime.fromMillisecondsSinceEpoch(_clock++),
      orderIndex: _maxOrder(date) + 1,
    );
    _todos.add(todo);
    return todo;
  }

  Future<Set<int>> todoIdsWithTimeRecords(List<int> todoIds) async {
    if (todoIds.isEmpty) return {};
    requests.add('timed? ${todoIds.length}');
    if (failReads) throw StateError('network down');
    return {
      for (final id in todoIds)
        if ((_records[id] ?? const []).isNotEmpty) id,
    };
  }

  Future<int> nextOrderIndex(String date) async {
    requests.add('next-order $date');
    return _maxOrder(date) + 1;
  }

  Future<List<Todo>> moveTodosToDate(List<int> todoIds, String date,
      {List<int>? orderIndexes}) async {
    if (todoIds.isEmpty) return [];
    requests.add('move $date ${todoIds.length}');
    if (failWrites) throw StateError('network down');
    final base = _maxOrder(date) + 1;
    final out = <Todo>[];
    for (int i = 0; i < todoIds.length; i++) {
      final at = _todos.indexWhere((t) => t.id == todoIds[i]);
      _todos[at] = _moved(_todos[at],
          date: date, order: orderIndexes?[i] ?? (base + i));
      out.add(_todos[at]);
    }
    return out;
  }

  /// `SupabaseService.deleteTodosBatch` — 요청 한 번, 시간 기록은 같이 지워진다(CASCADE).
  Future<void> deleteTodosBatch(List<int> todoIds) async {
    if (todoIds.isEmpty) return;
    requests.add('delete ${todoIds.length}');
    if (failWrites) throw StateError('network down');
    _todos.removeWhere((t) => todoIds.contains(t.id));
    for (final id in todoIds) {
      _records.remove(id);
    }
  }

  // ── 들여다보기 (요청으로 적히지 않는다) ─────────────────────────────────────

  /// 그 날짜의 할 일. 서버와 같은 순서: order_index → created_at → id.
  List<Todo> day(String date) => _todos.where((t) => t.date == date).toList()
    ..sort((a, b) {
      final byOrder = a.orderIndex.compareTo(b.orderIndex);
      if (byOrder != 0) return byOrder;
      final byCreated = a.createdAt.compareTo(b.createdAt);
      if (byCreated != 0) return byCreated;
      return a.id!.compareTo(b.id!);
    });

  List<String> names(String date) => [for (final t in day(date)) t.text];

  List<TimeRecord> recordsOf(int todoId) =>
      List.unmodifiable(_records[todoId] ?? const []);

  /// 화면이 들고 있는 `_byDate` 노릇 — 앱이 켤 때 전부 읽어 날짜별로 묶은 것.
  Map<String, List<Todo>> byDate() {
    final map = <String, List<Todo>>{};
    final dates = {for (final t in _todos) t.date}.toList()..sort();
    for (final d in dates) {
      map[d] = day(d);
    }
    return map;
  }

  /// 그 날짜의 모든 것(행의 모든 열 + 시간 기록)을 한 문자열로. 전후로 견줘 "한 글자도 안
  /// 바뀌었다"를 본다.
  String fingerprint(String date) => dayJson(date);

  /// `scripts/render_daily.sh --json`이 받는 꼴. 열 이름은 Supabase 테이블과 같다.
  String dayJson(String date) {
    final todos = day(date);
    return const JsonEncoder.withIndent(' ').convert({
      'date': date,
      'todos': [for (final t in todos) t.toMap()],
      'time_records': [
        for (final t in todos)
          for (final r in (_records[t.id] ?? const <TimeRecord>[])) r.toMap(),
      ],
    });
  }

  int get todoCount => _todos.length;
}
