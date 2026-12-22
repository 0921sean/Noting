// '어제 불러오기'(#90)를 가짜 DB로 끝까지 — 불러오기 · 되돌리기 · 지운 개수 세기.
//
// 실제 Supabase도 PostHog도 건드리지 않는다. 읽기 · 쓰기는 가짜 DB가 대신하고(support/),
// 나가는 이벤트는 AnalyticsService.debugSink로 한 건씩 받아 본다.
//
// 여기서 보는 것:
//  - 원본 날짜는 읽기만 한다(복사지 옮기기가 아니다) — 불러와도, 되돌려도.
//  - 되돌리기는 이번에 만든 것만, 요청 한 번으로 지운다. 시간 기록이 생긴 것은 남긴다.
//  - `template_applied`에 출처가 실리고, 불러온 뒤 지운 개수가 세어진다.
//  - **`time_recorded`는 나가지 않는다.**
//
// todo_screen.dart가 이 함수들을 "언제" 부르는지는 여기서 못 본다 — 그 화면은 Supabase 없이는
// 뜨지 않는다.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:noting/models/todo.dart';
import 'package:noting/services/analytics_service.dart';
import 'package:noting/utils/template_flow.dart';
import 'package:noting/utils/template_ledger.dart';
import 'package:noting/utils/weekly_template.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_todo_db.dart';

const _lastWed = '2026-12-16';
const _tue = '2026-12-22';
const _wed = '2026-12-23'; // 보고 있는 날 = 오늘

/// 기기에 적히는 이름. 코드의 상수를 가져다 쓰지 않고 따로 적는다 — 이름이 바뀌면 이미 적어 둔
/// 장부를 못 읽게 되는 것을 여기서 알아야 한다.
const _ledgerKey = 'template_loaded_todos';

