# CLAUDE.md — Noting 인수인계 (다음 세션에서 먼저 읽어요)

> 이 문서는 *채팅 기억이 안 넘어가는* 다음 세션을 위한 핵심 컨텍스트.
> 자세한 건 [docs/HANDOFF.md](docs/HANDOFF.md) 참고.
>
> ⚠️ **세션 프로토콜 (필수):** 시작 시 **[PROGRESS.md](PROGRESS.md) 먼저 읽어** 진행상황·다음 할 일 파악 → 작업 → **세션 끝에 PROGRESS.md 갱신**(한 일 + 다음 할 일 + `updated:` 날짜). 이 CLAUDE.md는 *고정 지침*, PROGRESS.md는 *살아있는 상태*다.

## 한 줄 정체

개인 **투두/플래너** 앱 — 할 일을 적고 ▶로 시간을 기록해 색깔 시간표로 공유.
**개발자: 0921sean@gmail.com** (Seungbeom). 친구 1명 사용 중, Play Store 등록 준비 단계.

> 원래는 "Remind-first" 메모 앱(적어두면 잊을 때쯤 알림으로 재회)이었으나,
> **2026-11-01부터 투두 전용**으로 간다 (`kMemoEnabled=false`). 메모는 끈 것일 뿐
> 지우지 않았다 — 아래 불변 제약 참조.

## 기술 스택 한눈에

```
Flutter (Android 메인)
  ├── Supabase (Auth/Postgres/RLS/Edge Functions) ─ 직접 호출
  │     ├── Functions/classify      (Anthropic 프록시 + rate limit)
  │     └── Functions/delete_account
  ├── PostHog (HTTP API 직접, SDK X) ─ 분석 6개 이벤트
  ├── flutter_local_notifications    ─ 리마인드/타이머 배너/자정 플래너
  ├── showcaseview                   ─ 코치마크 (사용법 가이드)
  ├── google_sign_in 7.x             ─ 구글 로그인(ID 토큰 → Supabase signInWithIdToken). config의 ID가 비면 꺼져 있다
  └── google_fonts, share_plus, supabase_flutter
```

**별도 백엔드 서버 없음.** BaaS 직접 호출이 메인 패턴.
Anthropic 키 보호 목적으로만 Edge Function 거침.

## 코드 컨벤션

- **언어/주석**: 한국어, "왜" 중심 (코드만 봐도 알 수 있는 "어떻게"는 생략)
- **State**: setState 기반, state 관리 라이브러리 없음
- **Async**: fire-and-forget은 `unawaited()` 명시
- **테마 색**: `Theme.of(context).colorScheme` 통일 (primary/surface/onSurface/error)
- **폰트 크기**: 26 (제목) / 22 (큰 액션) / 18 / 16 / 15 (본문) / 14 / 13 / 12 (캡션)
- **Service 패턴**: `static` 메서드만 (CategoryService, SupabaseService 등)
- **Models**: 단순 데이터 클래스 + `fromMap`/`toMap`

## ⛔ 불변 제약 (UI/셸 작업 시 반드시 지킴)

