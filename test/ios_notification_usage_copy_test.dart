// iOS 알림 용도 문구(ios/Runner/Info.plist)가 실제로 보내는 알림과 같은지 (#111).
// Android 쪽 test/notification_permission_copy_test.dart(#74 · #107)의 iOS 짝이다.
//
// 이 문구는 2026-05-21부터 "예전에 쓴 메모를 매일 한 번 다시 보내드려요."였는데, 메모는
// 2026-11-01부터 꺼져 있었다. Android 안내 창은 #75에서 고쳤고 iOS의 이 한 줄만 남아 있었다.
// 같은 일이 다시 생기지 않게 두 겹으로 묶는다.
//
//  1. **Android 안내 창과 같은 말이다** — iOS 문구는 `kNotificationPermissionBody`에서 말투만
//     바꾼 것과 글자까지 같아야 한다(아래 `_tone`). 한쪽에만 알림을 더하거나 조건을 바꾸면 깨진다.
//  2. **코드와 맞다** — 문장 수 = 실제로 내보내는 알림의 수, 메모는 `kMemoEnabled`일 때만,
//     "설정에서 켜면"은 nudge가 기본 꺼짐이라서, 숫자(90분 · 9시~22시)는 소스에서 읽은 값.
//     1번이 기대는 Android 쪽 테스트가 약해져도 이 파일만으로 걸리게 따로 본다.
//
// 여기가 깨지면 Info.plist의 문구 · Android 문구(lib/main.dart) · 코드 가운데 하나만 바뀐 것이다 —
// 같이 맞춘다.
//
// 왜 소스를 읽나: Info.plist는 앱 코드가 읽지 않는 파일이라 상수로 꺼낼 길이 없고, 알림을 부르는
// 곳(`main()`, 투두 화면)은 Supabase 없이는 못 돌린다 — Android 쪽과 같은 이유다.
//
// 왜 변형이 이 파일 안에 있나('일부러 틀리게 바꾸면 걸린다' 묶음): 규칙이 정말 무는지는 틀린 재료를
// 넣어 봐야 안다. 규칙을 재료([_Facts])를 받는 함수로 두고, 진짜 파일에서 읽은 재료와 한 군데씩
// 틀리게 바꾼 재료에 **같은 함수**를 돌린다. 손으로 한 번 돌려 보고 마는 대신 CI가 매번 돌린다.
// 문구나 코드를 바꿔서 변형의 '바꿀 자리'가 사라지면 그 변형이 깨진다 — 자리를 새 글자로 고친다.
//
// 이 파일이 안 보는 것: 메모 회상 예약을 부르는 두 곳이 정말 `kMemoEnabled` 뒤인지는 Android 쪽
// 테스트가, 꺼져 있으면 예약이 0건이고 켜면 걸리는지는 test/nudge_setting_test.dart가 본다.
//
// ⚠️ 여기서 보는 것은 **파일의 글자**다. iOS는 한 번도 빌드한 적이 없어서, 이 문구가 기기의 어느
// 화면에 보이는지 · 알림 셋이 iOS에서 문구대로 나가는지는 이 테스트가 말해 주지 않는다.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:noting/feature_flags.dart';
import 'package:noting/main.dart' show kNotificationPermissionBody;

// ─── 파일 읽기 ──────────────────────────────────────────────────────────────

/// [from]에서 위로 올라가며 이 앱의 레포 루트(pubspec.yaml의 `name: noting`)를 찾는다.
///
/// `flutter test`는 보통 루트에서 돌지만 실행 위치에 기대지 않으려고 이렇게 찾는다. 이름까지 보는
/// 것은 다른 패키지의 pubspec에서 멈추지 않으려고다. 못 찾으면 던진다 — 엉뚱한 파일을 조용히
/// 읽는 것보다 낫다.
Directory _findRoot(Directory from) {
  var dir = from.absolute;
  while (true) {
    final pubspec = File('${dir.path}/pubspec.yaml');
    if (pubspec.existsSync() &&
        RegExp(r'^name:\s*noting\s*$', multiLine: true)
            .hasMatch(pubspec.readAsStringSync())) {
      return dir;
    }
    if (dir.parent.path == dir.path) {
      throw StateError('${from.path}에서 위로 올라가며 찾았지만 noting의 pubspec.yaml이 없다 — '
          '레포 안에서 돌린다');
    }
    dir = dir.parent;
  }
}

