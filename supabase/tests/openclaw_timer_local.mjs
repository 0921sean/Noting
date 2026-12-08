// openclaw 타이머 SQL 로컬 검증 — 프로덕션 DB를 건드리지 않고 임시 Postgres(PGlite, 메모리)에서 돌린다.
//
// 실행 (레포 밖 임시 폴더에 PGlite만 설치해서 쓴다 — 레포에 node_modules를 만들지 않으려고):
//   mkdir -p /tmp/noting-pgtest && cd /tmp/noting-pgtest && npm init -y && npm i @electric-sql/pglite
//   node <레포>/supabase/tests/openclaw_timer_local.mjs        ← 반드시 그 임시 폴더에서 실행
//
// 여기서 확인하는 것 (SQL 파일 안의 자체 검증에 더해, 프로덕션에서는 할 수 없는 것들):
//   1. DRYRUN 은 아무것도 남기지 않는다 / 자체 검증이 실패하면 적용이 통째로 롤백된다
//   2. openclaw_ro 는 두 함수만 부를 수 있고, 내부 함수·테이블 직접 쓰기는 막힌다
//   3. 다른 사용자(친구) 행은 읽히지도 바뀌지도 않는다
//   4. 비서가 시작한 타이머를 앱이 복원 조회(RLS)로 찾고, 앱 방식으로 멈출 수 있다
//   5. 종료 규칙이 앱 _stopTimer 와 같은 결과를 낸다(시작·끝 시각 조합 대조)
//   6. ROLLBACK 이 타이머 함수만 지우고 기존 것과 데이터는 남긴다
//
// 주의: 아래 스텁(auth.users, 역할, _owner_uid)은 검증용 흉내다. 프로덕션 정의의 정본이 아니다.

import { createRequire } from 'node:module';
import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';

const here = dirname(fileURLToPath(import.meta.url));
const repo = join(here, '..', '..');
const read = (p) => readFileSync(join(repo, p), 'utf8');

let PGlite;
try {
  const resolved = createRequire(join(process.cwd(), 'noop.js')).resolve('@electric-sql/pglite');
  ({ PGlite } = await import(pathToFileURL(resolved).href));
} catch {
  console.error('PGlite를 못 찾음 — 파일 맨 위 실행 방법대로 임시 폴더에 설치하고 그 폴더에서 실행');
  process.exit(2);
}

const OWNER = '11111111-1111-1111-1111-111111111111';
const FRIEND = '22222222-2222-2222-2222-222222222222';

const db = new PGlite();
let passed = 0;
const failures = [];

function ok(name, cond, detail = '') {
  if (cond) {
    passed++;
    console.log(`  ✓ ${name}`);
  } else {
    failures.push(name);
    console.log(`  ✗ ${name}${detail ? ' — ' + detail : ''}`);
  }
}
const rows = async (sql, params) => (await db.query(sql, params)).rows;
const one = async (sql, params) => (await rows(sql, params))[0];

// 스크립트 통째 실행. 실패하면 열린 트랜잭션을 닫고 에러를 돌려준다.
async function runScript(sql) {
  try {
    await db.exec(sql);
    return null;
  } catch (e) {
    await db.exec('rollback').catch(() => {});
    return e;
  }
}
// 실패해야 하는 쿼리
async function denied(sql, params) {
  try {
    await db.query(sql, params);
    return null;
  } catch (e) {
    return e.message;
  }
}
const fnExists = async (sig) => (await one('select to_regprocedure($1) is not null as x', [sig])).x;
const checksum = async (where) =>
  (
    await one(`
    select md5(coalesce((select string_agg(t::text, '|' order by t.id) from public.noting_todos t where ${where}), ''))
        || md5(coalesce((select string_agg(r::text, '|' order by r.id) from public.noting_time_records r where ${where}), '')) as s`)
  ).s;

