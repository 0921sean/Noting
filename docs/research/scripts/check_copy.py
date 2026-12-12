#!/usr/bin/env python3
"""포지셔닝 시안 문구 검사 — 글자 수 제한과 학생 말 금지어.

    python3 docs/research/scripts/check_copy.py

docs/research/2026-12-12_positioning.md의 ```text 블록(스토어 문구)과 `제목 후보`,
그리고 시안 브랜치의 온보딩 문구를 읽는다. 하나라도 어기면 종료 코드 1.
"""
import re
import subprocess
import sys
from pathlib import Path

DOC = Path(__file__).resolve().parents[1] / '2026-12-12_positioning.md'
LIMIT_TITLE, LIMIT_SHORT, LIMIT_LONG = 30, 80, 4000  # Google Play 등록정보 제한
BANNED = ['순공', '과목', '수험', '시험', '학교', '학원', '스터디', '열공', '인강',
          '교시', '등교', '성적', '공부', '수업', '학생', '내신', '수능', '모의고사']
PROTO_BRANCHES = ['design/target-a-prototypes', 'origin/design/target-a-prototypes']
PROTO_FILE = 'lib/screens/onboarding_screen.dart'


def main():
    text = DOC.read_text(encoding='utf-8')
    ok = True
    rows = []
    sections = re.split(r'^### 방향 ', text, flags=re.M)[1:]
    for sec in sections:
        name = sec.split('\n', 1)[0].split('—')[0].strip()
        body = sec.split('\n## ', 1)[0]
        title = re.search(r'제목 후보: `([^`]+)`', body)
        if title:
            n = len(title.group(1))
            rows.append((name, '제목', n, LIMIT_TITLE))
        for block in re.findall(r'```text\n(.*?)\n```', body, flags=re.S):
            kind = '짧은 설명' if '\n' not in block else '긴 설명'
            if kind == '짧은 설명':
                kind += ' (기호 없음)' if '▶' not in block else ' (▶)'
            rows.append((name, kind, len(block), LIMIT_SHORT if kind.startswith('짧은') else LIMIT_LONG))
            for w in BANNED:
                if w in block:
                    ok = False
                    print(f'금지어 "{w}" — 방향 {name} {kind}')

    print('| 방향 | 종류 | 글자 수 | 제한 |')
    print('|---|---|---|---|')
    for name, kind, n, lim in rows:
        mark = '' if n <= lim else ' ❌'
        ok = ok and n <= lim
        print(f'| {name} | {kind} | {n}{mark} | {lim} |')

    # 시안 브랜치의 온보딩 문구 (브랜치가 없으면 건너뛴다)
    src = None
    for br in PROTO_BRANCHES:
        r = subprocess.run(['git', 'show', f'{br}:{PROTO_FILE}'], capture_output=True, text=True)
        if r.returncode == 0:
            src = r.stdout
            break
    if src is None:
        print('\n시안 브랜치를 찾지 못해 온보딩 문구 검사는 건너뜀')
    else:
        strings = re.findall(r"(?:title|description|highlight): '([^']*)'", src)
        hits = [(w, s) for s in strings for w in BANNED if w in s]
        print(f'\n온보딩 문구 {len(strings)}개 검사, 금지어 {len(hits)}건')
        for w, s in hits:
            ok = False
            print(f'금지어 "{w}" — {s}')

    print('\n결과:', '통과' if ok else '실패')
    sys.exit(0 if ok else 1)


if __name__ == '__main__':
    main()
