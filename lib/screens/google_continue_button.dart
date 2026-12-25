// 로그인 화면의 'Google로 계속하기' 버튼 (#97).
//
// 모양은 구글의 "Sign in with Google" 브랜드 가이드(직접 만드는 버튼, Light 테마)를 따른다 —
// https://developers.google.com/identity/branding-guidelines (2026-12-25에 읽음)
//  - 바탕 #FFFFFF, 테두리 #747775 1px(안쪽), 글자 #1F1F1F 14/20 Medium
//  - 로고 앞 12, 로고와 글자 사이 10, 글자 뒤 12 (Android · Web 값)
//  - 로고는 **표준 색 G를 그대로** — 색 · 비율을 바꾸지 않고 단색으로도 쓰지 않는다.
//    누를 수 없는 동안에도 흐리게 하지 않는다.
//  - 글자는 "Continue with Google"을 앱의 언어로 옮긴 것(가이드가 권한다).
//
// 앱 테마가 어두워도 이 버튼은 흰색 그대로다(Light 테마 버튼). 앱 색을 읽지 않는 것이 의도다 —
// colorScheme으로 바꾸지 말 것.
//
// ⚠️ 가이드의 글꼴은 Google Sans Medium인데 앱에 그 글꼴 파일이 없어서 기기 기본 글꼴
// (안드로이드에서는 Roboto)의 Medium으로 그린다 — docs/GOOGLE_LOGIN_SETUP.md 7절.

import 'package:flutter/material.dart';

const kGoogleContinueLabel = 'Google로 계속하기';

const _fill = Color(0xFFFFFFFF);
const _stroke = Color(0xFF747775);
const _text = Color(0xFF1F1F1F);

class GoogleContinueButton extends StatelessWidget {
  const GoogleContinueButton({
    super.key,
    required this.onPressed,
    this.busy = false,
  });

  /// null이면 누를 수 없다(다른 요청이 가는 중). 모양은 그대로 둔다.
  final VoidCallback? onPressed;

  /// 구글 로그인이 진행 중일 때 — 글자 뒤에 작은 진행 표시를 붙인다. 로고는 건드리지 않는다.
  final bool busy;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: double.infinity,
      height: 52, // 위의 로그인 · 회원가입 버튼과 같은 높이
      child: OutlinedButton(
        onPressed: onPressed,
        style: OutlinedButton.styleFrom(
          backgroundColor: _fill,
          disabledBackgroundColor: _fill,
          foregroundColor: _text,
          disabledForegroundColor: _text,
          side: const BorderSide(color: _stroke, width: 1),
          shape: const StadiumBorder(), // 가이드의 두 모양(Rectangular · Pill) 가운데 Pill
          padding: const EdgeInsets.symmetric(horizontal: 12),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const GoogleGLogo(size: 20),
            const SizedBox(width: 10),
            // 글자 크기를 크게 쓰는 기기에서도 버튼 밖으로 넘치지 않게 줄인다(자르지 않는다).
            const Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  kGoogleContinueLabel,
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: 14,
                    height: 20 / 14,
                    fontWeight: FontWeight.w500,
                    letterSpacing: 0,
                    color: _text,
                  ),
                ),
              ),
            ),
            if (busy) ...const [
              SizedBox(width: 10),
              SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(strokeWidth: 2, color: _text),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 구글 'G' 로고 — 표준 색 그대로.
///
/// 윤곽은 구글이 내려주는 버튼 자산(signin-assets의 `web_light_rd_na.svg`)의 네 `<path>`를
/// 숫자 그대로 옮긴 것이다. 그 파일의 캔버스는 40×40이고 로고는 그 안의 (10,10)~(30,30)에
/// 있어서, 그릴 때 10을 빼고 [size]/20으로 늘인다. 좌표를 손으로 다듬지 말 것 —
/// `test/google_sign_in_test.dart`가 원본 경로 문자열로 그린 그림과 픽셀까지 견준다.
///
/// 그림 파일(PNG)이 아니라 윤곽으로 둔 이유: 화면 배율마다 파일을 두지 않아도 또렷하고,
/// 릴리스 빌드의 아이콘 글꼴 줄이기와도 무관하다(#95의 ▶와 같은 판단).
class GoogleGLogo extends StatelessWidget {
  const GoogleGLogo({super.key, this.size = 20});

  final double size;

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: size,
      child: const CustomPaint(painter: _GoogleGPainter()),
    );
  }
}

