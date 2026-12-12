#!/usr/bin/env python3
"""경쟁 앱 리뷰 CSV에서 키워드군별 빈도를 센다.

실행:
  python3 docs/research/scripts/review_keywords.py docs/research/raw            # 집계표
  python3 docs/research/scripts/review_keywords.py docs/research/raw dump 직장인 yeolpumta 40
      # 그 키워드군에 걸린 리뷰 원문을 공감 수 많은 순으로 출력 (인용 고르기·오탐 확인용)

한 리뷰가 한 키워드군에 여러 번 걸려도 1건으로 센다.
"""
import csv
import glob
import os
import re
import sys
from collections import Counter, defaultdict

# 지시된 키워드 그대로. '3일'은 '13일'·'23일' 같은 날짜에 걸리지 않게 앞 숫자를 막는다.
GROUPS = {
    '직장인': ['직장인', '회사', '근무', '출근', '퇴근', '야근'],
    '작심삼일·귀찮음': [r'(?<![0-9])3일', r'작심\s?삼일', '귀찮', r'매일\s?입력'],
    '공유': ['공유', '스토리', '인스타'],
    '광고·유료': ['광고', '유료'],
}
ORDER = ['yeolpumta', 'dottimer', 'plantri', 'timebook', 'tens', 'todomate', 'myroutine']
NAMES = {'yeolpumta': '열품타', 'dottimer': '도트타이머', 'plantri': '플랜트리', 'timebook': '타임북',
         'tens': 'TENS', 'todomate': '투두메이트(보충)', 'myroutine': '마이루틴(보충)'}


def load(raw_dir):
    data = {}
    for path in sorted(glob.glob(os.path.join(raw_dir, 'reviews_*.csv'))):
        key = os.path.basename(path)[len('reviews_'):-len('.csv')]
        with open(path, encoding='utf-8', newline='') as f:
            data[key] = list(csv.DictReader(f))
    return data


def hit(text, patterns):
    return [p for p in patterns if re.search(p, text)]


def table(data):
    for key in ORDER:
        if key not in data:
            continue
        rows = data[key]
        n = len(rows)
        print(f'\n## {NAMES[key]} — n={n}')
        if n == 0:
            continue
        dates = sorted(r['date'] for r in rows if r['date'])
        scores = [int(r['score']) for r in rows if r['score']]
        print(f'기간 {dates[0]} ~ {dates[-1]}, 평균 별점 {sum(scores) / len(scores):.2f}, '
              f'2025년 이후 {sum(1 for d in dates if d >= "2025-01-01")}건, '
              f'글자 수 중앙값 {sorted(len(r["text"]) for r in rows)[n // 2]}')
        for g, pats in GROUPS.items():
            matched = [(r, hit(r['text'], pats)) for r in rows]
            matched = [(r, h) for r, h in matched if h]
            per_kw = Counter()
            for _, h in matched:
                for p in h:
                    per_kw[p] += 1
            ms = [int(r['score']) for r, _ in matched if r['score']]
            avg = f'{sum(ms) / len(ms):.2f}' if ms else '-'
            low = sum(1 for s in ms if s <= 2)
            print(f'  {g}: {len(matched)}건 ({100 * len(matched) / n:.2f}%), 평균 별점 {avg}, 별 1~2개 {low}건 | '
                  + ', '.join(f'{p}={per_kw[p]}' for p in pats))


def dump(data, group, key, limit):
    rows = data[key]
    pats = GROUPS[group]
    matched = [r for r in rows if hit(r['text'], pats)]
    matched.sort(key=lambda r: (-int(r['thumbs_up'] or 0), r['date']))
    print(f'{NAMES[key]} / {group}: {len(matched)}건 중 {min(limit, len(matched))}건')
    for r in matched[:limit]:
        print(f'[{r["date"]} ★{r["score"]} 공감{r["thumbs_up"]}] {r["text"]}')


if __name__ == '__main__':
    d = load(sys.argv[1])
    if len(sys.argv) > 2 and sys.argv[2] == 'dump':
        dump(d, sys.argv[3], sys.argv[4], int(sys.argv[5]) if len(sys.argv) > 5 else 30)
    else:
        table(d)
