// 비밀번호 길이 — 화면이 말하는 숫자와 실제로 통과하는 길이가 같은지 (#83).
//
// 전에는 가입 화면이 '8자 이상', 재설정 화면이 '6자 이상'이라고 했다. 서버(Supabase Auth)는
// 두 화면 모두 8자 미만을 거절한다 — 재설정 화면 말대로 6~7자를 넣으면 서버의 영어 메시지가
// 그대로 떴다. 같은 일이 다시 생기지 않게 문구와 검증을 묶어 둔다.
//
// 식을 읽지 않고 실제로 돌려서 본다 — 진짜 AuthScreen · ResetPasswordScreen에 길이별 비밀번호를
// 넣고 눌러서, 문구가 말한 길이보다 짧으면 거절되고 그 길이부터는 지나가는지 본다.
// 여기가 깨지면 문구 · 앱 검증 · 서버 기록 가운데 하나만 바뀐 것이다. 셋을 같이 맞춘다.
//
// #88부터는 앱이 미리 거르는 길이도 같은 숫자다 — 전에는 재설정 화면이 6자 미만만 거르고 가입
// 화면은 거르지 않아서, 안내는 8자인데 그보다 짧은 것이 서버까지 갔다가 거절됐다. 이제 서버가
// 거절할 길이는 두 화면 모두 **보내지 않는다**(로그인은 거르지 않는다). 그것도 여기서 본다.
//
// 가짜로 바꾼 것은 화면 밖 넷이다.
//  - Supabase: 가짜 HTTP 클라이언트가 서버 노릇을 한다. **서버의 최소 길이는 코드에 없다**
//    (Supabase 프로젝트 설정이다). 그래서 진짜 서버가 돌려준 거절 응답을 그대로 적어 두고
//    ([_recordedWeakPasswordBody]) 가짜 서버가 그 응답이 말하는 길이대로 거절한다.
//    ⚠️ 그 기록은 스스로 갱신되지 않는다 — 누가 Supabase 설정을 바꿔도 이 테스트는 모른다.
//    설정을 바꾸면 기록과 `kPasswordMinLength`를 같이 바꿀 것.
//  - 가입 때 쓰는 PKCE 값 저장소([_MemoryPkceStorage]) — 기본 저장소는 테스트 시계 밖에서
//    준비가 끝나서, 화면 테스트 안에서 가입을 누르면 그 준비를 기다리다 멈춘다.
//  - PostHog 전송(debugSink) — 가입에 성공하면 화면이 sign_up 이벤트를 보낸다.
//  - 기기 저장소(SharedPreferences) — Supabase 초기화가 읽는다.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:noting/screens/auth_screen.dart';
import 'package:noting/screens/reset_password_screen.dart';
import 'package:noting/services/analytics_service.dart';
import 'package:noting/utils/password_rule.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// 서버가 실제로 돌려준 거절 응답 본문 (HTTP 422). 2026-12-22에 운영 Supabase에 1글자 · 5글자
/// 비밀번호로 가입을 요청해 받은 그대로다 — 길이 검사에서 먼저 거절돼 계정은 만들어지지 않는다.
const _recordedWeakPasswordBody =
    '{"code":422,"error_code":"weak_password","msg":"Password should be at least 8 characters.",'
    '"weak_password":{"reasons":["length"]}}';

/// 그 응답이 말하는 최소 길이. 앱의 상수를 가져다 쓰지 않고 응답에서 읽는다 —
/// 상수가 틀리게 바뀌면 여기서 걸린다.
final int _serverMinLength = int.parse(RegExp(r'at least (\d+) characters')
    .firstMatch(
        (jsonDecode(_recordedWeakPasswordBody) as Map)['msg'] as String)!
    .group(1)!);

/// 서버 설정이 앱보다 엄격해진 경우를 흉내 낼 때만 넣는 최소 길이. 평소에는 null이고
/// 가짜 서버는 위 기록의 길이([_serverMinLength])대로 거절한다.
int? _stricterServerMinLength;

