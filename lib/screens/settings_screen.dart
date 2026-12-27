import 'dart:async' show unawaited;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import '../services/analytics_service.dart';
import '../services/category_service.dart';
import '../services/google_auth_service.dart';
import '../services/notification_service.dart';
import '../feature_flags.dart';
import '../utils/tour.dart';
import 'auth_screen.dart';

/// 게시된 개인정보처리방침 (#67). 레포 `0921sean/noting-legal`의 GitHub Pages 주소이고,
/// Play Console에 적는 주소와 같아야 한다. 방침 내용은 그 레포에서 고친다 — 여기는 주소만 안다.
const kPrivacyPolicyUrl = 'https://0921sean.github.io/noting-legal/';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  int _hour = 9;
  int _minute = 0;
  bool _loading = true;
  bool _signingOut = false; // 로그아웃 진행 중 — 연타로 겹쳐 실행되는 것 방지
  // main()이 AnalyticsService.initialize()를 기다린 뒤 앱을 띄우므로 여기서는 저장된 값이다.
  bool _usageStats = AnalyticsService.usageStatsEnabled;
  // 할 일 nudge(#107) — main()이 loadNudgeSetting()을 기다린 뒤 앱을 띄우므로 저장된 값이다.
  // 저장된 값이 없으면 꺼짐.
  bool _nudge = NotificationService.instance.nudgeEnabled;

  String get _userEmail =>
      Supabase.instance.client.auth.currentUser?.email ?? '';

  @override
  void initState() {
    super.initState();
    _loadSettings();
  }

  Future<void> _loadSettings() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      _hour = prefs.getInt('notif_hour') ?? 9;
      _minute = prefs.getInt('notif_minute') ?? 0;
      _loading = false;
    });
  }

  // ─── 알림 ─────────────────────────────────────────────────────────────────
  Future<void> _pickTime() async {
    final messenger = ScaffoldMessenger.of(context);
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: _hour, minute: _minute),
      helpText: '알림 시간 선택',
    );
    if (picked == null || !mounted) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('notif_hour', picked.hour);
    await prefs.setInt('notif_minute', picked.minute);
    if (!mounted) return;
    setState(() {
      _hour = picked.hour;
      _minute = picked.minute;
    });
    await NotificationService.instance.scheduleReminders();
    if (mounted) {
      messenger.showSnackBar(SnackBar(
        content: Text('${_z(_hour)}:${_z(_minute)}에 알림이 올 거야'),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        duration: const Duration(seconds: 2),
      ));
    }
  }

  // 할 일 nudge를 켜고 끈다 (#107). 끄는 순간 이미 예약된 nudge를 지우는 것은 서비스가 한다 —
  // NotificationService.setNudgeEnabled 참조. 켜고 끈 사실은 어디에도 보내지 않는다.
  Future<void> _setNudge(bool value) async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _nudge = value);
    try {
      await NotificationService.instance.setNudgeEnabled(value);
    } catch (_) {
      // 저장이 안 됐는데 스위치만 바뀌어 있으면, 꺼 둔 줄 알았던 알림이 다음 실행에 다시 오거나
      // 켠 줄 알았던 알림이 안 온다.
      if (!mounted) return;
      setState(() => _nudge = NotificationService.instance.nudgeEnabled);
      messenger.showSnackBar(SnackBar(
        content: const Text('설정을 저장하지 못했어요. 다시 시도해주세요'),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ));
    }
  }

  // ─── 개인정보 ─────────────────────────────────────────────────────────────
  // 앱 안 웹뷰가 아니라 기기 브라우저로 연다 — 주소가 보여야 어디 문서인지 알 수 있다.
  Future<void> _openPrivacyPolicy() async {
    final messenger = ScaffoldMessenger.of(context);
    var opened = false;
    try {
      opened = await launchUrl(Uri.parse(kPrivacyPolicyUrl),
          mode: LaunchMode.externalApplication);
    } catch (_) {
      // 열 앱이 없으면 안드로이드 구현은 false가 아니라 예외를 던진다. 아래 안내로 간다.
    }
    if (opened || !mounted) return;
    // 못 열었다고만 하면 방침을 읽을 길이 없다 — 주소를 보여 주고 복사할 수 있게 한다.
    messenger.showSnackBar(SnackBar(
      content: const Text('브라우저를 열지 못했어요\n$kPrivacyPolicyUrl'),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      duration: const Duration(seconds: 6),
      action: SnackBarAction(
        label: '주소 복사',
        onPressed: () => unawaited(
            Clipboard.setData(const ClipboardData(text: kPrivacyPolicyUrl))),
      ),
    ));
  }

  // 끄고 켠 사실은 어디에도 보내지 않는다 — AnalyticsService.setUsageStatsEnabled 참조.
  Future<void> _setUsageStats(bool value) async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _usageStats = value);
    try {
      await AnalyticsService.setUsageStatsEnabled(value);
    } catch (_) {
      // 저장이 안 됐는데 스위치만 바뀌어 있으면, 꺼 둔 줄 알았던 통계가 다음 실행에 다시 나간다.
      if (!mounted) return;
      setState(() => _usageStats = AnalyticsService.usageStatsEnabled);
      messenger.showSnackBar(SnackBar(
        content: const Text('설정을 저장하지 못했어요. 다시 시도해주세요'),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ));
    }
  }

  // ─── 로그아웃 ─────────────────────────────────────────────────────────────
  Future<void> _signOut() async {
    // 확인 뒤 3연속 await가 이어져, 그 사이 다시 누르면 로그아웃이 겹쳐 실행된다.
    if (_signingOut) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Theme.of(context).colorScheme.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text('로그아웃',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
        content: const Text('로그아웃할까요?', style: TextStyle(fontSize: 14)),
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
            child: Text('로그아웃',
                style:
                    TextStyle(color: Theme.of(context).colorScheme.error)),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    if (!mounted) return;
    setState(() => _signingOut = true);
    try {
      await Supabase.instance.client.auth.signOut();
      // 구글로 들어온 사람이면 기기의 구글 로그인 상태도 지운다 (#97) — 다음에 구글 버튼을
      // 누르면 계정을 다시 고른다. 던지지 않고, 구글 버튼이 없는 빌드에서는 아무 일도 안 한다.
      await GoogleAuthService.signOut();
      await AnalyticsService.reset();
      await CategoryService.resetMigrationFlag();
      if (!mounted) return;
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const AuthScreen()),
        (_) => false,
      );
    } catch (e) {
      // 실패를 삼키면 사용자는 로그아웃된 줄 알고 앱을 닫는다.
      if (!mounted) return;
      setState(() => _signingOut = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: const Text('로그아웃하지 못했어요. 다시 시도해주세요'),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ));
    }
    // 성공 경로는 화면이 통째로 교체되므로 플래그를 되돌릴 필요가 없다.
  }

  // ─── 계정 삭제 ────────────────────────────────────────────────────────────
  // App Store/Play Store 정책상 앱 내 계정 삭제 기능 필수.
  // 확인 다이얼로그 두 단계(텍스트 일치) 후 Edge Function 호출 → 로그아웃.
  static const _protectedEmails = {'0921sean@gmail.com'};

  Future<void> _deleteAccount() async {
    // 본인 운영 계정 보호 (서버에도 동일 체크 있음)
    final email =
        Supabase.instance.client.auth.currentUser?.email?.toLowerCase();
    if (email != null && _protectedEmails.contains(email)) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: const Text('이 계정은 삭제할 수 없어요'),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        duration: const Duration(seconds: 3),
      ));
      return;
    }
    // 입력칸의 컨트롤러는 확인 창이 직접 갖는다 (#100) — 아래 _DeleteAccountDialog.
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => const _DeleteAccountDialog(),
    );
    if (confirmed != true || !mounted) return;

    // 비동기 작업 전에 navigator/messenger 캡처 — 위젯 dispose 중 context 참조
    // 시 발생하는 _dependents.isEmpty 어설션을 회피.
    final navigator = Navigator.of(context, rootNavigator: true);
    final messenger = ScaffoldMessenger.of(context);
    final overlayColors = Theme.of(context).colorScheme;

    // 전체 화면을 덮는 로딩 오버레이 — HomeScreen/SettingsScreen 위에서
    // 시각적으로 모든 teardown 깜빡임을 가린다.
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      barrierColor: overlayColors.surface,
      useRootNavigator: true,
      builder: (_) => PopScope(
        canPop: false,
        child: Scaffold(
          backgroundColor: overlayColors.surface,
          body: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircularProgressIndicator(color: overlayColors.primary),
                const SizedBox(height: 16),
                Text('계정 삭제 중...',
                    style: TextStyle(
                        fontSize: 14,
                        color: overlayColors.onSurface.withOpacity(0.6))),
              ],
            ),
          ),
        ),
      ),
    );

    String? errorMessage;
    try {
      final resp =
          await Supabase.instance.client.functions.invoke('delete_account');
      if (resp.status != 200) {
        errorMessage = '계정 삭제 실패: ${resp.data?['error'] ?? resp.status}';
      }
    } catch (e) {
      errorMessage = '계정 삭제 실패: $e';
    }

    if (errorMessage != null) {
      // 실패 — 로딩 오버레이 닫고 스낵바
      navigator.pop();
      messenger.showSnackBar(SnackBar(
        content: Text(errorMessage),
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 5),
      ));
      return;
    }

    // 성공 — 로딩 오버레이가 화면을 덮은 상태에서 한 번에 AuthScreen으로 교체.
    // pushAndRemoveUntil이 로딩 다이얼로그까지 같이 제거하므로 사용자는
    // 로딩 → 로그인 화면으로 깔끔히 전환되는 것만 본다.
    navigator.pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => const AuthScreen()),
      (_) => false,
    );
    unawaited(Supabase.instance.client.auth.signOut());
    unawaited(GoogleAuthService.signOut()); // 로그아웃과 같은 정리 (#97)
    unawaited(AnalyticsService.reset());
    unawaited(CategoryService.resetMigrationFlag());
  }

  String _z(int v) => v.toString().padLeft(2, '0');

  // 코치마크 투어 재개.
  // 트리거를 먼저 보내고(settings 뒤편의 HomeScreen이 모드 전환·코치마크
  // 시작 처리), 그게 끝날 시간을 준 뒤 settings를 닫는다. 그래야 settings가
  // 사라지는 순간 이미 코치마크가 떠 있는 상태가 된다.
  void _startTour(BuildContext ctx, String kind) {
    TourTrigger.start(kind, fromSettings: true);
    Future.delayed(const Duration(milliseconds: 250), () {
      if (Navigator.of(ctx).canPop()) Navigator.of(ctx).pop();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        leading: IconButton(
          icon: Icon(Icons.arrow_back_ios_new,
              size: 18,
              color: Theme.of(context).colorScheme.onSurface.withOpacity(0.6)),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text('설정',
            style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w600,
              color: Theme.of(context).colorScheme.onSurface,
            )),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : SafeArea(
              child: ListView(
                padding:
                    const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
                children: [
                  // ── 계정 ──────────────────────────────────────────────────
                  const _SectionLabel(label: '계정'),
                  const SizedBox(height: 8),
                  _WarmCard(
                    children: [
                      // 이메일 표시
                      Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 14),
                        child: Row(children: [
                          Icon(Icons.person_outline,
                              size: 20,
                              color: Theme.of(context)
                                  .colorScheme
                                  .primary
                                  .withOpacity(0.7)),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Text(
                              _userEmail,
                              style: TextStyle(
                                fontSize: 14,
                                color: Theme.of(context)
                                    .colorScheme
                                    .onSurface
                                    .withOpacity(0.6),
                              ),
                            ),
                          ),
                        ]),
                      ),
                      Divider(
                          height: 1,
                          thickness: 0.5,
                          color: Theme.of(context).dividerColor),
                      _WarmTile(
                        icon: Icons.logout_outlined,
                        title: _signingOut ? '로그아웃 중...' : '로그아웃',
                        onTap: _signingOut ? null : _signOut,
                        titleColor: Theme.of(context).colorScheme.error,
                        showChevron: false,
                      ),
                      Divider(
                          height: 1,
                          thickness: 0.5,
                          color: Theme.of(context).dividerColor),
                      _WarmTile(
                        icon: Icons.delete_forever_outlined,
                        title: '계정 삭제',
                        subtitle: '계정과 모든 데이터를 영구 삭제',
                        onTap: _deleteAccount,
                        titleColor: Theme.of(context).colorScheme.error,
                        showChevron: false,
                      ),
                    ],
                  ),
                  const SizedBox(height: 28),

                  // ── 리마인드 (네이티브만) ─────────────────────────────────
                  if (!kIsWeb) ...[
                    const _SectionLabel(label: '리마인드'),
                    const SizedBox(height: 8),
                    _WarmCard(
                      children: [
                        // 이 시각 설정은 메모 회상 알림 전용이라 메모 OFF면 숨긴다.
                        if (kMemoEnabled) ...[
                          _WarmTile(
                            icon: Icons.access_time_outlined,
                            title: '${_z(_hour)}:${_z(_minute)}에 예전 메모를 보내줘요',
                            subtitle: '탭해서 시간 변경',
                            onTap: _pickTime,
                            showChevron: false,
                          ),
                          Divider(
                              height: 1,
                              thickness: 0.5,
                              color: Theme.of(context).dividerColor),
                        ],
                        // 할 일 nudge (#107) — 기본 꺼짐. 설명의 조건(오늘 · 남은 할 일 · 재고
                        // 있지 않음 · 90분 · 9시~22시)은 실제 예약 조건이다. 바꾸면 여기도 같이.
                        _WarmSwitchTile(
                          icon: Icons.notifications_active_outlined,
                          title: '할 일 완료 90분 뒤 알림',
                          subtitle: _nudge
                              ? '오늘 할 일이 남았는데 시간을 재고 있지 않으면 '
                                  '90분쯤 뒤에 한 번 물어봐요 (9시~22시)'
                              : '꺼져 있어요. 켜면 오늘 할 일이 남았는데 시간을 재고 있지 않을 때 '
                                  '90분쯤 뒤에 한 번 물어봐요 (9시~22시)',
                          value: _nudge,
                          onChanged: _setNudge,
                        ),
                        Divider(
                            height: 1,
                            thickness: 0.5,
                            color: Theme.of(context).dividerColor),
                        _WarmTile(
                          icon: Icons.notifications_outlined,
                          title: '알림 권한 확인',
                          subtitle: '알림이 안 오면 여기서 확인해요',
                          onTap: () async {
                            final messenger = ScaffoldMessenger.of(context);
                            final ok = await NotificationService.instance
                                .requestPermission();
                            if (mounted) {
                              messenger.showSnackBar(SnackBar(
                                content: Text(ok
                                    ? '알림 권한이 있어요 ✓'
                                    : '설정에서 알림을 허용해줘요'),
                                behavior: SnackBarBehavior.floating,
                                shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(12)),
                              ));
                            }
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 28),
                  ],

                  // ── 도움말 ────────────────────────────────────────────────
                  const _SectionLabel(label: '도움말'),
                  const SizedBox(height: 8),
                  _WarmCard(
                    children: [
                      if (kMemoEnabled) ...[
                        _WarmTile(
                          icon: Icons.sticky_note_2_outlined,
                          title: '메모 사용법',
                          subtitle: '실제 화면 위에 기능 위치 표시',
                          onTap: () => _startTour(context, 'memo'),
                        ),
                        Divider(
                            height: 1,
                            thickness: 0.5,
                            color: Theme.of(context).dividerColor),
                      ],
                      _WarmTile(
                        icon: Icons.check_box_outlined,
                        title: '투두 사용법',
                        subtitle: '실제 화면 위에 기능 위치 표시',
                        onTap: () => _startTour(context, 'todo'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 28),

                  // ── 개인정보 (#67) ────────────────────────────────────────
                  const _SectionLabel(label: '개인정보'),
                  const SizedBox(height: 8),
                  _WarmCard(
                    children: [
                      _WarmTile(
                        icon: Icons.shield_outlined,
                        title: '개인정보처리방침',
                        subtitle: '브라우저에서 열려요',
                        onTap: _openPrivacyPolicy,
                      ),
                      Divider(
                          height: 1,
                          thickness: 0.5,
                          color: Theme.of(context).dividerColor),
                      _WarmSwitchTile(
                        icon: Icons.bar_chart_outlined,
                        title: '사용 통계 보내기',
                        subtitle: _usageStats
                            ? '어떤 기능을 썼는지 보내요. 할 일 내용은 보내지 않아요'
                            : '보내지 않고 있어요',
                        value: _usageStats,
                        onChanged: _setUsageStats,
                      ),
                    ],
                  ),
                  const SizedBox(height: 32),
                ],
              ),
            ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  final String label;
  const _SectionLabel({required this.label});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(left: 4, bottom: 2),
        child: Text(label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: Theme.of(context).colorScheme.primary.withOpacity(0.7),
              letterSpacing: 0.8,
            )),
      );
}

class _WarmCard extends StatelessWidget {
  final List<Widget> children;
  const _WarmCard({required this.children});

  @override
  Widget build(BuildContext context) => Container(
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.onSurface.withOpacity(0.04),
          borderRadius: BorderRadius.circular(14),
          border:
              Border.all(color: Theme.of(context).dividerColor, width: 0.5),
        ),
        child: Column(children: children),
      );
}

class _WarmTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback? onTap;
  final Color? titleColor;
  final bool showChevron;

  const _WarmTile({
    required this.icon,
    required this.title,
    this.subtitle,
    this.onTap,
    this.titleColor,
    this.showChevron = true,
  });

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding:
              const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(children: [
            Icon(icon,
                size: 20,
                color: Theme.of(context)
                    .colorScheme
                    .primary
                    .withOpacity(0.7)),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                          color: titleColor ??
                              Theme.of(context).colorScheme.onSurface,
                        )),
                    if (subtitle != null) ...[
                      const SizedBox(height: 2),
                      Text(subtitle!,
                          style: TextStyle(
                            fontSize: 12,
                            color: Theme.of(context)
                                .colorScheme
                                .onSurface
                                .withOpacity(0.45),
                          )),
                    ],
                  ]),
            ),
            if (onTap != null && showChevron)
              Icon(Icons.chevron_right,
                  size: 18,
                  color: Theme.of(context)
                      .colorScheme
                      .onSurface
                      .withOpacity(0.25)),
          ]),
        ),
      );
}

