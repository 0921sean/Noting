// 한 줄 입력(#65)의 겹침 정리 · 저장 계획 · 저장 — 네트워크 없이 도는 테스트.
//
// 실제 Supabase는 건드리지 않는다. 읽기·쓰기는 아래 가짜 DB가 대신하고, weekly_template
// 테스트처럼 **일부러 행을 뒤집어 돌려준다** — 반환 순서에 기대면 여기서 깨진다(#35).

import 'package:flutter_test/flutter_test.dart';
import 'package:noting/models/time_record.dart';
import 'package:noting/models/todo.dart';
import 'package:noting/utils/one_line_parser.dart';
import 'package:noting/utils/one_line_plan.dart';
import 'package:noting/utils/one_line_save.dart';

const _day = '2026-12-14';

MinuteRange _r(String text) {
  int at(String hhmm) {
    final p = hhmm.split(':');
    return int.parse(p[0]) * 60 + int.parse(p[1]);
  }

  final parts = text.split('~');
  return MinuteRange(at(parts[0]), at(parts[1]));
}

OneLineDraft _draft(String name, List<String> ranges) => OneLineDraft(
      name: name,
      ranges: [for (final r in ranges) OneLineDraftRange.picked(_r(r))],
    );

List<List<String>> _blocksOf(List<OneLineItemLayout> layouts) => [
      for (final l in layouts) [for (final b in l.blocks) '$b']
    ];

OneLineSavePlan _planOf(String sentence, {List<ExistingBlock> existing = const []}) {
  final drafts = draftsFromParsed(parseOneLine(sentence));
  return buildSavePlan(drafts, layoutDrafts(drafts, existing: existing))!;
}

Todo _todo(String text, {required int id, int order = 0, bool done = false}) =>
    Todo(
      id: id,
      text: text,
      date: _day,
      done: done,
      createdAt: DateTime.fromMillisecondsSinceEpoch(1000 + id),
      orderIndex: order,
    );

class _FakeDb {
  final List<Todo> todos = [];
  final List<NewTimeRecord> records = [];
  final List<String> reads = [];
  int createCalls = 0;
  int recordCalls = 0;
  bool failReads = false;
  bool failRecords = false;
  int _nextId = 1000;

  Future<List<Todo>> read(String date) async {
    reads.add(date);
    if (failReads) throw StateError('network down');
    return todos.where((t) => t.date == date).toList().reversed.toList();
  }

  Future<List<Todo>> create(List<String> texts, String date,
      {List<int>? orderIndexes}) async {
    createCalls++;
    final made = [
      for (int i = 0; i < texts.length; i++)
        Todo(
          id: _nextId++,
          text: texts[i],
          date: date,
          createdAt: DateTime.fromMillisecondsSinceEpoch(9000),
          orderIndex: orderIndexes![i],
        ),
    ];
    todos.addAll(made);
    return made.reversed.toList();
  }

  Future<List<TimeRecord>> insertRecords(List<NewTimeRecord> rows) async {
    recordCalls++;
    if (failRecords) throw StateError('network down');
    records.addAll(rows);
    return [
      for (final r in rows.reversed)
        TimeRecord(todoId: r.todoId, startTime: r.start, endTime: r.end),
    ];
  }

  Future<OneLineSaveResult> save(OneLineSavePlan plan) => saveOneLinePlan(
        plan: plan,
        dateKey: _day,
        readTodosForDate: read,
        createTodosBatch: create,
        createTimeRecords: insertRecords,
      );

  /// "이름 시작~끝" 줄로 본 저장된 시간 기록.
  List<String> get savedLines => [
        for (final r in records)
          '${todos.firstWhere((t) => t.id == r.todoId).text} ${r.start}~${r.end}'
      ];
}