/// 길이 검사를 지난 비밀번호에 가짜 서버가 돌려주는 거절. 재설정을 성공시키면 화면이
/// HomeScreen으로 넘어가 버려서(테스트에서 못 띄운다), 길이와 상관없는 다른 사유로 돌려보낸다.
const _samePasswordMessage =
    'New password should be different from the old password.';

/// 로그인에 가짜 서버가 돌려주는 거절 — 성공시키면 화면이 HomeScreen으로 넘어가 버린다.
const _invalidLoginMessage = 'Invalid login credentials';

const _user = {
  'id': '00000000-0000-4000-8000-000000000001',
  'aud': 'authenticated',
  'role': 'authenticated',
  'email': 'someone@example.com',
  'app_metadata': {'provider': 'email'},
  'user_metadata': <String, dynamic>{},
  'identities': <dynamic>[],
  'created_at': '2026-12-22T00:00:00Z',
};

/// 서버까지 온 요청 — (경로, 비밀번호).
final _received = <(String, String)>[];

Future<http.Response> _serve(http.Request request) async {
  // 응답에 요청을 달아 준다 — Supabase 클라이언트가 응답을 풀 때 요청을 본다.
  http.Response json(int status, Object body) => http.Response.bytes(
        utf8.encode(body is String ? body : jsonEncode(body)),
        status,
        request: request,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );

  final path = request.url.path;
  final isSignUp = request.method == 'POST' && path == '/auth/v1/signup';
  final isUpdateUser = request.method == 'PUT' && path == '/auth/v1/user';
  if (isSignUp || isUpdateUser) {
    final password = (jsonDecode(request.body) as Map)['password'] as String;
    _received.add((path, password));
    // 진짜 서버처럼 글자(코드 포인트) 수로 센다 — supabase/auth `internal/api/password.go`의
    // `utf8.RuneCountInString(password) < MinLength` (2026-11-03 #2879부터. 그 전에는 바이트 수).
    final min = _stricterServerMinLength ?? _serverMinLength;
    if (password.runes.length < min) {
      return json(
          422,
          _recordedWeakPasswordBody.replaceFirst(
              'at least $_serverMinLength characters',
              'at least $min characters'));
    }
    // 가입: 확인 메일을 기다리는 상태 — 세션 없이 사용자만 돌려준다.
    if (isSignUp) return json(200, _user);
    return json(422, {
      'code': 422,
      'error_code': 'same_password',
      'msg': _samePasswordMessage,
    });
  }
  if (request.method == 'POST' && path == '/auth/v1/token') {
    final password = (jsonDecode(request.body) as Map)['password'] as String;
    _received.add((path, password));
    return json(400, {
      'code': 400,
      'error_code': 'invalid_credentials',
      'msg': _invalidLoginMessage,
    });
  }
  if (request.method == 'POST' && path == '/auth/v1/logout') {
    return http.Response('', 204, request: request);
  }
  return http.Response('unexpected ${request.method} ${request.url}', 500,
      request: request);
}

/// PKCE 값 저장소 대역 — 메모리에만 둔다.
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

/// 문자열에 적힌 숫자들.
List<int> _numbersIn(String text) =>
    [for (final m in RegExp(r'\d+').allMatches(text)) int.parse(m.group(0)!)];

