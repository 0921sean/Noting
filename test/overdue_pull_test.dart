// '밀린 할 일 가져오기'와 '어제 불러오기'(#90)를 어느 쪽부터 누르느냐.
//
// 두 기능은 같은 날짜들을 다른 규칙으로 건드린다 — 밀린 할 일은 **옮기고**(시간 기록이 달린
// 것만 복사), 어제 불러오기는 **복사한다**(원본은 읽기만). 여기서는 둘을 진짜 로직으로 가짜 DB에
// 차례로 돌려, 순서에 따라 무엇이 같고 무엇이 다른지 적어 둔다.
//
// 앞 그룹은 화면에서 빼낸 '밀린 할 일' 로직(utils/overdue_pull.dart)이 빼기 전과 같은지 본다.
// 맨 끝 그룹은 **못 푸는 것**이다 — 고치려면 밀린 할 일 가져오기의 뜻을 바꿔야 해서 그대로 두고,
// 지금 동작을 테스트로 적어 둔다(바뀌면 여기서 알게 된다).

import 'package:flutter_test/flutter_test.dart';
import 'package:noting/utils/overdue_pull.dart';
import 'package:noting/utils/weekly_template.dart';

import 'support/fake_todo_db.dart';

// 월 · 화 · 수 · 목. 보고 있는 날은 수요일(오늘)이다.
const _mon = '2026-12-21';
const _tue = '2026-12-22';
const _wed = '2026-12-23';
const _thu = '2026-12-24';

/// 화면이 하는 그대로: 들고 있는 목록에서 고르고, 있으면 가져온다.
Future<OverduePullResult?> _pullOverdue(FakeTodoDb db, String targetKey) async {
  final overdue = collectOverdue(db.byDate(), targetKey);
  if (overdue.isEmpty) return null;
  return pullOverdueTodos(
    overdue: overdue,
    targetKey: targetKey,
    todoIdsWithTimeRecords: db.todoIdsWithTimeRecords,
    nextOrderIndex: db.nextOrderIndex,
    moveTodosToDate: db.moveTodosToDate,
    createTodosBatch: db.createTodosBatch,
  );
}

Future<TemplateCopyResult> _loadYesterday(FakeTodoDb db, String targetKey) {
  final d = DateTime.parse(targetKey);
  final y = dayBefore(d);
  final sourceKey =
      '${y.year}-${y.month.toString().padLeft(2, '0')}-${y.day.toString().padLeft(2, '0')}';
  return copyTodosFromDate(
    sourceKey: sourceKey,
    targetKey: targetKey,
    readTodosForDate: db.readTodosForDate,
    createTodosBatch: db.createTodosBatch,
    localTarget: db.day(targetKey),
  );
}

/// 월: 밀린 일 하나. 화: 끝낸 것 · 못 끝낸 것 · 시간 기록이 달린 것이 섞인 하루. 수: 빈 날.
FakeTodoDb _world() => FakeTodoDb()
  ..seed('세금 신고', _mon)
  ..seed('근무', _tue, done: true, times: [
    ['09:00', '18:00']
  ])
  ..seed('헬스', _tue)
  ..seed('독서', _tue, times: [
    ['22:00', '22:30']
  ])
  ..seed('영어', _tue, done: true);