final Directory _root = _findRoot(Directory.current);

/// 루트 기준 경로의 파일을 있는 그대로.
String _raw(String path) => File('${_root.path}/$path').readAsStringSync();

/// Dart 소스용 — 줄바꿈 · 들여쓰기가 달라져도 깨지지 않게 공백을 한 칸으로 줄여 읽는다.
String _src(String path) => _raw(path).replaceAll(RegExp(r'\s+'), ' ');

/// [source]에서 [from]부터 그 뒤 첫 [to] 앞까지 — 함수 하나만 떼어 볼 때 쓴다.
String _between(String source, String from, String to) {
  final start = source.indexOf(from);
  expect(start, isNot(-1), reason: '"$from"을 못 찾았다');
  final end = source.indexOf(to, start + from.length);
  expect(end, isNot(-1), reason: '"$from" 뒤에서 "$to"를 못 찾았다');
  return source.substring(start, end);
}

/// Info.plist의 알림 용도 문구들.
///
/// 지금 키는 `NSUserNotificationUsageDescription` 하나다. 이름을 느슨하게 잡는 것은 키 이름을
/// 고치거나(복수형 `…Notifications…`) 비슷한 키를 하나 더 넣어도 그 값이 같은 검사를 받게 하려고다.
List<String> _usageCopies(String plist) => [
      for (final m in RegExp(
              r'<key>NS\w*Notifications?UsageDescription</key>\s*<string>([^<]*)</string>')
          .allMatches(plist))
        m
            .group(1)!
            .replaceAll('&lt;', '<')
            .replaceAll('&gt;', '>')
            .replaceAll('&quot;', '"')
            .replaceAll('&apos;', "'")
            .replaceAll('&amp;', '&'),
    ];

// ─── 재료 ──────────────────────────────────────────────────────────────────

/// 규칙이 보는 재료 전부. 진짜 파일에서 읽은 것으로도, 일부러 틀리게 바꾼 것으로도 **같은 규칙**을
/// 돌리려고 묶는다.
class _Facts {
  const _Facts({
    required this.plist,
    required this.androidCopy,
    required this.memoEnabled,
    required this.mainDart,
    required this.service,
    required this.todoScreen,
    required this.settings,
  });

  /// 진짜 값 — 파일은 레포 루트에서 읽고, 상수는 앱의 것을 그대로 쓴다.
  factory _Facts.real() => _Facts(
        plist: _raw('ios/Runner/Info.plist'),
        androidCopy: kNotificationPermissionBody,
        memoEnabled: kMemoEnabled,
        mainDart: _src('lib/main.dart'),
        service: _src('lib/services/notification_service.dart'),
        todoScreen: _src('lib/screens/todo_screen.dart'),
        settings: _src('lib/screens/settings_screen.dart'),
      );

  final String plist; // Info.plist 원문
  final String androidCopy; // Android 안내 창 본문
  final bool memoEnabled;
  final String mainDart; // 아래 넷은 공백을 줄인 소스
  final String service;
  final String todoScreen;
  final String settings;

  _Facts copyWith({
    String? plist,
    String? androidCopy,
    bool? memoEnabled,
    String? mainDart,
    String? service,
    String? todoScreen,
    String? settings,
  }) =>
      _Facts(
        plist: plist ?? this.plist,
        androidCopy: androidCopy ?? this.androidCopy,
        memoEnabled: memoEnabled ?? this.memoEnabled,
        mainDart: mainDart ?? this.mainDart,
        service: service ?? this.service,
        todoScreen: todoScreen ?? this.todoScreen,
        settings: settings ?? this.settings,
      );

  bool sameAs(_Facts other) =>
      plist == other.plist &&
      androidCopy == other.androidCopy &&
      memoEnabled == other.memoEnabled &&
      mainDart == other.mainDart &&
      service == other.service &&
      todoScreen == other.todoScreen &&
      settings == other.settings;

  /// iOS 알림 용도 문구. 한 군데가 아니면 여기서 깨진다 — 문구를 보는 규칙이 전부 깨진다.
  String get copy {
    final copies = _usageCopies(plist);
    expect(copies, hasLength(1),
        reason: 'Info.plist의 알림 용도 문구는 한 군데여야 한다 — 찾은 것: $copies');
    return copies.single;
  }

