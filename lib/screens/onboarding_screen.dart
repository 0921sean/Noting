import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/analytics_service.dart';
import '../feature_flags.dart';
import '../utils/planner_colors.dart';
import 'home_screen.dart';

/// 첫 화면 문구 시안 (타겟 A: 회사 + 퇴근 후 자기계발). 시안 브랜치 전용 — 머지하지 않는다.
/// 근거와 비교는 docs/research/2026-12-12_positioning.md.
enum OnboardingVariant {
  /// 지금 앱에 들어 있는 문구.
  current,

  /// 방향 1 — 회사에서 보낸 시간도 하루의 일부로 남긴다.
  workday,

  /// 방향 2 — ▶만 누르면 하루 한 장이 된다.
  oneTap,

  /// 방향 3 — 반복되는 일과는 한 번에 불러온다.
  repeat,
}

class OnboardingScreen extends StatefulWidget {
  final OnboardingVariant variant;

  const OnboardingScreen({
    super.key,
    this.variant = OnboardingVariant.current,
  });

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  final _controller = PageController();
  int _page = 0;

  // 시안 세 방향. 그림은 셋 다 같은 '하루 한 장' 미리보기를 쓰고 문구와 강조 칩만 다르다 —
  // 문구의 차이만 비교하려는 것.
  static const _variantPages = <OnboardingVariant, _OnboardingPage>{
    OnboardingVariant.workday: _OnboardingPage(
      emoji: null,
      title: '회사에서 보낸 하루도\n한 장으로 남겨요',
      description: '근무도, 퇴근 뒤 운동과 공부도\n할 일에 ▶만 누르면 시간표에 색으로 쌓여요.',
      highlight: '회사 8h 50m · 내 시간 2h 50m',
    ),
    OnboardingVariant.oneTap: _OnboardingPage(
      emoji: null,
      title: '▶만 누르면\n오늘이 한 장이 돼요',
      description: '계획표를 미리 그리지 않아도 돼요.\n실제로 한 일이 10분 단위 색 시간표로 남아요.',
      highlight: '▶ 누르기 → 색 시간표 → 공유',
    ),
    OnboardingVariant.repeat: _OnboardingPage(
      emoji: null,
      title: '매주 같은 일과는\n한 번에 불러와요',
      description: '지난주 같은 요일의 할 일을 그대로 가져와요.\n달라진 것만 고치면 돼요.',
      highlight: '지난주 금요일 불러오기',
    ),
  };

  List<_OnboardingPage> get _pages => widget.variant == OnboardingVariant.current
      ? _currentPages
      : [_variantPages[widget.variant]!];

  // 컨셉만 짧게 소개하고, 구체적인 버튼/제스처는 홈 화면 코치마크로 안내한다.
  // 첫 장은 메모(회상) 소개라, 메모를 끈 상태에선 없는 기능을 설명하게 된다 → 제외.
  static const _currentPages = [
    if (kMemoEnabled)
      _OnboardingPage(
        emoji: '✦',
        title: '생각을 바로 기록해요',
        description: '지금 드는 생각을 적어두면\n나중에 알림으로 다시 만나게 될 거예요.',
        highlight: null,
      ),
    _OnboardingPage(
      emoji: '🗓',
      title: '할 일과 플래너로 하루를 관리해요',
      description: '할 일을 추가하고 ▶ 로 시간을 기록해요.\n플래너로 색깔 시간표를 만들어 공유할 수 있어요.',
      highlight: null,
    ),
  ];

