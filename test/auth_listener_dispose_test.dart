// 로그인 화면이 사라지면 auth 이벤트 구독도 끊긴다
//
// 로그인 화면(AuthScreen)은 뜰 때 Supabase의 onAuthStateChange를 듣기 시작한다. 전에는 그 구독을
// 어디에도 담아 두지 않아서 화면이 사라져도 끊을 수 없었다 — 화면이 한 번 뜰 때마다 구독이 하나씩
// 남고, 그 뒤의 모든 auth 이벤트(로그인 · 로그아웃 · 토큰 갱신)가 이미 사라진 화면들의 콜백까지
// 불렀다. 콜백 첫 줄의 `mounted` 검사가 그때마다 돌려보냈을 뿐이다.
//
// **화면 전환 수만 세서는 이 결함이 안 보인다.** `mounted` 검사가 그대로 있으므로 구독을 끊든 안
// 끊든 사라진 화면은 아무 데로도 보내지 않는다 — 전환 0건은 고치기 전에도 참이다. 그래서 여기서는
// 한 겹 아래를 센다: **사라진 화면이 건 구독에 이벤트가 배달됐는가.**
//
// 세는 방법([_Probe]): 스트림 구독은 `listen`을 부른 Zone을 기억했다가, 이벤트가 오면 그 Zone의
// runUnary로 콜백을 부른다. 테스트 본문을 따로 만든 Zone 안에서 돌리면 그 안에서 뜬 로그인 화면의
// 구독은 전부 그 Zone의 것이 되고, AuthState를 들고 그 Zone에서 불린 콜백의 수가 곧 배달 수다.
// 앱 코드에 테스트용 구멍을 내지 않고 센다. SDK가 구독 하나를 속에서 몇 겹으로 만드는지는 모르므로
// 숫자 자체에 뜻을 두지 않고 '0인가'와 '살아 있는 화면 하나 몫과 같은가'만 본다.
//
// 대조군 셋이 이 방법을 받친다: 로그인 화면이 한 번도 안 뜬 상태에서는 0이고, 살아 있는 화면에는
// 배달되며, 이벤트가 정말 나갔는지는 Zone 밖에서 따로 건 구독([_Probe.emitted])이 본다.
//
// 가짜로 바꾼 것은 화면 밖 셋이다(google_sign_in_test와 같은 방법): Supabase(가짜 HTTP 클라이언트가
// 서버 노릇 — SDK는 진짜가 돈다), PostHog 전송(debugSink), 기기 저장소. 그리고 홈 화면 —
// HomeScreen은 테스트에서 못 띄워서 AuthScreen.debugHomeBuilder로 자리만 바꾼다.
//
// **여기서 못 보는 것**: 구독의 수 자체. SDK가 듣는 쪽의 수를 밖에 내주지 않아서 배달로 미루어 본다.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:noting/screens/auth_screen.dart';
import 'package:noting/screens/reset_password_screen.dart';
import 'package:noting/services/analytics_service.dart';
import 'package:noting/services/google_auth_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _email = 'someone@example.com';
const _password = 'abcdefgh';

const _home = '홈 자리';
const _open = '로그인 열기';

// ── 가짜 서버 ────────────────────────────────────────────────────────────────

int _passwordRequests = 0;
int _recoverRequests = 0;
int _linkExchanges = 0;

const _userId = '00000000-0000-4000-8000-000000000109';
const _then = '2026-10-11T12:00:00Z';
const _now = '2026-12-29T03:00:00Z';

/// 세션이 든 토큰 응답 — 이메일로 가입해 둔 사람의 것.
Map<String, dynamic> _session() => {
      'access_token': 'test-access-token',
      'token_type': 'bearer',
      'expires_in': 3600,
      'refresh_token': 'test-refresh-token',
      'user': {
        'id': _userId,
        'aud': 'authenticated',
        'role': 'authenticated',
        'email': _email,
        'email_confirmed_at': _then,
        'app_metadata': {
          'provider': 'email',
          'providers': ['email'],
        },
        'user_metadata': <String, dynamic>{},
        'created_at': _then,
        'last_sign_in_at': _now,
      },
    };

