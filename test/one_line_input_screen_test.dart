// 한 줄 입력 화면(#65) 위젯 테스트.
//
// 여기서 보는 것: 확인 전에는 아무것도 저장되지 않는지, 애매한 시각이 남아 있으면 저장이
// 잠기는지, 미리보기에서 고친 내용이 그대로 저장되는지. 문장을 읽는 규칙은
// one_line_parser_test, 겹침·저장은 one_line_plan_test.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:noting/feature_flags.dart';
import 'package:noting/models/time_record.dart';
import 'package:noting/models/todo.dart';
import 'package:noting/screens/one_line_input_screen.dart';
import 'package:noting/utils/one_line_plan.dart';
import 'package:noting/utils/one_line_save.dart';

const _notClosed = Object();

class _Host {
  /// onSave로 넘어온 계획들. 비어 있으면 저장이 한 번도 일어나지 않은 것.
  final saved = <OneLineSavePlan>[];

  /// 화면이 닫히며 돌려준 값. 아직 열려 있으면 [_notClosed].
  Object? closedWith = _notClosed;

  Future<OneLineSaveResult> Function(OneLineSavePlan plan)? saver;

  Future<OneLineSaveResult> _onSave(OneLineSavePlan plan) {
    saved.add(plan);
    final custom = saver;
    if (custom != null) return custom(plan);
    return Future.value(OneLineSaveResult(
      todos: const [],
      createdCount: plan.todos.length,
      recordCount: plan.blockCount,
    ));
  }

  List<String> get savedLines => [
        for (final t in saved.last.todos)
          t.blocks.isEmpty ? t.name : '${t.name} ${t.blocks.join(' ')}'
      ];
}

Todo _todo(String text, int id) => Todo(
      id: id,
      text: text,
      date: '2026-12-14',
      createdAt: DateTime.fromMillisecondsSinceEpoch(id),
      orderIndex: id,
    );

