// 시안 스크린샷용 공통 도구 (design/target-a-prototypes 브랜치 전용 — 머지하지 않는다).
//
// `flutter test`는 기본으로 모든 글자를 네모로 그린다. 실제 화면처럼 보이게 하려고
// 글꼴 파일을 직접 읽어 등록한다.
//  - Samanco: 앱이 쓰는 플래너 글꼴 (assets/fonts, gitignore — 이 맥에 있어야 한다)
//  - Roboto / MaterialIcons: Flutter SDK 캐시에 들어 있는 Android 기본 글꼴·아이콘
//  - 한글: 기기에서는 삼성 기본 한글 글꼴로 나오지만 여기서는 macOS의 Apple SD Gothic Neo로 대신한다.
//    → 한글 자형은 실기기와 다르다. 배치·크기·색은 같다.

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const kOutDir = 'build/proto_out';

String _flutterRoot() {
  final env = Platform.environment['FLUTTER_ROOT'];
  if (env != null && env.isNotEmpty) return env;
  // fvm이 걸어 둔 링크
  return Directory('.fvm/flutter_sdk').resolveSymbolicLinksSync();
}

Future<ByteData> _bytes(String path) async {
  final b = await File(path).readAsBytes();
  return ByteData.view(Uint8List.fromList(b).buffer);
}

Future<void> _load(String family, List<String> paths) async {
  final loader = FontLoader(family);
  for (final p in paths) {
    if (File(p).existsSync()) loader.addFont(_bytes(p));
  }
  await loader.load();
}

/// 글꼴을 등록한다. [defaultFamilies]는 "글꼴을 지정하지 않은 글자"가 쓰는 이름 —
/// 테스트 엔진은 그런 글자를 시험용 글꼴로 그리므로, 같은 이름으로 Roboto를 덮어 등록한다.
Future<void> loadProtoFonts() async {
  final mf = '${_flutterRoot()}/bin/cache/artifacts/material_fonts';
  final roboto = [
    '$mf/Roboto-Regular.ttf',
    '$mf/Roboto-Medium.ttf',
    '$mf/Roboto-Bold.ttf',
    '$mf/Roboto-Light.ttf',
  ];
  await _load('Roboto', roboto);
  // 글꼴 이름이 없는 글자(플래너 시간 눈금)는 엔진이 호스트 OS의 기본 글꼴 이름으로 찾는다.
  // macOS에서 도는 테스트 엔진이라 그 이름들에 Roboto를 등록해 둔다.
  for (final f in const [
    'FlutterTest',
    'Ahem',
    '.AppleSystemUIFont',
    '.SF NS',
    '.SF NS Text',
    'Helvetica',
    'sans-serif',
  ]) {
    await _load(f, ['$mf/Roboto-Regular.ttf']);
  }
  await _load('MaterialIcons', ['$mf/MaterialIcons-Regular.otf']);
  await _load('Samanco', ['assets/fonts/BinggraeSamanco-Bold.otf']);
  await _load('KR', [
    '/System/Library/Fonts/AppleSDGothicNeo.ttc',
    '/System/Library/Fonts/Supplemental/AppleGothic.ttf',
  ]);
  // 지금 온보딩의 🗓 이모지용. 기기에서는 Noto Color Emoji로 나오므로 그림 모양은 다르다.
  await _load('Emoji', ['/System/Library/Fonts/Apple Color Emoji.ttc']);
}

/// 앱 테마(main.dart의 밝은 테마 색)에 시안용 글꼴만 얹은 것.
ThemeData protoTheme() {
  const surface = Color(0xFFFAF7F2);
  const primary = Color(0xFF7C5C3E);
  const onSurface = Color(0xFF2C1F14);
  return ThemeData(
    useMaterial3: true,
    fontFamily: 'Roboto',
    fontFamilyFallback: const ['KR', 'Emoji'],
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
  );
}

/// 화면 크기를 논리 픽셀로 정한다.
void setSurface(WidgetTester tester, Size logical, {double dpr = 3.0}) {
  tester.view.devicePixelRatio = dpr;
  tester.view.physicalSize = logical * dpr;
  addTearDown(tester.view.reset);
}

/// RepaintBoundary 하나를 PNG로 저장한다. 앱의 `_exportImage`와 같은 방법(toImage).
Future<ui.Image> capture(WidgetTester tester, Finder boundary,
    {double pixelRatio = 3.0, String? saveAs}) async {
  final ro = tester.renderObject<RenderRepaintBoundary>(boundary);
  late ui.Image image;
  await tester.runAsync(() async {
    image = await ro.toImage(pixelRatio: pixelRatio);
    if (saveAs != null) {
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      final f = File('$kOutDir/$saveAs');
      f.parent.createSync(recursive: true);
      f.writeAsBytesSync(data!.buffer.asUint8List());
    }
  });
  return image;
}
