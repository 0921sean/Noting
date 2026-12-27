// 설정의 '할 일 완료 90분 뒤 알림' (#107) — 기본 꺼짐이고, 설정에서 켜야만 예약된다.
//
// 재촉하는 알림(nudge)은 원하는 사람만 받게 한다. 여기서 지키려는 것은 여섯이다.
//  - 새로 깐 앱(저장된 값 없음)에서는 nudge가 **한 건도** 예약되지 않는다.
//  - 설정에서 켜면 예약된다.
//  - 끄는 순간 이미 걸려 있던 예약이 지워진다.
//  - 앱을 켤 때 꺼져 있으면, 이 설정이 없던 빌드가 걸어 둔 nudge 예약을 지운다 — **nudge 하나만**.
//  - 저장에 실패하면 스위치가 되돌아가고, 예약 상태도 전과 같다.
//  - 자정 플래너 · 진행 중 배너 · 메모 회상 예약은 어느 경우에도 그대로다. 켜고 끈 사실은
//    이벤트로 나가지 않는다.
//
// 식을 읽지 않고 실제로 돌려서 본다 — 진짜 `NotificationService`, 진짜 `SettingsScreen`이다.
// nudge의 ID도 테스트에 따로 적지 않고 진짜 `scheduleNudge()`가 쓴 것을 읽는다.
// 가짜로 바꾼 것은 화면 밖 넷이다 — 알림 플러그인(아래 `_FakePhone`: 예약을 기억했다가 지우면
// 잊는다. 알림은 나가지 않는다), 기기 저장소(SharedPreferences), Supabase(설정 화면이 계정
// 이메일을 읽는다 — 세션이 없어 요청은 안 나간다), PostHog 전송(debugSink).
//
// 부르는 쪽(투두 화면)은 이 설정을 모른다. 그쪽이 `scheduleNudge()`를 부르는 조건은
// test/notification_permission_copy_test.dart가 소스로 본다.

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_local_notifications_platform_interface/flutter_local_notifications_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:noting/screens/settings_screen.dart';
import 'package:noting/services/analytics_service.dart';
import 'package:noting/services/notification_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

/// 기기에 적히는 이름. 앱이 이 이름을 바꾸면 켜 둔 사람의 설정이 조용히 '꺼짐'으로 돌아가므로,
/// 코드의 상수를 가져다 쓰지 않고 여기 따로 적어 둔다.
const _storedKey = 'todo_nudge_enabled';

const _switchTitle = '할 일 완료 90분 뒤 알림';
const _saveFailedMessage = '설정을 저장하지 못했어요. 다시 시도해주세요';

/// 알림 플러그인 대역 — 폰 노릇을 한다. 예약하면 기억하고, 지우면 잊는다.
/// **알림은 나가지 않는다**(기기 채널을 안 탄다).
class _FakePhone extends AndroidFlutterLocalNotificationsPlugin {
  /// 걸려 있는 예약 — ID → 제목.
  final scheduledOnPhone = <int, String?>{};

  /// 지금 떠 있는 알림의 ID.
  final shownOnPhone = <int>{};

  /// 예약하라는 요청을 받은 ID — 받은 순서대로, 뒤에 지워졌어도 남는다.
  /// "예약 0건"은 이것으로 본다(걸었다가 지운 것과 아예 안 건 것을 가른다).
  final scheduleRequests = <int>[];

  final cancelled = <int>[];
  int cancelAllCalls = 0;
  int pendingQueries = 0;
  bool failCancel = false;

  /// 옛 빌드가 남기고 간 예약을 심는다.
  void leaveBehind(Iterable<int> ids) {
    for (final id in ids) {
      scheduledOnPhone[id] = '옛 빌드의 알림';
    }
  }

  /// 지금까지 받은 요청의 기록만 지운다 — 걸려 있는 예약 · 떠 있는 알림은 그대로 둔다.
  void forgetCalls() {
    scheduleRequests.clear();
    cancelled.clear();
    cancelAllCalls = 0;
    pendingQueries = 0;
  }

  @override
  Future<List<PendingNotificationRequest>> pendingNotificationRequests() async {
    pendingQueries++;
    return [
      for (final e in scheduledOnPhone.entries)
        PendingNotificationRequest(e.key, e.value, null, null),
    ];
  }

