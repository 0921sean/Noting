// 할 일 nudge — **진짜 투두 화면**에서, 기본 상태면 한 건도 예약되지 않는다 (#107).
//
// test/nudge_setting_test.dart는 서비스의 문(`scheduleNudge`)을 직접 불러서 본다. 여기서는
// 그 문을 부르는 쪽까지 이어서 본다 — nudge를 예약하라고 부르는 곳은 투두 화면 하나고
// (`_refreshNudge`), 그 화면은 설정을 모른 채 전과 똑같이 부른다. 그래서 "기본 상태에서 0건"은
// 화면을 실제로 띄워서, 예약되는 조건(오늘 · 남은 할 일 · 도는 타이머 없음)이 **다 맞는 상태**에서
// 봐야 말이 된다.
//
//   - 새로 깐 앱(저장된 값 없음): 화면을 열어도, 할 일을 완료해도 nudge 예약 요청이 0건이다.
//   - 대조군 — 설정에서 켜 둔 기기: 같은 화면 · 같은 조작이 예약한다(열 때 1건, 완료할 때 1건 더).
//     대조군이 없으면 위 0건이 "화면이 거기까지 안 갔다"와 구별되지 않는다.
//
// 가짜로 바꾼 것은 화면 밖 넷이다 — 서버(가짜 HTTP 클라이언트가 PostgREST 노릇), 기기 저장소,
// 알림 플러그인(예약 요청을 적어 두기만 한다 — 알림은 나가지 않는다), 임시 폴더(글꼴).
// 띄우는 방법은 test/share_prompt_test.dart의 투두 화면 하네스와 같다.
//
// 투두 화면의 '오늘'은 진짜 시계를 읽으므로 할 일의 날짜도 진짜 오늘로 심는다(자정을 걸쳐
// 돌리면 어긋날 수 있다). nudge는 90분 뒤가 9시~22시일 때만 예약되므로, 알림 쪽 시간대만
// 지금이 낮 12시대가 되게 만들어 쓴다.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_local_notifications_platform_interface/flutter_local_notifications_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:noting/screens/todo_screen.dart';
import 'package:noting/services/notification_service.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:showcaseview/showcaseview.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

/// 기기에 적히는 이름 — 코드의 상수를 가져다 쓰지 않고 따로 적는다(nudge_setting_test.dart와 같다).
const _storedKey = 'todo_nudge_enabled';

const _nudgeTitle = '잠깐, 하고 있어? 👀';

String get _todayKey {
  final n = DateTime.now();
  return '${n.year}-${n.month.toString().padLeft(2, '0')}-${n.day.toString().padLeft(2, '0')}';
}

/// PostgREST 노릇. 오늘의 할 일을 들고 있다가 투두 화면이 여는 두 읽기와 완료 체크에 답한다.
class _FakeServer {
  final todos = <Map<String, dynamic>>[];
  final unexpected = <String>[];
  int todoReads = 0;
  int recordReads = 0;

  void clear() {
    todos.clear();
    unexpected.clear();
    todoReads = 0;
    recordReads = 0;
  }

  void addTodayTodo(String text) => todos.add({
        'id': 1000 + todos.length,
        'text': text,
        'date': _todayKey,
        'done': 0,
        'created_at': 1000 + todos.length,
        'order_index': todos.length,
        'start_time': null,
        'end_time': null,
      });

  Future<http.Response> serve(http.Request request) async {
    // 응답에 요청을 달아 준다 — Supabase 클라이언트가 응답을 풀 때 요청을 본다.
    http.Response json(Object body, [int status = 200]) => http.Response.bytes(
          utf8.encode(jsonEncode(body)),
          status,
          request: request,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
    final path = request.url.path;
    final select = request.url.queryParameters['select'] ?? '';

    if (request.method == 'GET' && path == '/rest/v1/noting_todos') {
      // ① 화면을 열 때 — 할 일 전부
      if (select == '*') {
        todoReads++;
        return json(todos);
      }
      // ② 오늘의 시간 기록 — 없다(도는 타이머도 없다)
      if (select == 'id,noting_time_records(*)') {
        recordReads++;
        return json([
          for (final t in todos) {'id': t['id'], 'noting_time_records': []},
        ]);
      }
      // 그 밖의 읽기(하루 끝 카드를 켠 빌드의 지난 기록 읽기 등) — 빈 답
      return json([]);
    }
    // 완료 체크
    if (request.method == 'PATCH' && path == '/rest/v1/noting_todos') {
      final id = int.parse(
          request.url.queryParameters['id']!.substring('eq.'.length));
      final patch = jsonDecode(request.body) as Map<String, dynamic>;
      todos.firstWhere((t) => t['id'] == id).addAll(patch);
      return http.Response('', 204, request: request);
    }
    unexpected.add('${request.method} ${request.url}');
    return json({'message': 'unexpected'}, 500);
  }
}

final _server = _FakeServer();

/// 알림 플러그인 대역 — 예약하라는 요청을 적어 두기만 한다. **알림은 나가지 않는다.**
class _FakePhone extends AndroidFlutterLocalNotificationsPlugin {
  /// 예약 요청 — (ID, 제목), 받은 순서대로.
  final scheduleRequests = <(int, String?)>[];
  final cancelled = <int>[];
  int shows = 0;
  int cancelAllCalls = 0;

