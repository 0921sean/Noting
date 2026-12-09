-- DRY RUN: 적용 + 자체 검증을 실행한 뒤 ROLLBACK. DB에 아무것도 남지 않는다.
-- (원본: openclaw_timer.sql — 이 파일은 마지막 줄만 rollback 으로 바꾼 사본. 원본을 고치면 같이 다시 만든다)
-- Noting · 외부 비서(모네) 전용 '진행 중 타이머' 쓰기 통로 (소유자 계정 한정) · 이슈 #40
--
-- 전제: 기존 쓰기 경로(openclaw.log_time / delete_time, 2026-12-09 적용)가 이미 있어야 한다.
--       거기서 만든 openclaw._owner_uid() 와 openclaw_ro 역할을 그대로 쓴다(없으면 0번에서 실패).
-- 실행: Supabase 대시보드 → SQL Editor → 이 파일 전체 붙여넣기 → Run (postgres 권한으로 실행됨)
-- 리허설: openclaw_timer_DRYRUN.sql (끝이 ROLLBACK — 아무것도 안 남음)
-- 되돌리기: openclaw_timer_ROLLBACK.sql
-- 설명서: docs/OPENCLAW_WRITE_PATH.md
--
-- 설계
--  * 진행 중 타이머 = public.noting_time_records 에서 end_time 이 NULL 인 행. 앱의 ▶ 가 만드는 행과
--    완전히 같은 모양(user_id, todo_id, start_time='HH:MM', end_time=NULL)으로 넣어야 앱이 재시작할 때
--    "진행 중"으로 복원한다. 앱은 **오늘 날짜** 할 일에 달린 열린 기록만 복원하므로 시작은 오늘 날짜로만 받는다.
--  * 기록엔 날짜·시간대가 없다. 앱은 기기 시각을 쓰는데 서버는 UTC라, 여기서는 Asia/Seoul 로 고정한다.
--  * 끝낼 때 규칙은 앱 _stopTimer 와 같다(todo_screen.dart):
--      - 끝이 00:00 이고 시작이 00:00 이 아니면 그날 23:59 로 닫는다 (#38)
--      - 끝이 시작보다 이르면 자정을 넘긴 것 → 그날 시작~23:59 + 다음날 같은 이름 할 일에 00:00~끝 (#35)
--      - 그 외엔 그대로 닫는다(같은 분에 멈추면 길이 0 기록이 남는 것도 앱과 같다)
--    앱은 날짜를 모르고 HH:MM 만 비교하지만 여기서는 할 일 날짜를 알기 때문에, 위 규칙으로 해석한 끝 시각이
--    미래가 되거나(시작 시각이 미래로 적힌 기록) 24시간 넘게 열려 있던 타이머는 조용히 틀린 기록을 남기는
--    대신 거부한다. 24시간 넘은 건 p_end 로 실제 끝 시각을 주면 닫을 수 있다.
--  * 권한은 기존과 같다. openclaw_ro 에는 start_timer / stop_timer 의 EXECUTE 만 주고, user_id 인자는 없다.
--    시각을 인자로 받는 내부 함수(_timer_start / _timer_stop)는 검증용이라 openclaw_ro 가 직접 부를 수 없다.

begin;

-- 0) 전제 확인
do $$
begin
  if to_regprocedure('openclaw._owner_uid()') is null then
    raise exception '전제 누락: openclaw._owner_uid() 없음 — 기존 쓰기 경로(log_time/delete_time)를 먼저 적용';
  end if;
  if not exists (select 1 from pg_roles where rolname = 'openclaw_ro') then
    raise exception '전제 누락: openclaw_ro 역할 없음';
  end if;
end $$;

-- 1) 지금 시각 (한국 시간, 시간대 없는 timestamp). 앱이 쓰는 기기 시각에 맞춘 것.
create or replace function openclaw._now_kst()
returns timestamp
language sql
set search_path = ''
as $$ select clock_timestamp() at time zone 'Asia/Seoul' $$;

