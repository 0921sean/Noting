// '어제 불러오기'(#90)가 플래너 그림을 건드리지 않는다는 것을 그림으로 본다.
//
// 여기서 찍는 그림은 앱 공유 버튼과 같은 영역 · 같은 배율(1125×2001)이지만 **글자는 네모다** —
// `flutter test`는 글자를 시험용 글꼴로 그린다. 진짜 글꼴로 찍는 것은 scripts/render_daily.sh 다.
// 그래서 이 테스트는 그 스크립트에 넣을 입력(JSON)도 같이 내놓는다:
//
//   flutter test test/yesterday_render_proof_test.dart
//   → build/yesterday_proof/inputs/*.json   (render_daily.sh --json 에 그대로 넣는다)
//   → build/yesterday_proof/png/*.png       (이 테스트가 찍은 것 — 변경 전후로 shasum을 견준다)
//
// 실제 하루 기록은 쓰지 않는다. 전부 지어낸 하루다.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:noting/models/todo.dart';
import 'package:noting/screens/planner_screen.dart';
import 'package:noting/services/analytics_service.dart';
import 'package:noting/utils/template_flow.dart';
import 'package:noting/utils/weekly_template.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../tool/render_daily/capture.dart';
import '../tool/render_daily/day_data.dart';
import 'support/fake_todo_db.dart';

final _outDir = Directory('build/yesterday_proof');

void _write(String relative, List<int> bytes) {
  final file = File('${_outDir.path}/$relative');
  file.parent.createSync(recursive: true);
  file.writeAsBytesSync(bytes);
}

/// 입력(JSON)을 앱과 같은 길(DayData → PlannerScreen)로 띄워 공유 영역을 PNG로 찍는다.
Future<Uint8List> _render(WidgetTester tester, String json) async {
  final day = DayData.fromJson(json);
  await tester.pumpWidget(MaterialApp(
    theme: ThemeData(useMaterial3: true),
    // 앞서 띄운 날의 상태가 남지 않게 날마다 새 화면으로 갈아 끼운다.
    home: PlannerScreen(
      key: UniqueKey(),
      date: day.date,
      todos: day.todos,
      timeRecords: day.timeRecords,
    ),
  ));
  await tester.pump();
  final boundary = findPlannerBoundary(tester.element(find.byType(MaterialApp)));
  late Uint8List png;
  late List<int> size;
  await tester.runAsync(() async {
    final image = await captureLikeApp(boundary);
    size = [image.width, image.height];
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    png = data!.buffer.asUint8List();
  });
  expect(size, [1125, 2001]);
  return png;
}

Map<String, dynamic> _todo(int id, String text, String date,
        {int order = 0, int done = 0, String? start, String? end}) =>
    {
      'id': id,
      'text': text,
      'date': date,
      'done': done,
      'created_at': 1796943600000 + id,
      'order_index': order,
      'start_time': start,
      'end_time': end,
    };

Map<String, dynamic> _record(int id, int todoId, String start, String? end) =>
    {'id': id, 'todo_id': todoId, 'start_time': start, 'end_time': end};

String _day(String date, List<Map<String, dynamic>> todos,
        [List<Map<String, dynamic>> records = const []]) =>
    const JsonEncoder.withIndent(' ')
        .convert({'date': date, 'todos': todos, 'time_records': records});

/// 고정 입력 2 — 할 일이 하나도 없는 날.
String _emptyDay() => _day('2026-12-14', const []);

/// 고정 입력 3 — 꽉 찬 날. 체크리스트 12칸을 넘기고, 블록이 겹치고, 끝나지 않은 기록과
/// 옛 시각 필드, 새벽 · 낮 · 저녁 세 구역이 다 들어 있다.
String _fullDay() {
  const date = '2026-12-15';
  return _day(date, [
    for (int i = 0; i < 14; i++)
      _todo(100 + i, '할 일 ${i + 1}', date,
          order: i,
          done: i.isEven ? 1 : 0,
          start: i == 13 ? '22:10' : null,
          end: i == 13 ? '22:40' : null),
  ], [
    _record(1, 100, '00:20', '01:45'),
    _record(2, 101, '05:50', '07:05'),
    _record(3, 102, '09:00', '12:10'),
    _record(4, 103, '11:30', '13:00'), // 앞 블록과 겹친다
    _record(5, 102, '13:10', '18:50'),
    _record(6, 104, '18:55', '19:00'), // 한 칸에 못 미치는 블록
    _record(7, 105, '19:40', '20:50'),
    _record(8, 106, '21:00', null), // 끝나지 않은 기록
    _record(9, 107, '23:00', '23:59'),
  ]);
}

const _lastWed = '2026-12-16';
const _tue = '2026-12-22'; // 어제
const _wed = '2026-12-23'; // 보고 있는 날

