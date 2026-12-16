// 한 줄 입력 파서 (#65) — "8시~7시반 근무, 12~1시 헬스" → 할 일 이름 + 시작·끝 시각.
//
// ⛔ 기기 안에서만 도는 규칙 파서다. 적은 문장을 외부 AI나 서버로 보내지 않는다 —
//    이 파일은 dart:core 말고 아무것도 import하지 않는다(test/one_line_parser_test.dart가
//    그 사실을 검사한다). 문장을 밖으로 보내는 방식으로 바꾸려면 개인정보처리방침이
//    먼저 바뀌어야 하고, 그건 소유자 결재 사항이다.
//
// 이 파서가 지키는 원칙 하나: **오전/오후를 추측하지 않는다.**
// "7~9 독서"는 아침일 수도 저녁일 수도 있다. 그럴 때는 하나를 골라 주지 않고 말이 되는
// 해석을 전부 후보로 돌려준다 — 고르는 건 미리보기 화면에서 사용자가 한다.
// 반대로 "8시~7시반"은 같은 날 안에서 끝이 시작보다 늦은 해석이 08:00~19:30 하나뿐이라
// 추측 없이 확정된다.

/// 하루 안의 한 구간. 분 단위이고 `0 ≤ start < end ≤ 1439`.
///
/// 끝을 24:00이 아니라 23:59(1439)까지만 두는 이유: 앱의 시각 선택기가 0~23시만
/// 받아서 '24:00'으로 저장된 기록은 수정하려 할 때 터진다(todo_screen의 `_kDayEnd`).
class MinuteRange {
  final int start;
  final int end;

  const MinuteRange(this.start, this.end)
      : assert(start >= 0 && start < end && end <= kDayEndMinute);

  int get length => end - start;

  bool overlaps(MinuteRange other) => start < other.end && other.start < end;

  @override
  bool operator ==(Object other) =>
      other is MinuteRange && other.start == start && other.end == end;

  @override
  int get hashCode => Object.hash(start, end);

  @override
  String toString() => '${formatClock(start)}~${formatClock(end)}';
}

/// 하루의 마지막 분 (23:59).
const kDayEndMinute = 23 * 60 + 59;

/// 분 → 'HH:MM'. DB의 `start_time`/`end_time`과 같은 형식이다.
String formatClock(int minutes) =>
    '${(minutes ~/ 60).toString().padLeft(2, '0')}:${(minutes % 60).toString().padLeft(2, '0')}';

/// 구간 하나를 그대로 저장할 수 없는 이유.
enum OneLineRangeIssue {
  /// 문제없음 — 해석이 하나로 정해졌다.
  none,

  /// 오전/오후가 애매하다. 말이 되는 해석이 둘 이상이다.
  ambiguous,

  /// 끝이 시작보다 이르거나 같다(자정을 넘기는 구간 포함). 같은 날 안에서 말이 되는
  /// 해석이 없다.
  backwards,

  /// 시각이 하나뿐이다("17시 퇴근"). 시작인지 끝인지, 나머지 한쪽이 언제인지 알 수 없다.
  incomplete,
}

/// 문장에서 찾은 시각 구간 하나.
class ParsedRange {
  /// 문장에 적혀 있던 그대로. 미리보기에서 "무엇을 이렇게 읽었는지" 보여 주는 데 쓴다.
  final String source;

  /// 같은 날 안에서 끝이 시작보다 늦은 해석들. 1개면 확정, 2개 이상이면 애매한 것.
  /// 같은 오전/오후끼리 묶인 해석이 앞에 온다.
  final List<MinuteRange> candidates;

  /// 시각이 하나뿐일 때 그 시각. 오전/오후가 애매하면 이른 쪽이다 — 선택기를 열 때
  /// 처음 보여 줄 값으로만 쓰고, 이 값으로 저장하지는 않는다.
  final int? loneTime;

  const ParsedRange({
    required this.source,
    required this.candidates,
    this.loneTime,
  });

  /// 해석이 하나로 정해졌으면 그 구간.
  MinuteRange? get resolved =>
      candidates.length == 1 ? candidates.single : null;

  OneLineRangeIssue get issue {
    if (candidates.length == 1) return OneLineRangeIssue.none;
    if (candidates.length > 1) return OneLineRangeIssue.ambiguous;
    return loneTime != null
        ? OneLineRangeIssue.incomplete
        : OneLineRangeIssue.backwards;
  }
}

