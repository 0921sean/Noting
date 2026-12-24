#!/bin/bash
# 하루 플래너 공유 이미지를 화면 없이 뽑는다 — 앱 공유 버튼과 같은 위젯·글꼴·색으로.
#
#   scripts/render_daily.sh 2026-12-13 out/            # DB에서 그 날짜를 읽어 out/ 에
#   scripts/render_daily.sh 2026-12-13 out/ --frame    # 스토리용 틀(안전영역 + "Noting")도 같이
#   scripts/render_daily.sh 2026-12-13 out/ --app-story  # 앱의 '스토리용' 공유(#95)와 같은 그림도 같이
#   scripts/render_daily.sh --json docs/render_daily/sample_day.json out/   # DB 없이 파일로
#   scripts/render_daily.sh 2026-12-13 out/ --text-scale 1.15   # 폰의 글자 크기 설정이 기본이 아닐 때
#
# 나오는 파일 (YYYYMMDD는 날짜):
#   planner_YYYYMMDD.png               1125×2001  앱 공유 버튼이 만드는 것과 같은 그림
#   planner_YYYYMMDD_story.jpg         1080×1920  위 그림을 자르지 않고 스토리 크기에 맞춘 것
#   planner_YYYYMMDD_story_framed.jpg  1080×1920  --frame 일 때만. 줄여서 안전영역에 넣고 앱 이름 한 줄
#   planner_YYYYMMDD_story_app.png     1080×1920  --app-story 일 때만. 앱의 '스토리용' 버튼과 같은 함수로 만든 PNG
#
# 맥 전용이다(JPEG 변환에 sips). 자세한 설명은 docs/RENDER_DAILY.md.
#
# ⚠️ 결과물에는 실제 하루 기록이 들어 있다. 레포는 공개다 — 커밋하지 말 것(out/ 은 gitignore).

set -euo pipefail

die() { echo "[render_daily] $*" >&2; exit 1; }
# 상대 경로는 부른 사람이 서 있는 폴더 기준이다(아래에서 레포 루트로 옮겨 가기 전에 굳힌다).
abspath() { case "$1" in /*) printf '%s\n' "$1" ;; *) printf '%s\n' "$PWD/$1" ;; esac; }
usage() { sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 2; }

DAY="" ; JSON="" ; OUT="" ; FRAME=0 ; APP_STORY=0 ; TEXT_SCALE="1.0"
while [ $# -gt 0 ]; do
  case "$1" in
    --frame) FRAME=1 ;;
    --app-story) APP_STORY=1 ;;
    --json) [ $# -ge 2 ] || usage; JSON="$2"; shift ;;
    --text-scale) [ $# -ge 2 ] || usage; TEXT_SCALE="$2"; shift ;;
    -h|--help) usage ;;
    -*) die "모르는 옵션: $1" ;;
    *)
      if [ -z "$JSON" ] && [ -z "$DAY" ]; then DAY="$1"
      elif [ -z "$OUT" ]; then OUT="$1"
      else usage; fi ;;
  esac
  shift
done
[ -n "$OUT" ] || OUT="out"
OUT="$(abspath "${OUT%/}")"
[ -z "$JSON" ] || JSON="$(abspath "$JSON")"
cd "$(dirname "$0")/.."
[[ "$TEXT_SCALE" =~ ^[0-9]+(\.[0-9]+)?$ ]] || die "--text-scale 은 숫자여야 한다: $TEXT_SCALE"
[ -n "$DAY" ] || [ -n "$JSON" ] || usage

WORK="$PWD/build/render_daily"
mkdir -p "$WORK" "$OUT"

# ── 1. 데이터 ────────────────────────────────────────────────────────────────
if [ -z "$JSON" ]; then
  [[ "$DAY" =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] || die "날짜 형식이 YYYY-MM-DD가 아니다: $DAY"
  # psycopg가 깔린 인터프리터를 찾는다. 이 맥에서는 /usr/bin/python3 (외부 비서와 같은 것).
  PY=""
  for cand in "${RENDER_DAILY_PYTHON:-}" /usr/bin/python3 python3; do
    [ -n "$cand" ] || continue
    if "$cand" -c 'import psycopg' >/dev/null 2>&1; then PY="$cand"; break; fi
  done
  [ -n "$PY" ] || die "psycopg가 깔린 python3를 못 찾았다 (RENDER_DAILY_PYTHON 으로 지정할 수 있다)"
  JSON="$WORK/$DAY.json"
  "$PY" scripts/render_daily_fetch.py "$DAY" "$JSON"
else
  [ -f "$JSON" ] || die "파일이 없다: $JSON"
fi

# ── 2. Flutter 찾기 ─────────────────────────────────────────────────────────
# fvm은 부르지 않는다 — 핀 버전이 없으면 묻지 않고 수 GB를 내려받기 시작한다.
if [ -z "${FLUTTER_ROOT:-}" ]; then
  FLUTTER_BIN="$(command -v flutter)" || die "flutter가 PATH에 없다"
  FLUTTER_ROOT="$(cd "$(dirname "$(realpath "$FLUTTER_BIN")")/.." && pwd)"
fi
FLUTTER="$FLUTTER_ROOT/bin/flutter"
case "$(uname -s)" in
  Darwin) ENGINE="darwin-x64" ;;
  *) die "맥에서만 돈다 (JPEG 변환에 sips를 쓴다)" ;;
esac
TESTER="$FLUTTER_ROOT/bin/cache/artifacts/engine/$ENGINE/flutter_tester"
ROBOTO="$FLUTTER_ROOT/bin/cache/artifacts/material_fonts/Roboto-Regular.ttf"
[ -x "$TESTER" ] || die "flutter_tester가 없다: $TESTER ('flutter precache' 를 한 번 돌릴 것)"
[ -f "$ROBOTO" ] || die "Roboto 글꼴이 없다: $ROBOTO"

# 앱을 빌드하는 Flutter와 같은 버전으로 그려야 글자 배치가 같다.
PIN="$(sed -n 's/.*"flutter"[^"]*"\([^"]*\)".*/\1/p' .fvmrc 2>/dev/null || true)"
HAVE="$(sed -n 's/.*"frameworkVersion"[^"]*"\([^"]*\)".*/\1/p' "$FLUTTER_ROOT/bin/cache/flutter.version.json" 2>/dev/null || true)"
if [ -n "$PIN" ] && [ -n "$HAVE" ] && [ "$PIN" != "$HAVE" ]; then
  echo "[render_daily] ⚠️ Flutter $HAVE 로 그린다 — 프로젝트 핀(.fvmrc)은 $PIN 이다" >&2