/// 지어낸 어제와 지난주 수요일. 완료 · 미완료, 시간 기록 있는 것 · 없는 것이 섞여 있다.
FakeTodoDb _world() => FakeTodoDb()
  ..seed('회의', _lastWed, done: true, times: [
    ['10:00', '11:30']
  ])
  ..seed('근무', _lastWed, done: true, times: [
    ['13:00', '18:00']
  ])
  ..seed('근무', _tue, done: true, times: [
    ['09:00', '12:00'],
    ['13:00', '18:10']
  ])
  ..seed('운동', _tue, done: true, times: [
    ['19:00', '20:00']
  ])
  ..seed('독서', _tue)
  ..seed('장보기', _tue, done: true);

/// 앱과 같은 길(applyTemplate → copyTodosFromDate)로 [target]에 불러온다.
Future<TemplateCopyResult> _load(FakeTodoDb db, TemplateSource source,
    {String target = _wed}) {
  final from = templateSourceDate(DateTime.parse(target), source);
  final sourceKey = '${from.year}-${from.month.toString().padLeft(2, '0')}-'
      '${from.day.toString().padLeft(2, '0')}';
  return applyTemplate(
    source: source,
    sourceKey: sourceKey,
    targetKey: target,
    entry: 'empty_state',
    readTodosForDate: db.readTodosForDate,
    createTodosBatch: db.createTodosBatch,
    localTarget: db.day(target),
  );
}

Todo _named(FakeTodoDb db, String date, String text) =>
    db.day(date).firstWhere((t) => t.text == text);

/// 불러온 뒤든 손으로 적은 뒤든 똑같이 사는 하루 — 하나 지우고, 하나 더 적고, 시간을 기록한다.
Future<void> _liveTheDay(FakeTodoDb db) async {
  final extra = db.day(_wed).where((t) => t.text == '장보기').toList();
  await db.deleteTodosBatch([for (final t in extra) t.id!]);
  await db.createTodo('병원', _wed);
  db.addRecord(_named(db, _wed, '근무').id!, '09:10', '18:20');
  db.addRecord(_named(db, _wed, '병원').id!, '12:00', '12:40');
  db.addRecord(_named(db, _wed, '운동').id!, '19:30', '20:10');
  db.markDone(_named(db, _wed, '근무').id!);
  db.markDone(_named(db, _wed, '병원').id!);
}