/// 문장에서 찾은 할 일 하나.
class ParsedItem {
  /// 할 일 이름. 구간만 있고 이름을 못 찾았으면 빈 문자열이다.
  final String name;

  /// 이 이름에 딸린 구간들. 시각 없이 이름만 적었으면 비어 있다.
  final List<ParsedRange> ranges;

  const ParsedItem({required this.name, required this.ranges});
}

/// 한 줄(여러 줄도 된다)을 할 일 목록으로 푼다.
///
/// 읽는 규칙 요약 — 자세한 예는 test/one_line_parser_test.dart.
///  - 항목은 쉼표·줄바꿈·세미콜론으로 나눈다. 쉼표 없이 "8~17 근무 12~13 헬스"처럼
///    이어 적어도 구간마다 항목이 된다.
///  - 구간은 `시각 ~ 시각`. 사이 기호는 `~` `-` `부터`(…`까지`) `에서`.
///  - 시각은 `8시` `7시반` `8시 30분` `8:30` `08:00` `오후 3시` `3pm`. 구간 안에서는
///    `8~17`, `12~1시`, `7반`처럼 숫자만 적어도 된다.
///  - 이름은 구간의 앞이든 뒤든 상관없다("근무 8~17" / "8~17 근무").
///  - 이름 없는 구간은 앞 항목에 붙는다("근무 8~12, 13~19:30").
///  - 같은 이름이 두 번 나오면 한 항목으로 합친다.
List<ParsedItem> parseOneLine(String input) {
  final names = <String>[];
  final rangesOf = <List<ParsedRange>>[];
  // 이름을 아직 못 만난 구간 — "8~12, 13~17 근무"처럼 이름이 뒤에 오는 경우를 위해 들고 있는다.
  final pending = <ParsedRange>[];

  void add(String name, ParsedRange? range) {
    if (name.isEmpty) {
      if (range == null) return;
      if (names.isEmpty) {
        pending.add(range);
      } else {
        rangesOf.last.add(range);
      }
      return;
    }
    var at = names.indexOf(name);
    if (at == -1) {
      names.add(name);
      rangesOf.add([]);
      at = names.length - 1;
      // 앞에서 기다리던 구간은 처음 나온 이름이 가져간다.
      rangesOf[at].addAll(pending);
      pending.clear();
    }
    if (range != null) rangesOf[at].add(range);
  }

  for (final segment in input.split(_separator)) {
    for (final entry in _parseSegment(segment)) {
      add(entry.name, entry.range);
    }
  }
  if (pending.isNotEmpty) {
    names.add('');
    rangesOf.add(List.of(pending));
  }
  return [
    for (int i = 0; i < names.length; i++)
      ParsedItem(name: names[i], ranges: List.unmodifiable(rangesOf[i])),
  ];
}

// ─── 항목 나누기 ─────────────────────────────────────────────────────────────

// 쉼표는 "1,000원"의 자릿수 구분일 때만 빼고 항목을 가른다(숫자 뒤 + 정확히 세 자리 앞).
// '·'는 가르지 않는다 — "공부·촬영·글쓰기"처럼 이름 안에 쓰인다.
final _separator = RegExp(
    r'[\n\r;；、，]+|(?<!\d),|,(?!\d{3}(?!\d))|\s+/\s+|\s+그리고\s+');

typedef _Entry = ({String name, ParsedRange? range});

List<_Entry> _parseSegment(String segment) {
  // 구간과 그 사이 글자를 번갈아 모은다: texts[0] R[0] texts[1] R[1] … texts[n]
  final found = <_Found>[];
  final texts = <String>[];
  var textStart = 0;
  var i = 0;
  while (i < segment.length) {
    final hit = _matchAt(segment, i);
    if (hit == null) {
      i++;
      continue;
    }
    texts.add(segment.substring(textStart, i));
    found.add(hit);
    i = hit.end;
    textStart = i;
  }
  texts.add(segment.substring(textStart));

  if (found.isEmpty) {
    final name = _cleanName(segment);
    return name.isEmpty ? const [] : [(name: name, range: null)];
  }

  String nameFor(int k) {
    final String raw;
    if (found.length == 1) {
      raw = '${texts[0]} ${texts[1]}';
    } else if (_cleanName(texts.last).isNotEmpty) {
      // 구간 뒤에 글자가 남아 있다 → "시각 이름 시각 이름". 맨 앞 글자는 첫 이름에 붙인다.
      raw = k == 0 ? '${texts[0]} ${texts[1]}' : texts[k + 1];
    } else {
      // 구간으로 끝난다 → "이름 시각 이름 시각".
      raw = texts[k];
    }
    final name = _cleanName(raw);
    // "점심 12~1시"처럼 이름이 따로 없으면 끼니를 뜻하는 말이 곧 이름이다.
    if (name.isEmpty && _mealWords.contains(found[k].leadingMarker)) {
      return found[k].leadingMarker!;
    }
    return name;
  }

  return [
    for (int k = 0; k < found.length; k++)
      (name: nameFor(k), range: found[k].range),
  ];
}

