// 알림 허용 안내 창(lib/main.dart의 `_askPermission`)이 말하는 용도가 실제로 보내는 알림과 같은지 (#74).
//
// 전에는 이 창이 메모 회상 알림만 말했는데, 메모는 2026-11-01부터 꺼져 있었다. 같은 일이 다시
// 생기지 않게 문구의 문장 하나하나를 그 알림을 보내는 코드에 묶어 둔다.
//
// 왜 소스를 읽나: 안내 창은 `_HomeWrapper`에서 뜨는데 그 아래 HomeScreen · TodoScreen이
// Supabase 없이는 안 떠서 창을 테스트에서 띄울 수 없다. 알림을 부르는 곳(`main()`, 투두 화면)도
// 같은 이유로 못 돌린다. 그래서 문구는 상수의 값으로, "그 알림이 정말 나가는가"는 소스로 본다.
// 여기가 깨지면 문구와 코드 가운데 한쪽만 바뀐 것이다 — 둘을 같이 맞춘다.
//
// 할 일 nudge는 설정에서 켜야만 나간다(#107 — 기본 꺼짐). 그래서 그 문장은 "설정에서 켜면"으로
// 시작하고 맨 뒤에 있다. 여기서는 그 말이 코드와 맞는지를 소스로 보고(기본값 · 문 · 스위치),
// 실제로 예약이 0건인지 · 켜면 걸리는지는 test/nudge_setting_test.dart가 돌려서 본다.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:noting/feature_flags.dart';
import 'package:noting/main.dart' show kNotificationPermissionBody;

/// 줄바꿈 · 들여쓰기가 달라져도 깨지지 않게 공백을 한 칸으로 줄여 읽는다.
String _read(String path) =>
    File(path).readAsStringSync().replaceAll(RegExp(r'\s+'), ' ');

/// [source]에서 [from]부터 그 뒤 첫 [to] 앞까지 — 함수 하나만 떼어 볼 때 쓴다.
String _between(String source, String from, String to) {
  final start = source.indexOf(from);
  expect(start, isNot(-1), reason: '"$from"을 못 찾았다');
  final end = source.indexOf(to, start + from.length);
  expect(end, isNot(-1), reason: '"$from" 뒤에서 "$to"를 못 찾았다');
  return source.substring(start, end);
}