void main() {
  setUp(() async {
    // 불러오기는 기기 장부(SharedPreferences)와 계측을 거친다 — 둘 다 가짜로 받는다.
    SharedPreferences.setMockInitialValues({});
    await AnalyticsService.initialize();
    AnalyticsService.debugSink = (_, __) {};
  });
  tearDown(() => AnalyticsService.debugSink = null);

  group('고정 입력 3장 — 변경 전후로 같은 그림인지 견줄 것', () {
    final inputs = <String, String Function()>{
      'fixed_1_sample_day':
          () => File('docs/render_daily/sample_day.json').readAsStringSync(),
      'fixed_2_empty_day': _emptyDay,
      'fixed_3_full_day': _fullDay,
    };

    for (final entry in inputs.entries) {
      testWidgets(entry.key, (tester) async {
        final json = entry.value();
        final png = await _render(tester, json);
        _write('inputs/${entry.key}.json', utf8.encode(json));
        _write('png/${entry.key}.png', png);
        // 같은 입력을 한 번 더 찍으면 같은 바이트가 나와야 견주는 것이 뜻이 있다.
        expect(await _render(tester, json), png);
      });
    }

    testWidgets('세 입력의 그림은 서로 다르다 — 찍는 길이 헛돌지 않는다', (tester) async {
      final pngs = [
        for (final make in inputs.values) await _render(tester, make()),
      ];
      expect(pngs[0], isNot(pngs[1]));
      expect(pngs[1], isNot(pngs[2]));
      expect(pngs[0], isNot(pngs[2]));
    });
  });

  group('원본 날짜 — 불러와도, 되돌려도 그림이 그대로다(복사지 옮기기가 아니다)', () {
    for (final source in TemplateSource.values) {
      final from = source == TemplateSource.yesterday ? _tue : _lastWed;
      final tag = 'source_${source.analyticsName}';

      testWidgets('$tag ($from)', (tester) async {
        final db = _world();
        final before = db.dayJson(from);
        final beforePng = await _render(tester, before);

        late TemplateCopyResult loaded;
        await tester.runAsync(() async => loaded = await _load(db, source));
        expect(loaded.created, isNotEmpty, reason: '불러온 것이 있어야 견주는 뜻이 있다');
        final afterLoad = db.dayJson(from);
        final afterLoadPng = await _render(tester, afterLoad);

        await tester.runAsync(() => undoTemplate(
              source: source,
              created: loaded.created,
              todoIdsWithTimeRecords: db.todoIdsWithTimeRecords,
              deleteTodosBatch: db.deleteTodosBatch,
            ));
        expect(db.day(_wed), isEmpty, reason: '되돌리기가 실제로 지웠다');
        final afterUndo = db.dayJson(from);
        final afterUndoPng = await _render(tester, afterUndo);

        // 행의 모든 열과 시간 기록이 한 글자도 안 바뀌었고, 그림도 같은 바이트다.
        expect(afterLoad, before);
        expect(afterUndo, before);
        expect(afterLoadPng, beforePng);
        expect(afterUndoPng, beforePng);
        // 원본 날짜에 쓰는 요청은 없었다 — 읽기뿐이다.
        expect(db.requests.where((r) => r.contains(from)).toSet(),
            {'read $from'});

        _write('inputs/${tag}_before.json', utf8.encode(before));
        _write('inputs/${tag}_after_load.json', utf8.encode(afterLoad));
        _write('inputs/${tag}_after_undo.json', utf8.encode(afterUndo));
        _write('png/${tag}_before.png', beforePng);
        _write('png/${tag}_after_load.png', afterLoadPng);
        _write('png/${tag}_after_undo.png', afterUndoPng);
      });
    }

    testWidgets('원본 날짜의 그림은 빈 날과 다르다 — 견준 것이 빈 그림끼리가 아니다', (tester) async {
      final db = _world();
      final empty = await _render(tester, _day(_tue, const []));
      expect(await _render(tester, db.dayJson(_tue)), isNot(empty));
      expect(await _render(tester, db.dayJson(_lastWed)), isNot(empty));
    });
  });

  group('불러와 만든 날 = 손으로 만든 날', () {
    testWidgets('막 불러온 날은 같은 이름을 손으로 적은 날과 같은 그림이다', (tester) async {
      final loaded = _world();
      await tester.runAsync(() => _load(loaded, TemplateSource.yesterday));

      final byHand = _world();
      await tester.runAsync(() async {
        for (final name in ['근무', '운동', '독서', '장보기']) {
          await byHand.createTodo(name, _wed);
        }
      });

      expect(loaded.names(_wed), ['근무', '운동', '독서', '장보기']);
      expect(byHand.names(_wed), loaded.names(_wed));
      final loadedPng = await _render(tester, loaded.dayJson(_wed));
      final byHandPng = await _render(tester, byHand.dayJson(_wed));
      expect(loadedPng, byHandPng);

      _write('inputs/made_fresh_loaded.json', utf8.encode(loaded.dayJson(_wed)));
      _write('inputs/made_fresh_by_hand.json', utf8.encode(byHand.dayJson(_wed)));
      _write('png/made_fresh_loaded.png', loadedPng);
      _write('png/made_fresh_by_hand.png', byHandPng);
    });

    testWidgets('불러온 뒤 하루를 산 날은 처음부터 손으로 적고 똑같이 산 날과 같은 그림이다',
        (tester) async {
      final loaded = _world();
      await tester.runAsync(() async {
        await _load(loaded, TemplateSource.yesterday);
        await _liveTheDay(loaded);
      });

      final byHand = _world();
      await tester.runAsync(() async {
        // 손으로 적는 사람은 지울 것(장보기)을 처음부터 안 적는다.
        for (final name in ['근무', '운동', '독서']) {
          await byHand.createTodo(name, _wed);
        }
        await _liveTheDay(byHand);
      });

      expect(loaded.names(_wed), ['근무', '운동', '독서', '병원']);
      expect(byHand.names(_wed), loaded.names(_wed));
      final loadedPng = await _render(tester, loaded.dayJson(_wed));
      final byHandPng = await _render(tester, byHand.dayJson(_wed));
      expect(loadedPng, byHandPng);
      // 시간 기록이 그려진 그림이다 — 막 불러온(기록 없는) 날과는 다르다.
      final fresh = _world();
      await tester.runAsync(() => _load(fresh, TemplateSource.yesterday));
      expect(loadedPng, isNot(await _render(tester, fresh.dayJson(_wed))));

      _write('inputs/made_lived_loaded.json', utf8.encode(loaded.dayJson(_wed)));
      _write('inputs/made_lived_by_hand.json', utf8.encode(byHand.dayJson(_wed)));
      _write('png/made_lived_loaded.png', loadedPng);
      _write('png/made_lived_by_hand.png', byHandPng);
    });

    testWidgets('지난주에서 불러온 날도 같다', (tester) async {
      final loaded = _world();
      await tester.runAsync(() => _load(loaded, TemplateSource.lastWeek));

      final byHand = _world();
      await tester.runAsync(() async {
        for (final name in ['회의', '근무']) {
          await byHand.createTodo(name, _wed);
        }
      });

      expect(loaded.names(_wed), ['회의', '근무']);
      expect(await _render(tester, loaded.dayJson(_wed)),
          await _render(tester, byHand.dayJson(_wed)));
    });

    testWidgets('불러온 날의 그림은 원본 날짜의 그림과 다르다 — 완료 표시와 시간 기록은 안 따라온다',
        (tester) async {
      final db = _world();
      await tester.runAsync(() => _load(db, TemplateSource.yesterday));

      expect(db.day(_wed).every((t) => !t.done), isTrue);
      expect(db.day(_wed).every((t) => db.recordsOf(t.id!).isEmpty), isTrue);
      // 날짜만 어제로 바꿔 놓고 그려도(머리글이 같아져도) 어제의 그림과는 다르다.
      final asYesterday = _day(_tue, [
        for (final t in db.day(_wed)) {...t.toMap(), 'date': _tue},
      ]);
      expect(await _render(tester, asYesterday),
          isNot(await _render(tester, db.dayJson(_tue))));
    });
  });
}
