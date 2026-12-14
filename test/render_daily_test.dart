// 하루 플래너 이미지 도구(tool/render_daily)의 테스트.
//
// 실제 그림(글꼴까지 같은 것)은 scripts/render_daily.sh 로만 나온다 — `flutter test`는 글자를
// 네모로 그리기 때문이다. 여기서는 그림과 무관하게 확인할 수 있는 것만 본다:
// 입력을 앱과 같은 순서로 세우는지, 공유 버튼이 찍는 영역을 찾는지, 스토리 배치 계산이 맞는지.

import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:noting/models/time_record.dart';
import 'package:noting/models/todo.dart';
import 'package:noting/screens/planner_screen.dart';

import '../tool/render_daily/capture.dart';
import '../tool/render_daily/day_data.dart';
import '../tool/render_daily/font_coverage.dart';
import '../tool/render_daily/story_layout.dart';

Map<String, dynamic> _todo(int id, String text,
        {int order = 0,
        int created = 0,
        int done = 0,
        String date = '2026-12-13'}) =>
    {
      'id': id,
      'text': text,
      'date': date,
      'done': done,
      'created_at': created,
      'order_index': order,
      'start_time': null,
      'end_time': null,
    };

Map<String, dynamic> _record(int id, int todoId, String start, String? end) =>
    {'id': id, 'todo_id': todoId, 'start_time': start, 'end_time': end};

String _json(List<Map<String, dynamic>> todos,
        [List<Map<String, dynamic>> records = const [],
        String date = '2026-12-13']) =>
    jsonEncode({'date': date, 'todos': todos, 'time_records': records});

