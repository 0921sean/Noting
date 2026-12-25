// 가입 직후 한 번 묻는 문항 — "Noting을 어디서 알게 되셨나요?" (#93)
//
// 왜 묻나: 채점표(docs/PRODUCT_DIRECTION.md 6.1절)의 "공유 이미지를 보고 설치"와 접는 기준
// K5는 이 답이 있어야 잴 수 있다. 공유 이미지에는 누가 보고 왔는지 알 길이 없다.
//
// 지키는 것
//  - 직접 적는 칸이 없다. 나가는 것은 다섯 값 가운데 하나뿐이다.
//  - 건너뛸 수 있다. 뒤로 가기도 건너뛰기다(이 화면은 첫 화면 위에 있어서, 막지 않으면
//    뒤로 가기가 가입 직후의 앱을 닫아 버린다).
//  - 전송을 기다리지 않는다. 늦거나 실패해도 [SignupSourceQuestion.onDone]은 바로 불린다.
//
// 언제 뜨는지는 [shouldAskSignupSource]가 정하고, 띄우는 곳은 auth_screen.dart의 가입 분기
// 한 군데다. 순서: 가입 → **이 문항** → 확인 메일 안내 → (로그인) → 홈. 온보딩과 알림 허용
// 안내는 그 뒤 앱을 다시 켤 때 뜨므로(main.dart) 이 문항과 겹치지 않는다.
//
// 구글로 새로 가입한 경우(#97)도 같은 문항이다 — 조건은 [shouldAskSignupSourceAfterGoogleSignUp],
// 띄우는 곳은 같은 화면의 구글 흐름이고 순서는 계정 고름 → **이 문항** → 홈이다.

import 'dart:async' show unawaited;

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show AuthResponse;

import '../services/analytics_service.dart';

const kSignupSourceQuestion = 'Noting을 어디서 알게 되셨나요?';

/// 선택지 — 화면에 보이는 순서 그대로. 글자와 나가는 값을 한 줄에 같이 둔다.
/// 어긋나게 고치면 `test/signup_source_test.dart`가 잡는다(거기에는 표를 따로 적어 뒀다).
const kSignupSourceChoices = <(String, SignupSource)>[
  ('지인 소개', SignupSource.friend),
  ('인스타그램 스토리 · 공유된 플래너 이미지', SignupSource.sharedImage),
  ('플레이스토어 · 검색', SignupSource.search),
  ('기타', SignupSource.other),
];

const kSignupSourceSkipLabel = '건너뛰기';

/// 이 기기에서 문항을 이미 띄웠는지. ⚠️ 이름을 바꾸면 이미 답한 사람에게 다시 묻는다.
const _kAskedKey = 'signup_source_asked';

/// 방금 끝난 가입 뒤에 문항을 띄울지. **확실할 때만 true다** — 모르겠으면 묻지 않는다.
///
/// [res]는 `auth.signUp`이 돌려준 응답이다. 넷을 다 지나야 묻는다.
///  1. 세션이 아직 없다(= 확인 메일을 기다리는 가입. 지금 앱이 가는 길이다). 서버가 메일 확인
///     없이 바로 로그인시키는 설정이면 가입 화면이 곧장 홈으로 갈아 끼워져(auth_screen의
///     signedIn 리스너) 문항을 띄울 자리가 없다. 그 길은 전과 똑같이 둔다.
///     ⚠️ Supabase에서 메일 확인을 끄면 이 문항은 아무에게도 안 뜬다 — 그때 다시 볼 것.
///  2. 새로 만들어진 계정이다. 이미 가입된 주소로 또 가입을 누르면 서버는 오류 대신
///     `identities`가 빈 가짜 사용자를 돌려준다(주소가 가입돼 있는지 캐내지 못하게 —
///     supabase/auth `internal/api/signup.go`의 `obfuscatedSignupUser`). 그 사람은 기존
///     사용자라 묻지 않는다.
///  3. '사용 통계 보내기'가 켜져 있다. 꺼져 있으면 답이 [AnalyticsService]의 문에서 버려진다 —
///     어디에도 안 가는 답을 묻지 않는다.
///  4. 이 기기에서 아직 안 물었다. 띄우기 **전에** 적어 둔다 — 확인 메일을 못 받아 가입을 다시
///     눌러도, 문항을 띄운 채 앱이 꺼져도 두 번 묻지 않는다. 적지 못하면 묻지 않는다.
///
/// 던지지 않는다 — 이 함수 때문에 가입 흐름이 멈추면 안 된다.
Future<bool> shouldAskSignupSource(AuthResponse res) async {
  try {
    if (res.session != null) return false;
    if (!(res.user?.identities?.isNotEmpty ?? false)) return false;
    return await _claimFirstAskOnThisDevice();
  } catch (_) {
    return false;
  }
}