  /// 문구의 문장들. 문장은 마침표 + 빈칸으로 나뉜다 — "(9시~22시)."처럼 괄호 뒤의 마침표도 문장 끝이다.
  List<String> get sentences => copy.split(RegExp(r'(?<=\.) '));

  /// [index]번째 문장(0부터). 없으면 깨진다.
  String sentence(int index) {
    final all = sentences;
    expect(all.length, greaterThan(index),
        reason: '문장이 ${index + 1}개가 안 된다: $all');
    return all[index];
  }

  // 알림을 내보내는 함수 넷 — 앞의 셋이 문장 순서대로, 마지막이 메모 회상.
  String get bannerFn => _between(service, 'Future<void> showActiveTimers(',
      'Future<void> cancelActiveTimers()');
  String get midnightFn => _between(
      service,
      'Future<void> scheduleMidnightPlannerReminder()',
      'Future<void> cancelMidnightPlannerReminder()');
  String get nudgeFn => _between(
      service, 'Future<void> scheduleNudge()', 'Future<void> cancelNudge()');
  String get memoFn => _between(service, 'Future<void> scheduleReminders()',
      'Future<void> cancelAll()');
}

final _Facts _real = _Facts.real();

// ─── 규칙 ──────────────────────────────────────────────────────────────────

/// Android 안내 창(반말) → iOS 문구(해요체 — Info.plist의 다른 문구 "…저장해요."와 같은 말투).
///
/// **바뀌는 것은 말끝과 '알림창'(안드로이드의 말)뿐이다.** 알림의 종류 · 순서 · 조건 · 숫자는
/// 한 글자도 안 바뀐다 — 그래서 두 문구가 말하는 알림이 같다. iOS 문구의 낱말을 다듬으려면
/// 여기에 그 낱말을 적는다(알림을 더하거나 빼는 것은 이 표로는 못 한다).
const _tone = <String, String>{
  '알림창에 띄워둘게.': '알림으로 띄워둬요.',
  '알려줄게.': '알려드려요.',
  '물어볼게 (': '물어봐요 (',
};

/// Android 문구 한 줄을 iOS의 말투로.
String _toIosTone(String androidLine) => _tone.entries
    .fold(androidLine, (line, e) => line.replaceAll(e.key, e.value));

/// 내보내지 않는 호출(준비 · 취소 · 조회) — Android 쪽 테스트와 같은 목록이다. 여기에 없는 이름은
/// 내보내는 것으로 센다. 새 이름이 생기면(되풀이 알림 등) 수가 안 맞아 깨진다.
const _notSending = {
  'initialize',
  'resolvePlatformSpecificImplementation',
  'getNotificationAppLaunchDetails',
  'pendingNotificationRequests',
  'cancel',
  'cancelAll',
};

/// [source] 안에서 알림을 내보내는 호출의 수.
int _sendingCalls(String source) => RegExp(r'\b_plugin\s*\.\s*(\w+)')
    .allMatches(source)
    .where((m) => !_notSending.contains(m.group(1)))
    .length;

void _checkExists(_Facts f) {
  final copy = f.copy;
  expect(copy.trim(), isNotEmpty);
  expect(copy, copy.trim(), reason: '앞뒤에 빈칸 · 줄바꿈이 붙었다');
  expect(copy, isNot(contains('\n')), reason: '한 줄이어야 한다');
  expect(f.plist, isNot(contains('예전에 쓴 메모')));
}

void _checkMemo(_Facts f) {
  expect(f.copy.contains('메모'), f.memoEnabled,
      reason: 'kMemoEnabled를 바꾸면 메모 회상 알림이 살거나 죽는다 — '
          'Info.plist의 알림 용도 문구도 같이 바꾼다');
}

void _checkSameAsAndroid(_Facts f) {
  // 말투 표의 왼쪽은 Android 문구에 꼭 한 번씩 있다 — 아니면 표가 헛돌아, 아래 비교가 말투를
  // 안 바꾼 문구를 기대하게 된다.
  for (final from in _tone.keys) {
    expect(from.allMatches(f.androidCopy), hasLength(1),
        reason: 'Android 문구의 "$from"이 바뀌었다 — 말투 표(_tone)와 Info.plist를 같이 고친다');
  }

  // Android는 줄바꿈으로 나눈 줄들, iOS는 빈칸으로 이은 한 줄.
  final expected = f.androidCopy.split('\n').map(_toIosTone).join(' ');
  expect(f.copy, expected,
      reason: 'iOS 문구와 Android 안내 창(kNotificationPermissionBody)이 서로 다른 알림을 말한다 — '
          '한쪽만 고쳤다면 다른 쪽도 고친다');
}