-- 2) 타이머 시작 (내부). p_now 를 인자로 받는 건 자정 넘김 같은 경우를 시각을 바꿔가며 검증하기 위해서다.
--    반환: 새 time_record id (end_time = NULL)
create or replace function openclaw._timer_start(p_task text, p_start text, p_now timestamp)
returns bigint
language plpgsql
set search_path = ''
as $$
declare
  v_uid    uuid      := openclaw._owner_uid();
  v_task   text      := btrim(p_task);
  v_now    timestamp := date_trunc('minute', p_now);
  v_day    text      := to_char(v_now, 'YYYY-MM-DD');
  v_yday   text      := to_char(v_now - interval '1 day', 'YYYY-MM-DD');
  v_nowhm  text      := to_char(v_now, 'HH24:MI');
  v_start  text      := coalesce(p_start, v_nowhm);
  v_open   text;
  v_todo   bigint;
  v_rec    bigint;
begin
  if p_now is null then raise exception 'now 필요'; end if;
  if v_task is null or v_task = '' or length(v_task) > 200 then
    raise exception 'task 이름은 1~200자';
  end if;
  if v_start !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' then
    raise exception '시각은 HH:MM (00:00~23:59): %', v_start;
  end if;
  -- 앱은 오늘 날짜의 열린 기록만 진행 중으로 복원한다. 그래서 어제 시작한 타이머는 표현할 수 없다.
  if v_start::time > v_nowhm::time then
    raise exception '시작(%)이 지금(% %)보다 늦음 — 타이머는 오늘 날짜로만 시작한다. 어제부터였다면 log_time 으로 어제 구간을 넣고 00:00 부터 시작',
      v_start, v_day, v_nowhm;
  end if;

  -- 동시에 두 번 불려도 열린 기록이 둘 생기지 않게 직렬화(앱의 ▶ 연타 고아 기록과 같은 문제)
  perform pg_advisory_xact_lock(hashtext('openclaw.timer'));

  -- 같은 이름 타이머가 이미 열려 있으면 거부. 어제 날짜까지 보는 이유: 자정을 넘겨 아직 돌고 있는
  -- 타이머를 두고 새로 시작하면 어제 것이 끝없는 기록으로 남는다.
  select format('#%s %s %s~', r.id, t.date, r.start_time) into v_open
    from public.noting_time_records r
    join public.noting_todos t on t.id = r.todo_id
   where r.user_id = v_uid and t.user_id = v_uid
     and r.end_time is null
     and t.date in (v_day, v_yday) and t.text = v_task
   order by t.date desc, r.start_time, r.id
   limit 1;
  if v_open is not null then
    raise exception '"%" 타이머가 이미 진행 중: % — 먼저 stop_timer', v_task, v_open;
  end if;

  -- 오늘 같은 이름 할 일에 붙인다(미완료 우선). 없으면 앱 createTodo 와 같은 값으로 만든다.
  select t.id into v_todo
    from public.noting_todos t
   where t.user_id = v_uid and t.date = v_day and t.text = v_task
   order by t.done, t.order_index, t.id
   limit 1;

  if v_todo is null then
    insert into public.noting_todos (user_id, text, date, done, created_at, order_index)
    values (
      v_uid, v_task, v_day, 0,
      (extract(epoch from clock_timestamp()) * 1000)::bigint,
      coalesce((select max(t.order_index) + 1 from public.noting_todos t
                 where t.user_id = v_uid and t.date = v_day), 0)
    )
    returning id into v_todo;
  end if;

  insert into public.noting_time_records (user_id, todo_id, start_time, end_time)
  values (v_uid, v_todo, v_start, null)
  returning id into v_rec;

  return v_rec;
end $$;

