import 'dart:async';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:showcaseview/showcaseview.dart';
import '../feature_flags.dart';
import '../services/analytics_service.dart';
import '../services/supabase_service.dart';
import '../models/todo.dart';
import '../models/time_record.dart';
import '../services/notification_service.dart';
import '../services/share_prompt_service.dart';
import '../utils/planner_colors.dart';
import '../utils/coach_mark.dart';
import '../utils/one_line_save.dart';
import '../utils/recorded_minutes.dart';
import '../utils/share_prompt.dart';
import '../utils/tour.dart';
import '../utils/weekly_template.dart';
import 'one_line_input_screen.dart';
import 'planner_screen.dart';
import 'share_prompt_card.dart';
import 'todo_import_menu.dart';

class TodoScreen extends StatefulWidget {
  const TodoScreen({super.key});

  @override
  State<TodoScreen> createState() => _TodoScreenState();
}

class _TodoScreenState extends State<TodoScreen> with WidgetsBindingObserver {
  static const _kBase = 10000;
  static const _dayLabels = ['일', '월', '화', '수', '목', '금', '토'];

  late final PageController _pageController;
  DateTime _selectedDate = _today();
  Map<String, List<Todo>> _byDate = {};
  bool _loading = true;

  final _addController = TextEditingController();
  final _addFocus = FocusNode();
  String? _editingId; // 'date:id'
  final _editController = TextEditingController();
  final _editFocus = FocusNode();

  // 활성 TimeRecord ID (todoId → TimeRecord.id)
  final Map<int, int> _activeRecordIds = {};
  // 타이머 실제 시작 시각 (경과 시간 계산용)
  final Map<int, DateTime> _timerStartTimes = {};
  // 경과 시간 갱신 타이머
  Timer? _elapsedTicker;
  // 날짜별 시간 기록 (todoId → List<TimeRecord>)
  Map<int, List<TimeRecord>> _timeRecords = {};
  // 날짜키 → 그 날짜의 시간 기록. 날짜 전환 시 재조회 없이 즉시 표시하기 위한 캐시.
  final Map<String, Map<int, List<TimeRecord>>> _recordsByDate = {};

  // ─── 비동기 작업 진행 상태 ────────────────────────────────────────────────
  // 네트워크 왕복 중에 사용자가 같은/다른 버튼을 또 누르면 두 작업이 겹쳐
  // 결과가 꼬인다(중복 삽입, 고아 레코드, 서로의 변경 되돌리기).
  // 그래서 "진행 중" 상태를 들고 버튼을 잠그고 스피너를 보여준다.
  // 밀린 할 일 가져오기 / 지난주 같은 요일 불러오기. 둘 다 "대상 날짜에 이미
  // 뭐가 있는지" 보고 넣기 때문에, 겹쳐 돌면 같은 이름이 두 번 들어간다 →
  // 잠금 하나를 같이 쓴다.
  bool _copying = false;
  bool _adding = false; // 할 일 추가
  // 투두별 진행 중 작업 — 해당 항목의 버튼만 잠근다(다른 항목은 계속 조작 가능).
  final Set<int> _timerBusy = {}; // 타이머 시작/종료
  final Set<int> _todoBusy = {}; // 완료 토글 / 텍스트 저장
  bool _reordering = false;

  // 날짜를 바꾸면 안 되는 상황 — 복사는 "어느 날짜로 가져오는가"가 핵심이라
  // 진행 중 날짜가 바뀌면 사용자가 결과를 오해한다(실제 삽입은 targetKey로 정확).
  bool get _dateLocked => _copying;

  // 첫 진입 코치마크
  final _addKey = GlobalKey();
  final _copyKey = GlobalKey();
  final _plannerKey = GlobalKey();
  final _timerKey = GlobalKey();
  bool _coachDone = true;
  bool _coachStarted = false;

  // 하루 끝 "오늘 한 장" 카드 (#99) — 떠 있는 카드. kSharePromptEnabled가 꺼져 있으면 늘 null.
  SharePromptOffer? _sharePrompt;
  bool _sharePromptChecking = false;

  // ─── 날짜 유틸 ──────────────────────────────────────────────────────────────
  static DateTime _today() {
    final n = DateTime.now();
    return DateTime(n.year, n.month, n.day);
  }

  static DateTime _sundayOfWeek(DateTime d) =>
      d.subtract(Duration(days: d.weekday % 7));

