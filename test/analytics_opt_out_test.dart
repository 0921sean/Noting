// 설정의 '사용 통계 보내기'를 끄면 PostHog로 아무것도 나가지 않는다 (#67).
//
// 개인정보처리방침은 사용 통계를 "선택"이라고 말한다. 그 말이 참이려면 끈 사람에게서는
// `$identify`를 포함해 한 건도 나가면 안 되고, 껐다는 사실도 나가면 안 된다.
//
// 세 군데에서 본다.
//  1) debugSink — 실제 전송 바로 앞자리. 키가 없는 CI에서도 돈다.
//  2) 진짜 전송 길(http.post) — 가짜 HTTP 클라이언트를 끼워 요청을 센다. 전송 길은 PostHog
//     키가 있어야 열리므로, 키가 빈 CI에서는 건너뛴다(대조군이 0건이라 볼 것이 없다).
//  3) 소스 — PostHog로 나가는 코드가 `_send` 한 곳뿐이고, 그 첫 문장이 문인지.
//     1)이 "문이 닫힌다"를 보고, 3)이 "다른 문이 없다"를 본다.

import 'dart:io';

import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:noting/config.dart';
import 'package:noting/services/analytics_service.dart';
import 'package:share_plus/share_plus.dart' show ShareResultStatus;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

/// 기기에 적히는 이름. 앱이 이 이름을 바꾸면 이미 꺼 둔 사람의 설정이 조용히 '켬'으로
/// 돌아가므로, 코드의 상수를 가져다 쓰지 않고 여기 따로 적어 둔다.
const _storedKey = 'analytics_usage_stats_enabled';

/// 쓰기가 실패하는 저장소. [throws]면 예외를, 아니면 false를 돌려준다
/// (안드로이드의 commit()은 디스크에 못 쓰면 false를 돌려준다).
class _FailingStore extends InMemorySharedPreferencesStore {
  _FailingStore({required this.throws}) : super.empty();
  final bool throws;

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    if (throws) throw PlatformException(code: 'disk_full');
    return false;
  }
}

