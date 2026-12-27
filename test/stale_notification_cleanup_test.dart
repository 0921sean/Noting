// 예전 빌드가 남긴 예약 알림 — 앱을 켤 때 지우는 것과 남기는 것 (#88).
//
// 메모가 켜져 있던 빌드를 쓰던 폰에 메모를 끈 빌드를 덮어쓰면, 옛 빌드가 예약해 둔 메모 회상
// 알림이 폰에 남아 앱에 없는 메모를 가리킨다. `cancelStaleScheduled()`가 앱을 켤 때
// 폰에 걸려 있는 예약 가운데 **이 빌드가 쓰는 ID가 아닌 것만** 지운다.
//
// 여기서 지키려는 것은 둘이다.
//  - 남은 것을 지운다: 메모 회상(3..62)과 그 밖의 모르는 ID.
//  - **이 빌드의 알림은 안 건드린다**: 자정 플래너 · 할 일 nudge · 진행 중 배너.
//
// 식을 읽지 않고 실제로 돌려서 본다 — 폰의 예약 상태는 진짜 `scheduleReminders()` ·
// `scheduleNudge()` · `scheduleMidnightPlannerReminder()` · `showActiveTimers()`를 돌려서
// 만든다. ID를 테스트에 따로 적어 두지 않으니, 코드가 ID를 바꾸거나 알림을 더하면 여기서 어긋난다.
// 가짜로 바꾼 것은 memo_reminder_cancel_range_test.dart와 같은 셋(알림 플러그인 · Supabase ·
// 기기 저장소)이고, 플러그인 대역만 다르다 — 여기 것은 예약을 기억했다가 목록으로 돌려준다.

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_local_notifications_platform_interface/flutter_local_notifications_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:noting/feature_flags.dart';
import 'package:noting/services/notification_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

/// 알림 플러그인 대역 — 폰 노릇을 한다. 예약하면 기억하고, 물어보면 걸려 있는 예약을 돌려주고,
/// 지우면 잊는다. **알림은 나가지 않는다**(기기 채널을 안 탄다).
///
/// 진짜 안드로이드 구현과 같게 맞춘 것: 걸려 있는 예약 목록에는 `zonedSchedule`로 예약한 것만
/// 들어간다. `show`로 바로 띄운 것(진행 중 배너)은 예약이 아니라서 목록에 없다.
class _FakePhone extends AndroidFlutterLocalNotificationsPlugin {
  /// 걸려 있는 예약 — ID → 제목.
  final scheduledOnPhone = <int, String?>{};

  /// 지금 떠 있는 알림의 ID.
  final shownOnPhone = <int>{};

  final cancelled = <int>[];
  int cancelAllCalls = 0;
  int pendingQueries = 0;
  bool failPendingQuery = false;

  /// 옛 빌드가 남기고 간 예약을 심는다.
  void leaveBehind(Iterable<int> ids) {
    for (final id in ids) {
      scheduledOnPhone[id] = '옛 빌드의 알림';
    }
  }

  @override
  Future<List<PendingNotificationRequest>> pendingNotificationRequests() async {
    pendingQueries++;
    if (failPendingQuery) throw StateError('저장된 예약을 못 읽었다');
    return [
      for (final e in scheduledOnPhone.entries)
        PendingNotificationRequest(e.key, e.value, null, null),
    ];
  }

  @override
  Future<void> cancel(int id, {String? tag}) async {
    cancelled.add(id);
    scheduledOnPhone.remove(id);
    shownOnPhone.remove(id);
  }

  @override
  Future<void> cancelAll() async {
    cancelAllCalls++;
    scheduledOnPhone.clear();
    shownOnPhone.clear();
  }

  @override
  Future<void> zonedSchedule(
    int id,
    String? title,
    String? body,
    tz.TZDateTime scheduledDate,
    AndroidNotificationDetails? notificationDetails, {
    required AndroidScheduleMode scheduleMode,
    String? payload,
    DateTimeComponents? matchDateTimeComponents,
  }) async {
    scheduledOnPhone[id] = title;
  }

  @override
  Future<void> show(
    int id,
    String? title,
    String? body, {
    AndroidNotificationDetails? notificationDetails,
    String? payload,
  }) async {
    shownOnPhone.add(id);
  }
}

/// 서버 대역. 메모 두 개를 돌려준다 — `scheduleReminders()`는 메모가 없으면 예약하지 않는다.
final _notes = [
  {'id': 101, 'content': '옛 메모 하나', 'created_at': 1000, 'category': null},
  {'id': 102, 'content': '옛 메모 둘', 'created_at': 2000, 'category': null},
];