/// lib/ 아래에서 [needle]이 들어 있는 Dart 파일들.
Set<String> _libFilesContaining(String needle) => Directory('lib')
    .listSync(recursive: true)
    .whereType<File>()
    .where((f) => f.path.endsWith('.dart'))
    .where((f) => f.readAsStringSync().contains(needle))
    .map((f) => f.path.replaceAll(r'\', '/'))
    .toSet();

void main() {
  final mainDart = _read('lib/main.dart');
  final service = _read('lib/services/notification_service.dart');
  final todoScreen = _read('lib/screens/todo_screen.dart');

  group('알림 허용 안내 문구', () {
    test('안내 창이 이 문구를 쓰고, 예전 문구는 남아 있지 않다', () {
      expect(mainDart,
          contains('content: const Text(kNotificationPermissionBody),'));
      expect(mainDart, isNot(contains('예전에 쓴 메모')));
    });

    test('꺼진 기능을 말하지 않는다 — 메모는 메모가 켜져 있을 때만 말한다', () {
      expect(kNotificationPermissionBody.contains('메모'), kMemoEnabled,
          reason: 'kMemoEnabled를 바꾸면 메모 회상 알림이 살거나 죽는다 — 안내 문구도 같이 바꾼다');
      // 예전 문구의 둘째 줄. 시각을 고르는 설정은 메모 회상 알림 전용이라 지금은 화면에 없다.
      expect(kNotificationPermissionBody, isNot(contains('설정한 시간')));
    });

    test('첫 문장 — 시간을 재는 동안 진행 중인 할 일을 띄워 둔다 (진행 중 배너)', () {
      expect(kNotificationPermissionBody, contains('시간을 재는 동안'));
      expect(kNotificationPermissionBody, contains('진행 중인 할 일'));

      // 투두 화면이 돌고 있는 타이머를 모아 넘긴다.
      expect(todoScreen,
          contains('NotificationService.instance.showActiveTimers(active);'));

      final banner = _between(service, 'Future<void> showActiveTimers(',
          'Future<void> cancelActiveTimers()');
      // 떠 있는 알림이고, 도는 타이머가 없으면 지운다 — "재는 동안"만이다.
      expect(banner, contains('ongoing: true'));
      expect(
          banner,
          contains('if (active.isEmpty) { '
              'await _plugin.cancel(_timerNotifId); return; }'));
    });

    test('문장은 셋 — 허용하면 바로 나가는 둘이 먼저, 설정에서 켜야 나가는 것이 마지막이다', () {
      final lines = kNotificationPermissionBody.split('\n');
      expect(lines, hasLength(3));
      expect(lines[0], contains('시간을 재는 동안'));
      expect(lines[1], contains('매일 자정 무렵'));
      expect(lines[2], startsWith('설정에서 켜면, '));
      // "설정에서 켜면"은 nudge 문장에만 붙는다 — 앞의 둘은 조건 없이 나간다.
      expect(lines[0], isNot(contains('설정')));
      expect(lines[1], isNot(contains('설정')));
    });

    test('셋째 문장 — 설정에서 켜면, 오늘 할 일이 남았는데 재고 있지 않을 때 90분 뒤 한 번, 9시~22시 (할 일 nudge)',
        () {
      expect(kNotificationPermissionBody,
          contains('설정에서 켜면, 오늘 할 일이 남았는데 재고 있지 않을 때'));
      expect(kNotificationPermissionBody, contains('90분쯤 뒤에 한 번'));
      expect(kNotificationPermissionBody, contains('9시~22시'));

      // 부르는 조건: 오늘 목록일 때만. 미완료가 있고 도는 타이머가 없으면 예약, 아니면 취소.
      expect(todoScreen,
          contains('if ((dateKey ?? _selKey) != todayKey) return;'));
      expect(todoScreen,
          contains('final hasIncomplete = todayTodos.any((t) => !t.done);'));
      expect(todoScreen,
          contains('final timerRunning = _activeRecordIds.isNotEmpty;'));
      expect(
          todoScreen,
          contains('if (!hasIncomplete || timerRunning) { '
              'NotificationService.instance.cancelNudge(); '
              '} else if (completedNow || hasIncomplete) { '
              'NotificationService.instance.scheduleNudge(); }'));

      expect(service, contains('static const _nudgeMinutes = 90;'));
      final nudge = _between(service, 'Future<void> scheduleNudge()',
          'Future<void> cancelNudge()');
      expect(nudge,
          contains('now.add(const Duration(minutes: _nudgeMinutes))'));
      expect(nudge,
          contains('if (nudgeAt.hour < 9 || nudgeAt.hour >= 22) return;'));
      // "한 번": 반복 지정이 없다.
      expect(nudge, isNot(contains('matchDateTimeComponents')));
    });

    test("'설정에서 켜면'이 참이다 — 기본은 꺼짐이고, 꺼져 있으면 예약하지 않고, 설정 화면에 켜는 스위치가 있다",
        () {
      // 기본 꺼짐 — 설정을 읽기 전에도, 저장된 값이 없을 때도.
      expect(service, contains('bool _nudgeEnabled = false;'));
      expect(
          service,
          contains(
              '_nudgeEnabled = prefs.getBool(_kNudgeEnabledKey) ?? false;'));

      // 꺼져 있으면 예약하지 않는다 — 플러그인을 부르기 전에 돌아간다.
      final nudge = _between(service, 'Future<void> scheduleNudge()',
          'Future<void> cancelNudge()');
      const gate = 'if (!_nudgeEnabled) return;';
      expect(nudge, contains(gate));
      expect(nudge.indexOf(gate), lessThan(nudge.indexOf('_plugin.')),
          reason: '문보다 앞에서 플러그인을 부른다');

      // 켜는 곳 — 설정 화면의 스위치가 서비스에 저장한다.
      final settings = _read('lib/screens/settings_screen.dart');
      expect(settings, contains("title: '할 일 완료 90분 뒤 알림',"));
      expect(settings, contains('value: _nudge, onChanged: _setNudge,'));
      expect(
          _between(settings, 'Future<void> _setNudge(bool value)',
              'Future<void> '),
          contains('await NotificationService.instance.setNudgeEnabled(value);'));
      // 스위치의 설명도 안내 창과 같은 조건(90분 · 한 번 · 9시~22시)을 말한다 — 켜짐 · 꺼짐 두 문구 모두.
      expect("90분쯤 뒤에 한 번 물어봐요 (9시~22시)'".allMatches(settings).length, 2);

      // 앱을 켤 때 저장된 값을 읽는다 — 안 읽으면 켜 둔 사람도 꺼진 채로 돈다.
      expect(mainDart,
          contains('await NotificationService.instance.loadNudgeSetting();'));
    });

    test('둘째 문장 — 매일 자정 무렵 오늘의 플래너 (자정 플래너 알림)', () {
      expect(kNotificationPermissionBody, contains('매일 자정 무렵'));
      expect(kNotificationPermissionBody, contains('오늘의 플래너'));

      // 앱을 켤 때마다 예약한다.
      expect(
          mainDart,
          contains('await NotificationService.instance'
              '.scheduleMidnightPlannerReminder();'));

      final midnight = _between(
          service,
          'Future<void> scheduleMidnightPlannerReminder()',
          'Future<void> cancelMidnightPlannerReminder()');
      expect(
          midnight,
          contains(
              'tz.TZDateTime(tz.local, now.year, now.month, now.day, 0, 0)'));
      // "매일": 같은 시각에 되풀이.
      expect(midnight,
          contains('matchDateTimeComponents: DateTimeComponents.time'));
      // "무렵": 정확한 알람이 아니라서 시스템이 조금 늦출 수 있다(정확한 알람 권한은 #55에서 뺐다).
      expect(
          midnight,
          contains(
              'androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle'));
      expect(midnight, contains("'오늘의 플래너 ✨'"));
    });
  });

  group('문구에 없는 알림은 새로 나가지 않는다', () {
    test('알림 플러그인을 직접 쥔 파일은 notification_service.dart 하나다', () {
      expect(_libFilesContaining('package:flutter_local_notifications'),
          {'lib/services/notification_service.dart'});
    });

    test('알림을 내보내는 호출은 넷 — 문구의 셋 + 메모 회상', () {
      // 내보내지 않는 호출(준비 · 취소 · 조회)을 빼면 남는 것이 내보내는 호출이다.
      // 여기에 없는 이름이 새로 생기면(되풀이 알림 등) 내보내는 것으로 세어 이 테스트가 깨진다.
      const notSending = {
        'initialize',
        'resolvePlatformSpecificImplementation',
        'getNotificationAppLaunchDetails',
        // 폰에 걸려 있는 예약을 물어보기만 한다 — 예전 빌드가 남긴 것을 지울 때 쓴다 (#88).
        'pendingNotificationRequests',
        'cancel',
        'cancelAll',
      };
      final sending = RegExp(r'\b_plugin\s*\.\s*(\w+)')
          .allMatches(service)
          .map((m) => m.group(1)!)
          .where((name) => !notSending.contains(name))
          .toList()
        ..sort();
      expect(sending, ['show', 'zonedSchedule', 'zonedSchedule', 'zonedSchedule'],
          reason: '알림 종류를 더하거나 빼면 안내 문구(kNotificationPermissionBody)도 같이 고친다');
    });

    test('메모 회상 예약(scheduleReminders)을 부르는 두 곳은 둘 다 kMemoEnabled 뒤다', () {
      expect(_libFilesContaining('.scheduleReminders('), {
        'lib/screens/home_screen.dart',
        'lib/screens/settings_screen.dart',
      });

      // 홈: 메모가 꺼져 있으면 남은 예약을 지우고 돌아간다. 예약은 그 뒤에만 있다.
      final home = _read('lib/screens/home_screen.dart');
      expect('.scheduleReminders('.allMatches(home).length, 1);
      expect(
          RegExp(r'if \(!kMemoEnabled\) \{[^}]*cancelMemoReminders\(\); return; \}'
                  r'[^}]*\.scheduleReminders\(\)')
              .hasMatch(home),
          isTrue,
          reason: '홈 화면의 메모 회상 예약이 kMemoEnabled 확인보다 앞에 왔다');

      // 설정: 시각 고르기(_pickTime)만 예약을 부르고, 그 타일은 kMemoEnabled 안에만 있다.
      final settings = _read('lib/screens/settings_screen.dart');
      expect('.scheduleReminders('.allMatches(settings).length, 1);
      expect(
          _between(settings, 'Future<void> _pickTime()', 'Future<void> '),
          contains('.scheduleReminders('));
      expect(RegExp(r'\b_pickTime\b').allMatches(settings).length, 2,
          reason: '정의 하나 + 쓰는 곳 하나여야 한다');
      expect(
          RegExp(r'if \(kMemoEnabled\) \.\.\.\[ _WarmTile\([^\]]*onTap: _pickTime,')
              .hasMatch(settings),
          isTrue,
          reason: '알림 시각 타일이 kMemoEnabled 밖으로 나왔다');
    });
  });
}
