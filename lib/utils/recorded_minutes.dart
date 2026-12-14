// 시간 기록 한 건의 길이(분) — `time_recorded` 이벤트의 `minutes` 속성에 쓴다 (#60).
//
// 시간 기록에는 날짜가 없고 'HH:MM'만 있다. 그래서 끝이 시작보다 이르면 "자정을 넘겼다"로
// 읽는다. 앱이 그런 값을 저장하는 경우가 그것뿐이기 때문이다 — 타이머는 묻지 않고 자정에서
// 나누고, 직접 입력은 사용자가 '다음날로 기록'을 고른 뒤에만 저장한다(todo_screen.dart).
//
// 순수 함수로 뺀 이유: TodoScreen은 Supabase 없이는 뜨지 않아서, 화면 안에 두면 테스트할 수 없다.

/// [start]부터 [end]까지의 분. 둘 중 하나라도 'HH:MM'으로 읽히지 않으면 null —
/// 길이를 모를 뿐 기록은 저장된 것이므로, 부르는 쪽은 null이어도 이벤트를 보낸다.
///
/// 하루를 넘는 길이는 알 수 없다(날짜가 없으므로). 24시간 넘게 켜 둔 타이머는 짧게 나온다 —
/// 앱이 저장하는 기록 자체가 그렇다.
int? recordedMinutes(String? start, String? end) {
  final s = _minutesOfDay(start);
  final e = _minutesOfDay(end);
  if (s == null || e == null) return null;
  return e >= s ? e - s : e + 24 * 60 - s;
}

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