void main() {
  group('밀린 할 일 고르기 (화면에서 빼낸 것 — 동작은 전과 같다)', () {
    test('오래된 날부터, 미완료만, 같은 내용은 가장 오래된 하나만', () {
      final db = FakeTodoDb()
        ..seed('빨래', _mon)
        ..seed('장보기', _mon, done: true)
        ..seed('빨래', _tue)
        ..seed('청소', _tue);
      final overdue = collectOverdue(db.byDate(), _wed);

      expect(overdue.map((t) => '${t.date} ${t.text}'),
          ['$_mon 빨래', '$_tue 청소']);
    });

    test('대상 날짜에 이미 있는 내용은 건너뛴다', () {
      final db = FakeTodoDb()
        ..seed('빨래', _tue)
        ..seed('청소', _tue)
        ..seed('빨래', _wed);
      expect(collectOverdue(db.byDate(), _wed).map((t) => t.text), ['청소']);
    });

    test('대상 날짜와 그 뒤의 날짜는 보지 않는다', () {
      final db = FakeTodoDb()
        ..seed('오늘 것', _wed)
        ..seed('내일 것', _thu);
      expect(collectOverdue(db.byDate(), _wed), isEmpty);
      expect(pastDateKeys(db.byDate(), _wed), isEmpty);
    });

    test('날짜 키는 오래된 날부터 세운다', () {
      final db = FakeTodoDb()
        ..seed('ㄷ', _tue)
        ..seed('ㄱ', '2026-11-30')
        ..seed('ㄴ', _mon)
        ..seed('ㄹ', _wed);
      expect(pastDateKeys(db.byDate(), _wed), ['2026-11-30', _mon, _tue]);
    });

    test('내용 비교는 글자 그대로다 — 앞뒤 공백이 다르면 다른 할 일', () {
      // 불러오기는 공백을 떼고 견주지만(planTemplateCopy) 이쪽은 안 뗀다. 전부터 그랬다.
      final db = FakeTodoDb()
        ..seed('헬스 ', _tue)
        ..seed('헬스', _wed);
      expect(collectOverdue(db.byDate(), _wed).map((t) => t.text), ['헬스 ']);
    });
  });

  group('밀린 할 일 가져오기 (화면에서 빼낸 것 — 동작은 전과 같다)', () {
    test('시간 기록이 없는 것은 옮기고, 있는 것은 복사해 원본을 그 날에 남긴다', () async {
      final db = _world();
      final result = (await _pullOverdue(db, _wed))!;

      expect(result.moved.map((t) => t.text), ['세금 신고', '헬스']);
      expect(result.created.map((t) => t.text), ['독서']);
      // 옮긴 것은 원래 날짜에서 빠지고, 복사한 것의 원본은 시간 기록과 함께 남는다.
      expect(db.names(_mon), isEmpty);
      expect(db.names(_tue), ['근무', '독서', '영어']);
      expect(db.recordsOf(db.day(_tue)[1].id!).single.startTime, '22:00');
      // 복사본에는 시간 기록이 없다.
      expect(db.recordsOf(result.created.single.id!), isEmpty);
    });

    test('옮긴 것과 복사한 것이 섞여도 보던 순서 그대로 이어 붙인다', () async {
      final db = _world()..seed('아침 운동', _wed);
      final result = (await _pullOverdue(db, _wed))!;

      expect(db.names(_wed), ['아침 운동', '세금 신고', '헬스', '독서']);
      expect(db.day(_wed).map((t) => t.orderIndex), [0, 1, 2, 3]);
      expect(result.merged.map((t) => t.text), ['세금 신고', '헬스', '독서']);
    });

    test('두 번 눌러도 늘지 않는다', () async {
      final db = _world();
      await _pullOverdue(db, _wed);
      final before = db.names(_wed);
      // 복사된 '독서'의 원본은 화요일에 미완료로 남아 있지만, 수요일에 같은 이름이 있어 건너뛴다.
      expect(await _pullOverdue(db, _wed), isNull);
      expect(db.names(_wed), before);
    });

    test('끝낸 할 일은 가져오지 않고 그 날에 둔다', () async {
      final db = _world();
      await _pullOverdue(db, _wed);
      expect(db.names(_tue), containsAll(['근무', '영어']));
      expect(db.names(_wed), isNot(contains('근무')));
    });
  });

  group('누르는 순서 — 어제 불러오기 ↔ 밀린 할 일 가져오기', () {
    test('어제 불러오기 → 밀린 할 일: 어제 이름은 이미 있어 건너뛰고, 더 오래된 것만 옮겨 온다', () async {
      final db = _world();
      await _loadYesterday(db, _wed);
      final pulled = (await _pullOverdue(db, _wed))!;

      expect(db.names(_wed), ['근무', '헬스', '독서', '영어', '세금 신고']);
      expect(pulled.moved.map((t) => t.text), ['세금 신고']);
      expect(pulled.created, isEmpty);
    });

    test('밀린 할 일 → 어제 불러오기: 옮겨 온 것 뒤에, 어제에 남은 이름만 복사한다', () async {
      final db = _world();
      await _pullOverdue(db, _wed);
      final loaded = await _loadYesterday(db, _wed);

      expect(db.names(_wed), ['세금 신고', '헬스', '독서', '근무', '영어']);
      expect(loaded.created.map((t) => t.text), ['근무', '영어']);
      // '독서'는 밀린 할 일이 이미 복사해 둬서 건너뛴다. '헬스'는 옮겨 가서 어제에 없다.
      expect(loaded.skipped, 1);
    });

    test('어느 쪽부터 눌러도 그 날의 이름 집합은 같고, 같은 이름이 두 번 들어가지 않는다', () async {
      final a = _world();
      await _loadYesterday(a, _wed);
      await _pullOverdue(a, _wed);

      final b = _world();
      await _pullOverdue(b, _wed);
      await _loadYesterday(b, _wed);

      expect(a.names(_wed).toSet(), b.names(_wed).toSet());
      expect(a.names(_wed).toSet().length, a.names(_wed).length);
      expect(b.names(_wed).toSet().length, b.names(_wed).length);
      // 순서는 다르다 — 먼저 누른 쪽이 위에 온다.
      expect(a.names(_wed), isNot(b.names(_wed)));
      // 전부 미완료로 들어온다.
      expect(a.day(_wed).every((t) => !t.done), isTrue);
      expect(b.day(_wed).every((t) => !t.done), isTrue);
    });

    test('어느 쪽부터 눌러도 시간 기록은 원래 날에만 있다', () async {
      for (final loadFirst in [true, false]) {
        final db = _world();
        if (loadFirst) {
          await _loadYesterday(db, _wed);
          await _pullOverdue(db, _wed);
        } else {
          await _pullOverdue(db, _wed);
          await _loadYesterday(db, _wed);
        }
        for (final t in db.day(_wed)) {
          expect(db.recordsOf(t.id!), isEmpty, reason: '${t.text} (loadFirst=$loadFirst)');
        }
        final tue = {for (final t in db.day(_tue)) t.text: db.recordsOf(t.id!).length};
        expect(tue['근무'], 1);
        expect(tue['독서'], 1);
      }
    });

    test('불러오기는 어느 순서에서도 원본 날짜를 바꾸지 않는다 — 바꾸는 쪽은 밀린 할 일이다', () async {
      // 불러오기 먼저: 어제는 불러오기 전과 한 글자도 다르지 않다.
      final a = _world();
      final before = a.fingerprint(_tue);
      await _loadYesterday(a, _wed);
      expect(a.fingerprint(_tue), before);

      // 밀린 할 일 먼저: 어제가 달라지는 것은 밀린 할 일이 '헬스'를 옮겨 갔기 때문이고,
      // 그 뒤의 불러오기는 그 상태에서 더 바꾸지 않는다.
      final b = _world();
      await _pullOverdue(b, _wed);
      final afterPull = b.fingerprint(_tue);
      expect(afterPull, isNot(before));
      await _loadYesterday(b, _wed);
      expect(b.fingerprint(_tue), afterPull);
    });

    test('불러오기를 되돌려도 밀린 할 일로 옮겨 온 것은 남는다', () async {
      final db = _world();
      final loaded = await _loadYesterday(db, _wed);
      await _pullOverdue(db, _wed);

      final undone = await undoTemplateCopy(
        created: loaded.created,
        todoIdsWithTimeRecords: db.todoIdsWithTimeRecords,
        deleteTodosBatch: db.deleteTodosBatch,
      );

      expect(undone.deletedIds.length, 4);
      expect(db.names(_wed), ['세금 신고']);
    });
  });

  group('못 푸는 것 — 지금 동작을 적어 둔다', () {
    test('어제 불러오기 → 밀린 할 일: 어제의 미완료는 어제에 미완료로 남는다', () async {
      // 밀린 할 일 가져오기는 "이 날에 같은 이름이 있으면 건너뛴다". 불러오기가 이름을 먼저
      // 복사해 두면 어제의 '헬스' · '독서'는 건너뛰어져 어제에 미완료로 남는다. 밀린 할 일을
      // 먼저 눌렀다면 '헬스'는 옮겨 갔을 것이다(위 테스트).
      final db = _world();
      await _loadYesterday(db, _wed);
      await _pullOverdue(db, _wed);

      final undoneOnTue = [
        for (final t in db.day(_tue))
          if (!t.done) t.text,
      ];
      expect(undoneOnTue, ['헬스', '독서']);
    });

    test('불러오고 안 지운 이름은 날마다 미완료 사본으로 남고, 다음 날 또 불러와진다', () async {
      // 수요일에 어제를 불러온 뒤 '헬스'는 하지도 지우지도 않았다.
      final db = _world();
      await _loadYesterday(db, _wed);
      // 목요일에 또 어제(수요일)를 불러온다 → '헬스'가 다시 따라온다.
      final thu = await _loadYesterday(db, _thu);
      expect(thu.created.map((t) => t.text), contains('헬스'));

      // 이제 '헬스'는 화 · 수 · 목 세 날에 미완료로 있다.
      for (final d in [_tue, _wed, _thu]) {
        expect(db.day(d).where((t) => t.text == '헬스' && !t.done).length, 1,
            reason: d);
      }
      // 금요일에 밀린 할 일을 가져오면 이름마다 **가장 오래된 하나**만 옮긴다 —
      // 수 · 목의 사본은 그 날에 미완료로 남는다.
      const fri = '2026-12-25';
      await _pullOverdue(db, fri);
      expect(db.day(fri).where((t) => t.text == '헬스').length, 1);
      expect(db.day(_tue).where((t) => t.text == '헬스'), isEmpty);
      expect(db.day(_wed).where((t) => t.text == '헬스' && !t.done).length, 1);
      expect(db.day(_thu).where((t) => t.text == '헬스' && !t.done).length, 1);
    });

    test('앞뒤 공백만 다른 이름은 두 기능이 다르게 본다 — 둘 다 누르면 나란히 들어간다', () async {
      // 불러오기는 공백을 떼고 복사하고('헬스'), 밀린 할 일은 글자 그대로 견준다('헬스 ' ≠ '헬스').
      // 앱에서 적은 이름은 늘 공백이 떼어져 있어서(_addTodo · _saveEdit), 이런 이름은 앱 밖에서
      // 들어온 할 일에만 있다.
      final db = FakeTodoDb()..seed('헬스 ', _tue);
      await _loadYesterday(db, _wed);
      await _pullOverdue(db, _wed);
      expect(db.names(_wed), ['헬스', '헬스 ']);
    });
  });
}