// ── 준비: Supabase 기본 제공분 흉내 + 레포의 정본 스키마 + 기존 쓰기 경로의 전제 ──────────────
await db.exec(`
  create role anon nologin;
  create role authenticated nologin;
  create role openclaw_ro nologin;
  create schema auth;
  create table auth.users (id uuid primary key, email text unique);
  create function auth.uid() returns uuid language sql stable
    as $$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
`);
await db.exec(read('supabase_schema.sql'));
await db.exec(`
  grant usage on schema auth to anon, authenticated;
  grant all on all tables in schema public to anon, authenticated;
  insert into auth.users values ('${OWNER}', 'owner@example.test'), ('${FRIEND}', 'friend@example.test');
  create schema openclaw;
  grant usage on schema openclaw to openclaw_ro;
  create function openclaw._owner_uid() returns uuid
    language sql immutable set search_path = '' as $b$ select '${OWNER}'::uuid $b$;
  revoke all on function openclaw._owner_uid() from public, anon, authenticated;
`);

const today = (await one(`select to_char(clock_timestamp() at time zone 'Asia/Seoul', 'YYYY-MM-DD') as d`)).d;

// 친구 데이터: 소유자와 같은 이름의 할 일 + 열린 타이머 (어떤 경우에도 그대로여야 한다)
await db.exec(`
  insert into public.noting_todos (user_id, text, date, done, created_at, order_index)
  values ('${FRIEND}', '같은 이름', '${today}', 0, 1, 0);
  insert into public.noting_time_records (user_id, todo_id, start_time, end_time)
  select '${FRIEND}', id, '00:00', null from public.noting_todos where user_id = '${FRIEND}';
  -- 소유자의 기존 기록 (자체 검증이 건드리면 안 되는 것)
  insert into public.noting_todos (user_id, text, date, done, created_at, order_index)
  values ('${OWNER}', '기존 할 일', '${today}', 0, 1, 0);
  insert into public.noting_time_records (user_id, todo_id, start_time, end_time)
  select '${OWNER}', id, '00:00', '00:01' from public.noting_todos where user_id = '${OWNER}';
`);
const friendRec = (await one(`select id from public.noting_time_records where user_id = '${FRIEND}'`)).id;
const friendSum0 = await checksum(`user_id = '${FRIEND}'`);
const allSum0 = await checksum('true');

const applySql = read('supabase/openclaw_timer.sql');
const dryrunSql = read('supabase/openclaw_timer_DRYRUN.sql');
const rollbackSql = read('supabase/openclaw_timer_ROLLBACK.sql');
const START = 'openclaw.start_timer(text,text)';
const STOP = 'openclaw.stop_timer(text,text,bigint)';

console.log('1. 리허설·실패 시 롤백');
{
  // DRYRUN 은 적용 파일에서 머리말과 마지막 줄만 다른 사본이어야 한다(내용이 갈라지면 리허설이 무의미)
  const body = (s) => s.slice(s.indexOf('\nbegin;')).trimEnd().split('\n');
  const a = body(applySql);
  const d = body(dryrunSql);
  ok('DRYRUN 은 적용 파일과 마지막 줄만 다르다',
    a.length === d.length && a.slice(0, -1).join('\n') === d.slice(0, -1).join('\n') &&
      a.at(-1) === 'commit;' && d.at(-1) === 'rollback;');

  const e1 = await runScript(dryrunSql);
  ok('DRYRUN 이 자체 검증까지 통과한다', e1 === null, e1?.message);
  ok('DRYRUN 뒤 함수가 남지 않는다', !(await fnExists(START)) && !(await fnExists(STOP)));
  ok('DRYRUN 뒤 데이터가 그대로다', (await checksum('true')) === allSum0);

  // 자체 검증이 실패하는 상황을 일부러 만든다(테스트용 날짜에 소유자 할 일)
  await db.exec(`insert into public.noting_todos (user_id, text, date, done, created_at, order_index)
                 values ('${OWNER}', '방해물', '2000-01-02', 0, 1, 0)`);
  const e2 = await runScript(applySql);
  ok('자체 검증이 실패하면 적용이 에러로 끝난다', /SELFTEST/.test(e2?.message ?? ''), e2?.message);
  ok('그때 함수는 하나도 남지 않는다', !(await fnExists(START)) && !(await fnExists(STOP)) &&
    !(await fnExists('openclaw._now_kst()')));
  await db.exec(`delete from public.noting_todos where text = '방해물'`);

  const e3 = await runScript(applySql);
  ok('적용이 자체 검증까지 통과한다', e3 === null, e3?.message);
  ok('적용 뒤 두 함수가 있다', (await fnExists(START)) && (await fnExists(STOP)));
  ok('적용 뒤에도 기존 데이터는 그대로다(테스트 행 없음)', (await checksum('true')) === allSum0);
  const e4 = await runScript(applySql);
  ok('다시 적용해도 된다(멱등)', e4 === null, e4?.message);
}