const _mealWords = {'아침', '점심', '저녁'};

String _cleanName(String raw) {
  var s = raw.replaceAll(RegExp(r'\(\s*\)|\[\s*\]'), ' ');
  s = s.replaceAll(RegExp(r'\s+'), ' ').trim();
  // 시각을 떼어 낸 자리에 남는 기호("근무: 8~17"의 ':', "8시~"의 '~')를 걷어 낸다.
  s = s.replaceAll(RegExp(r'^[\s:：\-–—~·.]+|[\s:：\-–—~·]+$'), '');
  return s;
}

// ─── 시각 읽기 ───────────────────────────────────────────────────────────────

const _markerWords = '오전|오후|아침|낮|점심|저녁|밤|새벽';

// '반' 뒤에 글자가 이어지면 "7시 반복"처럼 다른 낱말이다. 조사가 붙은 "7시반까지"만 허용한다.
const _afterHalf = r'(?!(?!까지|부터|에|쯤|동안)[가-힣])';

// 시각 하나. 같은 정규식을 시작·끝에 두 번 쓰려고 그룹 이름에 접두사([p])를 붙인다.
String _clockPattern(String p) => '(?:(?<${p}mk>$_markerWords)\\s*)?'
    '(?:'
    '(?<${p}noon>정오)|(?<${p}mid>자정)'
    '|(?<${p}h1>\\d{1,2})\\s*:\\s*(?<${p}m1>\\d{2})(?!\\d)'
    // '시간'은 길이다("2시간 공부") — 시각으로 읽지 않는다.
    '|(?<${p}h2>\\d{1,2})\\s*시(?!간)'
    '(?:\\s*(?<${p}half2>반)$_afterHalf'
    '|\\s*(?<${p}m2>\\d{1,2})\\s*분'
    '|(?<${p}m2b>[0-5]\\d)(?!\\d|\\s*시))?'
    '|(?<${p}h3>\\d{1,2})\\s*반$_afterHalf'
    '|(?<${p}h4>\\d{1,2})(?!\\d)'
    ')'
    '(?:\\s*(?<${p}ap>[aApP]\\.?[mM]\\.?)(?![A-Za-z]))?';

final _rangeRe = RegExp('${_clockPattern('s')}'
    '\\s*(?<sep>부터|에서|~|∼|〜|～|-|–|—|→)\\s*'
    '${_clockPattern('e')}'
    '(?:\\s*까지는?)?(?:\\s*동안)?(?:(?:에는|엔|에)(?=\\s|\$))?');

final _singleRe =
    RegExp('${_clockPattern('s')}(?:(?:부터|에는|엔|에)(?=\\s|\$))?');

// 숫자만 적은 끝 시각 바로 뒤에 이런 말이 붙어 있으면 시각이 아니라 수량이다
// ("수학 1~3단원", "10~20분", "3-4월"). 띄어 쓴 경우("8~17 일")는 해당하지 않는다.
const _unitWords = [
  '시간', '분', '초', '일', '월', '년', '주', '개', '번', '회', '명', '권', '편', '강', //
  '장', '쪽', '페이지', '단원', '과', '화', '차', '층', '호', '세트', '원', '만', '천',
  '세', '살', '키로', '킬로', '인', '팀', '조', '배', '점', '등', '위', '%',
];

class _Clock {
  final int hour;
  final int minute;
  final String? marker; // 오전/오후/… 또는 am/pm (소문자)
  final bool noon;
  final bool midnight;

