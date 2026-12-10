// '지난주 같은 요일 불러오기'(#44) — 네트워크 없이 도는 테스트.
//
// 실제 Supabase는 건드리지 않는다. 읽기·쓰기는 아래 가짜 DB가 대신하고,
// **일부러 행을 뒤집어 돌려준다** — 호출부가 반환 순서에 기대면 여기서 깨진다(#35).

import 'package:flutter_test/flutter_test.dart';
import 'package:noting/models/todo.dart';
import 'package:noting/utils/weekly_template.dart';

Todo _todo(
  String text, {
  int? id,
  int order = 0,
  int createdMs = 0,
  bool done = false,
  String date = '2026-12-04',
  String? start,
  String? end,
}) =>
    Todo(
      id: id,
      text: text,
      date: date,
      done: done,
      createdAt: DateTime.fromMillisecondsSinceEpoch(createdMs),
      orderIndex: order,
      startTime: start,
      endTime: end,
    );

String _key(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

typedef _CreateCall = ({List<String> texts, String date, List<int>? orders});

class _FakeDb {
  final Map<String, List<Todo>> rows = {};
  final List<String> reads = [];
  final List<_CreateCall> creates = [];
  bool failReads = false;
  int _nextId = 1000;

  Future<List<Todo>> read(String date) async {
    reads.add(date);
    if (failReads) throw StateError('network down');
    return (rows[date] ?? []).reversed.toList();
  }

  // 실제 createTodosBatch처럼 이름·날짜·인덱스만 받아 미완료로 만든다.
  Future<List<Todo>> create(List<String> texts, String date,
      {List<int>? orderIndexes}) async {
    creates.add((texts: texts, date: date, orders: orderIndexes));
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
    rows.putIfAbsent(date, () => []).addAll(made);
    return made.reversed.toList();
  }
}

void main() {
  group('lastWeekSameWeekday', () {
    test('2년치 날짜 전부에서 정확히 7일 전이고 요일이 같다', () {
      for (int i = 0; i < 731; i++) {
        final day = DateTime(2026, 1, 1 + i);
        final prev = lastWeekSameWeekday(day);
        expect(prev.weekday, day.weekday, reason: '$day');
        // 시간대(서머타임)에 흔들리지 않게 달력 날짜만 UTC로 옮겨 비교한다.
        final gap = DateTime.utc(day.year, day.month, day.day)
            .difference(DateTime.utc(prev.year, prev.month, prev.day));
        expect(gap.inDays, 7, reason: '$day');
      }
    });

    test('월 경계를 넘는다', () {
      expect(lastWeekSameWeekday(DateTime(2026, 12, 3)), DateTime(2026, 11, 26));
    });

    test('연 경계를 넘는다', () {
      expect(lastWeekSameWeekday(DateTime(2027, 1, 2)), DateTime(2026, 12, 26));
    });

    test('윤년 2월 29일로 떨어진다', () {
      expect(lastWeekSameWeekday(DateTime(2028, 3, 7)), DateTime(2028, 2, 29));
    });

    test('시각이 붙어 있어도 날짜만 본다', () {
      expect(lastWeekSameWeekday(DateTime(2026, 12, 11, 23, 59)),
          DateTime(2026, 12, 4));
    });
  });

  group('planTemplateCopy', () {
    test('넘겨받은 순서가 아니라 order_index 순으로 복사한다', () {
      final plan = planTemplateCopy(
        source: [
          _todo('헬스', id: 3, order: 2),
          _todo('근무', id: 1, order: 0),
          _todo('공부', id: 2, order: 1),
        ],
        target: const [],
      );
      expect(plan.texts, ['근무', '공부', '헬스']);
    });

    test('order_index가 같으면 created_at, 그것도 같으면 id 순', () {
      final plan = planTemplateCopy(
        source: [
          _todo('다', id: 9, order: 0, createdMs: 200),
          _todo('나', id: 8, order: 0, createdMs: 100),
          _todo('가', id: 7, order: 0, createdMs: 100),
        ],
        target: const [],
      );
      expect(plan.texts, ['가', '나', '다']);
    });

    test('행마다 다른 order_index를 대상 날짜의 맨 뒤부터 매긴다', () {
      final plan = planTemplateCopy(
        source: [
          _todo('근무', order: 0),
          _todo('공부', order: 0),
          _todo('헬스', order: 0),
        ],
        target: [_todo('장보기', order: 3), _todo('빨래', order: 7)],
      );
      expect(plan.orderIndexes, [8, 9, 10]);
      expect(plan.orderIndexes.toSet().length, plan.texts.length);
    });

    test('대상 날짜가 비어 있으면 0부터 매긴다', () {
      final plan = planTemplateCopy(
        source: [_todo('근무', order: 4), _todo('헬스', order: 9)],
        target: const [],
      );
      expect(plan.orderIndexes, [0, 1]);
    });

    test('대상에 같은 이름이 있으면 건너뛴다 (앞뒤 공백 차이는 같은 이름)', () {
      final plan = planTemplateCopy(
        source: [
          _todo('근무', order: 0),
          _todo(' 헬스 ', order: 1),
          _todo('공부', order: 2),
        ],
        target: [_todo('헬스', order: 0), _todo('근무 ', order: 1)],
      );
      expect(plan.texts, ['공부']);
      expect(plan.orderIndexes, [2]);
      expect(plan.skipped, 2);
      expect(plan.sourceCount, 3);
    });

    test('원본 안에서 겹치는 이름은 한 번만 복사한다', () {
      final plan = planTemplateCopy(
        source: [
          _todo('헬스', order: 0),
          _todo('근무', order: 1),
          _todo('헬스', order: 2),
        ],
        target: const [],
      );
      expect(plan.texts, ['헬스', '근무']);
      expect(plan.skipped, 0);
      expect(plan.sourceCount, 2);
    });

    test('지난주에 끝낸 할 일도 복사 대상이다', () {
      final plan = planTemplateCopy(
        source: [
          _todo('근무', order: 0, done: true),
          _todo('헬스', order: 1),
        ],
        target: const [],
      );
      expect(plan.texts, ['근무', '헬스']);
    });

    test('이름이 빈 할 일은 무시한다', () {
      final plan = planTemplateCopy(
        source: [_todo('   ', order: 0), _todo('근무', order: 1)],
        target: const [],
      );
      expect(plan.texts, ['근무']);
      expect(plan.orderIndexes, [0]);
      expect(plan.sourceCount, 1);
    });

    test('원본이 비면 복사할 것도 건너뛴 것도 없다', () {
      final plan = planTemplateCopy(source: const [], target: [_todo('근무')]);
      expect(plan.texts, isEmpty);
      expect(plan.skipped, 0);
      expect(plan.sourceCount, 0);
    });

    test('전부 이미 있으면 복사 0개, 건너뜀은 원본 개수', () {
      final plan = planTemplateCopy(
        source: [_todo('근무', order: 0), _todo('헬스', order: 1)],
        target: [_todo('헬스'), _todo('근무')],
      );
      expect(plan.texts, isEmpty);
      expect(plan.skipped, 2);
      expect(plan.sourceCount, 2);
    });
  });

  group('copyTodosFromDate', () {
    // 보고 있는 날짜 = 2026-12-11(금). 지난주 같은 요일 = 2026-12-04.
    final viewing = DateTime(2026, 12, 11);
    final targetKey = _key(viewing);
    final sourceKey = _key(lastWeekSameWeekday(viewing));

    _FakeDb seeded() => _FakeDb()
      ..rows['2026-12-03'] = [_todo('목요일 일', id: 1, date: '2026-12-03')]
      ..rows['2026-12-04'] = [
        _todo('근무', id: 2, order: 0, done: true, start: '09:00', end: '18:00'),
        _todo('헬스', id: 3, order: 1, done: true),
        _todo('공부', id: 4, order: 2),
      ]
      ..rows['2026-12-05'] = [_todo('토요일 일', id: 5, date: '2026-12-05')];

    Future<TemplateCopyResult> run(_FakeDb db,
            {List<Todo> localTarget = const []}) =>
        copyTodosFromDate(
          sourceKey: sourceKey,
          targetKey: targetKey,
          readTodosForDate: db.read,
          createTodosBatch: db.create,
          localTarget: localTarget,
        );

    test('7일 전 날짜에서만 읽어 보고 있는 날짜에만 쓴다', () async {
      final db = seeded();
      final result = await run(db);

      expect(sourceKey, '2026-12-04');
      expect(db.reads.toSet(), {'2026-12-04', '2026-12-11'});
      expect(db.creates.single.date, '2026-12-11');
      expect(result.created.map((t) => t.text), ['근무', '헬스', '공부']);
      expect(result.created.every((t) => t.date == '2026-12-11'), isTrue);
      // 앞뒤 날짜의 할 일은 섞이지 않는다.
      expect(db.rows['2026-12-11']!.map((t) => t.text),
          isNot(contains('목요일 일')));
      expect(db.rows['2026-12-11']!.map((t) => t.text),
          isNot(contains('토요일 일')));
    });

    test('원본 날짜의 할 일은 그대로 남는다', () async {
      final db = seeded();
      await run(db);

      final source = db.rows['2026-12-04']!;
      expect(source.map((t) => t.id), [2, 3, 4]);
      expect(source.map((t) => t.done), [true, true, false]);
      expect(source.first.startTime, '09:00');
    });

    test('완료 상태와 시간은 넘어가지 않는다 — 쓰기 함수엔 이름·인덱스만 간다', () async {
      final db = seeded();
      final result = await run(db);

      expect(db.creates.single.texts, ['근무', '헬스', '공부']);
      expect(db.creates.single.orders, [0, 1, 2]);
      expect(result.created.every((t) => !t.done), isTrue);
      expect(result.created.every((t) => t.startTime == null), isTrue);
      expect(result.created.every((t) => t.endTime == null), isTrue);
    });

    test('쓰기 함수가 행을 뒤섞어 돌려줘도 order_index 순으로 돌려준다', () async {
      final db = seeded();
      final result = await run(db);

      expect(result.created.map((t) => t.orderIndex), [0, 1, 2]);
      expect(result.created.map((t) => t.text), ['근무', '헬스', '공부']);
    });

    test('두 번 실행해도 같은 이름이 늘지 않는다', () async {
      final db = seeded();
      await run(db);
      final again = await run(db);

      expect(again.created, isEmpty);
      expect(again.skipped, 3);
      expect(again.sourceEmpty, isFalse);
      expect(db.creates.length, 1);
      expect(db.rows['2026-12-11']!.length, 3);
    });

    test('지난주 그 요일이 비어 있으면 아무것도 쓰지 않는다', () async {
      final db = _FakeDb()..rows['2026-12-11'] = [_todo('장보기', id: 1)];
      final result = await run(db);

      expect(result.created, isEmpty);
      expect(result.sourceEmpty, isTrue);
      expect(db.creates, isEmpty);
    });

    test('화면이 모르는, 서버에만 있는 같은 이름도 건너뛴다', () async {
      final db = seeded()
        ..rows['2026-12-11'] = [
          _todo('헬스', id: 50, order: 4, date: '2026-12-11'),
        ];
      final result = await run(db);

      expect(result.created.map((t) => t.text), ['근무', '공부']);
      expect(result.created.map((t) => t.orderIndex), [5, 6]);
      expect(result.skipped, 1);
    });

    test('화면에만 있는 같은 이름도 건너뛰고, 그 항목 뒤에 붙인다', () async {
      final db = seeded();
      final result = await run(db, localTarget: [
        _todo('근무', id: 60, order: 5, date: '2026-12-11'),
      ]);

      expect(result.created.map((t) => t.text), ['헬스', '공부']);
      expect(result.created.map((t) => t.orderIndex), [6, 7]);
      expect(result.skipped, 1);
    });

    test('읽기가 실패하면 쓰지 않고 예외를 올린다', () async {
      final db = seeded()..failReads = true;

      await expectLater(run(db), throwsStateError);
      expect(db.creates, isEmpty);
    });
  });
}
