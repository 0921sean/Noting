#!/usr/bin/env python3
"""하루치 할 일 + 시간 기록을 JSON으로 내보낸다 (읽기 전용).

scripts/render_daily.sh 가 부른다. 직접 쓸 일은 거의 없다.

    render_daily_fetch.py 2026-12-13 build/render_daily/2026-12-13.json

읽는 곳은 `openclaw` 스키마의 뷰 두 개(`todos`, `time_records`)뿐이다.
이 뷰들은 DB에서 이미 소유자 한 명의 행으로 걸러져 있고, 접속 역할(openclaw_ro)은
원본 테이블을 읽을 권한이 없다. 그래서 이 스크립트에는 사용자를 고르는 인자가 없다 —
다른 사용자의 데이터를 달라고 할 방법 자체가 없게 둔다. (docs/OPENCLAW_WRITE_PATH.md 1절)

접속 주소는 레포에 두지 않는다. 환경변수 NOTING_PG_URL, 없으면
NOTING_ENV_FILE(기본 ~/.openclaw/workspace/.noting.env)의 `NOTING_PG_URL=` 줄에서 읽는다.
"""
import json
import os
import re
import sys
from datetime import date

DEFAULT_ENV_FILE = "~/.openclaw/workspace/.noting.env"


def die(msg):
    sys.exit(f"[render_daily_fetch] {msg}")


def load_url():
    url = os.environ.get("NOTING_PG_URL", "").strip()
    if url:
        return url
    path = os.path.expanduser(os.environ.get("NOTING_ENV_FILE", DEFAULT_ENV_FILE))
    if not os.path.exists(path):
        die(f"접속 정보가 없다: NOTING_PG_URL 환경변수도 없고 {path} 파일도 없다")
    with open(path, encoding="utf-8") as f:
        for line in f:
            line = line.strip()
            if line.startswith("NOTING_PG_URL=") and len(line) > len("NOTING_PG_URL="):
                return line.split("=", 1)[1].strip().strip("'\"")
    die(f"{path} 에 NOTING_PG_URL 줄이 없다")


def main():
    if len(sys.argv) != 3:
        die("사용법: render_daily_fetch.py YYYY-MM-DD 출력.json")
    day, out_path = sys.argv[1], sys.argv[2]
    if not re.fullmatch(r"\d{4}-\d{2}-\d{2}", day):
        die(f"날짜 형식이 YYYY-MM-DD가 아니다: {day}")
    try:
        date.fromisoformat(day)
    except ValueError:
        die(f"없는 날짜다: {day}")

    try:
        import psycopg
    except ImportError:
        die("psycopg가 없다. 이 맥에서는 /usr/bin/python3 에 설치돼 있다 "
            "(render_daily.sh 는 그 인터프리터를 먼저 찾는다)")

    with psycopg.connect(load_url(), connect_timeout=20) as conn:
        # 읽기만 한다는 것을 DB에도 알린다 — 실수로 쓰는 문장이 들어가도 거부된다.
        conn.read_only = True
        cur = conn.cursor()
        # 앱의 목록 순서와 같게: order_index → created_at (supabase_service.dart readAllTodos).
        # id는 둘 다 같을 때 결과가 실행마다 달라지지 않게 하는 마지막 기준.
        cur.execute(
            "select id, text, date, done, created_at, order_index, start_time, end_time "
            "from openclaw.todos where date = %s "
            "order by order_index asc, created_at asc, id asc",
            (day,),
        )
        cols = [c.name for c in cur.description]
        todos = [dict(zip(cols, row)) for row in cur.fetchall()]

        records = []
        if todos:
            cur.execute(
                "select id, todo_id, start_time, end_time "
                "from openclaw.time_records where todo_id = any(%s) "
                "order by todo_id asc, start_time asc, id asc",
                ([t["id"] for t in todos],),
            )
            cols = [c.name for c in cur.description]
            records = [dict(zip(cols, row)) for row in cur.fetchall()]

    os.makedirs(os.path.dirname(os.path.abspath(out_path)), exist_ok=True)
    with open(out_path, "w", encoding="utf-8") as f:
        json.dump({"date": day, "todos": todos, "time_records": records},
                  f, ensure_ascii=False, indent=1)
    print(f"[render_daily_fetch] {day}: 할 일 {len(todos)}개, 시간 기록 {len(records)}건")


if __name__ == "__main__":
    main()
