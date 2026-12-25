// 하루 끝 "오늘 한 장" 카드(#99) — 띄울지 정하고, 그날의 일을 기기에 적고, 계측을 보낸다.
//
// 규칙(조건 다섯 · 숫자)은 lib/utils/share_prompt.dart의 순수 함수에 있다. 여기는 그 함수에
// 넣을 값을 모으는 곳이다: 지금 시각, 기기에 적어 둔 것(SharedPreferences), 서버의 지난 기록.
//
// ── 문 ── 밖에서 부르는 함수는 전부 첫 줄에서 `kSharePromptEnabled`를 본다. 꺼져 있으면
// 기기 저장소도 서버도 계측도 건드리지 않고 돌아간다. 부르는 쪽(todo_screen)도 같은 값을
// 보지만 여기서 한 번 더 막는다 — 부르는 곳이 늘어도 꺼진 빌드에서 새는 것이 없게.
//
// 기기에 적는 것은 날짜('YYYY-MM-DD') 셋뿐이다. 기기 기준이라 같은 폰에서 계정을 바꿔도
// 그날 닫은 카드는 다시 안 뜬다.

import 'package:flutter/foundation.dart';
import 'package:share_plus/share_plus.dart' show ShareResultStatus;
import 'package:shared_preferences/shared_preferences.dart';
import '../feature_flags.dart';
import '../models/time_record.dart';
import '../utils/share_prompt.dart';
import 'analytics_service.dart';

/// 띄우기로 한 카드 한 장. 계측 3종(`shown` · `tapped` · `dismissed`)이 이 값을 그대로 싣는다.
@immutable
class SharePromptOffer {
  const SharePromptOffer({
    required this.dayKey,
    required this.trigger,
    required this.localHour,
    required this.recordedMinutes,
  });

  /// 이 카드가 말하는 '오늘' — 'YYYY-MM-DD'. 날이 바뀌면 이 카드는 더는 띄우지 않는다.
  final String dayKey;
  final SharePromptTrigger trigger;

  /// 띄우기로 정한 때의 기기 시각의 '시'.
  final int localHour;

  /// 그때까지 그날 기록의 합계(분).
  final int recordedMinutes;
}

class SharePromptService {
  // ⚠️ 이름을 바꾸면 그날 이미 닫았거나 공유한 사람에게 카드가 다시 뜬다(하루 지나면 풀린다).
  static const _kClosedDayKey = 'share_prompt_closed_day';
  static const _kSharedDayKey = 'share_prompt_shared_day';
  static const _kShownDayKey = 'share_prompt_shown_day';

  // 기기에 적은 것과 같은 값을 메모리에도 둔다. 저장을 기다리는 사이에(또는 저장이 실패해도)
  // 방금 닫은 카드가 다음 판단에서 다시 뜨지 않게 — 쓰는 쪽이 먼저 여기를 고친다.
  static String? _closedDay;
  static String? _sharedDay;
  static String? _shownDay;

  /// 테스트 전용 — 지금 시각을 정해 준다. 21시 전후를 시계를 기다리지 않고 보려고.
  @visibleForTesting
  static DateTime Function()? debugNow;

  static DateTime _now() => (debugNow ?? DateTime.now)();

  /// 이 서비스의 시계로 본 오늘('YYYY-MM-DD'). 투두 화면이 카드를 '오늘 것'으로 볼지 정할 때
  /// 쓴다 — 판단([evaluate])과 같은 시계를 봐야 날이 바뀌는 순간에 둘이 어긋나지 않는다.
  /// 시계만 읽는다(저장소 · 서버 · 계측에 닿지 않는다) — 그래서 플래그 문이 없는 유일한 함수다.
  static String todayKey() => dayKeyOf(_now());

  /// 테스트 전용 — 메모리에 둔 값을 지운다(앱을 껐다 켠 것과 같다. 기기에 적은 것은 그대로다).
  @visibleForTesting
  static void debugForgetMemory() {
    _closedDay = null;
    _sharedDay = null;
    _shownDay = null;
  }