- **플래너 출력은 100% 불변.** `planner_screen.dart`·`utils/planner_colors.dart`·`Todo`/`TimeRecord` 필드는 UI/테마 리팩터로도 건드리지 않는다(공유 플래너는 앱 테마를 안 읽고 색을 하드코딩 — 테마 바꿔도 출력 그대로). 딸려 바뀔 위험 있으면 먼저 경고.
  - **예외 하나(리드 결정 2026-12-25, #95) — 스토리용 형식은 별도 추가 출력(원본 불변 증명 필수).** 규칙을 푼 것이 아니다: 원본 공유 출력은 여전히 바이트/픽셀 동일이어야 하고, 플래너 화면 · 공유를 건드린 PR은 `scripts/planner_invariance.sh`의 변경 전후 대조(다른 픽셀 0)를 붙인다. 스토리용은 원본 그림을 줄여 얹은 다른 그림이다(`lib/utils/story_share.dart`) — `planner_colors.dart` · `Todo`/`TimeRecord`는 그대로 무접촉, `planner_screen.dart`는 진입점에 필요한 최소 변경만.
- **메모 데이터·랜덤 회상 로직은 삭제 금지(강등만).** → **2026-11-01 강등 완료**: `lib/feature_flags.dart`의 `kMemoEnabled = false`로 UI만 숨겼다. **코드와 Supabase 데이터(친구 메모 포함)는 그대로 둔다** — 지우지 말 것. 플래그를 `true`로 되돌리면 즉시 복귀한다.
  - ⚠️ 되살릴 땐 `home_screen` 카테고리 핸들러·`note_detail`의 비동기 경합 결함이 **같이 살아난다** (특히 `_reorderCategory`는 카테고리 소실 가능). PROGRESS.md "메모를 다시 켤 경우" 절과 [Epic #23](https://github.com/0921sean/Noting/issues/23) 종료 코멘트 참조.

## Git · 개발 컨벤션 (중요)

> 전체 규칙은 [CONVENTION.md](CONVENTION.md). 핵심 = **추적성** — 모든 변경이 "어떤 목표에서 왔는지" 이슈로 이어지게.
> 작업 단위는 **Epic · Task · 단발 하이브리드**.

- **Epic** = 함께 가는 몇 개 작업의 묶음 → 이슈 `[Epic] #N` + **투두 체크리스트** (PR 없음).
- **Task** = Epic의 투두 하나 → **이슈 안 만듦**, 브랜치 `type/슬러그`, PR `[Type] #N - 내용`(에픽번호) + 본문 `Part of #N`.
- **단발** = Epic 밖 독립 작업 → 이슈 `[Type] #K`, 브랜치 `type/#K`, PR `[Type] #K - 내용` + 본문 `Closes #K`(자동종료).
- **Type**: Epic/Feat/Fix/Hotfix/Refactor/Design/Setting/Docs/Test/Chore
- **커밋**: `[Type/#번호] 내용` (Task=에픽번호, 단발=자기번호). **Co-Authored-By 라인 없음**.
- `Closes`는 **단발 전용**. Task는 `Part of #N`만 — Epic은 체크리스트로 추적하다 마지막에 **수동 종료**.
- **의미 단위 커밋**: 기능1/버그1/리팩터1 = 커밋1. ❌ `update`·`wip`·`작업함`·빈 커밋 금지 (히스토리는 채용 때 평가됨). (2026-07-10 이전 커밋은 옛 포맷 — 소급 변경 안 함)
- **세션 시작**: `git fetch`로 origin 관계 확인 → **새 커밋 있을 때만** `pull`.
- **세션 끝**: 남은 변경 커밋 → `push`. 마지막 응답에 "이번 세션에 한 일" 1~2줄 요약.

### ⚠️ 절대 규칙 (라이브 안전장치)

1. **`main` 직접 커밋·푸시 금지.** 항상 브랜치 → PR → 셀프리뷰 → CI 통과 → 머지. (라이브 긴급 Hotfix만 예외, 사후 이슈화)
2. **머지는 절대 자동으로 하지 않는다.** CI가 초록이어도 `"CI 초록, 리뷰 대기"`에서 멈추고 사용자에게 넘긴다. **사용자가 리뷰하고 직접 머지한다.** 승인은 **PR별** — 한 PR의 OK가 다음으로 안 이어짐.
3. **PR 코멘트엔 프롬프트(채팅)에서 답하지 않고 PR에서 직접 답글**을 단다(팀원처럼). 질문이면 답글로, `P1 …` 같은 수정요청이면 **같은 브랜치에 커밋을 추가**하고 그 내용으로 답글.
4. **위험/라이브 변경은 기능 플래그 뒤에.** 기본 off로 머지 → 켜는 건 별도 승인(예: `FEATURE_X_ENABLED`).
5. **커밋 금지 대상**: `.db`·`.session`·`.env` 등 시크릿 — 커밋 전 `.gitignore` 확인.

### 배포

- **릴리스 빌드**: `./build_release.sh` → APK 빌드 + Google Drive 업로드. **git 자동 push는 없다**(main 직접 푸시 금지 규칙 위반이라 제거함 — 변경은 브랜치→PR로).
  - rclone 설정 필요 (gdrive: 리모트), 없어도 빌드는 됨
  - APK 위치: `gdrive:Apps/Noting/releases/Noting-v{버전}.apk` + 로컬 `build/app/outputs/flutter-apk/`
- **VERSION**: `pubspec.yaml`의 `version`이 권위다 — 지금 값은 거기서 읽는다(`grep '^version' pubspec.yaml`). 이 문서에는 숫자를 적지 않는다(적어 두면 릴리스마다 낡는다). **릴리스 전에 먼저 bump** — 파일명이 이 값을 따른다.
  semver: 대개편(로그인 필수화·데이터 마이그레이션·앱 진입구조 변경 등)=MAJOR / 새 기능=MINOR / 버그=PATCH.
  빌드번호(`+N`)는 Play Store가 단조 증가를 요구하므로 매 릴리스 +1.

## 환경 파일 (gitignore)

- `lib/config.dart` — Supabase URL/anon key + **PostHog API key** 들어있음.
  새 머신엔 USB/AirDrop 등으로 직접 옮겨야 함.
  `kGoogleWebClientId`(#97)도 여기 있다 — **빈 문자열이면 로그인 화면에 구글 버튼이 없다.**
  이 줄이 없는 옛 `config.dart`로는 컴파일이 안 된다(빈 값이라도 한 줄 넣는다). 켜는 순서는 `docs/GOOGLE_LOGIN_SETUP.md`.
- `assets/fonts/` — Samanco 폰트 바이너리. gitignore.
- `android/app/upload-keystore.jks` + `android/key.properties` — **릴리스 서명 키와 비밀번호.**
  ⚠️ **분실하면 같은 앱으로 업데이트를 영구히 못 올린다** — 비밀번호 관리자 + 별도 백업 필수.
  이 둘이 없으면 릴리스 빌드가 *실패*한다(의도된 동작 — 예전엔 조용히 디버그 키로
  서명돼서, 머신 바꿀 때마다 기존 사용자가 업데이트를 설치할 수 없었다).
  현재 서명 지문: `282d14b7c684f23deb8cfe025af4ad80ad1ac385e0c9e693b0a152e71a81de22`
  (`apksigner verify --print-certs <apk>`로 확인. `CN=Android Debug`가 나오면 잘못된 빌드)

## 데이터 모델 (Supabase, 모두 RLS `auth.uid() = user_id`)

| 테이블 | 핵심 컬럼 | 비고 |
|---|---|---|
| `noting_notes` | content, created_at(ms), category | category는 text(이름 매칭) |
| `noting_todos` | text, date(YYYY-MM-DD), done, order_index, start_time, end_time | start_time/end_time은 레거시 |
| `noting_time_records` | todo_id(CASCADE), start_time(HH:MM), end_time | 한 투두에 여러 세션 |
| `noting_categories` | name, position | 사용자별 카테고리 목록 + 순서 |
| `noting_ai_calls` | created_at(timestamptz) | rate limit 추적용 |

**모든 user_id FK에 `ON DELETE CASCADE`** — 계정 삭제 시 데이터 자동 정리.
스키마 정본: [`supabase_schema.sql`](supabase_schema.sql)

## 현재 상태 (2026-06-15 기준)

- ✅ 가입/로그인/이메일 인증/비번 재설정/계정 삭제 다 동작
- ✅ Gmail SMTP 연결 (발신: `0921sean@gmail.com`)
- ✅ PostHog 분석 6개 이벤트 박힘
- ✅ AI 자동분류 (Edge Function, rate limit 5/hr·20/day)
- ✅ 카테고리 클라우드 이전 + 다기기 동기화
- ✅ 사용법 가이드 (설정 → 도움말, 코치마크 재트리거)
- ✅ Anthropic 월 한도 $50 + $20 알림 설정됨
- ✅ Anthropic 키 회전 완료 (옛 유출 키 revoke, 2026-06-15)
- ⏳ Play Store 등록 진행 중 (정책/약관 작성 중)

## 출시 전 미완 작업 (우선순위 순)

1. **개인정보처리방침 + 이용약관** (Play Store 필수)
2. **APK → AAB 전환** (Play Store는 App Bundle 표준, 설치 크기 ~17MB로 줄어듦)
3. **커스텀 도메인 + 브랜드 발신자** (현재 `0921sean@gmail.com`에서 발송 — 100명 가까워지면 어색)
4. **Sentry 같은 크래시 리포트** (5K events/월 무료)
5. **메모 카테고리 수동 변경 UI 없음** — 현재는 카테고리 안에서 새로 적거나 AI 자동분류만 가능
6. **iOS 빌드** (signing 세팅 + TestFlight) — 아이콘 asset은 준비됨

## 다음 세션에서 자주 막히는 포인트

- **폰 dev 세션이 자주 끊김** (`Lost connection to device`): 폰 화면이 꺼지면 `flutter run`이 종료됨. 개발자옵션 "켜진 상태 유지" 켜는 게 정석.
- **adb USB 디버깅 인증 팝업**: 폰을 다른 노트북 처음 연결하거나 한참 만에 연결하면 폰에 "USB 디버깅 허용" 팝업 뜸. 승인해야 잡힘.
- **카테고리 마이그레이션은 폰당 1회만 영구 실행** — 이미 마이그레이션된 폰은 다시 안 함. 새 폰에선 빈 상태로 시작.

## 주요 파일 빠른 인덱스

```
lib/
├── main.dart                 # 앱 부트, PostHog/Supabase init, 라우팅
├── config.dart               # GITIGNORE. API 키들 + kGoogleWebClientId(비면 구글 버튼 없음).
├── screens/
│   ├── auth_screen.dart      # 로그인/가입 (세그먼티드 탭 UI) + 'Google로 계속하기'(#97 — 두 탭 같은 버튼, 새 계정일 때만 sign_up · 문항)
│   ├── google_continue_button.dart # 위 구글 버튼(#97) — 구글 브랜드 가이드의 Light 값(흰 바탕 · 색 G 로고). ⚠️ 앱 테마 색(colorScheme)을 읽지 않는 것이 의도다
│   ├── signup_source_question.dart # 가입 직후 한 번 묻는 '어디서 알게 되셨나요'(#93) — auth_screen의 가입 분기에서만 뜬다(이메일 가입 · 구글로 새로 만든 계정). 묻는 조건은 shouldAskSignupSource(구글은 shouldAskSignupSourceAfterGoogleSignUp), 답은 signup_source 이벤트
│   ├── home_screen.dart      # 메모 탭 + 모드 토글 + 회상 카드
│   ├── todo_screen.dart      # 투두 탭 + 주간 캘린더 + 타이머
│   ├── todo_import_menu.dart # 가져오기 메뉴(밀린 할 일 / 지난주 같은 요일) + 빈 날 버튼
│   ├── share_prompt_card.dart # 하루 끝 "오늘 한 장" 카드(#99) — 투두 목록 맨 위의 글자 카드([공유] [닫기]). kSharePromptEnabled(기본 꺼짐) 뒤. 띄울지는 이 위젯이 모른다 — todo_screen이 묻고 서비스가 정한다
│   ├── one_line_input_screen.dart # 한 줄 입력 시험판(#65) — 문장 → 미리보기 → 확인 뒤 저장. kOneLineInputEnabled(기본 꺼짐) 뒤
│   ├── planner_screen.dart   # 9:16 색깔 시간표, share_plus 공유
│   ├── settings_screen.dart  # 알림 시간/계정 삭제/로그아웃/사용법/개인정보(방침 링크 · 사용 통계 보내기 스위치) · 알림 묶음의 '할 일 완료 90분 뒤 알림' 스위치(#107 — 기본 꺼짐)
│   ├── onboarding_screen.dart # 2페이지 컨셉 소개
│   └── category_detail_screen.dart
├── services/
│   ├── supabase_service.dart # CRUD (notes/todos/time_records)
│   ├── google_auth_service.dart # 구글 로그인(#97) — google_sign_in 7.x를 부르는 유일한 곳. 계정 선택 → ID 토큰 → signInWithIdToken. 새 계정 판정(isNewAccount) · 한국어 오류 문구 · 로그아웃 때 구글 쪽 정리도 여기
│   ├── share_prompt_service.dart # 위 카드의 값 모으기(#99) — 기기에 적는 날짜 셋(닫음 · 공유함 · 보였음), 직전 28일 기록 한 번 읽기, share_prompt_* 계측. ⚠️ 밖에서 부르는 함수는 (시계만 읽는 todayKey 말고) 전부 첫 줄이 플래그 문이다 — 함수를 늘리면 그 줄도 넣는다
│   ├── category_service.dart # 카테고리 (클라우드, 마이그레이션 포함)
│   ├── classifier_service.dart # Anthropic 호출 (Edge Function 거침)
│   ├── notification_service.dart # 4종 알림 + payload→source 매핑. ⚠️ 알림 ID를 새로 쓰면 _idsInUse에도 넣는다 — 안 넣으면 앱을 켤 때 지워진다(cancelStaleScheduled, #88). 할 일 nudge는 설정에서 켜야만 예약된다(#107 — 문은 scheduleNudge 첫 줄, 값은 기기의 todo_nudge_enabled. 앱을 켤 때 loadNudgeSetting이 읽고, 꺼져 있으면 남은 nudge 예약 하나를 지운다)
│   └── analytics_service.dart # PostHog HTTP 직접 호출 — 나가는 길은 _send 하나, 설정에서 끄면 그 첫 줄에서 전부 막힌다
├── utils/
│   ├── coach_mark.dart       # showcaseview 헬퍼 (Builder 감싸기 주의)
│   ├── tour.dart             # 설정→사용법에서 코치마크 재트리거용 글로벌
│   ├── weekly_template.dart  # 지난주 같은 요일 복사 로직 (순수 함수 — 테스트 있음)
│   ├── one_line_parser.dart  # 한 줄 문장 → 이름 + 시각. 기기 안 규칙만(import 없음), 오전/오후를 추측하지 않는다
│   ├── one_line_plan.dart    # 겹침 정리(짧은 쪽이 긴 쪽을 자른다) + 저장 계획
│   ├── one_line_save.dart    # 위 계획을 저장 (같은 이름 할 일에 붙임, 시간 기록은 한 번에 insert)
│   ├── share_prompt.dart     # 위 카드를 띄울지 정하는 규칙(순수 함수, #99) — 21시 이후 · 그날 기록 120분 이상 · 직전 7기록일 중앙값의 절반 이상. 숫자는 전부 처음 값(가설)
│   ├── story_share.dart      # 플래너 공유의 '스토리용' 형식(#95) — 원본 그림을 줄여 1080×1920 안전영역에 넣고 ▶ Noting. 원본 형식은 이 파일을 안 지난다. 설명은 docs/STORY_SHARE.md
│   ├── story_layout.dart     # 위 형식의 배치 계산(순수 함수) — tool/render_daily도 같이 쓴다
│   ├── password_rule.dart    # 비밀번호 최소 길이(8 — Supabase 설정값의 기록) + 안내 문구 + 서버에 보내기 전 미리 거르기. 가입 · 재설정 화면이 같이 쓴다
│   └── planner_colors.dart
└── models/                   # Note/Todo/TimeRecord/NoteGroup

supabase/
├── functions/classify/index.ts        # Anthropic 프록시 + rate limit
├── functions/delete_account/index.ts  # auth.users 삭제
├── openclaw_timer*.sql                # 외부 비서(모네) 타이머 통로 — 적용/DRYRUN/ROLLBACK
└── tests/openclaw_timer_local.mjs     # 위 SQL 로컬 검증 (PGlite)
supabase_schema.sql           # 정본 스키마 (CREATE + RLS + INDEX)
docs/OPENCLAW_WRITE_PATH.md   # 외부 비서 읽기/쓰기 경로 (openclaw 스키마) 설명서
scripts/render_daily.sh       # 하루 플래너 공유 이미지를 폰 없이 뽑기 (PNG + 스토리용 JPEG)
tool/render_daily/            # 위 스크립트의 본체 — PlannerScreen을 그대로 띄워 찍는다 (앱에는 안 들어감)
docs/RENDER_DAILY.md          # 위 도구 설명서 (왜 flutter test가 아닌지, 확인한 것·못 한 것)
scripts/planner_invariance.sh # 원본 공유 출력이 그대로인지 — 기준 커밋과 작업 트리에서 같은 하루 셋을 그려 바이트 · 픽셀 대조(#95). 불변 제약의 증명 도구
docs/GOOGLE_LOGIN_SETUP.md    # 구글 로그인을 켜는 손 설정 순서(#97) — Google Cloud 클라이언트(웹 1 + Android: 업로드 키 · Play 앱 서명 키 SHA-1) · Supabase 제공자 · config.dart. 안 될 때(6절) · 같은 이메일 계정 연결(8절)
docs/STORY_SHARE.md           # 스토리용 형식 설명서 — 배치 수치 · 캡처(맥 렌더) · 원본 불변 대조 결과(docs/story_share/)
scripts/capture_one_line.sh   # 한 줄 입력 화면을 폰 없이 찍기 (같은 방법, 본체는 tool/one_line_capture/) → docs/one_line_input/
docs/SHARE_PROMPT.md          # 하루 끝 "오늘 한 장" 카드 설명서(#99) — 뜨는 조건 다섯 · 묻는 때 셋 · [공유]가 하는 일 · 계측 · 확인 못 한 것 · 정할 것. 꺼져 있다(켜려면 --dart-define=NOTING_SHARE_PROMPT=true)
scripts/capture_share_prompt.sh # 위 카드를 폰 없이 찍기 (같은 방법, 본체는 tool/share_prompt_capture/) → docs/share_prompt/
docs/research/scripts/yesterday_ops.py # '불러온 뒤 실제 하루가 되기까지의 조작 수' 재기(#90) — 읽기 전용 뷰, 출력은 숫자뿐, --selftest
docs/research/2026-12-23_yesterday_load_ops.md # 위 스크립트의 결과 — 먼저 적어 둔 합격선 불합격, '어제 불러오기'는 기각(안 만든다). 구현은 닫힌 PR #91 · 브랜치 feat/#90에만 있다
docs/legal/                   # 이용약관 초안 · 방침 수정안 · 대조표(주장 ↔ 근거). 게시 전 초안이다 — 게시본은 레포 noting-legal(결재 대상)
```

## "지금 뭐부터 하지" 가이드

작업 시작 전에:
1. `git log --oneline | head -10` 으로 최근 커밋 보기 — 직전 세션 흐름 파악
2. `git status` — 작업 중이던 변경 있는지
3. `flutter analyze lib/` — 빨간 줄 있는지
4. 폰 띄울 거면 `flutter devices` 로 연결 확인

코드 수정 후:
- 가능하면 핫 리로드 (`r`) — 새 state 필드 추가했으면 핫 리스타트 (`R`)
- `flutter analyze` 한 번 돌리고 error 없으면 커밋
- 커밋 메시지는 위 형식 엄수, main에 push, Co-Authored-By 라인 절대 넣지 말 것

브라우저 작업 필요 시 (Supabase 콘솔, PostHog 등):
- `/Users/cheonseungbeom/.claude/skills/gstack/browse/dist/browse` 사용
- Supabase·PostHog는 이미 로그인 세션이 프로필에 살아있을 가능성 큼
