// 가입 직후 한 문항 "Noting을 어디서 알게 되셨나요?" (#93)
//
// 채점표(docs/PRODUCT_DIRECTION.md 6.1절)의 "공유 이미지를 보고 설치"와 접는 기준 K5는 PostHog의
// `signup_source` 이벤트에서 `source = shared_image`인 수를 센다. 그래서 여기서 지키는 것은 넷이다.
//
//  1) 화면의 글자와 나가는 값이 맞는가 — "지인 소개"를 눌렀는데 `shared_image`가 나가면 K5가
//     거짓으로 채워진다. 화면 글자 → 값의 표를 **앱의 것을 가져다 쓰지 않고 여기 따로 적어**
//     ([_expected]) 진짜 화면을 눌러 대조한다.
//  2) 사용 통계를 끈 사람에게서는 한 건도 안 나가는가 — 건너뛰기도.
//  3) 가입한 사람에게만, 한 번만 뜨는가 — 로그인과 기존 사용자에게는 안 뜬다.
//  4) 어떤 경우에도 가입 흐름이 이어지는가 — 건너뛰기, 뒤로 가기, 전송 실패, 저장 실패.
//
// 3) · 4)는 진짜 AuthScreen에서 본다. 가짜로 바꾼 것은 화면 밖 셋이다(password_copy_test와 같다):
// Supabase(가짜 HTTP 클라이언트가 서버 노릇), PostHog 전송(debugSink), 기기 저장소.
// 가짜 서버가 돌려주는 가입 응답의 모양은 supabase/auth `internal/api/signup.go`에서 읽은 것이다 —
// 새 계정은 `identities`가 하나, 이미 가입된 주소는 빈 목록이다(2026-12-24에 읽음.
// 운영 서버에 요청해 본 것은 아니다).

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:noting/screens/auth_screen.dart';
import 'package:noting/screens/signup_source_question.dart';
import 'package:noting/services/analytics_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// 화면의 글자 → PostHog에 나가야 하는 `source` 값. 화면에 보이는 순서대로.
/// 리드 지시(이슈 #93)에서 옮겨 적은 것이다 — 앱의 표를 고치면 여기와 어긋나 깨진다.
const _expected = <String, String>{
  '지인 소개': 'friend',
  '인스타그램 스토리 · 공유된 플래너 이미지': 'shared_image',
  '플레이스토어 · 검색': 'search',
  '기타': 'other',
};
const _question = 'Noting을 어디서 알게 되셨나요?';
const _skip = '건너뛰기';

/// 기기에 적히는 이름. 앱이 이 이름을 바꾸면 이미 답한 사람에게 다시 묻게 되므로
/// 코드의 상수를 가져다 쓰지 않고 여기 따로 적어 둔다.
const _askedKey = 'signup_source_asked';

const _mailNotice = '확인 메일을 보냈어요';

// ── 가짜 서버 ────────────────────────────────────────────────────────────────

enum _Reply {
  /// 새 계정 — 확인 메일을 기다리는 사용자(세션 없음, identities 하나).
  newAccount,

  /// 이미 가입된 주소 — 오류 대신 identities가 빈 가짜 사용자(메일 확인을 쓰는 설정).
  existingAccount,

  /// 이미 가입된 주소 — 메일 확인을 안 쓰는 설정에서는 오류로 돌려준다.
  alreadyRegistered,

  /// 서버 장애.
  serverError,
}

_Reply _signUpReply = _Reply.newAccount;

const _userId = '00000000-0000-4000-8000-000000000093';

Map<String, dynamic> _userJson({required bool newAccount}) => {
      'id': _userId,
      'aud': 'authenticated',
      'role': newAccount ? 'authenticated' : '',
      'email': 'someone@example.com',
      'app_metadata': {
        'provider': 'email',
        'providers': ['email'],
      },
      'user_metadata': <String, dynamic>{},
      'identities': [
        if (newAccount)
          {
            'identity_id': '00000000-0000-4000-8000-0000000000aa',
            'id': _userId,
            'user_id': _userId,
            'identity_data': {'email': 'someone@example.com', 'sub': _userId},
            'provider': 'email',
            'last_sign_in_at': '2026-12-24T00:00:00Z',
            'created_at': '2026-12-24T00:00:00Z',
            'updated_at': '2026-12-24T00:00:00Z',
          },
      ],
      'created_at': '2026-12-24T00:00:00Z',
      'confirmation_sent_at': '2026-12-24T00:00:00Z',
    };