  static String _key(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  String get _selKey => _key(_selectedDate);
  List<Todo> get _selTodos => _byDate[_selKey] ?? [];

  // ─── 라이프사이클 ────────────────────────────────────────────────────────────
  @override
  void initState() {
    super.initState();
    _pageController = PageController(initialPage: _kBase);
    _loadCoachFlag();
    _load();
    // 켜 둔 앱으로 돌아왔을 때 하루 끝 카드를 볼지 다시 묻는다 (#99). 꺼져 있으면 듣지 않는다.
    if (kSharePromptEnabled) WidgetsBinding.instance.addObserver(this);
    TourTrigger.notifier.addListener(_onTourRequest);
    // listener를 늦게 등록한 경우(예: 메모 모드에서 '투두 사용법' 호출 시
    // 그제서야 마운트됨)도 트리거를 놓치지 않도록 현재 값을 한 번 확인.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && TourTrigger.notifier.value?.kind == 'todo') {
        _onTourRequest();
      }
    });
  }

  BuildContext? _lastBuildCtx;
  bool _pendingTour = false; // _load 완료 후 시작해야 할 투어 대기 플래그

  void _onTourRequest() {
    final req = TourTrigger.notifier.value;
    if (req?.kind != 'todo' || !mounted) return;
    // 데이터가 아직 안 들어왔으면 _selTodos가 비어 ▶ 키가 누락된다.
    // _load 완료 후 재시도하도록 보류.
    if (_loading) {
      _pendingTour = true;
      return;
    }
    _pendingTour = false;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ctx = _lastBuildCtx;
      if (ctx == null) return;
      final keys = <GlobalKey>[
        _addKey,
        _copyKey,
        _plannerKey,
        if (_selTodos.isNotEmpty) _timerKey,
      ];
      ShowCaseWidget.of(ctx).startShowCase(keys);
      // 같은 요청이 토글 시 다시 재발되지 않도록 즉시 리셋
      TourTrigger.notifier.value = null;
    });
  }

  Future<void> _loadCoachFlag() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() => _coachDone = prefs.getBool('todo_coachmark_done') ?? false);
  }

  Future<void> _persistCoachDone() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('todo_coachmark_done', true);
  }

  void _maybeStartCoach(BuildContext ctx) {
    if (_coachDone || _coachStarted || _loading) return;
    _coachStarted = true;
    _persistCoachDone();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final keys = <GlobalKey>[
        _addKey,
        _copyKey,
        _plannerKey,
        if (_selTodos.isNotEmpty) _timerKey,
      ];
      ShowCaseWidget.of(ctx).startShowCase(keys);
    });
  }

  @override
  void dispose() {
    _elapsedTicker?.cancel();
    _pageController.dispose();
    _addController.dispose();
    _addFocus.dispose();
    _editController.dispose();
    _editFocus.dispose();
    TourTrigger.notifier.removeListener(_onTourRequest);
    if (kSharePromptEnabled) WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _load() async {
    final todos = await SupabaseService.readAllTodos();
    final map = <String, List<Todo>>{};
    for (final t in todos) {
      map.putIfAbsent(t.date, () => []).add(t);
    }
    // 오늘 날짜 기준 시간 기록 로딩
    final todayKey = _key(_today());
    final records =
        await SupabaseService.readTimeRecordsForDate(todayKey);
    if (!mounted) return;
    // 앱 재시작 시 종료 시간 없는 기록 → 자동으로 진행 중 상태 복원
    for (final entry in records.entries) {
      final activeRecord = entry.value
          .where((r) => r.endTime == null && r.id != null)
          .firstOrNull;
      if (activeRecord != null) {
        _activeRecordIds[entry.key] = activeRecord.id!;
        _elapsedTicker ??= Timer.periodic(const Duration(seconds: 30), (_) {
          if (!mounted) return;
          if (_activeRecordIds.isNotEmpty) {
            setState(() {});
            _refreshTimerBanner();
          }
        });
      }
    }
    _recordsByDate[todayKey] = records;
    setState(() {
      _byDate = map;
      _timeRecords = records;
      _loading = false;
    });
    _refreshNudge();
    _refreshTimerBanner();
    // 로딩 중에 들어온 투어 요청 처리
    if (_pendingTour) _onTourRequest();
    unawaited(_checkSharePrompt(SharePromptTrigger.eveningOpen));
  }

  Future<void> _loadTimeRecordsForDate(String dateKey) async {
    // 캐시가 있으면 즉시 표시(대기 0) → 네트워크는 백그라운드로 최신값만 반영.
    final cached = _recordsByDate[dateKey];
    if (cached != null) {
      setState(() => _timeRecords = cached);
    }
    final records =
        await SupabaseService.readTimeRecordsForDate(dateKey);
    if (!mounted) return;
    _recordsByDate[dateKey] = records;
    // 그새 다른 날짜로 넘어갔으면 화면 반영은 생략(캐시에는 저장됨).
    if (_key(_selectedDate) != dateKey) return;
    setState(() => _timeRecords = records);
  }

  // ─── 투두 nudge 알림 ─────────────────────────────────────────────────────────
  // 오늘 미완료 투두가 있으면 90분 타이머 예약, 없으면 취소.
  // _toggleDone(완료 방향)에서 호출 시 타이머가 지금 시각 기준으로 리셋됨.
  // 단, 타이머가 진행 중이면 "지금 일하고 있는 중"이므로 nudge를 띄우지 않음.
  // dateKey: 작업이 "어느 날짜에" 일어났는지. 비동기 작업이 끝난 뒤 호출할 땐
  // 그 사이 화면 날짜가 바뀌었을 수 있으므로, _selKey를 다시 읽지 말고
  // 작업 시작 시점에 캡처한 키를 넘긴다(안 넘기면 현재 화면 기준).
  void _refreshNudge({bool completedNow = false, String? dateKey}) {
    if (kIsWeb) return;
    final todayKey = _key(_today());
    if ((dateKey ?? _selKey) != todayKey) return;
    final todayTodos = _byDate[todayKey] ?? [];
    final hasIncomplete = todayTodos.any((t) => !t.done);
    final timerRunning = _activeRecordIds.isNotEmpty;
    if (!hasIncomplete || timerRunning) {
      NotificationService.instance.cancelNudge();
    } else if (completedNow || hasIncomplete) {
      NotificationService.instance.scheduleNudge();
    }
  }

  // ─── 주간 캘린더 ─────────────────────────────────────────────────────────────
  DateTime _weekStart(int page) {
    final base = _sundayOfWeek(_today());
    return base.add(Duration(days: (page - _kBase) * 7));
  }

  int _pageForDate(DateTime date) {
    final base = _sundayOfWeek(_today());
    final ds = _sundayOfWeek(date);
    return _kBase + ds.difference(base).inDays ~/ 7;
  }

  void _onPageChanged(int page) {
    final ws = _weekStart(page);
    final dow = _selectedDate.weekday % 7;
    final day = ws.add(Duration(days: dow));
    setState(() => _selectedDate = day);
    // _selectDay와 대칭을 맞춘다. 이게 빠져 있어서 페이저를 스와이프해
    // 날짜를 바꾸면 시간 기록이 이전 날짜 값으로 남아 있었다.
    _loadTimeRecordsForDate(_key(day));
    _refreshNudge();
  }

  // 화살표(◀▶)로 주를 넘길 때. animateToPage는 280ms 뒤에야 _onPageChanged를
  // 부르는데, 그 사이에 복사/추가를 누르면 화면은 새 주인데 작업은 이전 날짜로
  // 들어갔다. 그래서 _selectedDate를 애니메이션과 무관하게 **먼저** 갱신한다.
  void _jumpWeek(int delta) {
    if (_dateLocked) return;
    final cur = _pageController.page?.round() ?? _kBase;
    final page = cur + delta;
    final ws = _weekStart(page);
    final day = ws.add(Duration(days: _selectedDate.weekday % 7));
    setState(() => _selectedDate = day);
    _loadTimeRecordsForDate(_key(day));
    _refreshNudge();
    _pageController.animateToPage(page,
        duration: const Duration(milliseconds: 280), curve: Curves.easeInOut);
  }

  void _selectDay(DateTime day) {
    if (_dateLocked) return;
    final page = _pageForDate(day);
    final cur = _pageController.page?.round() ?? _kBase;
    if (page != cur) {
      _pageController.animateToPage(page,
          duration: const Duration(milliseconds: 280), curve: Curves.easeInOut);
    }
    setState(() => _selectedDate = day);
    _loadTimeRecordsForDate(_key(day));
    _refreshNudge();
  }

  // ─── 투두 CRUD ───────────────────────────────────────────────────────────────
  Future<void> _addTodo() async {
    if (_adding) return; // 전송 연타 방지
    final text = _addController.text.trim();
    if (text.isEmpty) return;
    _addController.clear();
    // 생성 중(await)에 사용자가 페이지를 넘기면 _selKey가 바뀐다.
    // 생성 시점의 날짜키를 고정해, 완료 후 리스트도 그 날짜에 넣는다.
    final targetKey = _selKey;
    setState(() => _adding = true);
    try {
      final todo = await SupabaseService.createTodo(text, targetKey);
      AnalyticsService.todoCreated();
      if (!mounted) return;
      setState(() => _byDate.putIfAbsent(targetKey, () => []).add(todo));
      _refreshNudge(dateKey: targetKey);
    } catch (e) {
      if (!mounted) return;
      // 입력한 텍스트를 날리지 않는다 — 실패하면 돌려주고 다시 보내게.
      _addController.text = text;
      _showSnack('추가하지 못했어요. 다시 시도해주세요');
    } finally {
      if (mounted) setState(() => _adding = false);
    }
  }

  Future<void> _toggleDone(Todo todo) async {
    final id = todo.id;
    if (id == null || _todoBusy.contains(id)) return;
    final completing = !todo.done; // true = 완료로 전환
    setState(() => _todoBusy.add(id));
    try {
      await SupabaseService.updateTodoDone(id, completing);
      if (!mounted) return;
      setState(() {
        final list = _byDate[todo.date];
        if (list == null) return;
        final i = list.indexWhere((t) => t.id == id);
        // await 전에 캡처한 todo가 아니라 **현재 리스트의 항목**을 기준으로
        // 바꾼다. 그 사이 텍스트 저장이 끝났을 수 있는데, 옛 스냅샷으로
        // copyWith하면 그 변경을 되돌려버린다(서로 덮어쓰기).
        if (i != -1) list[i] = list[i].copyWith(done: completing);
      });
      _refreshNudge(completedNow: completing);
    } catch (e) {
      if (!mounted) return;
      _showSnack('변경하지 못했어요');
    } finally {
      if (mounted) setState(() => _todoBusy.remove(id));
    }
  }

  Future<void> _saveEdit(Todo todo) async {
    final id = todo.id;
    final text = _editController.text.trim();
    setState(() => _editingId = null);
    if (id == null || text.isEmpty || text == todo.text) return;
    if (_todoBusy.contains(id)) return;
    setState(() => _todoBusy.add(id));
    try {
      await SupabaseService.updateTodoText(id, text);
      if (!mounted) return;
      setState(() {
        final list = _byDate[todo.date];
        if (list == null) return;
        final i = list.indexWhere((t) => t.id == id);
        // _toggleDone과 같은 이유로 현재 항목 기준으로 갱신한다.
        if (i != -1) list[i] = list[i].copyWith(text: text);
      });
    } catch (e) {
      if (!mounted) return;
      _showSnack('저장하지 못했어요');
    } finally {
      if (mounted) setState(() => _todoBusy.remove(id));
    }
  }

  // 편집 중인 항목이 있으면 변경사항을 자동 저장하고 편집 모드 종료.
  // 외부 영역 탭(키보드 내리기 등) 시 호출 — 텍스트가 사라지지 않게 한다.
  void _commitEditingIfAny() {
    final eid = _editingId;
    if (eid == null) return;
    final parts = eid.split(':');
    if (parts.length < 2) {
      setState(() => _editingId = null);
      return;
    }
    final date = parts[0];
    final id = int.tryParse(parts[1]);
    final list = _byDate[date];
    if (id == null || list == null) {
      setState(() => _editingId = null);
      return;
    }
    Todo? todo;
    for (final t in list) {
      if (t.id == id) {
        todo = t;
        break;
      }
    }
    if (todo == null) {
      setState(() => _editingId = null);
      return;
    }
    _saveEdit(todo);
  }

  Future<void> _deleteTodo(Todo todo) async {
    // dismiss된 위젯이 다음 빌드에 남지 않도록 로컬 리스트에서 즉시 제거(낙관적).
    // Supabase 삭제는 뒤이어 비동기로 진행 — 네트워크 대기 중 리빌드가 나도
    // Dismissible이 트리에 남지 않는다.
    setState(() {
      _activeRecordIds.remove(todo.id);
      _timerStartTimes.remove(todo.id);
      _timeRecords.remove(todo.id);
      _byDate[todo.date]?.removeWhere((t) => t.id == todo.id);
    });
    _refreshNudge();
    _refreshTimerBanner();
    await SupabaseService.deleteTodo(todo.id!);
  }

  // ─── 타이머 (TimeRecord 기반) ─────────────────────────────────────────────
  // ─── 자정을 넘긴 시간 기록 ──────────────────────────────────────────────────
  // 시간 기록엔 날짜가 없고 'HH:MM'만 있다. 그래서 23:00~01:30처럼 끝이 시작보다
  // 이르면 "자정을 넘겼다"는 뜻인데, 그대로 두면 플래너가 e > s가 아니라서
  // 그 기록을 통째로 빼버린다(화면 뱃지엔 보이는데 플래너엔 안 그려짐).
  // → 자정에서 둘로 쪼개 전날/다음날에 각각 남긴다.
  //
  // 끝을 24:00이 아니라 23:59로 두는 이유: TimeOfDay는 0~23시만 허용해서
  // '24:00'으로 저장하면 그 기록을 **수정하려 할 때 터진다**.
  static const _kDayEnd = '23:59';

  static int _toMinutes(String hhmm) {
    final p = hhmm.split(':');
    return (int.tryParse(p[0]) ?? 0) * 60 + (int.tryParse(p.length > 1 ? p[1] : '0') ?? 0);
  }

  static String _nextDateKey(String dateKey) {
    final p = dateKey.split('-').map(int.parse).toList();
    return _key(DateTime(p[0], p[1], p[2]).add(const Duration(days: 1)));
  }

  /// 같은 날 기준으로 끝이 시작보다 이르면 자정을 넘긴 것.
  /// 끝이 '00:00'이면 "자정에 끝냈다"는 뜻이라 다음날 기록을 만들 필요가 없다
  /// (그 날 23:59까지로 닫으면 충분) — 이 경우는 분할 대상이 아니다.
  static bool _crossesMidnight(String start, String end) =>
      end != '00:00' && _toMinutes(end) < _toMinutes(start);

  /// 다음날 같은 이름의 할 일을 찾고, 없으면 만든다. (자정 넘긴 기록을 붙일 대상)
  Future<Todo?> _todoOnNextDay(Todo todo, String fromDateKey) async {
    final nextKey = _nextDateKey(fromDateKey);
    for (final t in (_byDate[nextKey] ?? [])) {
      if (t.text == todo.text && !t.done) return t;
    }
    final created = await SupabaseService.createTodo(todo.text, nextKey);
    if (!mounted) return created;
    setState(() => _byDate.putIfAbsent(nextKey, () => []).add(created));
    return created;
  }

  /// 자정을 넘긴 기록을 전날(…~23:59) / 다음날(00:00~…) 둘로 나눈다.
  Future<void> _splitAtMidnight({
    required Todo todo,
    required int recordId,
    required String endHHMM,
  }) async {
    // 1) 그 날 기록은 자정 직전까지로 닫는다
    await SupabaseService.finishTimeRecord(recordId, _kDayEnd);
    if (!mounted) return;
    setState(() {
      final list = _timeRecords[todo.id!];
      final i = list?.indexWhere((r) => r.id == recordId) ?? -1;
      if (i != -1) list![i] = list[i].copyWith(endTime: _kDayEnd);
    });
    // 2) 다음날 같은 할 일에 00:00~끝 기록을 붙인다
    final next = await _todoOnNextDay(todo, todo.date);
    if (next?.id == null) return;
    final rec = await SupabaseService.createTimeRecord(next!.id!, '00:00');
    await SupabaseService.finishTimeRecord(rec.id!, endHHMM);
    if (!mounted) return;
    // 다음날 기록은 그 날짜 캐시에 넣는다(지금 화면이 그 날이면 바로 보이게)
    final nextKey = _nextDateKey(todo.date);
    final done = rec.copyWith(endTime: endHHMM);
    _recordsByDate[nextKey] = {
      ...?_recordsByDate[nextKey],
      next.id!: [...?_recordsByDate[nextKey]?[next.id!], done],
    };
    if (_selKey == nextKey) {
      setState(() => _timeRecords = _recordsByDate[nextKey]!);
    }
  }

  /// 끝이 시작보다 이른데 자정을 넘긴 건지 단순 오타인지는 앱이 알 수 없다.
  /// (오후/오전을 잘못 고른 경우가 흔하다) → 사용자에게 물어본다.
  Future<bool> _askCrossedMidnight(String start, String end) async {
    return await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            backgroundColor: Theme.of(context).colorScheme.surface,
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: const Text('자정을 넘겼나요?',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
            content: Text(
              '종료($end)가 시작($start)보다 이르네요.\n'
              '다음날 $end 에 끝낸 거라면 자정을 기준으로 나눠서 기록할게요.',
              style: const TextStyle(fontSize: 14, height: 1.55),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: Text('시간 다시 고르기',
                    style: TextStyle(
                        color: Theme.of(context)
                            .colorScheme
                            .onSurface
                            .withOpacity(0.5))),
              ),
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(true),
                child: const Text('다음날로 기록'),
              ),
            ],
          ),
        ) ??
        false;
  }

  static String _nowHHMM() {
    final t = TimeOfDay.now();
    return '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
  }

  bool _isRunning(int todoId) => _activeRecordIds.containsKey(todoId);

  /// 시간 기록이 **끝 시각까지 저장된 직후**에 부른다 — 채점표 첫 지표
  /// "7일 중 기록한 날 수"의 재료 (#60).
  /// 자정을 넘겨 DB에는 두 줄로 나뉘어도 사용자가 한 일은 한 번이라 이벤트는 1건이고,
  /// 분은 나뉘기 전의 길이다([end]에는 자르기 전의 끝 시각을 넘긴다).
  /// 기존 기록 수정·삭제는 새 기록이 아니라서 세지 않는다.
  void _trackTimeRecorded(TimeRecordSource source, String? start, String end) {
    unawaited(AnalyticsService.timeRecorded(
      source: source,
      minutes: recordedMinutes(start, end),
    ));
  }

  Future<void> _startTimer(Todo todo) async {
    final todoId = todo.id;
    if (todoId == null || _isRunning(todoId)) return;
    // ⚠️ _activeRecordIds는 await가 끝난 뒤에야 채워진다. 그래서 _isRunning만
    // 믿으면 왕복 중 ▶를 두 번 눌렀을 때 둘 다 통과해 TimeRecord가 2개 생기고,
    // 첫 번째는 endTime이 영원히 null인 고아로 남았다. 별도 in-flight 집합으로 막는다.
    if (_timerBusy.contains(todoId)) return;
    setState(() => _timerBusy.add(todoId));
    final s = _nowHHMM();
    try {
      final record = await SupabaseService.createTimeRecord(todoId, s);
      if (!mounted) return;
      _timerStartTimes[todoId] = DateTime.now();
      // 30초마다 경과시간 갱신 + 알림 배너 재게시(스와이프 해제 시 자동 복귀)
      _elapsedTicker ??= Timer.periodic(const Duration(seconds: 30), (_) {
        if (!mounted) return;
        if (_activeRecordIds.isNotEmpty) {
          setState(() {});
          _refreshTimerBanner();
        }
      });
      setState(() {
        _activeRecordIds[todoId] = record.id!;
        _timeRecords.putIfAbsent(todoId, () => []).add(record);
      });
      _refreshTimerBanner();
      _refreshNudge(); // 타이머 시작 → nudge 끔
    } catch (e) {
      if (!mounted) return;
      _showSnack('타이머를 시작하지 못했어요');
    } finally {
      if (mounted) setState(() => _timerBusy.remove(todoId));
    }
  }

  Future<void> _stopTimer(Todo todo) async {
    final todoId = todo.id;
    if (todoId == null) return;
    final recordId = _activeRecordIds[todoId];
    if (recordId == null) return;
    if (_timerBusy.contains(todoId)) return; // ⏹ 연타 방지 (_startTimer와 같은 이유)
    setState(() => _timerBusy.add(todoId));

    var e = _nowHHMM();
    // 타이머는 실제로 흐른 시간이라 묻지 않고 바로 나눈다 — 23:00에 시작해
    // 01:30에 멈췄으면 자정을 넘긴 게 확실하다.
    final started = _timeRecords[todoId]
        ?.firstWhere((r) => r.id == recordId,
            orElse: () => TimeRecord(todoId: todoId, startTime: ''))
        .startTime;
    // 정확히 00:00 분에 멈추면 "자정까지 했다"는 뜻 — 수동 입력과 똑같이 23:59로
    // 닫는다. 그대로 두면 끝(00:00) < 시작이라 플래너가 이 기록을 그리지 않는다.
    // 00:00에 시작해 같은 분에 멈춘 경우는 그날 기록이 맞으니 건드리지 않는다.
    if (e == '00:00' &&
        started != null &&
        started.isNotEmpty &&
        started != '00:00') {
      e = _kDayEnd;
    }
    final crossed =
        started != null && started.isNotEmpty && _crossesMidnight(started, e);
    try {
      if (crossed) {
        await _splitAtMidnight(todo: todo, recordId: recordId, endHHMM: e);
      } else {
        await SupabaseService.finishTimeRecord(recordId, e);
      }
    } catch (_) {
      if (mounted) {
        setState(() => _timerBusy.remove(todoId));
        _showSnack('타이머를 멈추지 못했어요');
      }
      return;
    }
    // 저장은 끝났으니 화면이 사라졌어도(!mounted) 센다 — 그래서 아래 mounted 확인보다 먼저.
    _trackTimeRecorded(TimeRecordSource.timer, started, e);
    if (!mounted) return;
    _timerBusy.remove(todoId);
    _timerStartTimes.remove(todoId);
    if (_activeRecordIds.length <= 1) {
      _elapsedTicker?.cancel();
      _elapsedTicker = null;
    }
    setState(() {
      _activeRecordIds.remove(todoId);
      // 자정을 넘겨 나눈 경우엔 _splitAtMidnight가 이미 23:59로 닫아놨다.
      // 여기서 e(예: 01:30)로 덮으면 그 처리가 도로 지워진다.
      if (crossed) return;
      final list = _timeRecords[todoId];
      if (list != null) {
        final idx = list.indexWhere((r) => r.id == recordId);
        if (idx != -1) list[idx] = list[idx].copyWith(endTime: e);
      }
    });
    _refreshTimerBanner();
    _refreshNudge(); // 타이머 종료 → nudge 다시 켜질 수 있음
    if (crossed) _showSnack('자정을 넘겨서 $_kDayEnd 까지와 다음날 00:00~$e 로 나눴어요');
    unawaited(_checkSharePrompt(SharePromptTrigger.timerStop));
  }

  // 현재 실행 중인 모든 타이머를 모아 상단 알림 배너를 갱신.
  // 종료 깜빡 잊는 걸 방지 — 진행 중이면 폰 상단에 계속 표시됨.
  void _refreshTimerBanner() {
    if (kIsWeb) return;
    final active = <ActiveTimer>[];
    for (final entry in _activeRecordIds.entries) {
      final todoId = entry.key;
      final recordId = entry.value;
      // todo 텍스트 찾기 (모든 날짜 스캔, 보통 한 자리)
      String? todoText;
      for (final list in _byDate.values) {
        for (final t in list) {
          if (t.id == todoId) {
            todoText = t.text;
            break;
          }
        }
        if (todoText != null) break;
      }
      if (todoText == null) continue;
      // 시작 시각 찾기
      final rec = _timeRecords[todoId]
          ?.firstWhere((r) => r.id == recordId, orElse: () => TimeRecord(todoId: todoId, startTime: ''));
      final start = rec?.startTime ?? '';
      if (start.isEmpty) continue;
      active.add(ActiveTimer(todoText: todoText, startTime: start));
    }
    NotificationService.instance.showActiveTimers(active);
  }

  // 타이머 실행 중 경과 시간 레이블
  String _elapsedLabel(int todoId, String startTime) {
    final startedAt = _timerStartTimes[todoId];
    if (startedAt == null) return '$startTime~ 진행중';
    final min = DateTime.now().difference(startedAt).inMinutes;
    return min > 0 ? '$startTime~ +$min분' : '$startTime~ 방금';
  }

  // 시간 기록 뱃지 텍스트
  String _timeBadgeLabel(int todoId) {
    final records = _timeRecords[todoId] ?? [];
    final activeId = _activeRecordIds[todoId];

    if (activeId != null) {
      final active = records.lastWhere((r) => r.id == activeId,
          orElse: () => TimeRecord(todoId: todoId, startTime: ''));
      return _elapsedLabel(todoId, active.startTime);
    }
    if (records.isEmpty) return '';
    final first = records.first;
    final firstLabel = first.endTime != null
        ? '${first.startTime}~${first.endTime}'
        : first.startTime;
    if (records.length == 1) return firstLabel;
    return '$firstLabel +${records.length - 1}';
  }

  bool _hasTimeRecords(int todoId) =>
      (_timeRecords[todoId]?.isNotEmpty ?? false) ||
      _activeRecordIds.containsKey(todoId);

  // 공통 스낵바 — 실패를 조용히 삼키지 않고 사용자에게 알린다.
  void _showSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  // ─── 밀린 투두 가져오기 ──────────────────────────────────────────────────────
  // 선택한 날짜 "이전"의 모든 미완료 할 일을 오늘로 가져온다. 원본은 그 날에서
  // 빠진다(복사가 아니라 이동) — 지난 날에 미완료가 계속 쌓여 보이지 않게.
  //
  // 단, **시간 기록이 달린 할 일은 옮기지 않고 복사한다.** 시간 기록은 자체
  // 날짜가 없고 todo의 date를 따라가서, 옮기면 그 날 플래너에서 시간 블록이
  // 사라지고 오늘 하지도 않은 블록이 생긴다. 실제로 일한 기록은 그 날에 남긴다.
  Future<void> _pullOverdue() async {
    // ⚠️ 연타 방지. 아래 existing(중복 제거용 스냅샷)은 **직전 배치의 결과가
    // 반영된 뒤에만** 유효하다. 왕복이 끝나기 전에 또 누르면 두 실행이 같은
    // 스냅샷을 읽어 동일한 항목을 두 번 넣는다.
    if (_copying) return;
    // 처리 중(await)에 페이지를 넘기면 _selKey가 바뀐다.
    // 시작 시점의 날짜키를 고정해, 완료 후 리스트도 그 날짜에 넣는다.
    final targetKey = _selKey;
    // 같은 내용이 여러 날에 밀려 중복돼 있을 수 있으니 텍스트로 중복 제거하고,
    // 이미 오늘 목록에 있는 내용은 건너뛴다(반복 클릭 시 중복 방지 포함).
    final existing = (_byDate[targetKey] ?? []).map((t) => t.text).toSet();
    final seen = <String>{};
    final overdue = <Todo>[];
    // 날짜키(YYYY-MM-DD)는 사전순 = 시간순 → 오래된 날부터 모은다.
    final pastKeys = _byDate.keys
        .where((k) => k.compareTo(targetKey) < 0)
        .toList()
      ..sort();
    for (final k in pastKeys) {
      for (final t in (_byDate[k] ?? [])) {
        if (t.done || t.id == null) continue;
        if (existing.contains(t.text)) continue;
        if (!seen.add(t.text)) continue;
        overdue.add(t);
      }
    }
    if (!mounted) return;
    if (overdue.isEmpty) {
      _showSnack('가져올 밀린 할 일이 없어요');
      return;
    }
    setState(() => _copying = true);
    try {
      // 시간 기록이 있는 것 = 그 날 실제로 일한 것 → 원본을 그 날에 남긴다.
      final withRecords = await SupabaseService.todoIdsWithTimeRecords(
          overdue.map((t) => t.id!).toList());
      // 옮기는 것과 복사하는 것이 섞여도 **원래 보던 순서**가 유지되도록,
      // overdue에서의 위치를 그대로 order_index로 쓴다(둘을 따로 매기면
      // 옮긴 게 전부 앞으로, 복사한 게 전부 뒤로 몰려 순서가 뒤바뀐다).
      final base = await SupabaseService.nextOrderIndex(targetKey);
      final moveIds = <int>[], moveOrders = <int>[];
      final copyTexts = <String>[], copyOrders = <int>[];
      for (int i = 0; i < overdue.length; i++) {
        final t = overdue[i];
        if (withRecords.contains(t.id)) {
          copyTexts.add(t.text);
          copyOrders.add(base + i);
        } else {
          moveIds.add(t.id!);
          moveOrders.add(base + i);
        }
      }

      final moved = await SupabaseService.moveTodosToDate(moveIds, targetKey,
          orderIndexes: moveOrders);
      final created = await SupabaseService.createTodosBatch(
          copyTexts, targetKey,
          orderIndexes: copyOrders);
      if (!mounted) return;

      setState(() {
        // 옮긴 것은 원래 날짜 목록에서 제거
        final movedIds = moved.map((t) => t.id).toSet();
        for (final k in pastKeys) {
          _byDate[k]?.removeWhere((t) => movedIds.contains(t.id));
        }
        // 화면 순서도 DB 정렬(order_index)과 똑같이 맞춘다 — 안 그러면
        // 가져온 직후와 앱 재시작 후의 순서가 달라 보인다.
        final merged = [...moved, ...created]
          ..sort((a, b) => a.orderIndex.compareTo(b.orderIndex));
        _byDate.putIfAbsent(targetKey, () => []).addAll(merged);
      });
      // 날짜가 바뀌었어도 nudge는 "가져온 날짜" 기준으로 판단해야 한다.
      _refreshNudge(dateKey: targetKey);
      final n = moved.length + created.length;
      _showSnack(created.isEmpty
          ? '밀린 할 일 $n개 가져왔어요'
          : '밀린 할 일 $n개 가져왔어요 (시간 기록 있는 ${created.length}개는 원본 유지)');
    } catch (e) {
      if (!mounted) return;
      _showSnack('가져오지 못했어요. 다시 시도해주세요');
    } finally {
      if (mounted) setState(() => _copying = false);
    }
  }

  // ─── 지난주 같은 요일 불러오기 ───────────────────────────────────────────────
  // 보고 있는 날짜의 7일 전 할 일 목록을 이 날짜로 **복사**한다(원본은 그대로).
  // 근무·헬스처럼 매주 반복되는 일과를 매일 다시 적지 않게 하려는 것.
  //
  // 밀린 할 일 가져오기와 다른 점: 저쪽은 못 끝낸 일을 **옮기고**, 이쪽은 끝냈든
  // 아니든 그날 목록을 미완료 상태로 새로 만든다. 시간 기록은 복사하지 않는다 —
  // 시간 기록은 "실제로 한 일"이라 미리 넣으면 플래너에 하지 않은 블록이 생긴다.
  String get _lastWeekLabel {
    final d = lastWeekSameWeekday(_selectedDate);
    return '지난주 ${_dayLabels[d.weekday % 7]}요일';
  }

  // 빈 날 화면에 버튼을 보일지. 화면이 아는 범위에서만 판단한다(네트워크 없음).
  // 실제 복사는 서버에서 다시 읽으므로, 여기서 안 보여도 메뉴로는 불러올 수 있다.
  bool get _lastWeekHasTodos {
    final key = _key(lastWeekSameWeekday(_selectedDate));
    return (_byDate[key] ?? const []).any((t) => t.text.trim().isNotEmpty);
  }

  // entry: 어디서 눌렀는지(분석용) — 'menu' / 'empty_state'
  Future<void> _applyLastWeek({required String entry}) async {
    if (_copying) return; // 연타 방지 — _pullOverdue와 같은 이유
    // 처리 중(await)에 날짜가 바뀌어도 시작 시점의 날짜로 넣는다.
    final targetKey = _selKey;
    final sourceKey = _key(lastWeekSameWeekday(_selectedDate));
    final label = _lastWeekLabel;
    setState(() => _copying = true);
    try {
      final result = await copyTodosFromDate(
        sourceKey: sourceKey,
        targetKey: targetKey,
        readTodosForDate: SupabaseService.readTodosForDate,
        createTodosBatch: SupabaseService.createTodosBatch,
        localTarget: List.of(_byDate[targetKey] ?? const <Todo>[]),
      );
      if (result.created.isNotEmpty) {
        unawaited(AnalyticsService.templateApplied(
          count: result.created.length,
          skipped: result.skipped,
          entry: entry,
        ));
      }
      if (!mounted) return;
      if (result.created.isEmpty) {
        _showSnack(result.sourceEmpty
            ? '$label에는 할 일이 없어요'
            : '$label 할 일이 이미 다 있어요');
        return;
      }
      // 새 항목의 order_index는 전부 기존 항목보다 크다 → 맨 뒤에 붙이면
      // DB 정렬과 같아서 앱을 다시 켜도 순서가 그대로다.
      setState(() =>
          _byDate.putIfAbsent(targetKey, () => []).addAll(result.created));
      _refreshNudge(dateKey: targetKey);
      final n = result.created.length;
      _showSnack(result.skipped == 0
          ? '$label 할 일 $n개를 불러왔어요'
          : '$label 할 일 $n개를 불러왔어요 (이미 있는 ${result.skipped}개는 건너뜀)');
    } catch (e) {
      if (!mounted) return;
      _showSnack('불러오지 못했어요. 다시 시도해주세요');
    } finally {
      if (mounted) setState(() => _copying = false);
    }
  }

  // ─── 한 줄 입력 시험판 (#65) ─────────────────────────────────────────────────
  // kOneLineInputEnabled가 켜져 있을 때만 화면에 진입 줄이 생긴다(build 참조).
  // 문장을 풀고 확인받는 일은 전부 OneLineInputScreen 안에서 끝나고, 여기서는
  // 저장된 결과를 목록에 반영만 한다. 타이머·직접 입력 경로는 건드리지 않는다.
  Future<void> _openOneLineInput() async {
    // 화면이 떠 있는 동안에도 "어느 날짜에 넣는가"는 연 시점의 날짜로 고정한다.
    final targetKey = _selKey;
    final date = _selectedDate;
    final result = await Navigator.of(context).push<OneLineSaveResult>(
      MaterialPageRoute(
        builder: (_) => OneLineInputScreen(
          date: date,
          existingTodos: List.of(_byDate[targetKey] ?? const <Todo>[]),
          existingRecords: {
            for (final e in _timeRecords.entries) e.key: List.of(e.value),
          },
          // 위 둘은 이 날짜를 고른 시점의 값이다. 미리보기의 겹침 판정은 지금 서버에
          // 있는 기록으로 해야 해서(외부 비서도 같은 날짜에 기록을 넣는다) 새로 읽는다.
          refreshExisting: () async {
            final (todos, records) = await (
              SupabaseService.readTodosForDate(targetKey),
              SupabaseService.readTimeRecordsForDate(targetKey),
            ).wait;
            return (todos: todos, records: records);
          },
          onSave: (plan) => saveOneLinePlan(
            plan: plan,
            dateKey: targetKey,
            readTodosForDate: SupabaseService.readTodosForDate,
            createTodosBatch: SupabaseService.createTodosBatch,
            createTimeRecords: SupabaseService.createTimeRecordsBatch,
          ),
        ),
      ),
    );
    if (result == null || !mounted) return;
    setState(() {
      // 새로 만든 것만 더한다 — 이름이 같아 시간만 붙인 할 일은 이미 목록에 있다.
      final list = _byDate.putIfAbsent(targetKey, () => []);
      for (final t in result.todos) {
        if (!list.any((x) => x.id == t.id)) list.add(t);
      }
    });
    _refreshNudge(dateKey: targetKey);
    // 시간 기록은 서버에서 다시 읽는다. 저장 전 값이 캐시에 남아 있으면 그게 먼저 보인다.
    _recordsByDate.remove(targetKey);
    if (_selKey == targetKey) unawaited(_loadTimeRecordsForDate(targetKey));
    if (result.recordCount > 0) {
      _showSnack('시간 기록 ${result.recordCount}개를 저장했어요');
    } else if (result.createdCount > 0) {
      _showSnack('할 일 ${result.createdCount}개를 추가했어요');
    }
  }

  // 시간 기록 목록 바텀시트 (기록 확인 + 개별 삭제)
  Future<void> _showTimeRecords(Todo todo) async {
    if (todo.id == null) return;
    final records = List<TimeRecord>.from(_timeRecords[todo.id!] ?? []);
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 8),
            Container(
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                  color: Theme.of(context)
                      .colorScheme
                      .onSurface
                      .withOpacity(0.2),
                  borderRadius: BorderRadius.circular(2)),
            ),
            const SizedBox(height: 12),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Row(
                children: [
                  Expanded(
                    child: Text(todo.text,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 14, fontWeight: FontWeight.w600)),
                  ),
                  const SizedBox(width: 8),
                  Text('${records.length}회 기록',
                      style: TextStyle(
                          fontSize: 12,
                          color: Theme.of(context)
                              .colorScheme
                              .onSurface
                              .withOpacity(0.4))),
                ],
              ),
            ),
            const SizedBox(height: 8),
            ...records.map((r) => ListTile(
                  dense: true,
                  title: Text(
                    r.endTime != null
                        ? '${r.startTime} ~ ${r.endTime}'
                        : '${r.startTime} ~ 진행 중',
                    style: TextStyle(
                        fontSize: 13,
                        color: r.endTime == null
                            ? Theme.of(context).colorScheme.primary
                            : null),
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // 수정 버튼
                      IconButton(
                        icon: const Icon(Icons.edit_outlined, size: 18),
                        color: Theme.of(context)
                            .colorScheme
                            .onSurface
                            .withOpacity(0.45),
                        onPressed: () async {
                          Navigator.of(ctx).pop();
                          await _editTimeRecord(todo, r);
                        },
                      ),
                      // 삭제 버튼
                      IconButton(
                        icon: const Icon(Icons.delete_outline, size: 18),
                        color: Theme.of(context)
                            .colorScheme
                            .error
                            .withOpacity(0.6),
                        onPressed: () async {
                          Navigator.of(ctx).pop();
                          await SupabaseService.deleteTimeRecord(r.id!);
                          if (!mounted) return;
                          setState(() {
                            _timeRecords[todo.id!]
                                ?.removeWhere((x) => x.id == r.id);
                            if (_activeRecordIds[todo.id!] == r.id) {
                              _activeRecordIds.remove(todo.id!);
                              _timerStartTimes.remove(todo.id!);
                            }
                          });
                        },
                      ),
                    ],
                  ),
                )),
            // 수동 입력 추가 버튼
            ListTile(
              dense: true,
              leading: Icon(Icons.add,
                  size: 18,
                  color: Theme.of(context).colorScheme.primary),
              title: Text('직접 입력',
                  style: TextStyle(
                      fontSize: 13,
                      color: Theme.of(context).colorScheme.primary)),
              onTap: () async {
                Navigator.of(ctx).pop();
                await _addManualRecord(todo);
              },
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  // 수동으로 시간 기록 추가 (TimePicker)
  Future<void> _addManualRecord(Todo todo) async {
    if (todo.id == null || !mounted) return;
    final now = TimeOfDay.now();
    final startPicked = await showTimePicker(
      context: context,
      initialTime: now,
      helpText: '시작 시간',
    );
    if (startPicked == null || !mounted) return;
    final endPicked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(
          hour: (startPicked.hour + 1).clamp(0, 23),
          minute: startPicked.minute),
      helpText: '종료 시간',
    );
    if (!mounted) return;
    final s =
        '${startPicked.hour.toString().padLeft(2, '0')}:${startPicked.minute.toString().padLeft(2, '0')}';
    var e = endPicked != null
        ? '${endPicked.hour.toString().padLeft(2, '0')}:${endPicked.minute.toString().padLeft(2, '0')}'
        : null;

    // 끝을 00:00으로 고른 건 "자정까지 했다"는 뜻 → 그 날 23:59로 닫는다.
    // (그대로 두면 길이가 0이거나 음수라 플래너에서 사라진다)
    if (e == '00:00' && s != '00:00') e = _kDayEnd;

    // 끝이 시작보다 이르다 = 자정을 넘겼거나 오전/오후를 잘못 골랐거나.
    // 앱이 구분할 수 없으니 물어본다.
    var splitNeeded = false;
    if (e != null && _crossesMidnight(s, e)) {
      splitNeeded = await _askCrossedMidnight(s, e);
      if (!splitNeeded) return; // '시간 다시 고르기' → 저장하지 않고 종료
      if (!mounted) return;
    }

    var record = await SupabaseService.createTimeRecord(todo.id!, s);
    if (splitNeeded) {
      await _splitAtMidnight(
          todo: todo, recordId: record.id!, endHHMM: e!);
      _trackTimeRecorded(TimeRecordSource.manual, s, e);
      if (!mounted) return;
      setState(() => _timeRecords
          .putIfAbsent(todo.id!, () => [])
          .add(record.copyWith(endTime: _kDayEnd)));
      _showSnack('자정 기준으로 나눠서 기록했어요');
      return;
    }
    if (e != null) {
      await SupabaseService.finishTimeRecord(record.id!, e);
      record = record.copyWith(endTime: e);
      _trackTimeRecorded(TimeRecordSource.manual, s, e);
    }
    // 끝 시각 없이 추가한 건 여기서 세지 않는다 — 아래에서 진행 중 타이머가 되고,
    // ⏹로 멈출 때 _stopTimer가 센다(그때는 source가 timer로 잡힌다).
    if (!mounted) return;
    setState(() {
      _timeRecords.putIfAbsent(todo.id!, () => []).add(record);
      // 종료 시간 없이 추가 → 진행 중 상태로 등록
      if (e == null && record.id != null) {
        _activeRecordIds[todo.id!] = record.id!;
        _timerStartTimes[todo.id!] = DateTime.now();
        _elapsedTicker ??= Timer.periodic(const Duration(seconds: 30), (_) {
          if (!mounted) return;
          if (_activeRecordIds.isNotEmpty) {
            setState(() {});
            _refreshTimerBanner();
          }
        });
      }
    });
  }

  // 기존 시간 기록 수정 (시작/종료 시간 변경)
  Future<void> _editTimeRecord(Todo todo, TimeRecord record) async {
    if (todo.id == null || record.id == null || !mounted) return;

    // 시작 시간 수정
    final startParts = record.startTime.split(':');
    final startPicked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(
        hour: int.parse(startParts[0]),
        minute: int.parse(startParts[1]),
      ),
      helpText: '시작 시간 수정',
    );
    if (startPicked == null || !mounted) return;

    // 종료 시간 수정
    TimeOfDay? endInitial;
    if (record.endTime != null) {
      final endParts = record.endTime!.split(':');
      endInitial = TimeOfDay(
        hour: int.parse(endParts[0]),
        minute: int.parse(endParts[1]),
      );
    } else {
      endInitial = TimeOfDay(
        hour: (startPicked.hour + 1).clamp(0, 23),
        minute: startPicked.minute,
      );
    }
    final endPicked = await showTimePicker(
      context: context,
      initialTime: endInitial,
      helpText: '종료 시간 수정',
    );
    if (!mounted) return;

    final s =
        '${startPicked.hour.toString().padLeft(2, '0')}:${startPicked.minute.toString().padLeft(2, '0')}';
    var e = endPicked != null
        ? '${endPicked.hour.toString().padLeft(2, '0')}:${endPicked.minute.toString().padLeft(2, '0')}'
        : record.endTime;

    // 추가할 때와 같은 규칙 — 00:00은 '자정까지'로, 끝이 더 이르면 물어본다.
    if (e == '00:00' && s != '00:00') e = _kDayEnd;
    if (e != null && _crossesMidnight(s, e)) {
      final split = await _askCrossedMidnight(s, e);
      if (!split || !mounted) return; // 안 나눌 거면 수정하지 않고 종료
      await SupabaseService.updateTimeRecord(record.id!, s, _kDayEnd);
      await _splitAtMidnight(
          todo: todo, recordId: record.id!, endHHMM: e);
      if (!mounted) return;
      _loadTimeRecordsForDate(_selKey);
      _showSnack('자정 기준으로 나눠서 기록했어요');
      return;
    }

    await SupabaseService.updateTimeRecord(record.id!, s, e);
    if (!mounted) return;
    // startTime도 바뀌므로 DB에서 재로딩
    _loadTimeRecordsForDate(_selKey);
  }

  // _setTime은 레거시 todo.startTime 필드를 사용하지 않으므로 제거됨.
  // 수동 입력은 _addManualRecord, 목록 조회는 _showTimeRecords 사용.
  void _openPlanner({
    PlannerShareEntry entry = PlannerShareEntry.plannerButton,
    PlannerShareFormat? autoShare,
  }) {
    final closed = Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => PlannerScreen(
        date: _selectedDate,
        todos: _selTodos,
        timeRecords: _timeRecords,
        entry: entry,
        autoShare: autoShare,
      ),
    ));
    // 플래너에서 오늘 것을 공유하고 돌아왔으면 떠 있던 하루 끝 카드를 내린다 (#99 — 조건 ③).
    if (kSharePromptEnabled) {
      unawaited(closed.then((_) => _dropSharePromptIfShared()));
    }
  }

  // ─── 하루 끝 "오늘 한 장" 카드 (#99) ─────────────────────────────────────────
  // kSharePromptEnabled가 꺼져 있으면 이 묶음은 아무 일도 하지 않는다 — 판단도, 서버 읽기도,
  // 기기에 적는 것도, 계측도 없다. 띄울지 정하는 규칙은 utils/share_prompt.dart, 값을 모으고
  // 적는 일은 services/share_prompt_service.dart에 있고, 여기는 "언제 물어볼지"와
  // "어디에 놓을지"만 안다.
  //
  // 물어보는 때는 둘이다(docs/research/2026-12-12_share_loop.md 2.2절): ▶ 타이머를 멈춘
  // 직후(timer_stop), 그리고 화면이 열렸을 때(evening_open — 처음 읽기를 마쳤을 때와 켜 둔
  // 앱으로 돌아왔을 때). **오늘 날짜를 보고 있을 때만** 묻는다 — 카드는 오늘 목록 위에 놓이고,
  // 다른 날을 보고 있는 사람에게 '오늘 한 장'을 내밀지 않는다.
  Future<void> _checkSharePrompt(SharePromptTrigger trigger) async {
    if (!kSharePromptEnabled) return;
    // 판단(evaluate)과 같은 시계로 본 오늘.
    final todayKey = SharePromptService.todayKey();
    // 어제 띄운 카드를 닫지도 공유하지도 않은 채 날이 바뀌었으면 버린다 — 쥐고 있으면, 앱을
    // 끄지 않고 하루를 넘긴 사람에게는 다음 날 저녁에 묻지 못한다(아래 줄에서 돌아간다).
    if (_sharePrompt != null && _sharePrompt!.dayKey != todayKey) {
      setState(() => _sharePrompt = null);
    }
    if (_sharePrompt != null || _sharePromptChecking) return;
    // 이 화면 위에 다른 화면이 덮여 있으면(플래너 · 창) 묻지 않는다 — 가려져 보이지 않는
    // 카드를 '보였다'고 세지 않게. 덮은 것이 걷힌 뒤 다음에 물을 때 본다.
    if (_coveredByAnotherRoute) return;
    // 오늘의 기록을 아직 못 읽었으면(null) 묻지 않는다 — 다음 기회에 다시 본다.
    final records = _recordsByDate[todayKey];
    if (_selKey != todayKey || records == null) return;
    _sharePromptChecking = true;
    try {
      final offer = await SharePromptService.evaluate(
        trigger: trigger,
        todayRecords: records.values.expand((list) => list),
        readRecordsBetween: SupabaseService.readTimeRecordsBetween,
      );
      // 서버를 읽는 사이에 다른 날짜로 넘어갔거나 다른 화면이 덮였으면 띄우지 않는다 —
      // 보이지 않은 카드를 '보였다'고 세지 않게.
      if (offer == null || !mounted || _selKey != offer.dayKey) return;
      if (_coveredByAnotherRoute) return;
      setState(() => _sharePrompt = offer);
      unawaited(SharePromptService.noteShown(offer));
    } catch (_) {
      // 카드는 덤이다. 띄울지 정하다 난 오류(서버 · 기기 저장소)로 투두 화면을 건드리지 않는다.
    } finally {
      _sharePromptChecking = false;
    }
  }

  bool get _coveredByAnotherRoute =>
      ModalRoute.of(context)?.isCurrent == false;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // initState가 kSharePromptEnabled일 때만 등록한다 — 꺼져 있으면 불리지 않는다.
    if (state == AppLifecycleState.resumed) {
      unawaited(_checkSharePrompt(SharePromptTrigger.eveningOpen));
    }
  }

  // 지금 그릴 카드. 오늘 목록을 보고 있고, 오늘 기록이 여전히 카드를 띄울 만큼일 때만 —
  // 날이 바뀌었거나(자정) 기록 달린 할 일을 지워 모자라졌으면 그리지 않는다.
  SharePromptOffer? get _visibleSharePrompt {
    final offer = _sharePrompt;
    if (offer == null) return null;
    if (offer.dayKey != _selKey) return null;
    if (offer.dayKey != SharePromptService.todayKey()) return null;
    if (_selRecordedMinutes < kSharePromptMinMinutes) return null;
    return offer;
  }

  // 보고 있는 날짜의 기록 합계(분) — 플래너 버튼이 플래너에 넘기는 바로 그 기록으로 센다.
  int get _selRecordedMinutes =>
      recordedMinutesOfDay(_timeRecords.values.expand((list) => list));

  void _dismissSharePrompt() {
    final offer = _sharePrompt;
    if (offer == null) return;
    setState(() => _sharePrompt = null);
    unawaited(SharePromptService.noteDismissed(offer));
  }

  // [공유] — 오늘의 플래너 화면을 열고 거기서 곧바로 공유를 시작한다. 새로 그리는 길은 없다:
  // 플래너 버튼이 여는 것과 같은 화면이, 그 화면의 공유 버튼과 같은 함수로 내보낸다.
  //
  // 형식은 스토리용이다(스토리용이 꺼진 빌드에서는 원본). 이 카드가 권하는 것이 "스토리에 하루
  // 한 장"이고, 스토리 화면에서 위아래가 안 가리고 `▶ Noting` 이름표가 붙는 것은 스토리용뿐이다.
  // 원본으로 보내려면 공유 창을 닫고 그 화면의 공유 버튼을 누르면 된다.
  void _shareFromPrompt() {
    final offer = _visibleSharePrompt;
    if (offer == null) return;
    setState(() => _sharePrompt = null);
    unawaited(SharePromptService.noteTapped(offer));
    _openPlanner(
      entry: PlannerShareEntry.endOfDayCard,
      autoShare: kStoryShareEnabled
          ? PlannerShareFormat.story
          : PlannerShareFormat.original,
    );
  }

  void _dropSharePromptIfShared() {
    final offer = _sharePrompt;
    if (offer == null || !mounted) return;
    if (SharePromptService.sharedInThisRun(offer.dayKey)) {
      setState(() => _sharePrompt = null);
    }
  }

  Future<bool> _confirmDelete() async {
    return await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            backgroundColor: Theme.of(context).colorScheme.surface,
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: const Text('할 일 삭제',
                style:
                    TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
            content: const Text('이 할 일을 삭제할까요?',
                style: TextStyle(fontSize: 14)),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: Text('취소',
                    style: TextStyle(
                        color: Theme.of(context)
                            .colorScheme
                            .onSurface
                            .withOpacity(0.5))),
              ),
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(true),
                child: Text('삭제',
                    style: TextStyle(
                        color: Theme.of(context).colorScheme.error)),
              ),
            ],
          ),
        ) ??
        false;
  }

  // ─── 재정렬 ──────────────────────────────────────────────────────────────────
  Future<void> _onReorder(int oldIndex, int newIndex) async {
    if (_reordering) return;
    if (newIndex > oldIndex) newIndex--;
    // 재정렬 대상 날짜를 고정 — 아래 await 뒤에 _selKey를 다시 읽지 않는다.
    final targetKey = _selKey;
    final before = List.of(_selTodos); // 실패 시 되돌릴 원래 순서
    final todos = List.of(_selTodos);
    final item = todos.removeAt(oldIndex);
    todos.insert(newIndex, item);

    setState(() {
      _reordering = true;
      _byDate[targetKey] = todos;
    });

    try {
      // 배치 업데이트
      await Future.wait(todos.asMap().entries.map(
            (e) => SupabaseService.updateTodoOrderIndex(e.value.id!, e.key),
          ));
    } catch (e) {
      if (!mounted) return;
      // 서버 반영에 실패했으면 화면도 원래 순서로 되돌린다 — 안 그러면
      // 다음 실행 때 순서가 달라져 "왜 바뀌었지"가 된다.
      setState(() => _byDate[targetKey] = before);
      _showSnack('순서를 저장하지 못했어요');
    } finally {
      if (mounted) setState(() => _reordering = false);
    }
  }

  // ─── 빌드 ──────────────────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    _lastBuildCtx = context;
    _maybeStartCoach(context);
    return GestureDetector(
      onTap: () {
        FocusScope.of(context).unfocus();
        // 외부 탭 시 편집 내용 날리지 않고 자동 저장 (오작동 방지)
        _commitEditingIfAny();
      },
      behavior: HitTestBehavior.translucent,
      child: Column(
        children: [
          _buildMonthHeader(),
          _buildWeekPager(),
          _buildDateBar(),
          Divider(
              height: 1,
              thickness: 0.5,
              color: Theme.of(context).dividerColor),
          if (_loading)
            const Expanded(child: Center(child: CircularProgressIndicator()))
          else
            Expanded(child: _buildTodoList()),
          // 한 줄 입력 시험판(#65) — 플래그가 꺼져 있으면 이 줄은 화면에 없다.
          if (kOneLineInputEnabled && !_loading)
            OneLineEntryBar(onTap: () => unawaited(_openOneLineInput())),
          _buildAddBar(),
        ],
      ),
    );
  }

  // ─── 월 헤더 ─────────────────────────────────────────────────────────────────
  Widget _buildMonthHeader() {
    final landscape =
        MediaQuery.of(context).orientation == Orientation.landscape;
    final btn = landscape ? 34.0 : 44.0;
    // 복사 진행 중에는 날짜를 못 바꾸게 잠근다(비활성 색으로도 보이게).
    Widget chevron(IconData icon, VoidCallback onTap) => SizedBox(
          width: btn,
          height: btn,
          child: IconButton(
            padding: EdgeInsets.zero,
            icon: Icon(icon, size: 22),
            color: Theme.of(context)
                .colorScheme
                .onSurface
                .withOpacity(_dateLocked ? 0.15 : 0.4),
            onPressed: _dateLocked ? null : onTap,
          ),
        );
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 2, 4, 0),
      child: Row(
        children: [
          // previousPage/nextPage를 직접 부르면 _selectedDate가 280ms 뒤에야
          // 갱신돼, 그 사이 누른 복사/추가가 이전 날짜로 들어갔다. _jumpWeek은
          // 날짜를 먼저 갱신하고 애니메이션을 건다.
          chevron(Icons.chevron_left, () => _jumpWeek(-1)),
          Expanded(
            child: Center(
              child: Text(
                '${_selectedDate.year}년 ${_selectedDate.month}월',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: Theme.of(context).colorScheme.onSurface,
                ),
              ),
            ),
          ),
          chevron(Icons.chevron_right, () => _jumpWeek(1)),
        ],
      ),
    );
  }

  // ─── 주간 달력 ───────────────────────────────────────────────────────────────
  Widget _buildWeekPager() {
    final landscape =
        MediaQuery.of(context).orientation == Orientation.landscape;
    return SizedBox(
      height: landscape ? 56 : 80,
      child: PageView.builder(
        controller: _pageController,
        onPageChanged: _onPageChanged,
        // 복사 진행 중에는 스와이프로도 날짜가 안 바뀌게 — 화살표/날짜 탭만
        // 막으면 스와이프로 빠져나갈 수 있다.
        physics: _dateLocked
            ? const NeverScrollableScrollPhysics()
            : const AlwaysScrollableScrollPhysics(),
        itemBuilder: (_, page) => _buildWeekRow(_weekStart(page)),
      ),
    );
  }

  Widget _buildWeekRow(DateTime sunday) {
    final landscape =
        MediaQuery.of(context).orientation == Orientation.landscape;
    final circle = landscape ? 28.0 : 36.0;
    final gapTop = landscape ? 3.0 : 6.0;
    final gapBot = landscape ? 2.0 : 5.0;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Row(
        children: List.generate(7, (i) {
          final day = sunday.add(Duration(days: i));
          final dk = _key(day);
          final isSelected = dk == _selKey;
          final isToday = dk == _key(_today());
          final hasTodo = _byDate[dk]?.any((t) => !t.done) ?? false;

          final Color labelColor = i == 0
              ? Theme.of(context).colorScheme.error.withOpacity(0.7)
              : i == 6
                  ? Colors.blue.withOpacity(0.65)
                  : Theme.of(context).colorScheme.onSurface.withOpacity(0.4);
          final Color numColor = i == 0
              ? Theme.of(context).colorScheme.error
              : i == 6
                  ? Colors.blue
                  : Theme.of(context).colorScheme.onSurface;

          return Expanded(
            child: GestureDetector(
              onTap: () => _selectDay(day),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(_dayLabels[i],
                      style: TextStyle(fontSize: 11, color: labelColor)),
                  SizedBox(height: gapTop),
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    width: circle,
                    height: circle,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: isSelected
                          ? Theme.of(context).colorScheme.primary
                          : Colors.transparent,
                      border: isToday && !isSelected
                          ? Border.all(
                              color: Theme.of(context).colorScheme.primary,
                              width: 1.5)
                          : null,
                    ),
                    child: Center(
                      child: Text(
                        '${day.day}',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: isSelected || isToday
                              ? FontWeight.w700
                              : FontWeight.w400,
                          color: isSelected ? Colors.white : numColor,
                        ),
                      ),
                    ),
                  ),
                  SizedBox(height: gapBot),
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    width: 4,
                    height: 4,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: hasTodo
                          ? (isSelected
                              ? Colors.white.withOpacity(0.8)
                              : Theme.of(context)
                                  .colorScheme
                                  .primary
                                  .withOpacity(0.55))
                          : Colors.transparent,
                    ),
                  ),
                ],
              ),
            ),
          );
        }),
      ),
    );
  }

  // ─── 날짜 제목 ───────────────────────────────────────────────────────────────
  Widget _buildDateBar() {
    final todos = _selTodos;
    final done = todos.where((t) => t.done).length;
    final total = todos.length;
    final todayKey = _key(_today());
    final tomorrowKey = _key(_today().add(const Duration(days: 1)));
    const weekdayKo = ['월', '화', '수', '목', '금', '토', '일'];
    final wd = weekdayKo[_selectedDate.weekday - 1];
    final prefix = _selKey == todayKey
        ? '오늘 · '
        : _selKey == tomorrowKey
            ? '내일 · '
            : '';
    final dateStr =
        '$prefix${_selectedDate.month}월 ${_selectedDate.day}일 $wd요일';

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 12, 10),
      child: Row(
        children: [
          Text(dateStr,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: Theme.of(context).colorScheme.onSurface,
              )),
          if (total > 0) ...[
            const SizedBox(width: 8),
            Text('$done/$total 완료',
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context)
                      .colorScheme
                      .onSurface
                      .withOpacity(0.38),
                )),
          ],
          const Spacer(),
          buildCoachMark(
            context: context,
            key: _copyKey,
            title: '할 일 가져오기',
            description: '못 끝낸 할 일을 이 날로 옮기거나,\n지난주 같은 요일의 할 일을 불러와요.',
            targetShapeBorder: const CircleBorder(),
            child: TodoImportMenu(
              busy: _copying,
              lastWeekLabel: _lastWeekLabel,
              onSelected: (action) {
                if (action == TodoImportAction.overdue) {
                  unawaited(_pullOverdue());
                } else {
                  unawaited(_applyLastWeek(entry: 'menu'));
                }
              },
            ),
          ),
          buildCoachMark(
            context: context,
            key: _plannerKey,
            title: '플래너',
            description: '하루를 색깔 시간표로 만들어\n인스타 스토리 등에 바로 공유할 수 있어요.',
            targetShapeBorder: const RoundedRectangleBorder(
              borderRadius: BorderRadius.all(Radius.circular(10)),
            ),
            child: TextButton.icon(
              onPressed: _openPlanner,
              icon: const Icon(Icons.grid_view_rounded, size: 15),
              label: const Text('플래너'),
              style: TextButton.styleFrom(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                visualDensity: VisualDensity.compact,
                textStyle: const TextStyle(
                    fontSize: 12, fontWeight: FontWeight.w600),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ─── 투두 리스트 (ReorderableListView) ──────────────────────────────────────
  Widget _buildTodoList() {
    final todos = _selTodos;
    if (todos.isEmpty) {
      return TodoEmptyState(
        lastWeekLabel: _lastWeekHasTodos ? _lastWeekLabel : null,
        busy: _copying,
        onLoadLastWeek: () => unawaited(_applyLastWeek(entry: 'empty_state')),
      );
    }

    final prompt = _visibleSharePrompt;
    return ReorderableListView.builder(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
      buildDefaultDragHandles: false,
      // 하루 끝 "오늘 한 장" 카드(#99) — 목록 맨 위에서 목록과 같이 밀려 올라간다.
      header: prompt == null
          ? null
          : SharePromptCard(
              recordedMinutes: _selRecordedMinutes,
              onShare: _shareFromPrompt,
              onClose: _dismissSharePrompt,
            ),
      itemCount: todos.length,
      onReorder: _onReorder,
      itemBuilder: (_, index) {
        final todo = todos[index];
        return _buildItem(todo, index);
      },
    );
  }

  Widget _buildItem(Todo todo, int index) {
    final eid = '${todo.date}:${todo.id}';
    final isEditing = _editingId == eid;
    final plannerColor = plannerColorAt(index);

    // 항목을 길게 누르면 바로 드래그해서 순서를 바꿀 수 있다 (핸들 없음).
    return ReorderableDelayedDragStartListener(
      key: ValueKey('todo-${todo.id}'),
      index: index,
      child: Dismissible(
        key: ValueKey('todo-dismiss-${todo.id}'),
        direction: DismissDirection.endToStart,
        // ReorderableListView 안에서 Dismissible이 실제로 dismiss되면
        // "A dismissed Dismissible widget is still part of the tree" 에러가
        // 특정 타이밍에 재발한다. 그래서 confirmDismiss에서 직접 삭제하고
        // 항상 false를 반환해 Dismissible이 스스로 dismiss되지 않게 한다.
        // 항목은 _deleteTodo의 setState로 리스트에서 즉시 빠져 rebuild로 사라진다.
        confirmDismiss: (_) async {
          final ok = await _confirmDelete();
          if (ok) unawaited(_deleteTodo(todo));
          return false;
        },
        background: Container(
          alignment: Alignment.centerRight,
          padding: const EdgeInsets.only(right: 8),
          child: Icon(Icons.delete_outline,
              size: 18,
              color: Theme.of(context).colorScheme.error.withOpacity(0.55)),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              // 체크박스
              GestureDetector(
              onTap: () => _toggleDone(todo),
              child: _buildCircleCheck(todo.done),
            ),
            const SizedBox(width: 14),
            // 타이머 버튼 + 시간 뱃지
            if (!isEditing) ...[
              const SizedBox(width: 4),
              // ▶/⏹ 타이머 버튼 (36px 터치 타겟)
              _buildTimerButton(todo, index, plannerColor),
              // 시간 기록 뱃지 (기록이 있거나 타이머 실행 중일 때)
              if (todo.id != null && _hasTimeRecords(todo.id!)) ...[
                const SizedBox(width: 4),
                GestureDetector(
                  onTap: () => _showTimeRecords(todo),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: plannerColor.withOpacity(
                          _isRunning(todo.id!) ? 0.22 : 0.15),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      _timeBadgeLabel(todo.id!),
                      style: TextStyle(
                        fontSize: 10,
                        color: plannerColor,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ],
            ],
            const SizedBox(width: 4),
            Expanded(
              child: isEditing
                  ? Row(children: [
                      Expanded(
                        child: TextField(
                          controller: _editController,
                          focusNode: _editFocus,
                          autofocus: true,
                          textInputAction: TextInputAction.done,
                          keyboardType: TextInputType.multiline,
                          style: TextStyle(
                            fontSize: 15,
                            color: Theme.of(context).colorScheme.onSurface,
                          ),
                          decoration: const InputDecoration(
                            border: InputBorder.none,
                            isDense: true,
                            contentPadding: EdgeInsets.zero,
                          ),
                          onSubmitted: (_) => _saveEdit(todo),
                        ),
                      ),
                      GestureDetector(
                        onTap: () => _saveEdit(todo),
                        child: Padding(
                          padding: const EdgeInsets.only(left: 8),
                          child: Icon(Icons.check_rounded,
                              size: 20,
                              color: Theme.of(context).colorScheme.primary),
                        ),
                      ),
                    ])
                  : GestureDetector(
                      onTap: () {
                        _editController.text = todo.text;
                        setState(() => _editingId = eid);
                        WidgetsBinding.instance.addPostFrameCallback(
                            (_) => _editFocus.requestFocus());
                      },
                      child: Text(
                        todo.text,
                        style: TextStyle(
                          fontSize: 15,
                          height: 1.45,
                          color: todo.done
                              ? Theme.of(context)
                                  .colorScheme
                                  .onSurface
                                  .withOpacity(0.3)
                              : Theme.of(context)
                                  .colorScheme
                                  .onSurface
                                  .withOpacity(0.88),
                          decoration: todo.done
                              ? TextDecoration.lineThrough
                              : TextDecoration.none,
                          decorationColor: Theme.of(context)
                              .colorScheme
                              .onSurface
                              .withOpacity(0.3),
                        ),
                      ),
                    ),
            ),
            // 플래너 색상 점
            Padding(
              padding: const EdgeInsets.only(left: 8),
              child: Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: plannerColor,
                  shape: BoxShape.circle,
                ),
              ),
            ),
            ],
          ),
        ),
      ),
    );
  }

  // ▶/⏹ 타이머 버튼. 첫 항목(index 0)에는 코치마크를 단다.
  Widget _buildTimerButton(Todo todo, int index, Color plannerColor) {
    final running = todo.id != null && _isRunning(todo.id!);
    final busy = todo.id != null && _timerBusy.contains(todo.id!);
    final button = GestureDetector(
      // busy면 탭을 아예 무시 — 왕복 중 재탭이 고아 TimeRecord를 만들었다.
      onTap: busy ? null : () => running ? _stopTimer(todo) : _startTimer(todo),
      behavior: HitTestBehavior.opaque,
      child: SizedBox(
        width: 36,
        height: 36,
        child: Center(
          child: busy
              ? SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: plannerColor),
                )
              : Icon(
                  running
                      ? Icons.stop_circle_outlined
                      : Icons.play_circle_outline,
                  size: 18,
                  color: running
                      ? plannerColor
                      : Theme.of(context)
                          .colorScheme
                          .onSurface
                          .withOpacity(0.22),
                ),
        ),
      ),
    );
    if (index != 0) return button;
    return buildCoachMark(
      context: context,
      key: _timerKey,
      title: '타이머로 시간 기록',
      description: '▶ 를 누르면 시작 시각이 기록되고,\n다시 누르면 종료까지 자동 저장돼요.',
      targetShapeBorder: const CircleBorder(),
      child: button,
    );
  }

  Widget _buildCircleCheck(bool done) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      width: 22,
      height: 22,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: done
            ? Theme.of(context).colorScheme.primary
            : Colors.transparent,
        border: Border.all(
          color: done
              ? Theme.of(context).colorScheme.primary
              : Theme.of(context).colorScheme.onSurface.withOpacity(0.22),
          width: 1.5,
        ),
      ),
      child: done
          ? const Icon(Icons.check_rounded, size: 13, color: Colors.white)
          : null,
    );
  }

  // ─── 하단 입력창 ─────────────────────────────────────────────────────────────
  Widget _buildAddBar() {
    return buildCoachMark(
      context: context,
      key: _addKey,
      title: '할 일 추가',
      description: '여기에 오늘 할 일을 적어 추가해요.',
      targetShapeBorder: const RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(12)),
      ),
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surface,
          border: Border(
            top: BorderSide(
                color: Theme.of(context).dividerColor, width: 0.5),
          ),
        ),
        child: SafeArea(
          top: false,
          child: Row(
            children: [
            _buildCircleCheck(false),
            const SizedBox(width: 14),
            Expanded(
              child: TextField(
                controller: _addController,
                focusNode: _addFocus,
                textInputAction: TextInputAction.done,
                keyboardType: TextInputType.multiline,
                style: TextStyle(
                  fontSize: 15,
                  color: Theme.of(context).colorScheme.onSurface,
                ),
                decoration: InputDecoration(
                  hintText: '할 일 추가...',
                  hintStyle: TextStyle(
                    fontSize: 15,
                    color: Theme.of(context)
                        .colorScheme
                        .onSurface
                        .withOpacity(0.28),
                  ),
                  border: InputBorder.none,
                  isDense: true,
                  contentPadding: EdgeInsets.zero,
                ),
                onSubmitted: (_) => _addTodo(),
              ),
            ),
            const SizedBox(width: 8),
            // 추가 중에는 버튼을 잠그고 스피너로 바꾼다.
            GestureDetector(
              onTap: _adding ? null : _addTodo,
              child: Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: Theme.of(context)
                      .colorScheme
                      .primary
                      .withOpacity(_adding ? 0.5 : 1.0),
                  shape: BoxShape.circle,
                ),
                child: _adding
                    ? Padding(
                        padding: const EdgeInsets.all(9),
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Theme.of(context).colorScheme.onPrimary,
                        ),
                      )
                    : Icon(Icons.arrow_upward_rounded,
                        size: 17,
                        color: Theme.of(context).colorScheme.onPrimary),
              ),
            ),
            ],
          ),
        ),
      ),
    );
  }
}