void _checkCount(_Facts f) {
  // 함수 하나가 알림 하나를 내보낸다. 메모 회상은 kMemoEnabled가 꺼져 있으면 부르는 곳이 없다
  // (Android 쪽 테스트가 본다).
  expect(_sendingCalls(f.bannerFn), 1);
  expect(_sendingCalls(f.midnightFn), 1);
  expect(_sendingCalls(f.nudgeFn), 1);
  expect(_sendingCalls(f.memoFn), 1);

  // 그 넷 밖에는 내보내는 호출이 없다.
  final all = _sendingCalls(f.service);
  expect(all, 4, reason: '알림 종류를 더하거나 빼면 Info.plist의 알림 용도 문구도 같이 고친다');

  expect(f.sentences, hasLength(all - (f.memoEnabled ? 0 : 1)),
      reason: '문장 수와 실제로 내보내는 알림의 수가 다르다');
  // Android 안내 창도 같은 수다.
  expect(f.sentences, hasLength(f.androidCopy.split('\n').length),
      reason: 'Android 안내 창과 문장 수가 다르다');
}

void _checkBanner(_Facts f) {
  final sentence = f.sentence(0);
  expect(sentence, contains('시간을 재는 동안'));
  expect(sentence, contains('진행 중인 할 일'));

  // 투두 화면이 돌고 있는 타이머를 모아 넘긴다.
  expect(f.todoScreen,
      contains('NotificationService.instance.showActiveTimers(active);'));
  // 도는 타이머가 없으면 지운다 — "재는 동안"만이다.
  expect(
      f.bannerFn,
      contains('if (active.isEmpty) { '
          'await _plugin.cancel(_timerNotifId); return; }'));
  // iOS에 넘기는 알림 설정이 있다 — Android에만 보내는 코드가 아니다.
  expect(f.bannerFn, contains('iOS: const DarwinNotificationDetails('));
}

void _checkMidnight(_Facts f) {
  final sentence = f.sentence(1);
  expect(sentence, contains('매일 자정 무렵'));
  expect(sentence, contains('오늘의 플래너'));

  // 앱을 켤 때마다 예약한다.
  expect(
      f.mainDart,
      contains('await NotificationService.instance'
          '.scheduleMidnightPlannerReminder();'));
  // "자정": 0시 0분.
  expect(
      f.midnightFn,
      contains(
          'tz.TZDateTime(tz.local, now.year, now.month, now.day, 0, 0)'));
  // "매일": 같은 시각에 되풀이.
  expect(f.midnightFn,
      contains('matchDateTimeComponents: DateTimeComponents.time'));
  expect(f.midnightFn, contains("'오늘의 플래너 ✨'"));
  expect(f.midnightFn, contains('iOS: DarwinNotificationDetails('));
}

void _checkNudge(_Facts f) {
  final sentence = f.sentence(2);
  expect(sentence, contains('오늘 할 일이 남았는데 재고 있지 않을 때'));

  // 숫자는 소스에서 읽는다 — 코드의 값이 바뀌면 문구가 틀린 것이 된다.
  final minutes = RegExp(r'static const _nudgeMinutes = (\d+);')
      .firstMatch(f.service)
      ?.group(1);
  expect(minutes, isNotNull, reason: '_nudgeMinutes를 못 찾았다');
  expect(sentence, contains('$minutes분쯤 뒤에 한 번'));

  final hours = RegExp(
          r'if \(nudgeAt\.hour < (\d+) \|\| nudgeAt\.hour >= (\d+)\) return;')
      .firstMatch(f.service);
  expect(hours, isNotNull, reason: 'nudge를 보내는 시간대를 못 찾았다');
  expect(sentence, contains('(${hours!.group(1)}시~${hours.group(2)}시)'));

  // 부르는 조건: 오늘 목록일 때만. 미완료가 있고 도는 타이머가 없으면 예약, 아니면 취소.
  expect(f.todoScreen,
      contains('if ((dateKey ?? _selKey) != todayKey) return;'));
  expect(
      f.todoScreen,
      contains('if (!hasIncomplete || timerRunning) { '
          'NotificationService.instance.cancelNudge(); '
          '} else if (completedNow || hasIncomplete) { '
          'NotificationService.instance.scheduleNudge(); }'));

  expect(f.nudgeFn,
      contains('now.add(const Duration(minutes: _nudgeMinutes))'));
  // "한 번": 반복 지정이 없다.
  expect(f.nudgeFn, isNot(contains('matchDateTimeComponents')));
  expect(f.nudgeFn, contains('iOS: DarwinNotificationDetails('));
}

