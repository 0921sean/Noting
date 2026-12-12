// 경쟁 앱의 Google Play 한국어 리뷰를 모아 CSV로 저장한다.
//
// 실행 (google-play-scraper가 설치된 폴더에서 — 레포에는 node_modules를 두지 않는다):
//   mkdir -p build/research_tools && cd build/research_tools
//   npm init -y && npm install google-play-scraper@10.1.4
//   node ../../docs/research/scripts/fetch_reviews.mjs ../../docs/research/raw
//   node ../../docs/research/scripts/fetch_reviews.mjs ../../docs/research/raw todomate myroutine   # 일부 앱만
//
// 저장하는 열: app, review_id, date, score, thumbs_up, version, text
// 저장하지 않는 것: 작성자 이름·프로필 사진·리뷰 URL (개인정보 — 공개 레포 가드레일).
// 출력 폴더(docs/research/raw)는 .gitignore 대상이다.

import { createRequire } from 'node:module';
import { pathToFileURL } from 'node:url';
import fs from 'node:fs';
import path from 'node:path';

// 스크립트 위치가 아니라 실행 폴더의 node_modules에서 패키지를 찾는다.
const require = createRequire(path.join(process.cwd(), 'noop.js'));
const gplay = (await import(pathToFileURL(require.resolve('google-play-scraper')).href)).default;

const APPS = [
  { key: 'yeolpumta', name: '열품타', appId: 'com.pallo.passiontimerscoped' },
  { key: 'plantri', name: '플랜트리', appId: 'com.secretsecretary.app' },
  { key: 'timebook', name: '타임북', appId: 'kr.timebook.mobile' },
  { key: 'dottimer', name: '도트타이머', appId: 'com.smartdongschool.dotetimer' },
  { key: 'tens', name: 'TENS', appId: 'com.bigroad.tens' },
  // 보충 표본 — 지시 목록에는 없다. 위 다섯 중 셋이 리뷰가 거의 없어서, 학생 전용이 아닌
  // 국내 투두·루틴 앱 두 개를 비교군으로 더했다.
  { key: 'todomate', name: '투두메이트', appId: 'com.undefined.mate' },
  { key: 'myroutine', name: '마이루틴', appId: 'com.minding.myroutine' },
];

// 앱 하나에서 받는 최대 개수. 열품타처럼 리뷰가 수만 개인 앱을 끝까지 받지 않기 위한 상한.
const CAP = Number(process.env.REVIEW_CAP ?? 20000);
const PAGE = 150;
const outDir = process.argv[2] ?? '.';
const only = process.argv.slice(3);
fs.mkdirSync(outDir, { recursive: true });

const csvCell = (v) => {
  const s = v == null ? '' : String(v);
  return /[",\n\r]/.test(s) ? `"${s.replace(/"/g, '""')}"` : s;
};
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

const summary = [];
for (const app of APPS.filter((a) => only.length === 0 || only.includes(a.key))) {
  const seen = new Set();
  const rows = [];
  let token;
  let pages = 0;
  let stopped = 'end';
  for (;;) {
    let res;
    try {
      res = await gplay.reviews({
        appId: app.appId,
        lang: 'ko',
        country: 'kr',
        sort: gplay.sort.NEWEST,
        num: PAGE,
        paginate: true,
        nextPaginationToken: token,
      });
    } catch (e) {
      stopped = `error: ${e.message}`;
      break;
    }
    pages++;
    for (const r of res.data) {
      if (seen.has(r.id)) continue;
      seen.add(r.id);
      rows.push([
        app.key,
        r.id,
        r.date ? new Date(r.date).toISOString().slice(0, 10) : '',
        r.score,
        r.thumbsUp ?? 0,
        r.version ?? '',
        (r.text ?? '').replace(/\r?\n/g, ' '),
      ]);
    }
    token = res.nextPaginationToken;
    if (!token || res.data.length === 0) break;
    if (rows.length >= CAP) {
      stopped = `cap ${CAP}`;
      break;
    }
    await sleep(400);
  }

  let total = '';
  try {
    const info = await gplay.app({ appId: app.appId, lang: 'ko', country: 'kr' });
    total = `ratings=${info.ratings ?? ''} reviews=${info.reviews ?? ''} installs=${info.installs ?? ''} score=${info.scoreText ?? ''}`;
  } catch (e) {
    total = `app info error: ${e.message}`;
  }

  const file = path.join(outDir, `reviews_${app.key}.csv`);
  const header = 'app,review_id,date,score,thumbs_up,version,text';
  fs.writeFileSync(file, [header, ...rows.map((r) => r.map(csvCell).join(','))].join('\n') + '\n');
  const line = `${app.name}\t${app.appId}\trows=${rows.length}\tpages=${pages}\tstopped=${stopped}\t${total}`;
  summary.push(line);
  console.log(line);
}

// 일부 앱만 다시 받을 수 있어서 요약은 덮어쓰지 않고 이어 붙인다.
fs.appendFileSync(
  path.join(outDir, 'fetch_summary.txt'),
  `fetched_at=${new Date().toISOString()}\ncap=${CAP}\n${summary.join('\n')}\n`,
);
