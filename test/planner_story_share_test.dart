// 플래너 공유의 '스토리용' 형식(#95, 시안 A) — 진짜 PlannerScreen의 버튼을 눌러, 공유 창에
// 넘어가는 PNG를 열어 픽셀을 본다.
//
// 보는 것 넷:
//   1. 스토리용 그림 — 1080×1920, 플래너 내용과 워드마크가 안전영역(y 250~1580) 안.
//   2. 원본 그림 — 전부터 있던 공유 버튼이 내보내는 PNG가 공유 영역을 찍은 그림 그대로인지,
//      스토리용을 다녀와도 그대로인지. (#95 **전후**가 같다는 것은 이 파일이 아니라
//      scripts/planner_invariance.sh 가 본다 — 테스트는 한 시점의 코드만 돌릴 수 있다.)
//   3. 계측 — 공유 이벤트 3종의 `format` 속성, '사용 통계 보내기'를 끄면 0건.
//   4. 배치 계산.
//
// ⚠️ 기대값(크기 · 안전영역 · 색 · 시안 A의 수치)은 lib/의 상수를 가져다 쓰지 않고 여기에 따로
//    적는다. 가져다 쓰면 상수를 틀리게 바꿔도 테스트가 같이 따라가서 아무것도 잡지 못한다.
//
// `flutter test`는 글자를 전부 네모로 그린다(docs/RENDER_DAILY.md 1절). 그래서 여기서는
// "워드마크 자리에 워드마크 색이 칠해졌는가"까지만 보고, 실제 글꼴로 `▶ Noting`이 어떻게
// 보이는지는 docs/story_share/ 의 캡처(scripts/render_daily.sh --app-story)가 보여 준다.
//
// 가짜로 바꾼 것은 화면 밖 셋 — 공유 창, 임시 폴더, PostHog 전송. 이유는
// planner_share_tracking_test.dart 머리말과 같다.

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:noting/feature_flags.dart';
import 'package:noting/models/time_record.dart';
import 'package:noting/models/todo.dart';
import 'package:noting/screens/planner_screen.dart';
import 'package:noting/services/analytics_service.dart';
import 'package:noting/utils/planner_colors.dart';
import 'package:noting/utils/story_share.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:share_plus_platform_interface/share_plus_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../tool/render_daily/capture.dart';

// ── 기대값 (지시서 · 시안 A) ─────────────────────────────────────────────────
const _canvasW = 1080, _canvasH = 1920; // 스토리용 출력
const _originalW = 1125, _originalH = 2001; // 원본 출력 (375×667 @3x)
const _safeTop = 250, _safeBottom = 1580; // 스토리 화면이 덮지 않는 띠 (위 250 / 아래 340)

typedef _Rgb = (int, int, int);
const _Rgb _white = (0xFF, 0xFF, 0xFF); // 캔버스 바탕 = 원본 그림의 바깥 여백
const _Rgb _lavender = (0xF0, 0xEF, 0xF8); // 플래너 카드
const _Rgb _wordmark = (0x6B, 0x6A, 0x85); // ▶ Noting

// 플래너 공유 영역(논리 375×667) 안의 자리 — planner_screen.dart의 여백에서 손으로 셈한 값:
// 바깥 여백 28/35/28/52 → 카드, 카드 안 여백 22/17/22/55 → 내용(날짜 줄 위 ~ 시간표 끝).
const _px = 3.0;
const _card = Rect.fromLTRB(28, 35, 347, 615);
const _content = Rect.fromLTRB(50, 52, 325, 560);
// 시안 A: 내용 + 틈 8 + 워드마크 칸 22 가 안전영역 높이에 꼭 맞는다.
const _markGap = 8.0, _markBox = 22.0;

/// 원본 픽셀 → 스토리 캔버스 픽셀 배율. 1330 ÷ (538 × 3) ≈ 0.824.
const double _k = (_safeBottom - _safeTop) /
    ((560 - 52 + _markGap + _markBox) * _px);
const double _imageLeft = (_canvasW - _originalW * _k) / 2;
const double _imageTop = _safeTop - 52 * _px * _k;

/// 플래너 논리 좌표 → 스토리 캔버스 픽셀.
double _sx(double x) => _imageLeft + x * _px * _k;
double _sy(double y) => _imageTop + y * _px * _k;

// ── 공유 창 · 임시 폴더 대역 ─────────────────────────────────────────────────
class _FakeShare extends SharePlatform {
  ShareResult result = const ShareResult('com.example/.Share', ShareResultStatus.success);
  Object? error;
  final shared = <List<XFile>>[];
  Completer<void> called = Completer<void>();

  @override
  Future<ShareResult> shareXFiles(
    List<XFile> files, {
    String? subject,
    String? text,
    Rect? sharePositionOrigin,
    List<String>? fileNameOverrides,
  }) async {
    shared.add(files);
    if (!called.isCompleted) called.complete();
    if (error != null) throw error!;
    return result;
  }
}

class _FakePathProvider extends PathProviderPlatform {
  _FakePathProvider(this.tempPath);
  final String tempPath;

