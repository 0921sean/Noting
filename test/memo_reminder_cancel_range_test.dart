// 메모 회상 알림 — 예약하는 ID와 취소하는 ID가 같은 집합인지 (#76).
//
// 전에는 예약이 3..62(`d * 3 + s`, d = 1..20)인데 취소 루프 둘이 0..59만 돌았다. 20일째 세 건
// (60 · 61 · 62)은 어떤 경로로도 안 지워져서, 메모가 켜져 있던 빌드에서 올라온 기기에 그대로 남았다.
//
// 식을 읽지 않고 실제로 돌려서 본다 — 진짜 `scheduleReminders()` · `cancelMemoReminders()`가
// 플러그인에 넘기는 ID를 적어 두고 대조한다. 가짜로 바꾼 것은 앱 밖 셋이다.
//  - 알림 플러그인: 플랫폼 구현을 갈아 끼운다. **알림은 나가지 않는다**(기기 채널을 안 탄다).
//    채널을 흉내 내지 않고 구현을 바꾸는 이유는 planner_share_tracking_test.dart 머리말과 같다.
//  - Supabase: 가짜 HTTP 클라이언트가 메모 목록을 돌려준다. `scheduleReminders()`는 메모가
//    하나도 없으면 취소도 예약도 하지 않고 돌아가서, 메모가 있어야 볼 것이 생긴다.
//  - 기기 저장소(SharedPreferences) — 알림 시각을 읽는다.

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_local_notifications_platform_interface/flutter_local_notifications_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:noting/services/notification_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

/// 알림 플러그인 대역. 무엇을 지우고 무엇을 예약하라고 했는지 부른 순서대로 적어 두기만 한다.
class _FakeAndroidNotifications extends AndroidFlutterLocalNotificationsPlugin {
  final calls = <(String, int)>[];

  List<int> get cancelled =>
      [for (final c in calls) if (c.$1 == 'cancel') c.$2];
  List<int> get scheduled =>
      [for (final c in calls) if (c.$1 == 'schedule') c.$2];

  @override
  Future<void> cancel(int id, {String? tag}) async {
    calls.add(('cancel', id));
  }

  @override
  Future<void> cancelAll() async {
    calls.add(('cancelAll', -1));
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
    calls.add(('schedule', id));
  }
}

/// 서버 대역. 메모 두 개를 돌려준다(둘 다 7일보다 오래된 것 — 회상 대상).
final _notes = [
  {'id': 101, 'content': '옛 메모 하나', 'created_at': 1000, 'category': null},
  {'id': 102, 'content': '옛 메모 둘', 'created_at': 2000, 'category': null},
];

Future<http.Response> _serveNotes(http.Request request) async {
  if (request.method == 'GET' && request.url.path == '/rest/v1/noting_notes') {
    // 응답에 요청을 달아 준다 — Supabase 클라이언트가 응답을 풀 때 요청의 메서드를 본다.
    return http.Response.bytes(
      utf8.encode(jsonEncode(_notes)),
      200,
      request: request,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );
  }
  return http.Response('unexpected ${request.method} ${request.url}', 500);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final service = NotificationService.instance;
  late _FakeAndroidNotifications fake;
  late FlutterLocalNotificationsPlatform realPlatform;

  setUpAll(() async {
    tzdata.initializeTimeZones();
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
    // 플러그인은 안드로이드에서만 `cancel` · `zonedSchedule`을 안드로이드 구현으로 넘긴다.
    // `flutter test`는 어느 OS에서 돌든 안드로이드로 본다 — 아니면 아래 대조가 헛돈다.
    expect(defaultTargetPlatform, TargetPlatform.android);

    // 플러그인은 처음 만들어질 때 플랫폼 구현을 자기 것으로 덮어쓴다. 먼저 만들어 두고
    // 그 뒤에 가짜를 끼운다 — 순서가 바뀌면 가짜가 지워진다.
    FlutterLocalNotificationsPlugin();
    realPlatform = FlutterLocalNotificationsPlatform.instance;
    fake = _FakeAndroidNotifications();
    FlutterLocalNotificationsPlatform.instance = fake;
  });
  tearDown(() => FlutterLocalNotificationsPlatform.instance = realPlatform);

  group('메모 회상 알림 — 예약 ID와 취소 ID', () {
    test('cancelMemoReminders()가 지우는 ID = scheduleReminders()가 예약하는 ID', () async {
      await service.scheduleReminders();
      final scheduled = fake.scheduled;
      expect(scheduled, hasLength(60),
          reason: '하루 3건 × 20일. 0건이면 가짜 메모 목록이 안 간 것이다 — 아래 대조가 헛돈다');
      expect(scheduled.toSet(), hasLength(scheduled.length),
          reason: '같은 ID로 두 번 예약하면 앞의 것이 덮인다');

      fake.calls.clear();
      await service.cancelMemoReminders();

      expect(fake.scheduled, isEmpty);
      expect(fake.cancelled.toSet(), scheduled.toSet(),
          reason: '예약한 ID를 못 지우면 메모를 끈 뒤에도 그 알림이 뜬다. '
              '예약하지 않는 ID까지 지우면 다른 알림을 건드릴 수 있다');
      expect(fake.cancelled, hasLength(scheduled.length));
    });

    test('scheduleReminders()가 다시 예약하기 전에 지우는 ID도 같은 집합이다', () async {
      await service.scheduleReminders();

      expect(fake.scheduled, hasLength(60));
      expect(fake.cancelled.toSet(), fake.scheduled.toSet());
      expect(fake.cancelled, hasLength(fake.scheduled.length));

      // 다 지운 뒤에 예약한다 — 방금 예약한 것을 지우지 않는다.
      final firstSchedule = fake.calls.indexWhere((c) => c.$1 == 'schedule');
      expect(fake.calls.sublist(firstSchedule).map((c) => c.$1).toSet(),
          {'schedule'});
    });

    test('이미 나간 빌드가 예약한 3..62를 전부 지운다 — 20일째 세 건(60 · 61 · 62)까지', () async {
      await service.cancelMemoReminders();

      expect(fake.cancelled, containsAll([for (var id = 3; id <= 62; id++) id]),
          reason: '메모가 켜져 있던 빌드(2026-06-10 ~ 11-01)가 폰에 예약해 둔 ID다. '
              '예약 일수를 줄이더라도 이 범위는 계속 지워야 한다');
    });

    test('다른 알림(자정 플래너 · 할 일 nudge · 진행 중 배너)은 지우지 않는다', () async {
      await service.cancelMidnightPlannerReminder();
      await service.cancelNudge();
      await service.cancelActiveTimers();
      final others = fake.cancelled.toSet();
      expect(others, hasLength(3));

      fake.calls.clear();
      await service.cancelMemoReminders();
      await service.scheduleReminders();

      expect(fake.cancelled.toSet().intersection(others), isEmpty);
      expect(fake.calls.where((c) => c.$1 == 'cancelAll'), isEmpty,
          reason: '전부 지우면 자정 플래너 예약과 떠 있는 진행 중 배너가 같이 사라진다');
    });
  });
}