void main() {
  group('DayData — 입력을 앱과 같은 순서로', () {
    test('order_index → created_at → id 순으로 세운다', () {
      final day = DayData.fromJson(_json([
        _todo(5, '셋째', order: 2, created: 10),
        _todo(9, '둘째(늦게 만든 것)', order: 1, created: 200),
        _todo(7, '첫째', order: 0, created: 999),
        _todo(8, '둘째(먼저 만든 것)', order: 1, created: 100),
        _todo(4, '넷째(id 작은 것)', order: 3, created: 50),
        _todo(6, '넷째(id 큰 것)', order: 3, created: 50),
      ]));
      expect(day.todos.map((t) => t.id), [7, 8, 9, 5, 4, 6]);
      expect(day.date, DateTime(2026, 12, 13));
    });

    test('시간 기록을 할 일별로 묶고 시작 시각순으로 세운다', () {
      final day = DayData.fromJson(_json([
        _todo(1, '공부'),
        _todo(2, '운동', order: 1),
      ], [
        _record(30, 1, '14:00', '15:00'),
        _record(31, 2, '07:00', '08:00'),
        _record(32, 1, '09:10', '09:50'),
      ]));
      expect(day.timeRecords[1]!.map((r) => r.startTime), ['09:10', '14:00']);
      expect(day.timeRecords[2]!.single.endTime, '08:00');
    });

    test('완료 여부는 앱의 fromMap이 읽는 대로다 (1 = 완료)', () {
      final day = DayData.fromJson(_json([
        _todo(1, '끝낸 일', done: 1),
        _todo(2, '남은 일', order: 1),
      ]));
      expect(day.todos.map((t) => t.done), [true, false]);
    });

    test('다른 날짜의 할 일이 섞여 있으면 그리지 않고 멈춘다', () {
      expect(
        () => DayData.fromJson(_json([_todo(1, '어제 일', date: '2026-12-12')])),
        throwsFormatException,
      );
    });

    test('이 날짜에 없는 할 일을 가리키는 시간 기록은 거부한다', () {
      expect(
        () => DayData.fromJson(
            _json([_todo(1, '공부')], [_record(9, 77, '10:00', '11:00')])),
        throwsFormatException,
      );
    });

    test('날짜는 YYYY-MM-DD만, 없는 날짜는 거부', () {
      expect(parseDay('2026-12-13'), DateTime(2026, 12, 13));
      for (final bad in ['2026-2-3', '20261213', '2026-02-31', '2026-13-01', '']) {
        expect(() => parseDay(bad), throwsFormatException, reason: bad);
      }
    });

    test('파일 이름은 앱 공유 파일과 같은 꼴', () {
      expect(plannerFileStem(DateTime(2026, 12, 13)), 'planner_20261213');
      expect(plannerFileStem(DateTime(2027, 1, 5)), 'planner_20270105');
    });

    test('참고 문구 — 빈 날, 12개 초과, 끝나지 않은 기록, 기록 없는 날', () {
      expect(DayData.fromJson(_json([])).notes,
          [contains('할 일이 없다'), contains('시간 기록이 없다')]);

      final many = DayData.fromJson(_json([
        for (var i = 0; i < 13; i++) _todo(i + 1, '할 일 $i', order: i),
      ], [
        _record(5, 1, '21:00', '22:00'),
      ]));
      expect(many.notes.single, contains('13개'));

      final noRecords = DayData.fromJson(_json([_todo(1, '공부')]));
      expect(noRecords.notes.single, contains('시간 기록이 없다'));

      final open = DayData.fromJson(
          _json([_todo(1, '공부')], [_record(5, 1, '21:00', null)]));
      expect(open.notes.single, contains('1건'));

      final plain = DayData.fromJson(
          _json([_todo(1, '공부')], [_record(5, 1, '21:00', '22:00')]));
      expect(plain.notes, isEmpty);
    });
  });

  group('공유 영역 찾기 — 앱 공유 버튼과 같은 RepaintBoundary', () {
    Future<void> pumpPlanner(WidgetTester tester) => tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(useMaterial3: true),
            home: PlannerScreen(
              date: DateTime(2026, 12, 13),
              todos: [
                Todo(
                    id: 1,
                    text: '공부',
                    date: '2026-12-13',
                    createdAt: DateTime(2026, 12, 13)),
              ],
              timeRecords: const {
                1: [TimeRecord(todoId: 1, startTime: '09:00', endTime: '10:30')],
              },
            ),
          ),
        );

    testWidgets('찾은 영역을 앱과 같은 배율로 찍으면 1125×2001', (tester) async {
      await pumpPlanner(tester);
      final boundary =
          findPlannerBoundary(tester.element(find.byType(MaterialApp)));
      expect(boundary.size, const Size(375, 667));

      late ui.Image image;
      await tester.runAsync(() async => image = await captureLikeApp(boundary));
      expect([image.width, image.height], [1125, 2001]);
    });

    testWidgets('내용 테두리 — 날짜 줄 위부터 시간표 끝까지', (tester) async {
      await pumpPlanner(tester);
      final boundary =
          findPlannerBoundary(tester.element(find.byType(MaterialApp)));
      final content = measureContent(boundary);
      // 플래너의 여백에서 나오는 값: 왼쪽 28+22, 위 35+17, 오른쪽 375-28-22, 아래 667-52-55.
      // (#57 앱 이름은 보라 카드 안 날짜 줄 오른쪽이라 테두리를 바꾸지 않는다.)
      // 이 숫자가 달라지면 플래너 배치가 바뀐 것이다(출력 불변 규칙 — 의도한 변경인지 볼 것).
      expect(content.left, moreOrLessEquals(50, epsilon: 0.01));
      expect(content.top, moreOrLessEquals(52, epsilon: 0.01));
      expect(content.right, moreOrLessEquals(325, epsilon: 0.01));
      expect(content.bottom, moreOrLessEquals(560, epsilon: 0.01));
    });

    testWidgets('PlannerScreen이 없으면 알려 준다', (tester) async {
      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      expect(
        () => findPlannerBoundary(tester.element(find.byType(MaterialApp))),
        throwsStateError,
      );
    });
  });

  group('스토리 배치 계산', () {
    const image = Size(1125, 2001);
    // 위 테스트에서 잰 내용 테두리 × 3.
    const content = Rect.fromLTRB(150, 156, 975, 1680);
    final canvas = Offset.zero & kStoryCanvas;

    bool inside(Rect inner, Rect outer) =>
        inner.left >= outer.left - 1e-6 &&
        inner.top >= outer.top - 1e-6 &&
        inner.right <= outer.right + 1e-6 &&
        inner.bottom <= outer.bottom + 1e-6;

    test('그대로 맞추기 — 자르지 않고 높이를 꽉 채운다', () {
      final r = fitContain(image, kStoryCanvas);
      expect(inside(r, canvas), isTrue);
      expect(r.height, moreOrLessEquals(1920, epsilon: 1e-6));
      expect(r.width / r.height,
          moreOrLessEquals(image.width / image.height, epsilon: 1e-9));
      // 1125×2001은 9:16보다 아주 조금 좁다 — 좌우에 0.3px씩 남는다.
      expect(r.left, greaterThan(0));
      expect(r.left, lessThan(0.5));
      expect(r.left, moreOrLessEquals(1080 - r.right, epsilon: 1e-6));
    });

    test('스토리용 틀 — 내용과 앱 이름이 안전영역 안, 그림은 캔버스 안', () {
      final l = frameLayout(
        imageSize: image,
        content: content,
        wordmarkGap: 24,
        wordmarkHeight: 66,
      );
      expect(inside(l.image, canvas), isTrue, reason: '원본이 잘리면 안 된다');
      final contentTop = l.image.top + content.top * l.scale;
      final contentBottom = l.image.top + content.bottom * l.scale;
      expect(contentTop, moreOrLessEquals(kStorySafeTop, epsilon: 1e-6));
      expect(contentBottom, lessThan(l.wordmark.top));
      expect(l.wordmark.bottom,
          moreOrLessEquals(kStorySafeBottom, epsilon: 1e-6));
      // 앱 이름은 연보라 카드의 아래 여백(원본 y 1680~1845) 안에 놓인다.
      expect((l.wordmark.bottom - l.image.top) / l.scale, lessThan(1845));
      // 좌우 가운데.
      expect(l.image.center.dx, moreOrLessEquals(540, epsilon: 1e-6));
      expect(l.wordmark.center.dx, moreOrLessEquals(540, epsilon: 1e-6));
      expect(l.scale, moreOrLessEquals(1330 / 1614, epsilon: 1e-9));
    });

    test('스토리용 틀 — 내용이 그림 맨 아래까지 차 있어도 캔버스 밖으로 안 나간다', () {
      final l = frameLayout(
        imageSize: const Size(1000, 4000),
        content: const Rect.fromLTRB(0, 3000, 1000, 3100),
        wordmarkGap: 10,
        wordmarkHeight: 40,
      );
      expect(inside(l.image, canvas), isTrue);
    });
  });

  group('글꼴 파일의 글자 목록 읽기', () {
    test('형식 4 — 범위, 범위 밖, 빈 글리프', () {
      final c = FontCoverage.tryParse(_fontWithFormat4())!;
      expect(c.has(0x41), isTrue); // A
      expect(c.has(0x5a), isTrue); // Z
      expect(c.has(0x61), isFalse); // a — 어느 범위에도 없다
      expect(c.has(0x31), isTrue); // 1 — 글리프 배열을 거치는 범위
      expect(c.has(0x32), isFalse); // 2 — 범위 안이지만 글리프 0(없음)
      expect(c.has(0x1f600), isFalse);
    });

    test('형식 12 — 기본 다국어 평면 밖의 글자', () {
      final c = FontCoverage.tryParse(_fontWithFormat12())!;
      expect(c.has(0xac00), isTrue); // 가
      expect(c.has(0xd7a3), isTrue); // 힣
      expect(c.has(0x1f600), isTrue);
      expect(c.has(0x1f601), isFalse);
    });

    test('없는 글자만, 처음 나온 순서로, 공백·변형 선택자는 빼고', () {
      final c = FontCoverage.tryParse(_fontWithFormat4())!;
      expect(c.missingIn('AB a\u{1f600}️ a\nZ'), ['a', '\u{1f600}']);
      expect(c.missingIn('ABC XYZ'), isEmpty);
    });

    test('빈 파일·잘린 파일은 null (CI의 빈 글꼴 파일)', () {
      expect(FontCoverage.tryParse(Uint8List(0)), isNull);
      expect(FontCoverage.tryParse(Uint8List(40)), isNull);
      final cut = _fontWithFormat4();
      expect(FontCoverage.tryParse(Uint8List.sublistView(cut, 0, cut.length - 6)),
          isNull);
    });
  });
}

