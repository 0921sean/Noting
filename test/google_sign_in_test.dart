// 'Google로 계속하기' (#97)
//
// 실제 구글 계정으로 로그인해 보는 것은 여기서 못 한다(구글 계정 선택 창도, 진짜 Supabase도
// 없다). 여기서 지키는 것은 앱 쪽 약속이다.
//
//  1) 클라이언트 ID가 비어 있으면 버튼이 없고 플러그인도 부르지 않는다 — 설정 전 빌드가 안전한가.
//  2) 계정 선택 창을 닫으면(취소) 화면이 누르기 전 그대로인가.
//  3) 새 계정에만 가입 이벤트(`sign_up`, method=google)와 가입 직후 문항이 가는가 —
//     전부터 있던 계정, 이메일 계정에 구글이 붙은 사람에게는 안 간다.
//  4) '사용 통계 보내기'를 끄면 한 건도 안 나가는가.
//  5) 실패는 한국어 한 문장으로만 보이는가 — 서버 · 플러그인의 영어 문장이 새지 않는다.
//  6) 로그아웃 · 계정 삭제 때 기기의 구글 로그인 상태도 지우는가 — 그리고 그게 실패해도
//     로그아웃은 끝나는가.
//  7) 버튼이 구글 브랜드 가이드의 값(흰 바탕 · 테두리 · 글자색 · 표준 색 G)인가.
//
// 가짜로 바꾼 것은 화면 밖 넷이다(signup_source_test와 같은 방법): 구글 계정 선택 창
// (GoogleSignInPlatform — 채널을 흉내 내지 않고 플랫폼 구현을 갈아 끼운다. 그래서 앱이 부르는
// google_sign_in 7.x의 Dart 쪽 코드는 진짜가 돈다), Supabase(가짜 HTTP 클라이언트가 서버 노릇),
// PostHog 전송(debugSink), 기기 저장소. 그리고 홈 화면 — HomeScreen은 테스트에서 못 띄워서
// AuthScreen.debugHomeBuilder로 자리만 바꾼다.
//
// 가짜 서버가 돌려주는 응답의 모양은 supabase/auth에서 읽은 것이다(master `513f514`,
// 2026-12-25): 토큰 응답은 `internal/tokens/service.go` AccessTokenResponse, 새 계정 · 기존 계정 ·
// 이메일 계정에 붙는 경우의 갈림은 `internal/models/linking.go` DetermineAccountLinking.
// **운영 서버에 요청해 본 것은 아니다.**

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_sign_in_platform_interface/google_sign_in_platform_interface.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:noting/screens/auth_screen.dart';
import 'package:noting/screens/google_continue_button.dart';
import 'package:noting/screens/settings_screen.dart';
import 'package:noting/services/analytics_service.dart';
import 'package:noting/services/google_auth_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

// ── 기대값: 앱의 상수를 가져다 쓰지 않고 여기 따로 적는다 ─────────────────────────

/// 버튼 글자. 리드 지시(이슈 #97)에서 옮겨 적었다.
const _label = 'Google로 계속하기';

/// 구글 브랜드 가이드의 Light 테마 값(2026-12-25에 읽음).
const _guideFill = Color(0xFFFFFFFF);
const _guideStroke = Color(0xFF747775);
const _guideText = Color(0xFF1F1F1F);

/// 구글이 내려주는 버튼 자산 `web_light_rd_na.svg`의 네 `<path>` — 색과 `d`를 글자 그대로.
/// (캔버스 40×40, 로고는 (10,10)~(30,30). google/ground-platform 레포에 올라 있는 사본에서
/// 받았고, developers.google.com의 같은 그림과 네 경로의 처음 · 끝 · 색이 같은 것을 확인했다.)
const _officialG = <(Color, String)>[
  (
    Color(0xFF4285F4),
    'M29.6 20.2273C29.6 19.5182 29.5364 18.8364 29.4182 18.1818H20V22.05H25.3818C25.15 23.3 24.4455 24.3591 23.3864 25.0682V27.5773H26.6182C28.5091 25.8364 29.6 23.2727 29.6 20.2273Z'
  ),
  (
    Color(0xFF34A853),
    'M20 30C22.7 30 24.9636 29.1045 26.6181 27.5773L23.3863 25.0682C22.4909 25.6682 21.3454 26.0227 20 26.0227C17.3954 26.0227 15.1909 24.2636 14.4045 21.9H11.0636V24.4909C12.7091 27.7591 16.0909 30 20 30Z'
  ),
  (
    Color(0xFFFBBC04),
    'M14.4045 21.9C14.2045 21.3 14.0909 20.6591 14.0909 20C14.0909 19.3409 14.2045 18.7 14.4045 18.1V15.5091H11.0636C10.3864 16.8591 10 18.3864 10 20C10 21.6136 10.3864 23.1409 11.0636 24.4909L14.4045 21.9Z'
  ),
  (
    Color(0xFFE94235),
    'M20 13.9773C21.4681 13.9773 22.7863 14.4818 23.8227 15.4727L26.6909 12.6045C24.9591 10.9909 22.6954 10 20 10C16.0909 10 12.7091 12.2409 11.0636 15.5091L14.4045 18.1C15.1909 15.7364 17.3954 13.9773 20 13.9773Z'
  ),
];

/// 테스트에서 쓰는 가짜 웹 클라이언트 ID(진짜 값이 아니다).
const _clientId = '000000000000-test.apps.googleusercontent.com';

/// 가입 직후 문항(#93)이 기기에 남기는 표시 — signup_source_test와 같은 이름.
const _askedKey = 'signup_source_asked';
const _question = 'Noting을 어디서 알게 되셨나요?';

const _home = '홈 자리';

// ── 가짜 구글 계정 선택 창 ───────────────────────────────────────────────────────

class _FakeGoogle extends GoogleSignInPlatform {
  final inits = <InitParameters>[];
  int authenticates = 0;
  int signOuts = 0;
  int disconnects = 0;
  int authorizations = 0;

  /// 계정을 고르는 대신 던질 것. null이면 [idToken]을 가진 계정을 돌려준다.
  Object? authenticateError;
  String? idToken = 'fake-google-id-token';

  /// 있으면 계정 선택 창이 '떠 있는' 것처럼 여기서 기다린다.
  Completer<void>? gate;

  /// 창이 떠 있는 동안 벌어지는 일(다른 길로 로그인됨 등)을 흉내 낸다.
  Future<void> Function()? whileOpen;

  Object? signOutError;
  bool signOutHangs = false;

  @override
  Future<void> init(InitParameters params) async => inits.add(params);

  @override
  bool supportsAuthenticate() => true;

  @override
  Future<AuthenticationResults> authenticate(
      AuthenticateParameters params) async {
    authenticates++;
    if (gate != null) await gate!.future;
    if (whileOpen != null) await whileOpen!();
    if (authenticateError != null) throw authenticateError!;
    return AuthenticationResults(
      user: const GoogleSignInUserData(
        email: 'someone@gmail.com',
        id: 'google-sub-0001',
        displayName: '아무개',
        photoUrl: 'https://example.com/p.png',
      ),
      authenticationTokens: AuthenticationTokenData(idToken: idToken),
    );
  }

  @override
  Future<AuthenticationResults?>? attemptLightweightAuthentication(
          AttemptLightweightAuthenticationParameters params) =>
      throw StateError('앱은 조용한 자동 로그인을 부르지 않는다');

  @override
  bool authorizationRequiresUserInteraction() => false;

  @override
  Future<ClientAuthorizationTokenData?> clientAuthorizationTokensForScopes(
      ClientAuthorizationTokensForScopesParameters params) async {
    authorizations++;
    return null;
  }

  @override
  Future<ServerAuthorizationTokenData?> serverAuthorizationTokensForScopes(
      ServerAuthorizationTokensForScopesParameters params) async {
    authorizations++;
    return null;
  }

  @override
  Future<void> signOut(SignOutParams params) {
    signOuts++;
    if (signOutHangs) return Completer<void>().future;
    if (signOutError != null) return Future.error(signOutError!);
    return Future.value();
  }

  @override
  Future<void> disconnect(DisconnectParams params) async => disconnects++;
}

// ── 가짜 서버 ────────────────────────────────────────────────────────────────

enum _Reply {
  /// 처음 들어온 구글 계정 — 서버가 계정을 새로 만들었다.
  newAccount,

  /// 전에 구글로 가입한 사람이 다시 들어왔다.
  returningGoogle,

  /// 이메일로 가입해 둔 사람이 같은 주소의 구글 계정으로 들어왔다 — 서버가 그 계정에 잇는다.
  linkedToEmailAccount,

