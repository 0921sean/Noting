// PostHog Capture API에 HTTP로 직접 이벤트를 보내는 얇은 클라이언트.
//
// SDK 대신 raw HTTP를 쓰는 이유: posthog_flutter가 요구하는 AGP/Kotlin 버전이
// 현재 프로젝트 툴체인보다 높아 빌드가 깨짐. 6개 이벤트만 보내면 되는 우리
// 규모에선 SDK가 과함. /capture 엔드포인트로 단발 POST만 해도 충분.
//
// 동작:
//  - distinct_id: 로그인 후엔 Supabase user UUID, 그 전엔 익명 UUID (앱 설치 식별).
//  - 익명 UUID는 SharedPreferences에 저장 — 앱 재설치 전까지 유지.
//  - 로그인 시 identify로 익명 ID를 user UUID에 alias (PostHog의 $identify).
//  - 모든 호출 fire-and-forget. 네트워크 실패해도 앱 정상 작동.
//  - 설정의 '사용 통계 보내기'를 끄면 아무것도 나가지 않는다 — 나가는 길은 [_send] 하나고,
//    그 첫 줄이 문이다(#67).

import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:share_plus/share_plus.dart' show ShareResultStatus;
import 'package:shared_preferences/shared_preferences.dart';
import '../config.dart';

/// 시간 기록이 어느 길로 저장됐는지 — `time_recorded`의 `source` 속성.
/// 문자열 대신 enum인 이유: 부르는 곳(todo_screen)은 화면 테스트가 없어 오타를 잡을 길이 없다.
enum TimeRecordSource {
  /// ▶ 타이머를 멈춰서
  timer,

  /// '직접 입력'으로 시작·끝을 골라서
  manual,
}

class AnalyticsService {
  static const _kAnonIdKey = 'analytics_anon_id';
  static const _kUserIdKey = 'analytics_user_id';
  // ⚠️ 이 이름을 바꾸면 이미 꺼 둔 사람의 설정이 조용히 '켬'으로 돌아간다.
  static const _kUsageStatsKey = 'analytics_usage_stats_enabled';
  static bool _enabled = false;
  static String? _distinctId; // 현재 활성 ID (user UUID 또는 anon)

  /// 설정의 '사용 통계 보내기' (#67). 저장된 값이 없으면 켬 — 기기에만 저장한다.
  /// [_enabled]와는 다른 것이다: 저쪽은 "보낼 곳(키)이 있는가", 이쪽은 "사용자가 허락했는가".
  static bool _usageStatsEnabled = true;

  /// 설정 화면이 스위치를 그릴 때 읽는다. [initialize]가 끝난 뒤의 값이 저장된 값이다.
  static bool get usageStatsEnabled => _usageStatsEnabled;