  /// "08:00"처럼 0을 채워 적었다 — 24시간 표기로 본다.
  final bool zeroPadded;

  /// 숫자만 적었다("8", "7반"). 구간 안에서만 시각으로 읽는다.
  final bool bare;

  const _Clock({
    required this.hour,
    required this.minute,
    this.marker,
    this.noon = false,
    this.midnight = false,
    this.zeroPadded = false,
    this.bare = false,
  });

  bool get hasMarker => marker != null || noon || midnight;
}

_Clock? _readClock(RegExpMatch m, String p) {
  final marker = m.namedGroup('${p}mk');
  if (m.namedGroup('${p}noon') != null) {
    return const _Clock(hour: 12, minute: 0, noon: true);
  }
  if (m.namedGroup('${p}mid') != null) {
    return const _Clock(hour: 0, minute: 0, midnight: true);
  }
  String? hourText;
  var minute = 0;
  var bare = false;
  if ((hourText = m.namedGroup('${p}h1')) != null) {
    minute = int.parse(m.namedGroup('${p}m1')!);
  } else if ((hourText = m.namedGroup('${p}h2')) != null) {
    if (m.namedGroup('${p}half2') != null) {
      minute = 30;
    } else {
      final mm = m.namedGroup('${p}m2') ?? m.namedGroup('${p}m2b');
      if (mm != null) minute = int.parse(mm);
    }
  } else if ((hourText = m.namedGroup('${p}h3')) != null) {
    minute = 30;
    bare = true;
  } else {
    hourText = m.namedGroup('${p}h4');
    bare = true;
  }
  if (hourText == null) return null;
  final hour = int.parse(hourText);
  if (hour > 24 || minute > 59 || (hour == 24 && minute != 0)) return null;

  final ap = m.namedGroup('${p}ap')?.toLowerCase().replaceAll('.', '');
  return _Clock(
    hour: hour,
    minute: minute,
    marker: ap ?? marker,
    zeroPadded: hourText.length == 2 && hourText.startsWith('0'),
    bare: bare && ap == null && marker == null,
  );
}

/// 표시어가 붙은 시각을 분으로. [isEnd]는 "밤 12시"처럼 자정이 구간의 끝일 때
/// 하루의 마지막 분으로 읽으려고 받는다.
int _withMarker(String marker, int hour, int minute, {required bool isEnd}) {
  int at(int h) => h * 60 + minute;
  final dayEnd = isEnd ? kDayEndMinute : 0;
  switch (marker) {
    case '오전' || 'am' || '새벽':
      return hour == 12 ? at(0) : at(hour);
    case '오후' || 'pm':
      return hour < 12 ? at(hour + 12) : at(hour);
    case '낮' || '점심':
      return hour >= 1 && hour <= 6 ? at(hour + 12) : at(hour);
    case '저녁':
      if (hour == 12) return dayEnd;
      return hour < 12 ? at(hour + 12) : at(hour);
    case '밤':
      if (hour == 12) return dayEnd;
      return hour >= 6 && hour <= 11 ? at(hour + 12) : at(hour);
    default: // 아침
      return at(hour);
  }
}

/// 이 시각이 뜻할 수 있는 분(分)들. 하나면 확실한 것, 둘이면 오전/오후가 애매한 것.
List<int> _minuteCandidates(_Clock c, {required bool isEnd, String? inherit}) {
  if (c.noon) return const [12 * 60];
  if (c.midnight || c.hour == 24) return [isEnd ? kDayEndMinute : 0];
  final marker = c.marker ?? inherit;
  if (marker != null) {
    return [_withMarker(marker, c.hour, c.minute, isEnd: isEnd)];
  }
  final at = c.hour * 60 + c.minute;
  // 0시·13시 이후는 24시간 표기다. 12시는 표시어 없이 적으면 낮 12시로 읽는다
  // (자정은 "0시"·"24시"·"자정"·"밤 12시"로 적는다).
  if (c.hour == 0 || c.hour >= 12 || c.zeroPadded) return [at];
  return [at, at + 12 * 60];
}

class _Found {
  final int end; // 문장에서 이 구간이 끝나는 자리
  final ParsedRange range;

  /// 구간 맨 앞에 붙어 있던 표시어. "점심 12~1시"에서 이름으로 돌려쓸 때 본다.
  final String? leadingMarker;

  const _Found(this.end, this.range, this.leadingMarker);
}