Future<http.Response> _serveNotes(http.Request request) async {
  if (request.method == 'GET' && request.url.path == '/rest/v1/noting_notes') {
    return http.Response.bytes(
      utf8.encode(jsonEncode(_notes)),
      200,
      request: request,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );
  }
  return http.Response('unexpected ${request.method} ${request.url}', 500);
}

/// 줄바꿈 · 들여쓰기가 달라져도 깨지지 않게 공백을 한 칸으로 줄여 읽는다.
String _read(String path) =>
    File(path).readAsStringSync().replaceAll(RegExp(r'\s+'), ' ');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final service = NotificationService.instance;
  late _FakePhone phone;
  late FlutterLocalNotificationsPlatform realPlatform;

  setUpAll(() async {
    tzdata.initializeTimeZones();
    // nudge는 90분 뒤가 9시~22시일 때만 예약된다. 테스트를 언제 돌리든 예약되게, 지금이
    // 낮 12시대가 되는 시간대를 만들어 쓴다(UTC에서 몇 시간 떨어졌는지만 정한 것 — 바뀌는 때 없음).
    final hoursFromUtc = 12 - DateTime.now().toUtc().hour; // -11..12
    tz.setLocalLocation(tz.Location('test/noon', [], [], [
      tz.TimeZone(hoursFromUtc * Duration.millisecondsPerHour,
          isDst: false, abbreviation: 'NOON'),
    ]));

    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'https://example.supabase.co',
      publishableKey: 'test-key',
      httpClient: MockClient(_serveNotes),
      authOptions: const FlutterAuthClientOptions(
        localStorage: EmptyLocalStorage(),
        detectSessionInUri: false,
        autoRefreshToken: false,
      ),
    );
  });
  tearDownAll(() => Supabase.instance.dispose());

  setUp(() {
    // 플러그인은 안드로이드에서만 안드로이드 구현으로 넘긴다. `flutter test`는 어느 OS에서
    // 돌든 안드로이드로 본다 — 아니면 아래 대조가 헛돈다.
    expect(defaultTargetPlatform, TargetPlatform.android);

    // 플러그인은 처음 만들어질 때 플랫폼 구현을 자기 것으로 덮어쓴다. 먼저 만들어 두고
    // 그 뒤에 가짜를 끼운다 — 순서가 바뀌면 가짜가 지워진다.
    FlutterLocalNotificationsPlugin();
    realPlatform = FlutterLocalNotificationsPlatform.instance;
    phone = _FakePhone();
    FlutterLocalNotificationsPlatform.instance = phone;
  });
  // nudge는 설정에서 켜야 예약된다(#107 — 기본 꺼짐). 이 파일은 **켜 둔 사람의 폰**을 본다 —
  // 그 사람의 nudge 예약을 옛 예약 정리가 건드리지 않는지. 꺼 둔 폰에서 남은 nudge를 지우는 것은
  // 다른 함수(loadNudgeSetting)의 일이고 test/nudge_setting_test.dart가 본다.
  // (켜는 것은 플러그인을 부르지 않는다 — 폰의 기록에 아무것도 남기지 않는다.)
  setUp(() => service.setNudgeEnabled(true));
  tearDown(() => FlutterLocalNotificationsPlatform.instance = realPlatform);

  /// 이 빌드가 실제로 쓰는 알림 셋을 진짜 코드로 건다. 그때 쓰인 ID를 돌려준다.
  Future<({int planner, int nudge, int timer})> scheduleCurrentThree() async {
    final before = phone.scheduledOnPhone.keys.toSet();
    await service.scheduleMidnightPlannerReminder();
    final planner = phone.scheduledOnPhone.keys.toSet().difference(before);
    expect(planner, hasLength(1), reason: '자정 플래너 예약이 안 걸렸다');

    await service.scheduleNudge();
    final nudge = phone.scheduledOnPhone.keys
        .toSet()
        .difference(before)
        .difference(planner);
    expect(nudge, hasLength(1),
        reason: 'nudge 예약이 안 걸렸다 — 9시~22시 밖으로 계산됐다면 위 시간대 고르기가 틀렸다');

    await service.showActiveTimers(
        const [ActiveTimer(todoText: '근무', startTime: '09:00')]);
    expect(phone.shownOnPhone, hasLength(1), reason: '진행 중 배너가 안 떴다');

    return (
      planner: planner.single,
      nudge: nudge.single,
      timer: phone.shownOnPhone.single,
    );
  }

  /// 메모가 켜져 있던 빌드가 하던 대로 메모 회상을 예약한다. 예약된 ID를 돌려준다.
  Future<Set<int>> scheduleMemoRemindersLikeOldBuild() async {
    final before = phone.scheduledOnPhone.keys.toSet();
    await service.scheduleReminders();
    final memo = phone.scheduledOnPhone.keys.toSet().difference(before);
    expect(memo, hasLength(60),
        reason: '하루 3건 × 20일. 0건이면 가짜 메모 목록이 안 간 것이다 — 아래 대조가 헛돈다');
    return memo;
  }

  group('메모를 끈 빌드로 덮어쓴 폰 — 앱을 켤 때', () {
    test('옛 빌드가 남긴 메모 회상 예약 60건을 전부 지우고, 이 빌드의 알림 셋은 그대로 둔다', () async {
      final memo = await scheduleMemoRemindersLikeOldBuild();
      final current = await scheduleCurrentThree();
      phone.cancelled.clear(); // 위 예약들이 스스로 한 취소는 세지 않는다

      await service.cancelStaleScheduled(memoEnabled: false);

      expect(phone.cancelled.toSet(), memo,
          reason: '지운 것은 메모 회상 예약 전부이고 그것뿐이어야 한다');
      expect(phone.cancelled, hasLength(memo.length), reason: '같은 ID를 두 번 지웠다');
      expect(phone.scheduledOnPhone.keys.toSet(),
          {current.planner, current.nudge},
          reason: '자정 플래너와 nudge 예약은 남아야 한다');
      expect(phone.shownOnPhone, {current.timer}, reason: '떠 있는 진행 중 배너를 지웠다');
      expect(phone.cancelAllCalls, 0,
          reason: '전부 지우면 자정 플래너 · nudge 예약과 진행 중 배너가 같이 사라진다');
    });

    test('나간 빌드가 쓰던 ID 3..62를 지운다 — 예약 일수를 줄이더라도', () async {
      phone.leaveBehind([for (var id = 3; id <= 62; id++) id]);

      await service.cancelStaleScheduled(memoEnabled: false);

      expect(phone.cancelled, [for (var id = 3; id <= 62; id++) id]);
      expect(phone.scheduledOnPhone, isEmpty);
    });

    test('메모 범위 밖의 모르는 ID도 지운다 — 6월 이전 빌드의 0 · 1 · 2, 그 밖의 것', () async {
      final current = await scheduleCurrentThree();
      phone.cancelled.clear();
      const unknown = [0, 1, 2, 63, 500, 995, 999];
      for (final id in unknown) {
        expect([current.planner, current.nudge, current.timer],
            isNot(contains(id)),
            reason: '이 빌드가 쓰는 ID를 모르는 ID로 골랐다 — 테스트의 목록을 고칠 것');
      }
      phone.leaveBehind(unknown);

      await service.cancelStaleScheduled(memoEnabled: false);

      expect(phone.cancelled, unknown);
      expect(phone.scheduledOnPhone.keys.toSet(),
          {current.planner, current.nudge});
    });

    test('이 빌드가 쓰는 알림 셋의 ID는 서로 다르고, 걸려 있어도 하나도 지우지 않는다', () async {
      final current = await scheduleCurrentThree();
      expect({current.planner, current.nudge, current.timer}, hasLength(3));
      phone.cancelled.clear();
      // 배너의 ID가 예약 목록에 올라와 있는 경우까지 본다(진짜 폰에서는 배너가 목록에 없다).
      phone.leaveBehind([current.timer]);

      await service.cancelStaleScheduled(memoEnabled: false);

      expect(phone.cancelled, isEmpty);
      expect(phone.cancelAllCalls, 0);
      expect(phone.scheduledOnPhone.keys.toSet(),
          {current.planner, current.nudge, current.timer});
      expect(phone.shownOnPhone, {current.timer});
    });

    test('새로 설치한 폰 — 지울 것이 없으면 한 번 물어보고 끝난다', () async {
      await service.cancelStaleScheduled(memoEnabled: false);

      expect(phone.pendingQueries, 1);
      expect(phone.cancelled, isEmpty);
      expect(phone.cancelAllCalls, 0);
    });

    test('두 번 켜도 같다 — 두 번째에는 지울 것이 없다', () async {
      await scheduleMemoRemindersLikeOldBuild();
      final current = await scheduleCurrentThree();

      await service.cancelStaleScheduled(memoEnabled: false);
      phone.cancelled.clear();
      await service.cancelStaleScheduled(memoEnabled: false);

      expect(phone.cancelled, isEmpty);
      expect(phone.scheduledOnPhone.keys.toSet(),
          {current.planner, current.nudge});
    });

    test('예약 목록을 못 받으면 아무것도 지우지 않고 넘어간다 — 앱이 켜지는 것이 먼저다', () async {
      final current = await scheduleCurrentThree();
      phone.leaveBehind([3, 60]);
      phone.cancelled.clear();
      phone.failPendingQuery = true;

      await service.cancelStaleScheduled(memoEnabled: false); // 던지면 여기서 깨진다

      expect(phone.cancelled, isEmpty);
      expect(phone.cancelAllCalls, 0);
      expect(phone.scheduledOnPhone.keys.toSet(),
          {current.planner, current.nudge, 3, 60});
    });
  });

  group('메모를 다시 켠 빌드라면', () {
    test('그 빌드가 예약한 메모 회상은 남긴다 — 모르는 ID만 지운다', () async {
      final memo = await scheduleMemoRemindersLikeOldBuild();
      final current = await scheduleCurrentThree();
      phone.leaveBehind([0, 1, 2, 999]);
      phone.cancelled.clear();

      await service.cancelStaleScheduled(memoEnabled: true);

      expect(phone.cancelled, [0, 1, 2, 999]);
      expect(phone.scheduledOnPhone.keys.toSet(),
          {...memo, current.planner, current.nudge},
          reason: '메모가 켜져 있으면 메모 회상도 이 빌드가 쓰는 알림이다. '
              '예약 범위와 여기서 남기는 범위가 어긋나면 켤 때마다 예약이 지워진다');
    });
  });

  group('지금 빌드의 설정대로 부르면 (kMemoEnabled = $kMemoEnabled)', () {
    test('인자 없이 부르면 kMemoEnabled를 따른다 — 꺼져 있으면 메모 회상을 지우고, 켜져 있으면 남긴다',
        () async {
      final memo = await scheduleMemoRemindersLikeOldBuild();
      final current = await scheduleCurrentThree();
      phone.cancelled.clear();

      await service.cancelStaleScheduled();

      expect(phone.cancelled.toSet(), kMemoEnabled ? isEmpty : memo);
      expect(phone.scheduledOnPhone.keys.toSet(), {
        if (kMemoEnabled) ...memo,
        current.planner,
        current.nudge,
      });
      expect(phone.shownOnPhone, {current.timer});
    });
  });

  group('소스 — 부르는 자리와 ID', () {
    final mainDart = _read('lib/main.dart');
    final serviceSource = _read('lib/services/notification_service.dart');

    // main()은 테스트에서 못 돌린다(Supabase · 플랫폼 채널). 부르는 자리는 소스로 본다.
    test('main()이 알림 준비 직후에, 로그인 여부를 보기 전에 부른다', () {
      const call = 'await NotificationService.instance.cancelStaleScheduled();';
      expect(call.allMatches(mainDart).length, 1);
      final at = mainDart.indexOf(call);
      final init =
          mainDart.indexOf('await NotificationService.instance.initialize();');
      final loggedIn = mainDart.indexOf('final isLoggedIn');
      final runApp = mainDart.indexOf('runApp(');
      expect(init, isNot(-1));
      expect(loggedIn, isNot(-1));
      expect(runApp, isNot(-1));
      expect(at, greaterThan(init), reason: '플러그인을 준비하기 전에 부르면 안 된다');
      expect(at, lessThan(loggedIn),
          reason: '로그인 · 온보딩 · 네트워크와 상관없이 켤 때마다 불려야 한다');
      expect(at, lessThan(runApp));
      // 인자를 안 넘긴다 — 메모가 켜졌는지는 kMemoEnabled가 정한다.
      expect(serviceSource,
          contains('cancelStaleScheduled({bool memoEnabled = kMemoEnabled})'));
    });

    test('알림을 내보내는 호출이 쓰는 ID는 넷뿐이다 — 새 ID가 생기면 _idsInUse에도 넣는다', () {
      final ids = RegExp(r'\b_plugin\s*\.\s*(?:show|zonedSchedule)\(\s*([^,]+),')
          .allMatches(serviceSource)
          .map((m) => m.group(1)!.trim())
          .toSet();
      expect(
          ids,
          {
            '_plannerNotifId',
            '_nudgeNotifId',
            '_timerNotifId',
            'd * slots + s', // 메모 회상
          },
          reason: '새 알림 ID를 _idsInUse()에 안 넣으면, 예약해 둔 그 알림이 다음에 앱을 켤 때 '
              '지워진다. 넣고 나서 위 "이 빌드의 알림 셋" 테스트에도 그 알림을 더할 것');
    });
  });
}
