// 'Google로 계속하기' (#97) — 구글 계정 선택 창에서 ID 토큰을 받아 Supabase 세션으로 바꾼다.
//
// 길은 하나다: google_sign_in(안드로이드 Credential Manager) → ID 토큰 →
// Supabase `signInWithIdToken(provider: google)`. 브라우저를 띄우는 OAuth 리디렉션은 쓰지 않는다.
//
// 지키는 것
//  - 클라이언트 ID(config.dart의 kGoogleWebClientId)가 비어 있으면 아무것도 하지 않는다 —
//    버튼도 없고 플러그인도 부르지 않는다. 콘솔 설정 전의 빌드가 전과 똑같이 돌아야 한다.
//  - 서버에 넘기는 것은 ID 토큰 하나다. 액세스 토큰은 청하지 않는다 → 계정 선택 말고 두 번째
//    창이 없다. 서버는 ID 토큰에 at_hash가 있고 액세스 토큰도 같이 왔을 때만 둘을 대조한다
//    (supabase/auth `internal/api/provider/oidc.go` ParseIDToken — 2026-12-25에 읽음).
//  - 이름 · 프로필 사진은 앱이 읽지도 저장하지도 않는다. 다만 ID 토큰 안에 들어 있어서
//    Supabase가 계정 정보로 보관한다(docs/legal/privacy-update-draft.md ④).
//
// google_sign_in 7.x를 부르는 곳은 이 파일 하나다(6.x와 API가 다르다 — GoogleSignIn.instance ·
// initialize · authenticate. 7.2.0 소스에서 확인).

import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../config.dart';

class GoogleAuthService {
  /// 테스트 전용 — config.dart의 값 대신 쓴다. CI의 config 더미는 ID가 비어 있어서, 이 구멍이
  /// 없으면 "ID가 있으면 버튼이 보인다" 쪽을 테스트가 볼 길이 없다.
  @visibleForTesting
  static String? debugWebClientId;

  /// Google Cloud의 **웹** 클라이언트 ID. 안드로이드에서는 이 값이 serverClientId로 들어가
  /// ID 토큰의 `aud`가 되고, Supabase는 그 `aud`가 대시보드에 적힌 Client ID인지 본다.
  static String get _webClientId =>
      (debugWebClientId ?? kGoogleWebClientId).trim();

  /// 로그인 화면이 구글 버튼을 그릴지. ID가 비어 있으면 false — 버튼을 아예 숨긴다.
  ///
  /// 안드로이드만이다. iOS는 클라이언트 ID · URL 스킴 설정이 따로 필요한데 아직 없다 —
  /// 그 상태에서 버튼이 보이면 누르는 순간 실패한다.
  static bool get isAvailable =>
      _webClientId.isNotEmpty &&
      !kIsWeb &&
      defaultTargetPlatform == TargetPlatform.android;

  // GoogleSignIn.instance.initialize는 한 번만 불러야 한다(두 번 부르면 동작을 보장하지 않는다
  // — google_sign_in.dart의 문서 주석). 실패하면 비워 두어 다음 누름에서 다시 시도한다.
  static Future<void>? _initialized;

  static Future<void> _ensureInitialized() => _initialized ??= _initialize();

  static Future<void> _initialize() async {
    try {
      await GoogleSignIn.instance.initialize(serverClientId: _webClientId);
    } catch (_) {
      _initialized = null;
      rethrow;
    }
  }

  /// 테스트 전용 — 테스트마다 플러그인 대역을 새로 끼우므로 초기화 기억도 지운다.
  @visibleForTesting
  static void debugReset() {
    _initialized = null;
    debugWebClientId = null;
  }

  /// 구글 계정 선택 창을 띄우고, 고른 계정으로 Supabase에 로그인한다.
  ///
  /// 창을 닫으면(취소) **null** — 부르는 쪽은 아무 일도 없었던 것처럼 돌아가면 된다.
  /// 그 밖의 실패는 던진다. 화면에 보일 말은 [errorMessage]가 만든다.
  ///
  /// ⚠️ 안드로이드의 Credential Manager는 설정이 틀렸을 때도(SHA-1 · 패키지 이름 · 클라이언트
  /// ID) '취소'로 알려 주는 경우가 있고, 플러그인은 둘을 구분하지 못한다
  /// (google_sign_in_android README의 Troubleshooting). 계정을 골랐는데 아무 일도 없으면
  /// 콘솔 설정부터 본다 — docs/GOOGLE_LOGIN_SETUP.md 6절.
  static Future<AuthResponse?> signIn() async {
    await _ensureInitialized();

    final GoogleSignInAccount account;
    try {
      account = await GoogleSignIn.instance.authenticate();
    } on GoogleSignInException catch (e) {
      if (e.code == GoogleSignInExceptionCode.canceled) return null;
      rethrow;
    }

    try {
      final idToken = account.authentication.idToken;
      if (idToken == null || idToken.isEmpty) {
        throw const GoogleSignInException(
          code: GoogleSignInExceptionCode.unknownError,
          description: 'ID 토큰이 없다',
        );
      }
      return await Supabase.instance.client.auth.signInWithIdToken(
        provider: OAuthProvider.google,
        idToken: idToken,
      );
    } catch (_) {
      // 구글 쪽은 로그인됐는데 우리 서버가 받지 않았다. 구글 쪽 상태를 지워 두어야 다음에
      // 눌렀을 때 계정을 처음부터 다시 고른다.
      await signOut();
      rethrow;
    }
  }