-- 3) 타이머 종료 (내부). 대상은 p_record_id 로 직접 고르거나, 없으면 오늘·어제 날짜의 열린 기록 중
--    (p_task 가 있으면 그 이름인 것 중) 정확히 하나여야 한다.
--    반환: 닫힌 기록(자정 분할이면 다음날 기록까지 2행)
create or replace function openclaw._timer_stop(p_task text, p_end text, p_record_id bigint, p_now timestamp)
returns table (record_id bigint, date text, session_start text, session_end text, task text)
language plpgsql
set search_path = ''
as $$
#variable_conflict use_column
declare
  v_uid       uuid      := openclaw._owner_uid();
  v_task      text      := nullif(btrim(p_task), '');
  v_now       timestamp := date_trunc('minute', p_now);
  v_today     text      := to_char(v_now, 'YYYY-MM-DD');
  v_yday      text      := to_char(v_now - interval '1 day', 'YYYY-MM-DD');
  v_end       text      := coalesce(p_end, to_char(v_now, 'HH24:MI'));
  v_n         int;
  v_list      text;
  v_rec       bigint    := p_record_id;
  v_text      text;
  v_day_txt   text;
  v_day       date;
  v_start     text;
  v_close     text;       -- 원래 기록에 쓸 끝 시각
  v_tail      text;       -- 자정 분할일 때 다음날 00:00~v_tail
  v_end_at    timestamp;  -- 위 규칙으로 해석한 '끝난 순간'(날짜 포함)
  v_next_day  text;
  v_next_todo bigint;
  v_next_rec  bigint;
