// 하루 플래너 공유 이미지를 화면 없이 뽑는다. scripts/render_daily.sh 가 부른다.
//
// `flutter test`가 아니라 flutter_tester(테스트가 쓰는 화면 없는 엔진)를 **테스트 글꼴 없이**
// 직접 돌린다. 이유는 시간 눈금 숫자다: 플래너는 그 글자에 글꼴 이름을 주지 않는데,
// `flutter test`는 이름 없는 글자를 무조건 시험용 글꼴(네모)로 그린다 — 다른 글꼴을 같은
// 이름으로 등록해도 바뀌지 않는다(docs/IMPOSSIBLE.md 2026-12-12 4번). 테스트 글꼴을 끄면
// 엔진이 호스트의 기본 글꼴 이름으로 찾으므로, 그 이름에 Android 기본 글꼴(Roboto)을
// 등록해 기기와 같은 글꼴로 그리게 할 수 있다.
//
// 입력은 환경변수로 받는다(엔진이 Dart 쪽에 명령줄 인자를 넘겨주지 않는다).

import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:noting/main.dart' show NotingApp;
import 'package:noting/screens/planner_screen.dart';
import 'package:noting/utils/story_layout.dart';
import 'package:noting/utils/story_share.dart';

import 'capture.dart';
import 'day_data.dart';
import 'font_coverage.dart';

const _samancoAsset = 'assets/fonts/BinggraeSamanco-Bold.otf';
const _iconsAsset = 'fonts/MaterialIcons-Regular.otf';

// 스토리용 틀의 앱 이름 한 줄. 크기는 플래너 논리 좌표(375 폭) 기준이고 그림과 함께 줄어든다.
const _wordmark = 'Noting';
const _wordmarkColor = Color(0xFF6B6A85);
const _wordmarkFontSize = 12.0;
const _wordmarkGap = 8.0;
const _wordmarkHeight = 22.0;

Future<void> main() async {
  // 무인으로 도는 도구라, 어디선가 멈추면 끝없이 기다리지 않고 실패로 끝낸다.
  Timer(const Duration(seconds: 50), () => _fail('50초 안에 끝나지 않았다'));
  try {
    await _run();
  } on FormatException catch (e) {
    _fail('입력이 잘못됐다 — ${e.message}'); // 입력 탓이라 스택은 소음이다
  } catch (e, st) {
    _fail('$e\n$st');
  }
  await stdout.flush();
  exit(0);
}

Never _fail(String message) {
  stderr.writeln('[render_daily] 실패: $message');
  exit(1);
}

String _env(String name) {
  final v = Platform.environment[name];
  if (v == null || v.isEmpty) _fail('환경변수 $name 이 없다 (scripts/render_daily.sh 로 실행할 것)');
  return v;
}