String _key(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

FakeTodoDb _world() => FakeTodoDb()
  ..seed('지난주 회의', _lastWed, done: true, times: [
    ['10:00', '11:00']
  ])
  ..seed('근무', _lastWed, done: true)
  ..seed('근무', _tue, done: true, times: [
    ['09:00', '12:00'],
    ['13:00', '18:00']
  ])
  ..seed('헬스', _tue, done: true, times: [
    ['19:00', '20:00']
  ])
  ..seed('독서', _tue);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // [이벤트 이름, 속성] 쌍.
  final sent = <List<Object>>[];
  List<String> names() => [for (final e in sent) e[0] as String];

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await AnalyticsService.initialize(); // 저장된 값 없음 = '사용 통계 보내기' 켬
    sent.clear();
    AnalyticsService.debugSink = (event, props) => sent.add([event, props]);
  });
  tearDown(() => AnalyticsService.debugSink = null);

  Future<TemplateCopyResult> load(FakeTodoDb db,
      {TemplateSource source = TemplateSource.yesterday,
      String entry = 'empty_state',
      String target = _wed}) {
    final date = DateTime.parse(target);
    return applyTemplate(
      source: source,
      sourceKey: _key(templateSourceDate(date, source)),
      targetKey: target,
      entry: entry,
      readTodosForDate: db.readTodosForDate,
      createTodosBatch: db.createTodosBatch,
      localTarget: db.day(target),
    );
  }

  Future<TemplateUndoResult> undo(FakeTodoDb db, List<Todo> created,
          {TemplateSource source = TemplateSource.yesterday}) =>
      undoTemplate(
        source: source,
        created: created,
        todoIdsWithTimeRecords: db.todoIdsWithTimeRecords,
        deleteTodosBatch: db.deleteTodosBatch,
      );

  group('어제 불러오기', () {
    test('하루 전 날짜에서 읽어, 이름과 순서만 미완료로 이 날에 만든다', () async {
      final db = _world();
      final result = await load(db);

      expect(result.created.map((t) => t.text), ['근무', '헬스', '독서']);
      expect(db.names(_wed), ['근무', '헬스', '독서']);
      expect(db.day(_wed).every((t) => !t.done), isTrue);
      expect(db.day(_wed).map((t) => t.orderIndex), [0, 1, 2]);
      // 읽은 날은 어제와 이 날뿐 — 지난주는 읽지도 않았다.
      expect(db.requests.where((r) => r.startsWith('read')).toSet(),
          {'read $_tue', 'read $_wed'});
    });

    test('시간 기록은 따라오지 않는다', () async {
      final db = _world();
      final result = await load(db);

      for (final t in result.created) {
        expect(db.recordsOf(t.id!), isEmpty, reason: t.text);
        expect(t.startTime, isNull);
        expect(t.endTime, isNull);
      }
    });

    test('원본 날짜는 한 글자도 바뀌지 않는다 — 복사지 옮기기가 아니다', () async {
      final db = _world();
      final before = db.fingerprint(_tue);
      final beforeLastWeek = db.fingerprint(_lastWed);

      await load(db);

      expect(db.fingerprint(_tue), before);
      expect(db.fingerprint(_lastWed), beforeLastWeek);
      // 서버로 간 쓰기는 이 날에 만드는 요청 하나뿐이다. 옮기기 · 지우기는 없다.
      expect(db.requests.where((r) => !r.startsWith('read')), ['create $_wed 3']);
    });

    test('이 날에 이미 있는 이름은 건너뛰고 그 뒤에 붙인다', () async {
      final db = _world()..seed('헬스', _wed);
      final result = await load(db, entry: 'menu');

      expect(db.names(_wed), ['헬스', '근무', '독서']);
      expect(result.skipped, 1);
    });

    test('같은 출처를 두 번 눌러도 늘지 않는다', () async {
      final db = _world();
      await load(db);
      final again = await load(db);

      expect(again.created, isEmpty);
      expect(db.names(_wed), ['근무', '헬스', '독서']);
    });

    test('어제를 불러온 뒤 지난주를 불러오면 없는 이름만 더해진다', () async {
      final db = _world();
      await load(db);
      final second = await load(db, source: TemplateSource.lastWeek, entry: 'menu');

      expect(second.created.map((t) => t.text), ['지난주 회의']);
      expect(db.names(_wed), ['근무', '헬스', '독서', '지난주 회의']);
    });

    test('어제가 비어 있으면 아무것도 쓰지 않고, 이벤트도 장부도 없다', () async {
      final db = FakeTodoDb()..seed('근무', _lastWed);
      final result = await load(db);

      expect(result.created, isEmpty);
      expect(result.sourceEmpty, isTrue);
      expect(db.requests.where((r) => !r.startsWith('read')), isEmpty);
      expect(sent, isEmpty);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(_ledgerKey), isNull);
    });

    test('읽기가 실패하면 쓰지 않고 예외를 올린다 — 이벤트도 없다', () async {
      final db = _world()..failReads = true;

      await expectLater(load(db), throwsStateError);
      expect(db.todoCount, 5);
      expect(sent, isEmpty);
    });
  });

  group('되돌리기 — 이번에 만든 것만 한 번에', () {
    test('불러온 것만 지우고, 이 날에 원래 있던 할 일은 남긴다', () async {
      final db = _world()..seed('아침 운동', _wed);
      final result = await load(db, entry: 'menu');
      final undone = await undo(db, result.created);

      expect(undone.deletedIds.toSet(), {for (final t in result.created) t.id});
      expect(undone.kept, 0);
      expect(db.names(_wed), ['아침 운동']);
    });

    test('지우기는 요청 한 번이다', () async {
      final db = _world();
      final result = await load(db);
      db.requests.clear();
      await undo(db, result.created);

      expect(db.requests.where((r) => r.startsWith('delete')), ['delete 3']);
    });

    test('원본 날짜는 되돌린 뒤에도 그대로다', () async {
      final db = _world();
      final before = db.fingerprint(_tue);
      final result = await load(db);
      await undo(db, result.created);

      expect(db.fingerprint(_tue), before);
      expect(db.names(_wed), isEmpty);
    });

    test('되돌린 뒤의 이 날은 불러오기 전과 같다', () async {
      final db = _world()..seed('아침 운동', _wed, times: [
          ['07:00', '07:30']
        ]);
      final before = db.fingerprint(_wed);
      final result = await load(db, entry: 'menu');
      expect(db.fingerprint(_wed), isNot(before));
      await undo(db, result.created);

      expect(db.fingerprint(_wed), before);
    });

    test('그새 시간 기록이 생긴 할 일은 지우지 않고 남긴다', () async {
      final db = _world();
      final result = await load(db);
      final work = result.created.firstWhere((t) => t.text == '근무');
      db.addRecord(work.id!, '09:00', '09:40');

      final undone = await undo(db, result.created);

      expect(undone.kept, 1);
      expect(undone.deletedIds, isNot(contains(work.id)));
      expect(db.names(_wed), ['근무']);
      expect(db.recordsOf(work.id!).single.endTime, '09:40');
    });

    test('▶를 눌러 둔 진행 중 타이머도 기록이 있는 것으로 보고 남긴다', () async {
      final db = _world();
      final result = await load(db);
      final gym = result.created.firstWhere((t) => t.text == '헬스');
      db.addRecord(gym.id!, '19:05', null);

      await undo(db, result.created);

      expect(db.names(_wed), ['헬스']);
      expect(db.recordsOf(gym.id!).single.endTime, isNull);
    });

    test('전부 시간 기록이 생겼으면 지우기 요청도 이벤트도 없다', () async {
      final db = _world();
      final result = await load(db);
      for (final t in result.created) {
        db.addRecord(t.id!, '10:00', '10:10');
      }
      db.requests.clear();
      sent.clear();

      final undone = await undo(db, result.created);

      expect(undone.deletedIds, isEmpty);
      expect(undone.kept, 3);
      expect(db.requests.where((r) => r.startsWith('delete')), isEmpty);
      expect(sent, isEmpty);
    });

    test('지우기가 실패하면 예외를 올리고 아무것도 지워지지 않는다 — 이벤트도 없다', () async {
      final db = _world();
      final result = await load(db);
      sent.clear();
      db.failWrites = true;

      await expectLater(undo(db, result.created), throwsStateError);
      expect(db.names(_wed), ['근무', '헬스', '독서']);
      expect(sent, isEmpty);
    });

    test('만든 것이 없으면 아무 요청도 하지 않는다', () async {
      final db = _world();
      final undone = await undo(db, const []);

      expect(undone.deletedIds, isEmpty);
      expect(db.requests, isEmpty);
    });
  });

  group('나가는 이벤트', () {
    test('template_applied — 어제, 빈 날 버튼', () async {
      await load(_world());
      expect(sent, [
        [
          'template_applied',
          {'template': 'yesterday', 'count': 3, 'skipped': 0, 'entry': 'empty_state'},
        ],
      ]);
    });

    test('template_applied — 지난주는 전과 같은 값(last_week)으로 나간다', () async {
      await load(_world(), source: TemplateSource.lastWeek, entry: 'menu');
      expect(sent, [
        [
          'template_applied',
          {'template': 'last_week', 'count': 2, 'skipped': 0, 'entry': 'menu'},
        ],
      ]);
    });

    test('출처 값은 yesterday / last_week 둘뿐이다', () {
      // PostHog에서 이 문자열로 가른다. last_week는 #44부터 쌓인 값이라 바뀌면 숫자가 끊긴다.
      expect(TemplateSource.values.map((s) => s.analyticsName),
          ['yesterday', 'last_week']);
    });

    test('불러온 할 일을 밀어서 지우면 한 건씩 센다 — 출처와 함께', () async {
      final db = _world();
      final result = await load(db);
      sent.clear();

      await noteTodoDeleted(result.created[0].id!);
      await noteTodoDeleted(result.created[2].id!);

      expect(sent, [
        ['template_todos_deleted', {'template': 'yesterday', 'count': 1, 'via': 'swipe'}],
        ['template_todos_deleted', {'template': 'yesterday', 'count': 1, 'via': 'swipe'}],
      ]);
    });

    test('직접 적은 할 일을 지우면 아무것도 나가지 않는다', () async {
      final db = _world()..seed('아침 운동', _wed);
      final handMade = db.day(_wed).single;
      await load(db, entry: 'menu');
      sent.clear();

      await noteTodoDeleted(handMade.id!);
      // 원본 날짜의 할 일도 불러온 것이 아니다.
      await noteTodoDeleted(db.day(_tue).first.id!);

      expect(sent, isEmpty);
    });

    test('같은 할 일을 두 번 알려도 한 번만 센다', () async {
      final result = await load(_world());
      sent.clear();

      await noteTodoDeleted(result.created[0].id!);
      await noteTodoDeleted(result.created[0].id!);

      expect(sent.length, 1);
    });

    test('되돌리기는 지운 개수를 한 건으로 보낸다', () async {
      final db = _world();
      final result = await load(db);
      sent.clear();
      await undo(db, result.created);

      expect(sent, [
        ['template_todos_deleted', {'template': 'yesterday', 'count': 3, 'via': 'undo'}],
      ]);
    });

    test('밀어서 지운 뒤 남은 것을 되돌리면, 센 개수의 합이 불러온 개수와 같다(두 번 세지 않는다)',
        () async {
      final db = _world();
      final result = await load(db);
      sent.clear();

      // 화면이 하는 그대로: 하나를 밀어서 지우고, 되돌리기에는 남은 것만 넘긴다.
      final swiped = result.created[1];
      await noteTodoDeleted(swiped.id!);
      await db.deleteTodosBatch([swiped.id!]);
      final remaining = [
        for (final t in result.created)
          if (t.id != swiped.id) t,
      ];
      await undo(db, remaining);
      // 되돌리기로 지운 것을 뒤늦게 또 알려도 더 세지 않는다(장부에서 이미 뺐다).
      for (final t in remaining) {
        await noteTodoDeleted(t.id!);
      }

      final counted = [for (final e in sent) (e[1] as Map)['count'] as int];
      expect(counted.fold<int>(0, (a, b) => a + b), result.created.length);
      expect([for (final e in sent) (e[1] as Map)['via']], ['swipe', 'undo']);
    });

    test('불러오기 · 지우기 · 되돌리기 어디에서도 time_recorded는 나가지 않는다', () async {
      final db = _world();
      final first = await load(db);
      await noteTodoDeleted(first.created[0].id!);
      await undo(db, first.created.sublist(1));
      final second = await load(db, source: TemplateSource.lastWeek, entry: 'menu');
      await undo(db, second.created, source: TemplateSource.lastWeek);

      expect(names().toSet(), {'template_applied', 'template_todos_deleted'});
      expect(names(), isNot(contains('time_recorded')));
      // 불러온 할 일은 '직접 적은 할 일'로도 세지 않는다(#44부터 그랬다).
      expect(names(), isNot(contains('todo_created')));
    });

    test('이벤트에 할 일 이름 · id가 실리지 않는다', () async {
      final db = _world();
      final result = await load(db);
      await noteTodoDeleted(result.created[0].id!);
      await undo(db, result.created.sublist(1));

      final allowed = {'template', 'count', 'skipped', 'entry', 'via'};
      for (final e in sent) {
        final props = e[1] as Map;
        expect(props.keys.toSet().difference(allowed), isEmpty, reason: '${e[0]}');
        for (final v in props.values) {
          expect(v is int || {'yesterday', 'last_week', 'menu', 'empty_state', 'swipe', 'undo'}.contains(v),
              isTrue,
              reason: '${e[0]}: $v');
        }
      }
    });

    test("'사용 통계 보내기'를 끄면 불러와도 지워도 아무것도 나가지 않는다", () async {
      await AnalyticsService.setUsageStatsEnabled(false);
      final db = _world();
      final result = await load(db);
      await noteTodoDeleted(result.created[0].id!);
      await undo(db, result.created.sublist(1));

      expect(sent, isEmpty);
      // 기능은 그대로 돈다 — 되돌리기에 넘긴 둘은 지워졌다(첫째는 알리기만 하고 안 지웠다).
      expect(db.names(_wed), ['근무']);
      await AnalyticsService.setUsageStatsEnabled(true);
    });
  });

  group('장부 — 불러온 할 일이 어느 것인지 기기에만 적어 둔다', () {
    test('적히는 것은 id · 출처 · 대상 날짜뿐이다 (할 일 이름은 없다)', () async {
      final result = await load(_world());
      final prefs = await SharedPreferences.getInstance();
      final book = jsonDecode(prefs.getString(_ledgerKey)!) as Map;

      expect(book.keys.toSet(), {for (final t in result.created) '${t.id}'});
      expect(book.values.toSet(), {'yesterday|$_wed'});
      expect(prefs.getString(_ledgerKey), isNot(contains('근무')));
    });

    test('앱을 껐다 켜도 남아 있다 — 지우는 일은 하루에 걸쳐 일어난다', () async {
      final result = await load(_world());
      final prefs = await SharedPreferences.getInstance();
      final stored = prefs.getString(_ledgerKey)!;

      // 새로 켠 앱: 저장소만 이어받는다.
      SharedPreferences.setMockInitialValues({_ledgerKey: stored});
      sent.clear();
      await noteTodoDeleted(result.created[0].id!);

      expect(names(), ['template_todos_deleted']);
    });

    test('대상 날짜의 다음 날까지 지운 것만 센다', () async {
      Future<Map<TemplateSource, int>> takeOn(DateTime now) async {
        SharedPreferences.setMockInitialValues({});
        await TemplateLedger.record(
            ids: [7], source: TemplateSource.yesterday, targetKey: _wed,
            now: DateTime(2026, 12, 23, 0, 10));
        return TemplateLedger.take([7], now: now);
      }

      expect(await takeOn(DateTime(2026, 12, 23, 23, 59)), {TemplateSource.yesterday: 1});
      expect(await takeOn(DateTime(2026, 12, 24, 23, 59)), {TemplateSource.yesterday: 1});
      expect(await takeOn(DateTime(2026, 12, 25, 0, 0)), isEmpty);
    });

    test('내일 목록을 미리 불러온 것도 센다', () async {
      await TemplateLedger.record(
          ids: [7], source: TemplateSource.yesterday, targetKey: '2026-12-24',
          now: DateTime(2026, 12, 23, 23, 0));
      expect(await TemplateLedger.take([7], now: DateTime(2026, 12, 23, 23, 5)),
          {TemplateSource.yesterday: 1});
    });

    test('오래된 줄은 다음에 적을 때 치운다 — 끝없이 자라지 않는다', () async {
      await TemplateLedger.record(
          ids: [1, 2], source: TemplateSource.lastWeek, targetKey: '2026-12-01',
          now: DateTime(2026, 12, 1));
      await TemplateLedger.record(
          ids: [3], source: TemplateSource.yesterday, targetKey: _wed,
          now: DateTime(2026, 12, 23));

      final prefs = await SharedPreferences.getInstance();
      expect((jsonDecode(prefs.getString(_ledgerKey)!) as Map).keys, ['3']);
    });

    test('출처가 섞여 있으면 출처별로 센다', () async {
      final now = DateTime(2026, 12, 23);
      await TemplateLedger.record(
          ids: [1, 2], source: TemplateSource.yesterday, targetKey: _wed, now: now);
      await TemplateLedger.record(
          ids: [3], source: TemplateSource.lastWeek, targetKey: _wed, now: now);

      expect(await TemplateLedger.take([1, 2, 3, 99], now: now),
          {TemplateSource.yesterday: 2, TemplateSource.lastWeek: 1});
    });

    test('연달아 지워도 서로 덮어쓰지 않는다', () async {
      final now = DateTime(2026, 12, 23);
      await TemplateLedger.record(
          ids: [1, 2, 3, 4], source: TemplateSource.yesterday, targetKey: _wed, now: now);

      // 기다리지 않고 한꺼번에 — 밀어서 지우기를 빠르게 이어 한 것.
      final results = await Future.wait([
        for (final id in [1, 2, 3, 4]) TemplateLedger.take([id], now: now),
      ]);

      expect(results.every((r) => r[TemplateSource.yesterday] == 1), isTrue);
      final prefs = await SharedPreferences.getInstance();
      expect(jsonDecode(prefs.getString(_ledgerKey)!), isEmpty);
    });

    test('읽을 수 없는 장부는 빈 장부로 본다 — 던지지 않는다', () async {
      for (final broken in ['', 'not json', '[1,2]', '{"5": 3}', '{"5": "nope"}']) {
        SharedPreferences.setMockInitialValues({_ledgerKey: broken});
        expect(await TemplateLedger.take([5]), isEmpty, reason: broken);
        await TemplateLedger.record(
            ids: [6], source: TemplateSource.yesterday, targetKey: _wed);
        expect(await TemplateLedger.take([6]), isNotEmpty, reason: broken);
      }
    });

    test('코드가 쓰는 이름이 여기 적어 둔 이름과 같다', () {
      expect(TemplateLedger.storageKey, _ledgerKey);
    });
  });

  group('소스 — 이 길에는 시간 기록 계측이 없다', () {
    test('불러오기 관련 파일은 timeRecorded를 부르지 않는다', () {
      for (final path in [
        'lib/utils/template_flow.dart',
        'lib/utils/template_ledger.dart',
        'lib/utils/weekly_template.dart',
        'lib/utils/overdue_pull.dart',
        'lib/screens/todo_import_menu.dart',
      ]) {
        final src = File(path).readAsStringSync();
        expect(src, isNot(contains('timeRecorded(')), reason: path);
        expect(src, isNot(contains("'time_recorded'")), reason: path);
      }
    });

    test('todo_screen의 timeRecorded 호출은 _trackTimeRecorded 하나를 지난다 — 불러오기 쪽에는 없다',
        () {
      final src = File('lib/screens/todo_screen.dart').readAsStringSync();
      expect('AnalyticsService.timeRecorded('.allMatches(src).length, 1);
      // 불러오기 · 되돌리기 함수 본문에는 그 길로 가는 호출이 없다.
      final start = src.indexOf('Future<void> _applyTemplate(');
      final end = src.indexOf('// ─── 한 줄 입력 시험판');
      expect(start, greaterThan(0));
      expect(end, greaterThan(start));
      final body = src.substring(start, end);
      expect(body, contains('_undoTemplate'));
      expect(body, isNot(contains('_trackTimeRecorded')));
      expect(body, isNot(contains('timeRecorded')));
      expect(body, isNot(contains('createTimeRecord')));
    });
  });

  // todo_screen은 Supabase 없이는 뜨지 않아 눌러 볼 수 없다. 그래서 "화면이 위 함수들을 실제로
  // 부르는가"는 소스 글자로만 본다 — 줄을 지우면 걸리지만, 동작을 돌려 본 것은 아니다.
  group('소스 — 화면이 이 길을 탄다 (글자 대조, 동작 시험 아님)', () {
    final src = File('lib/screens/todo_screen.dart').readAsStringSync();
    String between(String from, String to) {
      final start = src.indexOf(from);
      final end = src.indexOf(to, start + 1);
      expect(start, greaterThan(0), reason: from);
      expect(end, greaterThan(start), reason: to);
      return src.substring(start, end);
    }

    test('밀어서 지울 때 장부에 묻는다 — 서버에서 지우기 전에', () {
      final body = between('Future<void> _deleteTodo(Todo todo)', '// ─── 타이머');
      final note = body.indexOf('noteTodoDeleted(todo.id!)');
      final delete = body.indexOf('SupabaseService.deleteTodo(');
      expect(note, greaterThan(0));
      expect(delete, greaterThan(note));
    });

    test('불러오기는 applyTemplate을 거치고(복사 함수를 직접 부르지 않는다) 되돌리기 줄을 띄운다', () {
      final body =
          between('Future<void> _applyTemplate(', 'void _showUndoSnack(');
      expect(body, contains('await applyTemplate('));
      expect(body, isNot(contains('copyTodosFromDate(')));
      expect(body, contains('_showUndoSnack('));
      expect(body, contains('templateSourceDate(_selectedDate, source)'));
      expect(body, contains('if (_copying) return;'));
    });

    test('되돌리기 줄은 templateLoadedSnackBar이고, 누르면 _undoTemplate이다', () {
      final body = between('void _showUndoSnack(', 'Future<void> _undoTemplate(');
      expect(body, contains('templateLoadedSnackBar('));
      expect(body, contains('_undoTemplate(source, targetKey, created)'));
    });

    test('되돌리기는 undoTemplate을 거치고, 불러온 것만 넘기며, 한 번에 지우는 함수를 쓴다', () {
      final body =
          between('Future<void> _undoTemplate(', '// ─── 한 줄 입력 시험판');
      expect(body, contains('await undoTemplate('));
      expect(body, contains('created: remaining'));
      expect(body, contains('if (ids.contains(t.id)) t'));
      expect(body, contains('deleteTodosBatch: SupabaseService.deleteTodosBatch'));
      expect(body, isNot(contains('SupabaseService.deleteTodo(')));
      // 화면에서 빼는 것도 실제로 지운 것뿐이다.
      expect(body, contains('list.removeWhere((t) => deleted.contains(t.id))'));
    });

    test('메뉴 항목이 제 출처로 간다', () {
      final flat = src.replaceAll(RegExp(r'\s+'), ' ');
      expect(
          flat,
          contains('case TodoImportAction.yesterday: '
              "unawaited(_applyTemplate(TemplateSource.yesterday, entry: 'menu'));"));
      expect(
          flat,
          contains('case TodoImportAction.lastWeek: '
              "unawaited(_applyTemplate(TemplateSource.lastWeek, entry: 'menu'));"));
      expect(flat, contains('case TodoImportAction.overdue: unawaited(_pullOverdue());'));
    });

    test('빈 날 버튼은 pickEmptyDaySource가 고른 출처 하나로 간다', () {
      final flat = src.replaceAll(RegExp(r'\s+'), ' ');
      expect(flat, contains('final source = _emptyDaySource;'));
      expect(flat,
          contains('sourceLabel: source == null ? null : _templateLabel(source),'));
      expect(flat,
          contains("unawaited(_applyTemplate(source, entry: 'empty_state'));"));
      expect(flat, contains('TemplateSource? get _emptyDaySource => pickEmptyDaySource('));
    });

    test('밀린 할 일 가져오기는 빼낸 함수를 쓴다', () {
      final body = between('Future<void> _pullOverdue()', '// ─── 다른 날의 이름 불러오기');
      expect(body, contains('collectOverdue(_byDate, targetKey)'));
      expect(body, contains('await pullOverdueTodos('));
    });
  });
}
