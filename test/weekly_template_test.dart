// 다른 날의 이름 불러오기 — '지난주 같은 요일'(#44)과 '어제'(#90). 네트워크 없이 도는 테스트.
//
// 실제 Supabase는 건드리지 않는다. 읽기·쓰기는 아래 가짜 DB가 대신하고,
// **일부러 행을 뒤집어 돌려준다** — 호출부가 반환 순서에 기대면 여기서 깨진다(#35).
//
// 어제 불러오기를 끝까지 돌리는 것(되돌리기 · 계측)은 template_flow_test, 밀린 할 일 가져오기와
// 누르는 순서는 overdue_pull_test가 본다. 여기는 날짜 · 출처 고르기 · 버튼에 적는 말이다.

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

  group('dayBefore — 하루 전', () {
    test('2년치 날짜 전부에서 정확히 하루 전이다', () {
      for (int i = 0; i < 731; i++) {
        final day = DateTime(2026, 1, 1 + i);
        final prev = dayBefore(day);
        final gap = DateTime.utc(day.year, day.month, day.day)
            .difference(DateTime.utc(prev.year, prev.month, prev.day));
        expect(gap.inDays, 1, reason: '$day');
      }
    });

    test('월 · 연 경계와 윤년을 넘는다', () {
      expect(dayBefore(DateTime(2026, 12, 1)), DateTime(2026, 11, 30));
      expect(dayBefore(DateTime(2027, 1, 1)), DateTime(2026, 12, 31));
      expect(dayBefore(DateTime(2028, 3, 1)), DateTime(2028, 2, 29));
      expect(dayBefore(DateTime(2027, 3, 1)), DateTime(2027, 2, 28));
    });

    test('시각이 붙어 있어도 날짜만 본다', () {
      expect(dayBefore(DateTime(2026, 12, 23, 0, 5)), DateTime(2026, 12, 22));
    });
  });

  group('출처', () {
    test('출처마다 읽는 날짜 — 어제는 하루 전, 지난주는 7일 전', () {
      final wed = DateTime(2026, 12, 23);
      expect(templateSourceDate(wed, TemplateSource.yesterday),
          DateTime(2026, 12, 22));
      expect(templateSourceDate(wed, TemplateSource.lastWeek),
          DateTime(2026, 12, 16));
    });

    test('요일별 기본 출처는 1단계 결과 그대로다 — 일곱 요일 모두 어제', () {
      // 이슈 #90에 먼저 적어 둔 규칙(이름 불러오기 조작 수 중앙값 → 평균)으로 고른 것이다.
      // 창업자 기록 2026-07-07 ~ 12-11, 어제 / 7일 전의 중앙값(평균):
      //   월 9.5(9.7) / 10.0(9.9)  화 8.0(7.2) / 9.0(8.2)  수 7.0(7.1) / 9.0(8.7)
      //   목 6.0(6.2) / 7.0(6.7)   금 5.0(5.0) / 5.0(5.5)  토 5.5(6.1) / 7.0(6.3)
      //   일 6.0(6.5) / 7.0(7.3)
      // 표를 바꾸면 이 테스트도 같이 바꾼다 — 숫자를 다시 보라는 뜻으로 둔 것이다.
      expect(kDefaultTemplateSourceByWeekday, {
        DateTime.monday: TemplateSource.yesterday,
        DateTime.tuesday: TemplateSource.yesterday,
        DateTime.wednesday: TemplateSource.yesterday,
        DateTime.thursday: TemplateSource.yesterday,
        DateTime.friday: TemplateSource.yesterday,
        DateTime.saturday: TemplateSource.yesterday,
        DateTime.sunday: TemplateSource.yesterday,
      });
    });

    test('어느 날짜를 넣어도 기본 출처가 나온다(요일 일곱이 다 표에 있다)', () {
      for (int i = 0; i < 14; i++) {
        final day = DateTime(2026, 12, 14 + i);
        expect(defaultTemplateSource(day),
            kDefaultTemplateSourceByWeekday[day.weekday]);
      }
    });
  });

  group('pickEmptyDaySource — 빈 날 버튼은 하나만', () {
    final wed = DateTime(2026, 12, 23);
    final tue = DateTime(2026, 12, 22);
    final lastWed = DateTime(2026, 12, 16);
    TemplateSource? pick(Set<DateTime> daysWithTodos) =>
        pickEmptyDaySource(wed, daysWithTodos.contains);

    test('기본 출처의 날에 할 일이 있으면 그 출처다', () {
      expect(pick({tue}), TemplateSource.yesterday);
      expect(pick({tue, lastWed}), TemplateSource.yesterday);
    });

    test('기본 출처의 날이 비었으면 다른 출처로 넘어간다', () {
      expect(pick({lastWed}), TemplateSource.lastWeek);
    });

    test('둘 다 비었으면 버튼이 없다', () {
      expect(pick({}), isNull);
      // 엉뚱한 날에 할 일이 있는 것은 소용없다.
      expect(pick({DateTime(2026, 12, 21), DateTime(2026, 12, 15)}), isNull);
    });

    test('고른 출처의 날에는 언제나 할 일이 있다 — 눌러서 "없어요"가 뜨는 버튼은 안 나온다', () {
      for (int i = 0; i < 60; i++) {
        final day = DateTime(2026, 11, 1 + i);
        // 사흘에 한 번꼴로 할 일이 있는 달력.
        bool has(DateTime d) => d.day % 3 == 0;
        final source = pickEmptyDaySource(day, has);
        if (source == null) {
          expect(has(dayBefore(day)), isFalse, reason: '$day');
          expect(has(lastWeekSameWeekday(day)), isFalse, reason: '$day');
        } else {
          expect(has(templateSourceDate(day, source)), isTrue, reason: '$day');
        }
      }
    });
  });

  group('templateSourceLabel — 버튼에 출처 날짜를 적는다', () {
    final today = DateTime(2026, 12, 23); // 수요일
    String label(DateTime date, TemplateSource source) =>
        templateSourceLabel(date: date, source: source, today: today);

    test('오늘을 보고 있으면 어제 · 그 날짜 · 요일', () {
      expect(label(today, TemplateSource.yesterday), '어제(12/22 화)');
    });

    test('지난주는 요일 이름과 그 날짜', () {
      expect(label(today, TemplateSource.lastWeek), '지난주 수요일(12/16)');
    });

    test("오늘이 아닌 날을 보고 있으면 '어제'가 아니라 '전날'이다", () {
      // 내일 목록을 미리 짜는 중이면 그 하루 전은 오늘이다 — '어제'라고 적으면 틀린다.
      expect(label(DateTime(2026, 12, 24), TemplateSource.yesterday),
          '전날(12/23 수)');
      expect(label(DateTime(2026, 12, 20), TemplateSource.yesterday),
          '전날(12/19 토)');
    });

    test('시각이 붙은 오늘도 오늘이다', () {
      expect(
          templateSourceLabel(
              date: DateTime(2026, 12, 23),
              source: TemplateSource.yesterday,
              today: DateTime(2026, 12, 23, 23, 59)),
          '어제(12/22 화)');
    });

    test('월 · 연 경계', () {
      final newYear = DateTime(2027, 1, 1);
      expect(
          templateSourceLabel(
              date: newYear, source: TemplateSource.yesterday, today: newYear),
          '어제(12/31 목)');
      expect(
          templateSourceLabel(
              date: newYear, source: TemplateSource.lastWeek, today: newYear),
          '지난주 금요일(12/25)');
    });

    test('적힌 날짜는 실제로 읽는 날짜와 같다 — 한 달 내내', () {
      for (int i = 0; i < 31; i++) {
        final day = DateTime(2026, 12, 1 + i);
        for (final source in TemplateSource.values) {
          final from = templateSourceDate(day, source);
          expect(templateSourceLabel(date: day, source: source, today: day),
              contains('${from.month}/${from.day}'),
              reason: '$day $source');
        }
      }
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

    test('어제를 출처로 주면 하루 전에서만 읽는다 — 같은 함수, 날짜만 다르다 (#90)', () async {
      final db = seeded()
        ..rows['2026-12-10'] = [
          _todo('근무', id: 20, order: 0, done: true, date: '2026-12-10'),
          _todo('독서', id: 21, order: 1, date: '2026-12-10'),
        ];
      final yesterdayKey =
          _key(templateSourceDate(viewing, TemplateSource.yesterday));
      final result = await copyTodosFromDate(
        sourceKey: yesterdayKey,
        targetKey: targetKey,
        readTodosForDate: db.read,
        createTodosBatch: db.create,
      );

      expect(yesterdayKey, '2026-12-10');
      expect(db.reads.toSet(), {'2026-12-10', '2026-12-11'});
      expect(result.created.map((t) => t.text), ['근무', '독서']);
      expect(result.created.every((t) => !t.done), isTrue);
      // 지난주 같은 요일의 할 일은 섞이지 않는다.
      expect(result.created.map((t) => t.text), isNot(contains('헬스')));
      // 원본 날짜는 그대로다.
      expect(db.rows['2026-12-10']!.map((t) => t.id), [20, 21]);
      expect(db.rows['2026-12-10']!.map((t) => t.done), [true, false]);
    });
  });
}
