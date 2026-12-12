// 스토리 공유 시안 — 지금 내보내는 이미지를 실제로 렌더해 재고, 안전영역을 지키는 시안 둘을 만든다.
//
//   fvm flutter test test/proto/story_mock_test.dart
//   → build/proto_out/ 에 PNG와 측정값(txt)
//
// ⛔ planner_screen.dart는 건드리지 않는다. 화면을 그대로 띄우고, 공유 버튼이 쓰는 것과 같은
//    RepaintBoundary를 같은 pixelRatio(3.0)로 찍은 그림을 "재료"로만 쓴다.
//
// 한 가지 손댄 것: 시간 눈금 숫자(8px). 플래너가 글꼴 이름 없이 그리는 글자라 테스트 엔진이
// 네모로 그린다(기기에서는 숫자). 그래서 `planner_current_raw.png`는 찍힌 그대로 두고,
// 나머지 그림에는 같은 좌표·크기·색으로 숫자를 덧그렸다(_HourLabelFix).

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:noting/screens/planner_screen.dart';
import 'package:noting/utils/planner_colors.dart';

import 'proto_support.dart';
import 'sample_day.dart';

// 스토리 캔버스: 1080x1920 = 논리 360x640 @3x. 안전영역은 위 250px / 아래 340px.
const _storyW = 360.0, _storyH = 640.0;
const _safeTop = 250 / 3, _safeBottom = _storyH - 340 / 3;

// 플래너 내보내기 영역(375x667) 안에서의 좌표 — planner_screen.dart의 패딩 값에서 계산.
const _plannerSize = Size(375, 667);
const _cardRect = Rect.fromLTRB(28, 35, 347, 615); // 연보라 카드

class _Grid {
  final Rect rect; // 375x667 좌표
  final List<int> hours;
  const _Grid(this.rect, this.hours);
}

/// 시간 눈금 숫자를 플래너의 _GridPainter와 같은 식으로 다시 그린다.
class _HourLabelFix extends CustomPainter {
  final List<_Grid> grids;
  const _HourLabelFix(this.grids);

  static String _label(int h) => h == 0 ? '12' : (h <= 12 ? '$h' : '${h - 12}');

  @override
  void paint(Canvas canvas, Size size) {
    for (final g in grids) {
      final rowH = g.rect.height / g.hours.length;
      canvas.save();
      canvas.clipRRect(RRect.fromRectAndRadius(g.rect, const Radius.circular(8)));
      // 네모로 찍힌 눈금 칸을 흰색으로 덮는다(세로선 x=22 바로 앞까지).
      canvas.drawRect(
          Rect.fromLTWH(g.rect.left, g.rect.top, 21.5, g.rect.height),
          Paint()..color = Colors.white);
      for (int i = 0; i < g.hours.length; i++) {
        final pb = ui.ParagraphBuilder(
            ui.ParagraphStyle(textAlign: TextAlign.right, maxLines: 1))
          ..pushStyle(ui.TextStyle(
            color: const Color(0xFFBBBBCC),
            fontSize: 8,
            fontWeight: ui.FontWeight.w400,
            fontFamily: 'Roboto',
          ))
          ..addText(_label(g.hours[i]));
        final para = pb.build()
          ..layout(const ui.ParagraphConstraints(width: 19));
        canvas.drawParagraph(
            para, Offset(g.rect.left, g.rect.top + i * rowH + rowH / 2 - 5));
      }
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_HourLabelFix old) => false;
}

/// 찍은 플래너 그림 + 눈금 숫자. 375x667.
class _PlannerPicture extends StatelessWidget {
  final ui.Image image;
  final List<_Grid> grids;
  const _PlannerPicture(this.image, this.grids);

  @override
  Widget build(BuildContext context) => SizedBox.fromSize(
        size: _plannerSize,
        child: Stack(fit: StackFit.expand, children: [
          RawImage(image: image, fit: BoxFit.fill, filterQuality: FilterQuality.high),
          CustomPaint(painter: _HourLabelFix(grids)),
        ]),
      );
}

/// 플래너 그림에서 [src] 부분만 잘라 [scale]배로 보여준다.
class _Crop extends StatelessWidget {
  final Widget picture;
  final Rect src;
  final double scale;
  final double radius;
  const _Crop(this.picture, this.src, this.scale, {this.radius = 0});

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: SizedBox(
          width: src.width * scale,
          height: src.height * scale,
          child: OverflowBox(
            alignment: Alignment.topLeft,
            minWidth: _plannerSize.width * scale,
            maxWidth: _plannerSize.width * scale,
            minHeight: _plannerSize.height * scale,
            maxHeight: _plannerSize.height * scale,
            child: Transform.translate(
              offset: Offset(-src.left * scale, -src.top * scale),
              child: FittedBox(fit: BoxFit.fill, child: picture),
            ),
          ),
        ),
      );
}

