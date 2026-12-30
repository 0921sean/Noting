import 'dart:async' show Completer, StreamSubscription, unawaited;
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../services/analytics_service.dart';
import '../services/google_auth_service.dart';
import '../utils/password_rule.dart';
import 'google_continue_button.dart';
import 'home_screen.dart';
import 'reset_password_screen.dart';
import 'signup_source_question.dart';

class AuthScreen extends StatefulWidget {
  const AuthScreen({super.key});

  /// 테스트 전용 — 로그인에 성공했을 때 홈 대신 띄울 화면. HomeScreen은 Supabase 읽기와
  /// 알림 플러그인이 있어야 떠서 테스트에서 못 띄운다. 앱에서는 늘 null이다.
  @visibleForTesting
  static WidgetBuilder? debugHomeBuilder;

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  final _emailCtrl = TextEditingController();
  final _pwCtrl = TextEditingController();
  bool _isLogin = true;
  bool _loading = false;
  String? _error;
  // 가입 직후 문항(#93)이 떠 있는 동안에만 있다. 답하거나 건너뛰면 끝나고 null로 돌아간다.
  Completer<void>? _sourceQuestion;
  // 'Google로 계속하기'를 누른 뒤부터 (#97). 취소 · 실패하면 false로 돌아가고, 홈으로 보낼 때는
  // 화면이 통째로 바뀌므로 true인 채로 둔다 — 늦게 도착한 signedIn이 홈을 한 번 더 띄우지 않게.
  bool _googleFlow = false;
  // 홈으로 이미 보냈다 (#101). 화면이 통째로 바뀌므로 false로 되돌리는 곳은 없다.
  bool _wentHome = false;
  // auth 이벤트 구독 — 화면이 사라질 때 끊는다 (#109). 안 끊으면 화면이 뜰 때마다 하나씩 남는다.
  late final StreamSubscription<AuthState> _authSub;

  /// 요청이 가는 중 — 이메일 쪽이든 구글 쪽이든. 버튼 · 탭을 잠그는 데 쓴다.
  bool get _busy => _loading || _googleFlow;

  static const _redirectUrl = 'io.supabase.noting://login-callback/';

  @override
  void initState() {
    super.initState();
    _authSub = Supabase.instance.client.auth.onAuthStateChange.listen((data) {
      if (!mounted) return;
      // 구글 로그인 중에는 여기서 홈으로 보내지 않는다 (#97) — 새 계정이면 가입 직후 문항을
      // 먼저 보여 줘야 하는데, 여기서 화면을 갈아 끼우면 띄울 자리가 없다. 그 흐름이 직접 보낸다.
      if (data.event == AuthChangeEvent.signedIn && !_googleFlow) {
        _goHome();
      }
      // 비밀번호 재설정 링크 클릭 후 앱으로 돌아왔을 때
      if (data.event == AuthChangeEvent.passwordRecovery) {
        Navigator.of(context).pushReplacement(
          MaterialPageRoute(builder: (_) => const ResetPasswordScreen()),
        );
      }
    });
  }