begin
  if p_now is null then raise exception 'now 필요'; end if;
  if v_end !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' then
    raise exception '시각은 HH:MM (00:00~23:59): %', v_end;
  end if;

  perform pg_advisory_xact_lock(hashtext('openclaw.timer'));

  if v_rec is null then
    select count(*), min(r.id),
           string_agg(format('#%s %s %s~ %s', r.id, t.date, r.start_time, t.text), ' / '
                      order by t.date, r.start_time, r.id)
      into v_n, v_rec, v_list
      from public.noting_time_records r
      join public.noting_todos t on t.id = r.todo_id
     where r.user_id = v_uid and t.user_id = v_uid
       and r.end_time is null
       and t.date in (v_today, v_yday)
       and (v_task is null or t.text = v_task);
    if v_n = 0 then
      raise exception '진행 중 타이머 없음(%, 오늘·어제 날짜 기준) — 더 오래된 건 p_record_id 로 지정',
        coalesce('"' || v_task || '"', '전체');
    elsif v_n > 1 then
      raise exception '진행 중 타이머가 %개 — p_task 또는 p_record_id 로 하나만 지정: %', v_n, v_list;
    end if;
  end if;

  select r.start_time, t.text, t.date
    into v_start, v_text, v_day_txt
    from public.noting_time_records r
    join public.noting_todos t on t.id = r.todo_id
   where r.id = v_rec and r.user_id = v_uid and t.user_id = v_uid
     and r.end_time is null
     for update of r;
  if not found then
    raise exception '진행 중 타이머 #% 없음 — 소유자 기록이 아니거나 이미 끝남', v_rec;
  end if;
  if v_task is not null and v_text <> v_task then
    raise exception '#% 는 "%" 타이머 — p_task("%")와 다름', v_rec, v_text, v_task;
  end if;
  if v_start !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' or v_day_txt !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then
    raise exception '기록 #% 의 저장 형식이 예상과 다름(날짜 "%", 시작 "%") — 앱에서 직접 정리', v_rec, v_day_txt, v_start;
  end if;
  v_day := v_day_txt::date;

  -- 앱 _stopTimer 와 같은 규칙
  if v_end = '00:00' and v_start <> '00:00' then
    v_close := '23:59'; v_tail := null;                 -- 자정 정각에 멈춤 → 그날 23:59 (#38)
    v_end_at := (v_day + 1)::timestamp;
  elsif v_end::time < v_start::time then
    v_close := '23:59'; v_tail := v_end;                -- 자정 넘김 → 둘로 나눔 (#35)
    v_end_at := (v_day + 1) + v_end::time;
  else
    v_close := v_end;   v_tail := null;
    v_end_at := v_day + v_end::time;
  end if;

  -- 앱은 날짜를 몰라 못 거르지만 여기서는 거를 수 있는 두 경우
  if v_end_at > v_now then
    raise exception '끝 시각이 지금보다 뒤로 해석됨 — 시작 % %, 끝 %, 지금 % (끝이 시작보다 이르면 다음날로 본다)',
      v_day_txt, v_start, to_char(v_end_at, 'YYYY-MM-DD HH24:MI'), to_char(v_now, 'YYYY-MM-DD HH24:MI');
  end if;
  if p_end is null and v_end_at < v_now then
    raise exception '타이머 #% (% %~)가 24시간 넘게 열려 있음 — 실제로 끝난 시각을 p_end 로 지정(시작 뒤 24시간 안의 시각으로 해석)',
      v_rec, v_day_txt, v_start;
  end if;

  update public.noting_time_records r
     set end_time = v_close
   where r.id = v_rec and r.user_id = v_uid and r.end_time is null;

  if v_tail is not null then
    -- 앱 _todoOnNextDay: 다음날 같은 이름의 미완료 할 일, 없으면 새로 만든다
    v_next_day := to_char(v_day + 1, 'YYYY-MM-DD');
    select t.id into v_next_todo
      from public.noting_todos t
     where t.user_id = v_uid and t.date = v_next_day and t.text = v_text and t.done = 0
     order by t.order_index, t.created_at, t.id
     limit 1;
    if v_next_todo is null then
      insert into public.noting_todos (user_id, text, date, done, created_at, order_index)
      values (
        v_uid, v_text, v_next_day, 0,
        (extract(epoch from clock_timestamp()) * 1000)::bigint,
        coalesce((select max(t.order_index) + 1 from public.noting_todos t
                   where t.user_id = v_uid and t.date = v_next_day), 0)
      )
      returning id into v_next_todo;
    end if;
    insert into public.noting_time_records (user_id, todo_id, start_time, end_time)
    values (v_uid, v_next_todo, '00:00', v_tail)
    returning id into v_next_rec;
  end if;

  return query
    select r.id, t.date, r.start_time, r.end_time, t.text
      from public.noting_time_records r
      join public.noting_todos t on t.id = r.todo_id
     where r.id in (v_rec, v_next_rec)
     order by t.date, r.start_time, r.id;
end $$;

-- 4) 비서가 부르는 함수 2개 (SECURITY DEFINER — 테이블 권한 없이 이 함수로만 쓴다)
--    start_timer('헬스')            지금 시작
--    start_timer('헬스', '14:05')   오늘 14:05 부터였던 걸로 시작(지금보다 늦을 수 없음)
create or replace function openclaw.start_timer(p_task text, p_start text default null)
returns bigint
language sql
security definer
set search_path = ''
as $$ select openclaw._timer_start(p_task, p_start, openclaw._now_kst()) $$;

--    stop_timer()                         열린 타이머가 하나뿐일 때 지금 끝
--    stop_timer('헬스')                   그 이름 타이머를 지금 끝
--    stop_timer('헬스', '15:30')          15:30 에 끝난 걸로(지금보다 늦을 수 없음)
--    stop_timer(p_record_id => 123)       기록 id 로 지정
create or replace function openclaw.stop_timer(
  p_task text default null, p_end text default null, p_record_id bigint default null)
returns table (record_id bigint, date text, session_start text, session_end text, task text)
language sql
security definer
set search_path = ''
as $$ select * from openclaw._timer_stop(p_task, p_end, p_record_id, openclaw._now_kst()) $$;

-- 5) 권한: 기본 PUBLIC EXECUTE 회수 → openclaw_ro 에는 4번의 두 함수만
revoke all on function openclaw._now_kst()                                from public, anon, authenticated;
revoke all on function openclaw._timer_start(text, text, timestamp)        from public, anon, authenticated;
revoke all on function openclaw._timer_stop(text, text, bigint, timestamp) from public, anon, authenticated;
revoke all on function openclaw.start_timer(text, text)                    from public, anon, authenticated;
revoke all on function openclaw.stop_timer(text, text, bigint)             from public, anon, authenticated;
grant execute on function openclaw.start_timer(text, text)        to openclaw_ro;
grant execute on function openclaw.stop_timer(text, text, bigint) to openclaw_ro;

-- 6) 자체 검증 (하나라도 실패하면 예외 → 위 전부 롤백)
--    시각을 2000-01-01~04 로 넣어 돌리므로 실제 기록과 겹치지 않는다. 마지막에 테스트 행을 지우고
--    두 테이블 전체가 시작 전과 같은지 비교한다.
do $$
declare
  c_task constant text := 'zz-monet-timer-test';
  v_uid  uuid := openclaw._owner_uid();
  v_sum0 text;
  v_sum1 text;
  v_id   bigint;
  v_id2  bigint;
  v_todo bigint;
  v_n    int;
  v_txt  text;