  @override
  Future<String?> getTemporaryPath() async => tempPath;
}

// ── 픽셀 읽기 ────────────────────────────────────────────────────────────────
class _Bitmap {
  _Bitmap(this.width, this.height, this._rgba);
  final int width, height;
  final Uint8List _rgba;

  _Rgb at(int x, int y) {
    final i = (y * width + x) * 4;
    return (_rgba[i], _rgba[i + 1], _rgba[i + 2]);
  }

  /// 투명한 픽셀이 하나도 없다 — 스토리에 올렸을 때 뒤가 비치지 않는다.
  bool get opaque {
    for (var i = 3; i < _rgba.length; i += 4) {
      if (_rgba[i] != 0xFF) return false;
    }
    return true;
  }
}

/// PNG 바이트 → 픽셀. 진짜 비동기라 runAsync 안에서 불러야 한다.
Future<_Bitmap> _decode(Uint8List png) async {
  final codec = await ui.instantiateImageCodec(png);
  final frame = await codec.getNextFrame();
  final data =
      await frame.image.toByteData(format: ui.ImageByteFormat.rawRgba);
  return _Bitmap(
      frame.image.width, frame.image.height, data!.buffer.asUint8List());
}

int _distance(_Rgb a, _Rgb b) => math.max(
    (a.$1 - b.$1).abs(), math.max((a.$2 - b.$2).abs(), (a.$3 - b.$3).abs()));

bool _near(_Rgb a, _Rgb b, [int tolerance = 3]) => _distance(a, b) <= tolerance;

/// 빈 자리의 색인가 — 흰 바탕, 카드의 연보라, 또는 그 둘이 만나는 둥근 모서리의 중간색.
/// 글자 · 막대 · 워드마크는 이 선분에서 멀리 떨어져 있다.
bool _blank(_Rgb c) {
  final d = (
    _lavender.$1 - _white.$1,
    _lavender.$2 - _white.$2,
    _lavender.$3 - _white.$3
  );
  final v = (c.$1 - _white.$1, c.$2 - _white.$2, c.$3 - _white.$3);
  final t = ((v.$1 * d.$1 + v.$2 * d.$2 + v.$3 * d.$3) /
          (d.$1 * d.$1 + d.$2 * d.$2 + d.$3 * d.$3))
      .clamp(0.0, 1.0);
  final onLine = (
    (_white.$1 + d.$1 * t).round(),
    (_white.$2 + d.$2 * t).round(),
    (_white.$3 + d.$3 * t).round()
  );
  return _distance(c, onLine) <= 6;
}

_Rgb _rgb(Color c) => (
      (c.r * 255).round(),
      (c.g * 255).round(),
      (c.b * 255).round(),
    );

// ── 예시 하루 ────────────────────────────────────────────────────────────────
final _date = DateTime(2026, 12, 11);

Todo _todo(int id, String text, {bool done = true}) => Todo(
      id: id,
      text: text,
      date: '2026-12-11',
      done: done,
      createdAt: DateTime(2026, 12, 11, 8),
      orderIndex: id,
    );

/// 회사 + 퇴근 뒤 일과 — 막대 색이 넷, 시간표 세 칸에 모두 막대가 있다.
final _busyTodos = [
  _todo(1, '회사 근무'),
  _todo(2, '헬스'),
  _todo(3, '사이드 프로젝트'),
  _todo(4, '독서 20분'),
  _todo(5, '영어 회화', done: false),
];
const _busyRecords = <int, List<TimeRecord>>{
  1: [
    TimeRecord(id: 1, todoId: 1, startTime: '09:00', endTime: '12:10'),
    TimeRecord(id: 2, todoId: 1, startTime: '13:10', endTime: '18:50'),
  ],
  2: [TimeRecord(id: 3, todoId: 2, startTime: '19:40', endTime: '20:50')],
  3: [TimeRecord(id: 4, todoId: 3, startTime: '21:20', endTime: '22:40')],
  // 새벽 5시 줄과 밤 11시 줄 — 원본을 그대로 올리면 스토리 아래쪽에 걸리는 바로 그 줄이다.
  4: [
    TimeRecord(id: 5, todoId: 4, startTime: '05:00', endTime: '05:59'),
    TimeRecord(id: 6, todoId: 4, startTime: '23:00', endTime: '23:59'),
  ],
};

