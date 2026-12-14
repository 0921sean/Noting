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
  static bool _enabled = false;
  static String? _distinctId; // 현재 활성 ID (user UUID 또는 anon)

  /// 테스트 전용 — 전송하는 대신 (이벤트 이름, 속성)을 받아 본다.
  /// CI의 config 더미는 PostHog 키가 비어 있어 [_enabled]가 꺼진다. 이 구멍이 없으면
  /// "어떤 이벤트가 어떤 속성으로 나가는지"를 테스트가 확인할 길이 없다.
  @visibleForTesting
  static void Function(String event, Map<String, Object> props)? debugSink;

  /// main.dart에서 호출. 익명 ID 로드/생성 + 저장된 user ID 복원.
  static Future<void> initialize() async {
    if (kPostHogApiKey.isEmpty) return;
    _enabled = true;
    final prefs = await SharedPreferences.getInstance();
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
  static Future<void> identify(String userId) async {
    if (!_enabled) return;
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
  static Future<void> signUp() => _send('sign_up');
  static Future<void> onboardingCompleted() => _send('onboarding_completed');
  static Future<void> appOpen(String source) =>
      _send('app_open', props: {'source': source});
  static Future<void> noteCreated() => _send('note_created');
  static Future<void> todoCreated() => _send('todo_created');

  /// 공유 창이 닫힌 뒤, 그 결과에 맞는 이벤트를 보낸다 (#60).
  ///
  /// ⚠️ `planner_shared`의 뜻이 이 변경부터 달라진다. 전에는 공유 창을 띄우기만 해도
  /// (닫아도) 찍혔다. **이 변경이 들어간 빌드 앞뒤의 숫자를 이어서 보면 안 된다.**
  static Future<void> plannerShareResult(ShareResultStatus status) =>
      _send(plannerShareEvent(status));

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
}