// ── 테스트용 최소 글꼴 파일: 표 목록에 cmap 하나만 있는 sfnt ──────────────────

Uint8List _sfnt(List<int> cmapSubtable) {
  final b = BytesBuilder();
  void u16(int v) => b.add([(v >> 8) & 0xff, v & 0xff]);
  void u32(int v) => b.add([(v >> 24) & 0xff, (v >> 16) & 0xff, (v >> 8) & 0xff, v & 0xff]);
  // 머리말(12) + 표 기록 1개(16) = 28바이트 뒤에 cmap.
  u32(0x00010000);
  u16(1);
  u16(0);
  u16(0);
  u16(0);
  b.add('cmap'.codeUnits);
  u32(0);
  u32(28);
  u32(12 + cmapSubtable.length);
  // cmap 머리말: version, 하위 표 1개 → (platform 3, encoding 10, offset 12)
  u16(0);
  u16(1);
  u16(3);
  u16(10);
  u32(12);
  b.add(cmapSubtable);
  return b.toBytes();
}

List<int> _u16s(List<int> values) =>
    [for (final v in values) ...[(v >> 8) & 0xff, v & 0xff]];
List<int> _u32s(List<int> values) => [
      for (final v in values) ...[
        (v >> 24) & 0xff,
        (v >> 16) & 0xff,
        (v >> 8) & 0xff,
        v & 0xff
      ]
    ];

/// 범위 셋: '1'~'2'(글리프 배열 경유, '2'는 글리프 0) / 'A'~'Z'(delta) / 끝 표시 0xFFFF.
Uint8List _fontWithFormat4() {
  const segCount = 3;
  return _sfnt(_u16s([
    4, 0, 0, segCount * 2, 0, 0, 0, // format, length, language, segCountX2, 검색용 3개
    0x32, 0x5a, 0xffff, // endCode
    0, // reservedPad
    0x31, 0x41, 0xffff, // startCode
    0, 0x10000 - 0x41 + 1, 1, // idDelta ('A' → 글리프 1)
    6, 0, 0, // idRangeOffset: 첫 범위는 이 칸에서 6바이트 뒤(= 글리프 배열 시작)
    30, 0, // glyphIdArray: '1' → 30, '2' → 0
  ]));
}

/// 그룹 둘: 가~힣, U+1F600 하나.
Uint8List _fontWithFormat12() => _sfnt([
      ..._u16s([12, 0]),
      ..._u32s([16 + 2 * 12, 0, 2]), // length, language, numGroups
      ..._u32s([0xac00, 0xd7a3, 1]),
      ..._u32s([0x1f600, 0x1f600, 20000]),
    ]);