  /// Supabase 대시보드에서 Google 제공자를 아직 안 켰다.
  providerDisabled,

  /// 대시보드의 Client ID와 토큰의 aud가 다르다 — 코드 없이 영어 문장만 오는 오류.
  badAudience,

  /// 구글이 이메일을 미인증으로 알려 줬다.
  unverifiedEmail,

  /// 서버 장애.
  serverError,

  /// 연결 자체가 안 된다.
  offline,
}

_Reply _reply = _Reply.returningGoogle;

/// id_token으로 들어온 요청의 본문들.
final _idTokenRequests = <Map<String, dynamic>>[];

/// 이메일 + 비밀번호 로그인을 받아 줄지(기본은 거절).
bool _passwordLoginSucceeds = false;
int _passwordRequests = 0;

/// 이메일 가입(`/signup`)이 세션을 바로 주는지 (#101). 기본은 지금 운영 설정처럼 주지 않는다 —
/// 확인 메일을 기다리는 사용자만 돌려준다. true는 메일 확인을 끈 서버다.
bool _signUpGivesSession = false;
int _signUpRequests = 0;

/// 메일의 링크로 돌아왔을 때 주소의 code를 세션으로 바꾸는 요청 수 (#101).
int _mailLinkExchanges = 0;

/// 계정 삭제(Edge Function `delete_account`) 요청 수와, 서버가 받아 줄지(기본은 받아 준다).
int _deleteAccountRequests = 0;
bool _deleteAccountSucceeds = true;

const _userId = '00000000-0000-4000-8000-000000000097';

Map<String, dynamic> _identity(String provider, String createdAt) => {
      'identity_id':
          '00000000-0000-4000-8000-0000000000${provider == 'google' ? 'a1' : 'a2'}',
      'id': provider == 'google' ? 'google-sub-0001' : _userId,
      'user_id': _userId,
      'identity_data': {'email': 'someone@gmail.com', 'sub': 'x'},
      'provider': provider,
      'last_sign_in_at': createdAt,
      'created_at': createdAt,
      'updated_at': createdAt,
    };

/// 세션이 든 토큰 응답. [createdAt]은 계정을 만든 시각, [signedInAt]은 이번 로그인 시각.
Map<String, dynamic> _session({
  required String createdAt,
  required String? signedInAt,
  List<String>? providers = const ['google'],
}) =>
    {
      'access_token': 'test-access-token',
      'token_type': 'bearer',
      'expires_in': 3600,
      'refresh_token': 'test-refresh-token',
      'user': {
        'id': _userId,
        'aud': 'authenticated',
        'role': 'authenticated',
        'email': 'someone@gmail.com',
        'email_confirmed_at': createdAt,
        'app_metadata': {
          'provider': providers?.first ?? 'google',
          'providers': providers ?? ['google'],
        },
        'user_metadata': {'name': '아무개', 'picture': 'https://example.com/p.png'},
        if (providers != null)
          'identities': [for (final p in providers) _identity(p, createdAt)],
        'created_at': createdAt,
        if (signedInAt != null) 'last_sign_in_at': signedInAt,
      },
    };

const _now = '2026-12-25T03:00:00.500000Z';

/// 이메일 가입 응답 (#101). 메일 확인을 쓰는 서버는 세션 없이 사용자만 돌려준다 — identities가
/// 하나면 새 계정이다(signup_source_test의 가짜 서버와 같은 모양). 끈 서버는 세션째로 준다.
Map<String, dynamic> _signUpResponse() {
  final session =
      _session(createdAt: _now, signedInAt: _now, providers: ['email']);
  if (_signUpGivesSession) return session;
  return Map<String, dynamic>.of(session['user'] as Map<String, dynamic>)
    ..remove('email_confirmed_at')
    ..remove('last_sign_in_at')
    ..['confirmation_sent_at'] = _now;
}

Map<String, dynamic> _sessionFor(_Reply reply) => switch (reply) {
      // 계정을 만든 바로 그 요청에서 세션이 나온다 — 두 시각이 1초 안이다.
      _Reply.newAccount =>
        _session(createdAt: '2026-12-25T03:00:00.100000Z', signedInAt: _now),
      _Reply.returningGoogle =>
        _session(createdAt: '2026-11-02T09:00:00Z', signedInAt: _now),
      _Reply.linkedToEmailAccount => _session(
          createdAt: '2026-10-11T12:00:00Z',
          signedInAt: _now,
          providers: ['email', 'google'],
        ),
      _ => throw StateError('세션이 없는 응답이다'),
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
    if (grant == 'id_token') {
      _idTokenRequests.add(jsonDecode(request.body) as Map<String, dynamic>);
      switch (_reply) {
        case _Reply.providerDisabled:
          return json(400, {
            'code': 400,
            'error_code': 'provider_disabled',
            'msg': 'Provider (issuer "https://accounts.google.com") is not enabled',
          });
        case _Reply.badAudience:
          return json(400, {
            'error': 'invalid request',
            'error_description':
                'Unacceptable audience in id_token: [000000000000-test.apps.googleusercontent.com]',
          });
        case _Reply.unverifiedEmail:
          return json(422, {
            'code': 422,
            'error_code': 'provider_email_needs_verification',
            'msg':
                'Unverified email with google. Verify the email with google in order to sign in',
          });
        case _Reply.serverError:
          return json(500, {'code': 500, 'msg': 'boom'});
        case _Reply.offline:
          throw http.ClientException('Failed host lookup', request.url);
        default:
          return json(200, _sessionFor(_reply));
      }
    }
    if (grant == 'password') {
      _passwordRequests++;
      if (_passwordLoginSucceeds) {
        return json(
            200,
            _session(
              createdAt: '2026-10-11T12:00:00Z',
              signedInAt: _now,
              providers: ['email'],
            ));
      }
      return json(400, {
        'code': 400,
        'error_code': 'invalid_credentials',
        'msg': 'Invalid login credentials',
      });
    }
  }
  if (request.method == 'POST' && path == '/auth/v1/token' && grant == 'pkce') {
    _mailLinkExchanges++;
    return json(
        200,
        _session(
          createdAt: '2026-12-25T02:50:00Z',
          signedInAt: _now,
          providers: ['email'],
        ));
  }
  if (request.method == 'POST' && path == '/auth/v1/signup') {
    _signUpRequests++;
    return json(200, _signUpResponse());
  }
  if (request.method == 'POST' && path == '/auth/v1/logout') {
    return http.Response('', 204, request: request);
  }
  if (request.method == 'POST' && path == '/functions/v1/delete_account') {
    _deleteAccountRequests++;
    // 본문을 JSON으로 주지 않는다 — 함수 클라이언트는 JSON 본문을 다른 isolate에서 풀어서,
    // 테스트 시계 안에서는 그 답이 돌아오지 않는다. 앱은 상태 코드만 본다.
    return _deleteAccountSucceeds
        ? http.Response('', 200, request: request)
        : http.Response('boom', 500, request: request);
  }
  return http.Response('unexpected ${request.method} ${request.url}', 500,
      request: request);
}

/// PKCE 값 저장소 대역 — 기본 저장소는 테스트 시계 밖에서 준비가 끝난다(signup_source_test와 같다).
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

/// 화면 전환을 센다 — 홈이 몇 번 띄워졌는지.
class _RouteCounter extends NavigatorObserver {
  int replaced = 0;

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) =>
      replaced++;
}

/// 홈 자리 — 몇 번 **만들어졌는지** 센다 (#101). 진짜 HomeScreen은 만들어질 때(initState)
/// 처음 읽기를 시작하므로, 이 수가 곧 그 읽기가 나가는 횟수다.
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

// ── 공식 SVG 경로를 그대로 그리는 대조용 그림 ─────────────────────────────────────

/// `d` 문자열 → Path. 그 파일이 쓰는 명령(M C L H V Z, 전부 절대 좌표)만 안다.
Path _pathFromSvg(String d) {
  final tokens = RegExp(r'[A-Za-z]|-?\d*\.?\d+')
      .allMatches(d)
      .map((m) => m.group(0)!)
      .toList();
  final path = Path();
  var i = 0;
  var x = 0.0, y = 0.0;
  double next() => double.parse(tokens[i++]);
  while (i < tokens.length) {
    final command = tokens[i++];
    switch (command) {
      case 'M':
        x = next();
        y = next();
        path.moveTo(x, y);
      case 'L':
        x = next();
        y = next();
        path.lineTo(x, y);
      case 'H':
        x = next();
        path.lineTo(x, y);
      case 'V':
        y = next();
        path.lineTo(x, y);
      case 'C':
        final x1 = next(), y1 = next(), x2 = next(), y2 = next();
        x = next();
        y = next();
        path.cubicTo(x1, y1, x2, y2, x, y);
      case 'Z':
        path.close();
      default:
        throw StateError('이 테스트가 모르는 SVG 명령: $command');
    }
  }
  return path;
}