  @override
  Future<void> cancel(int id, {String? tag}) async => cancelled.add(id);

  // 여기서 부르지 않는 호출도 받아 둔다 — 안 받으면 진짜 기기 채널로 가서 답이 오지 않고,
  // 테스트가 실패하는 대신 멈춰 선다.
  @override
  Future<void> cancelAll() async => cancelAllCalls++;

  @override
  Future<List<PendingNotificationRequest>> pendingNotificationRequests() async =>
      const [];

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
  }) async =>
      scheduleRequests.add((id, title));

  @override
  Future<void> show(
    int id,
    String? title,
    String? body, {
    AndroidNotificationDetails? notificationDetails,
    String? payload,
  }) async =>
      shows++;
}

class _FakePathProvider extends PathProviderPlatform {
  @override
  Future<String?> getTemporaryPath() async => '/tmp';

  /// 투두 화면의 사용법 말풍선(coach_mark.dart)이 google_fonts로 글꼴을 고르고, 그 패키지가
  /// 글꼴 파일을 찾으러 이 폴더를 묻는다. 답하면 내려받기까지 가서 실패하고, 그 오류가 테스트를
  /// 깨뜨린다 — 끝나지 않게 둔다(share_prompt_test.dart와 같다).
  @override
  Future<String?> getApplicationSupportPath() => Completer<String?>().future;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final service = NotificationService.instance;
  late _FakePhone phone;
  late FlutterLocalNotificationsPlatform realNotifications;
  late PathProviderPlatform realPathProvider;

  /// 앱을 켠 것처럼 — 기기에 [stored]가 저장된 상태에서 `main()`이 하는 대로 설정을 읽는다.
  Future<void> boot([Map<String, Object> stored = const {}]) async {
    // 사용법 말풍선은 이미 본 기기 — 안 그러면 투두 화면이 켜지자마자 말풍선을 띄운다.
    SharedPreferences.setMockInitialValues(
        {'todo_coachmark_done': true, ...stored});
    await service.loadNudgeSetting();
  }