Future<http.Response> _serve(http.Request request) async {
  http.Response json(int status, Object body) => http.Response.bytes(
        utf8.encode(jsonEncode(body)),
        status,
        request: request,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );

  final path = request.url.path;
  if (request.method == 'POST' && path == '/auth/v1/signup') {
    return switch (_signUpReply) {
      _Reply.newAccount => json(200, _userJson(newAccount: true)),
      _Reply.existingAccount => json(200, _userJson(newAccount: false)),
      _Reply.alreadyRegistered => json(422, {
          'code': 422,
          'error_code': 'user_already_exists',
          'msg': 'User already registered',
        }),
      _Reply.serverError => json(500, {'code': 500, 'msg': 'boom'}),
    };
  }
  if (request.method == 'POST' && path == '/auth/v1/token') {
    // 로그인 — 성공시키면 화면이 HomeScreen으로 넘어가 버려서(테스트에서 못 띄운다) 거절한다.
    return json(400, {
      'code': 400,
      'error_code': 'invalid_credentials',
      'msg': 'Invalid login credentials',
    });
  }
  return http.Response('unexpected ${request.method} ${request.url}', 500,
      request: request);
}

/// 가입 때 쓰는 PKCE 값 저장소 대역 — 기본 저장소는 테스트 시계 밖에서 준비가 끝난다.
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

