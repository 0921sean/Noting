# 하루 끝 "오늘 한 장" 카드 — 이슈 #99

밤에 투두 화면을 보고 있을 때, 그날 기록이 넉넉하면 목록 맨 위에 작은 카드가 한 번 뜬다.
[공유]를 누르면 오늘의 플래너 화면이 열리고 그 화면의 공유가 곧바로 시작된다. **알림은 없다.**

**꺼져 있다.** `lib/feature_flags.dart`의 `kSharePromptEnabled`(기본 꺼짐) — 켜려면 `--dart-define=NOTING_SHARE_PROMPT=true`로 빌드한다. 꺼진 빌드에는 카드 · 판단 · 서버 읽기 · 기기 저장 · 계측이 전부 없다(6절). 켜는 것은 별도 결정이다(7절).

| 카드 (폭 384 화면) | 글자 1.3배 · 폭 320 화면 |
|---|---|
| ![카드](share_prompt/share_prompt_card.png) | ![좁은 화면](share_prompt/share_prompt_card_large_text_narrow.png) |

> ⚠️ **두 그림은 맥에서 그린 것이다.** 폰에서 찍은 것이 아니다. 실제 카드 위젯을 앱 테마 그대로 띄워 찍었다(`scripts/capture_share_prompt.sh`) — 한글은 맥의 대체 글꼴이라 기기와 글자 모양이 다르다. 카드만 찍었다(투두 화면은 로그인 · 서버가 있어야 뜬다). 오른쪽은 넘치지 않는지 보려는 것이고, 기록 줄이 말줄임표로 잘린다(23시간 59분 · 가장 긴 경우).

## 1. 왜