void main() {
  // 이 맥의 lib/config.dart에는 진짜 PostHog 키가 있다. 테스트 바인딩은 dart:io의 HTTP를
  // 가짜(400 응답)로 바꿔 두므로, 테스트가 실수로 전송 길을 타더라도 밖으로 나가지 않는다.
  TestWidgetsFlutterBinding.ensureInitialized();

  final sent = <String>[];

  /// 앱을 켠 것처럼 — 기기에 [stored]가 저장된 상태에서 초기화한다.
  Future<void> boot([Map<String, Object> stored = const {}]) async {
    SharedPreferences.setMockInitialValues(stored);
    await AnalyticsService.initialize();
  }

  /// 앱에서 부르는 "보내는" 함수 전부 (이벤트 이름 → 부르는 법).
  final senders = <String, Future<void> Function()>{
    'sign_up': () => AnalyticsService.signUp(SignUpMethod.google),
    'onboarding_completed': AnalyticsService.onboardingCompleted,
    'app_open': () => AnalyticsService.appOpen('direct'),
    'note_created': AnalyticsService.noteCreated,
    'todo_created': AnalyticsService.todoCreated,
    'planner_shared': () => AnalyticsService.plannerShareResult(ShareResultStatus.success,
        format: PlannerShareFormat.story, entry: PlannerShareEntry.endOfDayCard),
    'planner_share_dismissed': () => AnalyticsService.plannerShareResult(ShareResultStatus.dismissed,
        format: PlannerShareFormat.original, entry: PlannerShareEntry.plannerButton),
    'planner_share_unknown': () => AnalyticsService.plannerShareResult(ShareResultStatus.unavailable,
        format: PlannerShareFormat.story, entry: PlannerShareEntry.endOfDayCard),
    'time_recorded': () => AnalyticsService.timeRecorded(
        source: TimeRecordSource.timer, minutes: 30),
    'signup_source': () =>
        AnalyticsService.signupSource(SignupSource.sharedImage),
    'ai_classify_used': () =>
        AnalyticsService.aiClassifyUsed(success: true, notesCount: 3),
    'template_applied': () =>
        AnalyticsService.templateApplied(count: 2, skipped: 0, entry: 'menu'),
    r'$identify': () => AnalyticsService.identify('user-uuid-1'),
    // 하루 끝 카드(#99) — 줄 번호를 덜 밀려고 끝에 붙였다.
    for (final action in SharePromptAction.values)
      action.wire: () => AnalyticsService.sharePrompt(action,
          trigger: SharePromptTrigger.timerStop,
          localHour: 22,
          recordedMinutes: 300),
  };

  Future<void> callEverySender() async {
    for (final send in senders.values) {
      await send();
    }
  }

  setUp(() async {
    sent.clear();
    AnalyticsService.debugSink = (event, props) => sent.add(event);
    await boot(); // 저장된 값 없음 = 새로 깐 앱
  });
  tearDown(() => AnalyticsService.debugSink = null);

  group('기본값', () {
    test('저장된 값이 없으면 켜져 있고, 이벤트가 나간다', () async {
      expect(AnalyticsService.usageStatsEnabled, isTrue);
      await AnalyticsService.todoCreated();
      expect(sent, ['todo_created']);
    });
  });

  group('끄면 0건', () {
    test('대조군 — 켜져 있으면 모든 함수가 한 건씩 보낸다', () async {
      // 이 테스트가 깨지면 아래 "0건"은 아무것도 증명하지 못한다(원래 0건이었을 수 있다).
      await callEverySender();
      expect(sent, senders.keys.toList());
    });

    test('끄면 어느 함수를 불러도 0건', () async {
      await AnalyticsService.setUsageStatsEnabled(false);
      await callEverySender();
      expect(sent, isEmpty);
    });

    test(r'$identify도 같은 문을 지난다 — 켜면 나가고 끄면 안 나간다', () async {
      await AnalyticsService.identify('user-uuid-1');
      expect(sent, [r'$identify']);

      sent.clear();
      await AnalyticsService.setUsageStatsEnabled(false);
      await AnalyticsService.identify('user-uuid-2');
      expect(sent, isEmpty);
    });

    test('끄는 순간에도, 다시 켜는 순간에도 아무것도 나가지 않는다', () async {
      await AnalyticsService.setUsageStatsEnabled(false);
      expect(sent, isEmpty, reason: '껐다는 사실을 이벤트로 보내면 안 된다');
      await AnalyticsService.setUsageStatsEnabled(true);
      expect(sent, isEmpty, reason: '켰다는 사실도 보내지 않는다');
    });

    test('다시 켜면 그때부터 나간다 — 꺼진 동안의 것을 모아 뒀다 보내지 않는다', () async {
      await AnalyticsService.setUsageStatsEnabled(false);
      await AnalyticsService.todoCreated();
      await AnalyticsService.timeRecorded(
          source: TimeRecordSource.manual, minutes: 10);

      await AnalyticsService.setUsageStatsEnabled(true);
      expect(sent, isEmpty);

      await AnalyticsService.todoCreated();
      expect(sent, ['todo_created']);
    });
  });

  group('저장 — 앱을 껐다 켜도 그대로', () {
    test('끄면 기기에 false로, 켜면 true로 적힌다', () async {
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(_storedKey), isNull, reason: '건드리기 전에는 값이 없다');

      await AnalyticsService.setUsageStatsEnabled(false);
      expect(prefs.getBool(_storedKey), isFalse);

      await AnalyticsService.setUsageStatsEnabled(true);
      expect(prefs.getBool(_storedKey), isTrue);
    });

    test('꺼 둔 기기에서 앱을 켜면 꺼진 채로 시작한다', () async {
      // setUp에서 켜진 채로 시작했다 — 저장된 값이 그것을 뒤집어야 한다.
      expect(AnalyticsService.usageStatsEnabled, isTrue);
      await boot({_storedKey: false});
      expect(AnalyticsService.usageStatsEnabled, isFalse);
      await callEverySender();
      expect(sent, isEmpty);
    });

    test('켜 둔 기기에서 앱을 켜면 켜진 채로 시작한다', () async {
      await boot({_storedKey: false});
      expect(AnalyticsService.usageStatsEnabled, isFalse);
      await boot({_storedKey: true});
      expect(AnalyticsService.usageStatsEnabled, isTrue);
      await AnalyticsService.todoCreated();
      expect(sent, ['todo_created']);
    });

    for (final throws in [false, true]) {
      test('저장에 실패하면(${throws ? '예외' : 'false'}) 원래 값으로 돌아가고 부른 쪽에 알린다',
          () async {
        SharedPreferencesStorePlatform.instance = _FailingStore(throws: throws);

        await expectLater(
            AnalyticsService.setUsageStatsEnabled(false), throwsA(anything));

        // 저장이 안 됐으니 다음 실행에는 켜져 있을 것이다. 지금도 그렇게 보여야 한다.
        expect(AnalyticsService.usageStatsEnabled, isTrue);
        await AnalyticsService.todoCreated();
        expect(sent, ['todo_created']);
      });
    }
  });

  group('진짜 전송 길 (http.post)', () {
    test('켜져 있으면 PostHog로 요청이 가고, 끄면 한 건도 가지 않는다', () async {
      AnalyticsService.debugSink = null; // 받아 보는 구멍을 닫고 실제 전송 코드를 태운다
      final requests = <http.Request>[];

      await http.runWithClient(() async {
        await AnalyticsService.todoCreated();
        expect(requests, hasLength(1), reason: '대조군 — 켜져 있으면 요청이 간다');
        expect(requests.single.url.toString(), '$kPostHogHost/i/v0/e/');

        await AnalyticsService.setUsageStatsEnabled(false);
        await callEverySender();
        expect(requests, hasLength(1), reason: '끈 뒤에는 요청이 늘지 않는다');
      }, () {
        return MockClient((request) async {
          requests.add(request);
          return http.Response('{}', 200);
        });
      });
    },
        skip: kPostHogApiKey.isEmpty
            ? 'PostHog 키가 비어 있으면(CI 더미 config) 전송 길이 닫혀 있어 대조군이 0건이다'
            : false);
  });

  group('나가는 길은 _send 하나', () {
    final service =
        File('lib/services/analytics_service.dart').readAsStringSync();

    test('analytics_service.dart에서 HTTP를 부르는 곳은 한 군데(post)뿐이다', () {
      final calls = RegExp(r'\bhttp\s*\.\s*(\w+)\s*\(')
          .allMatches(service)
          .map((m) => m.group(1))
          .toList();
      expect(calls, ['post'],
          reason: '전송을 한 곳 더 만들면 그 길은 "사용 통계 보내기"를 꺼도 열려 있다');
      expect(service, isNot(contains('HttpClient')));
      expect(service, isNot(contains("'dart:io'")));
    });

    test('_send의 첫 문장이 문이다 — 테스트용 구멍(debugSink)과 전송보다 앞', () {
      final start = service.indexOf('static Future<void> _send(');
      final bodyStart = service.indexOf('async {', start);
      expect(start, isNot(-1));
      expect(bodyStart, isNot(-1));
      final firstStatement = service
          .substring(bodyStart + 'async {'.length)
          .split('\n')
          .map((line) => line.trim())
          .firstWhere((line) => line.isNotEmpty && !line.startsWith('//'));
      expect(firstStatement, 'if (!_usageStatsEnabled) return;');
    });

    test('lib/ 안에서 PostHog 주소·키를 아는 파일은 analytics_service.dart뿐이다', () {
      final others = Directory('lib')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'))
          .where((f) {
            final text = f.readAsStringSync();
            return text.contains('kPostHog') ||
                text.toLowerCase().contains('posthog.com');
          })
          .map((f) => f.path.replaceAll(r'\', '/'))
          .toSet();
      expect(others, {
        'lib/config.dart', // 값이 적힌 곳 (gitignore, CI에서는 더미)
        'lib/services/analytics_service.dart',
      });
    });
  });
}