class _OfficialGPainter extends CustomPainter {
  const _OfficialGPainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 20, size.height / 20);
    canvas.translate(-10, -10);
    for (final (color, d) in _officialG) {
      canvas.drawPath(_pathFromSvg(d), Paint()..color = color);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _FakeGoogle google;
  late GoogleSignInPlatform realGoogle;
  late _RouteCounter routes;

  // [이벤트 이름, 속성] 쌍 — 나간 순서대로.
  final sent = <List<Object>>[];

  /// 앱을 켠 것처럼 — 기기에 [stored]가 저장된 상태에서 시작한다.
  Future<void> boot([Map<String, Object> stored = const {}]) async {
    SharedPreferences.setMockInitialValues(stored);
    await AnalyticsService.initialize();
  }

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
    realGoogle = GoogleSignInPlatform.instance;
    google = _FakeGoogle();
    GoogleSignInPlatform.instance = google;
    GoogleAuthService.debugReset();
    GoogleAuthService.debugWebClientId = _clientId;

    routes = _RouteCounter();
    AuthScreen.debugHomeBuilder =
        (_) => const Scaffold(body: Center(child: Text(_home)));

    _reply = _Reply.returningGoogle;
    _idTokenRequests.clear();
    _passwordLoginSucceeds = false;
    _passwordRequests = 0;
    _signUpGivesSession = false;
    _signUpRequests = 0;
    _mailLinkExchanges = 0;
    _deleteAccountRequests = 0;
    _deleteAccountSucceeds = true;

    sent.clear();
    AnalyticsService.debugSink = (event, props) => sent.add([event, props]);
    await boot(); // 저장된 값 없음 = 새로 깐 앱, 사용 통계 켬
  });

  tearDown(() async {
    AnalyticsService.debugSink = null;
    AuthScreen.debugHomeBuilder = null;
    GoogleAuthService.debugReset();
    GoogleSignInPlatform.instance = realGoogle;
    // 세션을 남기면 다음 테스트의 로그인 화면이 '로그인됨'을 물려받아 곧장 홈으로 간다.
    await Supabase.instance.client.auth.signOut();
  });

  Future<void> pumpApp(
    WidgetTester tester,
    Widget home, {
    Size size = const Size(1080, 2340),
    double textScale = 1,
    Brightness brightness = Brightness.light,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      key: UniqueKey(),
      theme: ThemeData(useMaterial3: true, brightness: brightness),
      navigatorObservers: [routes],
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: home,
    ));
    await tester.pumpAndSettle();
  }

  Future<void> openAuth(WidgetTester tester, {bool signUpTab = false}) async {
    await pumpApp(tester, const AuthScreen());
    if (signUpTab) {
      await tester.tap(find.text('회원가입'));
      await tester.pumpAndSettle();
    }
  }

  Future<void> tapGoogle(WidgetTester tester) async {
    await tester.ensureVisible(find.text(_label));
    await tester.tap(find.text(_label));
    await tester.pumpAndSettle();
  }

  List<String> eventNames() => [for (final e in sent) e.first as String];

  // ── 1. 버튼이 보이는가 ─────────────────────────────────────────────────────

  group('버튼 — 클라이언트 ID가 있어야 보인다', () {
    testWidgets('ID가 비어 있으면 버튼이 없다 — 로그인 탭에도 가입 탭에도', (tester) async {
      GoogleAuthService.debugWebClientId = '';
      await openAuth(tester);

      expect(find.text(_label), findsNothing);
      expect(find.byType(GoogleContinueButton), findsNothing);
      expect(find.byType(GoogleGLogo), findsNothing);
      expect(find.text('또는'), findsNothing, reason: '버튼이 없으면 나눔줄도 없다');

      await tester.tap(find.text('회원가입'));
      await tester.pumpAndSettle();
      expect(find.byType(GoogleContinueButton), findsNothing);

      // 이메일 쪽은 그대로다.
      expect(find.widgetWithText(TextField, '이메일'), findsOneWidget);
      expect(find.byIcon(Icons.person_add_alt_1_rounded), findsOneWidget);
      expect(google.inits, isEmpty, reason: '버튼이 없는 빌드는 플러그인을 건드리지 않는다');
    });

    testWidgets('빈칸뿐인 ID도 빈 것이다', (tester) async {
      GoogleAuthService.debugWebClientId = '   ';
      await openAuth(tester);
      expect(find.byType(GoogleContinueButton), findsNothing);
    });

    testWidgets('ID가 있으면 로그인 탭 · 가입 탭 둘 다에 같은 버튼이 있다', (tester) async {
      await openAuth(tester);
      expect(find.text(_label), findsOneWidget);
      expect(find.byType(GoogleGLogo), findsOneWidget);
      expect(find.text('또는'), findsOneWidget);
      // 이메일 로그인 버튼 아래에 있다.
      expect(tester.getTopLeft(find.byType(GoogleContinueButton)).dy,
          greaterThan(tester.getBottomLeft(find.byType(FilledButton)).dy));

      await tester.tap(find.text('회원가입'));
      await tester.pumpAndSettle();
      expect(find.text(_label), findsOneWidget);
      expect(find.byType(GoogleGLogo), findsOneWidget);
      expect(google.authenticates, 0, reason: '보이기만 해서는 구글을 부르지 않는다');
    });

    testWidgets('안드로이드가 아니면 ID가 있어도 없다 — iOS는 설정이 따로 필요하다', (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      try {
        expect(GoogleAuthService.isAvailable, isFalse);
        await openAuth(tester);
        expect(find.byType(GoogleContinueButton), findsNothing);
      } finally {
        debugDefaultTargetPlatformOverride = null;
      }
      expect(GoogleAuthService.isAvailable, isTrue, reason: '대조군 — 안드로이드에서는 보인다');
    });

    testWidgets('작은 화면 · 큰 글자에서도 넘치지 않고 눌린다', (tester) async {
      await pumpApp(tester, const AuthScreen(),
          size: const Size(1080, 1920), textScale: 2);
      expect(tester.takeException(), isNull);
      await tapGoogle(tester);
      expect(find.text(_home), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  // ── 2. 버튼의 모양 (구글 브랜드 가이드) ────────────────────────────────────

  group('버튼 모양 — 구글 브랜드 가이드의 Light 테마', () {
    Future<Uint8List> capture(WidgetTester tester, Key key) async {
      final boundary =
          tester.renderObject<RenderRepaintBoundary>(find.byKey(key));
      late Uint8List bytes;
      await tester.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: 3);
        final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
        bytes = data!.buffer.asUint8List();
        image.dispose();
      });
      return bytes;
    }

    for (final brightness in Brightness.values) {
      testWidgets('흰 바탕 · 회색 테두리 1px · 짙은 글자 — 앱 테마가 ${brightness.name}여도',
          (tester) async {
        await pumpApp(
            tester,
            Scaffold(
                body: Center(child: GoogleContinueButton(onPressed: () {}))),
            brightness: brightness);

        final style =
            tester.widget<OutlinedButton>(find.byType(OutlinedButton)).style!;
        for (final states in <Set<WidgetState>>[
          {},
          {WidgetState.disabled},
          {WidgetState.pressed},
        ]) {
          expect(style.backgroundColor!.resolve(states), _guideFill,
              reason: '$states');
          expect(style.side!.resolve(states),
              const BorderSide(color: _guideStroke, width: 1),
              reason: '$states');
          expect(style.foregroundColor!.resolve(states), _guideText,
              reason: '$states');
        }
        final text = tester.widget<Text>(find.text(_label)).style!;
        expect(text.color, _guideText);
        expect(text.fontSize, 14);
        expect(text.fontWeight, FontWeight.w500);
        expect(text.fontSize! * text.height!, closeTo(20, 0.001),
            reason: '가이드의 14/20');
      });
    }

    testWidgets('로고는 글자 왼쪽에 있고, 간격은 가이드의 10이다', (tester) async {
      await pumpApp(
          tester,
          Scaffold(
              body: Center(child: GoogleContinueButton(onPressed: () {}))));
      final logo = tester.getRect(find.byType(GoogleGLogo));
      final text = tester.getRect(find.text(_label));
      expect(logo.size, const Size(20, 20));
      expect(text.left - logo.right, closeTo(10, 0.01));
      final button = tester.getRect(find.byType(OutlinedButton));
      expect(logo.left - button.left, greaterThanOrEqualTo(12));
      expect(button.right - text.right, greaterThanOrEqualTo(12));
    });

    testWidgets('G 로고가 구글이 내려주는 자산의 경로와 픽셀까지 같다', (tester) async {
      const ours = Key('ours'), official = Key('official');
      await pumpApp(
        tester,
        const Scaffold(
          backgroundColor: Colors.white,
          body: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              RepaintBoundary(key: ours, child: GoogleGLogo(size: 20)),
              RepaintBoundary(
                key: official,
                child: SizedBox.square(
                  dimension: 20,
                  child: CustomPaint(painter: _OfficialGPainter()),
                ),
              ),
            ],
          ),
        ),
      );

      final a = await capture(tester, ours);
      final b = await capture(tester, official);
      expect(a.length, 60 * 60 * 4);
      expect(a, b, reason: '앱이 그린 G와 공식 경로로 그린 G가 달라졌다');

      // 빈 그림끼리 같은 것이 아닌지 — 네 색이 제자리에 있다(20×20 칸의 좌표, 3배로 찍힘).
      Color at(double x, double y) {
        final i = ((y * 3).round() * 60 + (x * 3).round()) * 4;
        return Color.fromARGB(a[i + 3], a[i], a[i + 1], a[i + 2]);
      }

      expect(at(10, 2), const Color(0xFFE94235), reason: '위 — 빨강');
      expect(at(15, 10), const Color(0xFF4285F4), reason: '오른쪽 가로대 — 파랑');
      expect(at(10, 18), const Color(0xFF34A853), reason: '아래 — 초록');
      expect(at(2, 10), const Color(0xFFFBBC04), reason: '왼쪽 — 노랑');
      expect(at(6, 10).a, 0, reason: '가운데 왼쪽은 비어 있다');
    });

    testWidgets('누를 수 없는 동안에도 로고 · 색을 흐리게 하지 않는다', (tester) async {
      const key = Key('button');
      Future<Uint8List> shot(VoidCallback? onPressed) async {
        await pumpApp(
            tester,
            Scaffold(
              body: Center(
                child: RepaintBoundary(
                    key: key,
                    child: GoogleContinueButton(onPressed: onPressed)),
              ),
            ));
        return capture(tester, key);
      }

      final enabled = await shot(() {});
      final disabled = await shot(null);
      expect(disabled, enabled);
    });
  });

  // ── 3. 로그인 흐름 ─────────────────────────────────────────────────────────

  group('전부터 있던 계정 — 그냥 들어간다', () {
    testWidgets('구글로 다시 들어온 사람: 홈으로, 가입 이벤트 · 문항 없음', (tester) async {
      _reply = _Reply.returningGoogle;
      await openAuth(tester);
      await tapGoogle(tester);

      expect(find.text(_home), findsOneWidget);
      expect(find.text(_question), findsNothing);
      expect(sent, [
        [r'$identify', <String, Object>{}],
      ]);
      expect(routes.replaced, 1, reason: '홈은 한 번만 띄운다');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(_askedKey), isNull, reason: '안 물었으면 물었다고 적지 않는다');
    });

    testWidgets('이메일로 가입해 둔 계정에 구글이 붙은 사람: 새 가입이 아니다', (tester) async {
      _reply = _Reply.linkedToEmailAccount;
      await openAuth(tester);
      await tapGoogle(tester);

      expect(find.text(_home), findsOneWidget);
      expect(find.text(_question), findsNothing);
      expect(eventNames(), [r'$identify']);
    });

    testWidgets('가입 탭에서 눌러도 같다 — 탭이 가입 여부를 정하지 않는다', (tester) async {
      _reply = _Reply.returningGoogle;
      await openAuth(tester, signUpTab: true);
      await tapGoogle(tester);

      expect(find.text(_home), findsOneWidget);
      expect(eventNames(), [r'$identify']);
    });
  });

  group('이메일 로그인은 그대로다 — 구글 버튼이 있어도', () {
    Future<void> emailLogin(WidgetTester tester) async {
      await tester.enterText(
          find.widgetWithText(TextField, '이메일'), 'someone@gmail.com');
      await tester.enterText(find.widgetWithText(TextField, '비밀번호'), 'abcdefgh');
      await tester.tap(find.byType(FilledButton));
      await tester.pumpAndSettle();
    }

    testWidgets('이메일 + 비밀번호로 들어가면 홈으로 간다 — 구글은 부르지 않는다', (tester) async {
      _passwordLoginSucceeds = true;
      await openAuth(tester);
      await emailLogin(tester);

      expect(_passwordRequests, 1);
      expect(find.text(_home), findsOneWidget);
      expect(find.text(_question), findsNothing);
      expect(eventNames(), [r'$identify']);
      expect(google.inits, isEmpty);
      expect(google.authenticates, 0);
      expect(_idTokenRequests, isEmpty);
      // 고치기 전에는 2였다 (#101) — _submit과 signedIn 리스너가 한 번씩 띄웠다.
      expect(routes.replaced, 1, reason: '홈은 한 번만 띄운다');
    });

    testWidgets('틀린 비밀번호의 안내도 그대로다', (tester) async {
      await openAuth(tester);
      await emailLogin(tester);

      expect(find.text('이메일 또는 비밀번호가 틀렸어요'), findsOneWidget);
      expect(find.text(_home), findsNothing);
      // 구글 버튼은 그대로 눌린다.
      expect(tester.widget<OutlinedButton>(find.byType(OutlinedButton)).onPressed,
          isNotNull);
    });
  });

  // 홈으로 보내는 곳은 넷이다 — signedIn 리스너 · _submit · 구글 흐름 둘. 로그인 한 번에 둘이
  // 겹쳐도 화면 교체는 한 번이어야 한다. 구글 쪽은 다른 묶음들이 본다(routes.replaced == 1).
  // 여기서는 이메일 쪽과, 화면이 아니라 리스너가 보내는 길(메일의 링크)을 본다.
  //
  // 메일의 링크는 이렇게 흉내 낸다: 실제로는 기기가 링크를 앱에 넘기고(app_links) supabase_flutter가
  // 받아 `getSessionFromUrl`을 부른다 — 주소의 code를 세션으로 바꾸고 signedIn을 내보낸다.
  // 그 함수를 직접 부른다. **기기의 링크 수신은 여기 없다.**
  group('홈은 한 번만 띄운다 (#101)', () {
    const mailNotice = '확인 메일을 보냈어요';

    setUp(() {
      _HomeProbe.created = 0;
      AuthScreen.debugHomeBuilder = (_) => const _HomeProbe();
    });

    Future<void> submitEmail(WidgetTester tester, {bool settle = true}) async {
      await tester.enterText(
          find.widgetWithText(TextField, '이메일'), 'someone@gmail.com');
      await tester.enterText(find.widgetWithText(TextField, '비밀번호'), 'abcdefgh');
      await tester.tap(find.byType(FilledButton));
      settle ? await tester.pumpAndSettle() : await tester.pump();
    }

    /// 메일의 확인 링크를 눌러 앱으로 돌아왔다 — 화면은 누르지 않고 signedIn만 온다.
    Future<void> returnViaMailLink(WidgetTester tester) async {
      final exchanged = Supabase.instance.client.auth.getSessionFromUrl(
          Uri.parse('io.supabase.noting://login-callback/?code=test-auth-code'));
      await tester.pumpAndSettle();
      await exchanged;
    }

    void expectHomeOnce() {
      expect(find.text(_home), findsOneWidget);
      expect(routes.replaced, 1, reason: '화면 교체는 한 번');
      expect(_HomeProbe.created, 1, reason: '홈 화면이 만들어지는 것도 한 번');
    }

    testWidgets('이메일 로그인 — 홈 화면은 한 번만 만들어진다', (tester) async {
      _passwordLoginSucceeds = true;
      await openAuth(tester);
      await submitEmail(tester);

      expect(_passwordRequests, 1);
      expectHomeOnce();
      expect(eventNames(), [r'$identify']);
    });

    testWidgets('가입 → 문항 → 확인 메일 안내 → 메일의 링크로 돌아옴: 홈 한 번', (tester) async {
      await openAuth(tester, signUpTab: true);
      await submitEmail(tester);

      // 여기까지는 #93 그대로다 — 문항이 먼저, 답한 뒤에 확인 메일 안내. 홈으로 가지 않는다.
      expect(_signUpRequests, 1);
      expect(find.text(_question), findsOneWidget);
      expect(find.textContaining(mailNotice), findsNothing);
      await tester.tap(find.text('지인 소개'));
      await tester.pumpAndSettle();
      expect(find.textContaining(mailNotice), findsOneWidget);
      expect(find.text('돌아왔어요?'), findsOneWidget);
      expect(routes.replaced, 0);
      expect(_HomeProbe.created, 0);

      await returnViaMailLink(tester);

      expect(_mailLinkExchanges, 1);
      expect(_passwordRequests, 0, reason: '화면의 로그인 버튼은 누르지 않았다');
      expectHomeOnce();
      expect(sent, [
        ['sign_up', {'method': 'email'}],
        ['signup_source', {'source': 'friend'}],
      ]);
    });

    testWidgets('앱을 다시 켠 뒤 메일의 링크로 돌아옴 — 이 화면에서는 아무것도 누르지 않았다: 홈 한 번',
        (tester) async {
      await openAuth(tester, signUpTab: true);
      await submitEmail(tester);
      await tester.tap(find.text('건너뛰기'));
      await tester.pumpAndSettle();

      // 새 로그인 화면 — 이 화면의 _submit은 한 번도 돌지 않는다. 홈으로 보낼 것은 리스너뿐이다.
      await openAuth(tester);
      expect(find.text('돌아왔어요?'), findsOneWidget);
      expect(routes.replaced, 0);

      await returnViaMailLink(tester);

      expect(_mailLinkExchanges, 1);
      expect(_passwordRequests, 0);
      expectHomeOnce();
    });

    testWidgets('문항이 떠 있는 동안 메일의 링크로 돌아옴: 답을 기다리지 않고 홈 한 번', (tester) async {
      await openAuth(tester, signUpTab: true);
      await submitEmail(tester);
      expect(find.text(_question), findsOneWidget);

      await returnViaMailLink(tester);

      expectHomeOnce();
      expect(find.text(_question), findsNothing);
      expect(find.byType(SnackBar), findsNothing,
          reason: '기다리던 _submit은 화면이 사라진 것을 보고 그냥 끝난다');
      expect(sent, [
        ['sign_up', {'method': 'email'}],
      ], reason: '답하지 않은 것을 건너뛰었다고 보내지 않는다');
      expect(tester.takeException(), isNull);
    });

    testWidgets('가입이 세션을 바로 주는 서버(메일 확인 끔): 홈 한 번, 문항 없음', (tester) async {
      _signUpGivesSession = true;
      await openAuth(tester, signUpTab: true);
      await submitEmail(tester);

      expect(_signUpRequests, 1);
      expectHomeOnce();
      expect(find.text(_question), findsNothing);
      expect(find.byType(SnackBar), findsNothing);
      expect(sent, [
        ['sign_up', {'method': 'email'}],
        [r'$identify', <String, Object>{}],
      ]);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(_askedKey), isNull);
    });

    testWidgets('홈으로 넘어가는 사이에 signedIn이 한 번 더 와도 홈은 한 번이다', (tester) async {
      _passwordLoginSucceeds = true;
      await openAuth(tester);
      await submitEmail(tester, settle: false);
      // 로그인은 끝났고 화면이 넘어가는 중이다 — 로그인 화면이 아직 살아서 signedIn을 듣는다.
      expect(find.byType(AuthScreen), findsOneWidget);
      expect(routes.replaced, greaterThan(0));

      final again = Supabase.instance.client.auth
          .signInWithPassword(email: 'someone@gmail.com', password: 'abcdefgh');
      await tester.pumpAndSettle();
      await again;

      expect(_passwordRequests, 2);
      expectHomeOnce();
    });
  });

  group('서버에 넘기는 것', () {
    testWidgets('웹 클라이언트 ID로 한 번 준비하고, ID 토큰 하나만 넘긴다', (tester) async {
      await openAuth(tester);
      await tapGoogle(tester);

      expect(google.inits, hasLength(1));
      expect(google.inits.single.serverClientId, _clientId);
      expect(google.inits.single.clientId, isNull,
          reason: '안드로이드는 clientId를 쓰지 않는다(패키지 이름 + 서명 지문으로 식별)');
      expect(google.inits.single.nonce, isNull);
      expect(google.authenticates, 1);
      expect(google.authorizations, 0, reason: '액세스 토큰을 청하지 않는다 — 두 번째 창이 없다');

      expect(_idTokenRequests, hasLength(1));
      final body = _idTokenRequests.single;
      expect(body['provider'], 'google');
      expect(body['id_token'], 'fake-google-id-token');
      expect(body['access_token'], isNull);
      expect(body['nonce'], isNull,
          reason: '토큰에 nonce가 없는데 nonce를 보내면 서버가 거절한다');
    });

    testWidgets('두 번 로그인해도 플러그인 준비는 한 번이다', (tester) async {
      google.authenticateError =
          const GoogleSignInException(code: GoogleSignInExceptionCode.canceled);
      await openAuth(tester);
      await tapGoogle(tester);
      await tapGoogle(tester);

      expect(google.authenticates, 2);
      expect(google.inits, hasLength(1));
    });
  });

  group('새 계정 — 가입 이벤트와 문항', () {
    setUp(() => _reply = _Reply.newAccount);

    testWidgets('문항이 먼저 뜬다 — 홈은 답한 뒤에', (tester) async {
      await openAuth(tester);
      await tapGoogle(tester);

      expect(find.text(_question), findsOneWidget);
      expect(find.text(_home), findsNothing, reason: '순서: 계정 고름 → 문항 → 홈');
      expect(routes.replaced, 0);
      expect(sent, [
        ['sign_up', {'method': 'google'}],
      ], reason: '문항을 보기만 해서는 signup_source · \$identify가 나가지 않는다');

      await tester.tap(find.text('인스타그램 스토리 · 공유된 플래너 이미지'));
      await tester.pumpAndSettle();

      expect(sent, [
        ['sign_up', {'method': 'google'}],
        ['signup_source', {'source': 'shared_image'}],
        [r'$identify', <String, Object>{}],
      ]);
      expect(find.text(_home), findsOneWidget);
      expect(find.text(_question), findsNothing);
      expect(routes.replaced, 1);
      expect(find.byType(SnackBar), findsNothing,
          reason: '구글 가입에는 확인 메일 안내가 없다');
    });

    testWidgets('건너뛰어도 홈으로 간다 — skipped 한 건', (tester) async {
      await openAuth(tester);
      await tapGoogle(tester);
      await tester.tap(find.text('건너뛰기'));
      await tester.pumpAndSettle();

      expect(sent, [
        ['sign_up', {'method': 'google'}],
        ['signup_source', {'source': 'skipped'}],
        [r'$identify', <String, Object>{}],
      ]);
      expect(find.text(_home), findsOneWidget);
    });

    testWidgets('뒤로 가기도 건너뛰기다 — 앱이 닫히지 않고 홈으로 간다', (tester) async {
      await openAuth(tester);
      await tapGoogle(tester);
      expect(await tester.binding.handlePopRoute(), isTrue);
      await tester.pumpAndSettle();

      expect(eventNames(), ['sign_up', 'signup_source', r'$identify']);
      expect(find.text(_home), findsOneWidget);
    });

    testWidgets('이 기기에서 이미 물었으면 다시 묻지 않는다 — 가입 이벤트는 나간다', (tester) async {
      await boot({_askedKey: true});
      await openAuth(tester);
      await tapGoogle(tester);

      expect(find.text(_question), findsNothing);
      expect(find.text(_home), findsOneWidget);
      expect(sent, [
        ['sign_up', {'method': 'google'}],
        [r'$identify', <String, Object>{}],
      ]);
    });

    testWidgets('물으면 기기에 적는다 — 이메일 가입의 문항과 같은 이름에', (tester) async {
      await openAuth(tester);
      await tapGoogle(tester);
      expect(find.text(_question), findsOneWidget);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(_askedKey), isTrue);
    });

    testWidgets('전송이 실패해도(예외) 로그인은 끝까지 간다', (tester) async {
      AnalyticsService.debugSink =
          (event, props) => throw StateError('전송 실패 흉내');
      await openAuth(tester);
      await tapGoogle(tester);
      expect(find.text(_question), findsOneWidget);
      await tester.tap(find.text('기타'));
      await tester.pumpAndSettle();

      expect(find.text(_home), findsOneWidget);
    });
  });

  group('사용 통계를 끄면 0건', () {
    setUp(() => AnalyticsService.setUsageStatsEnabled(false));

    testWidgets('새 계정: 가입 이벤트도 문항도 없이 홈으로', (tester) async {
      _reply = _Reply.newAccount;
      await openAuth(tester);
      await tapGoogle(tester);

      expect(sent, isEmpty);
      expect(find.text(_question), findsNothing, reason: '답이 어디로도 안 가는 물음은 하지 않는다');
      expect(find.text(_home), findsOneWidget);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(_askedKey), isNull);
    });

    testWidgets(r'기존 계정: $identify도 안 나간다', (tester) async {
      _reply = _Reply.returningGoogle;
      await openAuth(tester);
      await tapGoogle(tester);

      expect(sent, isEmpty);
      expect(find.text(_home), findsOneWidget);
    });

    test('대조군 — 켜져 있으면 sign_up이 나간다', () async {
      await AnalyticsService.setUsageStatsEnabled(true);
      await AnalyticsService.signUp(SignUpMethod.google);
      expect(sent, hasLength(1));
    });
  });

  // ── 4. 취소 ────────────────────────────────────────────────────────────────

  group('취소 — 계정 선택 창을 닫으면 누르기 전 그대로', () {
    setUp(() => google.authenticateError =
        const GoogleSignInException(code: GoogleSignInExceptionCode.canceled));

    for (final signUpTab in [false, true]) {
      testWidgets('${signUpTab ? '가입' : '로그인'} 탭: 화면 · 입력 · 탭이 그대로, 아무 말도 없다',
          (tester) async {
        await openAuth(tester, signUpTab: signUpTab);
        await tester.enterText(
            find.widgetWithText(TextField, '이메일'), 'typed@example.com');
        await tester.enterText(
            find.widgetWithText(TextField, '비밀번호'), 'abcdefgh');
        await tapGoogle(tester);

        expect(google.authenticates, 1, reason: '대조군 — 창은 떴다');
        expect(find.text(_home), findsNothing);
        expect(find.text(_question), findsNothing);
        expect(find.byType(SnackBar), findsNothing, reason: '취소는 오류가 아니다');
        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(routes.replaced, 0);
        // 탭 · 입력이 그대로다.
        expect(find.text(signUpTab ? '새 계정 만들기' : '돌아왔어요?'), findsOneWidget);
        expect(find.text('typed@example.com'), findsOneWidget);
        expect(
            tester
                .widget<TextField>(find.widgetWithText(TextField, '비밀번호'))
                .controller!
                .text,
            'abcdefgh');
        // 밖으로 나간 것이 없다.
        expect(sent, isEmpty);
        expect(_idTokenRequests, isEmpty);
        expect(Supabase.instance.client.auth.currentSession, isNull);
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getBool(_askedKey), isNull);
      });
    }

    testWidgets('취소한 뒤 다시 누를 수 있고, 이메일 로그인도 그대로 된다', (tester) async {
      await openAuth(tester);
      await tapGoogle(tester);
      expect(tester.widget<OutlinedButton>(find.byType(OutlinedButton)).onPressed,
          isNotNull);
      expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
          isNotNull);

      // 이번에는 계정을 고른다.
      google.authenticateError = null;
      await tapGoogle(tester);
      expect(google.authenticates, 2);
      expect(find.text(_home), findsOneWidget);
    });
  });

  // ── 5. 실패 ────────────────────────────────────────────────────────────────

  group('실패 — 한국어 한 문장, 화면은 그대로', () {
    final hangul = RegExp(r'[가-힣]');
    final latin = RegExp(r'[A-Za-z]');

    Future<String> failWith(WidgetTester tester, void Function() arrange) async {
      arrange();
      await openAuth(tester);
      await tapGoogle(tester);

      expect(find.byType(SnackBar), findsOneWidget);
      final message = tester
          .widget<Text>(find.descendant(
              of: find.byType(SnackBar), matching: find.byType(Text)))
          .data!;
      expect(message, matches(hangul));
      expect(message, isNot(matches(latin)), reason: '영어 원문이 새면 안 된다: $message');
      // 화면은 그대로이고 다시 누를 수 있다.
      expect(find.text(_home), findsNothing);
      expect(find.text(_question), findsNothing);
      expect(find.text('돌아왔어요?'), findsOneWidget);
      expect(tester.widget<OutlinedButton>(find.byType(OutlinedButton)).onPressed,
          isNotNull);
      expect(sent, isEmpty);
      expect(Supabase.instance.client.auth.currentSession, isNull);
      return message;
    }

    testWidgets('Supabase에서 구글을 아직 안 켰다', (tester) async {
      final message =
          await failWith(tester, () => _reply = _Reply.providerDisabled);
      expect(message, contains('아직 열려 있지 않아요'));
    });

    testWidgets('대시보드의 Client ID가 다르다 — 코드 없는 영어 오류', (tester) async {
      final message = await failWith(tester, () => _reply = _Reply.badAudience);
      expect(message, contains('구글 로그인에 실패했어요'));
    });

    testWidgets('구글이 이메일을 미인증으로 알려 줬다', (tester) async {
      final message =
          await failWith(tester, () => _reply = _Reply.unverifiedEmail);
      expect(message, contains('인증되지 않아'));
    });

    for (final reply in [_Reply.serverError, _Reply.offline]) {
      testWidgets('서버에 닿지 못했다 (${reply.name})', (tester) async {
        final message = await failWith(tester, () => _reply = reply);
        expect(message, contains('네트워크'));
      });
    }

    for (final code in [
      GoogleSignInExceptionCode.clientConfigurationError,
      GoogleSignInExceptionCode.providerConfigurationError,
      GoogleSignInExceptionCode.uiUnavailable,
      GoogleSignInExceptionCode.interrupted,
      GoogleSignInExceptionCode.unknownError,
      GoogleSignInExceptionCode.userMismatch,
    ]) {
      testWidgets('플러그인이 실패를 알렸다 (${code.name})', (tester) async {
        await failWith(
            tester,
            () => google.authenticateError = GoogleSignInException(
                code: code, description: 'No credential available: [28433]'));
        expect(_idTokenRequests, isEmpty, reason: '토큰이 없으면 서버에 가지 않는다');
      });
    }

    testWidgets('플러그인이 모르는 예외를 던졌다', (tester) async {
      await failWith(tester,
          () => google.authenticateError = StateError('PlatformException(x)'));
    });

    testWidgets('계정은 골랐는데 ID 토큰이 없다 — 서버에 가지 않는다', (tester) async {
      await failWith(tester, () => google.idToken = null);
      expect(_idTokenRequests, isEmpty);
    });

    testWidgets('서버가 거절하면 구글 쪽 로그인 상태를 지운다 — 다음에 계정을 다시 고르게', (tester) async {
      await failWith(tester, () => _reply = _Reply.providerDisabled);
      expect(google.signOuts, 1);
    });

    testWidgets('실패한 뒤 다시 눌러 성공할 수 있다', (tester) async {
      await failWith(tester, () => _reply = _Reply.serverError);
      _reply = _Reply.returningGoogle;
      await tapGoogle(tester);
      expect(find.text(_home), findsOneWidget);
    });

    test('errorMessage — 어떤 실패에도 영어가 섞이지 않는다', () {
      final failures = <Object>[
        for (final code in GoogleSignInExceptionCode.values)
          GoogleSignInException(code: code, description: 'english description'),
        AuthRetryableFetchException(message: 'SocketException: Failed host lookup'),
        for (final code in [
          'provider_disabled',
          'provider_email_needs_verification',
          'email_exists',
          'signup_disabled',
          'user_banned',
          'over_request_rate_limit',
          'something_new',
          null,
        ])
          AuthApiException('Some english message', statusCode: '400', code: code),
        const AuthException('An error occurred on token verification.'),
        StateError('boom'),
        'just a string',
      ];
      for (final failure in failures) {
        final message = GoogleAuthService.errorMessage(failure);
        expect(message, matches(hangul), reason: '$failure');
        expect(message, isNot(matches(latin)), reason: '$failure → $message');
      }
    });
  });

  // ── 6. 진행 중 ─────────────────────────────────────────────────────────────

  group('계정 선택 창이 떠 있는 동안', () {
    testWidgets('다시 눌러도 창은 하나, 이메일 로그인 · 탭 전환도 잠긴다', (tester) async {
      google.gate = Completer<void>();
      await openAuth(tester);
      await tester.enterText(
          find.widgetWithText(TextField, '이메일'), 'typed@example.com');
      await tester.enterText(find.widgetWithText(TextField, '비밀번호'), 'abcdefgh');
      await tester.ensureVisible(find.text(_label));
      await tester.tap(find.text(_label));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(google.authenticates, 1);
      expect(tester.widget<OutlinedButton>(find.byType(OutlinedButton)).onPressed,
          isNull);
      expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
          isNull);
      // 진행 표시는 구글 버튼 쪽에 있다 — 이메일 로그인 버튼이 도는 것처럼 보이면 안 된다.
      expect(
          find.descendant(
              of: find.byType(GoogleContinueButton),
              matching: find.byType(CircularProgressIndicator)),
          findsOneWidget);
      expect(
          find.descendant(
              of: find.byType(FilledButton),
              matching: find.byType(CircularProgressIndicator)),
          findsNothing);

      await tester.tap(find.text(_label), warnIfMissed: false);
      await tester.tap(find.text('회원가입'));
      // 키보드의 완료 키 — 버튼이 잠겨 있어도 이 길로는 _submit에 닿는다.
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();

      expect(google.authenticates, 1);
      expect(find.text('돌아왔어요?'), findsOneWidget, reason: '탭이 안 바뀐다');
      expect(_passwordRequests, 0, reason: '이메일 로그인이 같이 나가지 않는다');

      google.gate!.complete();
      await tester.pumpAndSettle();
      expect(find.text(_home), findsOneWidget);
      expect(routes.replaced, 1);
    });

    testWidgets('화면이 다시 그려지기 전에 한 번 더 눌려도 창은 하나다', (tester) async {
      // 버튼이 잠기는 것은 다음 프레임이다. 그 전에 누름이 한 번 더 들어오면 잠긴 버튼이 아니라
      // _continueWithGoogle의 첫 줄이 막아야 한다(변형 M37이 이 테스트 없이는 살아남았다).
      google.gate = Completer<void>();
      await openAuth(tester);
      final press =
          tester.widget<OutlinedButton>(find.byType(OutlinedButton)).onPressed!;
      press();
      press();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(google.authenticates, 1);

      google.gate!.complete();
      await tester.pumpAndSettle();
      expect(find.text(_home), findsOneWidget);
      expect(routes.replaced, 1);
    });

    testWidgets('그 사이 다른 길로 로그인이 됐으면(메일의 링크) 취소해도 홈으로 간다', (tester) async {
      // 구글 로그인 중에는 signedIn을 흘려보내므로, 취소로 끝날 때 대신 보내 줘야 한다.
      _passwordLoginSucceeds = true;
      google.whileOpen = () => Supabase.instance.client.auth
          .signInWithPassword(email: 'someone@gmail.com', password: 'abcdefgh');
      google.authenticateError =
          const GoogleSignInException(code: GoogleSignInExceptionCode.canceled);
      await openAuth(tester);
      await tapGoogle(tester);

      expect(Supabase.instance.client.auth.currentSession, isNotNull);
      expect(find.text(_home), findsOneWidget);
      expect(routes.replaced, 1);
      expect(find.byType(SnackBar), findsNothing);
    });
  });

  // ── 7. 새 계정 판정 ────────────────────────────────────────────────────────

  group('isNewAccount — 확실할 때만 새 계정이다', () {
    AuthResponse response({
      required String createdAt,
      required String? signedInAt,
      List<String>? providers = const ['google'],
    }) =>
        AuthResponse.fromJson(_session(
            createdAt: createdAt, signedInAt: signedInAt, providers: providers));

    const created = '2026-12-25T03:00:00Z';

    for (final (name, signedInAt, expected) in <(String, String?, bool)>[
      ('같은 순간', '2026-12-25T03:00:00Z', true),
      ('0.4초 뒤', '2026-12-25T03:00:00.400000Z', true),
      ('10초 뒤 — 경계', '2026-12-25T03:00:10Z', true),
      ('11초 뒤', '2026-12-25T03:00:11Z', false),
      ('한 시간 뒤', '2026-12-25T04:00:00Z', false),
      ('54일 뒤', '2027-02-17T03:00:00Z', false),
      ('1초 앞(시계가 엇갈림)', '2026-12-25T02:59:59Z', true),
      ('한 시간 앞', '2026-12-25T02:00:00Z', false),
      ('마지막 로그인 시각이 없다', null, false),
      ('마지막 로그인 시각을 못 읽는다', '어제', false),
    ]) {
      test('만든 시각 대비 마지막 로그인이 $name → ${expected ? '새 계정' : '기존'}', () {
        expect(
            GoogleAuthService.isNewAccount(
                response(createdAt: created, signedInAt: signedInAt)),
            expected);
      });
    }

    test('시각대 표기가 달라도 같은 순간이면 새 계정이다', () {
      expect(
          GoogleAuthService.isNewAccount(response(
              createdAt: '2026-12-25T03:00:00Z',
              signedInAt: '2026-12-25T12:00:01+09:00')),
          isTrue);
    });

    test('만든 시각을 못 읽으면 기존으로 본다', () {
      expect(
          GoogleAuthService.isNewAccount(
              response(createdAt: '', signedInAt: created)),
          isFalse);
    });

    test('이메일 로그인이 이미 달려 있으면 시각이 가까워도 새 계정이 아니다', () {
      expect(
          GoogleAuthService.isNewAccount(response(
              createdAt: created,
              signedInAt: created,
              providers: ['email', 'google'])),
          isFalse);
    });

    test('identities를 안 돌려줘도 시각으로 판정한다', () {
      expect(
          GoogleAuthService.isNewAccount(
              response(createdAt: created, signedInAt: created, providers: null)),
          isTrue);
    });

    test('사용자가 없는 응답은 새 계정이 아니다', () {
      expect(GoogleAuthService.isNewAccount(AuthResponse()), isFalse);
    });

    test('가짜 서버의 세 응답이 뜻한 대로 갈린다', () {
      bool isNew(_Reply reply) => GoogleAuthService.isNewAccount(
          AuthResponse.fromJson(_sessionFor(reply)));
      expect(isNew(_Reply.newAccount), isTrue);
      expect(isNew(_Reply.returningGoogle), isFalse);
      expect(isNew(_Reply.linkedToEmailAccount), isFalse);
    });
  });

  // ── 8. sign_up의 method ────────────────────────────────────────────────────

  group('sign_up — method 속성', () {
    test('값은 이 둘뿐이다', () {
      // PostHog에서 이 문자열로 가른다. enum을 고치면 여기서 걸린다.
      expect(SignUpMethod.values.map((m) => m.wire), ['email', 'google']);
    });

    test('방법마다 이벤트 하나 — 이름은 sign_up, 속성은 method 하나뿐', () async {
      for (final (method, wire) in [
        (SignUpMethod.email, 'email'),
        (SignUpMethod.google, 'google'),
      ]) {
        sent.clear();
        await AnalyticsService.signUp(method);
        expect(sent, [
          ['sign_up', {'method': wire}],
        ]);
      }
    });

    test('이름 · 이메일 · 프로필 사진은 어떤 이벤트에도 실리지 않는다', () async {
      // 구글이 알려 준 값은 PostHog로 가지 않는다 — sign_up에 실리는 것은 method뿐이다.
      await AnalyticsService.signUp(SignUpMethod.google);
      final props = sent.single[1] as Map;
      expect(props.keys, ['method']);
    });
  });

  // ── 9. 로그아웃 · 계정 삭제 ────────────────────────────────────────────────

  group('로그아웃 · 계정 삭제 — 기기의 구글 로그인 상태도 지운다', () {
    Future<void> openSettings(WidgetTester tester) async {
      await pumpApp(tester, const SettingsScreen());
    }

    Future<void> logOut(WidgetTester tester) async {
      await tester.tap(find.text('로그아웃'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, '로그아웃'));
      await tester.pump();
    }

    testWidgets('로그아웃하면 구글 쪽도 한 번 지우고 로그인 화면으로 간다', (tester) async {
      await openSettings(tester);
      await logOut(tester);
      await tester.pumpAndSettle();

      expect(google.signOuts, 1);
      expect(google.disconnects, 0);
      expect(find.byType(AuthScreen), findsOneWidget);
      expect(find.text('로그아웃하지 못했어요. 다시 시도해주세요'), findsNothing);
    });

    testWidgets('로그아웃을 취소하면 구글 쪽도 건드리지 않는다', (tester) async {
      await openSettings(tester);
      await tester.tap(find.text('로그아웃'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, '취소'));
      await tester.pumpAndSettle();

      expect(google.signOuts, 0);
      expect(find.byType(SettingsScreen), findsOneWidget);
    });

    testWidgets('구글 버튼이 없는 빌드(ID 빔)에서는 플러그인을 부르지 않는다', (tester) async {
      GoogleAuthService.debugWebClientId = '';
      await openSettings(tester);
      await logOut(tester);
      await tester.pumpAndSettle();

      expect(google.inits, isEmpty);
      expect(google.signOuts, 0);
      expect(find.byType(AuthScreen), findsOneWidget);
    });

    testWidgets('구글 쪽 정리가 실패해도 로그아웃은 끝난다', (tester) async {
      google.signOutError = StateError('Google Play 서비스 없음');
      await openSettings(tester);
      await logOut(tester);
      await tester.pumpAndSettle();

      expect(google.signOuts, 1);
      expect(find.byType(AuthScreen), findsOneWidget);
      expect(find.text('로그아웃하지 못했어요. 다시 시도해주세요'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('구글 쪽이 답하지 않아도 로그아웃은 3초 안에 끝난다', (tester) async {
      google.signOutHangs = true;
      await openSettings(tester);
      await logOut(tester);
      await tester.pump(const Duration(seconds: 2));
      expect(find.byType(SettingsScreen), findsOneWidget, reason: '대조군 — 아직 기다리는 중');

      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.byType(AuthScreen), findsOneWidget);
    });

    // 계정 삭제 — 확인 창에 "삭제"라고 적고 [영구 삭제]. #100 전에는 확인 창이 닫히는 동안
    // 이미 dispose한 TextEditingController를 써서 여기서 눌러 볼 수 없었다(아래 소스 테스트만 있었다).
    Future<void> deleteAccount(WidgetTester tester,
        {String typed = '삭제', String button = '영구 삭제'}) async {
      await tester.scrollUntilVisible(find.text('계정 삭제'), 200,
          scrollable: find.byType(Scrollable).first);
      await tester.tap(find.text('계정 삭제'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, '삭제'), typed);
      await tester.tap(find.widgetWithText(TextButton, button));
      await tester.pumpAndSettle();
    }

    testWidgets('계정을 삭제하면 서버에 한 번 요청하고, 구글 쪽도 한 번 지우고, 로그인 화면으로 간다',
        (tester) async {
      await openSettings(tester);
      await deleteAccount(tester);

      expect(tester.takeException(), isNull);
      expect(_deleteAccountRequests, 1);
      expect(google.signOuts, 1);
      expect(google.disconnects, 0);
      expect(find.byType(AuthScreen), findsOneWidget);
      expect(find.byType(SettingsScreen), findsNothing);
      expect(find.text('계정 삭제 중...'), findsNothing);
    });

    testWidgets('삭제가 실패하면 알리고 설정 화면에 남는다 — 구글 쪽은 건드리지 않는다', (tester) async {
      _deleteAccountSucceeds = false;
      await openSettings(tester);
      await deleteAccount(tester);

      expect(tester.takeException(), isNull);
      expect(_deleteAccountRequests, 1);
      expect(google.signOuts, 0);
      expect(find.byType(SettingsScreen), findsOneWidget);
      expect(find.byType(AuthScreen), findsNothing);
      expect(find.text('계정 삭제 중...'), findsNothing);
      expect(find.textContaining('계정 삭제 실패'), findsOneWidget);
      await tester.pumpAndSettle(const Duration(seconds: 6)); // 안내가 내려갈 때까지
    });

    for (final typed in ['', '지우기', '삭제해', '계정 삭제', 'delete']) {
      testWidgets('"삭제"가 아닌 것("$typed")을 적고 [영구 삭제]를 누르면 서버에 요청하지 않는다',
          (tester) async {
        await openSettings(tester);
        await deleteAccount(tester, typed: typed);

        expect(tester.takeException(), isNull);
        expect(_deleteAccountRequests, 0);
        expect(google.signOuts, 0);
        expect(find.byType(SettingsScreen), findsOneWidget);
        expect(find.byType(SnackBar), findsNothing);
      });
    }

    testWidgets('"삭제"라고 적었어도 [취소]를 누르면 서버에 요청하지 않는다', (tester) async {
      await openSettings(tester);
      await deleteAccount(tester, button: '취소');

      expect(tester.takeException(), isNull);
      expect(_deleteAccountRequests, 0);
      expect(google.signOuts, 0);
      expect(find.byType(SettingsScreen), findsOneWidget);
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('앞뒤에 빈칸이 붙은 " 삭제 "도 받는다 — 전과 같다', (tester) async {
      await openSettings(tester);
      await deleteAccount(tester, typed: ' 삭제 ');

      expect(tester.takeException(), isNull);
      expect(_deleteAccountRequests, 1);
      expect(find.byType(AuthScreen), findsOneWidget);
    });

    test('계정을 삭제해도 같은 정리를 한다 — 삭제가 성공한 뒤에만 (소스로도 본다)', () {
      // 위 세 테스트가 화면을 눌러 본다(#100부터). 이 테스트는 정리하는 줄이 로그아웃 · 계정 삭제
      // 두 군데뿐인지와 그 자리를 계속 본다.
      final source = File('lib/screens/settings_screen.dart').readAsStringSync();
      final body = source.substring(
          source.indexOf('Future<void> _deleteAccount() async {'),
          source.indexOf('String _z(int v)'));
      final failed = body.indexOf('if (errorMessage != null) {');
      final toAuth = body.indexOf('navigator.pushAndRemoveUntil(');
      final supabaseOut =
          body.indexOf('unawaited(Supabase.instance.client.auth.signOut());');
      final googleOut = body.indexOf('unawaited(GoogleAuthService.signOut());');
      expect([failed, toAuth, supabaseOut, googleOut], everyElement(isNot(-1)));
      expect(failed < toAuth && toAuth < supabaseOut && supabaseOut < googleOut,
          isTrue,
          reason: '삭제가 실패하면(return) 구글 쪽도 건드리지 않고, 성공하면 로그아웃과 같이 지운다');
      expect('GoogleAuthService.signOut()'.allMatches(source), hasLength(2),
          reason: '로그아웃 한 번, 계정 삭제 한 번');
    });

    testWidgets('로그아웃한 뒤의 로그인 화면에서 구글로 다시 들어갈 수 있다', (tester) async {
      await openSettings(tester);
      await logOut(tester);
      await tester.pumpAndSettle();
      await tapGoogle(tester);

      expect(find.text(_home), findsOneWidget);
      expect(google.inits, hasLength(1), reason: '로그아웃 때 준비한 것을 그대로 쓴다');
    });
  });

  // ── 10. 다른 길이 없는가 ───────────────────────────────────────────────────

  group('구글을 부르는 곳 · 가입을 세는 곳은 하나씩', () {
    String read(String path) => File(path).readAsStringSync();

    Set<String> filesMatching(Pattern pattern) => Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart'))
        .where((f) => f.readAsStringSync().contains(pattern))
        .map((f) => f.path.replaceAll(r'\', '/'))
        .toSet();

    test('google_sign_in 패키지를 쓰는 곳은 서비스 파일 하나다', () {
      expect(filesMatching('package:google_sign_in'),
          {'lib/services/google_auth_service.dart'});
    });

    test('ID 토큰 로그인을 부르는 곳도 그 파일 하나다', () {
      expect(filesMatching('signInWithIdToken('),
          {'lib/services/google_auth_service.dart'});
    });

    test('클라이언트 ID를 읽는 곳도 그 파일 하나다 — 화면은 isAvailable만 본다', () {
      expect(filesMatching('kGoogleWebClientId'), {
        'lib/config.dart', // 값
        'lib/services/google_auth_service.dart',
      });
    });

    test('가입 화면은 새 계정이라고 판정한 뒤에만 가입 이벤트 · 문항으로 간다', () {
      final auth = read('lib/screens/auth_screen.dart');
      final judge = auth.indexOf('if (GoogleAuthService.isNewAccount(res)) {');
      final signUp = auth.indexOf('AnalyticsService.signUp(SignUpMethod.google)');
      final ask = auth.indexOf('await _askSignupSourceAfterGoogle();');
      final close = auth.indexOf('}', ask);
      final identify = auth.indexOf('AnalyticsService.identify(userId)');
      expect([judge, signUp, ask, close, identify], everyElement(isNot(-1)));
      expect(judge < signUp && signUp < ask && ask < close && close < identify,
          isTrue,
          reason: '가입 이벤트와 문항은 새 계정 분기 안에, \$identify는 그 뒤에 있어야 한다');
      expect('SignUpMethod.google'.allMatches(auth), hasLength(1));
      expect('await _askSignupSourceAfterGoogle('.allMatches(auth), hasLength(1));
      expect('SignUpMethod.email'.allMatches(auth), hasLength(1));
    });

    test('sign_up은 _send를 지나는 한 줄에서만 나간다', () {
      final service = read('lib/services/analytics_service.dart');
      expect("'sign_up'".allMatches(service), hasLength(1));
      expect(service,
          contains("_send('sign_up', props: {'method': method.wire})"));
    });

    test('서비스 파일은 PostHog로 아무것도 보내지 않는다', () {
      final service = read('lib/services/google_auth_service.dart');
      expect(service, isNot(contains('analytics_service')));
      expect(service, isNot(contains('package:http')));
    });
  });
}