  /// 설정 화면의 스위치가 부른다.
  ///
  /// **끄고 켠 사실은 이벤트로 보내지 않는다** — 끄는 순간의 "마지막 한 건"도 없다.
  /// 저장에 실패하면 원래 값으로 되돌리고 던진다: 화면은 꺼졌다고 보여 주는데 다음 실행에
  /// 다시 켜져 있는 일이 없게, 부르는 쪽이 실패를 알아야 한다.
  static Future<void> setUsageStatsEnabled(bool enabled) async {
    final before = _usageStatsEnabled;
    // 메모리 값부터 바꾼다 — 저장을 기다리는 사이에 생긴 이벤트도 새 설정을 따른다.
    _usageStatsEnabled = enabled;
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = await prefs.setBool(_kUsageStatsKey, enabled);
      if (!saved) throw StateError('사용 통계 설정을 저장하지 못했다');
    } catch (_) {
      _usageStatsEnabled = before;
      rethrow;
    }
  }

  /// 테스트 전용 — 전송하는 대신 (이벤트 이름, 속성)을 받아 본다.
  /// CI의 config 더미는 PostHog 키가 비어 있어 [_enabled]가 꺼진다. 이 구멍이 없으면
  /// "어떤 이벤트가 어떤 속성으로 나가는지"를 테스트가 확인할 길이 없다.
  @visibleForTesting
  static void Function(String event, Map<String, Object> props)? debugSink;

  /// main.dart에서 호출. 익명 ID 로드/생성 + 저장된 user ID 복원.
  static Future<void> initialize() async {
    // 사용자 설정은 키가 없는 빌드에서도 읽는다(설정 화면이 보여 준다). 그리고 [_enabled]를
    // 켜기 **전에** 읽는다 — 읽는 동안 들어온 호출이 기본값(켬)으로 나가는 틈을 두지 않는다.
    final prefs = await SharedPreferences.getInstance();
    _usageStatsEnabled = prefs.getBool(_kUsageStatsKey) ?? true;
    if (kPostHogApiKey.isEmpty) return;
    _enabled = true;
    final userId = prefs.getString(_kUserIdKey);
    if (userId != null) {
      _distinctId = userId;
      return;
    }
    var anon = prefs.getString(_kAnonIdKey);
    if (anon == null) {
      anon = _generateAnonId();
      await prefs.setString(_kAnonIdKey, anon);
    }
    _distinctId = anon;
  }

  /// 로그인/가입 성공 시 호출. PostHog의 $identify로 익명→user 매핑.
  ///
  /// '사용 통계 보내기'가 꺼져 있으면 ID는 기기에만 적어 두고 `$identify`는 나가지 않는다
  /// ([_send]의 문). 꺼진 동안 로그인한 사람이 나중에 다시 켜면 그때부터의 이벤트는 계정 ID로
  /// 나가지만, 익명 ID와 잇는 `$identify`는 뒤늦게 보내지 않는다.
  static Future<void> identify(String userId) async {
    // 키가 없으면 할 일이 없다. 다만 테스트가 받아 보는 중이면 계속 간다 — 그래야 키 없는
    // CI에서도 "켜져 있으면 $identify가 나가고, 꺼져 있으면 안 나간다"를 둘 다 볼 수 있다.
    if (!_enabled && debugSink == null) return;
    final prefs = await SharedPreferences.getInstance();
    final prevAnon = prefs.getString(_kAnonIdKey);
    await prefs.setString(_kUserIdKey, userId);
    _distinctId = userId;
    // 익명 ID가 있고 새 userId와 다르면 alias (코호트 연속성 유지)
    if (prevAnon != null && prevAnon != userId) {
      await _send('\$identify', extra: {
        '\$anon_distinct_id': prevAnon,
      });
    } else {
      await _send('\$identify');
    }
  }

  /// 로그아웃/계정 삭제 시 호출. 새 익명 ID로 재시작.
  static Future<void> reset() async {
    if (!_enabled) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kUserIdKey);
    final newAnon = _generateAnonId();
    await prefs.setString(_kAnonIdKey, newAnon);
    _distinctId = newAnon;
  }

  static Future<void> _send(String event,
      {Map<String, Object>? props, Map<String, Object>? extra}) async {
    // ── 문 (#67) ── 사용자가 '사용 통계 보내기'를 껐으면 여기서 끝난다.
    // PostHog로 나가는 길은 이 함수 하나뿐이라($identify도 여기를 지난다) 이 한 줄이 전부를 막는다.
    // 테스트용 debugSink보다도 앞에 둔다 — 테스트가 보는 것과 실제 전송이 같은 문을 지나야
    // 테스트의 "0건"이 실제 전송에도 성립한다.
    if (!_usageStatsEnabled) return;
    final sink = debugSink;
    if (sink != null) {
      sink(event, {...?props});
      return;
    }
    if (!_enabled || _distinctId == null) return;
    if (kDebugMode) {
      debugPrint('[analytics] $event ${props ?? {}}');
    }
    try {
      final body = <String, Object>{
        'api_key': kPostHogApiKey,
        'event': event,
        'distinct_id': _distinctId!,
        'properties': {
          if (props != null) ...props,
          if (extra != null) ...extra,
          '\$lib': 'noting-flutter',
        },
        'timestamp': DateTime.now().toUtc().toIso8601String(),
      };
      await http
          .post(
            Uri.parse('$kPostHogHost/i/v0/e/'),
            headers: {'content-type': 'application/json'},
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 5));
    } catch (_) {
      // 의도적 무시 — analytics 실패가 앱 기능에 영향 주지 않게
    }
  }

  static String _generateAnonId() {
    final r = Random.secure();
    // 32자리 hex (UUID 비슷한 길이, 식별만 가능하면 됨)
    final bytes = List<int>.generate(16, (_) => r.nextInt(256));
    return bytes
        .map((b) => b.toRadixString(16).padLeft(2, '0'))
        .join();
  }

  // ── 코어 6개 ─────────────────────────────────────────────────────────────
  static Future<void> signUp(SignUpMethod method) => _send('sign_up', props: {'method': method.wire});
  static Future<void> onboardingCompleted() => _send('onboarding_completed');
  static Future<void> appOpen(String source) =>
      _send('app_open', props: {'source': source});
  static Future<void> noteCreated() => _send('note_created');
  static Future<void> todoCreated() => _send('todo_created');

  /// 공유 창이 닫힌 뒤, 그 결과에 맞는 이벤트를 보낸다 (#60). `format`(#95) · `entry`(#99)는 파일 끝 참고.
  /// ⚠️ `planner_shared`의 뜻이 이 변경부터 달라진다. 전에는 공유 창을 띄우기만 해도
  /// (닫아도) 찍혔다. **이 변경이 들어간 빌드 앞뒤의 숫자를 이어서 보면 안 된다.**
  static Future<void> plannerShareResult(ShareResultStatus status,
          {required PlannerShareFormat format, required PlannerShareEntry entry}) =>
      _send(plannerShareEvent(status), props: {'format': format.wire, 'entry': entry.wire});

  /// 공유 창 결과 → 이벤트 이름.
  ///  - success: 공유 창에서 앱을 **골랐다**. 그 앱 안에서 실제로 올렸는지는 OS가 알려 주지
  ///    않는다 — "스토리에 올린 수"가 아니라 그 상한이다.
  ///  - dismissed: 아무것도 고르지 않고 창을 닫았다.
  ///  - unavailable: 결과를 알 수 없다. 공유로 세지 않고, 닫음으로도 세지 않는다.
  ///    안드로이드에서 이 값은 앞선 공유가 끝나기 전에 또 공유하거나 화면(Activity) 없이
  ///    공유할 때만 나온다(share_plus 10.1.4 소스). 플래너 화면은 둘 다 해당하지 않아
  ///    평소엔 안 찍힌다 — 찍히면 계측이 깨진 기기가 있다는 신호라 버리지 않고 따로 남긴다.
  static String plannerShareEvent(ShareResultStatus status) =>
      switch (status) {
        ShareResultStatus.success => 'planner_shared',
        ShareResultStatus.dismissed => 'planner_share_dismissed',
        ShareResultStatus.unavailable => 'planner_share_unknown',
      };

  // ── 채점표 (docs/PRODUCT_DIRECTION.md 6.1절) ────────────────────────────
  /// 시간 기록 한 건이 **끝 시각까지 저장됐을 때** (#60). 채점표 첫 지표
  /// "7일 중 기록한 날 수"는 이 이벤트가 1건 이상 있는 날을 센다.
  ///
  /// [minutes]는 기록 길이. 시작 시각을 알 수 없으면 뺀다 — 그래도 "기록한 날"은 세야
  /// 하므로 이벤트 자체는 보낸다. 0분(같은 분에 시작·정지)도 그대로 보낸다 — 걸러 볼지는
  /// 읽는 쪽이 `minutes`로 정한다.
  static Future<void> timeRecorded({
    required TimeRecordSource source,
    int? minutes,
  }) =>
      _send('time_recorded', props: {
        'source': source.name,
        if (minutes != null) 'minutes': minutes,
      });

  // ── 2차 ────────────────────────────────────────────────────────────────
  static Future<void> aiClassifyUsed(
          {required bool success, int? notesCount}) =>
      _send('ai_classify_used', props: {
        'success': success,
        if (notesCount != null) 'notes_count': notesCount,
      });

  /// '지난주 같은 요일 불러오기'로 할 일이 실제로 들어갔을 때.
  /// [entry]는 어디서 눌렀는지 — 'menu'(날짜 줄 메뉴) / 'empty_state'(빈 날 버튼).
  /// 빈 날 버튼이 안 쓰이면 반복 일과 가설 자체를 다시 봐야 해서 나눠 둔다.
  static Future<void> templateApplied({
    required int count,
    required int skipped,
    required String entry,
  }) =>
      _send('template_applied', props: {
        'template': 'last_week',
        'count': count,
        'skipped': skipped,
        'entry': entry,
      });

  // ── 가입 경로 (#93) ─────────────────────────────────────────────────────
  // 채점표 이벤트지만 파일 끝에 둔다 — 위쪽 줄 번호를 docs/legal/consistency-check.md가
  // 방침 문장의 근거로 적고 있어서, 가운데에 끼워 그 번호들을 밀지 않으려고.

  /// 가입 직후 한 문항의 답. 채점표 넷째 지표 "공유 이미지를 보고 설치"(6.1절)와 접는 기준
  /// K5(6.2절)는 이 이벤트의 `source`가 `shared_image`인 수다.
  ///
  /// 건너뛴 것도 `skipped`로 보낸다 — 안 물어본 가입(이 이벤트 없음)과 구분하려고.
  /// 다른 이벤트와 똑같이 [_send]를 지나므로 '사용 통계 보내기'를 끄면 나가지 않는다.
  static Future<void> signupSource(SignupSource source) =>
      _send('signup_source', props: {'source': source.wire});

  // ── 하루 끝 "오늘 한 장" 카드 (#99) ─────────────────────────────────────
  // 클래스 끝에 둔 이유는 위 가입 경로와 같다 — 256행까지의 줄 번호를 밀지 않으려고.

  /// 카드가 보였을 때 · [공유]를 눌렀을 때 · [닫기]를 눌렀을 때. 이벤트 이름은 [action]이 정한다
  /// (`share_prompt_shown` · `share_prompt_tapped` · `share_prompt_dismissed`).
  ///
  /// 속성은 셋 다 같다 — 그 카드가 만들어진 때의 값이다(누른 때의 값이 아니다):
  ///  - `trigger`: 무엇이 카드를 띄웠나(`timer_stop` / `evening_open`).
  ///  - `local_hour`: 그때 기기 시각의 '시'(0~23). 21시라는 처음 값을 고칠 재료다.
  ///  - `recorded_minutes`: 그때까지 그날 기록의 합계(분).
  /// 할 일 이름 · 기록의 시각 · 그림은 나가지 않는다.
  ///
  /// 부르는 곳은 lib/services/share_prompt_service.dart 하나다 — `kSharePromptEnabled`가
  /// 꺼져 있으면 거기서 아무도 부르지 않는다. 다른 이벤트와 똑같이 [_send]를 지나므로
  /// '사용 통계 보내기'를 끄면 나가지 않는다.
  static Future<void> sharePrompt(
    SharePromptAction action, {
    required SharePromptTrigger trigger,
    required int localHour,
    required int recordedMinutes,
  }) =>
      _send(action.wire, props: {
        'trigger': trigger.wire,
        'local_hour': localHour,
        'recorded_minutes': recordedMinutes,
      });
}