/// 스토리 UI가 덮는 영역을 빗금 대신 반투명 띠로 표시한다(검증용 그림에만).
class _SafeGuide extends CustomPainter {
  // 전체 높이 대비: 위 250px / 아래 340px (1080×1920 기준)
  static const double topFrac = 250 / 1920, bottomFrac = 340 / 1920;
  const _SafeGuide();

  @override
  void paint(Canvas canvas, Size size) {
    final shade = Paint()..color = const Color(0x55E5484D);
    final line = Paint()
      ..color = const Color(0xFFE5484D)
      ..strokeWidth = 1;
    final t = size.height * topFrac, b = size.height * (1 - bottomFrac);
    canvas.drawRect(Rect.fromLTRB(0, 0, size.width, t), shade);
    canvas.drawRect(Rect.fromLTRB(0, b, size.width, size.height), shade);
    canvas.drawLine(Offset(0, t), Offset(size.width, t), line);
    canvas.drawLine(Offset(0, b), Offset(size.width, b), line);
    void label(String s, double y) {
      final tp = TextPainter(
        text: TextSpan(
            text: s,
            style: const TextStyle(
                fontFamily: 'Roboto',
                fontFamilyFallback: ['KR'],
                fontSize: 9,
                fontWeight: FontWeight.w700,
                color: Color(0xFFB4232A))),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(size.width - tp.width - 6, y));
    }

    label('스토리 상단 UI (위 250px)', t - 13);
    label('답장·공유 바 (아래 340px)', b + 3);
  }

  @override
  bool shouldRepaint(_SafeGuide old) => false;
}

Widget _wordmark({Color color = const Color(0xFF6B6A85)}) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(Icons.play_arrow_rounded, size: 13, color: color),
        const SizedBox(width: 1),
        Text('Noting',
            style: TextStyle(
                fontFamily: 'Samanco',
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: color,
                letterSpacing: 0.2)),
      ],
    );

String _hm(int minutes) {
  final h = minutes ~/ 60, m = minutes % 60;
  if (h == 0) return '${m}m';
  return m == 0 ? '${h}h' : '${h}h ${m}m';
}

/// 시안 A — 지금 출력 그대로, 내용이 안전영역 안에 들어오게 줄여 넣고 워드마크만 더한다.
class _StoryA extends StatelessWidget {
  final Widget picture;
  final List<_Grid> grids;
  const _StoryA(this.picture, this.grids);

  @override
  Widget build(BuildContext context) {
    // 날짜 글자 윗변(y=52)부터 그리드 아랫변까지가 "내용". 그 아래 워드마크 한 줄.
    const contentTop = 52.0;
    final contentBottom =
        grids.map((g) => g.rect.bottom).reduce((a, b) => a > b ? a : b);
    const wmGap = 8.0, wmH = 22.0; // 375 좌표 단위 (워드마크의 g 꼬리까지 안전영역 안에 들어오게 넉넉히)
    final s = (_safeBottom - _safeTop) / (contentBottom - contentTop + wmGap + wmH);
    final cardTop = _safeTop - (contentTop - _cardRect.top) * s;
    return Container(
      width: _storyW,
      height: _storyH,
      color: Colors.white,
      child: Stack(children: [
        Positioned(
          top: cardTop,
          left: (_storyW - _cardRect.width * s) / 2,
          child: _Crop(picture, _cardRect, s, radius: 28 * s),
        ),
        Positioned(
          top: _safeTop + (contentBottom - contentTop + wmGap) * s,
          left: 0,
          right: 0,
          child: Center(
              child: Transform.scale(scale: s / 0.82, child: _wordmark())),
        ),
      ]),
    );
  }
}

/// 시안 B — 같은 패널(체크리스트 + 시간표)에 "오늘 쓴 시간" 범례와 합계를 붙인다.
class _StoryB extends StatelessWidget {
  final Widget picture;
  final List<_Grid> grids;
  const _StoryB(this.picture, this.grids);

