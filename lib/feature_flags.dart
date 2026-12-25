/// 기능 플래그. 위험하거나 되돌릴 수 있어야 하는 변경은 여기 스위치 뒤에 둔다.
library;

/// 메모 기능(메모 탭·랜덤 회상 카드·회상 알림)을 노출할지.
///
/// **false = 투두 전용 앱.** 2026-11-01 결정 — 투두/플래너에 집중하기로 했다.
///
/// 코드와 Supabase 데이터는 **그대로 남겨둔다**(삭제 아님, 강등). 친구를 포함한
/// 기존 사용자의 메모가 DB에 살아 있고, 이 값을 true로 되돌리면 즉시 복귀한다.
/// (CLAUDE.md 불변 제약: "메모 데이터·랜덤 회상 로직은 삭제 금지(강등만)")
const bool kMemoEnabled = false;

/// 한 줄 입력 시험판(#65) — "8시~7시반 근무, 12~1시 헬스"처럼 적으면 할 일과 시간 기록으로
/// 풀어 미리보기에 보여 주고, 확인한 뒤에 저장한다.
///
/// **기본 false.** 꺼져 있으면 투두 화면에 들어가는 길 자체가 없다 — 이 값을 넘기지 않고
/// 만든 빌드(릴리스, `build_release.sh`, 5.3.3+19 비공개 테스트)는 전과 똑같이 동작한다.
/// 사용자에게 켜는 건 별도 승인 사항이다(CONVENTION.md 3절).
///
/// 코드를 고치지 않고 시험해 보려고 빌드 인자로 받는다:
///   flutter run --dart-define=NOTING_ONE_LINE_INPUT=true
const bool kOneLineInputEnabled = bool.fromEnvironment('NOTING_ONE_LINE_INPUT');

/// 플래너 공유의 '스토리용' 형식(#95) — 플래너 화면의 공유 버튼 옆에 '스토리용' 버튼을 둘지.
///
/// **기본 true.** 원본 공유 버튼과 그 출력은 이 값과 무관하게 전과 같다(바이트 단위).
/// 꺼져 있으면 스토리용으로 들어가는 길 자체가 없다 — 코드를 고치지 않고 끌 수 있다:
///   flutter build appbundle --dart-define=NOTING_STORY_SHARE=false
/// 기본값을 false로 두려면 아래 `defaultValue`만 바꾸면 된다(테스트는 두 값 모두에서 돈다 —
/// test/planner_story_share_test.dart).
const bool kStoryShareEnabled =
    bool.fromEnvironment('NOTING_STORY_SHARE', defaultValue: true);

/// 하루 끝 "오늘 한 장" 카드(#99) — 밤에 그날 기록이 어느 정도 쌓여 있으면 투두 화면에 카드
/// 한 장을 띄워 오늘의 플래너를 공유하라고 권한다(알림은 아니다 — 화면 안의 카드다).
///
/// **기본 false.** 사용자의 행동에 끼어드는 변경이라 실기기에서 확인하기 전에는 내보내지 않는다
/// (CLAUDE.md 절대 규칙 4, docs/research/2026-12-12_share_loop.md 제안 2). 꺼져 있으면
/// 카드도, 띄울지 정하는 코드도, 그 계측(`share_prompt_*`)도, 기기에 적는 것도 전부 없다 —
/// 이 값을 넘기지 않고 만든 빌드의 투두 화면 · 플래너 화면은 전과 똑같이 동작한다.
/// 사용자에게 켜는 건 별도 승인 사항이다(CONVENTION.md 3절).
///
/// 코드를 고치지 않고 시험해 보려고 빌드 인자로 받는다:
///   flutter run --dart-define=NOTING_SHARE_PROMPT=true
const bool kSharePromptEnabled = bool.fromEnvironment('NOTING_SHARE_PROMPT');