/// 켜고 끄는 줄. 생김새는 [_WarmTile]과 같고 오른쪽에 스위치가 있다.
class _WarmSwitchTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  const _WarmSwitchTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    // 화면 낭독기가 제목·설명·켜짐 상태를 한 항목으로 읽도록 묶는다.
    return MergeSemantics(
      child: InkWell(
        // 스위치만이 아니라 줄 어디를 눌러도 바뀐다.
        onTap: () => onChanged(!value),
        borderRadius: BorderRadius.circular(14),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          child: Row(children: [
            Icon(icon, size: 20, color: cs.primary.withValues(alpha: 0.7)),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                          color: cs.onSurface,
                        )),
                    const SizedBox(height: 2),
                    Text(subtitle,
                        style: TextStyle(
                          fontSize: 12,
                          color: cs.onSurface.withValues(alpha: 0.45),
                        )),
                  ]),
            ),
            const SizedBox(width: 8),
            Switch(
              value: value,
              onChanged: onChanged,
              // 줄 전체가 누르는 곳이라, 스위치가 제 몫의 여백(48)을 잡아 줄을 키우지 않게 한다.
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
          ]),
        ),
      ),
    );
  }
}

/// 계정 삭제 확인 창 — "삭제"라고 적고 [영구 삭제]를 눌러야 true로 닫힌다.
///
/// 입력칸의 컨트롤러를 이 창이 직접 갖는다 (#100). 전에는 부르는 쪽이 `showDialog`가 끝나자마자
/// 정리했는데, 그 Future는 창이 **닫히기 시작할 때** 끝난다 — 창은 닫히는 애니메이션 동안 아직
/// 화면에 있고, 그 안의 입력칸이 이미 정리된 컨트롤러를 썼다. State가 가지면 창이 화면에서
/// 실제로 사라질 때 같이 정리된다. 문구 · 모양 · 닫히는 값은 전과 같다.
class _DeleteAccountDialog extends StatefulWidget {
  const _DeleteAccountDialog();

  @override
  State<_DeleteAccountDialog> createState() => _DeleteAccountDialogState();
}

class _DeleteAccountDialogState extends State<_DeleteAccountDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return AlertDialog(
      backgroundColor: cs.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: const Text('계정 삭제',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '계정과 모든 메모·투두·시간 기록이 영구 삭제돼요.\n'
            '되돌릴 수 없어요.\n\n'
            '진행하려면 아래에 "삭제"라고 입력해주세요.',
            style: TextStyle(fontSize: 13, height: 1.55),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _controller,
            autofocus: true,
            decoration: InputDecoration(
              hintText: '삭제',
              isDense: true,
              border:
                  OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
            ),
            style: const TextStyle(fontSize: 14),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text('취소',
              style: TextStyle(color: cs.onSurface.withOpacity(0.5))),
        ),
        TextButton(
          onPressed: () =>
              Navigator.of(context).pop(_controller.text.trim() == '삭제'),
          child: Text('영구 삭제', style: TextStyle(color: cs.error)),
        ),
      ],
    );
  }
}