/// 가입 직후 문항 "Noting을 어디서 알게 되셨나요?"의 답 — `signup_source`의 `source` 속성 (#93).
///
/// PostHog에 나가는 문자열은 [wire]다. enum 이름을 그대로 쓰지 않고 따로 적은 이유: 이름을
/// 다듬다가(`sharedImage` 등) PostHog에서 거르는 값이 조용히 바뀌지 않게.
/// 값은 이 다섯뿐이고 직접 적는 칸은 없다 — 고른 것 말고는 아무것도 나가지 않는다.
enum SignupSource {
  /// 지인 소개
  friend('friend'),

  /// 인스타그램 스토리 · 공유된 플래너 이미지 — K5가 세는 답
  sharedImage('shared_image'),

  /// 플레이스토어 · 검색
  search('search'),

  /// 기타
  other('other'),

  /// 고르지 않고 건너뜀 (뒤로 가기 포함)
  skipped('skipped');

  const SignupSource(this.wire);
  final String wire;
}

/// 플래너를 어떤 형식으로 공유했는지 — 공유 이벤트 3종(`planner_shared` ·
/// `planner_share_dismissed` · `planner_share_unknown`)의 `format` 속성 (#95).
///
/// 파일 끝에 둔 이유는 [SignupSource]와 같다(위쪽 줄 번호를 밀지 않으려고). PostHog에 나가는
/// 문자열은 [wire]다 — enum 이름을 다듬어도 거르는 값이 조용히 바뀌지 않게 따로 적었다.
/// 값은 이 둘뿐이고, 그림이나 할 일 내용은 여전히 나가지 않는다.
///
/// ⚠️ 이 속성이 없는 이벤트는 #95 전 빌드가 보낸 것이다(그때는 원본 형식뿐이었다).
/// 형식별로 셀 때 '속성 없음'을 `original`에 합쳐 읽는다.
enum PlannerShareFormat {
  /// 원본 — 1125×2001. #95 전과 같은 그림(바이트 단위로 같아야 한다)
  original('original'),

