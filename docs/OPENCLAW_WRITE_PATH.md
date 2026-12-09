# 외부 비서(모네) 쓰기 경로 — `openclaw` 스키마

소유자의 개인 비서(모네)가 **소유자 계정의 시간 기록만** 읽고 쓰는 통로다. 앱을 거치지 않고 Postgres에 직접 붙는다. 다른 사용자의 데이터는 읽을 수도 쓸 수도 없게 만드는 것이 이 구조의 전부다.

| 구성 | 상태 | 정의가 있는 곳 |
|---|---|---|
| 읽기 뷰 `openclaw.schedule` / `todos` / `time_records` | 적용됨 (2026-07) | **레포에 없음** |
| 끝난 구간 쓰기 `openclaw.log_time` / `delete_time` | 적용됨 (2026-12-09) | **레포에 없음** — 모네 워크스페이스 `noting/deploy/2026-12-08_openclaw_write_path*.sql` |
| 진행 중 타이머 `openclaw.start_timer` / `stop_timer` | **아직 적용 안 됨** (이슈 #40) | [`supabase/openclaw_timer.sql`](../supabase/openclaw_timer.sql) |

> 위 두 줄의 "적용됨"은 소유자가 알려준 내용이다. 이 문서를 쓰면서 DB에 접속해 확인하지는 않았다.

---

## 1. 권한 구조

- 비서는 `openclaw_ro`라는 전용 역할로 접속한다. 이 역할은 `public` 테이블에 **아무 권한이 없다.** `openclaw` 스키마의 뷰를 읽고, 허락된 함수를 실행하는 것만 된다.
- 쓰기 함수는 `SECURITY DEFINER`다. 함수가 테이블 주인 권한으로 대신 써 주므로 비서에게 테이블 쓰기 권한을 줄 필요가 없다.
- 함수에는 **`user_id` 인자가 없다.** 소유자 uuid는 `openclaw._owner_uid()` 안에 값으로 박혀 있고, 모든 조회·쓰기 조건에 `user_id = openclaw._owner_uid()`가 들어간다. 그래서 다른 사용자의 행을 고를 방법이 없다.
- `service_role` 키는 쓰지 않는다. 다른 사용자도 쓰는 DB라서 전체 권한 키를 밖에 두지 않는다.

## 2. 기존 경로 — `log_time` / `delete_time` (2026-12-09 적용분)

SQL 원본이 레포에 없어서 현재 구조를 여기에 적어 둔다. 원본을 레포로 옮길지는 소유자가 정한다(레포가 공개라서 임의로 옮기지 않았다).

```sql
openclaw._owner_uid() returns uuid
openclaw.log_time(p_date date, p_start text, p_end text, p_task text) returns bigint   -- 새 time_record id
openclaw.delete_time(p_record_id bigint, p_drop_empty_todo boolean default false) returns boolean
```

- **`_owner_uid()`** — 적용할 때 소유자 이메일로 `auth.users`를 한 번 조회해서, 그 uuid를 함수 본문에 값으로 써 넣는다. 정확히 한 명이 아니면 적용이 실패한다.
- **`log_time`** — 끝난 구간 하나를 기록한다.
  - 시각은 `HH:MM`(00:00~23:59, 0 채움)만 받는다. `p_end <= p_start`면 거부한다. 자정을 넘긴 구간은 호출하는 쪽(모네의 `time_write.py`)이 앱과 같은 규칙으로 날짜별로 나눠서 두 번 부른다.
  - 같은 날짜에 이름이 완전히 같은 소유자 할 일이 있으면 거기에 붙인다(여럿이면 `order_index`, `id`가 가장 작은 것). 없으면 앱 `createTodo`와 같은 값으로 새로 만든다(`done=0`, `created_at`=epoch ms, `order_index`=그날 최댓값+1).
- **`delete_time`** — 소유자의 기록 한 건을 지운다. 소유자 것이 아니거나 없으면 `false`. `p_drop_empty_todo=true`면 기록이 하나도 안 남은 그 할 일도 지운다. **열려 있는 타이머를 취소할 때도 이걸 쓴다.**
- 권한: 두 함수 모두 `public`, `anon`, `authenticated`에서 EXECUTE를 회수하고 `openclaw_ro`에만 준다.
- 읽기 뷰: 비서 쪽 코드가 쓰는 열은 `openclaw.schedule(record_id, date, task, task_done, session_start, session_end)`다. 뷰 정의 자체는 레포에 없어 이 이상은 확인하지 못했다.

## 3. 앱은 진행 중 타이머를 어떻게 저장하나

`lib/screens/todo_screen.dart`와 `lib/services/supabase_service.dart`를 읽고 확인한 내용이다.

| 항목 | 내용 |
|---|---|
| 테이블 | `public.noting_time_records` (타이머 전용 테이블·상태 열은 없다) |
| 진행 중 표시 | **`end_time`이 `NULL`인 행** |
| 만드는 곳 | ▶ → `_startTimer` → `SupabaseService.createTimeRecord(todoId, 'HH:MM')` → `{user_id, todo_id, start_time, end_time: null}` 한 행 |
| 시작 시각 | 기기 시각 `TimeOfDay.now()`를 분 단위 `HH:MM`(0 채움)로 저장. 초·날짜·시간대는 없다 |
| 날짜 | 기록에는 없다. 부모 할 일 `noting_todos.date`(`'YYYY-MM-DD'` 문자열)를 따른다 |
| 끝낼 때 | ⏹ → `_stopTimer` → `finishTimeRecord(id, 'HH:MM')`로 `end_time`만 채운다 |
| 재시작 후 복원 | `_load()`가 **오늘 날짜** 할 일의 기록을 읽어, 할 일마다 `end_time`이 `NULL`인 첫 기록을 진행 중으로 올린다 |

끝낼 때 규칙(`_stopTimer`, `_crossesMidnight`, `_splitAtMidnight`):

1. 끝이 `00:00`이고 시작이 `00:00`이 아니면 → 그날 `23:59`로 닫는다 (#38).
2. 끝이 시작보다 이르면 자정을 넘긴 것 → 그날 `시작~23:59`로 닫고, **다음날 같은 이름의 미완료 할 일**(없으면 새로 만든다)에 `00:00~끝`을 추가한다 (#35).
3. 그 밖에는 그대로 닫는다. 시작한 분에 바로 멈추면 길이 0인 기록이 남는다.

끝을 `24:00`이 아니라 `23:59`로 두는 이유는 앱의 시각 선택기가 0~23시만 받아서 `24:00`인 기록을 수정하려 하면 앱이 죽기 때문이다.

알아둘 점:

- **복원은 앱이 시작될 때 한 번뿐이다.** `_load()`는 화면이 만들어질 때만 돌고, 앱이 켜진 동안에는 DB를 다시 확인하지 않는다(→ 7절).
- **오늘 날짜만 복원한다.** 타이머를 켠 채 자정을 넘기고 앱이 다시 시작되면, 어제 할 일에 달린 열린 기록은 진행 중으로 올라오지 않는다. 기록 목록에 `23:10 ~ 진행 중`으로만 보인다.
- 한 할 일에 열린 기록은 하나라고 가정한다. 서로 다른 할 일의 타이머는 동시에 돌 수 있다.
- 복원된 타이머의 뱃지는 `14:00~ 진행중`이다. 앱에서 직접 시작했을 때의 `+12분` 같은 경과 표시는 나오지 않는다(경과 시간은 메모리에만 있다).
- 플래너는 열린 기록을 **시작부터 60분짜리 칸**으로 그린다(`planner_screen.dart`).
- ▶는 오늘이 아닌 날짜 화면에서도 눌린다. 그 경우 기록은 그 날짜 할 일에 달리고 시각은 누른 순간의 시각이다.

## 4. `start_timer` / `stop_timer`

```sql
openclaw.start_timer(p_task text, p_start text default null) returns bigint
openclaw.stop_timer(p_task text default null, p_end text default null, p_record_id bigint default null)
  returns table (record_id bigint, date text, session_start text, session_end text, task text)
```

```sql
select openclaw.start_timer('헬스');                       -- 지금 시작 → 기록 id
select openclaw.start_timer('헬스', '14:05');              -- 오늘 14:05부터였던 걸로 시작
select * from openclaw.stop_timer();                       -- 열린 타이머가 하나뿐일 때 지금 끝
select * from openclaw.stop_timer('헬스');                 -- 그 이름 타이머를 지금 끝
select * from openclaw.stop_timer('헬스', '15:30');        -- 15:30에 끝난 걸로
select * from openclaw.stop_timer(p_record_id => 123);     -- 기록 id로 지정
select openclaw.delete_time(123, true);                    -- 잘못 시작한 타이머 취소(기존 함수)
```

"지금"과 "오늘"은 **한국 시간(Asia/Seoul)**이다. 앱은 기기 시각을 쓰고 DB 서버는 UTC라서 함수 안에서 한국 시간으로 고정했다.

### `start_timer`

- **오늘 날짜**의 같은 이름 할 일에 열린 기록을 만든다. 미완료 할 일을 먼저 고르고, 완료된 것뿐이면 거기에 붙인다. 없으면 `log_time`과 같은 값으로 새로 만든다.
- `p_start`는 지금보다 늦을 수 없다. 앱이 오늘 날짜의 열린 기록만 복원하기 때문에 "어제 23:50부터"는 타이머로 표현할 수 없다. 그럴 때는 `log_time`으로 어제 `23:50~23:59`를 넣고 `start_timer(…, '00:00')`으로 시작한다.
- 같은 이름의 타이머가 오늘이나 어제 날짜에 이미 열려 있으면 거부한다. 어제까지 보는 이유는, 자정을 넘겨 아직 돌고 있는 타이머를 두고 새로 시작하면 어제 것이 끝없는 기록으로 남기 때문이다.
- 다른 이름의 타이머는 동시에 열 수 있다(앱과 같다).

### `stop_timer`

대상 고르기: `p_record_id`가 있으면 그 기록, 없으면 **오늘·어제 날짜 할 일에 달린 열린 기록** 중(`p_task`가 있으면 그 이름인 것 중) 정확히 하나여야 한다. 없거나 여럿이면 거부하고, 여럿일 때는 에러 메시지에 목록을 싣는다. 그보다 오래된 열린 기록은 `p_record_id`로만 닫을 수 있다.

끝 시각은 `p_end`가 없으면 지금이고, 3절의 세 규칙을 그대로 적용한다. 돌려주는 행은 닫힌 기록이며 자정 분할이면 2행이다.

| 상황 (시작 → 끝) | 저장되는 기록 |
|---|---|
| 14:00 → 같은 날 15:30 | 그날 `14:00~15:30` |
| 23:00 → 다음날 01:30 | 그날 `23:00~23:59` + 다음날 `00:00~01:30` |
| 23:10 → 다음날 00:00 | 그날 `23:10~23:59` (다음날 기록 없음) |
| 14:00 → 같은 분 | 그날 `14:00~14:00` (길이 0, 앱과 같다) |

### 앱과 다르게 동작하는 두 경우

앱은 날짜 없이 `HH:MM`만 비교한다. 이 함수는 할 일 날짜를 알기 때문에, 같은 규칙으로 해석한 끝 시각이 말이 안 될 때는 기록하지 않고 거부한다.

1. **24시간 넘게 열려 있던 타이머를 그냥 끝내려 할 때.** 예: 어제 10:00에 시작한 타이머를 오늘 11:00에 끝내면, 앱은 어제 `10:00~11:00`(1시간)으로 저장한다. 실제로는 25시간이 지났고, 대개는 끄는 걸 잊은 경우다. 이 함수는 거부하고 실제로 끝난 시각을 `p_end`로 받는다.
2. **끝 시각이 지금보다 뒤로 해석될 때.** `p_end`가 미래이거나, 기록의 시작 시각이 지금보다 늦게 적혀 있는 경우다(앱에서 시작 시각을 고쳤거나, 오늘이 아닌 날짜 화면에서 시작한 타이머). 앱이라면 "자정을 넘겼다"고 보고 다음날 기록을 만들어 버린다.

`p_end`는 **시작한 날 기준**으로 해석한다. 시작 시각 이후면 같은 날, 시작보다 이르면 다음날이다. 즉 "시작 뒤 24시간 안에서 그 시각"이다. 그래서 며칠 뒤에 불러도 결과가 같다.

## 5. 적용 · 리허설 · 되돌리기

모두 Supabase 대시보드 → SQL Editor에 파일 내용을 통째로 붙여넣고 Run 한다.

| 파일 | 하는 일 |
|---|---|
| [`supabase/openclaw_timer_DRYRUN.sql`](../supabase/openclaw_timer_DRYRUN.sql) | 적용과 자체 검증을 돌린 뒤 **ROLLBACK**. 아무것도 남지 않는다. 먼저 이걸 돌린다 |
| [`supabase/openclaw_timer.sql`](../supabase/openclaw_timer.sql) | 적용. 자체 검증이 하나라도 실패하면 전부 롤백된다 |
| [`supabase/openclaw_timer_ROLLBACK.sql`](../supabase/openclaw_timer_ROLLBACK.sql) | 타이머 함수 5개만 지운다. 기록된 데이터와 `log_time`/`delete_time`은 그대로 둔다 |

성공하면 에러 없이 끝난다(`SELFTEST OK`는 NOTICE라서 SQL Editor 결과 창에는 안 보일 수 있다). 실패하면 `SELFTEST …`로 시작하는 에러가 뜨고 아무것도 적용되지 않는다. 적용됐는지는 아래로 확인한다.

```sql
select to_regprocedure('openclaw.start_timer(text,text)') is not null as start_ok,
       to_regprocedure('openclaw.stop_timer(text,text,bigint)') is not null as stop_ok;
```

전제는 2절의 기존 경로가 적용돼 있는 것이다(`_owner_uid()`와 `openclaw_ro`가 없으면 맨 앞에서 멈춘다).

`DRYRUN`은 적용 파일에서 머리말과 마지막 줄(`commit;` → `rollback;`)만 다른 사본이다. 적용 파일을 고치면 사본도 다시 만들어야 하고, 둘이 어긋나면 로컬 검증의 첫 항목이 실패한다.

## 6. 검증

### 6.1 SQL 파일 안의 자체 검증 (프로덕션에서 도는 것)

적용 트랜잭션 안에서 돈다. `DRYRUN`으로 돌리면 "트랜잭션 롤백으로 검증"이 된다.

- 시각을 인자로 받는 내부 함수에 **2000-01-01~04**의 시각을 넣어 돌린다. 실제 기록과 날짜가 겹치지 않고, 자정 넘김을 실제로 기다리지 않고 확인할 수 있다.
- 확인하는 것: 시작 기록의 모양, 중복 시작 거부, 같은 날 종료, `p_end` 종료, 자정 분할(#35), 자정 정각(#38), 다음날 미완료 할 일 재사용, 24시간 초과 거부, 미래 시각 거부, 대상 고르기, 어제 열린 타이머가 있을 때 시작 거부, 실제 시계로 시작→종료, 권한(`openclaw_ro`는 두 함수만).
- **데이터에 하는 일:** 소유자 계정에 `zz-monet-timer-test…`라는 할 일과 기록을 만들었다가 지운다. 전부 같은 트랜잭션 안이라 앱에는 보이지 않는다. 마지막에 두 테이블 전체의 체크섬이 시작 전과 같은지 비교한다.
- 검증이 도는 1초 남짓 사이에 앱에서 기록을 바꾸면 체크섬이 달라져 실패할 수 있다. 그때는 아무것도 적용되지 않으니 다시 돌리면 된다.
- 남는 것은 id 번호가 몇십 개 건너뛰는 것뿐이다(시퀀스는 롤백되지 않는다).

### 6.2 로컬 검증 (프로덕션에서 할 수 없는 것)

[`supabase/tests/openclaw_timer_local.mjs`](../supabase/tests/openclaw_timer_local.mjs)가 메모리 Postgres(PGlite)에 레포의 `supabase_schema.sql`을 그대로 올리고 위 세 파일을 돌린다. 실행 방법은 파일 맨 위에 있다.

- 리허설은 아무것도 남기지 않고, 자체 검증이 실패하면 적용이 통째로 롤백된다.
- `openclaw_ro`로는 두 함수만 부를 수 있고, 내부 함수 호출과 테이블 직접 읽기·쓰기는 거부된다. `anon`, `authenticated`는 두 함수도 못 부른다.
- 다른 사용자가 같은 이름의 할 일과 열린 타이머를 갖고 있어도 그 행은 끝까지 그대로다.
- RLS가 걸린 앱 사용자로 조회했을 때, 비서가 시작한 타이머가 앱의 복원 조회에 나오고 앱 방식(`end_time` 갱신)으로 멈춰진다. 반대로 앱이 시작한 타이머를 `stop_timer`로 멈출 수 있다.
- **종료 규칙 대조:** `_stopTimer`의 판정을 그대로 옮긴 코드를 기준 답안으로 두고, 시작·끝 시각 421쌍(경계값 121쌍 + 무작위 300쌍)에 대해 저장된 기록이 같은지 비교한다. "지금 멈춤"과 "`p_end`로 멈춤" 둘 다.
- 되돌리기는 타이머 함수만 지운다.

2026-12-09 실행 결과: **통과 35 · 실패 0** (PGlite 0.6.2, PostgreSQL 19.0). 테스트가 결함을 잡는지 보려고 SQL을 일부러 고친 사본 6개(자정 정각 규칙 제거, 미완료 조건 제거, 소유자 조건 제거, 내부 함수 권한 개방, 시작 날짜 틀림, 분할 조건 뒤집기)를 돌렸고 모두 실패로 잡혔다.

로컬 검증이 **보지 못한 것**:

- 실제 Supabase(버전·역할 설정이 다르다)에서의 실행. 이건 `DRYRUN`으로 확인한다.
- 동시 호출. PGlite는 접속이 하나라서 잠금(`pg_advisory_xact_lock`)이 실제로 겹치는 상황을 만들지 못했다.
- 실제 앱 화면. 4번 항목은 앱이 보내는 조회를 SQL로 흉내 낸 것이다.

### 6.3 적용한 뒤 실기기에서 볼 것 (아직 안 함)

1. 앱을 완전히 종료한다 → `select openclaw.start_timer('타이머 확인');` → 앱을 연다 → 오늘 목록에 `타이머 확인`이 ⏹ 상태이고 뱃지가 `HH:MM~ 진행중`인지, 상단 알림 배너가 뜨는지.
2. 앱에서 ⏹를 누른다 → 기록이 `HH:MM~HH:MM`으로 닫히는지.
3. 앱에서 ▶로 시작한다 → `select * from openclaw.stop_timer('타이머 확인');` → 앱을 다시 시작했을 때 닫혀 있는지.
4. 정리: `select openclaw.delete_time(<id>, true);`

## 7. 알려진 한계

DB만으로는 못 고치는 것들이다(이번 작업은 앱 코드를 건드리지 않는다).

- **앱이 켜져 있는 동안에는 비서가 한 일이 화면에 반영되지 않는다.** 앱은 시작할 때만 진행 중 타이머를 읽는다.
  - 비서가 시작한 타이머: 앱을 다시 시작해야 ⏹로 보인다. 그 전에 앱에서 같은 할 일의 ▶를 누르면 열린 기록이 둘이 된다.
  - 비서가 멈춘 타이머: 앱은 여전히 진행 중으로 알고 있다. 그 상태에서 ⏹를 누르면 앱이 **끝 시각을 다시 덮어쓴다.** 비서가 자정 분할까지 해 둔 경우에는 다음날 기록이 한 번 더 생길 수 있다.
  - 해결하려면 앱이 화면으로 돌아올 때 열린 기록을 다시 읽어야 한다(앱 변경이라 별도 작업).
- **한국 시간 고정.** 폰이 다른 시간대에 있으면 앱이 쓰는 시각과 어긋난다.
- **오늘이 아닌 날짜 화면에서 시작한 타이머.** 지난 날짜 것은 `p_end`를 줘야 닫히고(그제 이전 날짜면 `p_record_id`도 필요하다), 앞날 날짜 것은 이 함수로 닫을 수 없다(앱에서 멈추거나 `delete_time`으로 지운다).
- **앱과 비서가 같은 순간에 같은 타이머를 멈추는 경우.** 앱의 갱신에는 "아직 열려 있을 때만"이라는 조건이 없어서 나중에 쓴 쪽이 이긴다.
- 겹치는 구간을 막지 않는다. `log_time`과 마찬가지로 겹침 확인은 호출하는 쪽이 한다.
- 비서 쪽 스크립트(`time_write.py`)에는 아직 시작·종료 명령이 없다. 레포 밖이라 이번 작업에 포함하지 않았다.