  /// 기기에 남은 구글 로그인 상태를 지운다 — 로그아웃 · 계정 삭제 때 부른다. 다음에 구글 버튼을
  /// 누르면 계정을 다시 고르게 된다.
  ///
  /// **던지지 않는다.** 이걸 부를 때는 Supabase 로그아웃이 이미 끝나 있다 — 여기서 난 예외로
  /// "로그아웃하지 못했어요"가 뜨면 안 된다. 구글 버튼이 없는 빌드에서는 플러그인을 부르지 않는다.
  ///
  /// 구글 계정의 '연결된 앱' 목록에서 Noting을 지우는 것은 아니다(그건 `disconnect`이고, 이
  /// 플러그인의 안드로이드 구현은 같은 실행에서 로그인한 계정만 끊을 수 있다).
  static Future<void> signOut() async {
    if (!isAvailable) return;
    try {
      await _ensureInitialized();
      // 기다림에 끝을 둔다 — 로그아웃이 이 호출을 기다리므로, 답이 안 오는 기기에서
      // 설정 화면이 '로그아웃 중...'에 멈춰 있으면 안 된다.
      await GoogleSignIn.instance.signOut().timeout(const Duration(seconds: 3));
    } catch (_) {
      // 의도적 무시 — 위 설명.
    }
  }

  /// 새 계정으로 볼 created_at ~ last_sign_in_at 간격. 서버는 계정을 만든 바로 그 요청에서
  /// 세션을 내주므로 실제 간격은 1초가 안 된다. 여유를 둔 값이다.
  static const _newAccountWindow = Duration(seconds: 10);

  /// 방금의 구글 로그인으로 계정이 **새로 만들어졌는가.** 확실할 때만 true다.
  ///
  /// 서버 응답에는 '새 계정' 표시가 없다(토큰과 user뿐 — supabase/auth
  /// `internal/tokens/service.go` AccessTokenResponse). 그래서 user의 두 시각을 본다: 새 계정이면
  /// 만든 시각과 마지막 로그인 시각이 거의 같다. 둘 다 서버 시계라 기기 시계와 무관하다.
  /// 전부터 있던 계정은 만든 시각이 옛날이다 — 구글로 다시 들어온 사람도, **이메일로 가입해 둔
  /// 계정에 구글이 붙은 사람도**(같은 주소면 서버가 같은 계정에 잇는다) 여기서 false다.
  ///
  /// 시각을 못 읽으면 false — 모르면 기존 사용자로 본다(가입 이벤트 · 문항 없이 그냥 들어간다).
  static bool isNewAccount(AuthResponse res) {
    final user = res.user;
    if (user == null) return false;
    final created = DateTime.tryParse(user.createdAt);
    final signedIn = DateTime.tryParse(user.lastSignInAt ?? '');
    if (created == null || signedIn == null) return false;
    // 구글 말고 다른 로그인 수단이 이미 달려 있으면, 시각이 가깝더라도 새 계정이 아니다.
    final identities = user.identities ?? const <UserIdentity>[];
    if (identities.any((i) => i.provider != OAuthProvider.google.name)) {
      return false;
    }
    return signedIn.difference(created).abs() <= _newAccountWindow;
  }

  /// 실패를 화면에 보일 한국어 한 문장으로. 서버 · 플러그인의 영어 문장은 그대로 보이지 않는다.
  static String errorMessage(Object error) {
    if (error is GoogleSignInException) {
      return switch (error.code) {
        GoogleSignInExceptionCode.clientConfigurationError ||
        GoogleSignInExceptionCode.providerConfigurationError =>
          '구글 로그인을 쓸 수 없는 상태예요. 이메일로 로그인해봐요',
        GoogleSignInExceptionCode.uiUnavailable ||
        GoogleSignInExceptionCode.interrupted =>
          '구글 로그인 창이 닫혔어요. 다시 시도해봐요',
        // 기기에 구글 계정이 없을 때도 여기로 온다(플러그인이 unknownError로 돌려준다).
        _ => '구글 로그인에 실패했어요. 기기에 구글 계정이 있는지 확인하고 다시 시도해봐요',
      };
    }
    if (error is AuthRetryableFetchException) {
      return '서버에 연결하지 못했어요. 네트워크를 확인하고 다시 시도해봐요';
    }
    if (error is AuthException) {
      return switch (error.code) {
        // Supabase 대시보드에서 Google 제공자를 아직 안 켰다.
        'provider_disabled' => '구글 로그인이 아직 열려 있지 않아요. 이메일로 로그인해봐요',
        // 구글이 이 계정의 이메일을 '미인증'으로 알려 줬다 — 서버가 세션을 내주지 않는다.
        'provider_email_needs_verification' ||
        'email_exists' =>
          '이 구글 계정의 이메일이 인증되지 않아 로그인할 수 없어요. 이메일로 로그인해봐요',
        'signup_disabled' => '지금은 새로 가입할 수 없어요',
        'user_banned' => '사용할 수 없는 계정이에요',
        _ => '구글 로그인에 실패했어요. 다시 시도해봐요',
      };
    }
    return '오류가 발생했어요. 다시 시도해봐요.';
  }
}