  Future<void> _finish() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('onboarding_done', true);
    AnalyticsService.onboardingCompleted();
    if (!mounted) return;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (_) => const HomeScreen()),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isLast = _page == _pages.length - 1;
    final cs = Theme.of(context).colorScheme;

    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            // 상단 Skip
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  if (!isLast)
                    TextButton(
                      onPressed: _finish,
                      child: Text(
                        '건너뛰기',
                        style: TextStyle(
                          fontSize: 14,
                          color: cs.onSurface.withOpacity(0.4),
                        ),
                      ),
                    ),
                ],
              ),
            ),

            // 페이지 내용
            Expanded(
              child: PageView.builder(
                controller: _controller,
                itemCount: _pages.length,
                onPageChanged: (i) => setState(() => _page = i),
                itemBuilder: (_, i) => _buildPage(_pages[i], cs),
              ),
            ),

            // 하단 영역: 점 + 버튼
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 32),
              child: Column(
                children: [
                  // 점 인디케이터
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: List.generate(_pages.length, (i) {
                      return AnimatedContainer(
                        duration: const Duration(milliseconds: 250),
                        margin: const EdgeInsets.symmetric(horizontal: 4),
                        width: _page == i ? 20 : 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color: _page == i
                              ? cs.primary
                              : cs.onSurface.withOpacity(0.18),
                          borderRadius: BorderRadius.circular(3),
                        ),
                      );
                    }),
                  ),
                  const SizedBox(height: 24),
                  // 다음 / 시작 버튼
                  SizedBox(
                    width: double.infinity,
                    height: 52,
                    child: FilledButton(
                      onPressed: () {
                        if (isLast) {
                          _finish();
                        } else {
                          _controller.nextPage(
                            duration: const Duration(milliseconds: 320),
                            curve: Curves.easeInOut,
                          );
                        }
                      },
                      style: FilledButton.styleFrom(
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                      child: Text(
                        isLast ? '시작하기' : '다음',
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPage(_OnboardingPage page, ColorScheme cs) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 32),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (page.emoji != null)
            Text(
              page.emoji!,
              style: TextStyle(
                fontSize: 64,
                color: cs.primary.withOpacity(0.85),
              ),
            )
          else
            const _DayPreview(),
          const SizedBox(height: 32),
          Text(
            page.title,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 24,
              fontWeight: FontWeight.w700,
              color: cs.onSurface,
              letterSpacing: -0.5,
              height: 1.3,
            ),
          ),
          const SizedBox(height: 16),
          Text(
            page.description,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 15,
              color: cs.onSurface.withOpacity(0.55),
              height: 1.65,
            ),
          ),
          if (page.highlight != null) ...[
            const SizedBox(height: 24),
            Container(
              padding:
                  const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(
                color: const Color(0xFFF9AE7D).withOpacity(0.18),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                page.highlight!,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: Color(0xFFD4843A),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// '하루 한 장'을 작게 줄인 미리보기 — 첫 화면에서 결과물을 먼저 보여준다.
/// 실제 플래너(planner_screen.dart)를 쓰지 않고 색만 같은 팔레트에서 가져온 그림이다.
class _DayPreview extends StatelessWidget {
  const _DayPreview();

  // 시간(행) → [시작 칸, 끝 칸, 색 번호]. 한 행은 10분짜리 6칸.
  static const _rows = <List<int>>[
    [0, 6, 0], [0, 6, 0], [0, 1, 0], [1, 6, 0], [0, 6, 0], [0, 6, 0], // 회사
    [4, 6, 1], [0, 5, 1], // 운동
    [2, 6, 2], [0, 4, 2], // 사이드 프로젝트
    [0, 2, 3], // 독서
  ];
  static const _checks = <bool>[true, true, true, true, false];

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 232,
      height: 176,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFF0EFF8),
        borderRadius: BorderRadius.circular(22),
      ),
      child: Row(children: [
        Expanded(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                for (int i = 0; i < _checks.length; i++)
                  Row(children: [
                    Icon(
                      _checks[i]
                          ? Icons.check_box
                          : Icons.check_box_outline_blank,
                      size: 13,
                      color: _checks[i]
                          ? const Color(0xFF333333)
                          : const Color(0xFFCCCCCC),
                    ),
                    const SizedBox(width: 5),
                    Expanded(
                      child: Container(
                        height: 5,
                        margin: EdgeInsets.only(right: i.isEven ? 10 : 22),
                        decoration: BoxDecoration(
                          color: _checks[i]
                              ? const Color(0xFFD5D4E2)
                              : const Color(0xFF55546B),
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                    ),
                    Container(
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(
                        color: plannerColorAt(i),
                        shape: BoxShape.circle,
                      ),
                    ),
                  ]),
              ],
            ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(10),
            ),
            child: LayoutBuilder(builder: (context, c) {
              final cell = c.maxWidth / 6;
              final rowH = c.maxHeight / _rows.length;
              return Stack(children: [
                for (int r = 0; r < _rows.length; r++)
                  Positioned(
                    left: _rows[r][0] * cell + 1,
                    top: r * rowH + rowH * 0.14,
                    width: (_rows[r][1] - _rows[r][0]) * cell - 2,
                    height: rowH * 0.72,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: plannerColorAt(_rows[r][2]),
                        borderRadius: BorderRadius.circular(rowH),
                      ),
                    ),
                  ),
              ]);
            }),
          ),
        ),
      ]),
    );
  }
}

class _OnboardingPage {
  final String? emoji;
  final String title;
  final String description;
  final String? highlight;

  const _OnboardingPage({
    required this.emoji,
    required this.title,
    required this.description,
    required this.highlight,
  });
}
