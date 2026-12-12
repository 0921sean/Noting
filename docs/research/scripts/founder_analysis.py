#!/usr/bin/env python3
"""창업자 시간 기록(날짜·할 일 이름·시간 CSV)의 이탈·반복 패턴을 집계한다.

실행:
  python3 docs/research/scripts/founder_analysis.py <time-history.csv> \
      docs/research/raw/founder_categories.json

- CSV 열: date(YYYY-MM-DD), task, hours. 한 줄 = 그날 그 이름으로 기록된 시간 합계.
- 범주 키워드 파일은 회사명·커뮤니티명이 들어 있어 레포에 올리지 않는다(gitignore).
  이 스크립트와 출력에는 범주 이름과 숫자만 나온다 — 할 일 이름 원문은 출력하지 않는다.
"""
import csv
import datetime as dt
import json
import statistics as st
import sys
from collections import Counter, defaultdict

WD = ['월', '화', '수', '목', '금', '토', '일']
WORK = '근무(회사)'
GYM = '운동(헬스)'


def load(csv_path, cat_path):
    rules = json.load(open(cat_path, encoding='utf-8'))['rules']

    def categorize(name):
        for cat, keys in rules:
            if any(k in name for k in keys):
                return cat
        return '기타 생활'

    rows = []
    for r in csv.DictReader(open(csv_path, encoding='utf-8')):
        rows.append({
            'date': dt.date.fromisoformat(r['date']),
            'task': r['task'].strip(),
            'hours': float(r['hours']),
            'cat': categorize(r['task']),
        })
    return rows


def pct(a, b):
    return f'{(100 * a / b):.1f}%' if b else '-'