console.log('2. 권한 (openclaw_ro 로 접속했을 때)');
let recId;
{
  await db.exec('set role openclaw_ro');
  const start = await one(`select openclaw.start_timer('같은 이름') as id`).catch((e) => ({ err: e.message }));
  ok('start_timer 를 부를 수 있다', start.id != null, start.err);
  recId = start.id;
  ok('내부 함수 _timer_start 는 못 부른다',
    /permission denied/.test(await denied(`select openclaw._timer_start('x', null, '2000-01-01 10:00')`) ?? ''));
  ok('내부 함수 _timer_stop 은 못 부른다',
    /permission denied/.test(await denied(`select * from openclaw._timer_stop(null, null, null, '2000-01-01 10:00')`) ?? ''));
  ok('_now_kst / _owner_uid 는 못 부른다',
    /permission denied/.test(await denied('select openclaw._now_kst()') ?? '') &&
      /permission denied/.test(await denied('select openclaw._owner_uid()') ?? ''));
  ok('테이블에 직접 쓸 수 없다',
    /permission denied/.test(await denied(`insert into public.noting_time_records (user_id, todo_id, start_time)
                                           values ('${OWNER}', 1, '10:00')`) ?? '') &&
      /permission denied/.test(await denied('update public.noting_time_records set end_time = null') ?? '') &&
      /permission denied/.test(await denied('delete from public.noting_todos') ?? ''));
  ok('테이블을 직접 읽을 수도 없다',
    /permission denied/.test(await denied('select * from public.noting_time_records') ?? ''));
  await db.exec('reset role');

  await db.exec('set role anon');
  ok('anon 은 start_timer 를 못 부른다', /permission denied/.test(await denied(`select openclaw.start_timer('x')`) ?? ''));
  await db.exec('reset role; set role authenticated');
  ok('authenticated(앱 사용자)는 stop_timer 를 못 부른다',
    /permission denied/.test(await denied('select * from openclaw.stop_timer()') ?? ''));
  await db.exec('reset role');
}

console.log('3. 다른 사용자 격리');
{
  const r = await one(
    `select r.user_id, t.user_id as todo_user, t.date, r.end_time, t.id as todo_id
       from public.noting_time_records r join public.noting_todos t on t.id = r.todo_id where r.id = $1`, [recId]);
  ok('친구와 같은 이름이어도 소유자 할 일을 새로 만들어 붙인다',
    r.user_id === OWNER && r.todo_user === OWNER && r.date === today && r.end_time === null);
  ok('친구의 열린 타이머 id 로는 못 멈춘다',
    /없음/.test(await denied('select * from openclaw.stop_timer(p_record_id => $1)', [friendRec]) ?? ''));
  ok('여기까지 친구 행은 그대로다', (await checksum(`user_id = '${FRIEND}'`)) === friendSum0);
}