void _checkOptIn(_Facts f) {
  expect(f.sentence(2), startsWith('설정에서 켜면, '));
  // 앞의 둘은 허용하면 조건 없이 나간다.
  expect(f.sentence(0), isNot(contains('설정')));
  expect(f.sentence(1), isNot(contains('설정')));

  // 기본 꺼짐 — 설정을 읽기 전에도, 저장된 값이 없을 때도.
  expect(f.service, contains('bool _nudgeEnabled = false;'));
  expect(f.service,
      contains('_nudgeEnabled = prefs.getBool(_kNudgeEnabledKey) ?? false;'));

  // 꺼져 있으면 예약하지 않는다 — 플러그인을 부르기 전에 돌아간다.
  const gate = 'if (!_nudgeEnabled) return;';
  final nudgeFn = f.nudgeFn;
  expect(nudgeFn, contains(gate));
  expect(nudgeFn.indexOf(gate), lessThan(nudgeFn.indexOf('_plugin.')),
      reason: '문보다 앞에서 플러그인을 부른다');

  // 켜는 곳 — 설정 화면의 스위치.
  expect(f.settings, contains("title: '할 일 완료 90분 뒤 알림',"));
  expect(f.settings, contains('value: _nudge, onChanged: _setNudge,'));
}

/// 규칙들. 이름이 테스트 이름이고, 변형 표의 '어느 규칙이 잡는가'가 이 값들을 가리킨다.
enum _Rule {
  exists('문구가 한 군데 있고, 예전 문구는 남아 있지 않다', _checkExists),
  memo('꺼진 기능을 말하지 않는다 — 메모는 메모가 켜져 있을 때만 말한다', _checkMemo),
  sameAsAndroid('Android 안내 창과 같은 알림을 같은 순서 · 같은 조건으로 말한다 — 다른 것은 말투뿐이다',
      _checkSameAsAndroid),
  count('문장 하나가 실제로 내보내는 알림 하나다 — 문장 수 = 내보내는 호출 수(메모 회상은 켜져 있을 때만 센다)',
      _checkCount),
  banner('첫 문장 — 시간을 재는 동안 진행 중인 할 일을 띄워 둔다 (진행 중 배너)', _checkBanner),
  midnight('둘째 문장 — 매일 자정 무렵 오늘의 플래너 (자정 플래너 알림)', _checkMidnight),
  nudge('셋째 문장 — 오늘 할 일이 남았는데 재고 있지 않을 때, 코드의 숫자대로 한 번 (할 일 nudge)',
      _checkNudge),
  optIn("'설정에서 켜면'은 nudge 문장에만 붙고, 참이다 — 기본은 꺼짐이고 꺼져 있으면 예약하지 않는다",
      _checkOptIn);

  const _Rule(this.title, this.check);

  final String title;
  final void Function(_Facts) check;
}

final Set<_Rule> _allRules = _Rule.values.toSet();

/// [f]를 넣었을 때 깨지는 규칙들.
Set<_Rule> _brokenRules(_Facts f) => {
      for (final rule in _Rule.values)
        if (_breaks(rule, f)) rule,
    };

bool _breaks(_Rule rule, _Facts f) {
  try {
    rule.check(f);
    return false;
  } on TestFailure {
    return true;
  }
}

// ─── 변형 ──────────────────────────────────────────────────────────────────

/// 한 군데를 일부러 틀리게 바꾼 재료와, 그것을 잡아야 하는 규칙들(더도 덜도 아닌 꼭 이 규칙들).
class _Mutant {
  const _Mutant(this.name, this.apply, this.caughtBy);

  final String name;
  final _Facts Function(_Facts) apply;
  final Set<_Rule> caughtBy;
}

/// [source]에 꼭 한 번 있는 [from]을 [to]로. 자리가 없거나 여럿이면 깨진다 — 헛도는 변형을 막는다.
String _swap(String source, String from, String to) {
  expect(from.allMatches(source), hasLength(1),
      reason: '바꿀 자리 "$from"이 꼭 한 번 있어야 한다 — 문구나 코드가 바뀌었으면 이 변형의 자리를 고친다');
  return source.replaceFirst(from, to);
}