class _GoogleGPainter extends CustomPainter {
  const _GoogleGPainter();

  static const _blue = Color(0xFF4285F4);
  static const _green = Color(0xFF34A853);
  static const _yellow = Color(0xFFFBBC04);
  static const _red = Color(0xFFE94235);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 20, size.height / 20);
    canvas.translate(-10, -10);

    void fill(Color color, Path path) => canvas.drawPath(
        path,
        Paint()
          ..color = color
          ..isAntiAlias = true);

    // 원본의 H(가로선) · V(세로선)는 직전 점의 나머지 좌표를 그대로 쓴 lineTo로 풀었다.
    fill(
      _blue,
      Path()
        ..moveTo(29.6, 20.2273)
        ..cubicTo(29.6, 19.5182, 29.5364, 18.8364, 29.4182, 18.1818)
        ..lineTo(20, 18.1818) // H20
        ..lineTo(20, 22.05) // V22.05
        ..lineTo(25.3818, 22.05) // H25.3818
        ..cubicTo(25.15, 23.3, 24.4455, 24.3591, 23.3864, 25.0682)
        ..lineTo(23.3864, 27.5773) // V27.5773
        ..lineTo(26.6182, 27.5773) // H26.6182
        ..cubicTo(28.5091, 25.8364, 29.6, 23.2727, 29.6, 20.2273)
        ..close(),
    );
    fill(
      _green,
      Path()
        ..moveTo(20, 30)
        ..cubicTo(22.7, 30, 24.9636, 29.1045, 26.6181, 27.5773)
        ..lineTo(23.3863, 25.0682)
        ..cubicTo(22.4909, 25.6682, 21.3454, 26.0227, 20, 26.0227)
        ..cubicTo(17.3954, 26.0227, 15.1909, 24.2636, 14.4045, 21.9)
        ..lineTo(11.0636, 21.9) // H11.0636
        ..lineTo(11.0636, 24.4909) // V24.4909
        ..cubicTo(12.7091, 27.7591, 16.0909, 30, 20, 30)
        ..close(),
    );
    fill(
      _yellow,
      Path()
        ..moveTo(14.4045, 21.9)
        ..cubicTo(14.2045, 21.3, 14.0909, 20.6591, 14.0909, 20)
        ..cubicTo(14.0909, 19.3409, 14.2045, 18.7, 14.4045, 18.1)
        ..lineTo(14.4045, 15.5091) // V15.5091
        ..lineTo(11.0636, 15.5091) // H11.0636
        ..cubicTo(10.3864, 16.8591, 10, 18.3864, 10, 20)
        ..cubicTo(10, 21.6136, 10.3864, 23.1409, 11.0636, 24.4909)
        ..lineTo(14.4045, 21.9)
        ..close(),
    );
    fill(
      _red,
      Path()
        ..moveTo(20, 13.9773)
        ..cubicTo(21.4681, 13.9773, 22.7863, 14.4818, 23.8227, 15.4727)
        ..lineTo(26.6909, 12.6045)
        ..cubicTo(24.9591, 10.9909, 22.6954, 10, 20, 10)
        ..cubicTo(16.0909, 10, 12.7091, 12.2409, 11.0636, 15.5091)
        ..lineTo(14.4045, 18.1)
        ..cubicTo(15.1909, 15.7364, 17.3954, 13.9773, 20, 13.9773)
        ..close(),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_GoogleGPainter oldDelegate) => false;
}