void main() {
  group('겹치면 짧은 쪽이 긴 쪽을 자른다', () {
    test('근무 8~19:30 + 헬스 12~13 → 근무가 두 블록', () {
      final layouts = layoutDrafts([
        _draft('근무', ['08:00~19:30']),
        _draft('헬스', ['12:00~13:00']),
      ]);
      expect(_blocksOf(layouts), [
        ['08:00~12:00', '13:00~19:30'],
        ['12:00~13:00'],
      ]);
      // 무엇에 잘렸는지도 남는다 — 미리보기가 이유를 보여 주려면 필요하다.
      final cut = layouts[0].cuts.single;
      expect('${cut.byName} ${cut.range}', '헬스 12:00~13:00');
      expect(cut.byExisting, isFalse);
      expect(layouts[1].cuts, isEmpty);
    });

    test('적은 순서와 상관없다 — 짧은 쪽을 먼저 적어도 긴 쪽이 잘린다', () {
      expect(
        _blocksOf(layoutDrafts([
          _draft('헬스', ['12:00~13:00']),
          _draft('근무', ['08:00~19:30']),
        ])),
        [
          ['12:00~13:00'],
          ['08:00~12:00', '13:00~19:30'],
        ],
      );
    });

    test('걸쳐서 겹치면 긴 쪽의 겹친 끝만 잘린다', () {
      expect(
        _blocksOf(layoutDrafts([
          _draft('회의', ['09:00~12:00']),
          _draft('점심', ['11:00~13:00']),
        ])),
        [
          ['09:00~11:00'],
          ['11:00~13:00'],
        ],
      );
    });

    test('세 겹 — 가장 짧은 것부터 자리를 잡는다', () {
      expect(
        _blocksOf(layoutDrafts([
          _draft('근무', ['08:00~18:00']),
          _draft('회의', ['10:00~12:00']),
          _draft('통화', ['10:30~10:45']),
        ])),
        [
          ['08:00~10:00', '12:00~18:00'],
          ['10:00~10:30', '10:45~12:00'],
          ['10:30~10:45'],
        ],
      );
    });

    test('길이가 같으면 나중에 적은 쪽이 남는다', () {
      final layouts = layoutDrafts([
        _draft('독서', ['21:00~22:00']),
        _draft('편집', ['21:00~22:00']),
      ]);
      expect(_blocksOf(layouts), [
        <String>[],
        ['21:00~22:00'],
      ]);
    });

    test('같은 항목 안에서는 자르지 않고 잇는다', () {
      expect(
        _blocksOf(layoutDrafts([
          _draft('근무', ['08:00~12:00', '12:00~13:00', '12:30~17:00']),
        ])),
        [
          ['08:00~17:00'],
        ],
      );
    });

    test('확정되지 않은 구간은 아무것도 자르지 않는다', () {
      final drafts = draftsFromParsed(parseOneLine('8~17 근무, 1~2 산책'));
      expect(drafts[1].ranges.single.issue, OneLineRangeIssue.ambiguous);
      expect(_blocksOf(layoutDrafts(drafts)), [
        ['08:00~17:00'],
        <String>[],
      ]);

      // 오후로 고르면 그때 근무가 잘린다.
      drafts[1].ranges.single.chosen = _r('13:00~14:00');
      expect(_blocksOf(layoutDrafts(drafts)), [
        ['08:00~13:00', '14:00~17:00'],
        ['13:00~14:00'],
      ]);
    });
  });

  group('이미 저장된 기록과 겹칠 때', () {
    test('기존 기록이 더 짧으면 새 항목이 잘린다 (기존 기록은 그대로)', () {
      final layouts = layoutDrafts(
        [
          _draft('근무', ['08:00~17:00'])
        ],
        existing: [ExistingBlock('헬스', _r('12:00~13:00'))],
      );
      expect(_blocksOf(layouts), [
        ['08:00~12:00', '13:00~17:00'],
      ]);
      expect(layouts.single.cuts.single.byExisting, isTrue);
      expect(layouts.single.overlapsExisting, isEmpty);
    });

    test('기존 기록이 더 길면 건드리지 않고 겹친다고만 알린다', () {
      final existing = ExistingBlock('근무', _r('08:00~17:00'));
      final layouts = layoutDrafts(
        [
          _draft('헬스', ['12:00~13:00'])
        ],
        existing: [existing],
      );
      expect(_blocksOf(layouts), [
        ['12:00~13:00'],
      ]);
      expect(layouts.single.cuts, isEmpty);
      expect(layouts.single.overlapsExisting, [existing]);
    });

    test('같은 문장을 한 번 더 넣으면 새로 저장할 블록이 없다', () {
      const sentence = '8시~7시반 근무, 12~1시 헬스';
      final first = _planOf(sentence);
      final saved = [
        for (final t in first.todos)
          for (final b in t.blocks) ExistingBlock(t.name, b),
      ];
      final again = _planOf(sentence, existing: saved);
      expect(again.blockCount, 0);
      expect(again.addsNothingTo({'근무', '헬스'}), isTrue);
      // 이름이 새것이면 할 일은 추가된다.
      expect(again.addsNothingTo({'근무'}), isFalse);
    });
  });

  group('저장 계획', () {
    test('이름은 다듬고, 시각 없는 항목은 블록 없는 할 일로 들어간다', () {
      final drafts = [
        _draft('  근무 ', ['08:00~17:00']),
        _draft('장보기', []),
      ];
      final plan = buildSavePlan(drafts, layoutDrafts(drafts))!;
      expect(plan.todos.map((t) => t.name), ['근무', '장보기']);
      expect(plan.todos[1].blocks, isEmpty);
      expect(plan.blockCount, 1);
    });

    test('항목이 없거나 이름이 비면 계획이 없다', () {
      expect(buildSavePlan(const [], const []), isNull);
      final unnamed = [
        _draft('   ', ['08:00~17:00'])
      ];
      expect(buildSavePlan(unnamed, layoutDrafts(unnamed)), isNull);
    });

    test('이름을 고쳐 같아진 항목은 앞쪽 하나로 합친다', () {
      final drafts = [
        _draft('근무', ['08:00~12:00']),
        _draft('헬스', ['12:00~13:00']),
        _draft('근무', ['13:00~17:00']),
        _draft('', ['20:00~21:00']),
        _draft('', ['21:00~22:00']),
      ];
      mergeDraftsByName(drafts);
      expect(drafts.map((d) => d.name), ['근무', '헬스', '', '']);
      expect(drafts.first.ranges.map((r) => '${r.chosen}'),
          ['08:00~12:00', '13:00~17:00']);
    });
  });

  group('저장', () {
    test('이슈 문장을 저장하면 12-14에 실제로 남은 기록과 같은 줄이 들어간다', () {
      final db = _FakeDb();
      return db.save(_planOf('8시~7시반 근무, 12~1시 헬스')).then((result) {
        expect(db.savedLines, [
          '근무 08:00~12:00',
          '근무 13:00~19:30',
          '헬스 12:00~13:00',
        ]);
        expect(result.createdCount, 2);
        expect(result.recordCount, 3);
        expect(result.todos.map((t) => t.text), ['근무', '헬스']);
      });
    });

    test('새 할 일은 기존 목록 뒤에, 문장에 적은 순서대로 붙는다', () async {
      final db = _FakeDb()
        ..todos.addAll([
          _todo('아티클 읽기', id: 1, order: 0),
          _todo('유익한 영상', id: 2, order: 4),
        ]);
      final result = await db.save(_planOf('8~17 근무, 12~13 헬스'));

      final created = db.todos.where((t) => t.id! >= 1000).toList();
      expect(created.map((t) => '${t.text}@${t.orderIndex}'),
          ['근무@5', '헬스@6']);
      // 가짜 DB가 뒤집어 돌려줘도 결과는 화면 순서다.
      expect(result.todos.map((t) => t.text), ['근무', '헬스']);
    });

    test('그 날짜에 같은 이름의 할 일이 있으면 새로 만들지 않고 시간만 붙인다', () async {
      final db = _FakeDb()
        ..todos.addAll([
          _todo('헬스', id: 7, order: 3),
          _todo('헬스', id: 5, order: 1, done: true), // 화면에서 더 위
          _todo('근무', id: 6, order: 2),
        ]);
      final result = await db.save(_planOf('8~17 근무, 12~13 헬스'));

      expect(db.createCalls, 0);
      expect(db.todos, hasLength(3));
      expect(
        db.records.map((r) => '${r.todoId} ${r.start}~${r.end}'),
        ['6 08:00~12:00', '6 13:00~17:00', '5 12:00~13:00'],
      );
      expect(result.createdCount, 0);
      expect(result.recordCount, 3);
    });

    test('기존 할 일은 화면 목록이 아니라 서버에서 새로 읽는다', () async {
      final db = _FakeDb();
      await db.save(_planOf('8~17 근무'));
      expect(db.reads, [_day]);
    });

    test('시각 없는 할 일만 있으면 시간 기록 요청을 보내지 않는다', () async {
      final db = _FakeDb();
      final result = await db.save(_planOf('장보기, 빨래'));
      expect(db.recordCalls, 0);
      expect(db.todos.map((t) => t.text), ['장보기', '빨래']);
      expect(result.createdCount, 2);
      expect(result.recordCount, 0);
    });

    test('시간 기록은 요청 한 번에 전부 넣는다', () async {
      final db = _FakeDb();
      await db.save(_planOf('8~17 근무, 12~13 헬스, 21~22시 편집'));
      expect(db.recordCalls, 1);
      expect(db.records, hasLength(4));
    });

    test('읽기가 실패하면 아무것도 쓰지 않는다', () async {
      final db = _FakeDb()..failReads = true;
      await expectLater(db.save(_planOf('8~17 근무')), throwsStateError);
      expect(db.createCalls, 0);
      expect(db.recordCalls, 0);
    });

    test('할 일만 만들어지고 시간 기록이 실패하면 그 사실을 알리고, 다시 저장해도 할 일이 두 벌 생기지 않는다',
        () async {
      final db = _FakeDb()..failRecords = true;
      final plan = _planOf('8~17 근무, 12~13 헬스');

      Object? error;
      try {
        await db.save(plan);
      } catch (e) {
        error = e;
      }
      expect(error, isA<OneLinePartialSave>());
      expect((error! as OneLinePartialSave).createdTodos.map((t) => t.text),
          ['근무', '헬스']);
      expect(db.records, isEmpty);

      db.failRecords = false;
      final retry = await db.save(plan);
      expect(db.todos.map((t) => t.text), ['근무', '헬스']);
      expect(db.createCalls, 1);
      expect(retry.createdCount, 0);
      expect(db.savedLines,
          ['근무 08:00~12:00', '근무 13:00~17:00', '헬스 12:00~13:00']);
    });

    test('만든 할 일 없이 시간 기록만 실패하면 원래 오류가 그대로 나온다', () async {
      final db = _FakeDb()
        ..todos.add(_todo('근무', id: 1))
        ..failRecords = true;
      await expectLater(db.save(_planOf('8~17 근무')), throwsStateError);
      expect(db.records, isEmpty);
    });
  });
}