// 바로 앞이 숫자·영문·소수점이면 더 큰 낱말의 일부다("PR12~14", "v1.2~1.3").
final _joinsPrevious = RegExp(r'[0-9A-Za-z.:/#]');

_Found? _matchAt(String s, int i) {
  if (i > 0 && _joinsPrevious.hasMatch(s[i - 1])) return null;

  final range = _rangeRe.matchAsPrefix(s, i) as RegExpMatch?;
  if (range != null) {
    final start = _readClock(range, 's');
    final end = _readClock(range, 'e');
    if (start != null &&
        end != null &&
        !_looksLikeDate(range, start, end) &&
        !_looksLikeQuantity(s, range, end)) {
      final source = s.substring(i, range.end).trim();
      return _Found(
        range.end,
        ParsedRange(source: source, candidates: _resolve(start, end)),
        range.namedGroup('smk'),
      );
    }
  }

  final single = _singleRe.matchAsPrefix(s, i) as RegExpMatch?;
  if (single != null) {
    final clock = _readClock(single, 's');
    // 숫자만 덩그러니 있는 건 시각으로 보지 않는다 — "3 세트", "2 번"이 전부 시각이 된다.
    if (clock != null && !clock.bare) {
      final at = _minuteCandidates(clock, isEnd: false);
      return _Found(
        single.end,
        ParsedRange(
          source: s.substring(i, single.end).trim(),
          candidates: const [],
          loneTime: at.first,
        ),
        single.namedGroup('smk'),
      );
    }
  }
  return null;
}

/// 숫자만 붙임표로 이은 "12-16"은 날짜(12월 16일)나 번호일 수 있다. 시각이라고 추측하지
/// 않는다 — 붙임표는 "12:15-17:00", "8시-5시"처럼 한쪽이라도 시각 모양일 때만 받는다.
/// 숫자만 적을 때는 물결표를 쓴다("8~17").
bool _looksLikeDate(RegExpMatch m, _Clock start, _Clock end) =>
    start.bare && end.bare && const {'-', '–', '—'}.contains(m.namedGroup('sep'));

bool _looksLikeQuantity(String s, RegExpMatch m, _Clock end) {
  if (!end.bare) return false;
  final rest = s.substring(m.end);
  if (rest.isEmpty) return false;
  if (RegExp(r'^[A-Za-z.:/]').hasMatch(rest)) return true;
  return _unitWords.any(rest.startsWith);
}

/// 시작·끝 시각의 해석을 짝지어, 같은 날 안에서 끝이 시작보다 늦은 것만 남긴다.
List<MinuteRange> _resolve(_Clock start, _Clock end) {
  final starts = _minuteCandidates(start, isEnd: false);

  // "오후 1~3시", "밤 10~12시" — 앞에만 붙은 표시어는 끝 시각에도 걸린다.
  // 다만 그렇게 읽어 끝이 시작보다 이르면("오전 9~1시") 물려받지 않는다.
  if (start.marker != null && !end.hasMarker && starts.length == 1) {
    final inherited =
        _minuteCandidates(end, isEnd: true, inherit: start.marker).single;
    if (inherited > starts.single) {
      return [MinuteRange(starts.single, inherited)];
    }
  }

  final ends = _minuteCandidates(end, isEnd: true);
  final out = <MinuteRange>[
    for (final s in starts)
      for (final e in ends)
        if (e > s) MinuteRange(s, e),
  ];
  // "오후 11~12시", "22~12시" — 낮 12시로는 말이 안 되고, 같은 날 안에서 남는 해석은
  // 자정까지뿐이다.
  if (out.isEmpty &&
      starts.length == 1 &&
      !end.hasMarker &&
      end.hour == 12 &&
      end.minute == 0 &&
      starts.single >= 12 * 60 &&
      starts.single < kDayEndMinute) {
    return [MinuteRange(starts.single, kDayEndMinute)];
  }
  // 같은 오전/오후끼리인 해석을 앞에("7~9" → 07~09, 19~21, 그다음 07~21).
  int crossesNoon(MinuteRange r) => (r.start < 720) == (r.end <= 720) ? 0 : 1;
  out.sort((a, b) {
    final byHalf = crossesNoon(a).compareTo(crossesNoon(b));
    return byHalf != 0 ? byHalf : a.start.compareTo(b.start);
  });
  return out;
}
