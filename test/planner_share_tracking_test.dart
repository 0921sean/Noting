// 플래너 공유 계측(#60) — 공유 버튼을 실제로 눌러, 공유 창의 결과마다 무엇이 나가는지 본다.
//
// 고친 것: 전에는 공유 창을 닫기만 해도 `planner_shared`가 찍혔다. 이제 창에서 앱을 고른
// 경우(success)에만 찍히고, 닫으면 `planner_share_dismissed`가 나간다.
//
// 진짜 PlannerScreen을 띄우고 공유 버튼을 누른다. 가짜로 바꾼 것은 화면 밖 셋뿐이다 —
// 공유 창(SharePlatform), 임시 폴더(PathProviderPlatform), PostHog 전송(debugSink).
// 채널을 흉내 내지 않고 플랫폼 구현을 갈아 끼우는 이유: 채널 이름·메서드 이름·돌려주는
// 문자열 형식은 플러그인 내부 사정이라 버전이 오르면 바뀔 수 있고, 테스트가 도는 OS에 따라
// 기본 구현이 무엇으로 잡히는지에도 기대게 된다(share_plus의 리눅스 구현은 파일 공유를
// 지원하지 않는다). 갈아 끼우면 맥이든 리눅스(CI)든 같은 길로 돈다.

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:noting/models/time_record.dart';
import 'package:noting/models/todo.dart';
import 'package:noting/screens/planner_screen.dart';
import 'package:noting/services/analytics_service.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:share_plus_platform_interface/share_plus_platform_interface.dart';

/// 공유 창 대역. 정해 준 결과를 돌려주거나, 정해 준 오류를 던진다.
class _FakeShare extends SharePlatform {
  ShareResult? result;
  Object? error;
  final shared = <List<XFile>>[];
  Completer<void> called = Completer<void>();

  @override
  Future<ShareResult> shareXFiles(
    List<XFile> files, {
    String? subject,
    String? text,
    Rect? sharePositionOrigin,
    List<String>? fileNameOverrides,
  }) async {
    shared.add(files);
    if (!called.isCompleted) called.complete();
    if (error != null) throw error!;
    return result!;
  }
}

class _FakePathProvider extends PathProviderPlatform {
  _FakePathProvider(this.tempPath);
  final String tempPath;

  @override
  Future<String?> getTemporaryPath() async => tempPath;
}

void main() {
  late _FakeShare share;
  late Directory tempDir;
  late SharePlatform realShare;
  late PathProviderPlatform realPathProvider;
  final events = <String>[];

  setUp(() {
    realShare = SharePlatform.instance;
    realPathProvider = PathProviderPlatform.instance;
    share = _FakeShare();
    SharePlatform.instance = share;
    tempDir = Directory.systemTemp.createTempSync('noting_share_test_');
    PathProviderPlatform.instance = _FakePathProvider(tempDir.path);
    events.clear();
    AnalyticsService.debugSink = (event, props) {
      // 이 파일이 누르는 것은 전부터 있던 공유 버튼(원본 형식)이다. 스토리용은
      // planner_story_share_test.dart가 본다 (#95). 플래너 버튼으로 연 화면이라 entry는
      // planner_button이다 — 카드에서 연 화면은 share_prompt_test.dart가 본다 (#99).
      expect(props, {'format': 'original', 'entry': 'planner_button'},
          reason: '$event 의 속성은 format · entry 둘');
      events.add(event);
    };
  });

  tearDown(() {
    AnalyticsService.debugSink = null;
    SharePlatform.instance = realShare;
    PathProviderPlatform.instance = realPathProvider;
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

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

  /// 공유 버튼을 누르고 `_exportImage`가 끝까지 가기를 기다린다.
  /// 그림 찍기·PNG 변환·파일 쓰기가 진짜 비동기라 runAsync 안에서 눌러야 진행된다.
  Future<void> tapShare(WidgetTester tester) async {
    await tester.runAsync(() async {
      // Completer는 반드시 이 안(진짜 비동기 구역)에서 만든다. 테스트 본문은 가짜 시계 구역이라,
      // 거기서 만든 Completer는 완료 통지가 가짜 큐에 쌓인 채 runAsync 안에서는 영영 오지 않는다.
      share.called = Completer<void>();
      await tester.tap(find.byTooltip('공유'));
      await share.called.future.timeout(const Duration(seconds: 30));
      // 공유 창이 결과를 돌려준 뒤 이어지는 코드(이벤트 전송, finally)는 마이크로태스크로
      // 돈다. 타이머 한 번을 기다리면 그것들이 모두 끝난 뒤다.
      await Future<void>.delayed(Duration.zero);
    });
    await tester.pump();
  }

  testWidgets('공유 창에서 앱을 고르면 planner_shared', (tester) async {
    share.result = const ShareResult(
        'com.instagram.android/com.instagram.share.handleractivity.StoryShareHandlerActivity',
        ShareResultStatus.success);
    await pumpPlanner(tester);
    await tapShare(tester);

    expect(events, ['planner_shared']);
    // 공유 창에는 앱과 같은 이름의 PNG 한 장이 넘어갔다 (계측을 고치다 공유를 깨지 않았는지).
    expect(share.shared.single.single.path,
        '${tempDir.path}/planner_20261213.png');
    expect(File(share.shared.single.single.path).lengthSync(), greaterThan(0));
  });

  testWidgets('공유 창을 닫으면 planner_shared는 나가지 않고 planner_share_dismissed만',
      (tester) async {
    share.result = const ShareResult('', ShareResultStatus.dismissed);
    await pumpPlanner(tester);
    await tapShare(tester);

    expect(events, ['planner_share_dismissed']);
    expect(events, isNot(contains('planner_shared')));
    expect(share.shared, hasLength(1)); // 공유 창은 떴다 — 닫았을 뿐이다
  });

  testWidgets('결과를 알 수 없으면 공유로도 닫음으로도 세지 않는다', (tester) async {
    share.result = ShareResult.unavailable;
    await pumpPlanner(tester);
    await tapShare(tester);

    expect(events, ['planner_share_unknown']);
  });

  testWidgets('공유가 오류로 끝나면 아무 이벤트도 나가지 않고 실패를 알린다', (tester) async {
    share.error = StateError('공유 창을 띄우지 못함');
    await pumpPlanner(tester);
    await tapShare(tester);

    expect(events, isEmpty);
    expect(find.text('공유에 실패했어요.'), findsOneWidget);
    // 스낵바가 스스로 닫힐 때까지 흘려보낸다(남은 타이머가 테스트를 실패시키지 않게).
    await tester.pumpAndSettle(const Duration(seconds: 5));
  });

  testWidgets('연달아 공유하면 결과마다 따로 센다 — 닫고, 다시 눌러 보낸 경우', (tester) async {
    await pumpPlanner(tester);

    share.result = const ShareResult('', ShareResultStatus.dismissed);
    await tapShare(tester);

    share.result =
        const ShareResult('com.kakao.talk/.Share', ShareResultStatus.success);
    await tapShare(tester);

    expect(events, ['planner_share_dismissed', 'planner_shared']);
  });
}