  setUpAll(() async {
    tzdata.initializeTimeZones();
    // 지금이 낮 12시대가 되는 시간대(UTC에서 몇 시간 떨어졌는지만 정한 것) — 90분 뒤가 늘 9시~22시다.
    final hoursFromUtc = 12 - DateTime.now().toUtc().hour; // -11..12
    tz.setLocalLocation(tz.Location('test/noon', [], [], [
      tz.TimeZone(hoursFromUtc * Duration.millisecondsPerHour,
          isDst: false, abbreviation: 'NOON'),
    ]));
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'https://example.supabase.co',
      publishableKey: 'test-key',
      httpClient: MockClient(_server.serve),
      authOptions: const FlutterAuthClientOptions(
        localStorage: EmptyLocalStorage(),
        detectSessionInUri: false,
        autoRefreshToken: false,
      ),
    );
  });
  tearDownAll(() => Supabase.instance.dispose());

  setUp(() {
    expect(defaultTargetPlatform, TargetPlatform.android);
    _server.clear();
    // 오늘 할 일 둘 — 하나를 완료해도 하나가 남는다(남은 할 일이 있어야 nudge 조건이 맞는다).
    _server.addTodayTodo('보고서 쓰기');
    _server.addTodayTodo('운동');

    realPathProvider = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _FakePathProvider();

    // 플러그인은 처음 만들어질 때 플랫폼 구현을 자기 것으로 덮어쓴다. 먼저 만들어 두고
    // 그 뒤에 가짜를 끼운다.
    FlutterLocalNotificationsPlugin();
    realNotifications = FlutterLocalNotificationsPlatform.instance;
    phone = _FakePhone();
    FlutterLocalNotificationsPlatform.instance = phone;
  });

  tearDown(() {
    PathProviderPlatform.instance = realPathProvider;
    FlutterLocalNotificationsPlatform.instance = realNotifications;
  });

  /// 화면이 서버 읽기 · 기기 저장소 읽기를 마칠 때까지 프레임을 넘긴다.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  /// 진짜 투두 화면을 새로 띄운다(앱에서처럼 사용법 말풍선 틀 안에).
  Future<void> openTodoScreen(WidgetTester tester) async {
    // 테스트 글꼴은 글자마다 정사각형이라 실제보다 넓다 — 날짜 줄이 넘치지 않게 넓은 폰으로 본다.
    tester.view.physicalSize = const Size(1440, 2700);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      key: UniqueKey(),
      theme: ThemeData(useMaterial3: true),
      // 앱(home_screen.dart)이 쓰는 것과 같은 틀이어야 투두 화면이 앱에서처럼 뜬다.
      // ignore: deprecated_member_use
      home: ShowCaseWidget(
        builder: (_) => const Scaffold(body: SafeArea(child: TodoScreen())),
      ),
    ));
    await settle(tester);
  }

  /// 할 일 줄의 동그란 체크 칸 — 누르면 완료가 바뀐다. 위에서부터 차례로.
  /// 맨 아래 '새 할 일' 줄에도 같은 모양의 빈 동그라미가 있지만 그쪽은 누르는 곳이 아니라
  /// (GestureDetector가 없다) 여기에 안 걸린다.
  bool isCheckCircle(Widget? w) =>
      w is AnimatedContainer &&
      w.constraints == const BoxConstraints.tightFor(width: 22, height: 22);
  final checkCircles = find.byWidgetPredicate(
      (w) => w is GestureDetector && isCheckCircle(w.child));

  /// 화면이 nudge를 예약할 조건이 다 맞는 상태까지 왔는지 — 오늘 목록을 다 읽었고, 남은 할 일이
  /// 있고, 도는 타이머가 없다. 이게 아니면 아래 "0건"은 아무것도 말해 주지 않는다.
  void expectReadyToNudge() {
    expect(_server.todoReads, greaterThanOrEqualTo(1), reason: '할 일을 안 읽었다');
    expect(_server.recordReads, greaterThanOrEqualTo(1), reason: '오늘의 시간 기록을 안 읽었다');
    expect(_server.unexpected, isEmpty);
    expect(checkCircles, findsNWidgets(2), reason: '오늘 할 일 둘이 화면에 없다');
    expect(_server.todos.where((t) => t['done'] == 0), isNotEmpty);
    expect(phone.shows, 0, reason: '진행 중 배너가 떴다 — 도는 타이머가 있으면 nudge는 원래 안 건다');
    expect(phone.cancelAllCalls, 0,
        reason: '알림을 통째로 지웠다 — 자정 플래너 예약 · 진행 중 배너가 같이 사라진다');
  }

  List<(int, String?)> nudgeRequests() =>
      [for (final r in phone.scheduleRequests) if (r.$2 == _nudgeTitle) r];

  group('새로 깐 앱(저장된 값 없음) — 투두 화면이 nudge를 한 건도 예약하지 않는다', () {
    testWidgets('오늘 할 일이 남아 있고 재고 있지 않은 채로 화면을 열어도 0건', (tester) async {
      await boot();
      await openTodoScreen(tester);

      expectReadyToNudge();
      expect(service.nudgeEnabled, isFalse);
      expect(phone.scheduleRequests, isEmpty, reason: '기본 상태에서 알림이 예약됐다');
    });

    testWidgets('할 일 하나를 완료해도 0건', (tester) async {
      await boot();
      await openTodoScreen(tester);
      expectReadyToNudge();

      await tester.tap(checkCircles.first);
      await settle(tester);

      expect(_server.todos.map((t) => t['done']), [1, 0],
          reason: '완료 체크가 서버까지 안 갔다 — 아래 0건이 헛돈다');
      expect(_server.unexpected, isEmpty);
      expect(phone.scheduleRequests, isEmpty, reason: '기본 상태에서 알림이 예약됐다');
    });
  });

  group('대조군 — 설정에서 켜 둔 기기에서는 같은 화면 · 같은 조작이 예약한다', () {
    testWidgets('화면을 열면 nudge 1건', (tester) async {
      await boot({_storedKey: true});
      await openTodoScreen(tester);

      expectReadyToNudge();
      expect(service.nudgeEnabled, isTrue);
      expect(nudgeRequests(), hasLength(1));
      expect(phone.scheduleRequests, hasLength(1), reason: 'nudge 말고 다른 것이 예약됐다');
    });

    testWidgets('할 일 하나를 완료하면 1건 더 — 같은 ID로 다시 건다(90분을 지금부터 다시 센다)', (tester) async {
      await boot({_storedKey: true});
      await openTodoScreen(tester);
      expectReadyToNudge();

      await tester.tap(checkCircles.first);
      await settle(tester);

      expect(_server.todos.map((t) => t['done']), [1, 0]);
      expect(nudgeRequests(), hasLength(2));
      expect(nudgeRequests().map((r) => r.$1).toSet(), hasLength(1));
    });
  });
}