/// 구글로 **새로 가입한** 직후에 문항을 띄울지 (#97). 부르는 쪽(auth_screen)이 새 계정이라고
/// 판정한 뒤에만 부른다 — 기존 사용자의 구글 로그인에는 부르지 않는다.
///
/// 이메일 가입의 [shouldAskSignupSource]와 다른 점은 앞의 두 조건이 없다는 것이다. 구글 가입은
/// 확인 메일이 없어 세션이 바로 생기고(조건 1이 반대다), 새 계정인지는 응답의 `identities`가
/// 아니라 만든 시각으로 가린다(`GoogleAuthService.isNewAccount`). 뒤의 두 조건 — 사용 통계가
/// 켜져 있다 · 이 기기에서 처음이다 — 은 같고, '물었다'는 표시도 같은 이름에 적는다: 이메일로
/// 가입하며 이미 답한 기기에서는 구글로 새로 가입해도 다시 묻지 않는다.
///
/// 던지지 않는다 — 이 함수 때문에 로그인 흐름이 멈추면 안 된다.
Future<bool> shouldAskSignupSourceAfterGoogleSignUp() async {
  try {
    return await _claimFirstAskOnThisDevice();
  } catch (_) {
    return false;
  }
}

/// 두 가입 길이 같이 쓰는 뒤쪽 조건 (3 · 4). true를 돌려줬다면 '물었다'고 이미 적은 것이다.
Future<bool> _claimFirstAskOnThisDevice() async {
  if (!AnalyticsService.usageStatsEnabled) return false;
  final prefs = await SharedPreferences.getInstance();
  if (prefs.getBool(_kAskedKey) ?? false) return false;
  return await prefs.setBool(_kAskedKey, true);
}

class SignupSourceQuestion extends StatefulWidget {
  const SignupSourceQuestion({super.key, required this.onDone});

  /// 고르거나 건너뛴 직후 한 번 불린다. 전송이 끝났는지와는 상관없다.
  final VoidCallback onDone;

  @override
  State<SignupSourceQuestion> createState() => _SignupSourceQuestionState();
}

class _SignupSourceQuestionState extends State<SignupSourceQuestion> {
  // 빠르게 두 번 눌러도 이벤트는 한 건, onDone도 한 번.
  bool _answered = false;

  void _answer(SignupSource source) {
    if (_answered) return;
    _answered = true;
    // 기다리지 않고, 실패도 삼킨다 — 이 답 때문에 가입 흐름이 멈추면 안 된다.
    unawaited(AnalyticsService.signupSource(source).catchError((_) {}));
    widget.onDone();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _answer(SignupSource.skipped);
      },
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 36),
            Center(
              child: Text('Noting',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: cs.onSurface.withValues(alpha: 0.4),
                    letterSpacing: 0.5,
                  )),
            ),
            const SizedBox(height: 48),
            Text(
              '가입해 주셔서 고마워요. 하나만 여쭤볼게요.',
              style: TextStyle(
                  fontSize: 13,
                  color: cs.onSurface.withValues(alpha: 0.55),
                  height: 1.5),
            ),
            const SizedBox(height: 6),
            Text(
              kSignupSourceQuestion,
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w700,
                color: cs.onSurface,
                letterSpacing: -0.5,
              ),
            ),
            const SizedBox(height: 28),
            for (final (label, source) in kSignupSourceChoices) ...[
              SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                  onPressed: () => _answer(source),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: cs.onSurface,
                    alignment: Alignment.centerLeft,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 16),
                    side: BorderSide(color: cs.outline),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14)),
                  ),
                  child: Text(label, style: const TextStyle(fontSize: 15)),
                ),
              ),
              const SizedBox(height: 10),
            ],
            const SizedBox(height: 6),
            Center(
              child: TextButton(
                onPressed: () => _answer(SignupSource.skipped),
                child: Text(kSignupSourceSkipLabel,
                    style: TextStyle(
                        fontSize: 14,
                        color: cs.onSurface.withValues(alpha: 0.55))),
              ),
            ),
            const SizedBox(height: 12),
            Center(
              child: Text(
                '여기서 누른 것(건너뛰기 포함)만 사용 통계로 보내요.',
                textAlign: TextAlign.center,
                style: TextStyle(
                    fontSize: 12,
                    color: cs.onSurface.withValues(alpha: 0.45),
                    height: 1.5),
              ),
            ),
            const SizedBox(height: 28),
          ],
        ),
      ),
    );
  }
}