console.log('4. 앱에서 보이는가 (RLS 걸린 앱 사용자로 조회)');
{
  // 앱 _load: readTimeRecordsForDate(오늘) → endTime == null 인 기록을 진행 중으로 복원
  const asUser = async (uid, fn) => {
    await db.exec(`set role authenticated; set request.jwt.claim.sub = '${uid}'`);
    try {
      return await fn();
    } finally {
      await db.exec(`reset role; reset request.jwt.claim.sub`);
    }
  };
  const restoreSql = `select r.id, r.start_time from public.noting_todos t
                        join public.noting_time_records r on r.todo_id = t.id
                       where t.date = '${today}' and r.end_time is null`;
  const mine = await asUser(OWNER, () => rows(restoreSql));
  ok('소유자 앱의 복원 조회에 비서가 시작한 타이머가 나온다',
    mine.length === 1 && mine[0].id === recId && /^\d\d:\d\d$/.test(mine[0].start_time));
  const theirs = await asUser(FRIEND, () => rows(restoreSql));
  ok('친구 앱의 복원 조회에는 친구 것만 나온다', theirs.length === 1 && theirs[0].id === friendRec);

  // 앱 createTimeRecord 가 만드는 행과 열 단위로 같은가
  const appRec = await asUser(OWNER, () => one(
    `insert into public.noting_time_records (user_id, todo_id, start_time, end_time)
     select '${OWNER}', t.id, '00:00', null from public.noting_todos t where t.text = '기존 할 일' returning *`));
  const rpcRec = await one('select * from public.noting_time_records where id = $1', [recId]);
  const shape = (x) => Object.entries(x).map(([k, v]) => `${k}:${v === null ? 'null' : typeof v}`).sort().join(',');
  ok('행 모양이 앱 createTimeRecord 와 같다', shape(appRec) === shape(rpcRec) && appRec.user_id === rpcRec.user_id,
    `${shape(appRec)} / ${shape(rpcRec)}`);

  // 앱 finishTimeRecord: 소유자 앱이 비서가 시작한 타이머를 ⏹ 로 멈출 수 있어야 한다
  const closed = await asUser(OWNER, () => rows(
    `update public.noting_time_records set end_time = '23:59' where id = $1 returning id`, [recId]));
  ok('소유자 앱이 그 타이머를 멈출 수 있다', closed.length === 1);
  // 반대 방향: 앱이 시작한 타이머(appRec)를 비서가 멈춘다
  const stopped = await rows('select * from openclaw.stop_timer(p_record_id => $1)', [appRec.id]);
  ok('앱이 시작한 타이머를 stop_timer 로 멈출 수 있다',
    stopped.length >= 1 && stopped.every((s) => s.session_end !== null) && stopped[0].task === '기존 할 일');
}