/// Info.plist에서 알림 용도 문구만 바꾼다. [rewrite]는 지금 문장들을 받아 새 문구를 돌려준다.
_Facts _withCopy(_Facts f, String Function(List<String> s) rewrite) =>
    f.copyWith(
      plist: _swap(f.plist, '<string>${f.copy}</string>',
          '<string>${rewrite(f.sentences)}</string>'),
    );

final List<_Mutant> _mutants = [
  // ── Info.plist의 문구를 틀리게 ──
  _Mutant(
    '문구를 예전 것으로 되돌린다',
    (f) => _withCopy(f, (s) => '예전에 쓴 메모를 매일 한 번 다시 보내드려요.'),
    _allRules,
  ),
  _Mutant(
    '메모 회상 문장을 덧붙인다',
    (f) => _withCopy(f, (s) => [...s, '적어 둔 메모도 가끔 다시 보여드려요.'].join(' ')),
    {_Rule.memo, _Rule.sameAsAndroid, _Rule.count},
  ),
  _Mutant(
    '보내지 않는 알림을 하나 덧붙인다',
    (f) => _withCopy(
        f, (s) => [...s, '일요일 저녁엔 한 주를 돌아보자고 알려드려요.'].join(' ')),
    {_Rule.sameAsAndroid, _Rule.count},
  ),
  _Mutant(
    'nudge 문장을 뺀다',
    (f) => _withCopy(f, (s) => [s[0], s[1]].join(' ')),
    {_Rule.sameAsAndroid, _Rule.count, _Rule.nudge, _Rule.optIn},
  ),
  _Mutant(
    "'설정에서 켜면'을 뺀다 — 기본으로 나가는 알림처럼 말한다",
    (f) => _withCopy(
        f, (s) => [s[0], s[1], _swap(s[2], '설정에서 켜면, ', '')].join(' ')),
    {_Rule.sameAsAndroid, _Rule.optIn},
  ),
  _Mutant(
    'nudge 문장을 맨 앞으로 옮긴다',
    (f) => _withCopy(f, (s) => [s[2], s[0], s[1]].join(' ')),
    {
      _Rule.sameAsAndroid,
      _Rule.banner,
      _Rule.midnight,
      _Rule.nudge,
      _Rule.optIn,
    },
  ),
  _Mutant(
    '90분을 60분으로 적는다',
    (f) => _withCopy(f, (s) => _swap(s.join(' '), '90분쯤', '60분쯤')),
    {_Rule.sameAsAndroid, _Rule.nudge},
  ),
  _Mutant(
    '시간대를 8시~23시로 적는다',
    (f) => _withCopy(f, (s) => _swap(s.join(' '), '(9시~22시)', '(8시~23시)')),
    {_Rule.sameAsAndroid, _Rule.nudge},
  ),
  _Mutant(
    "'매일 자정 무렵'을 '매일 아침'으로 적는다",
    (f) => _withCopy(f, (s) => _swap(s.join(' '), '매일 자정 무렵엔', '매일 아침엔')),
    {_Rule.sameAsAndroid, _Rule.midnight},
  ),
  _Mutant(
    '배너 문장을 다른 알림으로 바꾼다',
    (f) => _withCopy(f, (s) => ['할 일을 끝내면 알려드려요.', s[1], s[2]].join(' ')),
    {_Rule.sameAsAndroid, _Rule.banner},
  ),
  _Mutant(
    '문구 끝에 빈칸을 붙인다',
    (f) => _withCopy(f, (s) => '${s.join(' ')} '),
    {_Rule.exists, _Rule.sameAsAndroid, _Rule.count},
  ),
  _Mutant(
    '예전 문구를 주석으로 남긴다',
    (f) => f.copyWith(
      plist: _swap(f.plist, '<string>${f.copy}</string>',
          '<string>${f.copy}</string><!-- 예전에 쓴 메모를 매일 한 번 다시 보내드려요. -->'),
    ),
    {_Rule.exists},
  ),
  _Mutant(
    '알림 용도 키의 이름을 엉뚱하게 바꾼다 (문구가 없는 것이 된다)',
    (f) => f.copyWith(
      plist: _swap(f.plist, '<key>NSUserNotificationUsageDescription</key>',
          '<key>NSSomethingElse</key>'),
    ),
    _allRules,
  ),
  _Mutant(
    '비슷한 키에 다른 문구를 하나 더 둔다',
    (f) => f.copyWith(
      plist: _swap(
          f.plist,
          '<string>${f.copy}</string>',
          '<string>${f.copy}</string>'
              '<key>NSUserNotificationsUsageDescription</key>'
              '<string>알림을 보내드려요.</string>'),
    ),
    _allRules,
  ),

  // ── 코드를 틀리게 (문구는 그대로) ──
  _Mutant(
    '메모를 켠다 (kMemoEnabled = true)',
    (f) => f.copyWith(memoEnabled: true),
    {_Rule.memo, _Rule.count},
  ),
  _Mutant(
    'nudge의 기본값을 켜짐으로 바꾼다',
    (f) => f.copyWith(
      service: _swap(f.service, 'bool _nudgeEnabled = false;',
          'bool _nudgeEnabled = true;'),
    ),
    {_Rule.optIn},
  ),
  _Mutant(
    '저장된 값이 없으면 nudge가 켜지게 바꾼다',
    (f) => f.copyWith(
      service: _swap(
          f.service,
          '_nudgeEnabled = prefs.getBool(_kNudgeEnabledKey) ?? false;',
          '_nudgeEnabled = prefs.getBool(_kNudgeEnabledKey) ?? true;'),
    ),
    {_Rule.optIn},
  ),
  _Mutant(
    'nudge의 문을 뺀다 — 꺼져 있어도 예약한다',
    (f) => f.copyWith(
      service: _swap(f.service, 'if (!_nudgeEnabled) return; ', ''),
    ),
    {_Rule.optIn},
  ),
  _Mutant(
    '설정 화면에서 nudge 스위치를 뺀다',
    (f) => f.copyWith(
      settings:
          _swap(f.settings, "title: '할 일 완료 90분 뒤 알림',", "title: '다른 알림',"),
    ),
    {_Rule.optIn},
  ),
  _Mutant(
    'nudge를 60분 뒤로 바꾼다 (_nudgeMinutes = 60)',
    (f) => f.copyWith(
      service: _swap(f.service, 'static const _nudgeMinutes = 90;',
          'static const _nudgeMinutes = 60;'),
    ),
    {_Rule.nudge},
  ),
  _Mutant(
    'nudge를 보내는 시간대를 8시~23시로 바꾼다',
    (f) => f.copyWith(
      service: _swap(
          f.service,
          'if (nudgeAt.hour < 9 || nudgeAt.hour >= 22) return;',
          'if (nudgeAt.hour < 8 || nudgeAt.hour >= 23) return;'),
    ),
    {_Rule.nudge},
  ),
  _Mutant(
    'nudge를 날마다 되풀이하게 바꾼다',
    (f) => f.copyWith(
      service: _swap(
          f.service,
          'payload: _nudgePayload,',
          'matchDateTimeComponents: DateTimeComponents.time, '
              'payload: _nudgePayload,'),
    ),
    {_Rule.nudge},
  ),
  _Mutant(
    '타이머가 돌고 있어도 nudge를 예약하게 바꾼다',
    (f) => f.copyWith(
      todoScreen: _swap(f.todoScreen, 'if (!hasIncomplete || timerRunning) {',
          'if (!hasIncomplete) {'),
    ),
    {_Rule.nudge},
  ),
  _Mutant(
    '자정 플래너 알림을 한 번만 보내게 바꾼다',
    (f) => f.copyWith(
      service: _swap(f.service,
          'matchDateTimeComponents: DateTimeComponents.time,', ''),
    ),
    {_Rule.midnight},
  ),
  _Mutant(
    '자정이 아니라 아침 7시에 보내게 바꾼다',
    (f) => f.copyWith(
      service: _swap(f.service, 'now.day, 0, 0)', 'now.day, 7, 0)'),
    ),
    {_Rule.midnight},
  ),
  _Mutant(
    '앱을 켤 때 자정 플래너 알림을 예약하지 않게 바꾼다',
    (f) => f.copyWith(
      mainDart: _swap(
          f.mainDart,
          'await NotificationService.instance'
              '.scheduleMidnightPlannerReminder();',
          ''),
    ),
    {_Rule.midnight},
  ),
  _Mutant(
    '도는 타이머가 없어도 배너를 지우지 않게 바꾼다',
    (f) => f.copyWith(
      service: _swap(
          f.service,
          'if (active.isEmpty) { '
              'await _plugin.cancel(_timerNotifId); return; }',
          ''),
    ),
    {_Rule.banner},
  ),
  _Mutant(
    '투두 화면이 배너를 부르지 않게 바꾼다',
    (f) => f.copyWith(
      todoScreen: _swap(f.todoScreen,
          'NotificationService.instance.showActiveTimers(active);', ''),
    ),
    {_Rule.banner},
  ),
  _Mutant(
    '진행 중 배너에서 iOS 알림 설정을 뺀다',
    (f) => f.copyWith(
      service: _swap(f.service, 'iOS: const DarwinNotificationDetails(',
          'macOS: const DarwinNotificationDetails('),
    ),
    {_Rule.banner},
  ),
  _Mutant(
    '알림을 한 종류 더 내보낸다 (되풀이 알림)',
    (f) => f.copyWith(
      service: '${f.service} Future<void> weekly() => '
          '_plugin.periodicallyShow(1, null, null, RepeatInterval.weekly, d);',
    ),
    {_Rule.count},
  ),

  // ── Android 안내 창만 바뀐다 (iOS 문구는 그대로) ──
  _Mutant(
    'Android 문구에서 nudge 줄이 빠진다',
    (f) => f.copyWith(
      androidCopy: f.androidCopy.split('\n').take(2).join('\n'),
    ),
    {_Rule.sameAsAndroid, _Rule.count},
  ),
  _Mutant(
    "Android 문구에서만 '설정에서 켜면'이 빠진다",
    (f) => f.copyWith(
      androidCopy: _swap(f.androidCopy, '설정에서 켜면, ', ''),
    ),
    {_Rule.sameAsAndroid},
  ),
  _Mutant(
    'Android 문구에 알림이 한 줄 더 생긴다',
    (f) => f.copyWith(
      androidCopy: '${f.androidCopy}\n일요일 저녁엔 한 주를 돌아보자고 알려줄게.',
    ),
    {_Rule.sameAsAndroid, _Rule.count},
  ),
  _Mutant(
    'Android 문구의 조건만 바뀐다 (90분 → 60분)',
    (f) => f.copyWith(
      androidCopy: _swap(f.androidCopy, '90분쯤', '60분쯤'),
    ),
    {_Rule.sameAsAndroid},
  ),
];