  /// 홈으로 보낸다 — 이 화면에서 **한 번만** (#101).
  ///
  /// 부르는 곳이 넷이고(signedIn 리스너 · [_submit] · 구글 흐름 둘) 로그인 한 번에 둘이 겹친다.
  /// 어느 쪽이 먼저 오는지는 길마다 다르다 — 이메일 로그인은 [_submit]이 먼저고 signedIn이
  /// 뒤따르며, 가입이 세션을 바로 주면 그 반대다(테스트에서 잰 순서). 그래서 리스너를 막지 않고
  /// 여기서 두 번째를 건너뛴다 — 메일의 링크로 돌아온 로그인은 리스너만 보내 줄 수 있다.
  void _goHome() {
    if (_wentHome) return;
    _wentHome = true;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
          builder: AuthScreen.debugHomeBuilder ?? (_) => const HomeScreen()),
    );
  }

  @override
  void dispose() {
    unawaited(_authSub.cancel());
    // 문항이 뜬 채 화면이 바뀌면(메일의 링크로 돌아온 경우) 기다리던 _submit을 놓아준다.
    if (_sourceQuestion?.isCompleted == false) _sourceQuestion!.complete();
    _emailCtrl.dispose();
    _pwCtrl.dispose();
    super.dispose();
  }

  // 서버에 보내기 전에 거르는 최소한의 형식 검사.
  // 완벽한 RFC 검증은 불가능하고 의미도 없다 — 오타("gmail,com", "@" 빠짐)를
  // 네트워크 왕복 없이 바로 잡아주는 게 목적.
  static final _emailRe = RegExp(r'^[^@\s]+@[^@\s.]+\.[^@\s]+$');

  /// 형식이 잘못됐으면 사용자에게 보여줄 메시지, 괜찮으면 null.
  static String? _emailError(String email) {
    if (email.isEmpty) return '이메일을 입력해줘요';
    if (!_emailRe.hasMatch(email)) return '이메일 형식이 올바르지 않아요 (예: name@example.com)';
    return null;
  }

  Future<void> _submit() async {
    // 구글 로그인이 가는 중이면 받지 않는다 — 버튼은 잠겨 있지만 키보드의 완료 키로도 여기에 온다.
    if (_googleFlow) return;
    final email = _emailCtrl.text.trim();
    final pw = _pwCtrl.text;
    if (email.isEmpty || pw.isEmpty) {
      setState(() => _error = '이메일과 비밀번호를 입력해줘요');
      return;
    }
    final emailErr = _emailError(email);
    if (emailErr != null) {
      setState(() => _error = emailErr);
      return;
    }
    // 가입: 서버가 거절할 길이는 보내지 않고 여기서 거른다 — 재설정 화면과 같은 규칙 (#88).
    // 로그인은 거르지 않는다 — 이미 있는 비밀번호가 맞는지는 서버만 안다.
    if (!_isLogin && isPasswordTooShort(pw)) {
      setState(() => _error = kPasswordTooShortMessage);
      return;
    }
    setState(() { _loading = true; _error = null; });
    try {
      if (_isLogin) {
        await Supabase.instance.client.auth
            .signInWithPassword(email: email, password: pw);
      } else {
        final res = await Supabase.instance.client.auth.signUp(
          email: email,
          password: pw,
          emailRedirectTo: _redirectUrl,
        );
        // 가입 이벤트는 메일 확인 전이라도 발송 (가입 의도 자체를 추적)
        unawaited(AnalyticsService.signUp(SignUpMethod.email));
        // 가입 직후 한 번만 '어디서 알게 되셨나요'를 묻는다 (#93). 로그인 분기에는 없다.
        await _askSignupSourceOnce(res);
      }
      if (!mounted) return;
      // 이메일 인증이 켜져 있으면 signUp 직후엔 세션이 없다.
      // 그땐 홈으로 보내지 말고 "확인 메일을 보냈어요" 안내 후 로그인 화면 유지.
      final session = Supabase.instance.client.auth.currentSession;
      if (session == null) {
        setState(() => _isLogin = true); // 로그인 화면으로 전환
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content:
                Text('$email 로 확인 메일을 보냈어요.\n메일을 열어 링크를 눌러주세요.'),
            behavior: SnackBarBehavior.floating,
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            duration: const Duration(seconds: 6),
          ),
        );
        return;
      }
      // 로그인 / 가입+자동인증 성공 → PostHog identify
      unawaited(AnalyticsService.identify(session.user.id));
      _goHome();
    } on AuthException catch (e) {
      setState(() => _error = _koreanError(e.message));
    } catch (_) {
      setState(() => _error = '오류가 발생했어요. 다시 시도해봐요.');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  /// 가입 직후 문항을 띄우고, 답하거나 건너뛸 때까지 기다린다 (#93).
  ///
  /// **던지지 않는다.** 여기서 난 예외가 [_submit]의 catch로 가면 가입이 됐는데도
  /// "오류가 발생했어요"가 뜬다. 띄울지 말지는 [shouldAskSignupSource]가 정한다.
  Future<void> _askSignupSourceOnce(AuthResponse res) async {
    try {
      if (!await shouldAskSignupSource(res) || !mounted) return;
      final asked = Completer<void>();
      setState(() => _sourceQuestion = asked);
      await asked.future;
    } catch (_) {
      // 문항은 없어도 되는 것이다 — 가입 흐름을 그대로 잇는다.
    }
  }

  void _closeSourceQuestion() {
    final asked = _sourceQuestion;
    if (asked == null) return;
    setState(() => _sourceQuestion = null);
    if (!asked.isCompleted) asked.complete();
  }

  // ─── 구글 로그인 (#97) ─────────────────────────────────────────────────────
  /// 'Google로 계속하기' — 로그인 탭이든 가입 탭이든 같은 일을 한다. 구글 계정 하나가 곧
  /// 계정이라 "가입"과 "로그인"이 따로 없다: 처음이면 서버가 계정을 만들고, 아니면 그 계정으로
  /// 들어간다. 어느 쪽이었는지는 응답을 보고 안다([GoogleAuthService.isNewAccount]).
  ///
  /// 순서(새 계정): 계정 고름 → `sign_up`(method=google) → 가입 직후 문항(#93) → 홈.
  /// 이메일 가입과 달리 확인 메일이 없어서 문항 다음이 곧 홈이다.
  Future<void> _continueWithGoogle() async {
    if (_busy) return;
    final messenger = ScaffoldMessenger.of(context);
    setState(() {
      _googleFlow = true;
      _error = null;
    });
    try {
      final res = await GoogleAuthService.signIn();
      if (res == null) {
        // 계정 선택 창을 닫았다 — 아무 일도 없었던 것처럼 돌아간다. 오류 문구도 없다.
        _endGoogleFlow();
        return;
      }
      if (GoogleAuthService.isNewAccount(res)) {
        unawaited(
            AnalyticsService.signUp(SignUpMethod.google).catchError((_) {}));
        await _askSignupSourceAfterGoogle();
      }
      if (!mounted) return;
      final userId =
          res.user?.id ?? Supabase.instance.client.auth.currentUser?.id;
      if (userId != null) {
        unawaited(AnalyticsService.identify(userId).catchError((_) {}));
      }
      _goHome();
    } catch (e) {
      if (_endGoogleFlow()) return;
      messenger.showSnackBar(SnackBar(
        content: Text(GoogleAuthService.errorMessage(e)),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        duration: const Duration(seconds: 5),
      ));
    }
  }

  /// 구글 흐름이 로그인 없이 끝났다(취소 · 실패) — 화면을 누르기 전 상태로 돌린다.
  /// 돌려주는 값은 "이 화면에 더 할 일이 없다"(화면이 사라졌거나 홈으로 보냈다).
  bool _endGoogleFlow() {
    if (!mounted) return true;
    // 구글 창이 떠 있는 사이 다른 길로 로그인이 됐을 수 있다(확인 메일의 링크로 돌아온 경우).
    // 그 signedIn은 initState의 리스너가 흘려보냈으므로, 막아 둔 화면 전환을 여기서 대신 한다.
    // 이때는 _googleFlow를 켠 채로 둔다 — signedIn이 아직 배달 중일 수 있어서, 끄면 리스너가
    // 홈으로 한 번 더 보낸다(#97 때 테스트에서 실제로 두 번 떴다. #101부터는 _goHome이 그
    // 두 번째를 건너뛰므로 겹으로 막는 셈이다).
    if (Supabase.instance.client.auth.currentSession != null) {
      _goHome();
      return true;
    }
    setState(() => _googleFlow = false);
    return false;
  }

  /// 구글로 새로 가입한 직후의 문항 (#97) — [_askSignupSourceOnce]와 같은 문항이고 조건만 다르다
  /// (세션이 이미 있다). **던지지 않는다** — 여기서 새면 로그인이 됐는데도 오류가 뜬다.
  Future<void> _askSignupSourceAfterGoogle() async {
    try {
      if (!await shouldAskSignupSourceAfterGoogleSignUp() || !mounted) return;
      final asked = Completer<void>();
      setState(() => _sourceQuestion = asked);
      await asked.future;
    } catch (_) {
      // 문항은 없어도 되는 것이다 — 그대로 홈으로 간다.
    }
  }

  Future<void> _forgotPassword() async {
    final email = _emailCtrl.text.trim();
    // 비번 찾기는 입력칸이 이메일 하나뿐이라, 뭘 입력해야 하는지 더 분명히 알린다.
    final emailErr = email.isEmpty
        ? '비밀번호를 찾을 이메일을 입력해줘요'
        : _emailError(email);
    if (emailErr != null) {
      setState(() => _error = emailErr);
      return;
    }
    setState(() { _loading = true; _error = null; });
    try {
      await Supabase.instance.client.auth.resetPasswordForEmail(
        email,
        redirectTo: _redirectUrl,
      );
      if (!mounted) return;
      // Supabase는 **가입 안 된 주소에도 성공을 돌려준다** — 누가 가입했는지
      // 캐내는 걸 막는 설계. 그래서 "보냈어요"라고 단정하면 오타를 쳐도
      // 성공처럼 보여 사용자가 메일함만 하염없이 기다리게 된다.
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('가입된 이메일이라면 $email 로 재설정 메일이 갔어요.\n'
              '안 오면 스팸함과 주소를 확인해줘요'),
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12)),
          duration: const Duration(seconds: 5),
        ),
      );
    } catch (_) {
      setState(() => _error = '메일 전송에 실패했어요. 이메일을 확인해줘요.');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _koreanError(String msg) {
    if (msg.contains('Invalid login')) return '이메일 또는 비밀번호가 틀렸어요';
    if (msg.contains('already registered')) return '이미 가입된 이메일이에요. 로그인해봐요';
    if (msg.contains('not confirmed')) return '이메일 인증이 필요해요. 받은편지함을 확인해줘요';
    if (isPasswordTooShortError(msg)) return kPasswordTooShortMessage;
    if (msg.contains('valid email')) return '올바른 이메일 형식이 아니에요';
    return msg;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    // 가입 직후 문항 (#93). 새 화면을 쌓지 않고 이 화면 안에서 바꿔 보여 준다 — 문항이 떠 있는
    // 동안 메일의 링크로 돌아와도 initState의 pushReplacement가 전과 똑같이 이 화면을 갈아 낀다.
    if (_sourceQuestion != null) {
      return Scaffold(
        body: SafeArea(
          child: SignupSourceQuestion(onDone: _closeSourceQuestion),
        ),
      );
    }
    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 36),
              // 작은 브랜드
              Center(
                child: Text('Noting',
                    style: TextStyle(
                      fontSize: 15, fontWeight: FontWeight.w600,
                      color: cs.onSurface.withOpacity(0.4),
                      letterSpacing: 0.5,
                    )),
              ),
              const SizedBox(height: 24),
              // 상단 세그먼티드 탭 (로그인 / 회원가입)
              _buildModeTabs(cs),
              const SizedBox(height: 28),
              // 큰 모드 헤딩 + 서브카피
              Text(
                _isLogin ? '돌아왔어요?' : '새 계정 만들기',
                style: TextStyle(
                  fontSize: 24, fontWeight: FontWeight.w700,
                  color: cs.onSurface, letterSpacing: -0.5,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                _isLogin
                    ? '이메일과 비밀번호로 로그인해요.'
                    : '확인 메일을 보내드릴게요. 메일함을 열어주세요.',
                style: TextStyle(
                    fontSize: 13, color: cs.onSurface.withOpacity(0.55),
                    height: 1.5),
              ),
              const SizedBox(height: 28),

              // 이메일
              TextField(
                controller: _emailCtrl,
                keyboardType: TextInputType.emailAddress,
                textInputAction: TextInputAction.next,
                decoration: InputDecoration(
                  labelText: '이메일',
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12)),
                  contentPadding: const EdgeInsets.symmetric(
                      horizontal: 16, vertical: 14),
                ),
              ),
              const SizedBox(height: 12),

              // 비밀번호
              TextField(
                controller: _pwCtrl,
                obscureText: true,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _submit(),
                decoration: InputDecoration(
                  labelText: '비밀번호',
                  helperText: _isLogin ? null : kPasswordHelperText,
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12)),
                  contentPadding: const EdgeInsets.symmetric(
                      horizontal: 16, vertical: 14),
                ),
              ),

              // 비밀번호 찾기
              if (_isLogin)
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: _busy ? null : _forgotPassword,
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 4, vertical: 4),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: Text('비밀번호를 잊으셨나요?',
                        style: TextStyle(
                            fontSize: 12,
                            color: cs.primary.withOpacity(0.7))),
                  ),
                ),

              if (_error != null) ...[
                const SizedBox(height: 8),
                Text(_error!,
                    style: TextStyle(fontSize: 13, color: cs.error)),
              ],
              const SizedBox(height: 20),

              // 메인 액션 버튼 — 모드별 색/아이콘 차별화
              SizedBox(
                width: double.infinity,
                height: 52,
                child: FilledButton.icon(
                  onPressed: _busy ? null : _submit,
                  style: FilledButton.styleFrom(
                    backgroundColor:
                        _isLogin ? cs.primary : cs.onSurface.withOpacity(0.88),
                    foregroundColor: cs.onPrimary,
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14)),
                  ),
                  icon: _loading
                      ? const SizedBox.shrink()
                      : Icon(
                          _isLogin ? Icons.login_rounded : Icons.person_add_alt_1_rounded,
                          size: 18,
                        ),
                  label: _loading
                      ? const SizedBox(
                          width: 20, height: 20,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: Colors.white))
                      : Text(_isLogin ? '로그인' : '회원가입',
                          style: const TextStyle(
                              fontSize: 15, fontWeight: FontWeight.w600)),
                ),
              ),

              // 구글 로그인 (#97). 클라이언트 ID가 비어 있으면 이 묶음이 통째로 없다 —
              // 화면이 전과 같다. 로그인 · 회원가입 탭 어느 쪽에서도 같은 버튼이다.
              if (GoogleAuthService.isAvailable) ...[
                const SizedBox(height: 20),
                Row(
                  children: [
                    Expanded(
                        child: Divider(
                            color: cs.onSurface.withValues(alpha: 0.12))),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Text('또는',
                          style: TextStyle(
                              fontSize: 12,
                              color: cs.onSurface.withValues(alpha: 0.45))),
                    ),
                    Expanded(
                        child: Divider(
                            color: cs.onSurface.withValues(alpha: 0.12))),
                  ],
                ),
                const SizedBox(height: 20),
                GoogleContinueButton(
                  onPressed: _busy ? null : _continueWithGoogle,
                  busy: _googleFlow,
                ),
              ],
              const SizedBox(height: 28),
            ],
          ),
        ),
      ),
    );
  }

  // ─── 상단 세그먼티드 탭 ────────────────────────────────────────────────────
  Widget _buildModeTabs(ColorScheme cs) {
    Widget tab(String label, bool isLogin) {
      final selected = _isLogin == isLogin;
      return Expanded(
        child: GestureDetector(
          onTap: () {
            if (_busy) return;
            setState(() {
              _isLogin = isLogin;
              _error = null;
            });
          },
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            margin: const EdgeInsets.all(3),
            padding: const EdgeInsets.symmetric(vertical: 10),
            decoration: BoxDecoration(
              color: selected ? cs.surface : Colors.transparent,
              borderRadius: BorderRadius.circular(11),
              boxShadow: selected
                  ? [
                      BoxShadow(
                        color: Colors.black.withOpacity(0.07),
                        blurRadius: 4,
                        offset: const Offset(0, 1),
                      ),
                    ]
                  : null,
            ),
            child: Center(
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight:
                      selected ? FontWeight.w700 : FontWeight.w500,
                  color: selected
                      ? cs.onSurface
                      : cs.onSurface.withOpacity(0.45),
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      decoration: BoxDecoration(
        color: cs.onSurface.withOpacity(0.06),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(children: [tab('로그인', true), tab('회원가입', false)]),
    );
  }
}