  /// 스토리용 — 1080×1920. 원본을 줄여 스토리 안전영역에 넣고 `▶ Noting`을 붙인 것
  story('story');

  const PlannerShareFormat(this.wire);
  final String wire;
}

/// 어떤 방법으로 가입했는지 — `sign_up`의 `method` 속성 (#97).
///
/// 파일 끝에 둔 이유는 [SignupSource]와 같다(위쪽 줄 번호를 밀지 않으려고 — `signUp`도 한 줄
/// 그대로 그 자리에 있다). PostHog에 나가는 문자열은 [wire]다.
///
/// ⚠️ 이 속성이 없는 `sign_up`은 #97 전 빌드가 보낸 것이다(그때는 이메일 가입뿐이었다).
/// 방법별로 셀 때 '속성 없음'을 `email`에 합쳐 읽는다.
///
/// ⚠️ 두 값은 세는 기준이 다르다. `email`은 가입 버튼을 눌러 서버가 받아들일 때마다 찍힌다 —
/// 이미 가입된 주소로 또 눌러도 찍힌다(#93 때 적어 둔 것, 고치지 않았다). `google`은 서버가
/// 계정을 **새로 만들었다고 판정될 때만** 찍힌다(`GoogleAuthService.isNewAccount`).
enum SignUpMethod {
  /// 이메일 + 비밀번호 (확인 메일을 보내는 가입)
  email('email'),