void main() {
  group('iOS 알림 용도 문구 (Info.plist)', () {
    for (final rule in _Rule.values) {
      test(rule.title, () => rule.check(_real));
    }
  });

  group('일부러 틀리게 바꾸면 걸린다 — 같은 규칙에 틀린 재료를 넣는다', () {
    test('대조군 — 아무것도 안 바꾼 재료에는 깨지는 규칙이 없다', () {
      expect(_brokenRules(_real), isEmpty);
    });

    for (final mutant in _mutants) {
      test(mutant.name, () {
        final mutated = mutant.apply(_real);
        expect(mutated.sameAs(_real), isFalse, reason: '변형이 아무것도 안 바꿨다');
        expect(_brokenRules(mutated), mutant.caughtBy);
      });
    }

    test('규칙마다 그 규칙을 깨는 변형이 있다 — 전부를 한꺼번에 깨는 변형은 빼고 센다', () {
      final covered = <_Rule>{
        for (final mutant in _mutants)
          if (mutant.caughtBy.length < _allRules.length) ...mutant.caughtBy,
      };
      expect(covered, _allRules);
    });
  });

  group('파일을 찾는 자리 — 어디서 돌려도 같은 Info.plist를 읽는다', () {
    test('레포 안의 어느 폴더에서 시작해도 같은 루트를 찾는다', () {
      expect(File('${_root.path}/ios/Runner/Info.plist').existsSync(), isTrue);
      for (final sub in ['test', 'ios/Runner', 'lib/services']) {
        expect(_findRoot(Directory('${_root.path}/$sub')).path, _root.path,
            reason: '$sub에서 시작했을 때');
      }
    });

    test('레포 밖에서 시작하면 엉뚱한 파일을 읽지 않고 멈춘다', () {
      var top = _root;
      while (top.parent.path != top.path) {
        top = top.parent;
      }
      expect(() => _findRoot(top), throwsStateError);
    });
  });
}