Future<void> _run() async {
  final input = _env('RENDER_DAILY_INPUT');
  final outDir = Directory(_env('RENDER_DAILY_OUT'));
  final roboto = _env('RENDER_DAILY_ROBOTO');
  final framed = Platform.environment['RENDER_DAILY_FRAME'] == '1';
  final appStory = Platform.environment['RENDER_DAILY_APP_STORY'] == '1';
  final textScale =
      double.tryParse(Platform.environment['RENDER_DAILY_TEXT_SCALE'] ?? '') ??
          1.0;

  final day = DayData.fromJson(File(input).readAsStringSync());

  WidgetsFlutterBinding.ensureInitialized();
  // 이 엔진은 맥에서 돈다. 플랫폼에 따라 달라지는 기본값이 기기(Android)와 같도록 맞춘다.
  debugDefaultTargetPlatformOverride = TargetPlatform.android;

  await _checkAppFonts();
  await _useRobotoAsDefaultFont(roboto);

  runApp(_PlannerApp(day: day, textScale: textScale));
  await WidgetsBinding.instance.endOfFrame;

  final boundary = findPlannerBoundary(WidgetsBinding.instance.rootElement!);
  final content = measureContent(boundary);
  final image = await captureLikeApp(boundary);

  outDir.createSync(recursive: true);
  final stem = plannerFileStem(day.date);
  final written = <String>[];
  Future<void> save(String name, ui.Image img) async {
    final data = await img.toByteData(format: ui.ImageByteFormat.png);
    File('${outDir.path}/$name').writeAsBytesSync(data!.buffer.asUint8List());
    written.add('$name ${img.width}x${img.height}');
  }

  // 1) 앱 공유 버튼과 같은 그림.
  await save('$stem.png', image);

  // 2) 스토리 크기에 그대로 맞춘 것 — 자르지 않고, 남는 가장자리는 그림 바탕과 같은 흰색.
  final imageSize = Size(image.width.toDouble(), image.height.toDouble());
  await save(
    '${stem}_story.png',
    await _compose(image, fitContain(imageSize, kStoryCanvas)),
  );

  // 3) 스토리용 틀 — 내용을 안전영역 안으로 줄여 넣고 아래에 앱 이름 한 줄.
  if (framed) {
    const px = kExportPixelRatio;
    final layout = frameLayout(
      imageSize: imageSize,
      content: Rect.fromLTRB(content.left * px, content.top * px,
          content.right * px, content.bottom * px),
      wordmarkGap: _wordmarkGap * px,
      wordmarkHeight: _wordmarkHeight * px,
    );
    await save(
      '${stem}_story_framed.png',
      // 앱 이름은 이제 플래너 그림 오른쪽 위에 들어간다(#57) — 아래 중앙에 또 쓰지 않는다.
      await _compose(image, layout.image),
    );
  }

  // 4) 앱의 '스토리용' 공유(#95)와 같은 그림 — 앱이 부르는 바로 그 함수로 만든다.
  //    3)의 틀과는 다른 것이다: 저쪽은 이 도구가 따로 그리던 틀이고(앱 이름 없음),
  //    이쪽은 앱의 공유 버튼이 내보내는 형식(`▶ Noting` 포함)이다.
  if (appStory) {
    await save(
      '${stem}_story_app.png',
      await composeStoryFromPlanner(image, boundary),
    );
  }

  for (final w in written) {
    stdout.writeln('[render_daily] $w');
  }
  for (final note in [...day.notes, ...await _fontNotes(day)]) {
    stdout.writeln('[render_daily] 참고: $note');
  }
}

/// 앱의 테마를 그대로 쓰고 화면만 PlannerScreen으로 바꾼 앱.
///
/// 플래너는 색·글꼴을 직접 정하지만, 글자 간격과 줄 높이 일부는 앱 테마의 기본 글자
/// 스타일에서 물려받는다. 테마를 여기에 다시 적으면 앱과 어긋날 수 있어서, NotingApp이
/// 만드는 MaterialApp에서 꺼내 쓴다(화면을 띄우지는 않는다 — 로그인·Supabase가 필요 없다).
class _PlannerApp extends StatelessWidget {
  final DayData day;
  final double textScale;
  const _PlannerApp({required this.day, required this.textScale});

  @override
  Widget build(BuildContext context) {
    final shell = const NotingApp(
      permissionAsked: true,
      onboardingDone: true,
      isLoggedIn: false,
    ).build(context) as MaterialApp;

    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: shell.theme,
      darkTheme: shell.darkTheme,
      themeMode: shell.themeMode,
      // 기기의 글자 크기 설정. 기본값 1.0 = Android 기본 설정.
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: PlannerScreen(
        date: day.date,
        todos: day.todos,
        timeRecords: day.timeRecords,
      ),
    );
  }
}

double _widthOf(String text, {String? family}) {
  final builder = ui.ParagraphBuilder(ui.ParagraphStyle(maxLines: 1))
    ..pushStyle(ui.TextStyle(fontSize: 40, fontFamily: family))
    ..addText(text);
  final paragraph = builder.build()
    ..layout(const ui.ParagraphConstraints(width: 10000));
  return paragraph.maxIntrinsicWidth;
}

/// 앱 글꼴(Samanco, 아이콘)은 앱과 같은 길로 올라온다 — 에셋 묶음의 FontManifest를 엔진이
/// 읽는다. 파일이 비어 있으면(gitignore라 새 머신에는 없다) 조용히 다른 글꼴로 그려지므로
/// 여기서 막는다.
Future<void> _checkAppFonts() async {
  for (final asset in const [_samancoAsset, _iconsAsset]) {
    final data = await rootBundle.load(asset);
    if (data.lengthInBytes < 1024) {
      _fail('글꼴 파일이 비어 있다: $asset (assets/fonts/ 는 gitignore — 직접 옮겨야 한다)');
    }
  }
  const probe = 'Noting 0123 가나다';
  if (_widthOf(probe, family: 'Samanco') ==
      _widthOf(probe, family: 'RenderDailyNoSuchFamily')) {
    _fail('Samanco 글꼴이 올라오지 않았다 (기본 글꼴과 폭이 같다)');
  }
}