fi

# ── 3. 번들 빌드 (코드가 안 바뀌었으면 Flutter가 건너뛴다) ───────────────────
SAMANCO="assets/fonts/BinggraeSamanco-Bold.otf"
[ -s "$SAMANCO" ] || die "플래너 글꼴이 없다: $SAMANCO (gitignore라 새 머신에는 직접 옮겨야 한다)"
BUNDLE="$WORK/bundle"
build_bundle() {
  "$FLUTTER" build bundle --debug --target=tool/render_daily/main.dart --asset-dir="$BUNDLE" >"$WORK/build.log" 2>&1 \
    || { cat "$WORK/build.log" >&2; die "번들 빌드 실패"; }
}
bundle_ok() { [ -s "$BUNDLE/kernel_blob.bin" ] && [ -s "$BUNDLE/FontManifest.json" ] && [ -s "$BUNDLE/$SAMANCO" ]; }
build_bundle
if ! bundle_ok; then
  # Flutter 빌드 캐시가 예전 출력으로 여기고 방금 쓴 파일을 치우는 일이 있다(같은 폴더를 다른
  # 경로 표기로 빌드한 직후에 실제로 겪었다). 한 번 더 빌드하면 채워진다.
  build_bundle
  bundle_ok || die "번들이 온전하지 않다: $BUNDLE (build/render_daily 를 지우고 다시 해 볼 것)"
fi

# ── 4. 그리기 ────────────────────────────────────────────────────────────────
# flutter_tester를 --use-test-fonts 없이 돌린다. 이유는 tool/render_daily/main.dart 머리말.
STAGE="$WORK/stage"
rm -rf "$STAGE"; mkdir -p "$STAGE"
RENDER_DAILY_INPUT="$JSON" RENDER_DAILY_OUT="$STAGE" RENDER_DAILY_ROBOTO="$ROBOTO" \
RENDER_DAILY_FRAME="$FRAME" RENDER_DAILY_APP_STORY="$APP_STORY" RENDER_DAILY_TEXT_SCALE="$TEXT_SCALE" \
  "$TESTER" --non-interactive --disable-vm-service \
    --packages=.dart_tool/package_config.json \
    --flutter-assets-dir="$BUNDLE" "$BUNDLE/kernel_blob.bin" \
  || die "그리기 실패"

# ── 5. 스토리용은 JPEG로 (인스타그램 업로드용) ───────────────────────────────
shopt -s nullglob
for png in "$STAGE"/*_story.png "$STAGE"/*_story_framed.png; do
  sips -s format jpeg -s formatOptions 95 "$png" --out "${png%.png}.jpg" >/dev/null
  rm "$png"
done
for f in "$STAGE"/*; do
  mv -f "$f" "$OUT/"
  echo "$OUT/$(basename "$f")"
done