  @override
  Widget build(BuildContext context) {
    // 패널만(날짜 줄 제외) 잘라 낸다: 카드 안쪽 여백 22를 뺀 폭, 첫 패널 윗변 ~ 그리드 아랫변.
    final top = grids.map((g) => g.rect.top).reduce((a, b) => a < b ? a : b);
    final bottom =
        grids.map((g) => g.rect.bottom).reduce((a, b) => a > b ? a : b);
    final panels = Rect.fromLTRB(_cardRect.left + 22, top, _cardRect.right - 22, bottom);
    const headerH = 30.0, gap = 10.0, wmH = 18.0;
    const panelH = (_safeBottom - _safeTop) - headerH - gap - gap - wmH;
    final s = panelH / panels.height;

    final total = sampleTodos.fold<int>(0, (a, t) => a + minutesOf(t.id!));
    final work = minutesOf(1);
    const ink = Color(0xFF1A1A2E);

    Widget legendRow(int i) {
      final t = sampleTodos[i];
      final m = minutesOf(t.id!);
      return Padding(
        padding: const EdgeInsets.only(bottom: 11),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(
            margin: const EdgeInsets.only(top: 3),
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: plannerColorAt(i), shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(t.text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontFamily: 'Samanco',
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF55546B),
                      height: 1.15)),
              Text(m == 0 ? '—' : _hm(m),
                  style: const TextStyle(
                      fontFamily: 'Samanco',
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: ink,
                      height: 1.2)),
            ]),
          ),
        ]),
      );
    }

    return Container(
      width: _storyW,
      height: _storyH,
      color: const Color(0xFFF0EFF8), // 플래너 카드와 같은 연보라를 화면 전체에
      child: Stack(children: [
        Positioned(
          top: _safeTop,
          left: 20,
          right: 20,
          height: headerH,
          child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            const Text('Fri 12.11.',
                style: TextStyle(
                    fontFamily: 'Samanco',
                    fontSize: 21,
                    fontWeight: FontWeight.w700,
                    color: ink,
                    letterSpacing: -0.3,
                    height: 1.1)),
            const Spacer(),
            Text('기록 ${_hm(total)}',
                style: const TextStyle(
                    fontFamily: 'Samanco',
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF55546B),
                    height: 1.3)),
          ]),
        ),
        Positioned(
          top: _safeTop + headerH + gap,
          left: 20,
          child: _Crop(picture, panels, s),
        ),
        Positioned(
          top: _safeTop + headerH + gap + 6,
          left: 20 + panels.width * s + 14,
          right: 16,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('오늘 쓴 시간',
                style: TextStyle(
                    fontFamily: 'Samanco',
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF8A89A0))),
            const SizedBox(height: 10),
            for (int i = 0; i < sampleTodos.length; i++) legendRow(i),
            const SizedBox(height: 4),
            Container(height: 1, color: const Color(0xFFDAD9EA)),
            const SizedBox(height: 10),
            Text('회사 ${_hm(work)}',
                style: const TextStyle(
                    fontFamily: 'Samanco',
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: ink)),
            const SizedBox(height: 3),
            Text('내 시간 ${_hm(total - work)}',
                style: const TextStyle(
                    fontFamily: 'Samanco',
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: ink)),
          ]),
        ),
        Positioned(
          top: _safeBottom - wmH,
          left: 20,
          right: 20,
          height: wmH,
          child: Align(alignment: Alignment.bottomLeft, child: _wordmark()),
        ),
      ]),
    );
  }
}

