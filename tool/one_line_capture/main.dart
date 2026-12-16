// 한 줄 입력 화면(#65)을 폰 없이 찍는다. scripts/capture_one_line.sh 가 부른다.
//
// tool/render_daily 와 같은 방법이다 — `flutter test`가 아니라 flutter_tester를 테스트 글꼴
// 없이 직접 돌린다. 이 화면의 글자는 글꼴 이름을 주지 않아서, `flutter test`로 찍으면 전부
// 네모로 나온다(docs/RENDER_DAILY.md 1절).
//
// 실제 화면 위젯(OneLineInputScreen)을 앱 테마 그대로 띄워 찍는다. 다만 **실기기 캡처는
// 아니다**: 한글은 맥의 대체 글꼴로 그려져 기기(Noto Sans CJK)와 글자 모양이 다르다.
//
// 입력은 환경변수로 받는다(엔진이 Dart 쪽에 명령줄 인자를 넘겨주지 않는다).

import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:noting/main.dart' show NotingApp;
import 'package:noting/screens/one_line_input_screen.dart';
import 'package:noting/utils/one_line_save.dart';

// Galaxy S24 Ultra의 논리 크기(1440×3120 @3.75)에 가까운 값. 찍는 배율은 폭이 1080px가 되게.
const _phone = Size(384, 832);
const _pixelRatio = 1080 / 384;
const _statusBar = 28.0;

// 12-14 기록의 날짜와 문장(이슈 #65 제목). 셋째 항목만 덧붙였다.
final _date = DateTime(2026, 12, 14);
const _shots = <({String file, String caption, String text, bool preview})>[
  (
    file: '1_input',
    caption: '① 한 줄로 적는다',
    text: '8시~7시반 근무, 12~1시 헬스, 9~10시 편집',
    preview: false,
  ),
  (
    file: '2_preview_ambiguous',
    caption: '② 미리보기 — "9~10시"는 애매해서 저장이 잠긴다',
    text: '8시~7시반 근무, 12~1시 헬스, 9~10시 편집',
    preview: true,
  ),
  (
    file: '3_preview_ready',
    caption: '③ 전부 정해지면 저장할 수 있다',
    text: '8시~7시반 근무, 12~1시 헬스, 21~22시 편집',
    preview: true,
  ),
];

Future<void> main() async {
  Timer(const Duration(seconds: 50), () => _fail('50초 안에 끝나지 않았다'));
  try {
    await _run();
  } catch (e, st) {
    _fail('$e\n$st');
  }
  await stdout.flush();
  exit(0);
}

Never _fail(String message) {
  stderr.writeln('[capture_one_line] 실패: $message');
  exit(1);
}

String _env(String name) {
  final v = Platform.environment[name];
  if (v == null || v.isEmpty) {
    _fail('환경변수 $name 이 없다 (scripts/capture_one_line.sh 로 실행할 것)');
  }
  return v;
}

Future<void> _run() async {
  final outDir = Directory(_env('ONE_LINE_CAPTURE_OUT'));
  final roboto = _env('ONE_LINE_CAPTURE_ROBOTO');

  WidgetsFlutterBinding.ensureInitialized();
  // 이 엔진은 맥에서 돈다. 플랫폼에 따라 달라지는 기본값이 기기(Android)와 같도록 맞춘다.
  debugDefaultTargetPlatformOverride = TargetPlatform.android;
  await _useRobotoAsDefaultFont(roboto);

  outDir.createSync(recursive: true);
  final frames = <ui.Image>[];
  for (final shot in _shots) {
    final boundaryKey = GlobalKey();
    runApp(_Phone(
      key: ValueKey(shot.file),
      boundaryKey: boundaryKey,
      child: OneLineInputScreen(
        date: _date,
        initialText: shot.text,
        previewOnOpen: shot.preview,
        // 찍기만 한다 — 저장 버튼은 눌리지 않는다.
        onSave: (_) => Future<OneLineSaveResult>.error('캡처 도구는 저장하지 않는다'),
      ),
    ));
    // 첫 프레임 뒤에 입력란 포커스·글꼴이 자리를 잡는다. 두 프레임을 더 기다린다.
    for (int i = 0; i < 3; i++) {
      WidgetsBinding.instance.scheduleFrame();
      await WidgetsBinding.instance.endOfFrame;
    }
    final boundary = boundaryKey.currentContext!.findRenderObject()!
        as RenderRepaintBoundary;
    if (boundary.size != _phone) {
      _fail('화면 크기가 ${boundary.size}다 (기대: $_phone)');
    }
    final image = await boundary.toImage(pixelRatio: _pixelRatio);
    await _save(image, '${outDir.path}/one_line_${shot.file}.png');
    frames.add(image);
  }
  await _save(
    await _contactSheet(frames, [for (final s in _shots) s.caption]),
    '${outDir.path}/one_line_input.png',
  );

  // 투두 화면에 생기는 진입 줄. 투두 화면 자체는 로그인·Supabase가 있어야 떠서 여기서는
  // 못 찍는다 — 줄 하나만 따로 찍는다(가짜 투두 화면을 꾸며 넣지 않는다).
  final barKey = GlobalKey();
  runApp(_Phone(
    key: const ValueKey('entry-bar'),
    boundaryKey: GlobalKey(),
    child: Scaffold(
      body: Align(
        alignment: Alignment.topCenter,
        child: RepaintBoundary(
          key: barKey,
          child: OneLineEntryBar(onTap: () {}),
        ),
      ),
    ),
  ));
  for (int i = 0; i < 3; i++) {
    WidgetsBinding.instance.scheduleFrame();
    await WidgetsBinding.instance.endOfFrame;
  }
  final bar =
      barKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  await _save(await bar.toImage(pixelRatio: _pixelRatio),
      '${outDir.path}/one_line_entry_bar.png');
}