/// 글꼴 이름을 주지 않은 글자(플래너의 시간 눈금 숫자)를 Roboto로 그리게 한다.
///
/// 기기에서는 그런 글자가 Android의 기본 글꼴 `sans-serif`(= Roboto)로 그려진다.
/// 이 엔진은 호스트 OS의 기본 글꼴 이름으로 찾으므로 그 이름들에 Roboto를 등록한다
/// (동적으로 등록한 글꼴이 시스템 글꼴보다 먼저 찾아진다). 어느 이름이 맞는지는 OS마다
/// 달라서, 등록한 뒤 실제로 바뀌었는지 폭으로 확인하고 아니면 실패로 끝낸다.
Future<void> _useRobotoAsDefaultFont(String robotoPath) async {
  final file = File(robotoPath);
  if (!file.existsSync()) _fail('Roboto 글꼴이 없다: $robotoPath');
  final bytes = file.readAsBytesSync();
  for (final family in const [
    'Roboto',
    '.AppleSystemUIFont', // macOS
    '.SF NS',
    '.SF NS Text',
    'Helvetica',
    'sans-serif',
    'Ubuntu', // Linux에서 엔진이 찾는 이름들
    'Cantarell',
    'DejaVu Sans',
    'Liberation Sans',
    'Arial',
  ]) {
    final loader = FontLoader(family)
      ..addFont(Future.value(ByteData.sublistView(bytes)));
    await loader.load();
  }
  const probe = '0123456789 12';
  final asDefault = _widthOf(probe), asRoboto = _widthOf(probe, family: 'Roboto');
  if (asDefault != asRoboto) {
    _fail('기본 글꼴을 Roboto로 바꾸지 못했다 (기본 $asDefault / Roboto $asRoboto) — '
        '시간 눈금 숫자가 기기와 다른 글꼴로 나온다');
  }
}

/// 그림에 실제로 나오는 글자 가운데 Samanco에 없는 것이 있으면 알린다.
Future<List<String>> _fontNotes(DayData day) async {
  final data = await rootBundle.load(_samancoAsset);
  final coverage = FontCoverage.tryParse(data.buffer.asUint8List());
  if (coverage == null) return const ['Samanco 글꼴의 글자 목록을 읽지 못해 대체 글꼴 확인을 건너뛰었다'];
  final shown = day.todos.take(kPlannerChecklistSlots).map((t) => t.text);
  final missing = coverage.missingIn(shown.join());
  if (missing.isEmpty) return const [];
  return [
    'Samanco 글꼴에 없는 글자 ${missing.length}개: ${missing.join(' ')} — '
        '기기는 Android 대체 글꼴로, 여기서는 맥의 대체 글꼴로 그려 이 글자들의 모양이 다르다'
  ];
}

/// 흰 스토리 캔버스 위에 플래너 그림을 [dst] 자리에 놓는다.
Future<ui.Image> _compose(ui.Image planner, Rect dst,
    {FramedLayout? wordmark}) {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(Offset.zero & kStoryCanvas, Paint()..color = Colors.white);
  canvas.drawImageRect(
    planner,
    Rect.fromLTWH(0, 0, planner.width.toDouble(), planner.height.toDouble()),
    dst,
    // 1에 가까운 축소라 밉맵을 섞는 medium보다 high(3차 보간)가 덜 흐리다.
    Paint()..filterQuality = FilterQuality.high,
  );
  if (wordmark != null) {
    final k = wordmark.scale * kExportPixelRatio;
    final painter = TextPainter(
      text: TextSpan(
        text: _wordmark,
        style: TextStyle(
          fontFamily: 'Samanco',
          fontSize: _wordmarkFontSize * k,
          fontWeight: FontWeight.w700,
          color: _wordmarkColor,
          letterSpacing: 0.2 * k,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    final box = wordmark.wordmark;
    painter.paint(
      canvas,
      Offset(box.center.dx - painter.width / 2,
          box.center.dy - painter.height / 2),
    );
  }
  return recorder.endRecording().toImage(
        kStoryCanvas.width.toInt(),
        kStoryCanvas.height.toInt(),
      );
}