  @override
  Future<void> cancel(int id, {String? tag}) async {
    if (failCancel) throw PlatformException(code: 'cancel_failed');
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
    scheduleRequests.add(id);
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

/// 쓰기가 실패하는 저장소. [throws]면 예외를, 아니면 false를 돌려준다
/// (안드로이드의 commit()은 디스크에 못 쓰면 false를 돌려준다).
class _FailingStore extends InMemorySharedPreferencesStore {
  _FailingStore({required this.throws}) : super.empty();
  final bool throws;

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    if (throws) throw PlatformException(code: 'disk_full');
    return false;
  }
}

/// 줄바꿈 · 들여쓰기가 달라져도 깨지지 않게 공백을 한 칸으로 줄여 읽는다.
String _read(String path) =>
    File(path).readAsStringSync().replaceAll(RegExp(r'\s+'), ' ');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final service = NotificationService.instance;
  // 아무것도 읽기 전 — 앱이 막 뜬 순간의 값. 테스트 파일마다 isolate가 따로라 여기가 처음이다.
  final enabledBeforeAnyLoad = service.nudgeEnabled;

  late _FakePhone phone;
  late FlutterLocalNotificationsPlatform realPlatform;
  final sent = <String>[];

  /// 앱을 (다시) 켠 것처럼 — 기기에 [stored]가 저장된 상태에서 `main()`이 하는 대로 설정을 읽는다.
  /// 폰에 걸려 있는 예약은 그대로 둔다(예약은 앱을 껐다 켜도 폰에 남는다).
  Future<void> boot([Map<String, Object> stored = const {}]) async {
    SharedPreferences.setMockInitialValues(stored);
    await service.loadNudgeSetting();
  }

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
      authOptions: const FlutterAuthClientOptions(
        localStorage: EmptyLocalStorage(),
        detectSessionInUri: false,
        autoRefreshToken: false,
      ),
    );
  });
  tearDownAll(() => Supabase.instance.dispose());

  setUp(() async {
    // 플러그인은 안드로이드에서만 안드로이드 구현으로 넘긴다. `flutter test`는 어느 OS에서
    // 돌든 안드로이드로 본다 — 아니면 아래 대조가 헛돈다.
    expect(defaultTargetPlatform, TargetPlatform.android);

    // 플러그인은 처음 만들어질 때 플랫폼 구현을 자기 것으로 덮어쓴다. 먼저 만들어 두고
    // 그 뒤에 가짜를 끼운다 — 순서가 바뀌면 가짜가 지워진다.
    FlutterLocalNotificationsPlugin();
    realPlatform = FlutterLocalNotificationsPlatform.instance;
    phone = _FakePhone();
    FlutterLocalNotificationsPlatform.instance = phone;

    // 새로 깐 앱을 처음 켠 상태 — 저장된 값이 없다.
    await boot();
    phone.forgetCalls();

    sent.clear();
    AnalyticsService.debugSink = (event, props) => sent.add(event);
    await AnalyticsService.initialize(); // '사용 통계 보내기'는 켬(기본) — 나가는 것이 있으면 잡힌다
  });

  tearDown(() {
    AnalyticsService.debugSink = null;
    FlutterLocalNotificationsPlatform.instance = realPlatform;
  });

  /// nudge를 켜 둔 사람의 폰을 만든다 — 진짜 코드로 자정 플래너 · nudge · 진행 중 배너를 건다.
  /// 그때 쓰인 ID를 돌려준다. 끝나면 nudge는 **켜져 있다**.
  Future<({int planner, int nudge, int timer})> scheduleAllThree() async {
    await service.setNudgeEnabled(true);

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
        reason: 'nudge 예약이 안 걸렸다 — 켰는데도 안 걸렸거나, 9시~22시 밖으로 계산됐다');

    await service.showActiveTimers(
        const [ActiveTimer(todoText: '근무', startTime: '09:00')]);
    expect(phone.shownOnPhone, hasLength(1), reason: '진행 중 배너가 안 떴다');

    final ids = (
      planner: planner.single,
      nudge: nudge.single,
      timer: phone.shownOnPhone.single,
    );
    expect({ids.planner, ids.nudge, ids.timer}, hasLength(3));
    return ids;
  }

  // ── 서비스 ────────────────────────────────────────────────────────────────
  group('기본은 꺼짐 — 예약 0건', () {
    test('설정을 읽기 전(앱이 막 뜬 순간)에도 꺼짐이다', () {
      expect(enabledBeforeAnyLoad, isFalse,
          reason: '읽기 전에 켜져 있으면, 읽는 사이에 불린 scheduleNudge가 예약한다');
    });

    test('새로 깐 앱 — 저장된 값이 없으면 꺼져 있다', () async {
      expect(service.nudgeEnabled, isFalse);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(_storedKey), isNull, reason: '읽기만 한다 — 기본값을 적어 두지 않는다');
    });

    test('꺼져 있으면 scheduleNudge를 몇 번 불러도 예약 0건 — 플러그인을 아예 부르지 않는다', () async {
      await service.scheduleNudge();
      await service.scheduleNudge();
      await service.scheduleNudge();

      expect(phone.scheduleRequests, isEmpty, reason: '기본 상태에서 nudge가 예약됐다');
      expect(phone.scheduledOnPhone, isEmpty);
      expect(phone.cancelled, isEmpty);
      expect(phone.cancelAllCalls, 0);
    });

    test('대조군 — 같은 호출이 켜져 있으면 예약한다 (위 0건이 시간대 때문이 아니다)', () async {
      await service.setNudgeEnabled(true);
      await service.scheduleNudge();
      expect(phone.scheduleRequests, hasLength(1));
    });

    test('꺼져 있어도 자정 플래너 예약과 진행 중 배너는 전과 같이 나간다', () async {
      await service.scheduleMidnightPlannerReminder();
      await service.showActiveTimers(
          const [ActiveTimer(todoText: '근무', startTime: '09:00')]);

      expect(phone.scheduleRequests, hasLength(1));
      expect(phone.scheduledOnPhone.values.single, '오늘의 플래너 ✨');
      expect(phone.shownOnPhone, hasLength(1));
    });
  });

  group('켜면 예약된다', () {
    test('켜면 기기에 저장되고, 그 뒤 scheduleNudge가 한 건 예약한다', () async {
      await service.setNudgeEnabled(true);

      expect(service.nudgeEnabled, isTrue);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(_storedKey), isTrue);

      await service.scheduleNudge();
      expect(phone.scheduleRequests, hasLength(1));
      expect(phone.scheduledOnPhone.values.single, '잠깐, 하고 있어? 👀');
    });

    test('켜는 것만으로는 예약하지 않는다 — 투두 화면이 다음에 scheduleNudge를 부를 때부터다', () async {
      await service.setNudgeEnabled(true);

      expect(phone.scheduleRequests, isEmpty);
      expect(phone.cancelled, isEmpty, reason: '켤 때는 지울 것도 없다');
    });

    test('켠 채로 다시 부르면 같은 ID로 덮어쓴다 — 걸린 예약은 늘 한 건이다', () async {
      await service.setNudgeEnabled(true);
      await service.scheduleNudge();
      await service.scheduleNudge();

      expect(phone.scheduleRequests, hasLength(2));
      expect(phone.scheduleRequests.toSet(), hasLength(1));
      expect(phone.scheduledOnPhone, hasLength(1));
    });
  });

  group('끄는 순간 이미 걸린 예약을 지운다', () {
    test('끄면 nudge 예약 하나만 지워지고, 자정 플래너 예약 · 진행 중 배너는 그대로다', () async {
      final ids = await scheduleAllThree();
      phone.forgetCalls();

      await service.setNudgeEnabled(false);

      expect(service.nudgeEnabled, isFalse);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(_storedKey), isFalse);
      expect(phone.cancelled, [ids.nudge], reason: '지운 것은 nudge 하나여야 한다');
      expect(phone.scheduledOnPhone.keys.toSet(), {ids.planner},
          reason: 'nudge 예약이 남았거나 자정 플래너 예약이 같이 지워졌다');
      expect(phone.shownOnPhone, {ids.timer}, reason: '떠 있는 진행 중 배너를 지웠다');
      expect(phone.cancelAllCalls, 0);
    });

    test('끈 뒤에는 scheduleNudge가 다시 예약하지 않는다', () async {
      await scheduleAllThree();
      await service.setNudgeEnabled(false);
      phone.forgetCalls();

      await service.scheduleNudge();

      expect(phone.scheduleRequests, isEmpty);
    });

    test('껐다 켜면 다시 예약된다', () async {
      final ids = await scheduleAllThree();
      await service.setNudgeEnabled(false);
      await service.setNudgeEnabled(true);
      phone.forgetCalls();

      await service.scheduleNudge();

      expect(phone.scheduleRequests, [ids.nudge]);
    });

    test('저장은 됐는데 예약을 지우다 실패해도 던지지 않는다 — 꺼진 것으로 끝난다', () async {
      await scheduleAllThree();
      phone.failCancel = true;

      await service.setNudgeEnabled(false); // 던지면 여기서 깨진다

      expect(service.nudgeEnabled, isFalse);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(_storedKey), isFalse);
    });
  });

  group('앱을 켤 때 — 꺼져 있으면 남은 nudge 예약을 지운다', () {
    test('이 설정이 없던 빌드가 걸어 둔 nudge — 저장된 값 없이 켜면 그것 하나만 지운다', () async {
      // 옛 빌드는 nudge를 늘 예약했다. 그 폰에는 자정 플래너 예약 · 떠 있는 배너도 같이 있다.
      final ids = await scheduleAllThree();
      // 그 밖의 예약(메모 회상 범위 3..62의 둘, 모르는 ID 하나)도 건드리지 않는지 본다.
      const others = [3, 62, 500];
      expect([ids.planner, ids.nudge, ids.timer],
          isNot(anyElement(isIn(others))));
      phone.leaveBehind(others);
      phone.forgetCalls();

      await boot(); // 새 빌드를 처음 켠다 — 저장된 값이 없다

      expect(service.nudgeEnabled, isFalse);
      expect(phone.cancelled, [ids.nudge], reason: '지운 것은 nudge 하나여야 한다');
      expect(phone.scheduledOnPhone.keys.toSet(), {ids.planner, ...others});
      expect(phone.shownOnPhone, {ids.timer}, reason: '떠 있는 진행 중 배너를 지웠다');
      expect(phone.cancelAllCalls, 0,
          reason: '전부 지우면 자정 플래너 예약과 진행 중 배너가 같이 사라진다');
      expect(phone.scheduleRequests, isEmpty);
    });

    test('껐던 사람(저장된 값 false)의 폰에서도 같다', () async {
      final ids = await scheduleAllThree();
      phone.forgetCalls();

      await boot({_storedKey: false});

      expect(service.nudgeEnabled, isFalse);
      expect(phone.cancelled, [ids.nudge]);
      expect(phone.scheduledOnPhone.keys.toSet(), {ids.planner});
      expect(phone.shownOnPhone, {ids.timer});
    });

    test('켜 둔 사람(저장된 값 true)의 폰에서는 켜진 채 시작하고, 걸린 예약을 지우지 않는다', () async {
      final ids = await scheduleAllThree();
      phone.forgetCalls();

      await boot({_storedKey: true});

      expect(service.nudgeEnabled, isTrue);
      expect(phone.cancelled, isEmpty);
      expect(phone.scheduledOnPhone.keys.toSet(), {ids.planner, ids.nudge});
      expect(phone.shownOnPhone, {ids.timer});

      // 켜진 채 시작했으니 예약도 된다.
      await service.scheduleNudge();
      expect(phone.scheduleRequests, [ids.nudge]);
    });

    test('main()이 부르는 순서대로(옛 예약 정리 → 설정 읽기) 돌려도 nudge와 옛 메모 회상만 지워진다',
        () async {
      final ids = await scheduleAllThree();
      const memo = [3, 30, 62];
      phone.leaveBehind(memo);
      phone.forgetCalls();

      SharedPreferences.setMockInitialValues({});
      await service.cancelStaleScheduled(memoEnabled: false);
      await service.loadNudgeSetting();

      expect(phone.cancelled.toSet(), {...memo, ids.nudge});
      expect(phone.scheduledOnPhone.keys.toSet(), {ids.planner});
      expect(phone.shownOnPhone, {ids.timer});
      expect(phone.cancelAllCalls, 0);
    });

    test('지울 것이 없는 새 폰에서도 조용히 끝난다', () async {
      await boot();

      expect(phone.scheduledOnPhone, isEmpty);
      expect(phone.cancelAllCalls, 0);
      expect(phone.scheduleRequests, isEmpty);
    });

    test('예약을 지우다 실패해도 앱을 켜는 길을 막지 않는다 — 꺼진 채 시작한다', () async {
      await scheduleAllThree();
      phone.failCancel = true;

      await boot(); // 던지면 여기서 깨진다

      expect(service.nudgeEnabled, isFalse);
      phone.failCancel = false;
      phone.forgetCalls();
      await service.scheduleNudge();
      expect(phone.scheduleRequests, isEmpty);
    });
  });

  group('저장 실패 — 원래 값으로', () {
    for (final throws in [false, true]) {
      final how = throws ? '예외' : 'false';

      test('켜다가 저장에 실패하면($how) 꺼진 채 그대로다 — 부른 쪽에 알리고, 예약도 안 된다', () async {
        SharedPreferencesStorePlatform.instance = _FailingStore(throws: throws);

        await expectLater(service.setNudgeEnabled(true), throwsA(anything));

        // 저장이 안 됐으니 다음 실행에는 꺼져 있을 것이다. 지금도 그래야 한다.
        expect(service.nudgeEnabled, isFalse);
        await service.scheduleNudge();
        expect(phone.scheduleRequests, isEmpty);
      });

      test('끄다가 저장에 실패하면($how) 켜진 채 그대로다 — 걸린 예약을 지우지 않는다', () async {
        final ids = await scheduleAllThree();
        phone.forgetCalls();
        SharedPreferencesStorePlatform.instance = _FailingStore(throws: throws);

        await expectLater(service.setNudgeEnabled(false), throwsA(anything));

        // 저장이 안 됐으니 다음 실행에는 켜져 있을 것이다. 예약도 그대로여야 말이 맞는다.
        expect(service.nudgeEnabled, isTrue);
        expect(phone.cancelled, isEmpty);
        expect(phone.scheduledOnPhone.keys.toSet(), {ids.planner, ids.nudge});
        await service.scheduleNudge();
        expect(phone.scheduleRequests, [ids.nudge]);
      });
    }
  });

  // ── 설정 화면 ──────────────────────────────────────────────────────────────
  group('설정 화면의 스위치', () {
    final row = find.ancestor(
        of: find.text(_switchTitle), matching: find.byType(InkWell));
    final nudgeSwitch =
        find.descendant(of: row, matching: find.byType(Switch));
    final usageStatsSwitch = find.descendant(
        of: find.ancestor(
            of: find.text('사용 통계 보내기'), matching: find.byType(InkWell)),
        matching: find.byType(Switch));

    /// 폰 크기 화면에 설정을 띄우고 nudge 줄이 보이게 내린다.
    Future<void> openSettings(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 2340);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        theme: ThemeData(useMaterial3: true),
        home: const SettingsScreen(),
      ));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(nudgeSwitch, 100,
          scrollable: find.byType(Scrollable).first);
      await tester.pump(); // 스크롤이 옮긴 자리를 화면에 반영한다
    }

    bool isOn(WidgetTester tester) => tester.widget<Switch>(nudgeSwitch).value;

    testWidgets('알림 묶음에 줄이 하나 있고, 기본은 꺼짐이다', (tester) async {
      await openSettings(tester);

      expect(find.text(_switchTitle), findsOneWidget);
      expect(nudgeSwitch, findsOneWidget);
      expect(isOn(tester), isFalse);
      // 꺼져 있을 때의 설명 — 켜면 무엇이 오는지까지 말한다(무엇을 켜는지 모르고 켜지 않게).
      expect(
          find.text('꺼져 있어요. 켜면 오늘 할 일이 남았는데 시간을 재고 있지 않을 때 '
              '90분쯤 뒤에 한 번 물어봐요 (9시~22시)'),
          findsOneWidget);
      // 같은 묶음(카드) 안에 '알림 권한 확인'이 있다 — 알림이 안 올 때 볼 곳이 바로 옆이다.
      final card = find.ancestor(of: row, matching: find.byType(Column)).first;
      expect(find.descendant(of: card, matching: find.text('알림 권한 확인')),
          findsOneWidget);
      // 화면을 연 것만으로는 아무것도 예약 · 취소하지 않는다.
      expect(phone.scheduleRequests, isEmpty);
      expect(phone.cancelled, isEmpty);
    });

    testWidgets('켜면 스위치가 켜지고, 기기에 저장되고, 그 뒤 scheduleNudge가 예약한다', (tester) async {
      await openSettings(tester);

      // 대조군 — 켜기 전에는 예약되지 않는다.
      await service.scheduleNudge();
      expect(phone.scheduleRequests, isEmpty);

      await tester.tap(nudgeSwitch);
      await tester.pumpAndSettle();

      expect(isOn(tester), isTrue);
      expect(find.textContaining('꺼져 있어요'), findsNothing);
      expect(
          find.text('오늘 할 일이 남았는데 시간을 재고 있지 않으면 '
              '90분쯤 뒤에 한 번 물어봐요 (9시~22시)'),
          findsOneWidget);
      expect(service.nudgeEnabled, isTrue);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(_storedKey), isTrue);
      expect(find.byType(SnackBar), findsNothing);

      await service.scheduleNudge();
      expect(phone.scheduleRequests, hasLength(1));
    });

    testWidgets('끄면 이미 걸린 nudge 예약이 그 자리에서 지워진다 — 자정 플래너 · 배너는 그대로', (tester) async {
      final ids = await scheduleAllThree();
      phone.forgetCalls();
      await openSettings(tester);
      expect(isOn(tester), isTrue, reason: '켜 둔 채로 화면을 열면 켜져 있어야 한다');

      await tester.tap(nudgeSwitch);
      await tester.pumpAndSettle();

      expect(isOn(tester), isFalse);
      expect(find.textContaining('꺼져 있어요'), findsOneWidget);
      expect(service.nudgeEnabled, isFalse);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(_storedKey), isFalse);
      expect(phone.cancelled, [ids.nudge]);
      expect(phone.scheduledOnPhone.keys.toSet(), {ids.planner});
      expect(phone.shownOnPhone, {ids.timer});
      expect(phone.cancelAllCalls, 0);

      await service.scheduleNudge();
      expect(phone.scheduleRequests, isEmpty);
    });

    testWidgets('스위치가 아니라 줄을 눌러도 바뀐다', (tester) async {
      await openSettings(tester);
      await tester.tap(find.text(_switchTitle));
      await tester.pumpAndSettle();

      expect(isOn(tester), isTrue);
      expect(service.nudgeEnabled, isTrue);
    });

    testWidgets('켜 둔 기기에서는 화면을 열 때부터 켜져 있다 — 앱을 다시 켠 뒤에도', (tester) async {
      await boot({_storedKey: true});
      await openSettings(tester);

      expect(isOn(tester), isTrue);
      expect(find.textContaining('꺼져 있어요'), findsNothing);
    });

    for (final throws in [false, true]) {
      final how = throws ? '예외' : 'false';

      testWidgets('켜다가 저장에 실패하면($how) 스위치가 되돌아가고 알려 준다 — 예약도 안 된다', (tester) async {
        SharedPreferencesStorePlatform.instance = _FailingStore(throws: throws);
        await openSettings(tester);

        await tester.tap(nudgeSwitch);
        await tester.pumpAndSettle();

        // 켜졌다고 보여 주고 다음 실행에 꺼져 있으면 안 된다 — 지금 꺼져 있다고 보여 준다.
        expect(tester.takeException(), isNull);
        expect(isOn(tester), isFalse);
        expect(find.textContaining('꺼져 있어요'), findsOneWidget);
        expect(service.nudgeEnabled, isFalse);
        expect(find.text(_saveFailedMessage), findsOneWidget);

        await service.scheduleNudge();
        expect(phone.scheduleRequests, isEmpty);
      });
    }

    testWidgets('끄다가 저장에 실패하면 스위치가 켜진 채로 되돌아가고, 걸린 예약도 그대로다', (tester) async {
      final ids = await scheduleAllThree();
      phone.forgetCalls();
      await openSettings(tester);
      SharedPreferencesStorePlatform.instance = _FailingStore(throws: false);

      await tester.tap(nudgeSwitch);
      await tester.pumpAndSettle();

      // 꺼졌다고 보여 주고 다음 실행에 다시 알림이 오면 안 된다 — 지금 켜져 있다고 보여 준다.
      expect(tester.takeException(), isNull);
      expect(isOn(tester), isTrue);
      expect(service.nudgeEnabled, isTrue);
      expect(find.text(_saveFailedMessage), findsOneWidget);
      expect(phone.cancelled, isEmpty);
      expect(phone.scheduledOnPhone.keys.toSet(), {ids.planner, ids.nudge});
    });

    testWidgets('켜고 끈 사실은 이벤트로 나가지 않는다', (tester) async {
      await openSettings(tester);

      // 대조군 — 지금 '사용 통계 보내기'는 켜져 있어서, 나가는 것이 있으면 잡힌다.
      await AnalyticsService.todoCreated();
      expect(sent, ['todo_created']);
      sent.clear();

      await tester.tap(nudgeSwitch);
      await tester.pumpAndSettle();
      await tester.tap(nudgeSwitch);
      await tester.pumpAndSettle();

      expect(isOn(tester), isFalse);
      expect(sent, isEmpty);
    });

    testWidgets("'사용 통계 보내기' 스위치와 서로 건드리지 않는다", (tester) async {
      await openSettings(tester);

      await tester.tap(nudgeSwitch);
      await tester.pumpAndSettle();
      expect(AnalyticsService.usageStatsEnabled, isTrue,
          reason: 'nudge 스위치가 사용 통계 설정을 바꿨다');

      await tester.scrollUntilVisible(usageStatsSwitch, 100,
          scrollable: find.byType(Scrollable).first);
      await tester.pump();
      expect(tester.widget<Switch>(usageStatsSwitch).value, isTrue);
      await tester.tap(usageStatsSwitch);
      await tester.pumpAndSettle();

      expect(AnalyticsService.usageStatsEnabled, isFalse);
      expect(service.nudgeEnabled, isTrue, reason: '사용 통계 스위치가 nudge 설정을 바꿨다');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(_storedKey), isTrue);
    });
  });

  // ── 소스 — 테스트에서 못 돌리는 자리 ─────────────────────────────────────────
  group('소스 — 부르는 자리', () {
    final mainDart = _read('lib/main.dart');
    final serviceSource =
        File('lib/services/notification_service.dart').readAsStringSync();

    // main()은 테스트에서 못 돌린다(Supabase · 플랫폼 채널). 부르는 자리는 소스로 본다.
    test('main()이 알림 준비 뒤, 화면을 띄우기 전에 설정을 읽는다 — 로그인 여부와 상관없이', () {
      const call = 'await NotificationService.instance.loadNudgeSetting();';
      expect(call.allMatches(mainDart).length, 1);
      final at = mainDart.indexOf(call);
      final init =
          mainDart.indexOf('await NotificationService.instance.initialize();');
      final loggedIn = mainDart.indexOf('final isLoggedIn');
      final runApp = mainDart.indexOf('runApp(');
      expect(init, isNot(-1));
      expect(loggedIn, isNot(-1));
      expect(runApp, isNot(-1));
      expect(at, greaterThan(init), reason: '플러그인을 준비하기 전에 부르면 예약을 지울 수 없다');
      expect(at, lessThan(loggedIn), reason: '로그인 · 온보딩과 상관없이 켤 때마다 불려야 한다');
      expect(at, lessThan(runApp),
          reason: '투두 화면이 scheduleNudge를 부르기 전에 저장된 값을 읽어야 한다');
    });

    test('scheduleNudge의 첫 문장이 문이다 — 플러그인을 부르는 어느 줄보다 앞', () {
      final start = serviceSource.indexOf('Future<void> scheduleNudge() async {');
      expect(start, isNot(-1));
      final firstStatement = serviceSource
          .substring(start + 'Future<void> scheduleNudge() async {'.length)
          .split('\n')
          .map((line) => line.trim())
          .firstWhere((line) => line.isNotEmpty && !line.startsWith('//'));
      expect(firstStatement, 'if (!_nudgeEnabled) return;');
    });

    test('nudge를 예약하는 곳은 scheduleNudge 하나다 — 문을 돌아가는 길이 없다', () {
      // nudge ID로 알림을 내보내는 호출을 센다. 한 곳 더 생기면 그 길은 설정을 꺼도 열려 있다.
      final sends = RegExp(r'_plugin\s*\.\s*(?:show|zonedSchedule)\(\s*_nudgeNotifId\b')
          .allMatches(serviceSource)
          .length;
      expect(sends, 1);
      final nudge = serviceSource.substring(
          serviceSource.indexOf('Future<void> scheduleNudge() async {'),
          serviceSource.indexOf('Future<void> cancelNudge()'));
      expect(
          RegExp(r'_plugin\s*\.\s*zonedSchedule\(\s*_nudgeNotifId\b')
              .hasMatch(nudge),
          isTrue);
    });
  });
}
