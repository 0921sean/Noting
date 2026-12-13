// 화면에 떠 있는 PlannerScreen에서 공유 그림을 뽑는다 — 앱의 공유 버튼과 같은 방법으로.
//
// ⛔ planner_screen.dart는 건드리지 않는다. 화면을 그대로 띄운 뒤, 공유 버튼이 찍는 바로 그
//    RepaintBoundary를 찾아 같은 배율로 찍는다. 플래너 위젯을 여기에 베껴 두지 않는다.

import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:noting/screens/planner_screen.dart';

/// 앱이 공유할 때 쓰는 배율 (planner_screen.dart `_exportImage`의 `toImage(pixelRatio: 3.0)`).
const kExportPixelRatio = 3.0;

/// 공유 그림의 논리 크기. 앱이 이 크기를 바꾸면 이 도구가 조용히 다른 크기를 내지 않도록
/// 여기서 한 번 더 확인한다(1125×2001 = 375×667 × 3).
const kExportLogicalSize = Size(375, 667);

/// [root] 아래의 PlannerScreen에서, 공유 버튼이 찍는 RepaintBoundary를 찾는다.
///
/// 그 경계는 PlannerScreen이 GlobalKey(`_plannerKey`)를 건 유일한 RepaintBoundary다.
/// 프레임워크가 끼워 넣는 RepaintBoundary(내비게이터, 오버레이)는 GlobalKey를 쓰지 않는다.
RenderRepaintBoundary findPlannerBoundary(Element root) {
  Element? screen;
  void findScreen(Element e) {
    if (screen != null) return;
    if (e.widget is PlannerScreen) {
      screen = e;
      return;
    }
    e.visitChildren(findScreen);
  }

  if (root.widget is PlannerScreen) {
    screen = root;
  } else {
    root.visitChildren(findScreen);
  }
  if (screen == null) throw StateError('화면에 PlannerScreen이 없다');

  final found = <RenderRepaintBoundary>[];
  void findBoundary(Element e) {
    final w = e.widget;
    if (w is RepaintBoundary && w.key is GlobalKey) {
      found.add(e.renderObject! as RenderRepaintBoundary);
    }
    e.visitChildren(findBoundary);
  }

  screen!.visitChildren(findBoundary);
  if (found.length != 1) {
    throw StateError('GlobalKey가 걸린 RepaintBoundary가 ${found.length}개다 (1개여야 한다) — '
        'planner_screen.dart의 구조가 바뀌었는지 확인할 것');
  }
  final boundary = found.single;
  if (boundary.size != kExportLogicalSize) {
    throw StateError('공유 영역 크기가 ${boundary.size}다 (기대: $kExportLogicalSize)');
  }
  return boundary;
}

/// 앱의 `_exportImage`와 같은 호출.
Future<ui.Image> captureLikeApp(RenderRepaintBoundary boundary) =>
    boundary.toImage(pixelRatio: kExportPixelRatio);

/// 그림 안에서 실제 내용(글자·아이콘·시간표)이 차지하는 테두리. 논리 좌표(375×667 기준).
///
/// 스토리용 틀이 "무엇을 안전영역 안에 넣을지" 정할 때 쓴다. planner_screen.dart의 여백 값을
/// 여기에 옮겨 적는 대신, 그려진 결과에서 잰다 — 글자(RenderParagraph, 아이콘 포함)와
/// 시간표(RenderCustomPaint)를 모두 감싸는 사각형이다.
Rect measureContent(RenderRepaintBoundary boundary) {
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
