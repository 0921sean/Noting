// 투두 화면의 가져오기 메뉴 · 빈 날 버튼(#44) · 되돌리기 스낵바(#90) 위젯 테스트.
//
// 여기서 보는 것: 세 기능이 문구로 구분되는지, 출처 날짜가 적히는지, 누른 쪽만
// 실행되는지, 진행 중에 잠기는지, 좁은 화면에서 넘치지 않는지, 빈 날 버튼이 하나뿐인지,
// 되돌리기 줄이 알아서 사라지는지. 실제 복사 · 되돌리기 동작은 weekly_template_test ·
// template_flow_test.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:noting/screens/todo_import_menu.dart';

Widget _host(Widget child) => MaterialApp(home: Scaffold(body: child));

const _yesterday = '어제(12/22 화)';
const _lastWeek = '지난주 수요일(12/16)';

void main() {
  group('TodoImportMenu', () {
    Future<List<TodoImportAction>> pumpMenu(WidgetTester tester,
        {bool busy = false}) async {
      final picked = <TodoImportAction>[];
      await tester.pumpWidget(_host(Align(
        alignment: Alignment.topRight,
        child: TodoImportMenu(
          busy: busy,
          yesterdayLabel: _yesterday,
          lastWeekLabel: _lastWeek,
          onSelected: picked.add,
        ),
      )));
      return picked;
    }

    testWidgets('메뉴를 열면 세 기능이 서로 다른 제목으로 보이고, 불러오기에는 출처 날짜가 적힌다',
        (tester) async {
      await pumpMenu(tester);
      await tester.tap(find.byType(TodoImportMenu));
      await tester.pumpAndSettle();

      expect(find.text('밀린 할 일 가져오기'), findsOneWidget);
      expect(find.text('못 끝낸 할 일을 이 날로 옮겨요'), findsOneWidget);
      expect(find.text('어제(12/22 화) 불러오기'), findsOneWidget);
      expect(find.text('지난주 수요일(12/16) 불러오기'), findsOneWidget);
      // 불러오기 둘은 '복사'라고 적는다 — 밀린 할 일('옮겨요')과 갈리는 말이다.
      expect(find.text('그날 할 일을 미완료로 복사해요'), findsNWidgets(2));
    });

    testWidgets('열기만 해서는 아무것도 실행되지 않는다', (tester) async {
      final picked = await pumpMenu(tester);
      await tester.tap(find.byType(TodoImportMenu));
      await tester.pumpAndSettle();

      expect(picked, isEmpty);
    });

    testWidgets('밀린 할 일 가져오기를 고르면 그것만 실행된다', (tester) async {
      final picked = await pumpMenu(tester);
      await tester.tap(find.byType(TodoImportMenu));
      await tester.pumpAndSettle();
      await tester.tap(find.text('밀린 할 일 가져오기'));
      await tester.pumpAndSettle();

      expect(picked, [TodoImportAction.overdue]);
    });

    testWidgets('어제 불러오기를 고르면 그것만 실행된다', (tester) async {
      final picked = await pumpMenu(tester);
      await tester.tap(find.byType(TodoImportMenu));
      await tester.pumpAndSettle();
      await tester.tap(find.text('어제(12/22 화) 불러오기'));
      await tester.pumpAndSettle();

      expect(picked, [TodoImportAction.yesterday]);
    });

    testWidgets('지난주 요일 불러오기를 고르면 그것만 실행된다', (tester) async {
      final picked = await pumpMenu(tester);
      await tester.tap(find.byType(TodoImportMenu));
      await tester.pumpAndSettle();
      await tester.tap(find.text('지난주 수요일(12/16) 불러오기'));
      await tester.pumpAndSettle();

      expect(picked, [TodoImportAction.lastWeek]);
    });

    testWidgets('진행 중에는 스피너가 보이고 메뉴가 열리지 않는다', (tester) async {
      final picked = await pumpMenu(tester, busy: true);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      await tester.tap(find.byType(TodoImportMenu), warnIfMissed: false);
      // 스피너가 계속 돌아서 pumpAndSettle은 끝나지 않는다.
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.text('밀린 할 일 가져오기'), findsNothing);
      expect(find.textContaining('불러오기'), findsNothing);
      expect(picked, isEmpty);
    });

    testWidgets('폭 320 화면에서도 메뉴 항목이 넘치지 않는다 — 날짜가 붙어 길어진 제목까지', (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await pumpMenu(tester);
      await tester.tap(find.byType(TodoImportMenu));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('밀린 할 일 가져오기'), findsOneWidget);
      expect(find.text('어제(12/22 화) 불러오기'), findsOneWidget);
      expect(find.text('지난주 수요일(12/16) 불러오기'), findsOneWidget);
    });
  });

  group('TodoEmptyState', () {
    testWidgets('불러올 날이 있으면 버튼이 보이고 출처 날짜가 적힌다, 누르면 불러온다', (tester) async {
      var taps = 0;
      await tester.pumpWidget(_host(TodoEmptyState(
        sourceLabel: _yesterday,
        busy: false,
        onLoad: () => taps++,
      )));

      expect(find.text('할 일을 추가해봐요'), findsOneWidget);
      await tester.tap(find.text('어제(12/22 화) 할 일 불러오기'));
      expect(taps, 1);
    });

    testWidgets('버튼은 하나뿐이다 — 출처가 어느 쪽이든', (tester) async {
      for (final label in [_yesterday, _lastWeek]) {
        await tester.pumpWidget(_host(TodoEmptyState(
          sourceLabel: label,
          busy: false,
          onLoad: () {},
        )));

        expect(find.byType(TextButton), findsOneWidget, reason: label);
        expect(find.textContaining('불러오기'), findsOneWidget, reason: label);
        expect(find.text('$label 할 일 불러오기'), findsOneWidget);
      }
    });

    testWidgets('불러올 날이 없으면 안내 문구만 보인다', (tester) async {
      await tester.pumpWidget(_host(TodoEmptyState(
        sourceLabel: null,
        busy: false,
        onLoad: () {},
      )));

      expect(find.text('할 일을 추가해봐요'), findsOneWidget);
      expect(find.textContaining('불러오기'), findsNothing);
      expect(find.byType(TextButton), findsNothing);
    });

    testWidgets('진행 중에는 버튼이 눌리지 않는다', (tester) async {
      var taps = 0;
      await tester.pumpWidget(_host(TodoEmptyState(
        sourceLabel: _yesterday,
        busy: true,
        onLoad: () => taps++,
      )));

      await tester.tap(find.text('어제(12/22 화) 할 일 불러오기'),
          warnIfMissed: false);
      expect(taps, 0);
    });

    testWidgets('키보드로 자리가 좁아져도 넘치지 않는다', (tester) async {
      await tester.pumpWidget(_host(Align(
        alignment: Alignment.topCenter,
        child: SizedBox(
          height: 40,
          child: TodoEmptyState(
            sourceLabel: _lastWeek,
            busy: false,
            onLoad: () {},
          ),
        ),
      )));

      expect(tester.takeException(), isNull);
    });

    testWidgets('폭 320 화면에서도 가장 긴 버튼 글이 넘치지 않는다', (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(_host(TodoEmptyState(
        sourceLabel: '지난주 수요일(12/16)',
        busy: false,
        onLoad: () {},
      )));

      expect(tester.takeException(), isNull);
      expect(find.text('지난주 수요일(12/16) 할 일 불러오기'), findsOneWidget);
    });
  });

  group('templateLoadedSnackBar — 되돌리기', () {
    const message = '어제(12/22 화)에서 3개 불러왔어요';

    Future<List<int>> showIt(WidgetTester tester) async {
      final undone = <int>[];
      await tester.pumpWidget(_host(Builder(
        builder: (context) => TextButton(
          onPressed: () => ScaffoldMessenger.of(context).showSnackBar(
            templateLoadedSnackBar(
              message: message,
              onUndo: () => undone.add(undone.length + 1),
            ),
          ),
          child: const Text('열기'),
        ),
      )));
      await tester.tap(find.text('열기'));
      await tester.pumpAndSettle();
      return undone;
    }

    testWidgets('무엇을 불러왔는지와 되돌리기가 같이 보인다', (tester) async {
      final undone = await showIt(tester);

      expect(find.text(message), findsOneWidget);
      expect(find.text('되돌리기'), findsOneWidget);
      expect(undone, isEmpty, reason: '보이기만 해서는 되돌리지 않는다');
    });

    testWidgets('되돌리기를 누르면 한 번만 실행되고 줄이 닫힌다', (tester) async {
      final undone = await showIt(tester);

      await tester.tap(find.text('되돌리기'));
      await tester.pumpAndSettle();

      expect(undone, [1]);
      expect(find.text(message), findsNothing);
      expect(find.text('되돌리기'), findsNothing);
    });

    testWidgets('안 누르면 정해진 시간 뒤에 알아서 사라진다', (tester) async {
      final undone = await showIt(tester);

      // 사라지기 직전까지는 떠 있다.
      await tester.pump(kTemplateUndoWindow - const Duration(seconds: 1));
      expect(find.text('되돌리기'), findsOneWidget);

      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();

      expect(find.text(message), findsNothing);
      expect(find.text('되돌리기'), findsNothing);
      expect(undone, isEmpty, reason: '사라지는 것이 되돌리기를 부르지 않는다');
    });

    test('액션이 달렸어도 누를 때까지 붙어 있는 스낵바가 아니다', () {
      // 이 Flutter에서는 액션이 달리면 기본이 "안 사라짐"이다. persist를 빼먹으면
      // 위의 '알아서 사라진다'와 함께 여기서도 걸린다.
      final bar = templateLoadedSnackBar(message: message, onUndo: () {});

      expect(bar.persist, isFalse);
      expect(bar.duration, kTemplateUndoWindow);
      expect(bar.action?.label, '되돌리기');
      expect(bar.behavior, SnackBarBehavior.floating);
    });

    test('되돌릴 시간은 다른 스낵바(2초)보다 길고, 한없이 길지 않다', () {
      expect(kTemplateUndoWindow, greaterThan(const Duration(seconds: 2)));
      expect(kTemplateUndoWindow, lessThanOrEqualTo(const Duration(seconds: 10)));
    });
  });
}
