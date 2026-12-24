#!/bin/bash
# 원본 공유 출력이 그대로인지 — 기준 커밋과 지금 작업 트리에서 같은 하루를 그려 바이트 · 픽셀로 견준다.
#
#   scripts/planner_invariance.sh                # 기준 = origin/main
#   scripts/planner_invariance.sh a2b513c        # 기준 커밋을 고른다
#   scripts/planner_invariance.sh origin/main > docs/story_share/invariance/report.txt
#
# CLAUDE.md '불변 제약'이 요구하는 증명이다(#95): 플래너 화면 · 공유 쪽을 건드린 변경은 이것을
# 돌려 "다른 픽셀 0"을 PR에 붙인다. 하나라도 다르면 1로 끝난다.
#
# 하는 일:
#   1. 기준 커밋을 build/planner_invariance/base 에 따로 꺼낸다(git worktree — 작업 트리는 안 건드린다).
#   2. 양쪽에서 scripts/render_daily.sh --json 으로 같은 입력을 그린다. 이 도구는 앱의 PlannerScreen을
#      그대로 띄워 공유 버튼이 찍는 영역을 같은 배율로 찍는다(docs/RENDER_DAILY.md 1절).
#   3. planner_YYYYMMDD.png(= 원본 공유 그림)를 cmp(바이트)와 render_daily_compare.py(픽셀)로 견준다.
#   4. 대조군 — 서로 다른 날끼리 견주면 다르다고 나오는지(견주는 도구가 헛돌지 않는지).
#
# 견주는 것은 "공유 버튼이 찍는 영역의 그림"이다. 버튼을 눌러 파일이 공유 창에 넘어가기까지의 길은
# test/planner_story_share_test.dart '원본 형식은 그대로다'가 본다(그 파일은 버튼이 내보낸 PNG가
# 이 영역을 직접 찍은 것과 바이트까지 같은지 견준다).
#
# 맥 전용(render_daily.sh와 같은 이유). 입력은 지어낸 하루 셋 — 레포에 있다.

set -euo pipefail

die() { echo "[planner_invariance] $*" >&2; exit 2; }

cd "$(dirname "$0")/.."
ROOT="$PWD"
BASE_REF="${1:-origin/main}"
BASE_SHA="$(git rev-parse --verify --quiet "$BASE_REF^{commit}")" || die "기준 커밋을 못 찾았다: $BASE_REF"
HEAD_SHA="$(git rev-parse HEAD)"
DIRTY=""
[ -z "$(git status --porcelain -- lib tool scripts pubspec.yaml pubspec.lock assets)" ] || DIRTY=" + 커밋 안 한 변경"

INPUTS=(
  "docs/render_daily/sample_day.json"          # 회사 + 퇴근 뒤 일과 (할 일 5, 기록 5)
  "docs/story_share/invariance/day_empty.json" # 할 일이 없는 날
  "docs/story_share/invariance/day_full.json"  # 할 일 14(칸은 12), 겹치는 기록, 끝나지 않은 기록, 옛 수동 시각
)
for f in "${INPUTS[@]}"; do [ -f "$f" ] || die "입력이 없다: $f"; done
[ -s assets/fonts/BinggraeSamanco-Bold.otf ] || die "플래너 글꼴이 없다(assets/fonts — gitignore)"
[ -f lib/config.dart ] || die "lib/config.dart가 없다(gitignore)"

WORK="$ROOT/build/planner_invariance"
BASE="$WORK/base"
cleanup() { git -C "$ROOT" worktree remove --force "$BASE" >/dev/null 2>&1 || true; }
trap cleanup EXIT
cleanup
rm -rf "$WORK"; mkdir -p "$WORK/out_base" "$WORK/out_head"

