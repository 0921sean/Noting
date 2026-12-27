import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:timezone/data/latest.dart' as tz;
import 'package:timezone/timezone.dart' as tz_local;
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'config.dart';
import 'services/analytics_service.dart';
import 'services/notification_service.dart';
import 'screens/auth_screen.dart';
import 'screens/home_screen.dart';
import 'screens/onboarding_screen.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // 세로 모드 고정 (가로 회전 비활성화)
  await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);

  // Supabase 초기화
  await Supabase.initialize(
    url: kSupabaseUrl,
    anonKey: kSupabaseAnonKey,
  );

  if (!kIsWeb) {
    // Timezone init — getLocation throws for unknown IDs; fall back to UTC
    tz.initializeTimeZones();
    try {
      final tzName = await FlutterTimezone.getLocalTimezone();
      tz_local.setLocalLocation(tz_local.getLocation(tzName));
    } catch (_) {
      tz_local.setLocalLocation(tz_local.getLocation('UTC'));
    }

    // Notification init
    await NotificationService.instance.initialize();
    // 예전 빌드가 예약해 두고 간 알림(꺼진 메모 회상 등)을 지운다. 이 빌드가 쓰는 알림은
    // 안 건드린다. 로그인 · 네트워크와 상관없이 켤 때마다 본다 (#88)
    await NotificationService.instance.cancelStaleScheduled();
    // 설정의 '할 일 완료 90분 뒤 알림'(기본 꺼짐)을 읽는다. 꺼져 있으면 그 설정이 없던 빌드가
    // 걸어 둔 nudge 예약 하나를 지운다 — 자정 플래너 · 진행 중 배너는 안 건드린다 (#107)
    await NotificationService.instance.loadNudgeSetting();
    // 매일 자정 플래너 알림 예약 (매번 호출해도 동일 ID로 덮어쓰기됨)
    await NotificationService.instance.scheduleMidnightPlannerReminder();
  }

  // PostHog (HTTP 직통) — API 키가 비어있으면 자동 비활성
  await AnalyticsService.initialize();
  // 이미 로그인 상태면 user UUID로 identify
  final loggedInUid = Supabase.instance.client.auth.currentUser?.id;
  if (loggedInUid != null) await AnalyticsService.identify(loggedInUid);

  final prefs = await SharedPreferences.getInstance();
  final permissionAsked = prefs.getBool('permission_asked') ?? false;
  final onboardingDone = prefs.getBool('onboarding_done') ?? false;

  final launchNoteId = kIsWeb
      ? null
      : await NotificationService.instance.getLaunchNoteId();
  final launchedByPlanner = kIsWeb
      ? false
      : await NotificationService.instance.wasLaunchedByPlannerReminder();

  // 콜드 스타트 app_open (source 구분 — 출시 후 D7 코호트 분석용)
  if (!kIsWeb) {
    final source = await NotificationService.instance.getLaunchSource();
    AnalyticsService.appOpen(source);
  }

  final isLoggedIn =
      Supabase.instance.client.auth.currentSession != null;

  runApp(NotingApp(
    permissionAsked: permissionAsked,
    onboardingDone: onboardingDone,
    launchNoteId: launchNoteId,
    launchedByPlanner: launchedByPlanner,
    isLoggedIn: isLoggedIn,
  ));
}

class NotingApp extends StatelessWidget {
  final bool permissionAsked;
  final bool onboardingDone;
  final bool isLoggedIn;
  final int? launchNoteId;
  final bool launchedByPlanner;

  const NotingApp({
    super.key,
    required this.permissionAsked,
    required this.onboardingDone,
    required this.isLoggedIn,
    this.launchNoteId,
    this.launchedByPlanner = false,
  });

  @override
  Widget build(BuildContext context) {
    Widget home;
    if (!isLoggedIn) {
      home = const AuthScreen();
    } else if (!onboardingDone) {
      home = const OnboardingScreen();
    } else {
      home = _HomeWrapper(
        permissionAsked: permissionAsked,
        launchNoteId: launchNoteId,
        launchedByPlanner: launchedByPlanner,
      );
    }

    return MaterialApp(
      title: 'Noting',
      debugShowCheckedModeBanner: false,
      theme: _lightTheme(),
      darkTheme: _darkTheme(),
      themeMode: ThemeMode.system,
      home: home,
    );
  }

