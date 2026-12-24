// 플래너 공유의 '스토리용' 형식 (#95, 시안 A).
//
// 원본 공유 그림(1125×2001)을 **다시 그리지 않는다.** 공유 버튼이 방금 찍은 바로 그 그림을
// 줄여서 1080×1920 캔버스에 놓고, 아래에 `▶ Noting` 한 줄을 얹는다. 그래서 플래너 위젯 ·
// 색 · 글꼴이 바뀌면 이 형식도 따라 바뀌고, 이 파일에는 플래너에 관한 값이 하나도 없다.
//
// ⛔ 원본 형식은 이 파일을 지나지 않는다(planner_screen.dart `_exportImage`). 원본 출력은
//    이 변경 전과 바이트 단위로 같아야 한다 — CLAUDE.md '불변 제약'의 예외 조건이다.
//
// 왜 필요한가: 원본을 스토리에 그대로 올리면 날짜 줄이 위쪽 250px(계정 줄)에, 시간표 마지막
// 줄이 아래쪽 340px(답장 창)에 걸린다(docs/research/2026-12-12_share_loop.md 1.2절).
//
// 값의 출처: 워드마크의 크기 · 색 · 간격과 "내용 + 워드마크를 안전영역 높이에 맞춘다"는 배치는
// design/target-a-prototypes 브랜치 test/proto/story_mock_test.dart 의 `_StoryA`에서 옮겼다
// (그 브랜치는 머지하지 않는다 — 값만 가져왔다).

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'story_layout.dart';

/// 캔버스 바탕. 시안 A는 흰색이다 — 원본 그림의 바깥 여백과 같은 색이라 이음매가 안 보인다.
const kStoryBackground = Color(0xFFFFFFFF);

/// 워드마크 `▶ Noting`. ▶는 이 앱의 핵심 동작(시간 기록 시작)이라 그대로 쓴다.
/// ▶는 글자가 아니라 윤곽으로 그린다([_playMark]).
const kStoryWordmarkText = 'Noting';
const kStoryWordmarkColor = Color(0xFF6B6A85);

// ── 시안 A의 값 ──────────────────────────────────────────────────────────────
// 플래너 논리 좌표(375 폭) 기준: 시간표 끝에서 워드마크 칸까지의 틈, 워드마크 칸의 높이.
// 칸 높이가 글자보다 넉넉한 것은 g의 꼬리까지 안전영역 안에 들어오게 하려는 것이다.
const _wordmarkGap = 8.0;
const _wordmarkBoxHeight = 22.0;
// 스토리 논리 좌표(360 폭 = 1080px ÷ 3) 기준: 글자 · 아이콘 크기와 둘 사이.
const _wordmarkFontSize = 12.0;
const _wordmarkIconSize = 13.0;
const _wordmarkIconGap = 1.0;
const _wordmarkLetterSpacing = 0.2;
// 시안은 워드마크를 "플래너가 0.82배일 때 위 크기"로 잡고 플래너와 같이 늘고 줄게 했다.
const _wordmarkReferenceScale = 0.82;
const _storyLogicalWidth = 360.0;

/// 공유 영역([boundary]) 안에서 실제 내용(글자 · 아이콘 · 시간표)이 차지하는 테두리. 논리 좌표.
///
/// 스토리용이 "무엇을 안전영역 안에 넣을지" 정할 때 쓴다. planner_screen.dart의 여백 값을
/// 여기에 옮겨 적지 않고 그려진 결과에서 잰다 — 글자(RenderParagraph, 아이콘 포함)와
/// 시간표(RenderCustomPaint)를 모두 감싸는 사각형이다. 카드의 빈 연보라 여백과 그 바깥 흰
/// 여백은 내용이 아니다(가려져도 잃는 것이 없다).
Rect measurePlannerContent(RenderRepaintBoundary boundary) {
  Rect? bounds;
  void visit(RenderObject node) {
    if (node is RenderParagraph || node is RenderCustomPaint) {
      final box = node as RenderBox;
      final rect = MatrixUtils.transformRect(
        box.getTransformTo(boundary),
        Offset.zero & box.size,
      );
      bounds = bounds == null ? rect : bounds!.expandToInclude(rect);
    }
    node.visitChildren(visit);
  }

  boundary.visitChildren(visit);
  if (bounds == null) throw StateError('공유 영역 안에 그려진 내용이 없다');
  return bounds!;
}

/// 스토리용 배치. [imageSize]는 원본 그림의 픽셀 크기, [content]는 그 그림의 논리 좌표로 잰
/// 내용 테두리, [pixelRatio]는 논리 1이 그림에서 몇 픽셀인지(앱은 3.0).
///
/// 돌려주는 값은 전부 캔버스(1080×1920) 픽셀이다. 내용(날짜 줄 ~ 시간표 끝)과 워드마크 칸이
/// 안전영역(y 250~1580)에 꼭 맞게 들어간다.
FramedLayout storyShareLayout({
  required Size imageSize,
  required Rect content,
  required double pixelRatio,
}) =>
    frameLayout(
      imageSize: imageSize,
      content: Rect.fromLTRB(
        content.left * pixelRatio,
        content.top * pixelRatio,
        content.right * pixelRatio,
        content.bottom * pixelRatio,
      ),
      wordmarkGap: _wordmarkGap * pixelRatio,
      wordmarkHeight: _wordmarkBoxHeight * pixelRatio,
    );