Future<http.Response> _serve(http.Request request) async {
  http.Response json(int status, Object body) => http.Response.bytes(
        utf8.encode(jsonEncode(body)),
        status,
        request: request,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );

  final path = request.url.path;
  final grant = request.url.queryParameters['grant_type'];
  if (request.method == 'POST' && path == '/auth/v1/token') {
    if (grant == 'password') {
      _passwordRequests++;
      return json(200, _session());
    }
    // 메일의 링크로 돌아왔을 때 주소의 code를 세션으로 바꾸는 요청.
    if (grant == 'pkce') {
      _linkExchanges++;
      return json(200, _session());
    }
  }
  if (request.method == 'POST' && path == '/auth/v1/recover') {
    _recoverRequests++;
    return json(200, <String, dynamic>{});
  }
  if (request.method == 'POST' && path == '/auth/v1/logout') {
    return http.Response('', 204, request: request);
  }
  return http.Response('unexpected ${request.method} ${request.url}', 500,
      request: request);
}

/// PKCE 값 저장소 대역 — 기본 저장소는 테스트 시계 밖에서 준비가 끝난다(google_sign_in_test와 같다).
class _MemoryPkceStorage extends GotrueAsyncStorage {
  final _items = <String, String>{};

  @override
  Future<String?> getItem({required String key}) async => _items[key];

  @override
  Future<void> setItem({required String key, required String value}) async {
    _items[key] = value;
  }

  @override
  Future<void> removeItem({required String key}) async {
    _items.remove(key);
  }
}

// ── 세는 것들 ────────────────────────────────────────────────────────────────

/// 로그인 화면이 건 구독에 auth 이벤트가 배달되는지 센다 (파일 머리의 설명).
class _Probe {
  _Probe() {
    // 대조군 — Zone 밖(여기)에서 건 구독. 이벤트가 정말 나갔는지를 본다. [delivered]에는 안 잡힌다.
    _control = Supabase.instance.client.auth.onAuthStateChange
        .listen((state) => emitted.add(state.event));
    zone = Zone.current.fork(
      specification: ZoneSpecification(
        runUnary: <R, T>(self, parent, zone, f, arg) {
          if (arg is AuthState) delivered.add(arg.event);
          return parent.runUnary(zone, f, arg);
        },
      ),
    );
  }

  /// 이 안에서 `listen`한 구독은 전부 이 Zone의 것이 된다.
  late final Zone zone;
  late final StreamSubscription<AuthState> _control;

  /// [zone] 안에서 건 구독에 배달된 auth 이벤트 — 구독 하나가 속에서 여러 겹이면 겹마다 한 번.
  final delivered = <AuthChangeEvent>[];

  /// SDK가 실제로 내보낸 auth 이벤트.
  final emitted = <AuthChangeEvent>[];

  /// 지금부터 다시 센다. 구독을 걸면 SDK가 마지막 이벤트를 한 번 다시 주므로, 보려는 이벤트를
  /// 흘리기 직전에 부른다.
  void reset() {
    delivered.clear();
    emitted.clear();
  }

  Future<void> dispose() => _control.cancel();
}

/// 화면 전환을 센다 — 종류를 가리지 않고 전부([changes]), 그리고 교체만([replaced]).
class _Routes extends NavigatorObserver {
  int changes = 0;
  int replaced = 0;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      changes++;

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) => changes++;

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      changes++;

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    changes++;
    replaced++;
  }
}

/// 홈 자리 — 몇 번 **만들어졌는지** 센다(google_sign_in_test의 것과 같다).
class _HomeProbe extends StatefulWidget {
  const _HomeProbe();

  static int created = 0;

  @override
  State<_HomeProbe> createState() => _HomeProbeState();
}

class _HomeProbeState extends State<_HomeProbe> {
  @override
  void initState() {
    super.initState();
    _HomeProbe.created++;
  }

  @override
  Widget build(BuildContext context) =>
      const Scaffold(body: Center(child: Text(_home)));
}

