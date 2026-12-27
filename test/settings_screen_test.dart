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
    // 위 스크롤이 옮긴 자리를 화면에 반영한다. 알림 묶음에 줄이 하나 늘어(#107) 이 줄이 첫 화면
    // 아래로 내려갔다 — 프레임을 안 넘기면 누르는 자리가 옮기기 전 좌표라 화면 밖을 누른다.
    await tester.pump();
  }

  // 설정 화면에 스위치가 둘이다('할 일 완료 90분 뒤 알림'이 생겼다 — #107). 이 파일은 '사용 통계
  // 보내기' 줄의 것만 본다. 다른 쪽은 test/nudge_setting_test.dart.
  final usageStatsSwitch = find.descendant(
      of: find.ancestor(
          of: find.text('사용 통계 보내기'), matching: find.byType(InkWell)),
      matching: find.byType(Switch));

  bool switchIsOn(WidgetTester tester) =>
      tester.widget<Switch>(usageStatsSwitch).value;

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

      await tester.tap(usageStatsSwitch);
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
      await tester.tap(usageStatsSwitch);
      await tester.pumpAndSettle();
      await tester.tap(usageStatsSwitch);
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

      await tester.tap(usageStatsSwitch);
      await tester.pumpAndSettle();

      // 꺼졌다고 보여 주고 다음 실행에 다시 켜져 있으면 안 된다 — 지금 켜져 있다고 보여 준다.
      expect(tester.takeException(), isNull);
      expect(switchIsOn(tester), isTrue);
      expect(AnalyticsService.usageStatsEnabled, isTrue);
      expect(find.text('설정을 저장하지 못했어요. 다시 시도해주세요'), findsOneWidget);
    });
  });
  // ── 계정 삭제 확인 창 (#100) ────────────────────────────────────────────────
  // 창이 닫히는 동안 이미 dispose한 TextEditingController를 입력칸이 쓰던 것을 고쳤다 —
  // 컨트롤러를 창이 직접 갖고, 창이 화면에서 사라질 때 같이 정리한다. 동작은 그대로다.
  //
  // 이 묶음은 창을 열고 닫는 데까지만 본다. 무엇을 적고 어느 버튼을 눌러야 서버에 삭제를 요청하는지
  // (그리고 그 뒤의 로그아웃)는 요청을 세는 서버 대역이 있는 test/google_sign_in_test.dart
  // '로그아웃 · 계정 삭제' 묶음이 본다.
  group('계정 삭제 확인 창', () {
    final confirmField = find.widgetWithText(TextField, '삭제');
    final cancelButton = find.widgetWithText(TextButton, '취소');
    final deleteButton = find.widgetWithText(TextButton, '영구 삭제');

    Future<void> openDeleteDialog(WidgetTester tester) async {
      await openSettings(tester);
      await tester.scrollUntilVisible(find.text('계정 삭제'), 200,
          scrollable: find.byType(Scrollable).first);
      await tester.tap(find.text('계정 삭제'));
      await tester.pumpAndSettle();
    }

    testWidgets('문구 · 입력칸 · 버튼 둘', (tester) async {
      await openDeleteDialog(tester);

      expect(find.byType(AlertDialog), findsOneWidget);
      expect(
          find.text('계정과 모든 메모·투두·시간 기록이 영구 삭제돼요.\n'
              '되돌릴 수 없어요.\n\n'
              '진행하려면 아래에 "삭제"라고 입력해주세요.'),
          findsOneWidget);
      expect(confirmField, findsOneWidget);
      expect(cancelButton, findsOneWidget);
      expect(deleteButton, findsOneWidget);
      // 입력칸에 바로 커서가 간다.
      expect(tester.widget<TextField>(confirmField).autofocus, isTrue);
    });

    testWidgets('색은 설정 화면이 입고 있는 테마에서 온다 — 화면이 앱과 다른 테마를 입고 있어도', (tester) async {
      // 전에는 설정 화면의 색을 창에 넘겨줬고, 지금은 창이 스스로 읽는다. 둘이 같은 값인지 본다.
      final appTheme = ThemeData(useMaterial3: true);
      final screenTheme = ThemeData(
          useMaterial3: true,
          colorScheme: ColorScheme.fromSeed(
              seedColor: Colors.teal, brightness: Brightness.dark));
      tester.view.physicalSize = const Size(1080, 2340);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        theme: appTheme,
        home: Theme(data: screenTheme, child: const SettingsScreen()),
      ));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text('계정 삭제'), 200,
          scrollable: find.byType(Scrollable).first);
      await tester.tap(find.text('계정 삭제'));
      await tester.pumpAndSettle();

      final colors = screenTheme.colorScheme;
      expect(colors.surface, isNot(appTheme.colorScheme.surface),
          reason: '두 테마가 같으면 아래가 아무것도 가르지 못한다');
      expect(tester.widget<AlertDialog>(find.byType(AlertDialog)).backgroundColor,
          colors.surface);
      expect(tester.widget<Text>(find.text('영구 삭제')).style?.color, colors.error);
      // 화면의 withOpacity(0.5)는 알파를 8비트로 반올림한다(128/255).
      expect(tester.widget<Text>(find.text('취소')).style?.color,
          colors.onSurface.withAlpha(128));
    });

    testWidgets('[취소]로 닫는 동안 오류가 없다 — 삭제로 넘어가지 않는다', (tester) async {
      await openDeleteDialog(tester);
      await tester.enterText(confirmField, '삭제');
      await tester.tap(cancelButton);
      // 닫히는 애니메이션의 프레임을 하나씩 넘긴다 — 고치기 전에는 여기서
      // "A TextEditingController was used after being disposed."가 났다.
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 30));
        expect(tester.takeException(), isNull, reason: '닫히는 중 ${i + 1}번째 프레임');
      }
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('계정 삭제 중...'), findsNothing);
      expect(find.text('계정 삭제'), findsOneWidget, reason: '설정 화면에 그대로 있다');
    });

    for (final typed in ['', '지우기', '삭제해', 'delete']) {
      testWidgets('"삭제"가 아닌 것("$typed")을 적고 [영구 삭제]를 누르면 닫히기만 한다',
          (tester) async {
        await openDeleteDialog(tester);
        if (typed.isNotEmpty) await tester.enterText(confirmField, typed);
        await tester.tap(deleteButton);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        expect(tester.takeException(), isNull);
        await tester.pumpAndSettle();

        expect(find.byType(AlertDialog), findsNothing);
        expect(find.text('계정 삭제 중...'), findsNothing);
        expect(find.text('계정 삭제'), findsOneWidget);
      });
    }

    testWidgets('창이 화면에서 사라지면 입력칸의 컨트롤러도 정리된다 — 그 전에는 살아 있다', (tester) async {
      await openDeleteDialog(tester);
      final controller = tester.widget<TextField>(confirmField).controller!;
      await tester.tap(cancelButton);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 30));
      // 닫히는 중 — 창이 아직 화면에 있고, 컨트롤러는 살아 있어야 한다(#100의 결함은 여기서 이미 정리했다).
      expect(find.byType(AlertDialog), findsOneWidget);
      controller.addListener(() {}); // 정리된 컨트롤러면 여기서 던진다
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsNothing);
      // 정리된 ChangeNotifier는 쓰려고 하면 던진다(디버그) — 흘리지 않고 정리했다는 뜻이다.
      expect(() => controller.addListener(() {}), throwsFlutterError);
    });

    testWidgets('창을 다시 열면 입력칸은 비어 있다', (tester) async {
      await openDeleteDialog(tester);
      await tester.enterText(confirmField, '삭제');
      await tester.tap(cancelButton);
      await tester.pumpAndSettle();

      await tester.tap(find.text('계정 삭제'));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(tester.widget<TextField>(confirmField).controller!.text, isEmpty);
    });

    testWidgets('창 밖을 눌러 닫아도 오류가 없다', (tester) async {
      await openDeleteDialog(tester);
      await tester.enterText(confirmField, '삭제');
      await tester.tapAt(const Offset(10, 10));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(tester.takeException(), isNull);
      await tester.pumpAndSettle();

      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('계정 삭제 중...'), findsNothing);
    });
  });
}