/// 쓰기가 실패하는 기기 저장소. [throws]면 예외를, 아니면 false를 돌려준다.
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
  TestWidgetsFlutterBinding.ensureInitialized();

  // [이벤트 이름, 속성] 쌍 — 나간 순서대로.
  final sent = <List<Object>>[];
  List<List<Object>> sourceEvents() =>
      sent.where((e) => e.first == 'signup_source').toList();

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
    sent.clear();
    _signUpReply = _Reply.newAccount;
    AnalyticsService.debugSink = (event, props) => sent.add([event, props]);
    await boot(); // 저장된 값 없음 = 새로 깐 앱, 사용 통계 켬
  });
  tearDown(() => AnalyticsService.debugSink = null);

  Future<void> pumpApp(WidgetTester tester, Widget home,
      {Size size = const Size(1080, 2340), double textScale = 1}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      key: UniqueKey(),
      theme: ThemeData(useMaterial3: true),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: home,
    ));
    await tester.pumpAndSettle();
  }

  // ── 1. 값과 이벤트 ─────────────────────────────────────────────────────────

  group('signup_source — 나가는 이름과 값', () {
    test('source 값은 이 다섯뿐이다', () {
      // PostHog에서 이 문자열로 거른다(K5는 shared_image를 센다). enum을 고치면 여기서 걸린다.
      expect(SignupSource.values.map((s) => s.wire),
          ['friend', 'shared_image', 'search', 'other', 'skipped']);
    });

    test('값마다 이벤트 하나 — 이름은 signup_source, 속성은 source 하나뿐', () async {
      for (final source in SignupSource.values) {
        sent.clear();
        await AnalyticsService.signupSource(source);
        expect(sent, [
          ['signup_source', {'source': source.wire}],
        ]);
      }
    });

    test('사용 통계를 끄면 어느 값도 안 나간다 — 건너뛰기도', () async {
      await AnalyticsService.signupSource(SignupSource.skipped);
      expect(sent, hasLength(1), reason: '대조군 — 켜져 있으면 나간다');

      sent.clear();
      await AnalyticsService.setUsageStatsEnabled(false);
      for (final source in SignupSource.values) {
        await AnalyticsService.signupSource(source);
      }
      expect(sent, isEmpty);
    });
  });

  // ── 2. 문항 화면 ───────────────────────────────────────────────────────────

  group('문항 화면', () {
    /// 문항만 띄운다. 돌려주는 함수는 onDone이 불린 횟수.
    Future<int Function()> openQuestion(WidgetTester tester,
        {Size size = const Size(1080, 2340), double textScale = 1}) async {
      var done = 0;
      await pumpApp(
        tester,
        Scaffold(
          body: SafeArea(child: SignupSourceQuestion(onDone: () => done++)),
        ),
        size: size,
        textScale: textScale,
      );
      return () => done;
    }

    testWidgets('질문, 선택지 넷, 건너뛰기가 이 순서로 보인다', (tester) async {
      await openQuestion(tester);

      final order = [_question, ..._expected.keys, _skip];
      double? above;
      for (final text in order) {
        expect(find.text(text), findsOneWidget, reason: text);
        final y = tester.getTopLeft(find.text(text)).dy;
        if (above != null) {
          expect(y, greaterThan(above), reason: '"$text"가 앞의 것보다 아래에 있어야 한다');
        }
        above = y;
      }
      // 고를 수 있는 것은 넷 + 건너뛰기뿐이다.
      expect(find.byType(OutlinedButton), findsNWidgets(_expected.length));
      expect(find.widgetWithText(TextButton, _skip), findsOneWidget);
    });

    testWidgets('직접 적는 칸이 없다', (tester) async {
      await openQuestion(tester);
      expect(find.byType(TextField), findsNothing);
      expect(find.byType(EditableText), findsNothing);
    });

    for (final MapEntry(key: label, value: wire) in _expected.entries) {
      testWidgets('"$label"을 누르면 source=$wire 한 건', (tester) async {
        final done = await openQuestion(tester);
        await tester.tap(find.text(label));
        await tester.pump();

        expect(sent, [
          ['signup_source', {'source': wire}],
        ]);
        expect(done(), 1);
      });
    }

    testWidgets('건너뛰기를 누르면 source=skipped 한 건', (tester) async {
      final done = await openQuestion(tester);
      await tester.tap(find.text(_skip));
      await tester.pump();

      expect(sent, [
        ['signup_source', {'source': 'skipped'}],
      ]);
      expect(done(), 1);
    });

    testWidgets('뒤로 가기도 건너뛰기다 — 화면이 닫히지 않고 skipped 한 건', (tester) async {
      final done = await openQuestion(tester);
      // 시스템 뒤로 가기. 막지 않으면 첫 화면이라 앱이 닫힌다.
      final handled = await tester.binding.handlePopRoute();
      await tester.pump();

      expect(handled, isTrue, reason: '앱이 뒤로 가기를 받아서 처리해야 한다(안 받으면 앱이 닫힌다)');
      expect(sent, [
        ['signup_source', {'source': 'skipped'}],
      ]);
      expect(done(), 1);
    });

    testWidgets('빠르게 여러 번 눌러도 한 건 — 처음 누른 것', (tester) async {
      final done = await openQuestion(tester);
      await tester.tap(find.text('기타'));
      await tester.tap(find.text('지인 소개'));
      await tester.tap(find.text(_skip));
      await tester.pump();

      expect(sent, [
        ['signup_source', {'source': 'other'}],
      ]);
      expect(done(), 1);
    });

    testWidgets('사용 통계를 꺼 둔 채 눌러도 0건 — 화면은 그대로 넘어간다', (tester) async {
      await AnalyticsService.setUsageStatsEnabled(false);
      final done = await openQuestion(tester);
      await tester.tap(find.text('인스타그램 스토리 · 공유된 플래너 이미지'));
      await tester.pump();

      expect(sent, isEmpty);
      expect(done(), 1);
    });

    testWidgets('전송이 실패해도(예외) 넘어간다', (tester) async {
      AnalyticsService.debugSink =
          (event, props) => throw StateError('전송 실패 흉내');
      final done = await openQuestion(tester);
      await tester.tap(find.text('플레이스토어 · 검색'));
      await tester.pump();

      expect(done(), 1);
      expect(tester.takeException(), isNull);
    });

    testWidgets('작은 화면 · 큰 글자에서도 넘치지 않고 건너뛰기까지 닿는다', (tester) async {
      // 360×640dp 폰에서 글자 크기를 두 배로.
      final done = await openQuestion(tester,
          size: const Size(1080, 1920), textScale: 2);
      expect(tester.takeException(), isNull);

      await tester.ensureVisible(find.text(_skip));
      await tester.pump();
      await tester.tap(find.text(_skip));
      await tester.pump();
      expect(done(), 1);
    });
  });

  // ── 3. 띄울지 말지 ─────────────────────────────────────────────────────────

  group('shouldAskSignupSource — 확실할 때만 묻는다', () {
    AuthResponse pending({required bool newAccount}) =>
        AuthResponse.fromJson(_userJson(newAccount: newAccount));

    test('새 계정(확인 메일 대기) → 묻는다, 그리고 물었다고 기기에 적는다', () async {
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(_askedKey), isNull);

      expect(await shouldAskSignupSource(pending(newAccount: true)), isTrue);
      expect(prefs.getBool(_askedKey), isTrue);
    });

    test('같은 기기에서 두 번째부터는 안 묻는다', () async {
      expect(await shouldAskSignupSource(pending(newAccount: true)), isTrue);
      expect(await shouldAskSignupSource(pending(newAccount: true)), isFalse);
    });

    test('앱을 껐다 켜도 이미 물은 기기에는 안 묻는다', () async {
      await boot({_askedKey: true});
      expect(await shouldAskSignupSource(pending(newAccount: true)), isFalse);
    });

    test('이미 가입된 주소(identities 빈 사용자) → 안 묻고, 기기에도 안 적는다', () async {
      expect(await shouldAskSignupSource(pending(newAccount: false)), isFalse);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(_askedKey), isNull,
          reason: '안 물었는데 물었다고 적으면, 나중에 새로 가입할 때 못 묻는다');
    });

    test('사용자가 없거나 identities를 모르면 안 묻는다', () async {
      expect(await shouldAskSignupSource(AuthResponse()), isFalse);
      final unknown = _userJson(newAccount: true)..remove('identities');
      expect(await shouldAskSignupSource(AuthResponse.fromJson(unknown)),
          isFalse);
    });

    test('세션이 바로 생긴 가입(메일 확인을 안 쓰는 설정) → 안 묻는다', () async {
      // 그 설정에서는 가입 화면이 곧장 홈으로 갈아 끼워져 문항을 띄울 자리가 없다.
      final signedIn = AuthResponse.fromJson({
        'access_token': 'test-access-token',
        'token_type': 'bearer',
        'expires_in': 3600,
        'refresh_token': 'test-refresh-token',
        'user': _userJson(newAccount: true),
      });
      expect(signedIn.session, isNotNull, reason: '대조군 — 세션이 있는 응답이어야 한다');
      expect(signedIn.user!.identities, isNotEmpty);
      expect(await shouldAskSignupSource(signedIn), isFalse);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(_askedKey), isNull);
    });

    test('사용 통계가 꺼져 있으면 안 묻는다 — 답이 어디로도 안 간다', () async {
      await AnalyticsService.setUsageStatsEnabled(false);
      expect(await shouldAskSignupSource(pending(newAccount: true)), isFalse);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(_askedKey), isNull);
    });

    for (final throws in [false, true]) {
      test('물었다고 적지 못하면(${throws ? '예외' : 'false'}) 안 묻는다 — 던지지도 않는다',
          () async {
        SharedPreferencesStorePlatform.instance = _FailingStore(throws: throws);
        expect(await shouldAskSignupSource(pending(newAccount: true)), isFalse);
      });
    }
  });

  // ── 4. 가입 화면에서 ───────────────────────────────────────────────────────

  group('가입 화면 — 언제 뜨고, 뜬 뒤에 어디로 가나', () {
    Future<void> submit(WidgetTester tester, {required bool signUp}) async {
      await pumpApp(tester, const AuthScreen());
      if (signUp) {
        await tester.tap(find.text('회원가입'));
        await tester.pumpAndSettle();
      }
      await tester.enterText(
          find.widgetWithText(TextField, '이메일'), 'someone@example.com');
      await tester.enterText(
          find.widgetWithText(TextField, '비밀번호'), 'abcdefgh');
      await tester.tap(find.byIcon(
          signUp ? Icons.person_add_alt_1_rounded : Icons.login_rounded));
      await tester.pumpAndSettle();
    }

    /// 가입 뒤 화면이 전과 같은 자리에 왔는가 — 확인 메일 안내 + 로그인 탭.
    void expectMailNotice() {
      expect(find.text(_question), findsNothing);
      expect(find.textContaining(_mailNotice), findsOneWidget);
      expect(find.text('돌아왔어요?'), findsOneWidget);
      expect(find.text('오류가 발생했어요. 다시 시도해봐요.'), findsNothing);
    }

    testWidgets('새로 가입하면 문항이 먼저 뜬다 — 확인 메일 안내는 답한 뒤에', (tester) async {
      await submit(tester, signUp: true);

      expect(find.text(_question), findsOneWidget);
      expect(find.textContaining(_mailNotice), findsNothing,
          reason: '순서: 가입 → 문항 → 확인 메일 안내');
      expect(find.byType(TextField), findsNothing, reason: '문항이 가입 칸을 대신한다');
      expect(sent, [
        ['sign_up', {'method': 'email'}],
      ], reason: '문항을 보기만 해서는 signup_source가 나가지 않는다');

      await tester.tap(find.text('인스타그램 스토리 · 공유된 플래너 이미지'));
      await tester.pumpAndSettle();

      expect(sent, [
        ['sign_up', {'method': 'email'}],
        ['signup_source', {'source': 'shared_image'}],
      ]);
      expectMailNotice();
    });

    for (final MapEntry(key: label, value: wire) in _expected.entries) {
      testWidgets('가입 화면에서도 "$label" → $wire', (tester) async {
        await submit(tester, signUp: true);
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();

        expect(sourceEvents(), [
          ['signup_source', {'source': wire}],
        ]);
        expectMailNotice();
      });
    }

    testWidgets('건너뛰어도 가입은 그대로 간다 — skipped 한 건', (tester) async {
      await submit(tester, signUp: true);
      await tester.tap(find.text(_skip));
      await tester.pumpAndSettle();

      expect(sourceEvents(), [
        ['signup_source', {'source': 'skipped'}],
      ]);
      expectMailNotice();
    });

    testWidgets('뒤로 가기를 눌러도 앱이 닫히지 않고 가입은 그대로 간다', (tester) async {
      await submit(tester, signUp: true);
      expect(await tester.binding.handlePopRoute(), isTrue);
      await tester.pumpAndSettle();

      expect(sourceEvents(), [
        ['signup_source', {'source': 'skipped'}],
      ]);
      expectMailNotice();
    });

    testWidgets('문항이 지나간 뒤의 뒤로 가기는 전과 같다 — 가입 화면이 막지 않는다', (tester) async {
      await submit(tester, signUp: true);
      await tester.tap(find.text(_skip));
      await tester.pumpAndSettle();
      sent.clear();

      // 첫 화면이라 앱이 받지 않는다(= 기기가 앱을 닫는다). 문항이 없을 때와 같다.
      expect(await tester.binding.handlePopRoute(), isFalse);
      expect(sent, isEmpty);
    });

    testWidgets('전송이 실패해도(예외) 가입은 그대로 간다', (tester) async {
      AnalyticsService.debugSink = (event, props) {
        if (event == 'signup_source') throw StateError('전송 실패 흉내');
      };
      await submit(tester, signUp: true);
      expect(find.text(_question), findsOneWidget);
      await tester.tap(find.text('기타'));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expectMailNotice();
    });

    testWidgets('로그인에는 안 뜬다', (tester) async {
      await submit(tester, signUp: false);

      expect(find.text(_question), findsNothing);
      expect(find.text('이메일 또는 비밀번호가 틀렸어요'), findsOneWidget);
      expect(sent, isEmpty);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(_askedKey), isNull);
    });

    testWidgets('이미 가입된 주소로 또 가입을 눌러도 안 뜬다 — 화면은 전과 같다', (tester) async {
      _signUpReply = _Reply.existingAccount;
      await submit(tester, signUp: true);

      expect(sourceEvents(), isEmpty);
      expectMailNotice();
    });

    testWidgets('가입이 거절되면 안 뜬다 — 이미 가입된 주소(오류로 돌려주는 설정)', (tester) async {
      _signUpReply = _Reply.alreadyRegistered;
      await submit(tester, signUp: true);

      expect(find.text(_question), findsNothing);
      expect(find.text('이미 가입된 이메일이에요. 로그인해봐요'), findsOneWidget);
      expect(sent, isEmpty);
    });

    testWidgets('가입이 실패하면 안 뜬다 — 서버 장애', (tester) async {
      _signUpReply = _Reply.serverError;
      await submit(tester, signUp: true);

      expect(find.text(_question), findsNothing);
      expect(find.textContaining(_mailNotice), findsNothing);
      expect(sent, isEmpty);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(_askedKey), isNull,
          reason: '가입이 안 됐는데 물었다고 적으면, 다시 가입할 때 못 묻는다');
    });

    testWidgets('한 기기에서 한 번만 — 답한 뒤 다시 가입해도 안 뜬다', (tester) async {
      await submit(tester, signUp: true);
      await tester.tap(find.text('지인 소개'));
      await tester.pumpAndSettle();

      await submit(tester, signUp: true);
      expectMailNotice();
      expect(sourceEvents(), [
        ['signup_source', {'source': 'friend'}],
      ]);
    });

    testWidgets('문항을 띄운 채 화면을 떠났다 돌아와 다시 가입해도 안 뜬다', (tester) async {
      await submit(tester, signUp: true);
      expect(find.text(_question), findsOneWidget);

      // 답하지 않고 화면이 바뀐다(메일의 링크로 돌아오거나 앱이 꺼진 경우).
      await submit(tester, signUp: true);
      expectMailNotice();
      expect(sourceEvents(), isEmpty, reason: '답하지 않은 것을 건너뛰었다고 보내지 않는다');
    });

    testWidgets('사용 통계를 꺼 둔 기기에서는 안 뜨고 0건 — 가입은 그대로 간다', (tester) async {
      await AnalyticsService.setUsageStatsEnabled(false);
      await submit(tester, signUp: true);

      expect(sent, isEmpty);
      expectMailNotice();
    });

    for (final throws in [false, true]) {
      testWidgets('기기 저장이 실패해도(${throws ? '예외' : 'false'}) 가입은 그대로 간다',
          (tester) async {
        SharedPreferencesStorePlatform.instance = _FailingStore(throws: throws);
        await submit(tester, signUp: true);

        expect(sourceEvents(), isEmpty);
        expectMailNotice();
      });
    }
  });

  // ── 5. 다른 길이 없는가 ────────────────────────────────────────────────────

  group('문항을 띄우는 곳 · 보내는 곳은 하나씩', () {
    String read(String path) => File(path).readAsStringSync();

    test('lib/ 안에서 문항을 띄우는 곳은 가입 화면 하나다', () {
      final users = Directory('lib')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'))
          .where((f) => RegExp(r'\bSignupSourceQuestion\(|\bshouldAskSignupSource\(')
              .hasMatch(f.readAsStringSync()))
          .map((f) => f.path.replaceAll(r'\', '/'))
          .toSet();
      expect(users, {
        'lib/screens/signup_source_question.dart', // 정의
        'lib/screens/auth_screen.dart',
      });
    });

    test('가입 화면은 가입 분기에서만 묻는다 — 로그인 분기에는 없다', () {
      final auth = read('lib/screens/auth_screen.dart');
      final login = auth.indexOf('.signInWithPassword(');
      final signUp = auth.indexOf('.auth.signUp(');
      final ask = auth.indexOf('await _askSignupSourceOnce(');
      final afterBranches = auth.indexOf('if (!mounted) return;', signUp);
      expect([login, signUp, ask, afterBranches], everyElement(isNot(-1)));
      expect(login < signUp && signUp < ask && ask < afterBranches, isTrue,
          reason: '묻는 줄은 signUp 호출과 그 분기의 끝 사이에 있어야 한다');
      expect('await _askSignupSourceOnce('.allMatches(auth), hasLength(1));
    });

    test('문항 파일은 AnalyticsService로만 보낸다 — HTTP를 직접 부르지 않는다', () {
      final question = read('lib/screens/signup_source_question.dart');
      expect(question, isNot(contains('package:http')));
      expect(question, isNot(contains("'dart:io'")));
      expect('AnalyticsService.signupSource('.allMatches(question), hasLength(1));
    });

    test('signup_source는 _send를 지나는 한 줄에서만 나간다', () {
      final service = read('lib/services/analytics_service.dart');
      expect("'signup_source'".allMatches(service), hasLength(1));
      expect(service, contains("_send('signup_source', props: {'source': source.wire})"));
    });
  });
}
