// 설정 화면의 '개인정보' 묶음 (#67) — 진짜 SettingsScreen을 띄워 눌러 본다.
//
//  - '개인정보처리방침'을 누르면 게시본 주소가 **기기 브라우저**로 열린다.
//  - '사용 통계 보내기'는 기본이 켬이고, 끄면 그 뒤로 이벤트가 나가지 않는다.
//
// 가짜로 바꾼 것은 화면 밖 넷이다 — 브라우저 열기(UrlLauncherPlatform), 기기 저장소
// (SharedPreferences), PostHog 전송(debugSink), 클립보드. 채널을 흉내 내지 않고 플랫폼 구현을
// 갈아 끼우는 이유는 planner_share_tracking_test.dart 머리말과 같다.
//
// SettingsScreen은 계정 이메일을 그리려고 `Supabase.instance`를 읽는다. 그래서 Supabase를
// 가짜 주소로 초기화해 둔다 — 세션이 없으면 요청을 보내지 않고, 저장소·딥링크·토큰 갱신도 꺼서
// 기기 채널을 건드리지 않는다.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:noting/screens/settings_screen.dart';
import 'package:noting/services/analytics_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher_platform_interface/link.dart';
import 'package:url_launcher_platform_interface/url_launcher_platform_interface.dart';

/// 게시본 주소. 화면의 상수를 가져다 쓰지 않고 따로 적는다 — 상수가 틀리게 바뀌면 여기서 걸린다.
/// (레포 `0921sean/noting-legal`의 GitHub Pages. 2026-12-18에 열리는 것을 확인했다.)
const _publishedPolicyUrl = 'https://0921sean.github.io/noting-legal/';

const _storedKey = 'analytics_usage_stats_enabled';

/// 브라우저 대역. 무엇을 어떤 방식으로 열라고 했는지 적어 두고, 정해 준 결과를 돌려준다.
class _FakeLauncher extends UrlLauncherPlatform {
  bool result = true;
  Object? error;
  final launched = <(String, PreferredLaunchMode)>[];

  @override
  LinkDelegate? get linkDelegate => null;

  @override
  Future<bool> launchUrl(String url, LaunchOptions options) async {
    launched.add((url, options.mode));
    if (error != null) throw error!;
    return result;
  }
}

/// 쓰기가 실패하는 저장소.
class _FailingStore extends InMemorySharedPreferencesStore {
  _FailingStore() : super.empty();

