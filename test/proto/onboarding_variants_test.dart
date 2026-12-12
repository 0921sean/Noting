// 첫 화면(온보딩 1장) 문구 시안 3방향을 실제 위젯으로 그려 PNG로 저장한다.
// 시안 브랜치 전용 — 머지하지 않는다. 결과: build/proto_out/onboarding_*.png
//
// 화면 크기는 360×780 논리 픽셀(×3 = 1080×2340, 흔한 안드로이드 세로 화면).

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:noting/screens/onboarding_screen.dart';

import 'proto_support.dart';

void main() {
  setUpAll(loadProtoFonts);

  const names = <OnboardingVariant, String>{
    OnboardingVariant.current: 'onboarding_0_current.png',
    OnboardingVariant.workday: 'onboarding_1_workday.png',
    OnboardingVariant.oneTap: 'onboarding_2_onetap.png',
    OnboardingVariant.repeat: 'onboarding_3_repeat.png',
  };

  for (final entry in names.entries) {
    testWidgets('온보딩 시안 ${entry.key.name}', (tester) async {
      setSurface(tester, const Size(360, 780));
      final key = GlobalKey();
      await tester.pumpWidget(MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: protoTheme(),
        home: RepaintBoundary(
          key: key,
          child: OnboardingScreen(variant: entry.key),
        ),
      ));
      await tester.pumpAndSettle();

      // 글자가 화면 밖으로 넘치면(overflow) 테스트가 실패한다 — 스크린샷만 믿지 않으려는 검사.
      expect(tester.takeException(), isNull);
      expect(find.text('시작하기'), findsOneWidget);

      final image =
          await capture(tester, find.byKey(key), saveAs: entry.value);
      expect(image.width, 1080);
      expect(image.height, 2340);
    });
  }
}
