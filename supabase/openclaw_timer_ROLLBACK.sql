-- 되돌리기: 외부 비서(모네) 타이머 통로 제거 (Supabase SQL Editor에서 실행) · 이슈 #40
-- 함수만 지운다. 이 통로로 이미 기록된 시간/할 일은 그대로 남는다(앱에서 보이는 소유자 데이터).
-- 지우는 순간 열려 있던 타이머도 그대로 남는다 — 앱에서 ⏹ 로 멈추거나 openclaw.delete_time 으로 지우면 된다.
-- 기존 쓰기 경로(log_time / delete_time / _owner_uid)는 건드리지 않는다.
begin;
drop function if exists openclaw.start_timer(text, text);
drop function if exists openclaw.stop_timer(text, text, bigint);
drop function if exists openclaw._timer_start(text, text, timestamp);
drop function if exists openclaw._timer_stop(text, text, bigint, timestamp);
drop function if exists openclaw._now_kst();
commit;
