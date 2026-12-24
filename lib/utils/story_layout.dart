// 스토리 캔버스(1080×1920) 위에 플래너 그림을 어디에 얼마나 크게 놓을지 — 계산만.
// 그림을 그리지 않는 순수 함수라 테스트가 쉽다(test/render_daily_test.dart).
//
// 쓰는 곳이 둘이다: 앱의 '스토리용' 공유(lib/utils/story_share.dart, #95)와 폰 없이 뽑는 도구
// (tool/render_daily, #51). #95 전에는 도구 폴더에 있었고, 계산이 둘로 갈라지지 않게 옮겨 왔다.

import 'dart:math' as math;
import 'dart:ui';

/// 인스타그램 스토리 권장 크기.
const kStoryCanvas = Size(1080, 1920);

/// 스토리 화면에서 계정 줄(위)과 답장 창(아래)이 덮는 구역.
/// 리드 지시서(2026-12-12)의 값이다. 실제 인스타그램 화면에서 잰 값이 아니다
/// (docs/IMPOSSIBLE.md 2026-12-12 5번).
const kStorySafeTop = 250.0;
const kStorySafeBottom = 1920.0 - 340.0;

/// [src]를 자르지 않고 [canvas] 안에 가장 크게, 가운데에.
Rect fitContain(Size src, Size canvas) {
  final k = math.min(canvas.width / src.width, canvas.height / src.height);
  final w = src.width * k, h = src.height * k;
  return Rect.fromLTWH((canvas.width - w) / 2, (canvas.height - h) / 2, w, h);
}

class FramedLayout {
  /// 플래너 그림 전체가 놓이는 자리(캔버스 좌표).
  final Rect image;

  /// 앱 이름 한 줄이 들어가는 칸(캔버스 좌표).
  final Rect wordmark;

  /// 원본 픽셀 → 캔버스 픽셀 배율.
  final double scale;

  const FramedLayout({
    required this.image,
    required this.wordmark,
    required this.scale,
  });
}

/// 스토리용 틀: 플래너의 **내용**(날짜 줄 ~ 시간표 끝)과 그 아래 앱 이름 한 줄이
/// 안전영역 안에 들어오도록 그림 전체를 줄여 놓는다.
///
/// [content]는 원본 그림 픽셀 좌표로 잰 내용의 테두리다. 그림의 흰 여백과 카드의 아래
/// 여백은 안전영역 밖으로 나가도 된다 — 가려져도 잃는 것이 없다. 다만 그림이 캔버스
/// 밖으로 나가 **잘리는 일은 없게** 한다.
FramedLayout frameLayout({
  required Size imageSize,
  required Rect content,
  required double wordmarkGap,
  required double wordmarkHeight,
  Size canvas = kStoryCanvas,
  double safeTop = kStorySafeTop,
  double safeBottom = kStorySafeBottom,
}) {
  final needed = content.height + wordmarkGap + wordmarkHeight;
  final k = [
    (safeBottom - safeTop) / needed, // 내용 + 앱 이름이 안전영역 높이에 맞게
    canvas.width / imageSize.width, // 좌우로 안 잘리게
    if (content.top > 0) safeTop / content.top, // 위로 안 잘리게
    (canvas.height - safeTop) / (imageSize.height - content.top), // 아래로 안 잘리게
  ].reduce(math.min);

  final left = (canvas.width - imageSize.width * k) / 2;
  final top = safeTop - content.top * k;
  final markTop = top + (content.bottom + wordmarkGap) * k;
  return FramedLayout(
    scale: k,
    image: Rect.fromLTWH(left, top, imageSize.width * k, imageSize.height * k),
    wordmark: Rect.fromLTWH(
      left + content.left * k,
      markTop,
      content.width * k,
      wordmarkHeight * k,
    ),
  );
}