/// 화면에 떠 있는 플래너의 공유 그림([planner] — [boundary]를 찍은 것)으로 스토리용 그림을 만든다.
Future<ui.Image> composeStoryFromPlanner(
  ui.Image planner,
  RenderRepaintBoundary boundary,
) =>
    composeStoryImage(
      planner,
      content: measurePlannerContent(boundary),
      pixelRatio: planner.width / boundary.size.width,
    );

/// 흰 1080×1920 캔버스에 [planner]를 줄여 놓고 `▶ Noting`을 얹은 그림.
///
/// [planner]의 픽셀은 건드리지 않는다 — 그림 전체를 한 번 줄여 그릴 뿐이다(자르지 않는다).
Future<ui.Image> composeStoryImage(
  ui.Image planner, {
  required Rect content,
  required double pixelRatio,
}) async {
  final layout = storyShareLayout(
    imageSize: Size(planner.width.toDouble(), planner.height.toDouble()),
    content: content,
    pixelRatio: pixelRatio,
  );

  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder, Offset.zero & kStoryCanvas);
  canvas.drawRect(Offset.zero & kStoryCanvas, Paint()..color = kStoryBackground);
  canvas.drawImageRect(
    planner,
    Rect.fromLTWH(0, 0, planner.width.toDouble(), planner.height.toDouble()),
    layout.image,
    // 1에 가까운 축소(약 0.82배)라 밉맵을 섞는 medium보다 high가 덜 흐리다
    // (tool/render_daily의 스토리 틀과 같은 선택).
    Paint()..filterQuality = FilterQuality.high,
  );
  // 시안의 워드마크 배율: 플래너가 줄어든 만큼 같이 줄어든다.
  final plannerScale = layout.scale * pixelRatio * _storyLogicalWidth / kStoryCanvas.width;
  paintStoryWordmark(
    canvas,
    layout.wordmark,
    kStoryCanvas.width / _storyLogicalWidth * plannerScale / _wordmarkReferenceScale,
  );

  final picture = recorder.endRecording();
  try {
    return await picture.toImage(
      kStoryCanvas.width.toInt(),
      kStoryCanvas.height.toInt(),
    );
  } finally {
    picture.dispose();
  }
}

/// [box] 한가운데에 `▶ Noting`을 그린다. [unit]은 시안의 논리 1이 캔버스에서 몇 픽셀인지.
///
/// 글자가 칸보다 크면 칸에 맞게 줄인다. 칸은 안전영역 안에 잡혀 있으므로(배치 계산),
/// 글꼴의 줄 높이가 어떻든 워드마크가 안전영역 밖으로 나가지 않는다.
/// (앱의 글꼴 · 시안의 크기에서는 줄일 일이 없다 — 글꼴이 바뀌었을 때를 위한 장치라,
/// 테스트가 좁은 칸을 직접 줘서 본다.)
@visibleForTesting
void paintStoryWordmark(Canvas canvas, Rect box, double unit) {
  TextPainter name(double u) => TextPainter(
        text: TextSpan(
          text: kStoryWordmarkText,
          style: TextStyle(
            fontFamily: 'Samanco',
            fontSize: _wordmarkFontSize * u,
            fontWeight: FontWeight.w700,
            color: kStoryWordmarkColor,
            letterSpacing: _wordmarkLetterSpacing * u,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();

  // ▶가 들어가는 정사각 칸 + 틈 + 글자. 폭 · 높이는 [u]에 비례한다(글자도 그렇다).
  var u = unit;
  var word = name(u);
  double width() => (_wordmarkIconSize + _wordmarkIconGap) * u + word.width;
  double height() => math.max(_wordmarkIconSize * u, word.height);
  final fit = math.min(box.width / width(), box.height / height());
  if (fit < 1) {
    word.dispose();
    u = unit * fit;
    word = name(u);
  }

  final left = box.center.dx - width() / 2;
  final side = _wordmarkIconSize * u;
  canvas.drawPath(
    _playMark(Rect.fromLTWH(left, box.center.dy - side / 2, side, side)),
    Paint()
      ..color = kStoryWordmarkColor
      ..isAntiAlias = true,
  );
  word.paint(
    canvas,
    Offset(left + (_wordmarkIconSize + _wordmarkIconGap) * u,
        box.center.dy - word.height / 2),
  );
  word.dispose();
}

/// [box](정사각) 안의 ▶ — 시안이 쓴 Material 아이콘 `play_arrow_rounded`의 윤곽(24×24 기준)이다.
///
/// 아이콘 글꼴의 글리프를 부르지 않고 직접 그리는 이유: 릴리스 빌드는 쓰이는 아이콘만 남기고
/// 아이콘 글꼴을 줄인다. 이 글리프는 앱의 다른 곳에서 쓰지 않고, 위젯이 아닌 캔버스에서 부르는
/// 길이 그 검사에 잡히는지는 릴리스 빌드를 해 봐야 안다(#95는 빌드 금지). 윤곽으로 그리면
/// 글꼴과 무관해서 확인할 것이 남지 않는다.
Path _playMark(Rect box) {
  final k = box.width / 24;
  double x(double v) => box.left + v * k;
  double y(double v) => box.top + v * k;
  return Path()
    ..moveTo(x(8), y(6.82))
    ..lineTo(x(8), y(17.18))
    ..cubicTo(x(8), y(17.97), x(8.87), y(18.45), x(9.54), y(18.02))
    ..lineTo(x(17.68), y(12.84))
    ..cubicTo(x(18.3), y(12.45), x(18.3), y(11.55), x(17.68), y(11.15))
    ..lineTo(x(9.54), y(5.98))
    ..cubicTo(x(8.87), y(5.55), x(8), y(6.03), x(8), y(6.82))
    ..close();
}
