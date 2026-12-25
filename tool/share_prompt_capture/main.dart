// 하루 끝 "오늘 한 장" 카드(#99)를 폰 없이 찍는다. scripts/capture_share_prompt.sh 가 부른다.
//
// tool/one_line_capture 와 같은 방법이다 — `flutter test`가 아니라 flutter_tester를 테스트 글꼴
// 없이 직접 돌린다(`flutter test`로 찍으면 글자가 전부 네모로 나온다 — docs/RENDER_DAILY.md 1절).
//
// 실제 카드 위젯(SharePromptCard)을 앱 테마 그대로 띄워 찍는다. 다만 **실기기 캡처는 아니다**:
// 한글은 맥의 대체 글꼴로 그려져 기기(Noto Sans CJK)와 글자 모양이 다르다.
//
// 카드만 찍는다. 투두 화면은 로그인 · Supabase가 있어야 떠서 여기서는 못 찍고, 가짜 투두 화면을
// 꾸며 넣지도 않는다 — 카드의 좌우 여백만 투두 목록과 같게(20) 두었다.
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
import 'package:noting/screens/share_prompt_card.dart';

// tool/one_line_capture 와 같은 폰 폭. 찍는 배율은 폭이 1080px가 되게.
const _phoneWidth = 384.0;
const _pixelRatio = 1080 / _phoneWidth;

// 투두 목록(ReorderableListView)의 좌우 여백 — lib/screens/todo_screen.dart `_buildTodoList`.
const _listSidePadding = 20.0;

const _shots = <({String file, int minutes, double textScale, double width})>[
  // 평소 — 5시간 20분 기록한 날
  (file: 'card', minutes: 320, textScale: 1.0, width: _phoneWidth),
  // 글자를 크게 해 둔 폰(1.3배)의 좁은 화면(폭 320) — 넘치지 않는지
  (file: 'card_large_text_narrow', minutes: 1439, textScale: 1.3, width: 320),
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
  stderr.writeln('[capture_share_prompt] 실패: $message');
  exit(1);
}

String _env(String name) {
  final v = Platform.environment[name];
  if (v == null || v.isEmpty) {
    _fail('환경변수 $name 이 없다 (scripts/capture_share_prompt.sh 로 실행할 것)');
  }
  return v;
}

Future<void> _run() async {
  final outDir = Directory(_env('SHARE_PROMPT_CAPTURE_OUT'));
  final roboto = _env('SHARE_PROMPT_CAPTURE_ROBOTO');

  WidgetsFlutterBinding.ensureInitialized();
  // 이 엔진은 맥에서 돈다. 플랫폼에 따라 달라지는 기본값이 기기(Android)와 같도록 맞춘다.
  debugDefaultTargetPlatformOverride = TargetPlatform.android;
  await _useRobotoAsDefaultFont(roboto);
  // 넘침은 그림에 노란 줄로만 남고 지나간다 — 찍지 않고 실패하게 붙잡는다.
  final overflows = <String>[];
  FlutterError.onError = (details) => overflows.add(details.exceptionAsString());

  outDir.createSync(recursive: true);
  for (final shot in _shots) {
    final cardKey = GlobalKey();
    runApp(_Stage(
      key: ValueKey(shot.file),
      cardKey: cardKey,
      width: shot.width,
      textScale: shot.textScale,
      child: SharePromptCard(
        recordedMinutes: shot.minutes,
        onShare: () {},
        onClose: () {},
      ),
    ));
    for (int i = 0; i < 3; i++) {
      WidgetsBinding.instance.scheduleFrame();
      await WidgetsBinding.instance.endOfFrame;
    }
    if (overflows.isNotEmpty) {
      _fail('${shot.file}: 그리다 오류가 났다 — ${overflows.first}');
    }
    final boundary =
        cardKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    if (boundary.size.width != shot.width) {
      _fail('${shot.file}: 폭이 ${boundary.size.width}다 (기대: ${shot.width})');
    }
    final image = await boundary.toImage(pixelRatio: _pixelRatio);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    final path = '${outDir.path}/share_prompt_${shot.file}.png';
    File(path).writeAsBytesSync(data!.buffer.asUint8List());
    stdout.writeln(
        '[capture_share_prompt] $path ${image.width}x${image.height}');
  }
}

/// 앱 테마 그대로, 투두 목록과 같은 좌우 여백 안에 [child](카드)를 놓는다.
/// 찍는 것은 화면 폭 전체의 띠(카드 + 위아래 여백)다 — 배경은 앱의 화면 바탕색.
class _Stage extends StatelessWidget {
  final GlobalKey cardKey;
  final double width;
  final double textScale;
  final Widget child;

  const _Stage({
    super.key,
    required this.cardKey,
    required this.width,
    required this.textScale,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    // 테마를 여기에 옮겨 적지 않고 NotingApp이 만드는 MaterialApp에서 꺼내 쓴다
    // (화면을 띄우지는 않는다 — 로그인 · Supabase가 필요 없다).
    final shell = const NotingApp(
      permissionAsked: true,
      onboardingDone: true,
      isLoggedIn: false,
    ).build(context) as MaterialApp;

    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: shell.theme,
      themeMode: ThemeMode.light,
      builder: (context, app) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: TextScaler.linear(textScale),
        ),
        child: app!,
      ),
      home: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            width: width,
            child: RepaintBoundary(
              key: cardKey,
              child: Builder(
                builder: (context) => ColoredBox(
                  color: Theme.of(context).scaffoldBackgroundColor,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(
                        _listSidePadding, 8, _listSidePadding, 12),
                    child: child,
                  ),
                ),
              ),
            ),
          ),
        ),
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

/// 글꼴 이름을 주지 않은 글자를 Android 기본 글꼴(Roboto)로 그리게 한다.
/// tool/one_line_capture/main.dart 의 같은 이름 함수와 같은 방법이다(그쪽은 검증이 끝난 도구라
/// 손대지 않고 여기에 따로 두었다). 바뀌지 않았으면 그리지 않고 실패한다.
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
