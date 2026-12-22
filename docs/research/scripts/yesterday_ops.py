#!/usr/bin/env python3
"""'어제 불러오기' 1단계 — 불러온 뒤 실제 하루가 되기까지의 조작 수를 센다 (이슈 #90).

    /usr/bin/python3 docs/research/scripts/yesterday_ops.py              # DB에서 읽는다 (읽기 전용)
    /usr/bin/python3 docs/research/scripts/yesterday_ops.py --selftest   # DB 없이, 답을 아는 하루들로 세는 법을 검사
    ... --from 2026-07-07 --split 2026-12-12 --until 2026-12-22          # 범위를 바꿀 때 (기본값이 이 값이다)

무엇을 세는지와 합격선은 **돌리기 전에** 이슈 #90에 적어 두었다. 이 파일은 그 정의를 옮긴 것이다 —
정의를 바꾸려면 이슈부터 고칠 것(숫자를 보고 정의를 고르면 합격선이 뜻을 잃는다).

- 읽는 곳은 `openclaw` 스키마의 뷰 둘(`todos`, `time_records`)뿐이다. 접속 역할(openclaw_ro)은 원본
  테이블에 권한이 없고, 이 스크립트는 접속을 읽기 전용으로 건다(docs/OPENCLAW_WRITE_PATH.md 1절).
- **출력은 숫자뿐이다.** 할 일 이름은 한 글자도 내보내지 않는다 — 레포가 공개다.
- 접속 주소는 레포에 두지 않는다. 환경변수 NOTING_PG_URL, 없으면 NOTING_ENV_FILE(기본
  ~/.openclaw/workspace/.noting.env)의 `NOTING_PG_URL=` 줄에서 읽는다(scripts/render_daily_fetch.py와 같다).
- psycopg가 필요하다. 이 맥에서는 /usr/bin/python3 에 깔려 있다.
"""
import argparse
import datetime as dt
import os
import statistics as st
import sys

DEFAULT_ENV_FILE = "~/.openclaw/workspace/.noting.env"
WD = ["월", "화", "수", "목", "금", "토", "일"]
TUE_FRI = (1, 2, 3, 4)

# 48.0%(어제) · 35.6%(7일 전)를 낸 범위 = 입사 뒤, 첫 주 제외 (docs/research/2026-12-12_founder_data.md 6절).
DEFAULT_FROM = "2026-07-07"
# 이 날부터는 그 숫자를 낼 때 쓰지 않은 날이다 — 따로 낸다.
DEFAULT_SPLIT = "2026-12-12"
DEFAULT_UNTIL = "2026-12-22"

SOURCES = (("어제", 1), ("7일 전", 7))


def die(msg):
    sys.exit(f"[yesterday_ops] {msg}")


# ── 세는 법 ──────────────────────────────────────────────────────────────────