  ThemeData _lightTheme() {
    const surface = Color(0xFFFAF7F2);
    const primary = Color(0xFF7C5C3E);
    const onSurface = Color(0xFF2C1F14);

    return ThemeData(
      useMaterial3: true,
      colorScheme: const ColorScheme.light(
        surface: surface,
        primary: primary,
        onPrimary: Color(0xFFFFFDF9),
        secondary: Color(0xFFB5896A),
        onSecondary: Color(0xFFFFFDF9),
        onSurface: onSurface,
        outline: Color(0xFFD4C4B0),
        error: Color(0xFFB85C38),
        onError: Color(0xFFFFFDF9),
      ),
      scaffoldBackgroundColor: surface,
      dividerColor: const Color(0xFFE8DDD0),
      splashColor: const Color(0x147C5C3E),
      highlightColor: const Color(0x0A7C5C3E),
    );
  }

  ThemeData _darkTheme() {
    const surface = Color(0xFF1C1712);
    const primary = Color(0xFFC8956C);
    const onSurface = Color(0xFFF0E8DE);

    return ThemeData(
      useMaterial3: true,
      colorScheme: const ColorScheme.dark(
        surface: surface,
        primary: primary,
        onPrimary: Color(0xFF1C1712),
        secondary: Color(0xFF9A7055),
        onSecondary: Color(0xFFF0E8DE),
        onSurface: onSurface,
        outline: Color(0xFF4A3D32),
        error: Color(0xFFCF7A5A),
        onError: Color(0xFF1C1712),
      ),
      scaffoldBackgroundColor: surface,
      dividerColor: const Color(0xFF3A2E24),
      splashColor: const Color(0x14C8956C),
      highlightColor: const Color(0x0AC8956C),
    );
  }
}

/// 알림 허용 안내 창의 본문 (#74). **문장 하나가 실제로 보내는 알림 하나다** — 순서대로
/// 진행 중 타이머 배너(`showActiveTimers`), 자정 플래너 알림(`scheduleMidnightPlannerReminder`),
/// 할 일 nudge(`scheduleNudge`).
///
/// 앞의 둘은 허용하면 바로 나가는 것이고, 마지막 nudge는 **설정에서 켜야만** 나간다(#107 —
/// 기본 꺼짐). 그래서 "설정에서 켜면"이라고 말하고 맨 뒤에 둔다. 기본을 다시 켬으로 바꾸거나
/// 스위치를 없애면 이 문장도 같이 고친다.
///
/// 메모 회상 알림은 `kMemoEnabled = false`라 예약되지 않아서 적지 않는다 — 전에는 그것만
/// 말하고 있었다. 알림 종류나 조건(90분 · 9시~22시 · 자정)을 바꾸면 이 문구도 같이 고친다.
/// 어긋나면 `test/notification_permission_copy_test.dart`가 잡는다.
const kNotificationPermissionBody =
    '▶로 시간을 재는 동안엔 진행 중인 할 일을 알림창에 띄워둘게.\n'
    '매일 자정 무렵엔 오늘의 플래너를 짜자고 알려줄게.\n'
    '설정에서 켜면, 오늘 할 일이 남았는데 재고 있지 않을 때 90분쯤 뒤에 한 번 물어볼게 (9시~22시).';

class _HomeWrapper extends StatefulWidget {
  final bool permissionAsked;
  final int? launchNoteId;
  final bool launchedByPlanner;

  const _HomeWrapper({
    required this.permissionAsked,
    this.launchNoteId,
    this.launchedByPlanner = false,
  });

  @override
  State<_HomeWrapper> createState() => _HomeWrapperState();
}

class _HomeWrapperState extends State<_HomeWrapper> {
  @override
  void initState() {
    super.initState();
    if (!kIsWeb && !widget.permissionAsked) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _askPermission();
      });
    }
  }

  Future<void> _askPermission() async {
    if (!mounted) return;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text('알림 허용할게?'),
        content: const Text(kNotificationPermissionBody),
        actions: [
          TextButton(
            onPressed: () async {
              Navigator.of(ctx).pop();
              final prefs = await SharedPreferences.getInstance();
              await prefs.setBool('permission_asked', true);
            },
            child: Text(
              '나중에',
              style: TextStyle(
                color: Theme.of(context).colorScheme.onSurface.withOpacity(0.5),
              ),
            ),
          ),
          FilledButton(
            onPressed: () async {
              Navigator.of(ctx).pop();
              final prefs = await SharedPreferences.getInstance();
              await prefs.setBool('permission_asked', true);
              await NotificationService.instance.requestPermission();
            },
            child: const Text('허용'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return HomeScreen(
      initialNoteId: widget.launchNoteId,
      startInTodos: widget.launchedByPlanner,
    );
  }
}