Future<void> _save(ui.Image image, String path) async {
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  File(path).writeAsBytesSync(data!.buffer.asUint8List());
  stdout.writeln('[capture_one_line] $path ${image.width}x${image.height}');
}

/// 앱 테마 그대로, 폰 한 대 크기의 화면에 [child]를 띄운다.
class _Phone extends StatelessWidget {
  final GlobalKey boundaryKey;
  final Widget child;

  const _Phone({super.key, required this.boundaryKey, required this.child});

  @override
  Widget build(BuildContext context) {
    // 테마를 여기에 옮겨 적지 않고 NotingApp이 만드는 MaterialApp에서 꺼내 쓴다
    // (화면을 띄우지는 않는다 — 로그인·Supabase가 필요 없다).
    final shell = const NotingApp(
      permissionAsked: true,
      onboardingDone: true,
      isLoggedIn: false,
    ).build(context) as MaterialApp;

    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: shell.theme,
      themeMode: ThemeMode.light,
      builder: (context, app) => ColoredBox(
        color: const Color(0xFFFFFFFF),
        child: FittedBox(
          fit: BoxFit.contain,
          child: SizedBox.fromSize(
            size: _phone,
            child: RepaintBoundary(
              key: boundaryKey,
              child: MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  size: _phone,
                  devicePixelRatio: _pixelRatio,
                  padding: const EdgeInsets.only(top: _statusBar),
                  viewPadding: const EdgeInsets.only(top: _statusBar),
                  viewInsets: EdgeInsets.zero,
                  textScaler: TextScaler.noScaling,
                ),
                child: app!,
              ),
            ),
          ),
        ),
      ),
      home: child,
    );
  }
}

/// 찍은 화면들을 설명 한 줄씩 달아 한 장으로 나란히 놓는다.
Future<ui.Image> _contactSheet(List<ui.Image> frames, List<String> captions) {
  const gap = 56.0, margin = 64.0, captionHeight = 84.0;
  final w = frames.first.width.toDouble(), h = frames.first.height.toDouble();
  final size = Size(
    margin * 2 + w * frames.length + gap * (frames.length - 1),
    margin * 2 + captionHeight + h,
  );
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFFEDE8E0));
  for (int i = 0; i < frames.length; i++) {
    final left = margin + i * (w + gap);
    final caption = TextPainter(
      text: TextSpan(
        text: captions[i],
        style: const TextStyle(
          fontSize: 34,
          fontWeight: FontWeight.w600,
          color: Color(0xFF2C1F14),
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 2,
    )..layout(maxWidth: w);
    caption.paint(canvas, Offset(left, margin));

    final rect = Rect.fromLTWH(left, margin + captionHeight, w, h);
    final rounded = RRect.fromRectAndRadius(rect, const Radius.circular(44));
    canvas.save();
    canvas.clipRRect(rounded);
    canvas.drawImage(frames[i], rect.topLeft, Paint());
    canvas.restore();
    canvas.drawRRect(
      rounded,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..color = const Color(0x332C1F14),
    );
  }
  return recorder
      .endRecording()
      .toImage(size.width.round(), size.height.round());
}

double _widthOf(String text, {String? family}) {
  final builder = ui.ParagraphBuilder(ui.ParagraphStyle(maxLines: 1))
    ..pushStyle(ui.TextStyle(fontSize: 40, fontFamily: family))
    ..addText(text);
  final paragraph = builder.build()
    ..layout(const ui.ParagraphConstraints(width: 10000));
  return paragraph.maxIntrinsicWidth;
}

/// 글꼴 이름을 주지 않은 글자를 Android 기본 글꼴(Roboto)로 그리게 한다.
/// tool/render_daily/main.dart 의 같은 이름 함수와 같은 방법이다(그쪽은 검증이 끝나 매일
/// 쓰이는 도구라 손대지 않고 여기에 따로 두었다). 바뀌지 않았으면 그리지 않고 실패한다.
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
    'Arial',
  ]) {
    final loader = FontLoader(family)
      ..addFont(Future.value(ByteData.sublistView(bytes)));
    await loader.load();
  }
  const probe = '0123456789 12';
  final asDefault = _widthOf(probe), asRoboto = _widthOf(probe, family: 'Roboto');
  if (asDefault != asRoboto) {
    _fail('기본 글꼴을 Roboto로 바꾸지 못했다 (기본 $asDefault / Roboto $asRoboto)');
  }
}