def cells(start, end):
    """블록(분)이 1분이라도 걸친 10분 칸 전부 — 플래너 cellOwner와 같은 기준.

    칸 c는 [10c, 10c+10)이다. 09:00~10:00은 54..59, 09:01~10:01은 54..60.
    """
    if end <= start:
        return frozenset()
    return frozenset(range(start // 10, (end - 1) // 10 + 1))


def parse_hhmm(s):
    if not isinstance(s, str):
        return None
    p = s.split(":")
    if len(p) != 2 or not (p[0].isdigit() and p[1].isdigit()):
        return None
    h, m = int(p[0]), int(p[1])
    if h > 23 or m > 59:
        return None
    return h * 60 + m


def max_matching(src, act):
    """겹치는(칸을 하나라도 같이 쓰는) 블록끼리 지을 수 있는 짝의 최대 수 (Kuhn)."""
    match_of_act = [-1] * len(act)

    def try_place(i, seen):
        for j, a in enumerate(act):
            if j in seen or not (src[i] & a):
                continue
            seen.add(j)
            if match_of_act[j] == -1 or try_place(match_of_act[j], seen):
                match_of_act[j] = i
                return True
        return False

    return sum(1 for i in range(len(src)) if try_place(i, set()))


def block_ops(src, act, loose=False):
    """같은 이름의 불러온 블록들(src) → 실제 블록들(act). (추가, 삭제, 시각 고침)을 돌려준다.

    칸 집합이 같은 것끼리 먼저 짝짓고(조작 0), 남은 것은 겹치는 것끼리 최대로 짝짓는다(쌍마다 고침 1).
    짝 없는 불러온 블록은 삭제, 짝 없는 실제 블록은 추가. loose면 겹치는 짝의 고침을 0으로 본다(하한).
    """
    src, act = list(src), list(act)
    for a in list(act):
        if a in src:
            src.remove(a)
            act.remove(a)
    pairs = max_matching(src, act)
    return len(act) - pairs, len(src) - pairs, 0 if loose else pairs


def n_blocks(day):
    return sum(len(b) for b in day.values())


def ops_manual(actual):
    """빈 날에서 시작: 이름마다 1 + 블록마다 1."""
    return len(actual) + n_blocks(actual)


def ops_names(source, actual):
    """이름만 불러온 뒤(2단계): 안 쓴 이름 삭제 + 없는 이름 추가 + 블록은 전부 새로."""
    if not source:
        return {"total": ops_manual(actual), "name_del": 0, "name_add": len(actual),
                "blk_add": n_blocks(actual), "blk_del": 0, "fix": 0}
    name_del = sum(1 for n in source if n not in actual)
    name_add = sum(1 for n in actual if n not in source)
    blk_add = n_blocks(actual)
    return {"total": name_del + name_add + blk_add, "name_del": name_del, "name_add": name_add,
            "blk_add": blk_add, "blk_del": 0, "fix": 0}


def ops_blocks(source, actual, loose=False):
    """이름과 블록을 같이 불러온 뒤(3단계 가정)."""
    if not source:
        return {"total": ops_manual(actual), "name_del": 0, "name_add": len(actual),
                "blk_add": n_blocks(actual), "blk_del": 0, "fix": 0}
    name_del = sum(1 for n in source if n not in actual)  # 블록은 이름과 같이 사라진다
    name_add = blk_add = blk_del = fix = 0
    for name, act in actual.items():
        if name not in source:
            name_add += 1
            blk_add += len(act)
            continue
        a, d, f = block_ops(source[name], act, loose=loose)
        blk_add += a
        blk_del += d
        fix += f
    return {"total": name_del + name_add + blk_add + blk_del + fix, "name_del": name_del,
            "name_add": name_add, "blk_add": blk_add, "blk_del": blk_del, "fix": fix}


def timed_only(day):
    return {n: b for n, b in day.items() if b}


# ── 읽기 ─────────────────────────────────────────────────────────────────────

def load_url():
    url = os.environ.get("NOTING_PG_URL", "").strip()
    if url:
        return url
    path = os.path.expanduser(os.environ.get("NOTING_ENV_FILE", DEFAULT_ENV_FILE))
    if not os.path.exists(path):
        die("접속 정보가 없다: NOTING_PG_URL 환경변수도 없고 환경 파일도 없다")
    with open(path, encoding="utf-8") as f:
        for line in f:
            line = line.strip()
            if line.startswith("NOTING_PG_URL=") and len(line) > len("NOTING_PG_URL="):
                return line.split("=", 1)[1].strip().strip("'\"")
    die("환경 파일에 NOTING_PG_URL 줄이 없다")


def fetch(first, last):
    """[first, last] 날짜의 할 일과 시간 기록을 읽어 {날짜: {이름: [칸 집합, ...]}}로 만든다."""
    try:
        import psycopg
    except ImportError:
        die("psycopg가 없다. 이 맥에서는 /usr/bin/python3 에 깔려 있다")
    try:
        conn = psycopg.connect(load_url(), connect_timeout=20)
    except Exception as e:  # 접속 오류 문구에는 주소가 섞여 나올 수 있어 종류만 적는다
        die(f"접속하지 못했다 ({type(e).__name__})")
    with conn:
        conn.read_only = True  # 실수로 쓰는 문장이 들어가도 DB가 거부한다
        cur = conn.cursor()
        cur.execute(
            "select id, text, date, start_time, end_time from openclaw.todos "
            "where date >= %s and date <= %s",
            (first.isoformat(), last.isoformat()),
        )
        todos = cur.fetchall()
        records = []
        if todos:
            cur.execute(
                "select todo_id, start_time, end_time from openclaw.time_records "
                "where todo_id = any(%s)",
                ([t[0] for t in todos],),
            )
            records = cur.fetchall()
    return build_days(todos, records)


def build_days(todos, records):
    days = {}
    owner = {}  # todo id → (날짜, 이름)
    stat = {"todos": len(todos), "records": len(records), "blank_names": 0, "open_records": 0,
            "bad_records": 0, "legacy_only": 0}
    has_record = set()
    for todo_id, start, end in records:
        has_record.add(todo_id)
    for todo_id, text, date, legacy_start, _legacy_end in todos:
        name = (text or "").strip()
        if not name:
            stat["blank_names"] += 1
            continue
        d = date if isinstance(date, dt.date) else dt.date.fromisoformat(str(date)[:10])
        days.setdefault(d, {}).setdefault(name, [])
        owner[todo_id] = (d, name)
        # 시간 기록 없이 할 일의 옛 시각 필드만 있는 것. 플래너는 그리지만 여기서는 세지 않고 수만 적는다.
        if legacy_start and todo_id not in has_record:
            stat["legacy_only"] += 1
    for todo_id, start, end in records:
        if todo_id not in owner:
            continue
        if end is None:
            stat["open_records"] += 1
            continue
        s, e = parse_hhmm(start), parse_hhmm(end)
        if s is None or e is None or e <= s:
            stat["bad_records"] += 1
            continue
        d, name = owner[todo_id]
        days[d][name].append(cells(s, e))
    return days, stat


# ── 집계 ─────────────────────────────────────────────────────────────────────

def med(xs):
    return st.median(xs) if xs else None


def fmt(x):
    return "-" if x is None else f"{x:.1f}"


def pct(a, b):
    return f"{100 * a / b:.1f}%" if b else "-"


def day_range(first, last):
    return [first + dt.timedelta(days=i) for i in range((last - first).days + 1)]


def measure(days, first, last, names_filter=None):
    """대상 날마다 방식별 조작 수. names_filter가 있으면 하루를 그 함수로 걸러서 본다."""
    view = (lambda d: names_filter(days.get(d, {}))) if names_filter else (lambda d: days.get(d, {}))
    rows = []
    empty_days = 0
    for d in day_range(first, last):
        actual = view(d)
        if not actual:
            empty_days += 1
            continue
        row = {"date": d, "wd": d.weekday(), "manual": ops_manual(actual), "src_empty": {}}
        for label, delta in SOURCES:
            source = view(d - dt.timedelta(days=delta))
            row["src_empty"][label] = not source
            row[("이름", label)] = ops_names(source, actual)
            row[("블록", label)] = ops_blocks(source, actual)
            row[("블록·느슨", label)] = ops_blocks(source, actual, loose=True)
        rows.append(row)
    return rows, empty_days


def summarize(rows, key):
    if key == "manual":
        xs = [r["manual"] for r in rows]
    else:
        xs = [r[key]["total"] for r in rows]
    return med(xs), (st.mean(xs) if xs else None)


def print_table(rows, title, modes=("이름", "블록")):
    print(f"\n## {title}")
    cols = ["manual"] + [(m, s) for m in modes for s, _ in SOURCES]
    head = ["직접 입력"] + [f"{m}·{s}" for m in modes for s, _ in SOURCES]
    print("요일 | 대상 날 | " + " | ".join(f"{h} 중앙값(평균)" for h in head) + " | 출처가 빈 날(어제/7일 전)")
    groups = [(WD[i], [r for r in rows if r["wd"] == i]) for i in range(7)]
    groups.append(("화~금", [r for r in rows if r["wd"] in TUE_FRI]))
    groups.append(("전체", rows))
    for label, rs in groups:
        cells_ = []
        for c in cols:
            m, a = summarize(rs, c)
            cells_.append(f"{fmt(m)}({fmt(a)})")
        empt = "/".join(str(sum(1 for r in rs if r["src_empty"][s])) for s, _ in SOURCES)
        print(f"{label} | {len(rs)} | " + " | ".join(cells_) + f" | {empt}")


def verdict(rows, mode, label):
    rs = [r for r in rows if r["wd"] in TUE_FRI]
    if not rs:
        print(f"{label}: 화~금 대상 날이 없다 — 판정 못 함")
        return None
    m_load, _ = summarize(rs, (mode, "어제"))
    m_manual, _ = summarize(rs, "manual")
    ok = m_load < m_manual
    print(f"{label}: 화~금 {len(rs)}일, 어제 {mode} 불러오기 중앙값 {fmt(m_load)} vs 직접 입력 {fmt(m_manual)} "
          f"→ {'합격' if ok else '불합격'}")
    return ok


def paired(rows, mode, source):
    less = sum(1 for r in rows if r[(mode, source)]["total"] < r["manual"])
    same = sum(1 for r in rows if r[(mode, source)]["total"] == r["manual"])
    more = len(rows) - less - same
    diffs = [r[(mode, source)]["total"] - r["manual"] for r in rows]
    return less, same, more, med(diffs), (st.mean(diffs) if diffs else None)


def print_paired(rows, title):
    print(f"\n## {title} — 날마다 직접 입력과 견준 것 (불러오기가 더 적은 날 / 같은 날 / 더 많은 날, 차이의 중앙값·평균)")
    for scope, rs in (("화~금", [r for r in rows if r["wd"] in TUE_FRI]), ("전체", rows)):
        for mode in ("이름", "블록"):
            for source, _ in SOURCES:
                less, same, more, m, a = paired(rs, mode, source)
                print(f"{scope} · {mode}·{source}: {less} / {same} / {more} (총 {len(rs)}일), 차이 {fmt(m)} · {fmt(a)}")


def print_composition(rows, title):
    rs = [r for r in rows if r["wd"] in TUE_FRI]
    print(f"\n## {title} — 화~금 하루 평균 조작의 내용 ({len(rs)}일)")
    print("방식 | 이름 삭제 | 이름 추가 | 블록 추가 | 블록 삭제 | 시각 고침 | 합")
    if not rs:
        return
    n = len(rs)
    print(f"직접 입력 | - | - | - | - | - | {sum(r['manual'] for r in rs) / n:.2f}")
    for mode in ("이름", "블록"):
        for source, _ in SOURCES:
            parts = [sum(r[(mode, source)][k] for r in rs) / n
                     for k in ("name_del", "name_add", "blk_add", "blk_del", "fix", "total")]
            print(f"{mode}·{source} | " + " | ".join(f"{p:.2f}" for p in parts))


def default_sources(rows):
    """요일별 기본 출처 — 이름 불러오기 중앙값이 작은 쪽, 같으면 평균, 그것도 같으면 어제."""
    print("\n## 요일별 기본 출처 (규칙: 이름 불러오기 중앙값이 작은 쪽 → 같으면 평균 → 그래도 같으면 어제)")
    print("요일 | 대상 날 | 어제 중앙값(평균) | 7일 전 중앙값(평균) | 직접 입력 중앙값(평균) | 고른 쪽 | 직접 입력보다 작은가(중앙값)")
    picks = {}
    for i in range(7):
        rs = [r for r in rows if r["wd"] == i]
        if not rs:
            print(f"{WD[i]} | 0 | - | - | - | - | -")
            continue
        my, ay = summarize(rs, ("이름", "어제"))
        mw, aw = summarize(rs, ("이름", "7일 전"))
        mm, am = summarize(rs, "manual")
        pick = "어제" if (my, ay) <= (mw, aw) else "7일 전"
        picks[i] = pick
        best = my if pick == "어제" else mw
        print(f"{WD[i]} | {len(rs)} | {fmt(my)}({fmt(ay)}) | {fmt(mw)}({fmt(aw)}) | {fmt(mm)}({fmt(am)}) | {pick} | "
              f"{'예' if best < mm else '아니오'}")
    return picks


def name_match(days, first, last):
    """자료 대조 — 12-12 분석과 같은 셈: 시간 기록이 붙은 (날짜, 이름) 행 가운데 어제 · 7일 전에도 있던 것."""
    print("\n## 자료 대조 — 시간 기록이 붙은 이름의 일치율 (12-12 분석: 444행, 어제 48.0%, 7일 전 35.6%)")
    print("요일 | 행 | 어제 | 7일 전")
    tot = [0, 0, 0]
    by_wd = {i: [0, 0, 0] for i in range(7)}
    for d in day_range(first, last):
        cur = timed_only(days.get(d, {}))
        y = timed_only(days.get(d - dt.timedelta(days=1), {}))
        w = timed_only(days.get(d - dt.timedelta(days=7), {}))
        for name in cur:
            for acc in (tot, by_wd[d.weekday()]):
                acc[0] += 1
                acc[1] += name in y
                acc[2] += name in w
    for i in range(7):
        n, a, b = by_wd[i]
        print(f"{WD[i]} | {n} | {pct(a, n)} | {pct(b, n)}")
    print(f"합계 | {tot[0]} | {pct(tot[1], tot[0])} | {pct(tot[2], tot[0])}")


def report(days, stat, first, split, last):
    print("# 어제 불러오기 1단계 — 불러온 뒤 실제 하루가 되기까지의 조작 수 (이슈 #90)")
    print(f"읽은 범위 {first - dt.timedelta(days=7)} ~ {last} (출처로 쓸 7일 전까지 포함)")
    print(f"할 일 {stat['todos']}행, 시간 기록 {stat['records']}행 — 뺀 것: 이름이 빈 할 일 {stat['blank_names']}, "
          f"끝 시각 없는 기록 {stat['open_records']}, 읽을 수 없거나 끝이 시작보다 이르지 않은 기록 {stat['bad_records']}")
    print(f"시간 기록 없이 옛 시각 필드만 있는 할 일 {stat['legacy_only']}개 (블록으로 세지 않았다)")

    in_last = split - dt.timedelta(days=1)
    name_match(days, first, in_last)

    samples = [(f"표본 안 {first} ~ {in_last}", first, in_last)]
    if split <= last:
        samples.append((f"표본 밖 {split} ~ {last}", split, last))

    results = {}
    for title, a, b in samples:
        rows, empty = measure(days, a, b)
        total_days = (b - a).days + 1
        print(f"\n# {title}: 달력 {total_days}일, 대상 날 {len(rows)}일, 빈 날 {empty}일")
        print_table(rows, "요일별 하루 조작 수")
        print("\n## 합격선 (이슈 #90에 먼저 적어 둔 것)")
        v1 = verdict(rows, "이름", "합격선 1 (2단계 — 이름 불러오기)")
        v2 = verdict(rows, "블록", "합격선 2 (3단계 재료 — 블록까지)")
        results[title] = (v1, v2)
        print_paired(rows, "짝 비교")
        print_composition(rows, "조작의 내용")
        if a == first:
            default_sources(rows)

        print(f"\n## 민감도 — 판정에는 안 쓴다 ({title})")
        tf = [r for r in rows if r["wd"] in TUE_FRI]
        if tf:
            m_manual, _ = summarize(tf, "manual")
            # (1) '불러오기' 누르기를 1로 더한다 — 출처가 비어 누를 것이 없던 날은 안 더한다.
            for mode in ("이름", "블록"):
                xs = [r[(mode, "어제")]["total"] + (0 if r["src_empty"]["어제"] else 1) for r in tf]
                print(f"누르기 +1 · 화~금 · {mode}·어제: 중앙값 {fmt(med(xs))}(평균 {fmt(st.mean(xs))}) vs 직접 입력 {fmt(m_manual)}")
            # (2) 블록 짝을 느슨하게 — 겹치면 고침 0.
            m, av = summarize(tf, ("블록·느슨", "어제"))
            print(f"블록 느슨 · 화~금 · 어제: 중앙값 {fmt(m)}(평균 {fmt(av)}) vs 직접 입력 {fmt(m_manual)}")
        # (3) 시간 기록이 붙은 이름만 — 12-12 분석과 같은 대상.
        rows_t, empty_t = measure(days, a, b, names_filter=timed_only)
        tf_t = [r for r in rows_t if r["wd"] in TUE_FRI]
        if tf_t:
            mm, am = summarize(tf_t, "manual")
            for mode in ("이름", "블록"):
                m, av = summarize(tf_t, (mode, "어제"))
                print(f"시간 붙은 이름만 · 화~금 {len(tf_t)}일 · {mode}·어제: 중앙값 {fmt(m)}(평균 {fmt(av)}) "
                      f"vs 직접 입력 {fmt(mm)}(평균 {fmt(am)})")

    if len(results) == 2:
        (t1, r1), (t2, r2) = results.items()
        for i, name in enumerate(("합격선 1", "합격선 2")):
            if r1[i] is not None and r2[i] is not None and r1[i] != r2[i]:
                print(f"\n⚠️ {name}: 표본 안과 표본 밖의 판정이 엇갈린다")


# ── 자체 검사 ────────────────────────────────────────────────────────────────

def selftest():
    def blk(s, e):
        return cells(parse_hhmm(s), parse_hhmm(e))

    checks = []

    def check(name, got, want):
        checks.append((name, got == want, got, want))

    # 10분 칸
    check("칸: 09:00~10:00", cells(540, 600), frozenset(range(54, 60)))
    check("칸: 09:01~10:01", cells(541, 601), frozenset(range(54, 61)))
    check("칸: 1분짜리", cells(0, 1), frozenset({0}))
    check("칸: 칸 끝에 딱 맞음", cells(599, 600), frozenset({59}))
    check("칸: 길이 0", cells(600, 600), frozenset())
    check("시각: 읽을 수 없음", [parse_hhmm(x) for x in ("24:00", "9", "ab:cd", None, "09:60")], [None] * 5)

    # 답을 아는 하루
    actual = {"근무": [blk("09:00", "12:00"), blk("13:00", "18:00")], "헬스": [blk("19:00", "20:00")], "독서": []}
    source = {"근무": [blk("09:00", "18:00")], "헬스": [blk("19:00", "20:00")], "공부": [blk("21:00", "22:00")]}
    check("직접 입력: 이름 3 + 블록 3", ops_manual(actual), 6)
    check("이름 불러오기: 삭제 1 + 추가 1 + 블록 3", ops_names(source, actual)["total"], 5)
    got = ops_blocks(source, actual)
    check("블록 불러오기: 이름 삭제 1 + 이름 추가 1 + 고침 1 + 블록 추가 1",
          (got["name_del"], got["name_add"], got["fix"], got["blk_add"], got["blk_del"], got["total"]),
          (1, 1, 1, 1, 0, 4))
    check("블록 느슨: 고침 0", ops_blocks(source, actual, loose=True)["total"], 3)

    # 똑같은 하루
    check("같은 하루 · 이름: 블록만 새로", ops_names(actual, actual)["total"], 3)
    check("같은 하루 · 블록: 0", ops_blocks(actual, actual)["total"], 0)

    # 같은 10분 칸이면 분이 달라도 같은 블록
    check("칸이 같으면 고침 0", ops_blocks({"근무": [blk("09:01", "17:59")]}, {"근무": [blk("09:05", "17:55")]})["total"], 0)
    check("칸이 다르면 고침 1", ops_blocks({"근무": [blk("09:00", "18:00")]}, {"근무": [blk("09:00", "18:10")]})["total"], 1)

    # 출처가 비어 있으면 직접 입력과 같다
    check("출처 빈 날 · 이름", ops_names({}, actual)["total"], ops_manual(actual))
    check("출처 빈 날 · 블록", ops_blocks({}, actual)["total"], ops_manual(actual))

    # 안 겹치는 블록은 고침이 아니라 삭제 + 추가
    check("안 겹침: 삭제 1 + 추가 1",
          block_ops([blk("09:00", "10:00")], [blk("14:00", "15:00")]), (1, 1, 0))
    # 이름은 남고 블록만 없는 날
    check("블록 삭제", ops_blocks({"헬스": [blk("19:00", "20:00")]}, {"헬스": []})["total"], 1)

    # 먼저 집는 대로 짝지으면 틀리는 경우: s1은 a1 · a2와, s2는 a1과만 겹친다 → 짝 2
    s1, s2 = blk("09:00", "12:00"), blk("09:00", "10:00")
    a1, a2 = blk("09:30", "10:30"), blk("11:00", "11:30")
    check("최대 짝짓기", block_ops([s1, s2], [a1, a2]), (0, 0, 2))
    # 칸이 같은 것을 먼저 짝짓는다
    check("같은 것 먼저", block_ops([blk("09:00", "12:00"), blk("09:00", "10:00")], [blk("09:00", "10:00")]), (0, 1, 0))

    # 읽은 행 → 하루 (이름 공백 · 같은 이름 합치기 · 열린 기록 · 잘못된 기록)
    todos = [(1, " 근무 ", "2026-12-01", None, None), (2, "근무", "2026-12-01", None, None),
             (3, "   ", "2026-12-01", None, None), (4, "헬스", dt.date(2026, 12, 1), "07:00", None)]
    records = [(1, "09:00", "12:00"), (2, "13:00", "18:00"), (2, "20:00", None), (1, "10:00", "09:00"), (9, "01:00", "02:00")]
    days, stat = build_days(todos, records)
    day = days[dt.date(2026, 12, 1)]
    check("하루: 이름 둘", sorted(day), ["근무", "헬스"])
    check("하루: 같은 이름의 블록은 합친다", len(day["근무"]), 2)
    check("하루: 뺀 것", (stat["blank_names"], stat["open_records"], stat["bad_records"], stat["legacy_only"]), (1, 1, 1, 1))

    # 범위 집계: 빈 날은 대상에서 빠지고, 출처가 빈 날은 직접 입력과 같다
    d0 = dt.date(2026, 12, 1)
    span = {d0: {"근무": [blk("09:00", "18:00")]}, d0 + dt.timedelta(days=1): {"근무": [blk("09:00", "18:00")], "헬스": []}}
    rows, empty = measure(span, d0, d0 + dt.timedelta(days=2))
    check("범위: 대상 2일 · 빈 날 1일", (len(rows), empty), (2, 1))
    check("범위: 첫날은 어제가 비어 직접 입력과 같다", (rows[0]["src_empty"]["어제"], rows[0][("이름", "어제")]["total"]), (True, 2))
    check("범위: 둘째 날 이름·어제 = 추가 1 + 블록 1", rows[1][("이름", "어제")]["total"], 2)
    check("범위: 둘째 날 블록·어제 = 추가 1", rows[1][("블록", "어제")]["total"], 1)
    check("범위: 둘째 날 직접 입력 = 이름 2 + 블록 1", rows[1]["manual"], 3)

    check("중앙값: 짝수 개", med([1, 2, 3, 4]), 2.5)

    bad = [c for c in checks if not c[1]]
    for name, ok, got, want in checks:
        print(f"{'OK  ' if ok else 'FAIL'} {name}" + ("" if ok else f" — 나온 값 {got!r}, 기대 {want!r}"))
    print(f"\n자체 검사 {len(checks) - len(bad)}/{len(checks)} 통과")
    if bad:
        sys.exit(1)


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--selftest", action="store_true", help="DB 없이 세는 법만 검사한다")
    ap.add_argument("--from", dest="first", default=DEFAULT_FROM)
    ap.add_argument("--split", default=DEFAULT_SPLIT, help="이 날부터 표본 밖으로 따로 낸다")
    ap.add_argument("--until", default=DEFAULT_UNTIL)
    args = ap.parse_args()
    if args.selftest:
        selftest()
        return
    first, split, last = (dt.date.fromisoformat(x) for x in (args.first, args.split, args.until))
    if not first < split or last < first:
        die("범위가 이상하다: --from < --split, --from <= --until 이어야 한다")
    days, stat = fetch(first - dt.timedelta(days=7), last)
    report(days, stat, first, split, last)


if __name__ == "__main__":
    main()