void main() {
  late _FakeShare share;
  late Directory tempDir;
  late SharePlatform realShare;
  late PathProviderPlatform realPathProvider;
  // [이벤트 이름, 속성]
  final events = <List<Object>>[];

  setUp(() {
    realShare = SharePlatform.instance;
    realPathProvider = PathProviderPlatform.instance;
    share = _FakeShare();
    SharePlatform.instance = share;
    tempDir = Directory.systemTemp.createTempSync('noting_story_test_');
    PathProviderPlatform.instance = _FakePathProvider(tempDir.path);
    events.clear();
    AnalyticsService.debugSink = (event, props) => events.add([event, props]);
  });

  tearDown(() {
    AnalyticsService.debugSink = null;
    SharePlatform.instance = realShare;
    PathProviderPlatform.instance = realPathProvider;
    if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
  });

  Future<void> pumpPlanner(
    WidgetTester tester, {
    List<Todo>? todos,
    Map<int, List<TimeRecord>>? records,
  }) =>
      tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(useMaterial3: true),
          home: PlannerScreen(
            date: _date,
            todos: todos ?? _busyTodos,
            timeRecords: records ?? _busyRecords,
          ),
        ),
      );

  final originalButton = find.byTooltip('공유');
  final storyButton = find.byTooltip('스토리용으로 공유');

  /// 버튼을 누르고 `_exportImage`가 끝까지 가기를 기다린 뒤, 공유 창에 넘어간 파일을 돌려준다.
  /// 그림 찍기 · PNG 변환 · 파일 쓰기가 진짜 비동기라 runAsync 안에서 눌러야 진행된다
  /// (Completer도 그 안에서 만든다 — planner_share_tracking_test.dart `tapShare` 참고).
  Future<File> tapAndTakeFile(WidgetTester tester, Finder button) async {
    final before = share.shared.length;
    await tester.runAsync(() async {
      share.called = Completer<void>();
      await tester.tap(button);
      await share.called.future.timeout(const Duration(seconds: 30));
      await Future<void>.delayed(Duration.zero);
    });
    await tester.pump();
    expect(share.shared, hasLength(before + 1), reason: '한 번 눌러 공유 창이 한 번 떴다');
    return File(share.shared.last.single.path);
  }

  Future<_Bitmap> read(WidgetTester tester, File file) async =>
      (await tester.runAsync(() => _decode(file.readAsBytesSync())))!;

  group('화면', () {
    testWidgets('원본 공유 버튼은 전과 같은 자리 · 모양으로 하나, 그 왼쪽에 스토리용 버튼',
        (tester) async {
      await pumpPlanner(tester);

      expect(originalButton, findsOneWidget);
      expect(
        find.descendant(
            of: originalButton,
            matching: find.byIcon(Icons.ios_share_rounded)),
        findsOneWidget,
      );
      expect(storyButton, findsOneWidget);
      expect(find.text('스토리용'), findsOneWidget);
      expect(tester.getCenter(storyButton).dx,
          lessThan(tester.getCenter(originalButton).dx));
      // 누르기 전에는 아무것도 뜨지 않는다 — 고르는 창을 거치지 않는다.
      expect(share.shared, isEmpty);
    }, skip: !kStoryShareEnabled);

    test('따로 끄지 않았으면 스토리용은 켜져 있다 (기본값)', () {
      // 기본값을 바꾸는 것은 결정이다(lib/feature_flags.dart) — 조용히 꺼지면 아래 테스트가
      // 전부 건너뛰어져 초록으로 보이므로, 기본값만은 여기서 붙잡아 둔다.
      if (const bool.hasEnvironment('NOTING_STORY_SHARE')) return;
      expect(kStoryShareEnabled, isTrue);
    });

    testWidgets('플래그를 끄면 스토리용 버튼이 없고 원본 공유는 그대로다', (tester) async {
      await pumpPlanner(tester);

      expect(storyButton, findsNothing);
      expect(find.text('스토리용'), findsNothing);
      final file = await tapAndTakeFile(tester, originalButton);
      expect(file.path, '${tempDir.path}/planner_20261211.png');
      expect(events, [
        ['planner_shared', {'format': 'original', 'entry': 'planner_button'}],
      ]);
    },
        // 플래그가 꺼진 채로 돌릴 때만 본다: flutter test --dart-define=NOTING_STORY_SHARE=false
        skip: kStoryShareEnabled);
  });

  group('스토리용 그림', () {
    testWidgets('1080×1920 PNG — 원본과 다른 이름으로 공유 창에 넘어간다', (tester) async {
      await pumpPlanner(tester);
      final file = await tapAndTakeFile(tester, storyButton);

      expect(file.path, '${tempDir.path}/planner_20261211_story.png');
      final bytes = file.readAsBytesSync();
      expect(bytes.sublist(0, 8), [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A],
          reason: 'PNG 서명');
      final story = await read(tester, file);
      expect([story.width, story.height], [_canvasW, _canvasH]);
      expect(story.opaque, isTrue);
    });

    testWidgets('안전영역 밖에는 흰 바탕과 카드의 빈 연보라뿐이다 — 글자 · 막대 · 흰 칸이 없다',
        (tester) async {
      await pumpPlanner(tester);
      final story = await read(tester, await tapAndTakeFile(tester, storyButton));

      // (1) 위 250px · 아래 340px 구역의 모든 픽셀이 빈 자리의 색이다.
      final stray = <String>[];
      for (var y = 0; y < _canvasH; y++) {
        if (y >= _safeTop && y < _safeBottom) continue;
        for (var x = 0; x < _canvasW; x++) {
          if (!_blank(story.at(x, y)) && stray.length < 5) {
            stray.add('($x,$y)=${story.at(x, y)}');
          }
        }
      }
      expect(stray, isEmpty, reason: '안전영역 밖에 내용이 있다');

      // (2) 그 구역에 걸친 카드 부분은 통째로 연보라다. 흰색도 빈 자리의 색이라 (1)만으로는
      //     체크리스트 · 시간표의 흰 칸이 밀려 나온 것을 못 잡는다.
      final inner = (
        (_sx(_card.left) + 28 * _px * _k).ceil() + 2, // 둥근 모서리(반지름 28) 안쪽
        (_sx(_card.right) - 28 * _px * _k).floor() - 2,
      );
      final cardTop = _sy(_card.top).ceil() + 2;
      final cardBottom = _sy(_card.bottom).floor() - 2;
      expect(cardTop, lessThan(_safeTop), reason: '카드 윗변은 안전영역 위에 있다(시안 A)');
      expect(cardBottom, greaterThan(_safeBottom));
      for (final rows in [
        [cardTop, _safeTop],
        [_safeBottom, cardBottom],
      ]) {
        for (var y = rows[0]; y < rows[1]; y++) {
          for (var x = inner.$1; x <= inner.$2; x++) {
            if (!_near(story.at(x, y), _lavender)) {
              fail('카드의 빈 여백이어야 할 ($x,$y)이 ${story.at(x, y)}다');
            }
          }
        }
      }
    });

    testWidgets('플래너 내용은 전부 안전영역 안에 있다 — 날짜 줄부터 시간표 마지막 줄까지',
        (tester) async {
      await pumpPlanner(tester);
      final story = await read(tester, await tapAndTakeFile(tester, storyButton));

      // 빈 자리의 색이 아닌 픽셀 = 내용(글자 · 체크 표시 · 색 막대 · 워드마크).
      int? first, last;
      var count = 0;
      for (var y = 0; y < _canvasH; y++) {
        for (var x = 0; x < _canvasW; x++) {
          if (_blank(story.at(x, y))) continue;
          first ??= y;
          last = y;
          count++;
        }
      }
      expect(count, greaterThan(50000), reason: '플래너가 그려지지 않았다');
      expect(first, greaterThanOrEqualTo(_safeTop));
      expect(last, lessThan(_safeBottom));

      // 원본을 그대로 올리면 아래쪽에 걸리던 줄(새벽 5시 · 밤 11시)의 막대가 안전영역 안에 있다.
      // 넷째 할 일의 색이고, 그 색 막대는 이 예시에서 그 두 줄에만 있다.
      final bar = _rgb(plannerColorAt(3));
      int? barLast;
      var barCount = 0;
      for (var y = 0; y < _canvasH; y++) {
        for (var x = 0; x < _canvasW; x++) {
          if (!_near(story.at(x, y), bar, 2)) continue;
          barLast = y;
          barCount++;
        }
      }
      expect(barCount, greaterThan(5000), reason: '마지막 줄 막대가 없다');
      expect(barLast, lessThan(_safeBottom));
      // 막대는 시간표 끝(내용 아랫변)에 붙어 있다 — 그 줄 높이를 넘게 떨어져 있지 않다.
      expect(barLast, greaterThan(_sy(_content.bottom) - 30));
    });

    testWidgets('워드마크가 시간표 아래 가운데, 안전영역 안에 있다', (tester) async {
      await pumpPlanner(tester);
      final story = await read(tester, await tapAndTakeFile(tester, storyButton));

      var count = 0;
      var left = _canvasW, right = 0, top = _canvasH, bottom = 0;
      for (var y = 0; y < _canvasH; y++) {
        for (var x = 0; x < _canvasW; x++) {
          if (!_near(story.at(x, y), _wordmark, 4)) continue;
          count++;
          left = math.min(left, x);
          right = math.max(right, x);
          top = math.min(top, y);
          bottom = math.max(bottom, y);
        }
      }
      // 테스트 글꼴에서 글자 하나는 한 변이 약 36px인 네모다 — 'Noting' 여섯 글자만 7천 픽셀이 넘는다.
      expect(count, greaterThan(5000), reason: '워드마크가 그려지지 않았다');
      // 시간표 끝에서 틈 8만큼 아래에서 시작해 안전영역 아랫변에서 끝나는 칸 안.
      expect(top, greaterThanOrEqualTo(_sy(_content.bottom + _markGap).floor()));
      expect(bottom, lessThan(_safeBottom));
      // 가로로는 한가운데. 가운데에 놓이는 것은 [▶ 칸 + 틈 + 글자]이고, ▶는 제 칸의 왼쪽
      // 8/24(약 13px)를 비우고 그려지므로 칠해진 범위는 그만큼 오른쪽으로 치우쳐 보인다.
      expect(left + right, closeTo(_canvasW + 13, 4));
      // ▶ + Noting — 글자 여섯만 있을 때(약 220px)보다 넓다.
      expect(right - left, greaterThan(235), reason: '▶가 없다');
      expect(right - left, lessThan(280));
    });

    testWidgets('워드마크는 칸보다 크면 칸에 맞춰 줄어든다 — 칸 밖으로 나가지 않는다',
        (tester) async {
      // 워드마크 색 픽셀의 테두리 [왼, 위, 오른, 아래]. 흰 400×200 위에 [box]와 [unit]으로 그린다.
      Future<List<int>> inked(Rect box, double unit) async {
        final bitmap = (await tester.runAsync(() async {
          final recorder = ui.PictureRecorder();
          final canvas = Canvas(recorder);
          canvas.drawRect(const Rect.fromLTWH(0, 0, 400, 200),
              Paint()..color = const Color(0xFFFFFFFF));
          paintStoryWordmark(canvas, box, unit);
          final image = await recorder.endRecording().toImage(400, 200);
          final data =
              await image.toByteData(format: ui.ImageByteFormat.rawRgba);
          return _Bitmap(400, 200, data!.buffer.asUint8List());
        }))!;
        var left = 400, top = 200, right = -1, bottom = -1;
        for (var y = 0; y < 200; y++) {
          for (var x = 0; x < 400; x++) {
            if (!_near(bitmap.at(x, y), _wordmark, 4)) continue;
            left = math.min(left, x);
            right = math.max(right, x);
            top = math.min(top, y);
            bottom = math.max(bottom, y);
          }
        }
        return [left, top, right, bottom];
      }

      // 넉넉한 칸 — 제 크기로 그려진다(테스트 글꼴에서 칠해진 폭 약 243, 높이 약 36).
      const roomy = Rect.fromLTWH(20, 20, 360, 160);
      final natural = await inked(roomy, 3.0);
      expect(natural[2] - natural[0], closeTo(243, 6));
      expect(natural[3] - natural[1], closeTo(36, 4));

      // 낮은 칸(높이 20) · 좁은 칸(폭 100) — 같은 크기로 그리면 칸을 넘는다.
      for (final box in const [
        Rect.fromLTWH(20, 90, 360, 20),
        Rect.fromLTWH(150, 20, 100, 160),
      ]) {
        final fitted = await inked(box, 3.0);
        expect(fitted[2], greaterThan(fitted[0]), reason: '워드마크가 사라졌다');
        expect(fitted[0], greaterThanOrEqualTo(box.left.floor()), reason: '$box');
        expect(fitted[2], lessThanOrEqualTo(box.right.ceil()), reason: '$box');
        expect(fitted[1], greaterThanOrEqualTo(box.top.floor()), reason: '$box');
        expect(fitted[3], lessThanOrEqualTo(box.bottom.ceil()), reason: '$box');
        // 가운데에 놓인다(가로는 ▶ 칸의 왼쪽 여백만큼 오른쪽으로 치우쳐 보인다 — 6px 안쪽).
        expect((fitted[0] + fitted[2]) / 2, closeTo(box.center.dx, 6));
        expect((fitted[1] + fitted[3]) / 2, closeTo(box.center.dy, 3));
      }
    });

    testWidgets('워드마크의 ▶는 오른쪽을 가리키는 세모이고, 틈을 두고 글자가 이어진다',
        (tester) async {
      // ▶는 글꼴의 글리프가 아니라 윤곽으로 그린다 — 그래서 여기서도 네모가 아니라 세모로 나온다.
      final bitmap = (await tester.runAsync(() async {
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder);
        canvas.drawRect(const Rect.fromLTWH(0, 0, 400, 200),
            Paint()..color = const Color(0xFFFFFFFF));
        paintStoryWordmark(canvas, const Rect.fromLTWH(20, 20, 360, 160), 3.0);
        final image = await recorder.endRecording().toImage(400, 200);
        final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
        return _Bitmap(400, 200, data!.buffer.asUint8List());
      }))!;
      // 세로줄마다 워드마크 색이 칠해진 높이.
      int inkAt(int x) => [
            for (var y = 0; y < 200; y++)
              if (_near(bitmap.at(x, y), _wordmark, 40)) y
          ].length;
      final first = [for (var x = 0; x < 400; x++) x]
          .firstWhere((x) => inkAt(x) > 0);

      // ▶ 칸은 한 변 39px(13 × 3). 세모는 그 안에서 폭 약 17px, 왼쪽 변의 높이 약 20px.
      expect(inkAt(first + 2), greaterThan(15), reason: '왼쪽이 세로로 긴 변');
      expect(inkAt(first + 13), inInclusiveRange(1, 8),
          reason: '오른쪽으로 갈수록 좁아진다');
      expect(inkAt(first + 2), greaterThan(inkAt(first + 8)));
      expect(inkAt(first + 8), greaterThan(inkAt(first + 13)));
      // 세모가 끝난 뒤 글자가 시작하기 전까지는 비어 있다.
      for (var x = first + 19; x <= first + 26; x++) {
        expect(inkAt(x), 0, reason: '세모와 글자 사이 x=$x');
      }
      // 그 뒤에 글자(테스트 글꼴에서는 한 변 약 36px인 네모).
      expect(inkAt(first + 34), greaterThan(30));
    });

    test('워드마크의 글자는 Noting, 색은 시안 A의 값', () {
      expect(kStoryWordmarkText, 'Noting');
      expect(_rgb(kStoryWordmarkColor), _wordmark);
    });

    testWidgets('카드가 놓인 자리가 시안 A의 계산과 같다 — 가로 가운데, 내용 윗변이 y 250',
        (tester) async {
      await pumpPlanner(tester);
      final story = await read(tester, await tapAndTakeFile(tester, storyButton));

      // 가운데 세로줄(x 540)은 왼쪽 · 오른쪽 칸 사이의 틈이라 카드 위에서 아래까지 연보라다.
      final column = [
        for (var y = 0; y < _canvasH; y++)
          if (_near(story.at(_canvasW ~/ 2, y), _lavender)) y
      ];
      expect(column.first, closeTo(_sy(_card.top), 2));
      expect(column.last, closeTo(_sy(_card.bottom), 2));
      // 가운데 가로줄에서 카드의 왼쪽 · 오른쪽 끝.
      final row = [
        for (var x = 0; x < _canvasW; x++)
          if (_near(story.at(x, _canvasH ~/ 2), _lavender)) x
      ];
      expect(row.first, closeTo(_sx(_card.left), 2));
      expect(row.last, closeTo(_sx(_card.right), 2));
      expect(row.first + row.last, closeTo(_canvasW, 2), reason: '가로 가운데');
    });

    testWidgets('플래너 그림은 원본을 그대로 줄인 것이다 — 같은 자리의 색이 같다', (tester) async {
      await pumpPlanner(tester);
      final original =
          await read(tester, await tapAndTakeFile(tester, originalButton));
      final story = await read(tester, await tapAndTakeFile(tester, storyButton));
      expect([original.width, original.height], [_originalW, _originalH]);

      // 스토리 그림의 점마다 원본의 같은 자리를 찾아, 그 둘레(±3px)가 한 색으로 고르면 색을 견준다.
      // (가장자리는 줄이면서 섞이므로 견주지 않는다.) 배율 · 위치는 위 기대값에서 셈한 것이라,
      // 그림을 다른 크기 · 자리에 놓거나 잘라 넣으면 여기서 어긋난다.
      final markTop = _sy(_content.bottom + _markGap).floor() - 2;
      var checked = 0;
      final colors = <_Rgb>{};
      final wrong = <String>[];
      for (var y = _imageTop.ceil() + 4; y < _imageTop + _originalH * _k - 4; y += 6) {
        if (y >= markTop && y < _safeBottom) continue; // 워드마크를 얹은 줄
        for (var x = _imageLeft.ceil() + 4; x < _imageLeft + _originalW * _k - 4; x += 6) {
          final ox = ((x + 0.5 - _imageLeft) / _k).floor();
          final oy = ((y + 0.5 - _imageTop) / _k).floor();
          if (ox < 3 || oy < 3 || ox >= _originalW - 3 || oy >= _originalH - 3) {
            continue;
          }
          final c = original.at(ox, oy);
          var flat = true;
          for (var dy = -3; dy <= 3 && flat; dy++) {
            for (var dx = -3; dx <= 3; dx++) {
              if (original.at(ox + dx, oy + dy) != c) {
                flat = false;
                break;
              }
            }
          }
          if (!flat) continue;
          checked++;
          colors.add(c);
          if (!_near(story.at(x, y), c) && wrong.length < 5) {
            wrong.add('스토리 ($x,$y)=${story.at(x, y)} ↔ 원본 ($ox,$oy)=$c');
          }
        }
      }
      expect(wrong, isEmpty);
      expect(checked, greaterThan(20000));
      // 흰 바탕 · 연보라 · 색 막대 넷 · 글자색 — 한두 색만 맞춘 것이 아니다.
      expect(colors.length, greaterThanOrEqualTo(7), reason: '$colors');
    });

    testWidgets('할 일이 없는 날도, 열넷인 날도 같은 자리에 같은 크기로 놓인다', (tester) async {
      Future<List<int>> cardRows(List<Todo> todos,
          Map<int, List<TimeRecord>> records) async {
        await pumpPlanner(tester, todos: todos, records: records);
        final story =
            await read(tester, await tapAndTakeFile(tester, storyButton));
        final rows = [
          for (var y = 0; y < _canvasH; y++)
            if (_near(story.at(_canvasW ~/ 2, y), _lavender)) y
        ];
        // 안전영역 밖은 어느 날이든 비어 있다.
        for (var y = 0; y < _canvasH; y++) {
          if (y >= _safeTop && y < _safeBottom) continue;
          for (var x = 0; x < _canvasW; x += 3) {
            if (!_blank(story.at(x, y))) fail('($x,$y)=${story.at(x, y)}');
          }
        }
        return [rows.first, rows.last];
      }

      final empty = await cardRows(const [], const {});
      final full = await cardRows([
        for (var i = 1; i <= 14; i++) _todo(i, '할 일 $i', done: i.isEven),
      ], {
        for (var i = 1; i <= 14; i++)
          i: [
            TimeRecord(
                id: i,
                todoId: i,
                startTime: '${(i + 3).toString().padLeft(2, '0')}:00',
                endTime: '${(i + 3).toString().padLeft(2, '0')}:50'),
          ],
        // 자정 직전 · 직후 — 시간표의 맨 끝 칸들
        1: const [
          TimeRecord(id: 91, todoId: 1, startTime: '00:00', endTime: '05:59'),
          TimeRecord(id: 92, todoId: 1, startTime: '23:00', endTime: '23:59'),
        ],
      });
      expect(empty, full);
      expect(empty.first, closeTo(_sy(_card.top), 2));
    });

    testWidgets('공유 영역에서 잰 내용 테두리 = 날짜 줄 위 ~ 시간표 끝', (tester) async {
      await pumpPlanner(tester);
      final boundary =
          findPlannerBoundary(tester.element(find.byType(PlannerScreen)));
      final content = measurePlannerContent(boundary);
      // 손으로 셈한 여백 값과 화면에서 잰 값이 같다. planner_screen.dart의 여백이 바뀌면
      // (= 출력 불변 규칙에 걸리는 변경) 여기서도 걸린다.
      expect(content.top, closeTo(_content.top, 0.01));
      expect(content.bottom, closeTo(_content.bottom, 0.01));
      expect(content.left, closeTo(_content.left, 0.01));
      expect(content.right, closeTo(_content.right, 0.01));
    });
  }, skip: !kStoryShareEnabled);

  group('원본 형식은 그대로다', () {
    testWidgets('원본 버튼이 내보내는 PNG는 공유 영역을 3배로 찍은 그림과 바이트까지 같다',
        (tester) async {
      await pumpPlanner(tester);
      final file = await tapAndTakeFile(tester, originalButton);
      expect(file.path, '${tempDir.path}/planner_20261211.png');

      // 버튼을 거치지 않고 같은 영역을 직접 찍는다 — #95 전의 `_exportImage`가 하던 일 그대로다.
      final direct = await tester.runAsync(() async {
        final boundary =
            findPlannerBoundary(tester.element(find.byType(PlannerScreen)));
        final image = await boundary.toImage(pixelRatio: 3.0);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        return data!.buffer.asUint8List();
      });
      final shared = file.readAsBytesSync();
      expect(shared.length, direct!.length);
      expect(shared, direct);

      final original = await read(tester, file);
      expect([original.width, original.height], [_originalW, _originalH]);
    });

    testWidgets('스토리용으로 공유한 앞뒤의 원본 PNG가 바이트까지 같다', (tester) async {
      await pumpPlanner(tester);
      final before =
          (await tapAndTakeFile(tester, originalButton)).readAsBytesSync();
      final story =
          (await tapAndTakeFile(tester, storyButton)).readAsBytesSync();
      final after =
          (await tapAndTakeFile(tester, originalButton)).readAsBytesSync();

      expect(after, before);
      expect(story, isNot(before), reason: '대조군 — 스토리용은 다른 그림이다');
      // 두 파일이 나란히 남아 있다(스토리용이 원본 파일을 덮어쓰지 않았다).
      expect(
        tempDir.listSync().map((f) => f.uri.pathSegments.last).toSet(),
        {'planner_20261211.png', 'planner_20261211_story.png'},
      );
    }, skip: !kStoryShareEnabled);
  });

  group('계측 — format 속성', () {
    testWidgets('원본 버튼은 original, 스토리용 버튼은 story — 결과 셋 모두', (tester) async {
      await pumpPlanner(tester);
      const results = [
        ShareResult('com.instagram.android/.Story', ShareResultStatus.success),
        ShareResult('', ShareResultStatus.dismissed),
        ShareResult.unavailable,
      ];
      for (final result in results) {
        share.result = result;
        await tapAndTakeFile(tester, originalButton);
        await tapAndTakeFile(tester, storyButton);
      }

      expect(events, [
        ['planner_shared', {'format': 'original', 'entry': 'planner_button'}],
        ['planner_shared', {'format': 'story', 'entry': 'planner_button'}],
        ['planner_share_dismissed', {'format': 'original', 'entry': 'planner_button'}],
        ['planner_share_dismissed', {'format': 'story', 'entry': 'planner_button'}],
        ['planner_share_unknown', {'format': 'original', 'entry': 'planner_button'}],
        ['planner_share_unknown', {'format': 'story', 'entry': 'planner_button'}],
      ]);
    }, skip: !kStoryShareEnabled);

    testWidgets("'사용 통계 보내기'를 끄면 어느 버튼으로 공유해도 0건 — 공유 자체는 된다",
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      addTearDown(() => AnalyticsService.setUsageStatsEnabled(true));
      await pumpPlanner(tester);

      // 대조군 — 켜져 있으면 같은 조작에서 두 건이 나간다. 이게 0이면 아래 0건은 증명이 아니다.
      await tapAndTakeFile(tester, originalButton);
      await tapAndTakeFile(tester, storyButton);
      expect(events, hasLength(2));

      events.clear();
      await tester.runAsync(() => AnalyticsService.setUsageStatsEnabled(false));
      for (final result in const [
        ShareResult('com.instagram.android/.Story', ShareResultStatus.success),
        ShareResult('', ShareResultStatus.dismissed),
        ShareResult.unavailable,
      ]) {
        share.result = result;
        final original = await tapAndTakeFile(tester, originalButton);
        final story = await tapAndTakeFile(tester, storyButton);
        expect(original.lengthSync(), greaterThan(0));
        expect(story.lengthSync(), greaterThan(0));
      }
      expect(events, isEmpty, reason: '꺼져 있는데 이벤트가 나갔다');
      expect(share.shared, hasLength(8), reason: '공유 창은 여덟 번 모두 떴다');
    }, skip: !kStoryShareEnabled);

    testWidgets('스토리용 공유가 오류로 끝나면 이벤트 없이 실패를 알린다', (tester) async {
      share.error = StateError('공유 창을 띄우지 못함');
      await pumpPlanner(tester);
      await tapAndTakeFile(tester, storyButton);

      expect(events, isEmpty);
      expect(find.text('공유에 실패했어요.'), findsOneWidget);
      // 실패한 뒤에도 두 버튼이 다시 눌린다(진행 표시가 남지 않는다).
      expect(storyButton, findsOneWidget);
      expect(originalButton, findsOneWidget);
      await tester.pumpAndSettle(const Duration(seconds: 5));
    }, skip: !kStoryShareEnabled);
  });

  group('배치 계산 — storyShareLayout', () {
    final layout = storyShareLayout(
      imageSize: const Size(1125, 2001),
      content: _content,
      pixelRatio: _px,
    );

    test('앱의 공유 그림(1125×2001)이 놓이는 자리', () {
      expect(layout.scale, closeTo(_k, 1e-9));
      expect(layout.scale, closeTo(0.824, 0.001), reason: '시안 A의 "약 82%"');
      expect(layout.image.left, closeTo(_imageLeft, 1e-6));
      expect(layout.image.top, closeTo(_imageTop, 1e-6));
      expect(layout.image.width, closeTo(_originalW * _k, 1e-6));
      expect(layout.image.height, closeTo(_originalH * _k, 1e-6));
      // 그림은 캔버스 밖으로 나가지 않는다 — 잘리는 곳이 없다.
      expect(layout.image.left, greaterThanOrEqualTo(0));
      expect(layout.image.top, greaterThanOrEqualTo(0));
      expect(layout.image.right, lessThanOrEqualTo(_canvasW));
      expect(layout.image.bottom, lessThanOrEqualTo(_canvasH));
    });

    test('내용 윗변이 안전영역 윗변, 워드마크 칸 아랫변이 안전영역 아랫변', () {
      final contentTop = layout.image.top + _content.top * _px * layout.scale;
      final contentBottom =
          layout.image.top + _content.bottom * _px * layout.scale;
      expect(contentTop, closeTo(_safeTop, 1e-6));
      expect(contentBottom, lessThan(layout.wordmark.top));
      expect(layout.wordmark.top - contentBottom,
          closeTo(_markGap * _px * layout.scale, 1e-6));
      expect(layout.wordmark.height, closeTo(_markBox * _px * layout.scale, 1e-6));
      expect(layout.wordmark.bottom, closeTo(_safeBottom, 1e-6));
      expect(layout.wordmark.center.dx, closeTo(_canvasW / 2, 1e-6));
    });

    test('내용이 어디에 있든 — 내용과 워드마크 칸은 안전영역 안, 그림은 캔버스 안', () {
      final random = math.Random(95);
      for (var i = 0; i < 500; i++) {
        final w = 200 + random.nextInt(400).toDouble();
        final h = 300 + random.nextInt(900).toDouble();
        final left = random.nextDouble() * w * 0.3;
        final top = random.nextDouble() * h * 0.3;
        final content = Rect.fromLTRB(
          left,
          top,
          left + (w - left) * (0.3 + random.nextDouble() * 0.7),
          top + (h - top) * (0.3 + random.nextDouble() * 0.7),
        );
        final ratio = 1 + random.nextInt(3).toDouble();
        final l = storyShareLayout(
          imageSize: Size(w * ratio, h * ratio),
          content: content,
          pixelRatio: ratio,
        );
        final reason = '그림 ${w}x$h @$ratio, 내용 $content';
        final contentTop = l.image.top + content.top * ratio * l.scale;
        final contentBottom = l.image.top + content.bottom * ratio * l.scale;
        const e = 1e-6;
        expect(contentTop, greaterThanOrEqualTo(_safeTop - e), reason: reason);
        expect(contentBottom, lessThanOrEqualTo(l.wordmark.top + e),
            reason: reason);
        expect(l.wordmark.bottom, lessThanOrEqualTo(_safeBottom + e),
            reason: reason);
        expect(l.image.left, greaterThanOrEqualTo(-e), reason: reason);
        expect(l.image.top, greaterThanOrEqualTo(-e), reason: reason);
        expect(l.image.right, lessThanOrEqualTo(_canvasW + e), reason: reason);
        expect(l.image.bottom, lessThanOrEqualTo(_canvasH + e), reason: reason);
      }
    });
  });
}