void main() {
  setUpAll(loadProtoFonts);

  testWidgets('현재 공유 이미지 측정 + 스토리 시안 A·B', (tester) async {
    // ── 1. 지금 앱 화면을 그대로 띄워 내보내기 영역을 찍는다 ───────────────────────────
    setSurface(tester, const Size(412, 915));
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: protoTheme(),
      home: PlannerScreen(
          date: sampleDate, todos: sampleTodos, timeRecords: sampleRecords),
    ));
    await tester.pumpAndSettle();

    final boundary = find
        .descendant(
            of: find.byType(FittedBox), matching: find.byType(RepaintBoundary))
        .first;
    expect(tester.getSize(boundary), _plannerSize);

    // 화면 좌표 → 375x667 좌표
    final origin = tester.getTopLeft(boundary);
    final k = tester.getRect(boundary).width / _plannerSize.width;
    Rect local(Rect r) => Rect.fromLTRB((r.left - origin.dx) / k,
        (r.top - origin.dy) / k, (r.right - origin.dx) / k, (r.bottom - origin.dy) / k);

    final gridRects = <Rect>[];
    for (final e in find
        .descendant(of: boundary, matching: find.byType(CustomPaint))
        .evaluate()) {
      final r = local(tester.getRect(find.byWidget(e.widget)));
      if (r.width > 50) gridRects.add(r);
    }
    expect(gridRects.length, 3);
    gridRects.sort((a, b) =>
        a.left != b.left ? a.left.compareTo(b.left) : a.top.compareTo(b.top));
    final grids = [
      _Grid(gridRects[0], const [0, 1, 2, 3, 4, 5]),
      _Grid(gridRects[1], const [6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17]),
      _Grid(gridRects[2], const [18, 19, 20, 21, 22, 23]),
    ];
    final dateRect = local(tester.getRect(find.text('Fri 12.11.')));

    final raw = await capture(tester, boundary, saveAs: 'planner_current_raw.png');
    expect([raw.width, raw.height], [1125, 2001]);

    // ── 2. 측정값 ────────────────────────────────────────────────────────────────
    final contentBottom = grids.map((g) => g.rect.bottom).reduce((a, b) => a > b ? a : b);
    final contentTop = grids.map((g) => g.rect.top).reduce((a, b) => a < b ? a : b);
    // 1080x1920으로 환산한 픽셀(스토리가 실제로 쓰는 크기)
    double s1080(double y375) => y375 * 1920 / _plannerSize.height;
    final lastRowH = grids[2].rect.height / 6;
    final metrics = <String>[
      'export_logical=375x667',
      'export_pixels=${raw.width}x${raw.height}',
      'aspect=${(raw.width / raw.height).toStringAsFixed(5)}  (9:16=${(9 / 16).toStringAsFixed(5)})',
      '--- 1080x1920으로 환산한 y좌표(px) ---',
      'date_header=${s1080(dateRect.top).round()}..${s1080(dateRect.bottom).round()}   (안전영역 시작 250)',
      'panels=${s1080(contentTop).round()}..${s1080(contentBottom).round()}   (안전영역 250..1580)',
      'bottom_overlap_px=${(s1080(contentBottom) - 1580).round()}',
      'last_hour_row_px=${s1080(grids[2].rect.bottom - lastRowH).round()}..${s1080(grids[2].rect.bottom).round()}',
      'last_hour_row_hidden=${(((s1080(contentBottom) - 1580) / (s1080(lastRowH))) * 100).round()}%',
      'wordmark_or_app_name_in_image=없음',
    ];
    File('$kOutDir/planner_current_metrics.txt')
      ..parent.createSync(recursive: true)
      ..writeAsStringSync('${metrics.join('\n')}\n');
    // ignore: avoid_print
    metrics.forEach(print);

    final picture = _PlannerPicture(raw, grids);
    Future<void> shoot(Widget child, Size size, String name) async {
      final key = GlobalKey();
      setSurface(tester, size);
      await tester.pumpWidget(MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: protoTheme(),
        home: Material(
          color: Colors.white,
          child: Align(
            alignment: Alignment.topLeft,
            child: RepaintBoundary(key: key, child: child),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      final img = await capture(tester, find.byKey(key), saveAs: name);
      // ignore: avoid_print
      print('$name ${img.width}x${img.height}');
    }

    Widget guided(Widget child, Size size) => SizedBox.fromSize(
          size: size,
          child: Stack(fit: StackFit.expand, children: [
            child,
            const CustomPaint(painter: _SafeGuide()),
          ]),
        );

    // ── 3. 현재 출력(눈금 숫자 보정) + 안전영역 표시 ──────────────────────────────────
    await shoot(picture, _plannerSize, 'planner_current.png');
    await shoot(guided(picture, _plannerSize), _plannerSize, 'planner_current_safe.png');

    // ── 4. 시안 A·B (1080x1920) + 안전영역 표시본 ───────────────────────────────────
    const story = Size(_storyW, _storyH);
    await shoot(_StoryA(picture, grids), story, 'story_a.png');
    await shoot(guided(_StoryA(picture, grids), story), story, 'story_a_safe.png');
    await shoot(_StoryB(picture, grids), story, 'story_b.png');
    await shoot(guided(_StoryB(picture, grids), story), story, 'story_b_safe.png');
  });
}
