// 하루 끝 "오늘 한 장" 카드(#99) — 값을 모으는 서비스, 카드, 그리고 진짜 투두 화면 · 플래너 화면.
//
// 규칙의 경계값(21시 · 120분 · 중앙값 절반)은 share_prompt_rule_test.dart가 순수 함수로 본다.
// 여기서는 그 규칙에 **맞는 값이 들어가는지**와 **화면에서 실제로 일어나는 일**을 본다:
//
//   1. 서비스 — 기기에 적어 둔 것(닫음 · 공유함 · 보였음)과 서버의 지난 기록으로 띄울지 정한다.
//   2. 계측 — `share_prompt_shown` · `_tapped` · `_dismissed`와 공유 이벤트의 `entry`,
//      하루 한 번, '사용 통계 보내기'를 끄면 0건.
//   3. 진짜 TodoScreen — 밤에 열면 카드가 뜨고, 닫으면 그날은 안 뜨고, [공유]는 오늘의
//      플래너 화면을 열어 그 화면의 공유 버튼과 같은 그림을 내보낸다.
//   4. 플래그가 꺼져 있으면 전부 0 — 카드도, 서버 읽기도, 기기에 적는 것도, 계측도.
//
// ⚠️ `kSharePromptEnabled`는 빌드 인자라 한 번 돌릴 때 한 값뿐이다. 그래서 두 번 돌린다:
//      flutter test test/share_prompt_test.dart                                   ← 꺼짐(기본)
//      flutter test --dart-define=NOTING_SHARE_PROMPT=true test/share_prompt_test.dart ← 켜짐
//    꺼짐에서는 '켜져 있을 때' 묶음이, 켜짐에서는 '꺼져 있으면 전부 0' 묶음이 건너뛰어진다.
//    CI(.github/workflows/ci.yml)가 둘 다 돌린다 — 손으로만 돌리는 쪽은 썩는다.
//
// ⚠️ 기대값(이벤트 이름 · 속성 이름 · 값 · 21시 · 120분)은 lib/의 상수를 가져다 쓰지 않고
//    여기에 따로 적는다.
//
// 가짜로 바꾼 것은 화면 밖 여섯이다 — 서버(가짜 HTTP 클라이언트가 PostgREST 노릇), 기기
// 저장소, PostHog 전송(debugSink), 알림 플러그인, 공유 창, 임시 폴더. 그리고 시각:
// 카드가 보는 시각만 `SharePromptService.debugNow`로 정해 준다. 투두 화면의 '오늘'은 진짜
// 시계를 읽으므로 날짜는 진짜 오늘을 쓰고 **시만** 바꾼다(자정을 걸쳐 돌리면 어긋날 수 있다).

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_local_notifications_platform_interface/flutter_local_notifications_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:noting/feature_flags.dart';
import 'package:noting/models/time_record.dart';
import 'package:noting/models/todo.dart';
import 'package:noting/screens/planner_screen.dart';
import 'package:noting/screens/share_prompt_card.dart';
import 'package:noting/screens/todo_screen.dart';
import 'package:noting/services/analytics_service.dart';
import 'package:noting/services/notification_service.dart';
import 'package:noting/services/share_prompt_service.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:share_plus_platform_interface/share_plus_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:shared_preferences_platform_interface/types.dart';
import 'package:showcaseview/showcaseview.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:timezone/data/latest.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

// ── 기대값 ───────────────────────────────────────────────────────────────────
const _cardTitle = '오늘 한 장이 완성됐어요';
const _shown = 'share_prompt_shown';
const _tapped = 'share_prompt_tapped';
const _dismissed = 'share_prompt_dismissed';

/// 카드가 꺼진 빌드가 기기에 적으면 안 되는 이름의 머리. 켜진 빌드가 적는 이름 셋은 전부
/// 이것으로 시작한다(아래 '기기에 적는 것은 날짜 셋' 테스트가 붙잡는다).
const _storedPrefix = 'share_prompt_';

// ── 날짜 · 시각 ──────────────────────────────────────────────────────────────
final DateTime _today = () {
  final n = DateTime.now();
  return DateTime(n.year, n.month, n.day);
}();

String _key(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

String get _todayKey => _key(_today);

/// 오늘의 [n]일 전 날짜.
DateTime _daysAgo(int n) => DateTime(_today.year, _today.month, _today.day - n);

/// 진짜 오늘의 [hour]시 [minute]분.
DateTime _tonight(int hour, [int minute = 0]) =>
    DateTime(_today.year, _today.month, _today.day, hour, minute);

String _hhmm(DateTime d) =>
    '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

/// 같은 주 안의 다른 날 — 주간 달력에서 누를 수 있는 날. 일요일(주의 첫 칸)이면 내일, 아니면 어제.
DateTime get _otherDayThisWeek =>
    _today.weekday == DateTime.sunday ? _daysAgo(-1) : _daysAgo(1);

// ── 서버 대역 ────────────────────────────────────────────────────────────────
/// PostgREST 노릇. 할 일과 시간 기록을 들고 있다가 투두 화면이 묻는 세 가지 읽기와
/// 타이머 정지(끝 시각 쓰기) · 할 일 삭제에 답한다. 그 밖의 요청은 [unexpected]에 적고 500.
class _FakeServer {
  final todos = <Map<String, dynamic>>[];
  final records = <Map<String, dynamic>>[];

  /// 직전 기록일 읽기가 온 횟수와 범위 — (from, before).
  final historyReads = <(String, String)>[];
  final unexpected = <String>[];
  bool failHistory = false;

  /// 주면 직전 기록일 읽기가 이것이 끝날 때까지 답하지 않는다 — 읽는 사이에 일어나는 일을 보려고.
  Completer<void>? historyGate;
  var _nextId = 1000;

  void clear() {
    todos.clear();
    records.clear();
    historyReads.clear();
    unexpected.clear();
    failHistory = false;
    historyGate = null;
  }

  int addTodo(String text, {DateTime? on, int? id}) {
    final todoId = id ?? _nextId++;
    todos.add({
      'id': todoId,
      'text': text,
      'date': _key(on ?? _today),
      'done': 0,
      'created_at': 1000 + todos.length,
      'order_index': todos.length,
      'start_time': null,
      'end_time': null,
    });
    return todoId;
  }

  int addRecord(int todoId, String start, String? end) {
    final id = _nextId++;
    records.add(
        {'id': id, 'todo_id': todoId, 'start_time': start, 'end_time': end});
    return id;
  }

  /// [on]에 [minutes]분짜리 기록 하나가 달린 할 일을 심는다(09:00부터).
  void addDay(DateTime on, int minutes, {String text = '근무'}) {
    final todoId = addTodo(text, on: on);
    final end = DateTime(2000, 1, 1, 9).add(Duration(minutes: minutes));
    addRecord(todoId, '09:00', _hhmm(end));
  }

  List<Map<String, dynamic>> _recordsOf(Object? todoId) =>
      [for (final r in records) if (r['todo_id'] == todoId) r];

  Future<http.Response> serve(http.Request request) async {
    // 응답에 요청을 달아 준다 — Supabase 클라이언트가 응답을 풀 때 요청을 본다.
    http.Response json(Object body, [int status = 200]) => http.Response.bytes(
          utf8.encode(jsonEncode(body)),
          status,
          request: request,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
    final path = request.url.path;
    final query = request.url.queryParametersAll;
    final select = request.url.queryParameters['select'] ?? '';
    String? filter(String column, String op) {
      for (final value in query[column] ?? const <String>[]) {
        if (value.startsWith('$op.')) return value.substring(op.length + 1);
      }
      return null;
    }

    if (request.method == 'GET' && path == '/rest/v1/noting_todos') {
      // ① 화면을 열 때 — 할 일 전부
      if (select == '*') return json(todos);
      // ② 날짜 하나의 시간 기록
      if (select == 'id,noting_time_records(*)') {
        final date = filter('date', 'eq');
        return json([
          for (final t in todos)
            if (t['date'] == date)
              {'id': t['id'], 'noting_time_records': _recordsOf(t['id'])},
        ]);
      }
      // ③ 직전 기록일 — 카드가 켜진 빌드만 묻는다
      if (select == 'date,noting_time_records(*)') {
        final from = filter('date', 'gte'), before = filter('date', 'lt');
        if (from != null && before != null) {
          historyReads.add((from, before));
          await historyGate?.future;
          if (failHistory) return json({'message': 'boom'}, 500);
          return json([
            for (final t in todos)
              if ((t['date'] as String).compareTo(from) >= 0 &&
                  (t['date'] as String).compareTo(before) < 0)
                {'date': t['date'], 'noting_time_records': _recordsOf(t['id'])},
          ]);
        }
      }
    }
    // ⏹ 타이머 정지 — 끝 시각을 쓴다
    if (request.method == 'PATCH' && path == '/rest/v1/noting_time_records') {
      final id = int.parse(filter('id', 'eq')!);
      final patch = jsonDecode(request.body) as Map<String, dynamic>;
      records.firstWhere((r) => r['id'] == id).addAll(patch);
      return http.Response('', 204, request: request);
    }
    // 할 일 삭제 — 시간 기록도 같이 사라진다(ON DELETE CASCADE)
    if (request.method == 'DELETE' && path == '/rest/v1/noting_todos') {
      final id = int.parse(filter('id', 'eq')!);
      todos.removeWhere((t) => t['id'] == id);
      records.removeWhere((r) => r['todo_id'] == id);
      return http.Response('', 204, request: request);
    }
    unexpected.add('${request.method} ${request.url}');
    return json({'message': 'unexpected'}, 500);
  }
}

final _server = _FakeServer();

// ── 알림 · 공유 창 · 임시 폴더 · 저장소 대역 ─────────────────────────────────
/// 알림 플러그인 대역 — 받아만 두고 아무것도 띄우지 않는다(투두 화면이 nudge · 배너를 부른다).
class _SilentPhone extends AndroidFlutterLocalNotificationsPlugin {
  @override
  Future<void> cancel(int id, {String? tag}) async {}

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
  }) async {}

  @override
  Future<void> show(
    int id,
    String? title,
    String? body, {
    AndroidNotificationDetails? notificationDetails,
    String? payload,
  }) async {}
}

