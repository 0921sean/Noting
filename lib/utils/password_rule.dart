// 비밀번호 길이 안내 — 가입 화면과 재설정 화면이 같은 숫자를 말하게 한곳에 둔다 (#83).
//
// 전에는 가입 화면이 '8자 이상', 재설정 화면이 '6자 이상'이라고 했다. 비밀번호를 받고 거절하는
// 것은 서버(Supabase Auth)이고, 서버는 두 화면 모두 8자 미만을 거절한다. 재설정 화면 말대로
// 6~7자를 넣으면 서버의 영어 메시지가 그대로 떴다.

/// 서버가 받는 비밀번호 최소 길이.
///
/// ⚠️ 이 숫자는 규칙이 아니라 **규칙의 기록**이다. 진짜 값은 Supabase 프로젝트 설정(Auth의
/// 비밀번호 최소 길이)에 있고 앱은 그 값을 읽지 못한다. 2026-12-22에 서버의 거절 응답
/// "Password should be at least 8 characters."로 확인했다.
/// 설정을 바꾸면 여기와 test/password_copy_test.dart의 서버 응답 기록을 같이 바꾼다 —
/// 한쪽만 바꾸면 그 테스트가 깨진다.
const int kPasswordMinLength = 8;

/// 비밀번호 입력칸 아래 안내 (가입 · 재설정).
const String kPasswordHelperText = '$kPasswordMinLength자 이상';

/// 짧아서 거절됐을 때 — 앱이 미리 거른 경우와 서버가 거절한 경우 둘 다 이 문장이다.
const String kPasswordTooShortMessage = '비밀번호는 $kPasswordMinLength자 이상이어야 해요';

/// 서버가 비밀번호 길이 때문에 거절했는지. 서버 메시지는 "Password should be at least N characters."
bool isPasswordTooShortError(String serverMessage) =>
    serverMessage.contains('Password should be');