Future<_Host> _open(
  WidgetTester tester, {
  String text = '',
  bool preview = false,
  List<Todo> todos = const [],
  Map<int, List<TimeRecord>> records = const {},
  Future<OneLineExisting> Function()? refreshExisting,
  Size size = const Size(360, 780),
}) async {
  tester.view.physicalSize = size * 3;
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);

  final host = _Host();
  await tester.pumpWidget(MaterialApp(
    home: Builder(
      builder: (context) => Scaffold(
        body: Center(
          child: TextButton(
            onPressed: () async {
              host.closedWith =
                  await Navigator.of(context).push<OneLineSaveResult>(
                MaterialPageRoute(
                  builder: (_) => OneLineInputScreen(
                    date: DateTime(2026, 12, 14),
                    existingTodos: todos,
                    existingRecords: records,
                    refreshExisting: refreshExisting,
                    onSave: host._onSave,
                    initialText: text,
                    previewOnOpen: preview,
                  ),
                ),
              );
            },
            child: const Text('열기'),
          ),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('열기'));
  await tester.pumpAndSettle();
  return host;
}

const _input = ValueKey('one-line-input');
const _previewButton = ValueKey('one-line-preview-button');
const _saveButton = ValueKey('one-line-save-button');

bool _enabled(WidgetTester tester, Key key) =>
    tester.widget<FilledButton>(find.byKey(key)).onPressed != null;

String _status(WidgetTester tester) => tester
    .widget<Text>(find.byKey(const ValueKey('one-line-status')))
    .data!;

void main() {
  test('기능 플래그는 기본으로 꺼져 있다', () {
    // 켜려면 빌드할 때 --dart-define=NOTING_ONE_LINE_INPUT=true 를 넘겨야 한다.
    expect(kOneLineInputEnabled, isFalse);
  });

  group('확인 없이 저장하지 않는다', () {
    testWidgets('문장을 적고 미리보기를 열어도 저장은 일어나지 않는다', (tester) async {
      final host = await _open(tester);
      expect(_enabled(tester, _previewButton), isFalse); // 빈 문장

      await tester.enterText(find.byKey(_input), '8시~7시반 근무, 12~1시 헬스');
      await tester.pump();
      await tester.tap(find.byKey(_previewButton));
      await tester.pumpAndSettle();

      // 근무가 헬스 앞뒤 두 블록으로 보인다.
      expect(find.text('근무'), findsOneWidget);
      expect(find.text('08:00 ~ 12:00'), findsOneWidget);
      expect(find.text('13:00 ~ 19:30'), findsOneWidget);
      expect(find.text('헬스'), findsOneWidget);
      expect(find.text('12:00 ~ 13:00'), findsOneWidget);
      expect(find.text('헬스와 겹치는 12:00~13:00 구간은 뺐어요'), findsOneWidget);
      expect(_status(tester), '할 일 2개 · 시간 블록 3개');

      expect(host.saved, isEmpty);
      expect(host.closedWith, _notClosed);
    });

    testWidgets('풀 것이 없는 문장이면 미리보기로 넘어가지 않고 알린다', (tester) async {
      await _open(tester);
      await tester.enterText(find.byKey(_input), ', ,');
      await tester.pump();
      await tester.tap(find.byKey(_previewButton));
      await tester.pump();
      expect(find.text('기록할 내용을 찾지 못했어요'), findsOneWidget);
      expect(find.byKey(_saveButton), findsNothing);
    });

    testWidgets('미리보기에서 뒤로 가면 문장으로 돌아가고, 한 번 더 가면 저장 없이 닫힌다', (tester) async {
      final host = await _open(tester, text: '8~17 근무', preview: true);
      expect(find.byKey(_saveButton), findsOneWidget);

      await tester.tap(find.byIcon(Icons.arrow_back_ios_new));
      await tester.pumpAndSettle();
      expect(find.byKey(_input), findsOneWidget);
      expect(tester.widget<TextField>(find.byKey(_input)).controller!.text,
          '8~17 근무');

      await tester.tap(find.byIcon(Icons.arrow_back_ios_new));
      await tester.pumpAndSettle();
      expect(host.closedWith, isNull);
      expect(host.saved, isEmpty);
    });

    testWidgets('저장을 눌러야 저장되고, 미리보기에 보인 블록이 그대로 넘어간다', (tester) async {
      final host =
          await _open(tester, text: '8시~7시반 근무, 12~1시 헬스', preview: true);
      await tester.tap(find.byKey(_saveButton));
      await tester.pumpAndSettle();

      expect(host.saved, hasLength(1));
      expect(host.savedLines,
          ['근무 08:00~12:00 13:00~19:30', '헬스 12:00~13:00']);
      expect(host.closedWith, isA<OneLineSaveResult>());
    });

    testWidgets('저장 중에 한 번 더 눌러도 한 번만 저장한다', (tester) async {
      final host = await _open(tester, text: '8~17 근무', preview: true);
      host.saver = (_) => Future.delayed(
          const Duration(milliseconds: 300),
          () => const OneLineSaveResult(
              todos: [], createdCount: 1, recordCount: 1));

      await tester.tap(find.byKey(_saveButton));
      await tester.pump();
      await tester.tap(find.byKey(_saveButton), warnIfMissed: false);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();

      expect(host.saved, hasLength(1));
    });
  });

  group('오전/오후가 애매하면 고르기 전에는 저장할 수 없다', () {
    testWidgets('애매하다고 표시하고 저장을 잠근다 — 고르면 풀린다', (tester) async {
      final host = await _open(tester,
          text: '8시~7시반 근무, 12~1시 헬스, 9~10시 편집', preview: true);

      expect(find.text('"9~10시" — 오전인지 오후인지 골라주세요'), findsOneWidget);
      expect(find.text('오전 09:00~10:00'), findsOneWidget);
      expect(find.text('오후 21:00~22:00'), findsOneWidget);
      expect(_status(tester), '시각을 정해야 하는 곳이 1개 남았어요');
      expect(_enabled(tester, _saveButton), isFalse);

      // 잠긴 버튼을 눌러도 저장되지 않는다.
      await tester.tap(find.byKey(_saveButton), warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(host.saved, isEmpty);

      // 세 번째 항목은 화면 아래로 밀려 있다 — 굴려서 보이게 한 뒤 누른다.
      await tester.ensureVisible(find.text('오후 21:00~22:00'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('오후 21:00~22:00'));
      await tester.pumpAndSettle();
      expect(find.text('21:00 ~ 22:00'), findsOneWidget);
      expect(_enabled(tester, _saveButton), isTrue);

      await tester.tap(find.byKey(_saveButton));
      await tester.pumpAndSettle();
      expect(host.savedLines, [
        '근무 08:00~12:00 13:00~19:30',
        '헬스 12:00~13:00',
        '편집 21:00~22:00',
      ]);
    });

    testWidgets('고르지 않은 쪽(오전)은 저장되지 않는다 — 오전을 고르면 근무가 그만큼 잘린다',
        (tester) async {
      final host =
          await _open(tester, text: '8~17 근무, 9~10시 편집', preview: true);
      await tester.tap(find.text('오전 09:00~10:00'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(_saveButton));
      await tester.pumpAndSettle();

      expect(host.savedLines,
          ['근무 08:00~09:00 10:00~17:00', '편집 09:00~10:00']);
    });

    testWidgets('시각이 하나뿐인 항목도 저장을 잠근다 — 시각을 빼면 할 일로만 들어간다', (tester) async {
      final host =
          await _open(tester, text: '12~13 헬스, 17시 퇴근', preview: true);
      expect(find.text('"17시" — 시각이 하나뿐이에요. 시작과 끝을 골라주세요'), findsOneWidget);
      expect(_enabled(tester, _saveButton), isFalse);

      await tester.tap(find.byKey(const ValueKey('drop-time-1-0')));
      await tester.pumpAndSettle();
      expect(find.text('시각 없이 할 일만 추가해요'), findsOneWidget);
      await tester.tap(find.byKey(_saveButton));
      await tester.pumpAndSettle();

      expect(host.savedLines, ['헬스 12:00~13:00', '퇴근']);
    });

    testWidgets('자정을 넘기는 구간은 끝이 이르다고 알리고 저장을 잠근다', (tester) async {
      await _open(tester, text: '23~1시 게임', preview: true);
      expect(find.text('"23~1시" — 끝이 시작보다 일러요. 시각을 다시 골라주세요'), findsOneWidget);
      expect(_enabled(tester, _saveButton), isFalse);
    });
  });

  group('미리보기에서 고치기', () {
    testWidgets('항목을 빼면 그 항목은 저장되지 않고, 잘렸던 쪽이 도로 이어진다', (tester) async {
      final host =
          await _open(tester, text: '8~17 근무, 12~13 헬스', preview: true);
      await tester.tap(find.byKey(const ValueKey('remove-item-1')));
      await tester.pumpAndSettle();

      expect(find.text('헬스'), findsNothing);
      expect(find.text('08:00 ~ 17:00'), findsOneWidget);
      await tester.tap(find.byKey(_saveButton));
      await tester.pumpAndSettle();
      expect(host.savedLines, ['근무 08:00~17:00']);
    });

    testWidgets('이름을 고치면 고친 이름으로 저장된다', (tester) async {
      final host = await _open(tester, text: '8~17 근무', preview: true);
      await tester.tap(find.byKey(const ValueKey('item-name-0')));
      await tester.pumpAndSettle();
      await tester.enterText(
          find.byKey(const ValueKey('one-line-rename-field')), '회사 근무');
      await tester.tap(find.text('확인'));
      await tester.pumpAndSettle();

      expect(find.text('회사 근무'), findsOneWidget);
      await tester.tap(find.byKey(_saveButton));
      await tester.pumpAndSettle();
      expect(host.savedLines, ['회사 근무 08:00~17:00']);
    });

    testWidgets('이름을 못 찾은 항목은 이름을 적기 전에는 저장할 수 없다', (tester) async {
      await _open(tester, text: '8~17', preview: true);
      expect(find.text('이름을 적어주세요'), findsOneWidget);
      expect(_status(tester), '이름 없는 항목이 있어요');
      expect(_enabled(tester, _saveButton), isFalse);
    });

    testWidgets('시각 선택기로 구간을 다시 고를 수 있다', (tester) async {
      final host = await _open(tester, text: '8~17 근무', preview: true);
      await tester.tap(find.text('08:00 ~ 17:00'));
      await tester.pumpAndSettle();
      // 선택기는 지금 구간(08:00, 17:00)을 처음 값으로 연다 — 그대로 확인하면 그대로다.
      expect(find.text('시작 시간'), findsOneWidget);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(find.text('종료 시간'), findsOneWidget);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(_saveButton));
      await tester.pumpAndSettle();
      expect(host.savedLines, ['근무 08:00~17:00']);
    });

    testWidgets('문장 고치기를 누르면 적은 문장이 그대로 남아 있다', (tester) async {
      await _open(tester, text: '8~17 근무', preview: true);
      await tester.tap(find.byKey(const ValueKey('one-line-edit-sentence')));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(find.byKey(_input)).controller!.text,
          '8~17 근무');
    });
  });

  group('이미 있는 할 일·기록', () {
    testWidgets('더 긴 기존 기록과 겹치면 알리기만 하고 기존 기록은 계획에 없다', (tester) async {
      final host = await _open(
        tester,
        text: '12~1시 헬스',
        preview: true,
        todos: [_todo('근무', 1)],
        records: {
          1: [const TimeRecord(id: 9, todoId: 1, startTime: '08:00', endTime: '17:00')],
        },
      );
      expect(find.text('이미 기록된 근무 08:00~17:00 기록과 겹쳐요 — 기존 기록은 그대로 둬요'),
          findsOneWidget);
      await tester.tap(find.byKey(_saveButton));
      await tester.pumpAndSettle();
      expect(host.savedLines, ['헬스 12:00~13:00']);
    });

    testWidgets('같은 문장을 다시 넣으면 새로 기록할 것이 없다고 하고 저장을 잠근다', (tester) async {
      await _open(
        tester,
        text: '8~17 근무',
        preview: true,
        todos: [_todo('근무', 1)],
        records: {
          1: [const TimeRecord(id: 9, todoId: 1, startTime: '08:00', endTime: '17:00')],
        },
      );
      expect(find.text('있는 할 일에 추가'), findsOneWidget);
      expect(_status(tester), '새로 기록할 것이 없어요');
      expect(_enabled(tester, _saveButton), isFalse);
    });

    testWidgets('진행 중인 타이머(끝 시각 없는 기록)는 겹침 계산에 넣지 않는다', (tester) async {
      final host = await _open(
        tester,
        text: '8~17 근무',
        preview: true,
        todos: [_todo('독서', 1)],
        records: {
          1: [const TimeRecord(id: 9, todoId: 1, startTime: '09:00')],
        },
      );
      await tester.tap(find.byKey(_saveButton));
      await tester.pumpAndSettle();
      expect(host.savedLines, ['근무 08:00~17:00']);
    });
  });

  group('열 때 서버에서 새로 읽은 기록', () {
    final workRecord = {
      1: [const TimeRecord(id: 9, todoId: 1, startTime: '08:00', endTime: '17:00')],
    };

    testWidgets('화면이 모르던 기록이 서버에 있으면 그 기록으로 겹침을 판정한다', (tester) async {
      // 투두 화면은 이 날짜가 비어 있다고 알고 있다. 그 사이 다른 경로로 근무가 들어갔다.
      await _open(
        tester,
        text: '8~17 근무',
        preview: true,
        refreshExisting: () async =>
            (todos: [_todo('근무', 1)], records: workRecord),
      );
      expect(_status(tester), '새로 기록할 것이 없어요');
      expect(_enabled(tester, _saveButton), isFalse);
    });

    testWidgets('새로 읽기에 실패하면 넘겨받은 값으로 계속한다', (tester) async {
      await _open(
        tester,
        text: '12~1시 헬스',
        preview: true,
        todos: [_todo('근무', 1)],
        records: workRecord,
        refreshExisting: () async => throw StateError('network down'),
      );
      expect(find.text('이미 기록된 근무 08:00~17:00 기록과 겹쳐요 — 기존 기록은 그대로 둬요'),
          findsOneWidget);
      expect(_enabled(tester, _saveButton), isTrue);
    });
  });

  group('저장 실패', () {
    testWidgets('실패하면 화면에 남아 알리고, 다시 누르면 다시 저장한다', (tester) async {
      final host = await _open(tester, text: '8~17 근무', preview: true);
      var fail = true;
      host.saver = (plan) async {
        if (fail) throw StateError('network down');
        return const OneLineSaveResult(
            todos: [], createdCount: 1, recordCount: 1);
      };

      await tester.tap(find.byKey(_saveButton));
      await tester.pump();
      await tester.pump();
      expect(find.text('저장하지 못했어요. 다시 시도해주세요'), findsOneWidget);
      expect(host.closedWith, _notClosed);

      fail = false;
      await tester.tap(find.byKey(_saveButton));
      await tester.pumpAndSettle();
      expect(host.saved, hasLength(2));
      expect(host.closedWith, isA<OneLineSaveResult>());
    });

    testWidgets('할 일만 만들어진 채 실패했으면, 그냥 나가도 그 할 일을 투두 화면에 넘긴다',
        (tester) async {
      final host = await _open(tester, text: '8~17 근무', preview: true);
      final made = _todo('근무', 77);
      host.saver = (_) async => throw OneLinePartialSave([made], 'network');

      await tester.tap(find.byKey(_saveButton));
      await tester.pump();
      await tester.pump();
      expect(find.text('할 일은 추가됐지만 시간 기록을 저장하지 못했어요. 다시 저장해주세요'),
          findsOneWidget);

      await tester.tap(find.byIcon(Icons.arrow_back_ios_new)); // 미리보기 → 문장
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.arrow_back_ios_new)); // 문장 → 닫기
      await tester.pumpAndSettle();

      final result = host.closedWith! as OneLineSaveResult;
      expect(result.todos, [made]);
      expect(result.recordCount, 0);
    });
  });

  group('화면 크기', () {
    testWidgets('폭 320에서도 미리보기가 넘치지 않는다', (tester) async {
      await _open(
        tester,
        text: '8시~7시반 아주 긴 이름의 회사 근무와 회의와 보고서 작성, 12~1시 헬스, 9~10시 편집',
        preview: true,
        size: const Size(320, 640),
      );
      expect(tester.takeException(), isNull);
    });
  });

  group('투두 화면의 진입 줄', () {
    testWidgets('누르면 콜백이 한 번 불린다', (tester) async {
      var taps = 0;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomCenter,
            child: OneLineEntryBar(onTap: () => taps++),
          ),
        ),
      ));
      expect(find.text('한 줄로 기록'), findsOneWidget);
      expect(find.text(kOneLineExample), findsOneWidget);
      await tester.tap(find.byType(OneLineEntryBar));
      expect(taps, 1);
    });
  });

  test('화면은 네트워크·Supabase·분석 코드를 import하지 않는다', () {
    // 문장을 받는 화면이 밖으로 통하는 코드를 직접 쥐지 않게 한다. 저장은 주입받는다.
    final imports = File('lib/screens/one_line_input_screen.dart')
        .readAsLinesSync()
        .where((l) => l.startsWith('import '))
        .toList();
    for (final banned in ['services/', 'supabase', 'http', 'dart:io']) {
      expect(imports.where((l) => l.contains(banned)), isEmpty,
          reason: '$banned 를 import하고 있다');
    }
  });
}