class _FakeShare extends SharePlatform {
  ShareResult result =
      const ShareResult('com.example/.Share', ShareResultStatus.success);
  final shared = <List<XFile>>[];
  Completer<void> called = Completer<void>();

  @override
  Future<ShareResult> shareXFiles(
    List<XFile> files, {
    String? subject,
    String? text,
    Rect? sharePositionOrigin,
    List<String>? fileNameOverrides,
  }) async {
    shared.add(files);
    if (!called.isCompleted) called.complete();
    return result;
  }
}

class _FakePathProvider extends PathProviderPlatform {
  _FakePathProvider(this.tempPath);
  final String tempPath;

  @override
  Future<String?> getTemporaryPath() async => tempPath;

  /// 투두 화면의 사용법 말풍선(coach_mark.dart)이 google_fonts로 글꼴을 고르고, 그 패키지가
  /// 글꼴 파일을 찾으러 이 폴더를 묻는다. 답하면 내려받기까지 가서 실패하고, 그 오류가 테스트를
  /// 깨뜨린다 — 끝나지 않게 둔다(글꼴은 이 테스트가 보는 것이 아니다).
  @override
  Future<String?> getApplicationSupportPath() => Completer<String?>().future;
}

/// 쓰기가 실패하는 저장소. [throws]면 예외를, 아니면 false를 돌려준다.
class _FailingStore extends InMemorySharedPreferencesStore {
  _FailingStore({required this.throws}) : super.empty();
  final bool throws;

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    if (throws) throw StateError('디스크가 꽉 찼다');
    return false;
  }
}

/// 읽기부터 실패하는 저장소 — `SharedPreferences.getInstance()`가 던진다.
class _UnreadableStore extends InMemorySharedPreferencesStore {
  _UnreadableStore() : super.empty();

  @override
  Future<Map<String, Object>> getAll() async =>
      throw StateError('저장소를 못 연다');

  @override
  Future<Map<String, Object>> getAllWithParameters(
          GetAllParameters parameters) async =>
      throw StateError('저장소를 못 연다');
}

// ── 서비스에 넘기는 값 ───────────────────────────────────────────────────────
/// 오늘의 시간 기록 — 09:00부터 [minutes]분짜리 하나.
List<TimeRecord> _todayRecords(int minutes) => [
      TimeRecord(
          todoId: 1,
          startTime: '09:00',
          endTime: _hhmm(DateTime(2000, 1, 1, 9).add(Duration(minutes: minutes)))),
    ];

/// 직전 기록일 읽기 대역. 무엇을 물었는지 적어 두고 [days](날짜 → 분)를 돌려준다.
class _History {
  _History([this.days = const {}]);
  final Map<String, int> days;
  final reads = <(String, String)>[];
  Object? error;