# ── 1. 기준 커밋 꺼내기 ─────────────────────────────────────────────────────
git worktree add --detach "$BASE" "$BASE_SHA" >/dev/null 2>&1 || die "기준 커밋을 꺼내지 못했다"
# gitignore라 커밋에 없는 것 둘 — 그림에 쓰이는 글꼴과, 컴파일에만 필요한 설정 파일.
mkdir -p "$BASE/assets/fonts"
cp assets/fonts/* "$BASE/assets/fonts/"
cp lib/config.dart "$BASE/lib/config.dart"
(cd "$BASE" && flutter pub get --offline >"$WORK/pub_get.log" 2>&1) \
  || { cat "$WORK/pub_get.log" >&2; die "기준 쪽 flutter pub get 실패"; }

# ── 2. 양쪽에서 그리기 ──────────────────────────────────────────────────────
render() { # $1 = 레포 루트, $2 = 결과 폴더
  for f in "${INPUTS[@]}"; do
    "$1/scripts/render_daily.sh" --json "$ROOT/$f" "$2" >/dev/null || die "그리기 실패: $1 ← $f"
  done
}
render "$BASE" "$WORK/out_base"
render "$ROOT" "$WORK/out_head"

# ── 3. 견주기 ────────────────────────────────────────────────────────────────
sha() { shasum -a 256 "$1" | cut -d' ' -f1; }
pixels() { # 두 그림에서 조금이라도 다른 픽셀 수
  python3 scripts/render_daily_compare.py "$1" "$2" | sed -n 's/^조금이라도 다른 픽셀: \([0-9]*\).*/\1/p'
}

echo "# 원본 공유 출력 대조 — $(date '+%Y-%m-%d %H:%M %Z')"
echo "기준: $BASE_REF ($BASE_SHA)"
echo "지금: $(git rev-parse --abbrev-ref HEAD) ($HEAD_SHA)$DIRTY"
echo "Flutter: $(flutter --version 2>/dev/null | head -1)"
echo "방법: 양쪽에서 scripts/render_daily.sh --json <입력> → planner_YYYYMMDD.png (1125×2001)"
echo

FAIL=0
FILES=()
for f in "${INPUTS[@]}"; do
  day="$(sed -n 's/.*"date"[^"]*"\([0-9]*\)-\([0-9]*\)-\([0-9]*\)".*/\1\2\3/p' "$f" | head -1)"
  png="planner_$day.png"
  a="$WORK/out_base/$png"; b="$WORK/out_head/$png"
  [ -f "$a" ] && [ -f "$b" ] || die "그림이 없다: $png"
  FILES+=("$b")
  if cmp -s "$a" "$b"; then bytes="같음"; else bytes="다름"; FAIL=1; fi
  n="$(pixels "$a" "$b")"
  [ "$n" = "0" ] || FAIL=1
  echo "## $f"
  echo "  $png"
  echo "  기준 sha256  $(sha "$a")  ($(wc -c <"$a" | tr -d ' ') bytes)"
  echo "  지금 sha256  $(sha "$b")  ($(wc -c <"$b" | tr -d ' ') bytes)"
  echo "  바이트: $bytes · 다른 픽셀: $n / 2251125"
  echo
done

# ── 4. 대조군 ────────────────────────────────────────────────────────────────
echo "## 대조군 — 서로 다른 날끼리는 다르다고 나와야 한다"
n="$(pixels "${FILES[0]}" "${FILES[2]}")"
echo "  $(basename "${FILES[0]}") ↔ $(basename "${FILES[2]}"): 다른 픽셀 $n"
[ "${n:-0}" -gt 0 ] || { echo "  ⚠️ 대조군이 0이다 — 견주는 도구가 헛돈다"; FAIL=1; }
echo

if [ "$FAIL" = 0 ]; then
  echo "결과: 원본 공유 출력 ${#INPUTS[@]}장 모두 바이트 단위로 같다 (다른 픽셀 0)."
else
  echo "결과: ❌ 다른 곳이 있다 — 출력 불변 규칙에 걸린다."
fi
exit "$FAIL"