  /// 지금 카드를 띄울지 정한다. 띄운다면 그 카드를, 아니면 null을 돌려준다.
  ///
  /// 싼 것부터 본다 — 시각과 그날 기록은 기기 안에서 끝나고, 거기서 걸리면 저장소도 서버도
  /// 읽지 않는다. 서버([readRecordsBetween])는 앞의 네 조건을 다 지난 밤에만 한 번 읽는다.
  ///
  ///  - [todayRecords]: 투두 화면이 들고 있는 오늘의 시간 기록 — 플래너가 그릴 바로 그 기록이다.
  ///  - [readRecordsBetween]: [from, before) 날짜들의 시간 기록(SupabaseService.readTimeRecordsBetween).
  ///
  /// 읽다가 난 오류는 그대로 던진다 — 부르는 쪽이 삼키고 카드를 안 띄운다.
  static Future<SharePromptOffer?> evaluate({
    required SharePromptTrigger trigger,
    required Iterable<TimeRecord> todayRecords,
    required Future<Map<String, List<TimeRecord>>> Function(
            String fromDate, String beforeDate)
        readRecordsBetween,
  }) async {
    if (!kSharePromptEnabled) return null;
    final now = _now();
    final today = dayKeyOf(now);
    final minutes = recordedMinutesOfDay(todayRecords);

    // 아직 모르는 값은 너그럽게 넣어 묻는다 — 값을 더 알수록 막히는 쪽으로만 바뀌므로,
    // 여기서 show가 아니면 나머지를 읽어도 show가 될 수 없다.
    bool shows({
      bool shared = false,
      bool closed = false,
      List<int> previous = const [],
    }) =>
        sharePromptVerdict(
          now: now,
          recordedMinutesToday: minutes,
          previousRecordDayMinutes: previous,
          sharedToday: shared,
          closedToday: closed,
        ) ==
        SharePromptVerdict.show;

    // ①② 시각 · 그날 기록
    if (!shows()) return null;

    // ③④ 기기에 적어 둔 것
    final prefs = await SharedPreferences.getInstance();
    final shared =
        _sharedDay == today || prefs.getString(_kSharedDayKey) == today;
    final closed =
        _closedDay == today || prefs.getString(_kClosedDayKey) == today;
    if (!shows(shared: shared, closed: closed)) return null;

    // ⑤ 직전 기록일 — 오늘은 빼고 읽는다(오늘 것은 화면이 든 값을 쓴다)
    final history = await readRecordsBetween(lookbackStartKey(now), today);
    final previous = recentRecordDayMinutes(dailyRecordedMinutes(history),
        beforeDay: today);
    // 읽는 사이에 닫거나 공유했을 수 있다 — 메모리 값은 다시 본다.
    if (!shows(
      shared: shared || _sharedDay == today,
      closed: closed || _closedDay == today,
      previous: previous,
    )) {
      return null;
    }

    return SharePromptOffer(
      dayKey: today,
      trigger: trigger,
      localHour: now.hour,
      recordedMinutes: minutes,
    );
  }

  /// 카드가 화면에 나타났다 — `share_prompt_shown`. **하루에 한 번만** 보낸다: 같은 날 앱을
  /// 다시 켜서 카드가 또 보여도(닫지도 공유하지도 않았으면 또 보인다) 다시 세지 않는다.
  static Future<void> noteShown(SharePromptOffer offer) async {
    if (!kSharePromptEnabled) return;
    if (_shownDay == offer.dayKey) return;
    _shownDay = offer.dayKey;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getString(_kShownDayKey) == offer.dayKey) return;
      // 보내기 전에 적는다 — 보내는 도중에 앱이 꺼져도 다음 실행에서 두 번 세지 않는다.
      await prefs.setString(_kShownDayKey, offer.dayKey);
    } catch (_) {
      // 기기에 못 적어도 이 실행에서 한 번은 센다(위 메모리 값이 두 번째를 막는다).
    }
    await _track(SharePromptAction.shown, offer);
  }

  /// [공유]를 눌렀다 — `share_prompt_tapped`. 그날은 카드를 다시 띄우지 않는다: 이미 플래너
  /// 화면까지 가 본 사람에게 같은 카드를 또 내미는 것은 조르는 일이다.
  static Future<void> noteTapped(SharePromptOffer offer) =>
      _close(SharePromptAction.tapped, offer);

  /// [닫기]를 눌렀다 — `share_prompt_dismissed`. 그날은 카드를 다시 띄우지 않는다.
  static Future<void> noteDismissed(SharePromptOffer offer) =>
      _close(SharePromptAction.dismissed, offer);

  static Future<void> _close(
      SharePromptAction action, SharePromptOffer offer) async {
    if (!kSharePromptEnabled) return;
    _closedDay = offer.dayKey;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kClosedDayKey, offer.dayKey);
    } catch (_) {
      // 못 적으면 앱을 다시 켰을 때 한 번 더 뜰 수 있다. 이 실행에서는 메모리 값이 막는다.
    }
    await _track(action, offer);
  }

  /// 플래너 화면의 공유가 끝날 때마다 부른다(planner_screen.dart). **오늘의** 플래너를 공유 창에서
  /// 앱을 골라 보냈을 때만 '오늘은 공유했다'고 적는다 — 조건 ③.
  ///
  /// 지난 날의 플래너를 오늘 공유한 것은 '오늘 한 장'이 아니라서 적지 않는다. 어느 버튼으로
  /// (원본 · 스토리용) 어디서(플래너 버튼 · 카드) 공유했는지는 가리지 않는다.
  static Future<void> notePlannerShared(
      ShareResultStatus status, DateTime plannerDate) async {
    if (!kSharePromptEnabled) return;
    if (status != ShareResultStatus.success) return;
    final today = dayKeyOf(_now());
    if (dayKeyOf(plannerDate) != today) return;
    _sharedDay = today;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kSharedDayKey, today);
    } catch (_) {
      // 못 적어도 이 실행에서는 메모리 값으로 통한다.
    }
  }

  /// 이 실행 안에서 [dayKey]의 플래너를 공유했는가. 투두 화면이 플래너에서 돌아왔을 때
  /// 떠 있던 카드를 내릴지 볼 때 쓴다 — 방금 일어난 일이라 기기 저장소를 읽을 필요가 없다.
  static bool sharedInThisRun(String dayKey) =>
      kSharePromptEnabled && _sharedDay == dayKey;

  static Future<void> _track(SharePromptAction action, SharePromptOffer offer) =>
      AnalyticsService.sharePrompt(
        action,
        trigger: offer.trigger,
        localHour: offer.localHour,
        recordedMinutes: offer.recordedMinutes,
      );
}