console.log('5. 종료 규칙이 앱 _stopTimer 와 같은가');
{
  // todo_screen.dart 의 _stopTimer / _crossesMidnight 를 그대로 옮긴 것 (기준 답안)
  const toMin = (s) => Number(s.slice(0, 2)) * 60 + Number(s.slice(3));
  const appStop = (start, now) => {
    let e = now;
    if (e === '00:00' && start !== '00:00') e = '23:59';
    const crossed = e !== '00:00' && toMin(e) < toMin(start);
    return crossed
      ? [`D ${start}~23:59`, `D+1 00:00~${e}`]
      : [`D ${start}~${e}`];
  };
  const hhmm = (m) => `${String(Math.floor(m / 60)).padStart(2, '0')}:${String(m % 60).padStart(2, '0')}`;
  const edge = ['00:00', '00:01', '00:59', '01:00', '11:59', '12:00', '12:01', '22:59', '23:00', '23:58', '23:59'];
  const pairs = [];
  for (const s of edge) for (const e of edge) pairs.push([s, e]);
  let seed = 20261209; // 재현되는 난수
  const rnd = () => (seed = (seed * 1103515245 + 12345) % 2147483648) / 2147483648;
  for (let i = 0; i < 300; i++) pairs.push([hhmm(Math.floor(rnd() * 1440)), hhmm(Math.floor(rnd() * 1440))]);

  const D = '2001-03-10';
  const D1 = '2001-03-11';
  const stored = async (task) =>
    (await rows(
      `select t.date, r.start_time, r.end_time from public.noting_time_records r
         join public.noting_todos t on t.id = r.todo_id
        where t.user_id = '${OWNER}' and t.text = $1 order by t.date, r.start_time`, [task]))
      .map((r) => `${r.date === D ? 'D' : r.date === D1 ? 'D+1' : r.date} ${r.start_time}~${r.end_time}`);

  let mismatchNow = 0;
  let mismatchEnd = 0;
  let firstBad = '';
  for (const [i, [s, e]] of pairs.entries()) {
    const want = appStop(s, e).join(' | ');
    // 타이머가 24시간 안에 멈춘 경우: 끝 시각이 시작보다 이르면(또는 자정 정각이면) 실제로는 다음날이다
    const stopDay = toMin(e) < toMin(s) ? D1 : D;

    // (가) 지금 멈춤 — 앱 ⏹ 와 같은 상황
    const t1 = `규칙-now-${i}`;
    await db.query(`select openclaw._timer_start($1, null, $2::timestamp)`, [t1, `${D} ${s}`]);
    await db.query(`select * from openclaw._timer_stop($1, null, null, $2::timestamp)`, [t1, `${stopDay} ${e}`]);
    const got1 = (await stored(t1)).join(' | ');
    if (got1 !== want) {
      mismatchNow++;
      firstBad ||= `now ${s}→${e}: 앱 [${want}] / SQL [${got1}]`;
    }

    // (나) 끝 시각을 나중에 알려줌(p_end) — 사흘 뒤에 불러도 같은 결과여야 한다
    const t2 = `규칙-end-${i}`;
    await db.query(`select openclaw._timer_start($1, null, $2::timestamp)`, [t2, `${D} ${s}`]);
    await db.query(`select * from openclaw._timer_stop($1, $2, $3, '2001-03-13 12:00'::timestamp)`,
      [null, e, (await one(
        `select r.id from public.noting_time_records r join public.noting_todos t on t.id = r.todo_id
          where t.text = $1 and r.end_time is null`, [t2])).id]);
    const got2 = (await stored(t2)).join(' | ');
    if (got2 !== want) {
      mismatchEnd++;
      firstBad ||= `p_end ${s}→${e}: 앱 [${want}] / SQL [${got2}]`;
    }
  }
  ok(`지금 멈춤: ${pairs.length}개 시각 조합 모두 앱과 같은 기록`, mismatchNow === 0, firstBad);
  ok(`p_end 로 멈춤: ${pairs.length}개 시각 조합 모두 앱과 같은 기록`, mismatchEnd === 0, firstBad);
  const open = await one(`select count(*)::int as n from public.noting_time_records r
                            join public.noting_todos t on t.id = r.todo_id
                           where t.text like '규칙-%' and r.end_time is null`);
  ok('대조에 쓴 타이머가 하나도 열려 있지 않다', open.n === 0);
  await db.exec(`delete from public.noting_todos where text like '규칙-%'`);
}

console.log('6. 되돌리기');
{
  const before = await checksum('true');
  const e = await runScript(rollbackSql);
  ok('ROLLBACK 이 에러 없이 끝난다', e === null, e?.message);
  ok('타이머 함수 5개가 모두 없어진다',
    !(await fnExists(START)) && !(await fnExists(STOP)) && !(await fnExists('openclaw._now_kst()')) &&
      !(await fnExists('openclaw._timer_start(text,text,timestamp)')) &&
      !(await fnExists('openclaw._timer_stop(text,text,bigint,timestamp)')));
  ok('기존 _owner_uid 는 남는다', await fnExists('openclaw._owner_uid()'));
  ok('기록된 데이터는 남는다', (await checksum('true')) === before);
  ok('끝까지 친구 행은 그대로다', (await checksum(`user_id = '${FRIEND}'`)) === friendSum0);
  const e2 = await runScript(rollbackSql);
  ok('ROLLBACK 을 두 번 돌려도 된다', e2 === null, e2?.message);
}

const ver = (await one('select version() as v')).v.split(' on ')[0];
console.log(`\n${ver} · 통과 ${passed} · 실패 ${failures.length}`);
if (failures.length) {
  for (const f of failures) console.log(`  - ${f}`);
  process.exit(1);
}