/// 로그인 화면을 위에 쌓았다가 닫아 볼 바닥 화면.
class _Host extends StatelessWidget {
  const _Host();

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Center(
          child: TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const AuthScreen()),
            ),
            child: const Text(_open),
          ),
        ),
      );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _Probe probe;
  late _Routes routes;

  GoTrueClient auth() => Supabase.instance.client.auth;

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'https://example.supabase.co',
      publishableKey: 'test-key',
      httpClient: MockClient(_serve),
      authOptions: FlutterAuthClientOptions(
        localStorage: const EmptyLocalStorage(),
        pkceAsyncStorage: _MemoryPkceStorage(),
        detectSessionInUri: false,
        autoRefreshToken: false,
      ),
    );
  });
  tearDownAll(() => Supabase.instance.dispose());

  setUp(() async {
    // 구글 버튼은 이 파일이 보는 것이 아니다 — 없는 빌드로 둔다(플러그인도 안 부른다).
    GoogleAuthService.debugReset();
    GoogleAuthService.debugWebClientId = '';

    routes = _Routes();
    _HomeProbe.created = 0;
    AuthScreen.debugHomeBuilder = (_) => const _HomeProbe();

    _passwordRequests = 0;
    _recoverRequests = 0;
    _linkExchanges = 0;

    // 진짜 전송이 나가지 않게 받아서 버린다.
    AnalyticsService.debugSink = (_, __) {};
    SharedPreferences.setMockInitialValues({});
    await AnalyticsService.initialize();
  });

  tearDown(() async {
    AnalyticsService.debugSink = null;
    AuthScreen.debugHomeBuilder = null;
    GoogleAuthService.debugReset();
    // 세션을 남기면 다음 테스트의 로그인 화면이 '로그인됨'을 물려받아 곧장 홈으로 간다.
    await Supabase.instance.client.auth.signOut();
  });

  /// 본문을 [_Probe]의 Zone 안에서 돌리는 testWidgets.
  void testProbed(
      String description, Future<void> Function(WidgetTester tester) body) {
    testWidgets(description, (tester) async {
      probe = _Probe();
      addTearDown(probe.dispose);
      await probe.zone.run(() => body(tester));
    });
  }

  Future<void> pumpApp(WidgetTester tester, Widget home) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      key: UniqueKey(),
      theme: ThemeData(useMaterial3: true),
      navigatorObservers: [routes],
      home: home,
    ));
    await tester.pumpAndSettle();
  }

  NavigatorState navigator(WidgetTester tester) =>
      tester.state<NavigatorState>(find.byType(Navigator));

  /// 화면의 로그인 버튼으로 들어간다 — [settle]이 false면 홈으로 넘어가는 중에 멈춘다.
  Future<void> loginOnScreen(WidgetTester tester, {bool settle = true}) async {
    await tester.enterText(find.widgetWithText(TextField, '이메일'), _email);
    await tester.enterText(find.widgetWithText(TextField, '비밀번호'), _password);
    await tester.tap(find.byType(FilledButton));
    settle ? await tester.pumpAndSettle() : await tester.pump();
  }

  /// signedIn을 흘린다 — 화면을 누르지 않고 SDK에 바로 로그인을 시킨다(다른 길로 로그인된 것).
  /// [settle]이 false면 화면이 넘어가는 중에 멈춘다(첫 프레임까지만 그린다).
  Future<void> emitSignedIn(WidgetTester tester, {bool settle = true}) async {
    final done = auth().signInWithPassword(email: _email, password: _password);
    settle ? await tester.pumpAndSettle() : await tester.pump();
    await done;
    // 로그인 요청이 끝난 뒤에 남은 배달을 마저 흘린다.
    settle ? await tester.pumpAndSettle() : await tester.pump();
  }

  /// 설정 화면의 로그아웃이 하는 것 — 세션을 지우고, 화면을 다 치우고 로그인 화면을 새로 놓는다
  /// (`settings_screen.dart`의 pushAndRemoveUntil과 같은 호출).
  Future<void> logoutToNewAuthScreen(WidgetTester tester) async {
    final out = auth().signOut();
    await tester.pumpAndSettle();
    await out;
    unawaited(navigator(tester).pushAndRemoveUntil(
      MaterialPageRoute<void>(builder: (_) => const AuthScreen()),
      (_) => false,
    ));
    await tester.pumpAndSettle();
  }

  /// 비밀번호 재설정 메일을 청한 뒤 그 메일의 링크로 앱에 돌아왔다 — passwordRecovery가 온다.
  /// 링크는 google_sign_in_test의 '메일의 링크'와 같이 흉내 낸다: 기기가 링크를 넘기면
  /// supabase_flutter가 부르는 `getSessionFromUrl`을 직접 부른다. **기기의 링크 수신은 여기 없다.**
  Future<void> askResetMailThenReturnViaLink(WidgetTester tester) async {
    await tester.enterText(find.widgetWithText(TextField, '이메일'), _email);
    await tester.tap(find.text('비밀번호를 잊으셨나요?'));
    await tester.pumpAndSettle();
    final exchanged = auth().getSessionFromUrl(
        Uri.parse('io.supabase.noting://login-callback/?code=test-code'));
    await tester.pumpAndSettle();
    await exchanged;
    await tester.pumpAndSettle();
  }

  // ── 1. 사라진 화면 ─────────────────────────────────────────────────────────

  group('사라진 로그인 화면은 auth 이벤트를 받지 않는다', () {
    testProbed('pop으로 닫은 뒤 signedIn이 와도 — 배달 0 · 화면 전환 0 · 홈 0', (tester) async {
      await pumpApp(tester, const _Host());
      await tester.tap(find.text(_open));
      await tester.pumpAndSettle();
      expect(find.byType(AuthScreen), findsOneWidget);

      navigator(tester).pop();
      await tester.pumpAndSettle();
      expect(find.byType(AuthScreen), findsNothing, reason: '화면이 사라졌다');

      probe.reset();
      final changesBefore = routes.changes;
      await emitSignedIn(tester);

      expect(probe.emitted, [AuthChangeEvent.signedIn],
          reason: '대조군 — signedIn은 정말 나갔다');
      // 여기까지는 고치기 전에도 참이다 — mounted 검사가 돌려보낸다. 이 묶음의 세 테스트가 눈에
      // 보이는 것을 먼저, 배달을 맨 끝에 보는 까닭이다: 구독을 안 끊는 코드는 맨 끝 줄에서만 걸린다.
      expect(routes.changes, changesBefore, reason: '화면 전환 0건');
      expect(_HomeProbe.created, 0);
      expect(find.text(_open), findsOneWidget, reason: '바닥 화면 그대로');
      expect(tester.takeException(), isNull);
      expect(probe.delivered, isEmpty, reason: '사라진 화면의 구독에는 배달되지 않는다');
    });

    testProbed('홈으로 보내고 사라진 뒤 signedIn이 또 와도 — 배달 0, 홈은 한 번 그대로',
        (tester) async {
      await pumpApp(tester, const AuthScreen());
      await loginOnScreen(tester);
      expect(find.text(_home), findsOneWidget);
      expect(find.byType(AuthScreen), findsNothing, reason: '로그인 화면은 교체되어 사라졌다');
      expect(_HomeProbe.created, 1);

      probe.reset();
      final changesBefore = routes.changes;
      await emitSignedIn(tester);

      expect(_passwordRequests, 2);
      expect(probe.emitted, [AuthChangeEvent.signedIn]);
      expect(routes.changes, changesBefore, reason: '화면 전환 0건');
      expect(routes.replaced, 1);
      expect(_HomeProbe.created, 1);
      expect(tester.takeException(), isNull);
      expect(probe.delivered, isEmpty, reason: '사라진 화면의 구독에는 배달되지 않는다');
    });

    testProbed('재설정 화면으로 보내고 사라진 뒤에도 — 배달 0, 재설정 화면 그대로', (tester) async {
      await pumpApp(tester, const AuthScreen());
      await askResetMailThenReturnViaLink(tester);
      expect(find.byType(ResetPasswordScreen), findsOneWidget);
      expect(find.byType(AuthScreen), findsNothing);

      probe.reset();
      final changesBefore = routes.changes;
      await emitSignedIn(tester);

      expect(probe.emitted, [AuthChangeEvent.signedIn]);
      expect(routes.changes, changesBefore, reason: '화면 전환 0건');
      expect(find.byType(ResetPasswordScreen), findsOneWidget);
      expect(_HomeProbe.created, 0);
      expect(tester.takeException(), isNull);
      expect(probe.delivered, isEmpty, reason: '사라진 화면의 구독에는 배달되지 않는다');
    });

    testProbed('로그인 → 로그아웃을 되풀이해도 쌓이지 않는다 — 배달은 늘 살아 있는 화면 하나 몫',
        (tester) async {
      await pumpApp(tester, const AuthScreen());

      // 첫 화면 — 살아 있는 화면 하나가 로그인 한 번에 받는 몫을 여기서 잰다.
      probe.reset();
      await loginOnScreen(tester);
      final oneScreen = probe.delivered.length;
      expect(oneScreen, greaterThan(0), reason: '대조군 — 살아 있는 화면에는 배달된다');
      expect(probe.delivered.toSet(), {AuthChangeEvent.signedIn});
      expect(_HomeProbe.created, 1);

      // 로그인 화면이 두 번째 · 세 번째 · 네 번째로 뜬다. 앞의 화면들은 전부 사라졌다.
      for (var screen = 2; screen <= 4; screen++) {
        await logoutToNewAuthScreen(tester);
        expect(find.byType(AuthScreen), findsOneWidget);

        probe.reset();
        await loginOnScreen(tester);

        expect(probe.emitted, [AuthChangeEvent.signedIn]);
        expect(probe.delivered.length, oneScreen,
            reason: '$screen번째 화면 — 사라진 화면 ${screen - 1}개의 몫이 더해지지 않는다');
        expect(_HomeProbe.created, screen, reason: '로그인마다 홈은 한 번');
      }
      expect(routes.replaced, 4);
      expect(tester.takeException(), isNull);
    });
  });

  // ── 2. 살아 있는 화면 (대조군 · 전과 같은 동작) ──────────────────────────────

  group('살아 있는 로그인 화면은 전과 같이 받는다', () {
    testProbed('대조군 — 로그인 화면이 한 번도 안 떴으면 배달 0 (세는 것은 화면의 구독뿐이다)',
        (tester) async {
      await pumpApp(tester, const _Host());

      probe.reset();
      await emitSignedIn(tester);

      expect(probe.emitted, [AuthChangeEvent.signedIn]);
      expect(probe.delivered, isEmpty);
    });

    testProbed('닫지 않은 화면에 signedIn이 오면 — 배달되고 홈으로 한 번', (tester) async {
      await pumpApp(tester, const _Host());
      await tester.tap(find.text(_open));
      await tester.pumpAndSettle();
      expect(find.byType(AuthScreen), findsOneWidget);

      probe.reset();
      await emitSignedIn(tester);

      expect(probe.emitted, [AuthChangeEvent.signedIn]);
      expect(probe.delivered, isNotEmpty);
      expect(probe.delivered.toSet(), {AuthChangeEvent.signedIn});
      expect(find.text(_home), findsOneWidget);
      expect(routes.replaced, 1);
      expect(_HomeProbe.created, 1);
    });

    testProbed('재설정 메일의 링크로 돌아오면 재설정 화면으로 한 번 — 홈으로는 안 간다', (tester) async {
      await pumpApp(tester, const AuthScreen());

      probe.reset();
      await askResetMailThenReturnViaLink(tester);

      expect(_recoverRequests, 1);
      expect(_linkExchanges, 1);
      expect(probe.emitted, [AuthChangeEvent.passwordRecovery]);
      expect(probe.delivered.toSet(), {AuthChangeEvent.passwordRecovery});
      expect(find.byType(ResetPasswordScreen), findsOneWidget);
      expect(find.text('새 비밀번호 설정'), findsOneWidget);
      expect(routes.replaced, 1);
      expect(_HomeProbe.created, 0);
      expect(tester.takeException(), isNull);
    });

    testProbed('홈으로 넘어가는 중에는 아직 듣는다 — 끊는 때는 화면이 사라질 때다', (tester) async {
      await pumpApp(tester, const AuthScreen());
      await emitSignedIn(tester, settle: false);
      // 홈으로 보냈고 화면이 넘어가는 중이다 — 로그인 화면은 아직 살아 있다.
      expect(routes.replaced, 1);
      expect(find.byType(AuthScreen), findsOneWidget);

      probe.reset();
      await emitSignedIn(tester, settle: false);
      expect(find.byType(AuthScreen), findsOneWidget);
      expect(probe.delivered, isNotEmpty, reason: '살아 있는 동안은 받는다');
      expect(routes.replaced, 1, reason: '받아도 홈은 한 번이다 (#101)');

      await tester.pumpAndSettle();
      expect(find.byType(AuthScreen), findsNothing, reason: '다 넘어가 사라졌다');

      probe.reset();
      await emitSignedIn(tester);
      expect(probe.emitted, [AuthChangeEvent.signedIn]);
      expect(probe.delivered, isEmpty, reason: '사라진 뒤에는 받지 않는다');
      expect(routes.replaced, 1);
      expect(_HomeProbe.created, 1);
    });

    testProbed('화면이 사라질 때 끊는 것은 제 구독뿐이다 — 뒤에 뜬 화면은 계속 듣는다', (tester) async {
      // 앞의 화면은 뒤의 화면이 만들어진 다음에 치워진다(같은 프레임) — 구독을 화면들이 나눠 쓰면
      // 앞 화면의 정리가 뒤 화면의 구독을 끊는다.
      await pumpApp(tester, const AuthScreen());
      await pumpApp(tester, const AuthScreen());
      expect(find.byType(AuthScreen), findsOneWidget);

      probe.reset();
      await emitSignedIn(tester);

      expect(probe.emitted, [AuthChangeEvent.signedIn]);
      expect(probe.delivered, isNotEmpty, reason: '살아 있는 화면은 받는다');
      expect(find.text(_home), findsOneWidget);
      expect(routes.replaced, 1);
      expect(_HomeProbe.created, 1);
    });
  });
}