  @override
  Future<bool> setValue(String valueType, String key, Object value) async =>
      false;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _FakeLauncher launcher;
  late UrlLauncherPlatform realLauncher;
  final sent = <String>[];

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'https://example.supabase.co',
      publishableKey: 'test-key',
      authOptions: const FlutterAuthClientOptions(
        localStorage: EmptyLocalStorage(),
        detectSessionInUri: false,
        autoRefreshToken: false,
      ),
    );
  });
  tearDownAll(() => Supabase.instance.dispose());

  setUp(() async {
    realLauncher = UrlLauncherPlatform.instance;
    launcher = _FakeLauncher();
    UrlLauncherPlatform.instance = launcher;
    sent.clear();
    AnalyticsService.debugSink = (event, props) => sent.add(event);
    // 새로 깐 앱 — 저장된 값이 없다.
    SharedPreferences.setMockInitialValues({});
    await AnalyticsService.initialize();
  });

  tearDown(() {
    AnalyticsService.debugSink = null;
    UrlLauncherPlatform.instance = realLauncher;
  });

  /// 폰 크기 화면에 설정을 띄우고 '개인정보' 묶음이 보이게 내린다.
  Future<void> openSettings(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(useMaterial3: true),
      home: const SettingsScreen(),
    ));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('사용 통계 보내기'), 200,
        scrollable: find.byType(Scrollable).first);
  }

  bool switchIsOn(WidgetTester tester) =>
      tester.widget<Switch>(find.byType(Switch)).value;

  group('개인정보처리방침', () {
    testWidgets('설정 화면에 항목이 있다', (tester) async {
      await openSettings(tester);
      expect(find.text('개인정보'), findsOneWidget);
      expect(find.text('개인정보처리방침'), findsOneWidget);
    });

    testWidgets('누르면 게시본 주소가 기기 브라우저로 열린다', (tester) async {
      await openSettings(tester);
      await tester.tap(find.text('개인정보처리방침'));
      await tester.pumpAndSettle();

      expect(launcher.launched, [
        // 앱 안 웹뷰(inApp…)가 아니라 바깥 브라우저다.
        (_publishedPolicyUrl, PreferredLaunchMode.externalApplication),
      ]);
      expect(find.byType(SnackBar), findsNothing);
      expect(sent, isEmpty, reason: '방침을 열었다는 것도 보내지 않는다');
    });

    for (final (name, arrange) in <(String, void Function(_FakeLauncher))>[
      ('false를 돌려줘도', (l) => l.result = false),
      // 안드로이드 구현은 열 앱이 없으면 false가 아니라 이 예외를 던진다.
      ('예외를 던져도', (l) => l.error = PlatformException(code: 'ACTIVITY_NOT_FOUND')),
    ]) {
      testWidgets('브라우저를 못 열면 — $name 죽지 않고 주소를 보여 준다', (tester) async {
        arrange(launcher);
        await openSettings(tester);
        await tester.tap(find.text('개인정보처리방침'));
        await tester.pump();

        expect(tester.takeException(), isNull);
        expect(launcher.launched, hasLength(1));
        expect(find.textContaining('브라우저를 열지 못했어요'), findsOneWidget);
        expect(find.textContaining(_publishedPolicyUrl), findsOneWidget);
      });
    }

    testWidgets('못 열었을 때 주소를 복사할 수 있다', (tester) async {
      String? copied;
      tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
        }
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null));

      launcher.result = false;
      await openSettings(tester);
      await tester.tap(find.text('개인정보처리방침'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('주소 복사'));
      await tester.pump();

      expect(copied, _publishedPolicyUrl);
    });
  });

  group('사용 통계 보내기', () {
    testWidgets('기본은 켬이다', (tester) async {
      await openSettings(tester);
      expect(find.text('사용 통계 보내기'), findsOneWidget);
      expect(switchIsOn(tester), isTrue);
      expect(find.text('보내지 않고 있어요'), findsNothing);
    });

    testWidgets('끄면 스위치가 꺼지고, 기기에 저장되고, 그 뒤로 이벤트가 나가지 않는다', (tester) async {
      await openSettings(tester);

      // 대조군 — 끄기 전에는 나간다.
      await AnalyticsService.todoCreated();
      expect(sent, ['todo_created']);
      sent.clear();

      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();

      expect(switchIsOn(tester), isFalse);
      expect(find.text('보내지 않고 있어요'), findsOneWidget);
      expect(AnalyticsService.usageStatsEnabled, isFalse);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(_storedKey), isFalse);
      expect(sent, isEmpty, reason: '껐다는 사실을 이벤트로 보내면 안 된다');

      await AnalyticsService.todoCreated();
      await AnalyticsService.identify('user-uuid-1');
      expect(sent, isEmpty);
    });

    testWidgets('스위치가 아니라 줄을 눌러도 바뀐다', (tester) async {
      await openSettings(tester);
      await tester.tap(find.text('사용 통계 보내기'));
      await tester.pumpAndSettle();
      expect(switchIsOn(tester), isFalse);
      expect(AnalyticsService.usageStatsEnabled, isFalse);
    });

    testWidgets('다시 켜면 다시 나간다 — 켰다는 사실은 보내지 않는다', (tester) async {
      await openSettings(tester);
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();

      expect(switchIsOn(tester), isTrue);
      expect(AnalyticsService.usageStatsEnabled, isTrue);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(_storedKey), isTrue);
      expect(sent, isEmpty);

      await AnalyticsService.todoCreated();
      expect(sent, ['todo_created']);
    });

    testWidgets('꺼 둔 기기에서는 화면을 열 때부터 꺼져 있다', (tester) async {
      SharedPreferences.setMockInitialValues({_storedKey: false});
      await AnalyticsService.initialize(); // 앱을 다시 켠 것

      await openSettings(tester);
      expect(switchIsOn(tester), isFalse);
      expect(find.text('보내지 않고 있어요'), findsOneWidget);
    });

    testWidgets('저장에 실패하면 스위치가 되돌아가고 알려 준다', (tester) async {
      SharedPreferencesStorePlatform.instance = _FailingStore();
      await openSettings(tester);

      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();

      // 꺼졌다고 보여 주고 다음 실행에 다시 켜져 있으면 안 된다 — 지금 켜져 있다고 보여 준다.
      expect(tester.takeException(), isNull);
      expect(switchIsOn(tester), isTrue);
      expect(AnalyticsService.usageStatsEnabled, isTrue);
      expect(find.text('설정을 저장하지 못했어요. 다시 시도해주세요'), findsOneWidget);
    });
  });
}