begin
  -- 전제: 테스트가 쓰는 날짜·이름이 비어 있어야 한다
  select count(*) into v_n from public.noting_todos t
   where t.user_id = v_uid and (t.date between '2000-01-01' and '2000-01-05' or t.text like c_task || '%');
  if v_n <> 0 then raise exception 'SELFTEST: 테스트용 날짜(2000-01-01~05)나 이름(%)에 기존 할 일이 %개 있음', c_task, v_n; end if;

  select md5(coalesce((select string_agg(t::text, '|' order by t.id) from public.noting_todos t), ''))
      || md5(coalesce((select string_agg(r::text, '|' order by r.id) from public.noting_time_records r), ''))
    into v_sum0;

  -- A. 시작: 앱 createTimeRecord 와 같은 모양(end_time NULL, HH:MM, 오늘 날짜 할 일)
  v_id := openclaw._timer_start(c_task || '-a', null, '2000-01-01 14:00:30');
  select count(*) into v_n
    from public.noting_time_records r join public.noting_todos t on t.id = r.todo_id
   where r.id = v_id and r.user_id = v_uid and r.start_time = '14:00' and r.end_time is null
     and t.user_id = v_uid and t.text = c_task || '-a' and t.date = '2000-01-01' and t.done = 0
     and t.order_index = 0 and t.start_time is null and t.end_time is null;
  if v_n <> 1 then raise exception 'SELFTEST A: 시작 기록 모양이 앱과 다름'; end if;

  -- A. 같은 이름 다시 시작 → 거부
  begin
    perform openclaw._timer_start(c_task || '-a', null, '2000-01-01 14:10');
    raise exception 'SELFTEST A: 이미 진행 중인데 또 시작됨';
  exception when raise_exception then
    if sqlerrm like 'SELFTEST%' then raise; end if;
    if sqlerrm not like '%이미 진행 중%' then raise exception 'SELFTEST A: 다른 이유로 거부됨: %', sqlerrm; end if;
  end;

  -- A. 같은 날 종료 → 그대로 닫힘, 1행 반환
  select count(*), max(session_end) into v_n, v_txt
    from openclaw._timer_stop(c_task || '-a', null, null, '2000-01-01 15:30:59');
  if v_n <> 1 or v_txt <> '15:30' then raise exception 'SELFTEST A: 같은 날 종료 실패(%행, 끝 %)', v_n, v_txt; end if;

  -- A. 두 번째 세션은 같은 할 일에 붙고, p_end 로 지난 시각에 닫을 수 있다
  v_id := openclaw._timer_start(c_task || '-a', '16:00', '2000-01-01 16:05');
  perform openclaw._timer_stop(c_task || '-a', '16:20', null, '2000-01-01 17:00');
  select count(distinct t.id), count(*) into v_n, v_id2
    from public.noting_todos t join public.noting_time_records r on r.todo_id = t.id
   where t.user_id = v_uid and t.text = c_task || '-a';
  if v_n <> 1 or v_id2 <> 2 then raise exception 'SELFTEST A: 두 번째 세션이 같은 할 일에 안 붙음(할 일 %, 기록 %)', v_n, v_id2; end if;
  select r.end_time into v_txt from public.noting_time_records r where r.id = v_id;
  if v_txt <> '16:20' then raise exception 'SELFTEST A: p_end 종료 실패(%)', v_txt; end if;

  -- B. 자정 넘김(#35): 23:00 시작 → 다음날 01:30 종료 = 23:00~23:59 + 다음날 00:00~01:30
  v_id := openclaw._timer_start(c_task || '-b', null, '2000-01-01 23:00');
  select count(*) into v_n from openclaw._timer_stop(c_task || '-b', null, null, '2000-01-02 01:30');
  if v_n <> 2 then raise exception 'SELFTEST B: 자정 분할이 2행을 안 돌려줌(%)', v_n; end if;
  select count(*) into v_n
    from public.noting_time_records r join public.noting_todos t on t.id = r.todo_id
   where t.user_id = v_uid and t.text = c_task || '-b'
     and ((t.date = '2000-01-01' and r.id = v_id and r.start_time = '23:00' and r.end_time = '23:59')
       or (t.date = '2000-01-02' and t.done = 0 and r.start_time = '00:00' and r.end_time = '01:30'));
  if v_n <> 2 then raise exception 'SELFTEST B: 자정 분할 결과가 다름'; end if;

  -- B. 자정 정각(#38): 23:10 시작 → 00:00 종료 = 23:10~23:59, 다음날 기록·할 일 없음.
  --    분할로 생긴 1월 2일 할 일에 그대로 붙는지도 본다(할 일이 또 생기면 안 됨).
  v_id := openclaw._timer_start(c_task || '-b', null, '2000-01-02 23:10');
  select count(*), max(session_end) into v_n, v_txt
    from openclaw._timer_stop(c_task || '-b', null, null, '2000-01-03 00:00');
  if v_n <> 1 or v_txt <> '23:59' then raise exception 'SELFTEST B: 자정 정각 종료가 23:59 가 아님(%행, 끝 %)', v_n, v_txt; end if;
  select count(*) filter (where t.date = '2000-01-02'), count(*) filter (where t.date = '2000-01-03')
    into v_n, v_id2
    from public.noting_todos t where t.user_id = v_uid and t.text = c_task || '-b';
  if v_n <> 1 or v_id2 <> 0 then raise exception 'SELFTEST B: 할 일 개수가 다름(2일 %, 3일 %)', v_n, v_id2; end if;

  -- C. 다음날 같은 이름 할 일이 있으면 미완료인 것에 붙인다(완료된 건 건너뜀 — 앱 _todoOnNextDay)
  insert into public.noting_todos (user_id, text, date, done, created_at, order_index)
  values (v_uid, c_task || '-c', '2000-01-02', 1, 0, 0);
  insert into public.noting_todos (user_id, text, date, done, created_at, order_index)
  values (v_uid, c_task || '-c', '2000-01-02', 0, 0, 1)
  returning id into v_todo;
  perform openclaw._timer_start(c_task || '-c', null, '2000-01-01 22:00');
  perform openclaw._timer_stop(c_task || '-c', null, null, '2000-01-02 00:10');
  select count(*) into v_n from public.noting_time_records r
   where r.todo_id = v_todo and r.start_time = '00:00' and r.end_time = '00:10';
  if v_n <> 1 then raise exception 'SELFTEST C: 다음날 기록이 미완료 할 일에 안 붙음'; end if;
  select count(*) into v_n from public.noting_todos t
   where t.user_id = v_uid and t.text = c_task || '-c' and t.date = '2000-01-02';
  if v_n <> 2 then raise exception 'SELFTEST C: 다음날 할 일이 새로 생김(%개)', v_n; end if;

  -- D. 24시간 넘게 열린 타이머: 그냥 끝내기는 거부, p_end 를 주면 시작한 날 기준으로 닫힘
  v_id := openclaw._timer_start(c_task || '-d', null, '2000-01-01 10:00');
  begin
    perform openclaw._timer_stop(c_task || '-d', null, null, '2000-01-02 11:00');
    raise exception 'SELFTEST D: 25시간짜리 타이머가 그냥 닫힘';
  exception when raise_exception then
    if sqlerrm like 'SELFTEST%' then raise; end if;
    if sqlerrm not like '%24시간%' then raise exception 'SELFTEST D: 다른 이유로 거부됨: %', sqlerrm; end if;
  end;
  perform openclaw._timer_stop(c_task || '-d', '18:00', null, '2000-01-02 11:00');
  select count(*) into v_n
    from public.noting_time_records r join public.noting_todos t on t.id = r.todo_id
   where t.user_id = v_uid and t.text = c_task || '-d';
  select r.end_time into v_txt from public.noting_time_records r where r.id = v_id;
  if v_n <> 1 or v_txt <> '18:00' then raise exception 'SELFTEST D: p_end 로 닫은 결과가 다름(기록 %, 끝 %)', v_n, v_txt; end if;

  -- E. 미래 시각은 거부하고, 거부된 타이머는 그대로 열려 있어야 한다
  v_id := openclaw._timer_start(c_task || '-e', null, '2000-01-01 14:00');
  begin
    perform openclaw._timer_stop(c_task || '-e', '15:00', null, '2000-01-01 14:30');
    raise exception 'SELFTEST E: 미래 끝 시각이 통과함';
  exception when raise_exception then
    if sqlerrm like 'SELFTEST%' then raise; end if;
    if sqlerrm not like '%지금보다 뒤%' then raise exception 'SELFTEST E: 다른 이유로 거부됨: %', sqlerrm; end if;
  end;
  begin
    perform openclaw._timer_stop(c_task || '-e', '13:00', null, '2000-01-01 14:30');
    raise exception 'SELFTEST E: 시작보다 이른 끝 시각이 통과함';
  exception when raise_exception then
    if sqlerrm like 'SELFTEST%' then raise; end if;
    if sqlerrm not like '%지금보다 뒤%' then raise exception 'SELFTEST E: 다른 이유로 거부됨: %', sqlerrm; end if;
  end;
  begin
    perform openclaw._timer_start(c_task || '-e2', '15:00', '2000-01-01 14:30');
    raise exception 'SELFTEST E: 미래 시작 시각이 통과함';
  exception when raise_exception then
    if sqlerrm like 'SELFTEST%' then raise; end if;
    if sqlerrm not like '%지금%보다 늦음%' then raise exception 'SELFTEST E: 다른 이유로 거부됨: %', sqlerrm; end if;
  end;
  begin
    perform openclaw._timer_start(c_task || '-e2', '9:00', '2000-01-01 14:30');
    raise exception 'SELFTEST E: 잘못된 시각 형식이 통과함';
  exception when raise_exception then
    if sqlerrm like 'SELFTEST%' then raise; end if;
    if sqlerrm not like '%HH:MM%' then raise exception 'SELFTEST E: 다른 이유로 거부됨: %', sqlerrm; end if;
  end;
  select count(*) into v_n from public.noting_time_records r where r.id = v_id and r.end_time is null;
  if v_n <> 1 then raise exception 'SELFTEST E: 거부된 종료가 기록을 건드림'; end if;

  -- F. 대상 고르기: 열린 타이머가 둘이면 이름이나 id 가 필요하다 (-e 가 아직 열려 있음)
  v_id2 := openclaw._timer_start(c_task || '-f', null, '2000-01-01 14:20');
  begin
    perform openclaw._timer_stop(null, null, null, '2000-01-01 14:40');
    raise exception 'SELFTEST F: 열린 타이머가 둘인데 대상 없이 닫힘';
  exception when raise_exception then
    if sqlerrm like 'SELFTEST%' then raise; end if;
    if sqlerrm not like '%2개%' then raise exception 'SELFTEST F: 다른 이유로 거부됨: %', sqlerrm; end if;
  end;
  begin
    perform openclaw._timer_stop(c_task || '-f', null, v_id, '2000-01-01 14:40');
    raise exception 'SELFTEST F: 이름과 id 가 서로 다른데 닫힘';
  exception when raise_exception then
    if sqlerrm like 'SELFTEST%' then raise; end if;
    if sqlerrm not like '%와 다름%' then raise exception 'SELFTEST F: 다른 이유로 거부됨: %', sqlerrm; end if;
  end;
  perform openclaw._timer_stop(null, null, v_id2, '2000-01-01 14:40');
  -- 이제 하나만 남았으니 대상 없이도 닫힌다
  select count(*), max(task) into v_n, v_txt from openclaw._timer_stop(null, null, null, '2000-01-01 14:45');
  if v_n <> 1 or v_txt <> c_task || '-e' then raise exception 'SELFTEST F: 하나 남은 타이머를 못 닫음'; end if;
  begin
    perform openclaw._timer_stop(null, null, v_id, '2000-01-01 14:50');
    raise exception 'SELFTEST F: 이미 끝난 기록이 다시 닫힘';
  exception when raise_exception then
    if sqlerrm like 'SELFTEST%' then raise; end if;
    if sqlerrm not like '%없음%' then raise exception 'SELFTEST F: 다른 이유로 거부됨: %', sqlerrm; end if;
  end;

  -- G. 어제 날짜에 같은 이름이 아직 열려 있으면 새로 시작하지 않는다
  perform openclaw._timer_start(c_task || '-g', null, '2000-01-03 23:00');
  begin
    perform openclaw._timer_start(c_task || '-g', null, '2000-01-04 00:30');
    raise exception 'SELFTEST G: 어제 타이머가 열려 있는데 새로 시작됨';
  exception when raise_exception then
    if sqlerrm like 'SELFTEST%' then raise; end if;
    if sqlerrm not like '%이미 진행 중%' then raise exception 'SELFTEST G: 다른 이유로 거부됨: %', sqlerrm; end if;
  end;

  -- H. 실제 시계로 도는 두 함수: 지금 시작 → 지금 끝
  v_id := openclaw.start_timer(c_task || '-h');
  select count(*) into v_n
    from public.noting_time_records r join public.noting_todos t on t.id = r.todo_id
   where r.id = v_id and r.end_time is null
     and r.start_time ~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'
     and t.date = to_char(openclaw._now_kst(), 'YYYY-MM-DD');
  if v_n <> 1 then raise exception 'SELFTEST H: start_timer 가 오늘(KST) 날짜의 열린 기록을 안 만듦'; end if;
  select count(*) into v_n from openclaw.stop_timer(c_task || '-h') where session_end is not null;
  if v_n < 1 then raise exception 'SELFTEST H: stop_timer 가 기록을 못 닫음'; end if;
  select count(*) into v_n from public.noting_time_records r where r.id = v_id and r.end_time is null;
  if v_n <> 0 then raise exception 'SELFTEST H: stop_timer 뒤에도 열려 있음'; end if;

  -- 권한: openclaw_ro 는 두 함수의 EXECUTE 만. 내부 함수·테이블 쓰기는 없음.
  if not has_function_privilege('openclaw_ro', 'openclaw.start_timer(text,text)', 'EXECUTE')
     or not has_function_privilege('openclaw_ro', 'openclaw.stop_timer(text,text,bigint)', 'EXECUTE') then
    raise exception 'SELFTEST: openclaw_ro EXECUTE 누락';
  end if;
  if has_function_privilege('openclaw_ro', 'openclaw._timer_start(text,text,timestamp)', 'EXECUTE')
     or has_function_privilege('openclaw_ro', 'openclaw._timer_stop(text,text,bigint,timestamp)', 'EXECUTE')
     or has_function_privilege('openclaw_ro', 'openclaw._now_kst()', 'EXECUTE') then
    raise exception 'SELFTEST: openclaw_ro 가 내부 함수를 부를 수 있음';
  end if;
  if has_function_privilege('anon', 'openclaw.start_timer(text,text)', 'EXECUTE')
     or has_function_privilege('authenticated', 'openclaw.start_timer(text,text)', 'EXECUTE')
     or has_function_privilege('anon', 'openclaw.stop_timer(text,text,bigint)', 'EXECUTE')
     or has_function_privilege('authenticated', 'openclaw.stop_timer(text,text,bigint)', 'EXECUTE') then
    raise exception 'SELFTEST: anon/authenticated 에 EXECUTE 남아있음';
  end if;
  if has_table_privilege('openclaw_ro', 'public.noting_time_records', 'INSERT,UPDATE,DELETE')
     or has_table_privilege('openclaw_ro', 'public.noting_todos', 'INSERT,UPDATE,DELETE') then
    raise exception 'SELFTEST: openclaw_ro 에 테이블 쓰기 권한이 있음';
  end if;

  -- 정리: 테스트 할 일 삭제(기록은 CASCADE) → 두 테이블이 시작 전과 같아야 한다
  delete from public.noting_todos t where t.user_id = v_uid and t.text like c_task || '%';
  select md5(coalesce((select string_agg(t::text, '|' order by t.id) from public.noting_todos t), ''))
      || md5(coalesce((select string_agg(r::text, '|' order by r.id) from public.noting_time_records r), ''))
    into v_sum1;
  if v_sum1 <> v_sum0 then
    raise exception 'SELFTEST: 검증 전후 데이터가 다름 — 테스트 행이 남았거나, 검증 도중 앱에서 기록이 바뀜(그 경우 다시 실행)';
  end if;

  raise notice 'SELFTEST OK';
end $$;

rollback;