  /// 'Google로 계속하기'로 처음 들어온 계정
  google('google');

  const SignUpMethod(this.wire);
  final String wire;
}

/// 플래너 공유가 어디서 시작됐는지 — 공유 이벤트 3종(`planner_shared` ·
/// `planner_share_dismissed` · `planner_share_unknown`)의 `entry` 속성 (#99).
///
/// [PlannerShareFormat]과 같은 방식이다: 파일 끝에 두고, PostHog에 나가는 문자열은 [wire]로
/// 따로 적는다. 플래너 화면이 **어떻게 열렸는지**를 말한다 — 카드의 [공유]로 열린 플래너
/// 화면에서 일어난 공유는 곧바로 뜬 공유 창이든, 그 화면의 버튼을 다시 누른 것이든 전부
/// `end_of_day_card`다.
///
/// `kSharePromptEnabled`와 상관없이 붙는다 — 카드가 꺼진 빌드의 공유는 전부 `planner_button`이다.
///
/// ⚠️ 이 속성이 없는 이벤트는 #99 전 빌드가 보낸 것이다(그때는 플래너 버튼뿐이었다).
/// 들어온 길별로 셀 때 '속성 없음'을 `planner_button`에 합쳐 읽는다.
enum PlannerShareEntry {
  /// 투두 화면의 '플래너' 버튼으로 연 플래너 화면
  plannerButton('planner_button'),

  /// 하루 끝 "오늘 한 장" 카드의 [공유]로 연 플래너 화면
  endOfDayCard('end_of_day_card');

  const PlannerShareEntry(this.wire);
  final String wire;
}

/// 하루 끝 카드를 무엇이 띄웠는지 — `share_prompt_*`의 `trigger` 속성 (#99).
/// 값은 연구 문서(docs/research/2026-12-12_share_loop.md 제안 2)의 둘이다.
enum SharePromptTrigger {
  /// 밤에 ▶ 타이머를 멈춘 직후
  timerStop('timer_stop'),

  /// 밤에 투두 화면이 열렸을 때 — 앱을 켰거나, 켜 둔 앱으로 돌아왔거나
  eveningOpen('evening_open');

  const SharePromptTrigger(this.wire);
  final String wire;
}

/// 하루 끝 카드에 일어난 일 — 이벤트 이름이 곧 [wire]다 (#99).
enum SharePromptAction {
  /// 카드가 화면에 나타났다. 하루에 한 번만 센다(같은 날 앱을 다시 켜 또 보여도 다시 안 센다)
  shown('share_prompt_shown'),

  /// [공유]를 눌렀다 — 실제로 공유했는지는 `planner_shared`의 `entry`가 말한다
  tapped('share_prompt_tapped'),

  /// [닫기]를 눌렀다
  dismissed('share_prompt_dismissed');

  const SharePromptAction(this.wire);
  final String wire;
}
