// 하루 끝 "오늘 한 장" 카드(#99)를 띄울지 정하는 규칙 — 순수 함수만 있다.
//
// 설계 원본은 docs/research/2026-12-12_share_loop.md 2.2절 · 제안 2다. 거기 적힌 대로
// **숫자는 전부 처음 값(가설)이다** — 몇 시가 맞는지는 자료가 없고(기록 내보내기에 시각이 없다),
// 카드가 보낸 `local_hour` · `recorded_minutes`가 쌓인 뒤에 고치는 것이 순서다.
//
// 순수 함수로 뺀 이유: 경계값(21시 전후, 119 / 120분, 중앙값 절반)을 화면 없이 하나씩 짚어
// 보려고. 기기 저장소 · 서버 · 계측은 lib/services/share_prompt_service.dart가 맡는다.

import '../models/time_record.dart';

/// 조건 ① — 기기 로컬 시각으로 이 시부터 자정 전까지만 띄운다.
const int kSharePromptStartHour = 21;

/// 조건 ② — 그날 기록 합계가 이만큼(분)은 돼야 띄운다.
const int kSharePromptMinMinutes = 120;

/// 조건 ⑤ — 견주는 '직전 기록일'의 수. 기록일 = 기록이 1분이라도 있는 날.
const int kSharePromptHistoryDays = 7;

/// 직전 기록일을 찾으려고 거슬러 읽는 날 수(오늘 제외). 이 안에서 기록일이 7개가 안 되면
/// 있는 만큼만 쓴다 — 주 2일만 기록하는 사람도 7개가 차는 길이로 잡았다.
const int kSharePromptLookbackDays = 28;

/// 카드를 띄울지, 안 띄운다면 어느 조건에 걸렸는지.
enum SharePromptVerdict {
  /// 다섯 조건을 다 지났다 — 띄운다.
  show,

  /// ① 아직 밤이 아니다.
  tooEarly,

  /// ② 그날 기록이 모자라다.
  tooLittle,

  /// ③ 그날 플래너를 이미 공유했다.
  alreadyShared,

  /// ④ 그날 카드를 이미 닫았다.
  closedToday,

  /// ⑤ 그날 기록이 평소(직전 기록일들의 중앙값)의 절반에 못 미친다 — 보여주기 싫은 하루를
  /// 들이밀지 않는다.
  belowUsual,
}

/// 카드를 띄울지 정한다. 다섯 조건을 **전부** 지나야 [SharePromptVerdict.show]다.
///
///  - [now]: 기기 로컬 시각.
///  - [recordedMinutesToday]: 그날 기록 합계([recordedMinutesOfDay]).
///  - [previousRecordDayMinutes]: 직전 기록일들의 기록 합계([recentRecordDayMinutes]).
///    비어 있으면(처음 쓰는 사람) 견줄 평소가 없으므로 조건 ⑤에는 걸리지 않는다.
///  - [sharedToday] · [closedToday]: 기기에 적어 둔 값.
///
/// 모르는 값을 너그럽게(빈 목록 · false) 넣어 불러도 된다 — 값을 더 알수록 막히는 쪽으로만
/// 바뀐다. 그래서 싼 값만으로 먼저 물어 [show]가 아니면 나머지는 읽지 않아도 된다.
SharePromptVerdict sharePromptVerdict({
  required DateTime now,
  required int recordedMinutesToday,
  required List<int> previousRecordDayMinutes,
  required bool sharedToday,
  required bool closedToday,
}) {
  if (now.hour < kSharePromptStartHour) return SharePromptVerdict.tooEarly;
  if (recordedMinutesToday < kSharePromptMinMinutes) {
    return SharePromptVerdict.tooLittle;
  }
  if (sharedToday) return SharePromptVerdict.alreadyShared;
  if (closedToday) return SharePromptVerdict.closedToday;
  if (isBelowHalfOfMedian(recordedMinutesToday, previousRecordDayMinutes)) {
    return SharePromptVerdict.belowUsual;
  }
  return SharePromptVerdict.show;
}