String _password(int length) => 'a' * length;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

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

  setUp(() {
    _received.clear();
    _stricterServerMinLength = null;
    // 받아만 두고 밖으로는 안 내보낸다.
    AnalyticsService.debugSink = (event, props) {};
  });
  tearDown(() => AnalyticsService.debugSink = null);

  /// 폰 크기 화면에 [screen]을 새로 띄운다.
  Future<void> open(WidgetTester tester, Widget screen) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      key: UniqueKey(),
      theme: ThemeData(useMaterial3: true),
      home: screen,
    ));
    await tester.pumpAndSettle();
  }

  /// 가입 화면을 띄워 '회원가입' 탭으로 바꾼다.
  Future<void> openSignUp(WidgetTester tester) async {
    await open(tester, const AuthScreen());
    await tester.tap(find.text('회원가입'));
    await tester.pumpAndSettle();
  }

  /// 가입 화면에서 [password]로 가입을 눌러 본다.
  Future<void> submitSignUp(WidgetTester tester, String password) async {
    await openSignUp(tester);
    await tester.enterText(
        find.widgetWithText(TextField, '이메일'), 'someone@example.com');
    await tester.enterText(find.widgetWithText(TextField, '비밀번호'), password);
    await tester.tap(find.byIcon(Icons.person_add_alt_1_rounded));
    await tester.pumpAndSettle();
  }

  /// 로그인 탭(처음 뜨는 탭)에서 [password]로 로그인을 눌러 본다.
  Future<void> submitLogin(WidgetTester tester, String password) async {
    await open(tester, const AuthScreen());
    await tester.enterText(
        find.widgetWithText(TextField, '이메일'), 'someone@example.com');
    await tester.enterText(find.widgetWithText(TextField, '비밀번호'), password);
    await tester.tap(find.byIcon(Icons.login_rounded));
    await tester.pumpAndSettle();
  }

  /// 재설정 화면에서 [password]를 두 칸에 넣고 '변경하기'를 눌러 본다.
  Future<void> submitReset(WidgetTester tester, String password) async {
    await open(tester, const ResetPasswordScreen());
    await tester.enterText(find.widgetWithText(TextField, '새 비밀번호'), password);
    await tester.enterText(
        find.widgetWithText(TextField, '비밀번호 확인'), password);
    await tester.tap(find.text('변경하기'));
    await tester.pumpAndSettle();
  }

  group('안내 문구가 말하는 길이', () {
    test('앱이 안내하는 최소 길이 = 서버가 거절 응답에서 말한 길이', () {
      expect(kPasswordMinLength, _serverMinLength,
          reason: 'Supabase 설정을 바꿨다면 서버 응답 기록과 상수를 같이 바꾼다. '
              '상수만 바꾼 것이라면 서버는 여전히 $_serverMinLength자 미만을 거절한다');
    });

    test('입력칸 안내와 거절 문구가 그 숫자 하나만 말한다', () {
      expect(_numbersIn(kPasswordHelperText), [_serverMinLength]);
      expect(_numbersIn(kPasswordTooShortMessage), [_serverMinLength]);
      expect(kPasswordHelperText, contains('자 이상'));
      expect(kPasswordTooShortMessage, contains('자 이상'));
    });

    test('서버의 길이 거절을 알아본다 — 다른 거절은 길이 문구로 바꾸지 않는다', () {
      final serverMessage =
          (jsonDecode(_recordedWeakPasswordBody) as Map)['msg'] as String;
      expect(isPasswordTooShortError(serverMessage), isTrue);
      expect(isPasswordTooShortError(_samePasswordMessage), isFalse);
      expect(isPasswordTooShortError('Invalid login credentials'), isFalse);
    });

    testWidgets('가입 화면 — 회원가입 탭의 비밀번호 칸이 그 안내를 보여 준다', (tester) async {
      await openSignUp(tester);
      final field =
          tester.widget<TextField>(find.widgetWithText(TextField, '비밀번호'));
      expect(field.decoration!.helperText, kPasswordHelperText);
      expect(find.text(kPasswordHelperText), findsOneWidget);
    });

    testWidgets('재설정 화면 — 새 비밀번호 칸이 같은 안내를 보여 준다', (tester) async {
      await open(tester, const ResetPasswordScreen());
      final field =
          tester.widget<TextField>(find.widgetWithText(TextField, '새 비밀번호'));
      expect(field.decoration!.helperText, kPasswordHelperText);
      expect(find.text(kPasswordHelperText), findsOneWidget);
    });

    test('lib/ 안에 "N자 이상"을 숫자로 따로 적은 곳이 없다 — 문구는 password_rule.dart 하나에서 나온다', () {
      final hardCoded = <String>[];
      for (final file in Directory('lib')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'))) {
        final lines = file.readAsLinesSync();
        for (var i = 0; i < lines.length; i++) {
          final line = lines[i].trimLeft();
          if (line.startsWith('//')) continue; // 주석은 옛 문구를 설명할 수 있다
          if (RegExp(r'\d+\s*자 이상').hasMatch(line)) {
            hardCoded.add('${file.path.replaceAll(r'\', '/')}:${i + 1}');
          }
        }
      }
      expect(hardCoded, isEmpty,
          reason: '화면에 숫자를 직접 적으면 다시 어긋난다 — kPasswordHelperText · '
              'kPasswordTooShortMessage를 쓸 것');
    });
  });

  group('미리 거르는 길이 — 서버가 거절할 길이만 (#88)', () {
    test('경계 — 서버가 말한 길이보다 짧은 것만 거른다', () {
      for (var length = 0; length <= _serverMinLength + 1; length++) {
        expect(isPasswordTooShort(_password(length)), length < _serverMinLength,
            reason: '$length자');
      }
    });

    test('글자 수는 서버처럼 센다 — 이모지도 한글도 한 글자가 한 자다', () {
      // '😀'는 String.length로는 2다(UTF-16 단위). 서버는 글자(코드 포인트)로 세어 1이다.
      final fourEmoji = '😀' * 4;
      expect(fourEmoji.length, 8, reason: 'String.length로 세면 8자로 보여 앱을 지나간다');
      expect(isPasswordTooShort(fourEmoji), isTrue);
      expect(isPasswordTooShort('😀' * _serverMinLength), isFalse);
      expect(isPasswordTooShort('가' * (_serverMinLength - 1)), isTrue);
      expect(isPasswordTooShort('가' * _serverMinLength), isFalse);
    });
  });

  group('가입 화면 — 문구가 말한 길이와 실제로 통과하는 길이', () {
    for (var length = 1; length <= _serverMinLength + 1; length++) {
      final passes = length >= _serverMinLength;
      testWidgets('$length자 → ${passes ? '지나간다' : '서버에 안 보내고 길이 문구가 뜬다'}',
          (tester) async {
        // 문구가 말한 길이를 기준으로 본다 — 문구가 틀리면 여기서 어긋난다.
        expect(passes, length >= kPasswordMinLength);
        final password = _password(length);
        await submitSignUp(tester, password);

        expect(find.textContaining('Password should be'), findsNothing,
            reason: '서버의 영어 메시지가 그대로 보이면 안 된다');
        if (passes) {
          // 문구가 된다고 한 길이를 앱이 미리 막으면 안 된다 — 서버까지 가야 한다.
          expect(_received, [('/auth/v1/signup', password)]);
          expect(find.text(kPasswordTooShortMessage), findsNothing);
          expect(find.textContaining('확인 메일을 보냈어요'), findsOneWidget);
        } else {
          // 서버가 거절할 길이는 앱이 미리 거른다 — 서버까지 가지 않는다 (#88).
          expect(_received, isEmpty,
              reason: '$length자가 서버까지 갔다 — 미리 거르는 길이가 서버보다 느슨하다');
          expect(find.text(kPasswordTooShortMessage), findsOneWidget);
          expect(find.textContaining('확인 메일을 보냈어요'), findsNothing);
        }
      });
    }

    testWidgets('이모지 4개(String.length로는 8)는 안 보내고, 한글 $_serverMinLength자는 보낸다',
        (tester) async {
      await submitSignUp(tester, '😀' * 4);
      expect(_received, isEmpty);
      expect(find.text(kPasswordTooShortMessage), findsOneWidget);

      final korean = '가' * _serverMinLength;
      await submitSignUp(tester, korean);
      expect(_received, [('/auth/v1/signup', korean)]);
      expect(find.text(kPasswordTooShortMessage), findsNothing);
      expect(find.textContaining('확인 메일을 보냈어요'), findsOneWidget);
    });

    testWidgets('서버 설정이 앱보다 엄격해져도 서버의 영어 문장이 그대로 뜨지 않는다', (tester) async {
      // 앱이 미리 거르니 평소에는 서버의 길이 거절을 볼 일이 없다. 누가 Supabase 설정만 올리면
      // 앱을 지난 길이가 서버에서 거절된다 — 그때도 한국어 문구가 떠야 한다.
      // (그 문구의 숫자는 앱의 옛 숫자다 — kPasswordMinLength를 같이 올리라는 신호다.)
      _stricterServerMinLength = _serverMinLength + 2;
      final password = _password(_serverMinLength + 1);
      await submitSignUp(tester, password);

      expect(_received, [('/auth/v1/signup', password)]);
      expect(find.textContaining('Password should be'), findsNothing);
      expect(find.text(kPasswordTooShortMessage), findsOneWidget);
    });
  });

  group('로그인 — 길이로 거르지 않는다', () {
    testWidgets('1자 비밀번호도 서버까지 간다 — 이미 있는 비밀번호가 맞는지는 서버만 안다', (tester) async {
      final password = _password(1);
      await submitLogin(tester, password);

      expect(_received, [('/auth/v1/token', password)]);
      expect(find.text(kPasswordTooShortMessage), findsNothing);
      expect(find.text('이메일 또는 비밀번호가 틀렸어요'), findsOneWidget);
      // 로그인 탭에는 길이 안내도 없다.
      expect(find.text(kPasswordHelperText), findsNothing);
    });
  });

  group('재설정 화면 — 문구가 말한 길이와 실제로 통과하는 길이', () {
    // 재설정 화면은 메일의 링크로 들어온 사람(세션 있음)만 본다. 세션이 없으면 클라이언트가
    // 서버에 보내지도 않고 던진다.
    setUp(() => Supabase.instance.client.auth.recoverSession(jsonEncode({
          'access_token': 'test-access-token',
          'token_type': 'bearer',
          'refresh_token': 'test-refresh-token',
          'user': _user,
        })));
    tearDown(() => Supabase.instance.client.auth.signOut());

    for (var length = 1; length <= _serverMinLength + 1; length++) {
      final passes = length >= _serverMinLength;
      testWidgets('$length자 → ${passes ? '지나간다' : '서버에 안 보내고 길이 문구가 뜬다'}',
          (tester) async {
        expect(passes, length >= kPasswordMinLength);
        final password = _password(length);
        await submitReset(tester, password);

        expect(find.textContaining('Password should be'), findsNothing,
            reason: '서버의 영어 메시지가 그대로 보이면 안 된다');
        if (passes) {
          // 문구가 된다고 한 길이를 앱이 미리 막으면 안 된다 — 서버까지 가야 한다.
          expect(_received, [('/auth/v1/user', password)]);
          expect(find.text(kPasswordTooShortMessage), findsNothing);
          expect(find.text(_samePasswordMessage), findsOneWidget,
              reason: '길이 검사를 지나 서버의 다음 검사까지 갔어야 한다');
        } else {
          // 서버가 거절할 길이는 앱이 미리 거른다 — 전에는 6~7자가 서버까지 갔다 (#88).
          expect(_received, isEmpty,
              reason: '$length자가 서버까지 갔다 — 미리 거르는 길이가 서버보다 느슨하다');
          expect(find.text(kPasswordTooShortMessage), findsOneWidget);
        }
      });
    }

    testWidgets('이모지 4개(String.length로는 8)는 안 보내고, 한글 $_serverMinLength자는 보낸다',
        (tester) async {
      await submitReset(tester, '😀' * 4);
      expect(_received, isEmpty);
      expect(find.text(kPasswordTooShortMessage), findsOneWidget);

      final korean = '가' * _serverMinLength;
      await submitReset(tester, korean);
      expect(_received, [('/auth/v1/user', korean)]);
      expect(find.text(kPasswordTooShortMessage), findsNothing);
      expect(find.text(_samePasswordMessage), findsOneWidget);
    });

    testWidgets('서버 설정이 앱보다 엄격해져도 서버의 영어 문장이 그대로 뜨지 않는다', (tester) async {
      // 가입 화면의 같은 테스트와 같은 이유다 — 서버의 길이 거절을 한국어로 바꾸는 길을 지킨다.
      _stricterServerMinLength = _serverMinLength + 2;
      final password = _password(_serverMinLength + 1);
      await submitReset(tester, password);

      expect(_received, [('/auth/v1/user', password)]);
      expect(find.textContaining('Password should be'), findsNothing);
      expect(find.text(kPasswordTooShortMessage), findsOneWidget);
    });
  });
}
