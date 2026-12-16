#!/bin/bash
# 한 줄 입력 화면(#65)을 폰 없이 찍는다 — 실제 화면 위젯을 앱 테마 그대로 띄워서.
#
#   scripts/capture_one_line.sh [out/]
#
# 나오는 파일:
#   one_line_input.png               세 화면을 한 장에 (문장 입력 / 애매한 시각 표시 / 저장 가능)
#   one_line_1_input.png … 3_….png   화면 하나씩 1080×2340
#   one_line_entry_bar.png           투두 화면 입력창 위에 생기는 진입 줄 (플래그 ON일 때만 보인다)
#
# scripts/render_daily.sh 와 같은 방법이다(flutter_tester를 테스트 글꼴 없이 직접 실행).
# 실기기 캡처가 아니다 — 한글은 맥의 대체 글꼴로 그려진다. 문장은 도구 안에 고정돼 있고
# (tool/one_line_capture/main.dart), DB를 읽지도 쓰지도 않는다.

set -euo pipefail

die() { echo "[capture_one_line] $*" >&2; exit 1; }
abspath() { case "$1" in /*) printf '%s\n' "$1" ;; *) printf '%s\n' "$PWD/$1" ;; esac; }

OUT="$(abspath "${1:-out}")"; OUT="${OUT%/}"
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

WORK="$PWD/build/one_line_capture"
BUNDLE="$WORK/bundle"
mkdir -p "$WORK" "$OUT"
"$FLUTTER_ROOT/bin/flutter" build bundle --debug \
    --target=tool/one_line_capture/main.dart --asset-dir="$BUNDLE" >"$WORK/build.log" 2>&1 \
  || { cat "$WORK/build.log" >&2; die "번들 빌드 실패"; }
[ -s "$BUNDLE/kernel_blob.bin" ] || die "번들이 온전하지 않다: $BUNDLE"

ONE_LINE_CAPTURE_OUT="$OUT" ONE_LINE_CAPTURE_ROBOTO="$ROBOTO" \
  "$TESTER" --non-interactive --disable-vm-service \
    --packages=.dart_tool/package_config.json \
    --flutter-assets-dir="$BUNDLE" "$BUNDLE/kernel_blob.bin" \
  || die "찍기 실패"
