#!/bin/bash
# 하루 끝 "오늘 한 장" 카드(#99)를 폰 없이 찍는다 — 실제 카드 위젯을 앱 테마 그대로 띄워서.
#
#   scripts/capture_share_prompt.sh [out/]        # 기본은 docs/share_prompt/
#
# 나오는 파일:
#   share_prompt_card.png                     평소의 카드 (폭 384 화면, 1080px)
#   share_prompt_card_large_text_narrow.png   글자 1.3배 · 폭 320 화면 — 넘치지 않는지
#
# scripts/capture_one_line.sh 와 같은 방법이다(flutter_tester를 테스트 글꼴 없이 직접 실행).
# 실기기 캡처가 아니다 — 한글은 맥의 대체 글꼴로 그려진다. 카드만 찍는다(투두 화면은 로그인 ·
# Supabase가 있어야 뜬다). 카드는 플래그와 무관하게 그려진다 — 띄울지는 이 도구가 보지 않는다.

set -euo pipefail

die() { echo "[capture_share_prompt] $*" >&2; exit 1; }
abspath() { case "$1" in /*) printf '%s\n' "$1" ;; *) printf '%s\n' "$PWD/$1" ;; esac; }

OUT="$(abspath "${1:-docs/share_prompt}")"; OUT="${OUT%/}"
cd "$(dirname "$0")/.."

# fvm은 부르지 않는다 — 핀 버전이 없으면 묻지 않고 수 GB를 내려받기 시작한다.
if [ -z "${FLUTTER_ROOT:-}" ]; then
  FLUTTER_BIN="$(command -v flutter)" || die "flutter가 PATH에 없다"
  FLUTTER_ROOT="$(cd "$(dirname "$(realpath "$FLUTTER_BIN")")/.." && pwd)"
fi
[ "$(uname -s)" = "Darwin" ] || die "맥에서만 돈다 (render_daily 와 같은 엔진 경로를 쓴다)"
TESTER="$FLUTTER_ROOT/bin/cache/artifacts/engine/darwin-x64/flutter_tester"
ROBOTO="$FLUTTER_ROOT/bin/cache/artifacts/material_fonts/Roboto-Regular.ttf"
[ -x "$TESTER" ] || die "flutter_tester가 없다: $TESTER ('flutter precache' 를 한 번 돌릴 것)"
[ -f "$ROBOTO" ] || die "Roboto 글꼴이 없다: $ROBOTO"

WORK="$PWD/build/share_prompt_capture"
BUNDLE="$WORK/bundle"
mkdir -p "$WORK" "$OUT"
"$FLUTTER_ROOT/bin/flutter" build bundle --debug \
    --target=tool/share_prompt_capture/main.dart --asset-dir="$BUNDLE" >"$WORK/build.log" 2>&1 \
  || { cat "$WORK/build.log" >&2; die "번들 빌드 실패"; }
[ -s "$BUNDLE/kernel_blob.bin" ] || die "번들이 온전하지 않다: $BUNDLE"

SHARE_PROMPT_CAPTURE_OUT="$OUT" SHARE_PROMPT_CAPTURE_ROBOTO="$ROBOTO" \
  "$TESTER" --non-interactive --disable-vm-service \
    --packages=.dart_tool/package_config.json \
    --flutter-assets-dir="$BUNDLE" "$BUNDLE/kernel_blob.bin" \
  || die "찍기 실패"