def main():
    csv_path, cat_path = sys.argv[1], sys.argv[2]
    until = dt.date.fromisoformat(sys.argv[3]) if len(sys.argv) > 3 else None
    rows = load(csv_path, cat_path)
    if until:
        rows = [r for r in rows if r['date'] <= until]

    first = min(r['date'] for r in rows)
    last = max(r['date'] for r in rows)
    span = (last - first).days + 1
    all_days = [first + dt.timedelta(days=i) for i in range(span)]

    by_day = defaultdict(list)
    for r in rows:
        by_day[r['date']].append(r)
    total = {d: sum(x['hours'] for x in by_day[d]) for d in all_days}
    work = {d: sum(x['hours'] for x in by_day[d] if x['cat'] == WORK) for d in all_days}
    recorded = [d for d in all_days if total[d] > 0]
    gaps = [d for d in all_days if total[d] == 0]

    print('# 1. 범위')
    print(f'기간 {first} ~ {last} = {span}일, 기록한 날 {len(recorded)}일({pct(len(recorded), span)}), 공백 {len(gaps)}일')
    print(f'행(날짜×이름) {len(rows)}개, 이름 종류 {len(set(r["task"] for r in rows))}종')
    rec_hours = [total[d] for d in recorded]
    print(f'기록한 날 평균 {st.mean(rec_hours):.2f}h, 중앙값 {st.median(rec_hours):.2f}h, 2h 이상 {sum(1 for h in rec_hours if h >= 2)}일')
    print(f'기록한 날의 하루 이름 수: 평균 {len(rows) / len(recorded):.2f}, 중앙값 {st.median([len(by_day[d]) for d in recorded])}')

    print('\n# 2. 월별')
    months = sorted({(d.year, d.month) for d in all_days})
    for y, m in months:
        ds = [d for d in all_days if (d.year, d.month) == (y, m)]
        rec = [d for d in ds if total[d] > 0]
        wk = [d for d in ds if work[d] > 0]
        print(f'{y}-{m:02d}: 달력 {len(ds)}일, 기록 {len(rec)}일, 총 {sum(total[d] for d in ds):.0f}h, '
              f'근무 기록일 {len(wk)}일, 근무 {sum(work[d] for d in ds):.0f}h')

    # 근무가 처음 기록된 날 이후를 "직장인 구간"으로 본다.
    work_days = [d for d in all_days if work[d] > 0]
    emp_start = work_days[0] if work_days else None
    print(f'\n근무 첫 기록일: {emp_start} (이후 {(last - emp_start).days + 1}일)')

    print('\n# 3. 공백일 (기록 0)')
    for d in gaps:
        prev = d - dt.timedelta(days=1)
        # 직전 연속 기록 일수
        run = 0
        p = prev
        while p >= first and total[p] > 0:
            run += 1
            p -= dt.timedelta(days=1)
        # 공백 길이(연속 공백의 첫날만 길이 표시)
        prev_h = total.get(prev, 0)
        prev_w = work.get(prev, 0)
        print(f'{d} ({WD[d.weekday()]}) 직전 연속기록 {run}일, 전날 총 {prev_h:.1f}h / 근무 {prev_w:.1f}h')
    gap_wd = Counter(WD[d.weekday()] for d in gaps)
    print('공백 요일 분포:', {w: gap_wd.get(w, 0) for w in WD})
    # 연속 공백 묶음
    blocks = []
    for d in gaps:
        if blocks and (d - blocks[-1][-1]).days == 1:
            blocks[-1].append(d)
        else:
            blocks.append([d])
    print('공백 묶음(시작일, 길이):', [(str(b[0]), len(b)) for b in blocks])

    print('\n# 4. 연속 기록(streak)')
    streaks = []
    cur = 0
    for d in all_days:
        if total[d] > 0:
            cur += 1
        else:
            if cur:
                streaks.append(cur)
            cur = 0
    if cur:
        streaks.append(cur)
    print(f'연속 기록 구간 {len(streaks)}개: {streaks}')
    print(f'최장 {max(streaks)}일, 중앙값 {st.median(streaks)}일')

    print('\n# 5. 급감일 — 그날 기록이 직전 7개 기록일 중앙값의 절반 미만')
    dips = []
    for i, d in enumerate(recorded):
        if i < 7:
            continue
        base = st.median(total[x] for x in recorded[i - 7:i])
        if total[d] < base * 0.5:
            dips.append((d, total[d], base))
    print(f'급감일 {len(dips)}일 / 판정 대상 {len(recorded) - 7}일 ({pct(len(dips), len(recorded) - 7)})')
    dip_wd = Counter(WD[d.weekday()] for d, _, _ in dips)
    rec_wd = Counter(WD[d.weekday()] for d in recorded[7:])
    print('요일별 급감일/기록일:', {w: f'{dip_wd.get(w, 0)}/{rec_wd.get(w, 0)}' for w in WD})
    wkend = sum(1 for d, _, _ in dips if d.weekday() >= 5)
    print(f'주말 급감 {wkend}일({pct(wkend, len(dips))}), 평일 {len(dips) - wkend}일')
    # 전날 근무시간과의 관계
    dipset = {d for d, _, _ in dips}
    buckets = [('전날 근무 0h', lambda w: w == 0), ('0<근무<9h', lambda w: 0 < w < 9),
               ('9~11h', lambda w: 9 <= w < 11), ('11h 이상', lambda w: w >= 11)]
    for label, f in buckets:
        days = [d for d in recorded[7:] if f(work.get(d - dt.timedelta(days=1), 0))]
        n = sum(1 for d in days if d in dipset)
        print(f'  {label}: 급감 {n}/{len(days)} ({pct(n, len(days))})')
    # 급감일 당일의 근무 여부
    n_nowork = sum(1 for d, _, _ in dips if work[d] == 0)
    print(f'급감일 중 당일 근무 기록이 없는 날 {n_nowork}/{len(dips)}')
    if emp_start:
        emp_rec = [d for d in recorded[7:] if d >= emp_start]
        emp_dips = [d for d in emp_rec if d in dipset]
        print(f'직장인 구간만: 급감 {len(emp_dips)}/{len(emp_rec)} ({pct(len(emp_dips), len(emp_rec))}), '
              f'그중 근무 없는 날 {sum(1 for d in emp_dips if work[d] == 0)}일, '
              f'주말 {sum(1 for d in emp_dips if d.weekday() >= 5)}일')

    print('\n# 6. 요일별 평균 기록 시간(기록한 날)')
    for i, w in enumerate(WD):
        ds = [d for d in recorded if d.weekday() == i]
        allw = [d for d in all_days if d.weekday() == i]
        print(f'{w}: 기록 {len(ds)}/{len(allw)}일, 평균 {st.mean(total[d] for d in ds):.1f}h, 근무 평균 {st.mean(work[d] for d in ds):.1f}h')

    print('\n# 7. 범주별 비중')
    cat_h = Counter()
    cat_rows = Counter()
    cat_days = defaultdict(set)
    cat_names = defaultdict(set)
    for r in rows:
        cat_h[r['cat']] += r['hours']
        cat_rows[r['cat']] += 1
        cat_days[r['cat']].add(r['date'])
        cat_names[r['cat']].add(r['task'])
    tot_h = sum(cat_h.values())
    for c, h in cat_h.most_common():
        print(f'{c}: {h:.0f}h ({pct(h, tot_h)}), 행 {cat_rows[c]}개({pct(cat_rows[c], len(rows))}), '
              f'{len(cat_days[c])}일, 이름 {len(cat_names[c])}종')
    if emp_start:
        e_rows = [r for r in rows if r['date'] >= emp_start]
        e_tot = sum(r['hours'] for r in e_rows)
        e_work = sum(r['hours'] for r in e_rows if r['cat'] == WORK)
        e_gym = sum(r['hours'] for r in e_rows if r['cat'] == GYM)
        wd_work = [work[d] for d in all_days if d >= emp_start and work[d] > 0]
        print(f'직장인 구간({emp_start}~): 총 {e_tot:.0f}h 중 근무 {e_work:.0f}h({pct(e_work, e_tot)}), 헬스 {e_gym:.0f}h({pct(e_gym, e_tot)})')
        print(f'  근무한 날 {len(wd_work)}일, 근무 평균 {st.mean(wd_work):.1f}h, 중앙값 {st.median(wd_work):.1f}h, '
              f'최소 {min(wd_work):.1f}h, 최대 {max(wd_work):.1f}h, 9h 이상 {sum(1 for h in wd_work if h >= 9)}일, 11h 이상 {sum(1 for h in wd_work if h >= 11)}일')
        after = [total[d] - work[d] for d in all_days if d >= emp_start and work[d] > 0]
        print(f'  근무한 날의 근무 외 기록: 평균 {st.mean(after):.1f}h, 중앙값 {st.median(after):.1f}h, 0h인 날 {sum(1 for h in after if h == 0)}일')

    print('\n# 8. 같은 이름의 반복')
    name_days = defaultdict(set)
    for r in rows:
        name_days[r['task']].add(r['date'])
    n_names = len(name_days)
    repeat_rows = len(rows) - n_names
    print(f'전체 행 {len(rows)} 중 "전에 쓴 적 있는 이름"이 다시 나온 행 {repeat_rows}개 ({pct(repeat_rows, len(rows))})')
    once = sum(1 for n, ds in name_days.items() if len(ds) == 1)
    print(f'이름 {n_names}종 중 딱 하루만 나온 이름 {once}종({pct(once, n_names)}), 10일 이상 나온 이름 {sum(1 for ds in name_days.values() if len(ds) >= 10)}종')
    top = sorted(name_days.items(), key=lambda x: -len(x[1]))[:10]
    top_rows = sum(len(ds) for _, ds in top)
    print(f'가장 자주 나온 이름 10종이 차지하는 행 {top_rows}개 ({pct(top_rows, len(rows))}); 각 일수 {[len(ds) for _, ds in top]}')

    def covered(delta_list):
        n = 0
        for r in rows:
            if any((r['date'] - dt.timedelta(days=k)) in name_days[r['task']] for k in delta_list):
                n += 1
        return n

    y = covered([1])
    w = covered([7])
    yw = covered([1, 7])
    last7 = covered(range(1, 8))
    print(f'어제도 같은 이름이 있었던 행: {y} ({pct(y, len(rows))})')
    print(f'7일 전(지난주 같은 요일)에 같은 이름이 있었던 행: {w} ({pct(w, len(rows))})')
    print(f'어제 또는 7일 전: {yw} ({pct(yw, len(rows))})')
    print(f'최근 7일 안에 같은 이름이 있었던 행: {last7} ({pct(last7, len(rows))})')
    # 평일/주말로 나눈 7일 전 일치율
    for label, f in [('평일', lambda d: d.weekday() < 5), ('주말', lambda d: d.weekday() >= 5)]:
        rs = [r for r in rows if f(r['date'])]
        n7 = sum(1 for r in rs if (r['date'] - dt.timedelta(days=7)) in name_days[r['task']])
        n1 = sum(1 for r in rs if (r['date'] - dt.timedelta(days=1)) in name_days[r['task']])
        print(f'  {label}: 행 {len(rs)}개, 어제 일치 {pct(n1, len(rs))}, 7일 전 일치 {pct(n7, len(rs))}')
    if emp_start:
        rs = [r for r in rows if r['date'] >= emp_start + dt.timedelta(days=7)]
        n7 = sum(1 for r in rs if (r['date'] - dt.timedelta(days=7)) in name_days[r['task']])
        n1 = sum(1 for r in rs if (r['date'] - dt.timedelta(days=1)) in name_days[r['task']])
        print(f'  직장인 구간(첫 주 제외): 행 {len(rs)}개, 어제 일치 {pct(n1, len(rs))}, 7일 전 일치 {pct(n7, len(rs))}')

    # 요일별로 "어디서 불러오면 가장 많이 맞나" — 어제 / 7일 전 / 직전의 같은 유형 날(평일↔평일, 주말↔주말)
    def prev_same_type(d):
        p = d - dt.timedelta(days=1)
        while (p.weekday() >= 5) != (d.weekday() >= 5):
            p -= dt.timedelta(days=1)
        return p

    print('\n# 9. 요일별 일치율 (직장인 구간, 첫 주 제외) — 어제 / 7일 전 / 직전 같은 유형 날')
    base = [r for r in rows if emp_start and r['date'] >= emp_start + dt.timedelta(days=7)]
    tot_n = tot1 = tot7 = totp = 0
    for i, wname in enumerate(WD):
        rs = [r for r in base if r['date'].weekday() == i]
        n1 = sum(1 for r in rs if (r['date'] - dt.timedelta(days=1)) in name_days[r['task']])
        n7 = sum(1 for r in rs if (r['date'] - dt.timedelta(days=7)) in name_days[r['task']])
        np_ = sum(1 for r in rs if prev_same_type(r['date']) in name_days[r['task']])
        tot_n += len(rs); tot1 += n1; tot7 += n7; totp += np_
        print(f'{wname}: 행 {len(rs)}개, 어제 {pct(n1, len(rs))}, 7일 전 {pct(n7, len(rs))}, 직전 같은 유형 날 {pct(np_, len(rs))}')
    print(f'합계: 행 {tot_n}개, 어제 {pct(tot1, tot_n)}, 7일 전 {pct(tot7, tot_n)}, 직전 같은 유형 날 {pct(totp, tot_n)}')

    # 불러온 것 중 "그날 실제로는 안 한 것"의 비율 — 템플릿이 틀려서 지워야 하는 양
    def waste(src_of):
        extra = pulled = 0
        for d in sorted({r['date'] for r in base}):
            src = {x['task'] for x in by_day.get(src_of(d), [])}
            cur_names = {x['task'] for x in by_day[d]}
            pulled += len(src)
            extra += len(src - cur_names)
        return extra, pulled

    for label, f in [('어제', lambda d: d - dt.timedelta(days=1)), ('7일 전', lambda d: d - dt.timedelta(days=7)),
                     ('직전 같은 유형 날', prev_same_type)]:
        e, p = waste(f)
        print(f'  {label}에서 통째로 불러왔다면: 불러온 이름 {p}개 중 그날 안 쓴 이름 {e}개 ({pct(e, p)})')

    # 근무 범주가 몇 가지 이름으로 흩어져 있나
    wn = Counter()
    for r in rows:
        if r['cat'] == WORK:
            wn[r['task']] += 1
    print(f'근무 범주의 이름 {len(wn)}종, 이름별 일수(많은 순) {sorted(wn.values(), reverse=True)}')

    # 하루를 통째로 지난주 같은 요일에서 복사했다면 맞았을 비율(이름 집합 기준)
    exact = partial = empty_src = 0
    cand = [d for d in recorded if (d - dt.timedelta(days=7)) >= first]
    for d in cand:
        src = {x['task'] for x in by_day.get(d - dt.timedelta(days=7), [])}
        cur_names = {x['task'] for x in by_day[d]}
        if not src:
            empty_src += 1
        elif src == cur_names:
            exact += 1
        elif src & cur_names:
            partial += 1
    print(f'지난주 같은 요일과 이름 집합 비교(대상 {len(cand)}일): 완전히 같음 {exact}일({pct(exact, len(cand))}), '
          f'일부 겹침 {partial}일({pct(partial, len(cand))}), 전혀 안 겹침 {len(cand) - exact - partial - empty_src}일, 지난주가 공백 {empty_src}일')


if __name__ == '__main__':
    main()
