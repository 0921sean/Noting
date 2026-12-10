// 투두 화면의 가져오기 메뉴·빈 날 버튼(#44) 위젯 테스트.
//
// 여기서 보는 것: 두 기능이 문구로 구분되는지, 누른 쪽만 실행되는지, 진행 중에
// 잠기는지, 좁은 화면에서 넘치지 않는지. 실제 복사 동작은 weekly_template_test.

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:noting/screens/todo_import_menu.dart';

Widget _host(Widget child) => MaterialApp(home: Scaffold(body: child));

void main() {
  group('TodoImportMenu', () {
    Future<List<TodoImportAction>> pumpMenu(WidgetTester tester,
        {bool busy = false}) async {
      final picked = <TodoImportAction>[];
      await tester.pumpWidget(_host(Align(
        alignment: Alignment.topRight,
        child: TodoImportMenu(
          busy: busy,
          lastWeekLabel: '지난주 목요일',
          onSelected: picked.add,
        ),
      )));
      return picked;
    }

    testWidgets('메뉴를 열면 두 기능이 서로 다른 제목과 설명으로 보인다', (tester) async {
      await pumpMenu(tester);
      await tester.tap(find.byType(TodoImportMenu));
      await tester.pumpAndSettle();

      expect(find.text('밀린 할 일 가져오기'), findsOneWidget);
      expect(find.text('못 끝낸 할 일을 이 날로 옮겨요'), findsOneWidget);
      expect(find.text('지난주 목요일 불러오기'), findsOneWidget);
      expect(find.text('그날 할 일을 미완료로 복사해요'), findsOneWidget);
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

    testWidgets('지난주 요일 불러오기를 고르면 그것만 실행된다', (tester) async {
      final picked = await pumpMenu(tester);
      await tester.tap(find.byType(TodoImportMenu));
      await tester.pumpAndSettle();
      await tester.tap(find.text('지난주 목요일 불러오기'));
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
      expect(find.text('지난주 목요일 불러오기'), findsNothing);
      expect(picked, isEmpty);
    });

    testWidgets('폭 320 화면에서도 메뉴 항목이 넘치지 않는다', (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await pumpMenu(tester);
      await tester.tap(find.byType(TodoImportMenu));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('밀린 할 일 가져오기'), findsOneWidget);
      expect(find.text('지난주 목요일 불러오기'), findsOneWidget);
    });
  });

  group('TodoEmptyState', () {
    testWidgets('지난주 그 요일에 할 일이 있으면 버튼이 보이고, 누르면 불러온다', (tester) async {
      var taps = 0;
      await tester.pumpWidget(_host(TodoEmptyState(
        lastWeekLabel: '지난주 목요일',
        busy: false,
        onLoadLastWeek: () => taps++,
      )));

      expect(find.text('할 일을 추가해봐요'), findsOneWidget);
      await tester.tap(find.text('지난주 목요일 할 일 불러오기'));
      expect(taps, 1);
    });

    testWidgets('지난주 그 요일이 비어 있었으면 안내 문구만 보인다', (tester) async {
      await tester.pumpWidget(_host(TodoEmptyState(
        lastWeekLabel: null,
        busy: false,
        onLoadLastWeek: () {},
      )));

      expect(find.text('할 일을 추가해봐요'), findsOneWidget);
      expect(find.textContaining('불러오기'), findsNothing);
    });

    testWidgets('진행 중에는 버튼이 눌리지 않는다', (tester) async {
      var taps = 0;
      await tester.pumpWidget(_host(TodoEmptyState(
        lastWeekLabel: '지난주 목요일',
        busy: true,
        onLoadLastWeek: () => taps++,
      )));

      await tester.tap(find.text('지난주 목요일 할 일 불러오기'),
          warnIfMissed: false);
      expect(taps, 0);
    });

    testWidgets('키보드로 자리가 좁아져도 넘치지 않는다', (tester) async {
      await tester.pumpWidget(_host(Align(
        alignment: Alignment.topCenter,
        child: SizedBox(
          height: 40,
          child: TodoEmptyState(
            lastWeekLabel: '지난주 목요일',
            busy: false,
            onLoadLastWeek: () {},
          ),
        ),
      )));

      expect(tester.takeException(), isNull);
    });
  });
}