  Future<Map<String, List<TimeRecord>>> read(String from, String before) async {
    reads.add((from, before));
    if (error != null) throw error!;
    return {
      for (final e in days.entries)
        if (e.key.compareTo(from) >= 0 && e.key.compareTo(before) < 0)
          e.key: [
            TimeRecord(
                todoId: 1,
                startTime: '00:00',
                endTime: _hhmm(
                    DateTime(2000, 1, 1).add(Duration(minutes: e.value)))),
          ],
    };
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _FakeShare share;
  late Directory tempDir;
  late SharePlatform realShare;
  late PathProviderPlatform realPathProvider;
  late FlutterLocalNotificationsPlatform realNotifications;
  late SharedPreferencesStorePlatform realStore;
  // [이벤트 이름, 속성] — 받은 순서대로.
  final events = <List<Object>>[];

  /// 카드와 공유에 관한 이벤트만(투두 화면은 time_recorded 등도 보낸다).
  List<List<Object>> shareEvents() => [
        for (final e in events)
          if ((e[0] as String).startsWith('share_prompt_') ||
              (e[0] as String).startsWith('planner_'))
            e,
      ];

  Map<String, Object> props(String trigger, int hour, int minutes) =>
      {'trigger': trigger, 'local_hour': hour, 'recorded_minutes': minutes};

  setUpAll(() async {
    tzdata.initializeTimeZones();
    tz.setLocalLocation(tz.getLocation('UTC'));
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

  setUp(() async {
    _server.clear();
    realStore = SharedPreferencesStorePlatform.instance;
    // 사용법 말풍선은 이미 본 기기 — 안 그러면 투두 화면이 켜지자마자 말풍선을 띄운다.
    SharedPreferences.setMockInitialValues({'todo_coachmark_done': true});
    await AnalyticsService.initialize();
    events.clear();
    AnalyticsService.debugSink = (event, props) => events.add([event, props]);
    SharePromptService.debugForgetMemory();
    SharePromptService.debugNow = () => _tonight(22, 10);

    realShare = SharePlatform.instance;
    realPathProvider = PathProviderPlatform.instance;
    share = _FakeShare();
    SharePlatform.instance = share;
    tempDir = Directory.systemTemp.createTempSync('noting_share_prompt_test_');
    PathProviderPlatform.instance = _FakePathProvider(tempDir.path);

    // 플러그인은 처음 만들어질 때 플랫폼 구현을 자기 것으로 덮어쓴다. 먼저 만들어 두고
    // (NotificationService도 그때 만든다) 그 뒤에 가짜를 끼운다.
    FlutterLocalNotificationsPlugin();
    NotificationService.instance;
    realNotifications = FlutterLocalNotificationsPlatform.instance;
    FlutterLocalNotificationsPlatform.instance = _SilentPhone();
  });

  tearDown(() {
    AnalyticsService.debugSink = null;
    SharePromptService.debugNow = null;
    SharePromptService.debugForgetMemory();
    SharePlatform.instance = realShare;
    PathProviderPlatform.instance = realPathProvider;
    FlutterLocalNotificationsPlatform.instance = realNotifications;
    SharedPreferencesStorePlatform.instance = realStore;
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  /// 기기에 적힌 이름 가운데 카드가 적은 것.
  Future<Set<String>> storedByCard() async {
    final prefs = await SharedPreferences.getInstance();
    return {
      for (final k in prefs.getKeys())
        if (k.startsWith(_storedPrefix)) k,
    };
  }

  /// 앱을 껐다 켠 것 — 메모리의 값은 사라지고 기기에 적은 것만 남는다.
  void restartApp() => SharePromptService.debugForgetMemory();

  // ── 화면 띄우기 ────────────────────────────────────────────────────────────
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
      key: UniqueKey(), // 앞 화면의 상태를 이어받지 않는다 — 새로 켠 화면
      theme: ThemeData(useMaterial3: true),
      // 앱(home_screen.dart)이 쓰는 것과 같은 틀이어야 투두 화면이 앱에서처럼 뜬다.
      // ignore: deprecated_member_use
      home: ShowCaseWidget(
        builder: (_) => const Scaffold(body: SafeArea(child: TodoScreen())),
      ),
    ));
    await settle(tester);
  }

  /// 켜 둔 앱으로 돌아온 것.
  Future<void> resumeApp(WidgetTester tester) async {
    // 기기가 실제로 지나는 순서대로 — 건너뛰면 프레임워크의 다른 관찰자가 assert로 막는다.
    for (final state in const [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await settle(tester);
  }

  /// 주간 달력에서 [d]의 날짜 칸. 화면의 다른 숫자와 헷갈리지 않게 달력 안에서만 찾는다.
  Finder dayCell(DateTime d) => find.descendant(
      of: find.byType(PageView), matching: find.text('${d.day}'));

  final card = find.text(_cardTitle);
  final cardShare = find.widgetWithText(FilledButton, '공유');
  final cardClose = find.widgetWithText(TextButton, '닫기');
  final plannerOriginalButton = find.byTooltip('공유');
  final plannerStoryButton = find.byTooltip('스토리용으로 공유');

  /// 공유 창이 뜰 때까지 [act] 뒤로 프레임을 넘긴다. 그림 찍기 · PNG 변환 · 파일 쓰기가 진짜
  /// 비동기라 runAsync 안에서 해야 진행된다(planner_share_tracking_test.dart `tapShare` 참고).
  /// 공유 창에 넘어간 파일의 바이트를 돌려준다.
  Future<List<int>> untilShared(
      WidgetTester tester, Future<void> Function() act) async {
    final before = share.shared.length;
    await tester.runAsync(() async {
      share.called = Completer<void>();
      await act();
      // 플래너 화면이 넘어오는 동안(300ms)은 프레임이 지나가야 한다.
      for (var i = 0; i < 40 && !share.called.isCompleted; i++) {
        await tester.pump(const Duration(milliseconds: 50));
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      await share.called.future.timeout(const Duration(seconds: 30));
      await Future<void>.delayed(Duration.zero);
    });
    await tester.pump();
    expect(share.shared, hasLength(before + 1), reason: '공유 창이 한 번 떴다');
    return File(share.shared.last.single.path).readAsBytesSync();
  }

  /// 플래너 화면에서 뒤로.
  Future<void> leavePlanner(WidgetTester tester) async {
    await tester.tap(find.byIcon(Icons.arrow_back_ios_new));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await settle(tester);
  }

  final ymd = _todayKey.replaceAll('-', '');

  /// 카드의 [공유]가 띄우는 형식 — 스토리용이 켜진 빌드면 스토리용, 아니면 원본.
  const cardFormat = kStoryShareEnabled ? 'story' : 'original';
  final cardFile = kStoryShareEnabled
      ? 'planner_${ymd}_story.png'
      : 'planner_$ymd.png';

  // ══════════════════════════════════════════════════════════════════════════
  // 0. 기본값
  // ══════════════════════════════════════════════════════════════════════════
  test('따로 켜지 않았으면 카드는 꺼져 있다 (기본값)', () {
    // 켜는 것은 결정이다(lib/feature_flags.dart · CLAUDE.md 절대 규칙 4). 조용히 켜지면 실기기
    // 확인 전의 카드가 사용자에게 나간다 — 기본값만은 여기서 붙잡아 둔다.
    if (const bool.hasEnvironment('NOTING_SHARE_PROMPT')) return;
    expect(kSharePromptEnabled, isFalse);
  });

  // ══════════════════════════════════════════════════════════════════════════
  // 1. 서비스 — 켜져 있을 때
  // ══════════════════════════════════════════════════════════════════════════
  group('켜져 있을 때 — 띄울지 정하기', skip: !kSharePromptEnabled, () {
    Future<SharePromptOffer?> evaluate({
      int minutes = 180,
      _History? history,
      SharePromptTrigger trigger = SharePromptTrigger.eveningOpen,
    }) =>
        SharePromptService.evaluate(
          trigger: trigger,
          todayRecords: _todayRecords(minutes),
          readRecordsBetween: (history ?? _History()).read,
        );

    test('밤 22시, 기록 3시간, 닫은 적 · 공유한 적 없음 → 띄운다', () async {
      final offer = await evaluate(trigger: SharePromptTrigger.timerStop);

      expect(offer, isNotNull);
      expect(offer!.dayKey, _todayKey);
      expect(offer.trigger, SharePromptTrigger.timerStop);
      expect(offer.localHour, 22);
      expect(offer.recordedMinutes, 180);
    });

    test('20:59에는 안 띄우고 서버도 읽지 않는다, 21:00에는 띄운다', () async {
      final history = _History();
      SharePromptService.debugNow = () => _tonight(20, 59);
      expect(await evaluate(history: history), isNull);
      expect(history.reads, isEmpty, reason: '시각에서 걸리면 서버까지 가지 않는다');

      SharePromptService.debugNow = () => _tonight(21, 0);
      final offer = await evaluate(history: history);
      expect(offer?.localHour, 21);
      expect(history.reads, hasLength(1));
    });

    test('기록 119분이면 안 띄우고 서버도 읽지 않는다, 120분이면 띄운다', () async {
      final history = _History();
      expect(await evaluate(minutes: 119, history: history), isNull);
      expect(history.reads, isEmpty);

      final offer = await evaluate(minutes: 120, history: history);
      expect(offer?.recordedMinutes, 120);
    });

    test('직전 기록일은 오늘의 28일 전부터 오늘 전까지를 한 번 읽는다', () async {
      final history = _History();
      await evaluate(history: history);

      expect(history.reads, [(_key(_daysAgo(28)), _todayKey)]);
    });

    test('평소(직전 기록일의 중앙값)의 절반이 안 되는 날에는 띄우지 않는다', () async {
      // 지난 7일 내내 10시간 — 오늘 3시간은 절반(5시간)에 못 미친다.
      final busyWeek = _History(
          {for (var d = 1; d <= 7; d++) _key(_daysAgo(d)): 600});
      expect(await evaluate(minutes: 180, history: busyWeek), isNull);
      expect(await evaluate(minutes: 299, history: busyWeek), isNull);
      expect((await evaluate(minutes: 300, history: busyWeek))?.recordedMinutes,
          300);
    });

    test('견주는 것은 가장 가까운 기록일 7개뿐이다 — 그보다 앞의 긴 날들은 보지 않는다', () async {
      // 최근 7개 기록일은 3시간씩, 그 앞의 열흘은 20시간씩. 전부 넣으면 중앙값이 20시간이 된다.
      final history = _History({
        for (var d = 1; d <= 7; d++) _key(_daysAgo(d)): 180,
        for (var d = 8; d <= 17; d++) _key(_daysAgo(d)): 1200,
      });
      expect(await evaluate(minutes: 180, history: history), isNotNull);
    });

    test('기록 없이 지나간 날은 기록일로 세지 않는다', () async {
      // 어제 · 그제는 비었고 그 앞의 하루가 10시간 — 견줄 평소는 그 하루다.
      final history = _History({_key(_daysAgo(3)): 600});
      expect(await evaluate(minutes: 180, history: history), isNull);
      expect(await evaluate(minutes: 300, history: history), isNotNull);
    });

    test('서버를 못 읽으면 던진다 — 부르는 쪽(투두 화면)이 삼키고 안 띄운다', () async {
      final broken = _History()..error = StateError('offline');
      await expectLater(evaluate(history: broken), throwsStateError);
    });

    test('닫은 날에는 다시 띄우지 않는다 — 이 실행에서도, 앱을 다시 켜도. 다음 날은 다시 띄운다',
        () async {
      final offer = (await evaluate())!;
      await SharePromptService.noteDismissed(offer);

      final history = _History();
      expect(await evaluate(history: history), isNull);
      restartApp();
      expect(await evaluate(history: history), isNull);
      expect(history.reads, isEmpty, reason: '닫은 날은 서버까지 가지 않는다');

      // 다음 날 밤
      SharePromptService.debugNow = () => _tonight(22, 10).add(
          const Duration(days: 1));
      final next = await evaluate(history: history);
      expect(next?.dayKey, _key(_daysAgo(-1)));
    });

    test('[공유]를 누른 날에도 다시 띄우지 않는다', () async {
      final offer = (await evaluate())!;
      await SharePromptService.noteTapped(offer);

      expect(await evaluate(), isNull);
      restartApp();
      expect(await evaluate(), isNull);
    });

    test('오늘의 플래너를 공유한 날에는 띄우지 않는다 — 앱을 다시 켜도', () async {
      await SharePromptService.notePlannerShared(
          ShareResultStatus.success, _today);

      expect(SharePromptService.sharedInThisRun(_todayKey), isTrue);
      expect(await evaluate(), isNull);
      restartApp();
      expect(SharePromptService.sharedInThisRun(_todayKey), isFalse,
          reason: '이 실행에서 공유한 것이 아니다');
      expect(await evaluate(), isNull, reason: '기기에 적어 둔 것으로 안다');
    });

    test('공유 창을 닫았거나 결과를 모르면 공유한 것으로 치지 않는다', () async {
      await SharePromptService.notePlannerShared(
          ShareResultStatus.dismissed, _today);
      await SharePromptService.notePlannerShared(
          ShareResultStatus.unavailable, _today);

      expect(SharePromptService.sharedInThisRun(_todayKey), isFalse);
      expect(await evaluate(), isNotNull);
      expect(await storedByCard(), isEmpty);
    });

    test('지난 날 · 다른 날의 플래너를 공유한 것은 오늘 공유한 것이 아니다', () async {
      await SharePromptService.notePlannerShared(
          ShareResultStatus.success, _daysAgo(1));
      await SharePromptService.notePlannerShared(
          ShareResultStatus.success, _daysAgo(-1));

      expect(SharePromptService.sharedInThisRun(_todayKey), isFalse);
      expect(await evaluate(), isNotNull);
    });

    test('어제 닫았거나 어제 공유한 것은 오늘과 무관하다', () async {
      SharePromptService.debugNow =
          () => _tonight(22, 10).subtract(const Duration(days: 1));
      final yesterday = (await evaluate())!;
      await SharePromptService.noteDismissed(yesterday);
      await SharePromptService.notePlannerShared(
          ShareResultStatus.success, _daysAgo(1));

      SharePromptService.debugNow = () => _tonight(22, 10);
      restartApp();
      expect((await evaluate())?.dayKey, _todayKey);
    });

    for (final throws in [false, true]) {
      test('닫았다고 기기에 못 적어도(${throws ? '예외' : 'false'}) 이 실행에서는 다시 안 띄운다',
          () async {
        final offer = (await evaluate())!;
        SharedPreferencesStorePlatform.instance = _FailingStore(throws: throws);
        SharedPreferences.resetStatic();

        await SharePromptService.noteDismissed(offer);
        await SharePromptService.notePlannerShared(
            ShareResultStatus.dismissed, _today);

        // 저장소에는 정말 안 남았다. shared_preferences는 쓰기 전에 자기 메모리에 먼저 넣어 두므로
        // 그것도 비우고(저장소에서 다시 읽기) 본다 — 남는 것은 이 서비스가 메모리에 둔 날짜뿐이다.
        final prefs = await SharedPreferences.getInstance();
        await prefs.reload();
        expect(prefs.getKeys(), isEmpty);

        final history = _History();
        expect(await evaluate(history: history), isNull);
        expect(history.reads, isEmpty, reason: '닫은 날에는 서버까지 가지 않는다');
        expect(events.map((e) => e[0]), [_dismissed],
            reason: '적지 못해도 이벤트는 나간다');
      });
    }

    test('기기 저장소를 열지 못하면 던진다 — 닫았는지 모르는 채로 띄우지 않는다', () async {
      SharedPreferencesStorePlatform.instance = _UnreadableStore();
      SharedPreferences.resetStatic();
      final history = _History();

      await expectLater(evaluate(history: history), throwsStateError);
      expect(history.reads, isEmpty);
    });

    test('기기 저장소를 열지 못해도 닫기 · 공유 기록은 던지지 않고, 이벤트는 나간다', () async {
      final offer = (await evaluate())!;
      SharedPreferencesStorePlatform.instance = _UnreadableStore();
      SharedPreferences.resetStatic();

      await SharePromptService.noteDismissed(offer);
      await SharePromptService.notePlannerShared(
          ShareResultStatus.success, _today);

      expect(events.map((e) => e[0]), [_dismissed]);
      expect(SharePromptService.sharedInThisRun(_todayKey), isTrue);
    });

    test('기기에 적는 것은 날짜 셋뿐이다 — 이름은 share_prompt_로 시작한다', () async {
      final offer = (await evaluate())!;
      await SharePromptService.noteShown(offer);
      await SharePromptService.noteDismissed(offer);
      await SharePromptService.notePlannerShared(
          ShareResultStatus.success, _today);

      final prefs = await SharedPreferences.getInstance();
      final stored = await storedByCard();
      expect(stored, hasLength(3));
      for (final name in stored) {
        expect(prefs.getString(name), _todayKey, reason: name);
      }
    });
  });

  // ══════════════════════════════════════════════════════════════════════════
  // 2. 계측 — 켜져 있을 때
  // ══════════════════════════════════════════════════════════════════════════
  group('켜져 있을 때 — 계측', skip: !kSharePromptEnabled, () {
    SharePromptOffer offerAt(DateTime now,
            {SharePromptTrigger trigger = SharePromptTrigger.timerStop,
            int minutes = 245}) =>
        SharePromptOffer(
            dayKey: _key(now),
            trigger: trigger,
            localHour: now.hour,
            recordedMinutes: minutes);

    test('세 이벤트는 카드가 만들어진 때의 trigger · local_hour · recorded_minutes를 싣는다',
        () async {
      final offer = offerAt(_tonight(21, 40));
      await SharePromptService.noteShown(offer);
      await SharePromptService.noteTapped(offer);
      final evening = offerAt(_tonight(23, 5).add(const Duration(days: 1)),
          trigger: SharePromptTrigger.eveningOpen, minutes: 600);
      await SharePromptService.noteShown(evening);
      await SharePromptService.noteDismissed(evening);

      expect(events, [
        [_shown, props('timer_stop', 21, 245)],
        [_tapped, props('timer_stop', 21, 245)],
        [_shown, props('evening_open', 23, 600)],
        [_dismissed, props('evening_open', 23, 600)],
      ]);
    });

    test('shown은 하루에 한 번 — 같은 날 다시 보여도, 앱을 다시 켜도 다시 세지 않는다', () async {
      final offer = offerAt(_tonight(21, 40));
      await SharePromptService.noteShown(offer);
      await SharePromptService.noteShown(offer);
      restartApp();
      // 다시 켠 뒤의 카드는 다른 값으로 만들어질 수 있다 — 그래도 같은 날이면 세지 않는다.
      await SharePromptService.noteShown(offerAt(_tonight(23, 30),
          trigger: SharePromptTrigger.eveningOpen, minutes: 400));

      expect(events, [
        [_shown, props('timer_stop', 21, 245)],
      ]);
    });

    for (final throws in [false, true]) {
      test('보였다고 기기에 못 적어도(${throws ? '예외' : 'false'}) 이 실행에서는 한 번만 센다',
          () async {
        SharedPreferencesStorePlatform.instance = _FailingStore(throws: throws);
        SharedPreferences.resetStatic();
        final offer = offerAt(_tonight(21, 40));

        await SharePromptService.noteShown(offer);
        await SharePromptService.noteShown(offer);

        expect(events, [
          [_shown, props('timer_stop', 21, 245)],
        ]);
      });
    }

    test('기기 저장소를 열지 못해도 shown은 이 실행에서 한 번만 센다', () async {
      // 저장소가 살아 있으면 SharedPreferences가 방금 적은 값을 스스로 기억해서 두 번째를 막는다.
      // 저장소를 아예 못 열 때는 서비스가 메모리에 둔 날짜만이 두 번째를 막는다.
      SharedPreferencesStorePlatform.instance = _UnreadableStore();
      SharedPreferences.resetStatic();
      final offer = offerAt(_tonight(21, 40));

      await SharePromptService.noteShown(offer);
      await SharePromptService.noteShown(offer);
      await SharePromptService.noteShown(offer);

      expect(events, [
        [_shown, props('timer_stop', 21, 245)],
      ]);
    });

    test('다음 날에는 shown을 다시 센다', () async {
      await SharePromptService.noteShown(offerAt(_tonight(21, 40)));
      restartApp();
      await SharePromptService.noteShown(
          offerAt(_tonight(21, 40).add(const Duration(days: 1))));

      expect(events.map((e) => e[0]), [_shown, _shown]);
    });

    test("'사용 통계 보내기'를 끄면 세 이벤트 모두 0건 — 닫은 것은 그대로 기억한다", () async {
      addTearDown(() => AnalyticsService.setUsageStatsEnabled(true));
      final offer = offerAt(_tonight(22, 10));

      // 대조군 — 켜져 있으면 같은 호출에서 나간다. 이게 0이면 아래 0건은 증명이 아니다.
      await SharePromptService.noteShown(offer);
      expect(events, hasLength(1));
      events.clear();
      restartApp();
      SharedPreferences.setMockInitialValues({});

      await AnalyticsService.setUsageStatsEnabled(false);
      await SharePromptService.noteShown(offer);
      await SharePromptService.noteTapped(offer);
      await SharePromptService.noteDismissed(offer);
      expect(events, isEmpty, reason: '꺼져 있는데 이벤트가 나갔다');

      // 계측만 꺼진 것이다 — 카드는 닫은 것을 기억하고 그날 다시 뜨지 않는다.
      restartApp();
      expect(
          await SharePromptService.evaluate(
              trigger: SharePromptTrigger.eveningOpen,
              todayRecords: _todayRecords(180),
              readRecordsBetween: _History().read),
          isNull);
    });
  });

  // ══════════════════════════════════════════════════════════════════════════
  // 3. 카드 — 플래그와 무관하게 위젯만
  // ══════════════════════════════════════════════════════════════════════════
  group('카드', () {
    Future<void> pumpCard(WidgetTester tester,
        {int minutes = 320,
        VoidCallback? onShare,
        VoidCallback? onClose,
        Size size = const Size(1080, 2340)}) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        theme: ThemeData(useMaterial3: true),
        home: Scaffold(
          body: Padding(
            // 투두 목록의 좌우 여백과 같다.
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: SharePromptCard(
              recordedMinutes: minutes,
              onShare: onShare ?? () {},
              onClose: onClose ?? () {},
            ),
          ),
        ),
      ));
    }

    testWidgets('문구 한 줄, 오늘 기록, [공유] [닫기]', (tester) async {
      await pumpCard(tester, minutes: 320);

      expect(card, findsOneWidget);
      expect(find.text('오늘 기록 5시간 20분'), findsOneWidget);
      expect(cardShare, findsOneWidget);
      expect(cardClose, findsOneWidget);
    });

    testWidgets('작은 카드다 — 높이가 넉넉한 자리에 놓여도 내용만큼만 차지한다', (tester) async {
      // 이 테스트는 화면 높이(780)가 통째로 주어지는 자리에 카드를 놓는다. 투두 목록 안에서는
      // 높이가 정해져 있지 않아 드러나지 않던 것 — 캡처(scripts/capture_share_prompt.sh)에서 봤다.
      await pumpCard(tester);

      final size = tester.getSize(find.byType(SharePromptCard));
      expect(size.width, 360 - 40, reason: '좌우 여백 20씩을 뺀 폭');
      expect(size.height, lessThan(110));
    });

    testWidgets('[공유]와 [닫기]는 각자의 일만 알린다', (tester) async {
      var shared = 0, closed = 0;
      await pumpCard(tester,
          onShare: () => shared++, onClose: () => closed++);

      await tester.tap(cardShare);
      expect((shared, closed), (1, 0));
      await tester.tap(cardClose);
      expect((shared, closed), (1, 1));
    });

    test('기록 시간 적는 법', () {
      expect(SharePromptCard.formatMinutes(120), '2시간');
      expect(SharePromptCard.formatMinutes(125), '2시간 5분');
      expect(SharePromptCard.formatMinutes(615), '10시간 15분');
      expect(SharePromptCard.formatMinutes(59), '59분');
      expect(SharePromptCard.formatMinutes(0), '0분');
    });

    testWidgets('좁은 폰(폭 320)에서도 넘치지 않는다', (tester) async {
      // 테스트 글꼴은 글자가 실제보다 넓다 — 여기서 안 넘치면 기기에서도 안 넘친다.
      await pumpCard(tester, minutes: 1439, size: const Size(960, 1800));

      expect(tester.takeException(), isNull);
      expect(card, findsOneWidget);
      expect(cardShare, findsOneWidget);
      expect(cardClose, findsOneWidget);
    });
  });

  // ══════════════════════════════════════════════════════════════════════════
  // 4. 진짜 투두 화면 — 켜져 있을 때
  // ══════════════════════════════════════════════════════════════════════════
  group('켜져 있을 때 — 투두 화면', skip: !kSharePromptEnabled, () {
    /// 오늘: '근무' 09:00~12:00(3시간), '헬스'(기록 없음).
    void seedThreeHourDay() {
      final work = _server.addTodo('근무');
      _server.addRecord(work, '09:00', '12:00');
      _server.addTodo('헬스');
    }

    testWidgets('밤에 열면 오늘 목록 위에 카드가 뜬다 — shown(evening_open)',
        (tester) async {
      seedThreeHourDay();
      await openTodoScreen(tester);

      expect(card, findsOneWidget);
      expect(find.text('오늘 기록 3시간'), findsOneWidget);
      // 카드는 목록 위에 놓인다 — 작게(할 일 두 줄이 그 아래에 그대로 보인다).
      expect(tester.getTopLeft(card).dy,
          lessThan(tester.getTopLeft(find.text('근무')).dy));
      expect(tester.getSize(find.byType(SharePromptCard)).height, lessThan(110));
      expect(find.text('헬스'), findsOneWidget);
      expect(shareEvents(), [
        [_shown, props('evening_open', 22, 180)],
      ]);
      expect(_server.historyReads, [(_key(_daysAgo(28)), _todayKey)]);
      expect(_server.unexpected, isEmpty);
    });

    testWidgets('21시 전에 열면 카드가 없고 서버에 더 묻지도 않는다', (tester) async {
      SharePromptService.debugNow = () => _tonight(20, 59);
      seedThreeHourDay();
      await openTodoScreen(tester);

      expect(find.text('근무'), findsOneWidget, reason: '화면은 떴다');
      expect(card, findsNothing);
      expect(shareEvents(), isEmpty);
      expect(_server.historyReads, isEmpty);
      expect(await storedByCard(), isEmpty);
    });

    testWidgets('기록이 2시간이 안 되는 날에는 카드가 없다', (tester) async {
      final work = _server.addTodo('근무');
      _server.addRecord(work, '09:00', '10:59'); // 119분
      await openTodoScreen(tester);

      expect(find.text('근무'), findsOneWidget);
      expect(card, findsNothing);
      expect(shareEvents(), isEmpty);
      expect(_server.historyReads, isEmpty);
    });

    testWidgets('평소의 절반이 안 되는 날에는 카드가 없다', (tester) async {
      seedThreeHourDay();
      for (var d = 1; d <= 7; d++) {
        _server.addDay(_daysAgo(d), 600);
      }
      await openTodoScreen(tester);

      expect(find.text('근무'), findsOneWidget);
      expect(card, findsNothing);
      expect(shareEvents(), isEmpty);
      expect(_server.historyReads, hasLength(1), reason: '서버까지는 물어봤다');
    });

    testWidgets('지난 하루의 기록이 할 일 여럿에 나뉘어 있어도 하루로 더한다', (tester) async {
      seedThreeHourDay();
      // 지난 7일 — 하루에 할 일 둘, 5시간씩(하루 10시간). 따로 세면 5시간이라 오늘 3시간이 절반을 넘는다.
      for (var d = 1; d <= 7; d++) {
        _server.addDay(_daysAgo(d), 300, text: '오전');
        _server.addDay(_daysAgo(d), 300, text: '오후');
      }
      await openTodoScreen(tester);

      expect(find.text('근무'), findsOneWidget);
      expect(_server.historyReads, hasLength(1));
      expect(card, findsNothing);
      expect(shareEvents(), isEmpty);
    });

    testWidgets('평소와 비슷한 날에는 카드가 뜬다 — 지난 기록이 있어도', (tester) async {
      seedThreeHourDay();
      for (var d = 1; d <= 7; d++) {
        _server.addDay(_daysAgo(d), 200);
      }
      await openTodoScreen(tester);

      expect(card, findsOneWidget);
    });

    testWidgets('지난 기록을 못 읽으면 카드 없이 화면은 그대로 쓴다', (tester) async {
      seedThreeHourDay();
      _server.failHistory = true;
      await openTodoScreen(tester);

      expect(tester.takeException(), isNull);
      expect(find.text('근무'), findsOneWidget);
      expect(card, findsNothing);
      expect(shareEvents(), isEmpty);
    });

    testWidgets('[닫기] → 카드가 사라지고 dismissed. 그날은 돌아와도, 다시 켜도 안 뜬다',
        (tester) async {
      seedThreeHourDay();
      await openTodoScreen(tester);
      await tester.tap(cardClose);
      await settle(tester);

      expect(card, findsNothing);
      expect(shareEvents(), [
        [_shown, props('evening_open', 22, 180)],
        [_dismissed, props('evening_open', 22, 180)],
      ]);

      await resumeApp(tester);
      expect(card, findsNothing);

      restartApp();
      await openTodoScreen(tester);
      expect(find.text('근무'), findsOneWidget);
      expect(card, findsNothing);
      expect(shareEvents(), hasLength(2), reason: '더 나간 이벤트가 없다');
      expect(_server.historyReads, hasLength(1),
          reason: '닫은 뒤로는 서버에 묻지 않는다');
    });

    testWidgets('닫지 않고 앱을 다시 켜면 카드는 다시 보이지만 shown은 다시 세지 않는다',
        (tester) async {
      seedThreeHourDay();
      await openTodoScreen(tester);
      expect(card, findsOneWidget);

      restartApp();
      await openTodoScreen(tester);
      expect(card, findsOneWidget);
      await resumeApp(tester);
      await resumeApp(tester);
      expect(card, findsOneWidget);

      expect(shareEvents(), [
        [_shown, props('evening_open', 22, 180)],
      ]);
      expect(_server.historyReads, hasLength(2),
          reason: '화면을 열 때마다 한 번 — 카드가 떠 있는 동안에는 돌아와도 다시 묻지 않는다');
    });

    testWidgets('지난 기록을 읽는 사이에 다른 날로 넘어가면 띄우지 않고 shown도 세지 않는다',
        (tester) async {
      seedThreeHourDay();
      final gate = Completer<void>();
      _server.historyGate = gate;
      await openTodoScreen(tester);
      expect(_server.historyReads, hasLength(1), reason: '읽기는 시작됐다');
      expect(card, findsNothing, reason: '아직 답이 안 왔다');

      await tester.tap(dayCell(_otherDayThisWeek));
      await settle(tester);
      gate.complete();
      await settle(tester);
      expect(card, findsNothing);
      expect(shareEvents(), isEmpty, reason: '보이지 않은 카드를 보였다고 셌다');

      // 오늘로 돌아와도 그 답으로 뒤늦게 뜨지 않는다. 다음에 물을 때(앱으로 돌아옴) 뜬다.
      await tester.tap(dayCell(_today));
      await settle(tester);
      expect(card, findsNothing);
      await resumeApp(tester);
      expect(card, findsOneWidget);
      expect(shareEvents(), [
        [_shown, props('evening_open', 22, 180)],
      ]);
    });

    testWidgets('낮에 켜 둔 앱으로 밤에 돌아오면 카드가 뜬다 — shown(evening_open)',
        (tester) async {
      SharePromptService.debugNow = () => _tonight(15, 0);
      seedThreeHourDay();
      await openTodoScreen(tester);
      expect(card, findsNothing);

      SharePromptService.debugNow = () => _tonight(21, 5);
      await resumeApp(tester);

      expect(card, findsOneWidget);
      expect(shareEvents(), [
        [_shown, props('evening_open', 21, 180)],
      ]);
    });

    testWidgets('밤에 ▶ 타이머를 멈추면 카드가 뜬다 — shown(timer_stop)', (tester) async {
      // 저녁 8시 반에 열었을 때: 끝난 기록 2시간 반 + 방금 켠 타이머 하나.
      SharePromptService.debugNow = () => _tonight(20, 30);
      final work = _server.addTodo('근무');
      _server.addRecord(work, '09:00', '11:30');
      final reading = _server.addTodo('독서');
      // 00:00에 켠 타이머 — 멈추는 시각은 화면이 진짜 시계에서 읽으므로, 길이는 서버에 적힌
      // 끝 시각으로 센다(아래). 00:00에 시작했으니 언제 돌려도 자정을 넘긴 기록이 되지 않는다.
      final running = _server.addRecord(reading, '00:00', null);
      await openTodoScreen(tester);
      expect(card, findsNothing);
      expect(find.byIcon(Icons.stop_circle_outlined), findsOneWidget);

      SharePromptService.debugNow = () => _tonight(21, 30);
      await tester.tap(find.byIcon(Icons.stop_circle_outlined));
      await settle(tester);

      final stoppedAt = _server.records
          .firstWhere((r) => r['id'] == running)['end_time'] as String?;
      expect(stoppedAt, isNotNull, reason: '타이머는 멈췄다');
      final parts = stoppedAt!.split(':').map(int.parse).toList();
      final justStopped = parts[0] * 60 + parts[1]; // 00:00부터 멈춘 시각까지

      expect(card, findsOneWidget);
      // 방금 멈춘 기록까지 센 값이다 — 멈추기 전의 150분이 아니다(00:00 정각에 돌리면 같아진다).
      expect(shareEvents(), [
        [_shown, props('timer_stop', 21, 150 + justStopped)],
      ]);
      expect(find.text('오늘 기록 ${SharePromptCard.formatMinutes(150 + justStopped)}'),
          findsOneWidget);
    });

    testWidgets('다른 날을 보는 동안에는 안 보이고, 오늘로 돌아오면 다시 보인다 — shown은 한 번',
        (tester) async {
      seedThreeHourDay();
      // 옮겨 가 볼 날에도 기록이 넉넉하다(4시간) — 기록이 없어서 안 보이는 것과 가르려고.
      _server.addDay(_otherDayThisWeek, 240, text: '다른 날의 일');
      await openTodoScreen(tester);
      expect(card, findsOneWidget);

      await tester.tap(dayCell(_otherDayThisWeek));
      await settle(tester);
      expect(find.text('다른 날의 일'), findsOneWidget, reason: '그 날의 목록이 보인다');
      expect(card, findsNothing);

      await tester.tap(dayCell(_today));
      await settle(tester);
      expect(card, findsOneWidget);
      expect(shareEvents(), hasLength(1));
    });

    testWidgets('다른 날을 보고 있을 때는 밤에 돌아와도 띄우지 않는다', (tester) async {
      SharePromptService.debugNow = () => _tonight(15, 0);
      seedThreeHourDay();
      await openTodoScreen(tester);
      await tester.tap(dayCell(_otherDayThisWeek));
      await settle(tester);

      SharePromptService.debugNow = () => _tonight(22, 0);
      await resumeApp(tester);

      expect(card, findsNothing);
      expect(shareEvents(), isEmpty);
      expect(_server.historyReads, isEmpty);
    });

    testWidgets('플래너 화면이 덮고 있을 때 앱으로 돌아오면 묻지 않는다 — 가려진 카드를 세지 않는다',
        (tester) async {
      SharePromptService.debugNow = () => _tonight(15, 0);
      seedThreeHourDay();
      await openTodoScreen(tester);
      await tester.tap(find.widgetWithText(TextButton, '플래너'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(PlannerScreen), findsOneWidget);

      SharePromptService.debugNow = () => _tonight(22, 0);
      await resumeApp(tester);
      expect(shareEvents(), isEmpty, reason: '투두 화면은 플래너에 가려져 있다');
      expect(_server.historyReads, isEmpty);

      // 플래너에서 돌아오는 것만으로는 띄우지 않는다(방금 플래너를 보고 공유하지 않은 사람이다).
      // 다음에 앱으로 돌아왔을 때 띄운다.
      await leavePlanner(tester);
      expect(card, findsNothing);
      await resumeApp(tester);
      expect(card, findsOneWidget);
      expect(shareEvents(), [
        [_shown, props('evening_open', 22, 180)],
      ]);
    });

    testWidgets('지난 기록을 읽는 사이에 플래너 화면을 열면 띄우지 않고 shown도 세지 않는다',
        (tester) async {
      seedThreeHourDay();
      final gate = Completer<void>();
      _server.historyGate = gate;
      await openTodoScreen(tester);
      expect(_server.historyReads, hasLength(1), reason: '읽기는 시작됐다');

      await tester.tap(find.widgetWithText(TextButton, '플래너'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      gate.complete();
      await settle(tester);
      expect(shareEvents(), isEmpty, reason: '가려진 카드를 보였다고 셌다');

      await leavePlanner(tester);
      expect(card, findsNothing);
      await resumeApp(tester);
      expect(card, findsOneWidget);
      expect(shareEvents(), hasLength(1));
    });

    testWidgets('날이 바뀐 뒤에는 어제의 카드를 그리지 않는다 — 묻는 때가 오지 않아도', (tester) async {
      seedThreeHourDay();
      await openTodoScreen(tester);
      expect(card, findsOneWidget);

      // 자정이 지났다(앱은 켜 둔 채). 다른 날을 봤다가 어제 목록으로 돌아온다 — 묻는 때(화면을 엶 ·
      // 앱으로 돌아옴 · 타이머 정지)는 오지 않았고 화면만 다시 그려졌다.
      SharePromptService.debugNow =
          () => DateTime(_today.year, _today.month, _today.day + 1, 22);
      await tester.tap(dayCell(_otherDayThisWeek));
      await settle(tester);
      await tester.tap(dayCell(_today));
      await settle(tester);
      expect(find.text('근무'), findsOneWidget, reason: '어제(카드가 떴던 날)의 목록이다');
      expect(card, findsNothing);
      expect(shareEvents(), hasLength(1), reason: '처음 뜬 것 하나뿐');
    });

    testWidgets('앱을 끄지 않고 하루를 넘겨도 다음 날 밤에 그날의 카드를 띄운다 — 어제 것은 버린다',
        (tester) async {
      // 같은 주의 이틀(진짜 오늘과 그 옆 날)을 차례로 '오늘'로 삼는다. 화면은 오늘을 서비스의
      // 시계로 본다 — 앞날의 카드를 닫지도 공유하지도 않고 둔 채 뒷날 밤이 된다.
      final days = [_today, _otherDayThisWeek]..sort();
      final first = days[0], second = days[1];
      DateTime night(DateTime d) => DateTime(d.year, d.month, d.day, 22);
      _server.addDay(first, 180, text: '앞날의 일');
      _server.addDay(second, 200, text: '뒷날의 일');

      SharePromptService.debugNow = () => night(first);
      await openTodoScreen(tester);
      await tester.tap(dayCell(first));
      await settle(tester);
      await resumeApp(tester);
      expect(find.text('앞날의 일'), findsOneWidget);
      expect(card, findsOneWidget);
      expect(find.text('오늘 기록 3시간'), findsOneWidget);

      SharePromptService.debugNow = () => night(second);
      await tester.tap(dayCell(second));
      await settle(tester);
      expect(find.text('뒷날의 일'), findsOneWidget);
      expect(card, findsNothing, reason: '어제의 카드다');

      await resumeApp(tester);
      expect(card, findsOneWidget, reason: '어제 카드를 쥐고 있어서 오늘 것을 묻지 않았다');
      expect(find.text('오늘 기록 3시간 20분'), findsOneWidget);
      expect(shareEvents(), [
        [_shown, props('evening_open', 22, 180)],
        [_shown, props('evening_open', 22, 200)],
      ]);
    });

    testWidgets('기록 달린 할 일을 지워 2시간이 안 되면 카드를 내린다', (tester) async {
      seedThreeHourDay();
      await openTodoScreen(tester);
      expect(card, findsOneWidget);

      await tester.drag(find.text('근무'), const Offset(-600, 0));
      await settle(tester);
      await tester.tap(find.widgetWithText(TextButton, '삭제'));
      await settle(tester);

      expect(find.text('근무'), findsNothing);
      expect(find.text('헬스'), findsOneWidget);
      expect(card, findsNothing);
    });

    testWidgets(
        '[공유] → 오늘의 플래너 화면이 열리고 곧바로 공유 창이 뜬다 — tapped, '
        '그리고 공유 이벤트의 entry는 end_of_day_card', (tester) async {
      seedThreeHourDay();
      await openTodoScreen(tester);

      final bytes = await untilShared(tester, () => tester.tap(cardShare));

      expect(find.byType(PlannerScreen), findsOneWidget);
      final planner = tester.widget<PlannerScreen>(find.byType(PlannerScreen));
      expect(_key(planner.date), _todayKey);
      expect(planner.todos.map((t) => t.text), ['근무', '헬스']);
      expect(share.shared.single.single.path, '${tempDir.path}/$cardFile');
      expect(bytes, isNotEmpty);
      expect(find.text('공유에 실패했어요.'), findsNothing);
      expect(shareEvents(), [
        [_shown, props('evening_open', 22, 180)],
        [_tapped, props('evening_open', 22, 180)],
        ['planner_shared', {'format': cardFormat, 'entry': 'end_of_day_card'}],
      ]);

      // 돌아오면 카드는 없다. 그날은 다시 켜도 안 뜬다.
      await leavePlanner(tester);
      expect(find.byType(PlannerScreen), findsNothing);
      expect(card, findsNothing);
      restartApp();
      await openTodoScreen(tester);
      expect(card, findsNothing);
      expect(shareEvents(), hasLength(3));
    });

    testWidgets('공유 창을 닫아도 [공유]를 누른 날에는 카드를 다시 띄우지 않는다', (tester) async {
      seedThreeHourDay();
      share.result = const ShareResult('', ShareResultStatus.dismissed);
      await openTodoScreen(tester);
      await untilShared(tester, () => tester.tap(cardShare));
      await leavePlanner(tester);

      expect(card, findsNothing);
      await resumeApp(tester);
      expect(card, findsNothing);
      expect(shareEvents().map((e) => e[0]),
          [_shown, _tapped, 'planner_share_dismissed']);
    });

    testWidgets('카드가 내보내는 그림은 그 화면의 공유 버튼이 내보내는 그림과 바이트까지 같다',
        (tester) async {
      seedThreeHourDay();
      await openTodoScreen(tester);
      final fromCard = await untilShared(tester, () => tester.tap(cardShare));

      // 같은 화면에서 같은 형식의 버튼을 직접 누른다.
      final sameFormatButton =
          kStoryShareEnabled ? plannerStoryButton : plannerOriginalButton;
      final fromButton =
          await untilShared(tester, () => tester.tap(sameFormatButton));
      expect(fromButton, fromCard, reason: '카드는 새로 그리는 길을 만들지 않았다');

      // 플래너 버튼으로 연 화면의 같은 버튼과도 같다.
      await leavePlanner(tester);
      await tester.tap(find.widgetWithText(TextButton, '플래너'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      final fromPlannerButton =
          await untilShared(tester, () => tester.tap(sameFormatButton));
      expect(fromPlannerButton, fromCard);

      // 카드로 연 화면에서 일어난 공유는 버튼을 눌러도 end_of_day_card,
      // 플래너 버튼으로 연 화면의 공유는 planner_button이다.
      expect([
        for (final e in shareEvents())
          if ((e[0] as String).startsWith('planner_')) (e[1] as Map)['entry'],
      ], ['end_of_day_card', 'end_of_day_card', 'planner_button']);
    });

    testWidgets('플래너 버튼으로 가서 오늘 것을 공유하고 돌아오면 카드가 내려가 있다 — 그날은 안 뜬다',
        (tester) async {
      seedThreeHourDay();
      await openTodoScreen(tester);
      expect(card, findsOneWidget);

      await tester.tap(find.widgetWithText(TextButton, '플래너'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(share.shared, isEmpty, reason: '플래너 버튼은 공유를 스스로 시작하지 않는다');
      await untilShared(tester, () => tester.tap(plannerOriginalButton));
      await leavePlanner(tester);

      expect(card, findsNothing);
      expect(shareEvents(), [
        [_shown, props('evening_open', 22, 180)],
        ['planner_shared', {'format': 'original', 'entry': 'planner_button'}],
      ]);
      restartApp();
      await openTodoScreen(tester);
      expect(card, findsNothing);
    });

    testWidgets('플래너에서 공유 창을 닫고 돌아오면 카드는 그대로 있다', (tester) async {
      seedThreeHourDay();
      share.result = const ShareResult('', ShareResultStatus.dismissed);
      await openTodoScreen(tester);

      await tester.tap(find.widgetWithText(TextButton, '플래너'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await untilShared(tester, () => tester.tap(plannerOriginalButton));
      await leavePlanner(tester);

      expect(card, findsOneWidget);
    });

    testWidgets("'사용 통계 보내기'를 꺼도 카드는 뜨고 닫힌다 — 이벤트만 0건", (tester) async {
      addTearDown(() => AnalyticsService.setUsageStatsEnabled(true));
      await AnalyticsService.setUsageStatsEnabled(false);
      seedThreeHourDay();
      await openTodoScreen(tester);

      expect(card, findsOneWidget);
      await untilShared(tester, () => tester.tap(cardShare));
      await leavePlanner(tester);

      expect(card, findsNothing);
      expect(events, isEmpty, reason: '꺼져 있는데 이벤트가 나갔다');
    });
  });

  // ══════════════════════════════════════════════════════════════════════════
  // 5. 플래그가 꺼져 있으면 전부 0
  // ══════════════════════════════════════════════════════════════════════════
  group('꺼져 있으면 전부 0', skip: kSharePromptEnabled, () {
    /// 켜져 있었다면 카드가 떴을 밤 — 22:10, 오늘 기록 3시간, 닫은 적 · 공유한 적 없음.
    /// (켜짐으로 돌리면 같은 상황에서 카드가 뜬다: 위 '밤에 열면 … 카드가 뜬다')
    void seedCardWorthyDay() {
      final work = _server.addTodo('근무');
      _server.addRecord(work, '09:00', '12:00');
      final reading = _server.addTodo('독서');
      _server.addRecord(reading, _hhmm(DateTime.now()), null);
    }

    testWidgets('투두 화면 — 열어도, 돌아와도, 타이머를 멈춰도 카드 · 서버 읽기 · 기기 저장 · 계측이 없다',
        (tester) async {
      seedCardWorthyDay();
      await openTodoScreen(tester);
      expect(find.text('근무'), findsOneWidget, reason: '화면은 떴다');
      expect(find.text('09:00~12:00'), findsOneWidget, reason: '오늘 기록 3시간도 읽었다');

      await resumeApp(tester);
      await tester.tap(find.byIcon(Icons.stop_circle_outlined));
      await settle(tester);
      expect(find.byIcon(Icons.stop_circle_outlined), findsNothing,
          reason: '타이머는 멈췄다');

      expect(card, findsNothing);
      expect(find.byType(SharePromptCard), findsNothing);
      expect(_server.historyReads, isEmpty, reason: '직전 기록일을 읽었다');
      expect(_server.unexpected, isEmpty);
      expect(await storedByCard(), isEmpty, reason: '기기에 적었다');
      expect(shareEvents(), isEmpty);
      expect(events.map((e) => e[0]), ['time_recorded'],
          reason: '전부터 나가던 것만 나간다');
    });

    testWidgets('플래너 화면 — 오늘 것을 공유해도 기기에 적는 것이 없고, 공유 이벤트는 planner_button',
        (tester) async {
      await tester.pumpWidget(MaterialApp(
        theme: ThemeData(useMaterial3: true),
        home: PlannerScreen(
          date: _today,
          todos: [
            Todo(id: 1, text: '근무', date: _todayKey, createdAt: _today),
          ],
          timeRecords: const {
            1: [TimeRecord(todoId: 1, startTime: '09:00', endTime: '12:00')],
          },
        ),
      ));
      await untilShared(tester, () => tester.tap(plannerOriginalButton));

      expect(await storedByCard(), isEmpty);
      expect(SharePromptService.sharedInThisRun(_todayKey), isFalse);
      expect(events, [
        ['planner_shared', {'format': 'original', 'entry': 'planner_button'}],
      ]);
    });

    test('서비스 — 어느 함수를 불러도 서버 · 기기 저장소 · 계측을 건드리지 않는다', () async {
      final history = _History();
      final offered = await SharePromptService.evaluate(
        trigger: SharePromptTrigger.timerStop,
        todayRecords: _todayRecords(600),
        readRecordsBetween: history.read,
      );
      expect(offered, isNull);
      expect(history.reads, isEmpty);

      const offer = SharePromptOffer(
          dayKey: '2026-12-26',
          trigger: SharePromptTrigger.timerStop,
          localHour: 22,
          recordedMinutes: 600);
      await SharePromptService.noteShown(offer);
      await SharePromptService.noteTapped(offer);
      await SharePromptService.noteDismissed(offer);
      await SharePromptService.notePlannerShared(
          ShareResultStatus.success, _today);

      expect(events, isEmpty);
      expect(await storedByCard(), isEmpty);
      expect(SharePromptService.sharedInThisRun(_todayKey), isFalse);
    });
  });

  // ══════════════════════════════════════════════════════════════════════════
  // 6. 플래너 화면의 두 인자 — 플래그와 무관하다(넘기는 쪽이 플래그를 본다)
  // ══════════════════════════════════════════════════════════════════════════
  group('플래너 화면 — entry · autoShare', () {
    final planDate = DateTime(2026, 12, 11);
    PlannerScreen planner(
            {PlannerShareEntry? entry, PlannerShareFormat? autoShare}) =>
        PlannerScreen(
          key: UniqueKey(),
          date: planDate,
          todos: [
            Todo(id: 1, text: '근무', date: '2026-12-11', createdAt: planDate),
            Todo(id: 2, text: '헬스', date: '2026-12-11', createdAt: planDate),
          ],
          timeRecords: const {
            1: [TimeRecord(todoId: 1, startTime: '09:00', endTime: '18:00')],
            2: [TimeRecord(todoId: 2, startTime: '19:30', endTime: '20:40')],
          },
          entry: entry ?? PlannerShareEntry.plannerButton,
          autoShare: autoShare,
        );

    Future<void> pump(WidgetTester tester, Widget home) => tester.pumpWidget(
        MaterialApp(theme: ThemeData(useMaterial3: true), home: home));

    testWidgets('autoShare를 주지 않으면 스스로 공유를 시작하지 않는다 — 전과 같다', (tester) async {
      await pump(tester, planner());
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 200)));
      await tester.pump(const Duration(milliseconds: 500));

      expect(share.shared, isEmpty);
      expect(events, isEmpty);
    });

    for (final format in PlannerShareFormat.values) {
      testWidgets(
          'autoShare: ${format.name} — 한 번만 시작하고, 그 형식의 버튼을 누른 것과 바이트까지 같다',
          (tester) async {
        final auto = await untilShared(
            tester, () => pump(tester, planner(autoShare: format)));
        final suffix = format == PlannerShareFormat.story ? '_story' : '';
        expect(share.shared.single.single.path,
            '${tempDir.path}/planner_20261211$suffix.png');

        // 프레임이 더 지나가도 또 시작하지 않는다.
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 200)));
        await tester.pump(const Duration(seconds: 1));
        expect(share.shared, hasLength(1));

        // 스스로 시작하지 않는 화면에서 같은 형식의 버튼을 누른 것.
        await pump(tester, planner());
        final button = format == PlannerShareFormat.story
            ? plannerStoryButton
            : plannerOriginalButton;
        final manual = await untilShared(tester, () => tester.tap(button));
        expect(manual, auto);
      },
          // 스토리용 버튼은 kStoryShareEnabled가 켜진 빌드에만 있다.
          skip: format == PlannerShareFormat.story && !kStoryShareEnabled);
    }

    testWidgets('entry는 그 화면에서 일어난 공유 전부에 붙는다', (tester) async {
      await pump(tester, planner(entry: PlannerShareEntry.endOfDayCard));
      await untilShared(tester, () => tester.tap(plannerOriginalButton));
      share.result = const ShareResult('', ShareResultStatus.dismissed);
      await untilShared(tester, () => tester.tap(plannerOriginalButton));

      expect(events, [
        ['planner_shared', {'format': 'original', 'entry': 'end_of_day_card'}],
        [
          'planner_share_dismissed',
          {'format': 'original', 'entry': 'end_of_day_card'}
        ],
      ]);
    });

    testWidgets('화면이 넘어오는 도중에 나가면 공유를 시작하지 않는다', (tester) async {
      final navigator = GlobalKey<NavigatorState>();
      await tester.pumpWidget(MaterialApp(
        navigatorKey: navigator,
        theme: ThemeData(useMaterial3: true),
        home: const Scaffold(body: Text('투두')),
      ));
      await tester.runAsync(() async {
        unawaited(navigator.currentState!.push(MaterialPageRoute<void>(
            builder: (_) => planner(autoShare: PlannerShareFormat.original))));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100)); // 전환 도중
        navigator.currentState!.pop();
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        await Future<void>.delayed(const Duration(milliseconds: 200));
      });

      expect(find.byType(PlannerScreen), findsNothing);
      expect(share.shared, isEmpty);
    });
  });

  // ══════════════════════════════════════════════════════════════════════════
  // 7. 소스 — 길이 하나씩인지
  // ══════════════════════════════════════════════════════════════════════════
  group('부르는 곳은 하나씩', () {
    /// lib/ 아래 dart 파일 가운데 [needle]이 들어 있는 것(경로).
    List<String> filesWith(String needle) => [
          for (final f in Directory('lib').listSync(recursive: true))
            if (f is File &&
                f.path.endsWith('.dart') &&
                f.readAsStringSync().contains(needle))
              f.path,
        ]..sort();

    test('share_prompt_* 이벤트를 보내는 곳은 서비스 파일 하나다', () {
      expect(filesWith('AnalyticsService.sharePrompt('),
          ['lib/services/share_prompt_service.dart']);
      // 이벤트 이름은 계측 파일의 enum에만 적혀 있다 — 다른 길로 같은 이름을 보내지 않는다.
      for (final name in [_shown, _tapped, _dismissed]) {
        expect(filesWith("'$name'"), ['lib/services/analytics_service.dart'],
            reason: name);
      }
    });

    test('플래너 화면을 스스로 공유하게 여는 곳은 투두 화면의 카드 하나다', () {
      expect(filesWith('autoShare:'), ['lib/screens/todo_screen.dart']);
      expect(filesWith('PlannerShareEntry.endOfDayCard'),
          ['lib/screens/todo_screen.dart']);
    });

    test('카드를 그리는 곳은 투두 화면 하나다', () {
      expect(filesWith('SharePromptCard('), [
        'lib/screens/share_prompt_card.dart',
        'lib/screens/todo_screen.dart',
      ]);
    });
  });
}