/// [today]가 [previous]의 중앙값의 절반 **미만**인가. 꼭 절반이면 미만이 아니다.
/// [previous]가 비어 있으면 false.
///
/// 짝수 개의 중앙값은 가운데 두 값의 평균이다. 그 평균이 .5로 끝날 수 있어서 나누지 않고
/// 양변에 곱해 정수로만 견준다 — 경계에서 반올림이 끼어들지 않게.
bool isBelowHalfOfMedian(int today, List<int> previous) {
  if (previous.isEmpty) return false;
  final sorted = [...previous]..sort();
  final n = sorted.length;
  if (n.isOdd) return today * 2 < sorted[n ~/ 2];
  return today * 4 < sorted[n ~/ 2 - 1] + sorted[n ~/ 2];
}

/// 하루치 시간 기록의 합계(분). **끝난 기록만** 센다.
///
///  - 끝 시각이 없는 기록(돌고 있는 타이머)은 0 — 아직 끝나지 않은 일이다.
///  - 끝이 시작보다 늦지 않은 기록도 0 — 플래너가 그리지 않는 기록이다
///    (planner_screen.dart `if (e > s)`). 카드가 말하는 '한 장'에 없는 것은 세지 않는다.
///    자정을 넘긴 기록은 저장할 때 이미 23:59에서 잘려 있다(todo_screen.dart).
///  - 겹치는 기록은 각자 센다(타이머 둘을 같이 돌린 한 시간은 두 시간).
///  - 'HH:MM'으로 읽히지 않는 값은 건너뛴다.
int recordedMinutesOfDay(Iterable<TimeRecord> records) {
  var total = 0;
  for (final r in records) {
    final s = _minutesOfDay(r.startTime);
    final e = _minutesOfDay(r.endTime);
    if (s == null || e == null || e <= s) continue;
    total += e - s;
  }
  return total;
}

/// 날짜별 시간 기록 → 날짜별 합계(분).
Map<String, int> dailyRecordedMinutes(
        Map<String, List<TimeRecord>> recordsByDay) =>
    {
      for (final e in recordsByDay.entries) e.key: recordedMinutesOfDay(e.value),
    };

/// [beforeDay](오늘) **전의** 기록일 가운데 가장 가까운 [count]개의 기록 합계 — 가까운 날부터.
/// 기록이 0분인 날은 기록일이 아니라서 건너뛴다. [beforeDay]와 그 뒤의 날은 넣지 않는다.
///
/// 날짜 키는 'YYYY-MM-DD'라 글자 순서가 곧 날짜 순서다.
List<int> recentRecordDayMinutes(
  Map<String, int> minutesByDay, {
  required String beforeDay,
  int count = kSharePromptHistoryDays,
}) {
  final days = [
    for (final e in minutesByDay.entries)
      if (e.value > 0 && e.key.compareTo(beforeDay) < 0) e.key,
  ]..sort((a, b) => b.compareTo(a));
  return [for (final d in days.take(count)) minutesByDay[d]!];
}

/// 'YYYY-MM-DD' — 할 일의 `date`와 같은 꼴(todo_screen.dart `_key`).
String dayKeyOf(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

/// 직전 기록일을 찾으려고 읽기 시작하는 날([day]의 [kSharePromptLookbackDays]일 전).
/// 시간을 빼지 않고 날짜를 다시 만든다 — 서머타임이 있는 곳에서 하루가 23 · 25시간인 날에도
/// 날짜가 어긋나지 않는다.
String lookbackStartKey(DateTime day) =>
    dayKeyOf(DateTime(day.year, day.month, day.day - kSharePromptLookbackDays));

int? _minutesOfDay(String? hhmm) {
  if (hhmm == null) return null;
  final parts = hhmm.split(':');
  if (parts.length != 2) return null;
  final h = int.tryParse(parts[0]);
  final m = int.tryParse(parts[1]);
  if (h == null || m == null) return null;
  if (h < 0 || h > 23 || m < 0 || m > 59) return null;
  return h * 60 + m;
}