공유 루프의 두 번째 고리다(`research/2026-12-12_share_loop.md` 2.2절 · 제안 2). 첫 고리(#95 스토리용 형식)는 "올려도 안 가리고 이름이 보이는 그림"을 만들었고, 이 카드는 **올릴 만한 날에 한 번 권한다.** 접는 기준 K4(테스터 공유 1건)의 재료.

## 2. 언제 뜨나

다섯 조건을 모두 지나야 한다. 숫자는 전부 **처음 값(가설)** 이다 — `lib/utils/share_prompt.dart`의 상수 넷.

| | 조건 | 값 |
|---|---|---|
| ① | 기기 시각이 21시 이후(그날 끝까지) | `kSharePromptStartHour = 21` |
| ② | 그날 기록 합계가 120분 이상 | `kSharePromptMinMinutes = 120` |
| ③ | 그날 오늘의 플래너를 공유한 적이 없다(공유 창에서 실제로 보냄 = `success`) | 기기에 적은 날짜 |
| ④ | 그날 카드를 닫은 적이 없다 — [공유]를 누른 것도 닫은 것으로 친다 | 기기에 적은 날짜 |
| ⑤ | 그날 기록이 직전 7개 기록일 중앙값의 절반 이상 | `kSharePromptHistoryDays = 7`, 직전 28일 안에서 찾는다 |

- **기록 합계**는 플래너가 그리는 것과 같은 것만 센다 — 끝난 기록 중 끝이 시작보다 늦은 것. 돌고 있는 타이머는 0분, 겹친 기록은 각각 센다.
- **기록일**은 기록이 1분이라도 있는 날이다. 직전 28일 안에 기록일이 7개가 안 되면 있는 만큼으로 중앙값을 내고, 하나도 없으면 ⑤는 막지 않는다.
- **묻는 때**는 셋이다: 투두 화면을 열었을 때 · 켜 둔 앱으로 돌아왔을 때(`evening_open`) · 타이머를 멈춘 직후(`timer_stop`). 화면을 켜 둔 채 21시가 지나는 것만으로는 뜨지 않는다. '직접 입력'으로 시간을 적는 것도 묻는 때가 아니다.
- **오늘 목록을 보고 있을 때만** 뜬다. 다른 날을 보는 동안에는 안 보이고, 돌아오면 다시 보인다.
- **가려져 있으면 묻지 않는다.** 투두 화면 위에 플래너 화면이나 창이 덮여 있을 때는 판단을 하지 않는다(안 보인 카드를 '보였다'고 세지 않으려고).
- 싼 것부터 본다 — ①②는 기기 안에서 끝나고, ③④는 기기 저장소, ⑤만 서버를 **한 번** 읽는다(앞의 넷을 다 지난 밤에만).
- 뜬 카드는 닫거나 공유할 때까지 그날 계속 보인다(앱을 다시 켜도). 날이 바뀌면 사라진다. 기록 달린 할 일을 지워 ②가 안 되면 내린다.

## 3. [공유]가 하는 일

오늘의 플래너 화면을 연다 → 화면이 다 넘어오면 그 화면의 공유 함수(`_exportImage`)를 한 번 부른다. **새로 그리는 길은 없다** — 플래너 버튼으로 들어가 공유 버튼을 누른 것과 같은 화면 · 같은 함수 · 같은 파일이 나간다.

- 형식은 **스토리용**(#95)이다. 스토리용이 꺼진 빌드(`NOTING_STORY_SHARE=false`)에서는 원본. 이 카드가 권하는 것이 "스토리에 하루 한 장"이고, 스토리에서 위아래가 안 가리고 `▶ Noting`이 붙는 것은 스토리용뿐이라서다. 원본으로 보내려면 공유 창을 닫고 그 화면의 공유 버튼을 누르면 된다.
- 공유 창에서 취소해도 카드는 그날 다시 뜨지 않는다([공유]를 누른 것 = 그날의 답).
- **미리보기 그림은 없다 — 글자 카드다.** 미리보기를 넣으려면 플래너를 한 번 더(작게) 그리는 길이 생기는데, 플래너 그림은 불변 제약의 대상이고 "새 렌더 경로 금지"와 부딪친다. 대신 [공유]를 누르면 실제 그림(플래너 화면)이 먼저 보이고 그 위에 공유 창이 뜬다.

## 4. 계측

전부 `AnalyticsService._send` 하나를 지난다 — 설정의 '사용 통계 보내기'를 끄면 0건.

| 이벤트 | 언제 | 속성 |
|---|---|---|
| `share_prompt_shown` | 카드가 떴다 — **하루에 한 번만** | `trigger`(`evening_open` / `timer_stop`) · `local_hour`(기기 시각의 '시' — 카드가 뜨는 21~23) · `recorded_minutes` |
| `share_prompt_tapped` | [공유] | 같다(카드가 뜰 때의 값) |
| `share_prompt_dismissed` | [닫기] | 같다 |
| `planner_share_started` / `planner_shared` / `planner_share_dismissed` | 기존 공유 이벤트 3종 | `entry` 추가 — `planner_button` / `end_of_day_card` (`format` 옆) |

- `entry`는 플래그와 무관하게 붙는다(꺼진 빌드에서는 늘 `planner_button`) — #96의 `format`과 같은 방식.
- 방침 영향 판단은 `docs/legal/consistency-check.md` G1의 2026-12-26 덧붙임. **`local_hour`는 리드가 볼 것** — 받는 쪽 시각(UTC)과 나란히 놓으면 기기의 시간대가 드러난다(7절).
- 기기에 적는 것은 날짜 셋뿐이다: `share_prompt_closed_day` · `share_prompt_shared_day` · `share_prompt_shown_day`.

## 5. 원본 · 스토리용 출력은 그대로다

`planner_screen.dart`는 진입점만 바뀌었다(`entry` · `autoShare` 두 인자, 공유가 끝났을 때 서비스에 알리는 한 줄). 그리는 코드는 무접촉.

- `scripts/planner_invariance.sh origin/main` — 원본 3장 바이트 동일, 다른 픽셀 0 / 2,251,125 (대조군: 서로 다른 날끼리는 154,928 픽셀 다름).
- 앱의 스토리용(`scripts/render_daily.sh --json … --app-story`)도 origin/main과 3장 바이트 동일.
- `planner_colors.dart` · `lib/models/` · `story_share.dart` · `story_layout.dart` · 메모 쪽 · `pubspec.yaml` · `pubspec.lock` — diff 0줄.

## 6. 테스트

- `test/share_prompt_rule_test.dart` — 규칙(순수 함수)의 경계값: 20:59/21:00, 119/120분, 중앙값의 절반과 .5 경계, 기록일 7개 고르기. 기대값은 lib 상수를 쓰지 않고 테스트에 따로 적었다(상수를 잘못 바꾸면 테스트도 같이 틀리는 것을 막으려고).
- `test/share_prompt_test.dart` — 서비스(기기 저장 · 하루 한 번 · 저장 실패) · 계측 게이트 · **진짜 TodoScreen을 가짜 서버로 띄운** 화면 테스트 · 카드 위젯. 플래그에 따라 반씩 건너뛴다 — CI가 꺼짐 · 켜짐 · 켜짐+스토리 꺼짐을 다 돌린다(`.github/workflows/ci.yml`).
- 꺼져 있을 때의 0: 카드 없음 · 서버 읽기 0 · 기기 저장 0 · `share_prompt_*` 이벤트 0 — 밤 22시 · 기록 3시간인 날로 진짜 화면을 띄워 확인한다.
- 일부러 틀리게 바꾼 변형을 넣어 테스트가 잡는지 본 표는 PR #103 본문.

## 7. 확인하지 못한 것 · 정할 것

- **실기기에서 본 적이 없다.** 카드의 실제 모양(위 그림은 맥 렌더), 플래너 화면이 넘어온 뒤 공유 창이 뜨는 타이밍, 실제 공유 창 — 전부 켜고 폰에서 봐야 한다.
- PostHog에 이벤트가 실제로 도착하는지 보지 않았다(테스트는 나가는 요청까지).
- 직전 28일을 읽는 쿼리(`SupabaseService.readTimeRecordsBetween`)는 가짜 서버로만 돌렸다 — 실제 Supabase에 대고 돌린 적이 없다.
- 자정 넘김은 테스트에서 시계를 바꿔 지나게 했다(화면이 카드의 '오늘'을 서비스의 시계로 본다). 실제 자정을 기기에서 넘겨 본 것은 아니다.
- **정할 것**: ① 숫자 넷(21시 · 120분 · 7일 · 절반)은 처음 값이다 — 무엇을 보고 고칠지. ② `local_hour`를 그대로 둘지(방침 괄호에 더할지 · 빼고 PostHog의 받은 시각으로 볼지). ③ 언제 · 누구에게 켤지(빌드 플래그라 켠 빌드를 따로 내야 한다).

## 8. 파일

```
lib/feature_flags.dart                  kSharePromptEnabled (기본 꺼짐)
lib/utils/share_prompt.dart             규칙 — 순수 함수 · 상수 넷
lib/services/share_prompt_service.dart  값 모으기 · 기기 저장 · 계측 (함수마다 첫 줄이 플래그 문 — 시계만 읽는 todayKey 빼고)
lib/screens/share_prompt_card.dart      카드 위젯 (글자만)
lib/screens/todo_screen.dart            묻는 때 셋 · 카드 놓기 · [공유] → 플래너
lib/screens/planner_screen.dart         entry · autoShare (그리는 코드 무접촉)
lib/services/analytics_service.dart     share_prompt_* · entry
lib/services/supabase_service.dart      readTimeRecordsBetween
scripts/capture_share_prompt.sh         위 그림 뽑기 (본체 tool/share_prompt_capture/)
```
