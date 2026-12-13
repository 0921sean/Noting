# PROGRESS — Noting (살아있는 진행상황)

> **매 세션 프로토콜:** 시작 시 이 파일을 먼저 읽고, 끝에 갱신한다.
> (CLAUDE.md = *고정 지침* / 이 파일 = *매 세션 바뀌는 진행상황·다음 할 일*)
> `claude -p` 는 스테이트리스라, 이 파일이 세션 간 기억이다.
> updated: 2026-12-13 (하루 플래너 이미지 헤드리스 렌더 — **PR #52 리뷰 대기, 머지 안 함. 실기기 공유 이미지와의 대조는 아직 못 했다** / PR #49는 머지됨 — main이 Flutter 3.44.2다(시스템 `flutter`를 쓸 것) / PR #50은 2026-12-12 머지됨 / 시안 브랜치 `design/target-a-prototypes`는 머지 금지)

## 지금 방향 (2026-12-12 갱신)
- **타겟 A 확정(2026-12-12): "하루를 남기는 직장인"** — 25~30세, 회사 + 퇴근 뒤 자기계발. 목적 문장: "모르는 직장인이 30일 뒤에도 매일 기록하고, 그중 일부가 매일 스토리에 하루 한 장을 공유하는 앱." 채점은 PostHog. 문서는 `docs/PRODUCT_DIRECTION.md` v2(PR #50), 접는 기준과 날짜는 그 문서 6.2절(K0 2026-12-27 … K5 2027-03-31).
- **투두 전용 앱으로 확정.** 메모는 `kMemoEnabled=false`로 **꺼둔 상태**(삭제 아님 — 코드·DB 데이터 모두 보존). 2026-07-13의 "메모와 분리해 플래너 전용으로" 방향이 실제로 실행된 것.
- 가능하면 **"개인별 개인비서가 붙은 느낌"** 지향 (단 MVP 뒤 레이어 — 출시 전제로 걸지 말 것).
- 상세 OKR·오케 코멘트: 워크스페이스 `okr/noting.md` 참조.

## 진행 중 / 다음 할 일 (우선순위)
- [ ] **PR #52 — 하루 플래너 공유 이미지 헤드리스 렌더** (이슈 #51, 리뷰 대기, 머지 안 함). `scripts/render_daily.sh 2026-12-13 out/ [--frame]` → 앱 공유 버튼과 같은 1125×2001 PNG + 스토리용 1080×1920 JPEG. 폰이 필요 없다. **앱 코드는 안 바꿨다**(`lib/` 0줄). 설명서는 `docs/RENDER_DAILY.md`.
  - **아직 안 한 것 — 실기기 공유 이미지와의 대조.** 폰이 연결돼 있지 않았고 공유본도 없었다. 승범이 같은 날짜의 공유 PNG **원본** 한 장을 주면 `scripts/render_daily_compare.py 기기.png out/planner_YYYYMMDD.png out/대조.png`로 바로 대조된다. 근거가 코드뿐인 전제 두 가지: 시간 눈금 숫자가 기기에서 Roboto로 그려진다는 것, 폰의 글자 크기 설정이 기본값이라는 것(다르면 `--text-scale`).
  - 스토리용 틀(`--frame`: 안전영역 안으로 줄이고 아래에 `Noting` 한 줄)은 이 도구에만 있다. **앱 공유 버튼에 넣는 것은 별도 PR**이고 `planner_screen.dart`를 열어야 한다(아래 "출력 불변" 항목).
  - 인스타그램 업로드는 모네 몫이다(이 레포 범위 아님). 머지 뒤 모네 쪽에서 이 명령을 부르면 된다.
  - ⚠️ **머지한 뒤 원래 체크아웃을 pull하기 전에 치울 것이 있다** — 아래 '개발 환경 메모'의 "2026-12-13 세션이 남긴 로컬 상태".
- [x] **PR #50** (문서만) — 2026-12-12 머지됨. v2의 접는 기준 K3~K5 숫자·날짜는 담당자가 제안한 값이다 — 리드가 확정했는지는 이 파일에 기록이 없다.
- [ ] **PR #49 — 머지됨(2026-12-13 02:10 KST). 남은 건 실기기 확인** (Flutter 3.19.6 → 3.44.2, AGP 8.11.1 · Gradle 8.14.3 · Kotlin 2.2.20 · Java 17, targetSdk 36). **2026-12-13에 서명 AAB를 빌드했다**(아래 세션 로그). AAB 안에서 읽은 값은 targetSdk 36 · minSdk 24 · versionCode 15, 서명 지문 일치, `jarsigner -verify` 통과, 테스트 42개 통과. 사본은 `~/Desktop/CSB/MyApps/Noting-releases/Noting-v5.3.0-sdk36.aab`.
  - **아직 안 한 것**: S24 설치·실행(로그인 유지, 할 일 추가, ▶ 타이머와 배너, 플래너 열기·공유, 설정)과 targetSdk 36에서 달라지는 동작 네 가지(화면 끝까지 그리기, 뒤로 가기 미리보기, 큰 화면 세로 고정, 알림) — 목록은 PR 본문. 폰이 연결돼 있지 않았다. `./build_release.sh`의 APK 빌드와 파일 이름도 안 봤다(스크립트가 Drive에 올리는데 그 지시는 없었다).
  - **빌드가 `android/gradle.properties`를 고친다** — Flutter 3.44.2가 빌드할 때 `android.builtInKotlin=false` · `android.newDsl=false` 두 줄을 스스로 넣는다. 안 넣어 두면 빌드할 때마다 작업 트리가 더러워져서 PR에 커밋으로 넣었다(`e093cdb`). CI는 Gradle을 돌리지 않아 이런 변화를 못 잡는다.
  - **다음 Flutter 업그레이드 때 깨진다는 예고가 떴다** — 빌드 경고: 앱과 `flutter_timezone` · `share_plus`가 Kotlin Gradle Plugin을 직접 적용하는데, 이후 Flutter에서는 빌드 실패가 된다("Built-in Kotlin"으로 옮겨야 함). 지금은 경고일 뿐이고 빌드는 된다.
  - **AAB가 23.7MB → 54.5MB로 커졌다.** 늘어난 30.8MB 가운데 27.5MB는 AGP 8이 번들에 넣는 네이티브 디버그 심볼이다(`BUNDLE-METADATA/…debugsymbols`). 기기에 설치되는 모듈(`base/`)은 23.6MB → 26.1MB. 디버그 심볼은 Play가 크래시 해석에만 쓰고 기기로 내려보내지 않는 것으로 알고 있다 — 실제 내려받기 크기는 Play Console에 올려 봐야 나온다.
  - **Play 요구는 35가 아니라 36이다**(2026-08-31부터, developer.android.com/google/play/requirements/target-sdk — 2026-12-12 확인).
- [ ] **계측 메우기 — 테스터가 쓰기 전에** (제안, 이슈 아직 없음. 크기 S) — 채점표의 첫 지표 "7일 중 기록한 날 수"를 지금은 PostHog로 **잴 수 없다**: ▶ 정지·수동 입력에 이벤트가 없다. `planner_shared`는 공유 창을 닫아도 찍힌다(share_plus 결과를 버림). 가입 경로를 묻는 문항도 없다. 설계는 `docs/research/2026-12-12_share_loop.md` 3절 "전제 0"과 `docs/PRODUCT_DIRECTION.md` 6.1절. 접는 기준 K0(2026-12-27)이 이것이다.
  - 공유 계측은 `planner_screen.dart` 69~70행을 고쳐야 한다 → **⛔ 불변 규칙 대상 파일이라 소유자 승인 먼저.** `time_recorded`는 `todo_screen.dart`만 고치면 된다.
- [ ] **"플래너 출력 불변"을 어디까지 풀지 결정** (소유자) — 스토리용 틀·이름표는 공유 버튼이 있는 `planner_screen.dart`를 열어야 한다. 기존 출력은 그대로 두고 형식을 하나 더 만드는 안. `share_loop.md` 4절에 결정할 것 3가지.
  - 2026-12-13: 스토리용 틀은 소유자가 12-12에 허용했고, 헤드리스 도구에 먼저 들어갔다(PR #52). 앱 쪽은 아직이다.
  - "불변을 테스트로 지킬지"(share_loop.md 4절 3번)에 쓸 재료가 생겼다 — 같은 도구로 **Flutter 3.19.6과 3.44.2의 플래너 그림이 픽셀 단위로 같은 것**을 확인했다(세 날짜, 다른 픽셀 0개). 다만 이 도구는 맥과 Samanco 글꼴이 있어야 해서 CI에서는 못 돈다.
- [ ] **스토어 제목 결정** — Play에서 "Noting"을 검색하면 같은 이름의 다른 앱과 Nothing 계열 앱이 먼저 나온다(2026-12-12). 제목 후보는 `docs/research/2026-12-12_positioning.md` 2절.
- [ ] **지난주 불러오기의 "불러오는 곳" 다시 보기** — 창업자 기록에서는 어제와 이름이 같은 행이 48.0%, 7일 전과 같은 행이 35.6%였다(월요일만 7일 전이 우세). 한 사람 자료라 바로 바꾸지 말고, `template_applied` 뒤에 지운 할 일 수를 먼저 볼 것. `docs/research/2026-12-12_founder_data.md` 6절.
- [x] **targetSdk 33 → 요구 수준 확인** (2026-12-12) — 요구는 **36**으로 확인했고, 올리는 변경은 PR #49에 있다(위 항목). 2026-12-11에 만든 AAB(targetSdk 33)는 Play에 올릴 수 없다.
- [ ] **지난주 같은 요일 불러오기 — 실기기 확인** (#44, PR #45 **머지됨** 2026-12-11) — 첫 출시 범위의 유일한 신규 기능. 로직·메뉴 위젯 테스트는 통과했지만 **실기기와 실제 Supabase에서는 한 번도 안 돌렸다.** 확인 순서 6단계는 PR #45 본문 "머지 전 실기기 확인 순서"(머지는 됐지만 확인은 아직 — **Play에 올리기 전에 볼 것**). 특히 볼 것: 불러온 순서가 앱을 껐다 켜도 같은지, 메뉴로 옮긴 `밀린 할 일 가져오기`가 전과 같은지, 코치마크가 메뉴 버튼 위에 뜨는지.
  - **밀린 할 일 가져오기가 한 번 누르기 → 두 번 누르기로 바뀌었다**(아이콘 → 메뉴). 리드가 한 번 누르기를 원하면 길게 누르기 단축을 붙이기로 PR에 적어 뒀다.
  - 문서(PRODUCT_DIRECTION 4절)의 "할 일 + 시간 기록 복사"는 v2에서 "할 일만 복사"로 고쳤다(PR #50).
- [ ] **제품 방향 문서 — 로컬 원본 stash 처리 결정만 남음** (#42, PR #43 머지됨 2026-12-11) — `docs/PRODUCT_DIRECTION.md`, `docs/PRODUCT_INPUT_from_monet.md`. 레포가 공개라 개인 식별정보 6곳을 플레이스홀더로 바꿨다(위치·종류는 PR #43 본문). **원본은 이 맥의 로컬 stash에만 있다**(`git stash list`의 "LOCAL-ONLY 원본 백업"). ⚠️ 그 stash를 꺼내 그대로 커밋하면 지운 값이 다시 올라간다. 리드가 원본이 필요 없다고 하면 `git stash drop`.
- [ ] **이 파일 아래 세션 로그(2026-11-01)에 친구의 이메일 주소 전체가 공개돼 있다** — 제3자 정보다. 이번 지시 범위 밖이라 그대로 뒀다. 파일에서 지워도 git 기록에는 남으므로, 지울지·기록까지 정리할지 소유자 결정 필요.
- [ ] **할 일이 1000개를 넘으면 최신 날짜가 안 보일 수 있음** — 코드상 추론(재현 안 함, DB 확인 안 함). `readAllTodos`는 개수 제한 없이 날짜 오름차순으로 전부 읽는데, Supabase API는 기본으로 한 번에 1000행까지만 돌려준다. 넘으면 **가장 최근 날짜부터** 잘린다. 소유자 기록이 7개월치라 근처일 수 있다. 모네가 읽기 뷰로 `noting_todos` 행 수를 세면 바로 확인된다. 넘었거나 가까우면 최근 N주만 읽게 바꿔야 한다.
- [ ] **외부 비서(모네) 타이머 통로 적용** (#40) — `openclaw.start_timer` / `stop_timer` SQL과 검증 절차까지만 만들었다. **프로덕션 DB에는 적용하지 않았다.** 사용자가 SQL Editor에서 `supabase/openclaw_timer_DRYRUN.sql`(롤백으로 끝남) → `openclaw_timer.sql` 순서로 돌린다. 적용 뒤 실기기 확인 4단계는 [docs/OPENCLAW_WRITE_PATH.md](docs/OPENCLAW_WRITE_PATH.md) 6.3절. 로컬(PGlite) 검증은 통과했지만 실제 Supabase와 실제 앱 화면에서는 아직 안 봤다.
  - **앱이 켜진 동안에는 비서가 시작·종료한 타이머가 화면에 반영되지 않는다** — 앱은 시작할 때(`_load`)만 열린 기록을 읽는다. 비서가 멈춘 타이머를 앱에서 ⏹로 또 누르면 끝 시각이 덮어써진다. 고치려면 앱이 화면으로 돌아올 때 열린 기록을 다시 읽어야 한다(앱 변경 — 할지 사용자 결정 필요).
  - 비서 쪽 스크립트(워크스페이스 `noting/time_write.py`)에 시작·종료 명령 추가 — 레포 밖이라 안 건드렸다.
  - 기존 `log_time`/`delete_time` SQL과 읽기 뷰 정의는 **여전히 레포에 없다**(모네 워크스페이스에만 있음). 구조는 위 문서 2절에 적어 뒀다. 원본을 레포로 옮길지는 사용자 결정(레포가 공개).
- [ ] **UI 미검증 — 남은 것** (전부 S24에 설치는 돼 있음, 2026-11-14 빌드)
  - **밀린 할 일 가져오기의 순서 유지**(#35) — 제가 실기기에서 확인하진 않았다. 사용자가 직접 써보고 "잘 되는 것 같다"고 해서 테스트를 중단함(2026-11-14).
  - **자정 넘긴 시간 기록 분할**(#35) — **수동 입력 경로는 실기기 확인 완료**(2026-11-14): 시작 23:53·종료 오전 11:53으로 넣자 "자정을 넘겼나요?"가 떴고, "시간 다시 고르기"는 저장 없이 닫혔으며 "다음날로 기록"은 14일 `23:53~23:59` + 15일 같은 이름 할 일 `00:00~11:53`으로 나뉘었다. **타이머를 실제로 자정 넘겨 멈추는 경로와 기존 기록 수정 경로는 미확인**(사용자 요청으로 중단).
  - **로그인 화면**(이메일 형식 검증 + 비번재설정 문구) — 로그인된 상태라 화면이 안 떠서 미검증. 확인하려면 로그아웃 필요(비번 재입력해야 함).
- [ ] **이미 저장된 자정 넘김 기록 정리** — #35는 *앞으로 들어오는* 기록만 나눈다. 예전에 `23:00~01:30`처럼 저장된 기록은 여전히 플래너에서 안 보인다(`planner_screen.dart`가 `e > s`로 거름). 플래너는 ⛔ 출력 불변 대상이라 손대지 않았고, 기존 데이터를 한 번 훑어 나누는 쪽이 안전하다. 사용자에게 할지 물어봤고 **답은 아직 없음.**
- [x] **버전 bump** (2026-12-11, #46) — `5.2.0+14` → `5.3.0+15`. #35·#38(버그 수정)에 #44(새 기능)가 더해져 MINOR.
- [x] **타이머를 00:00 정각 분에 멈추는 경우** (2026-11-19) — `_stopTimer`도 수동 입력·수정 경로처럼 끝 `00:00`을 `23:59`로 닫는다(00:00에 시작해 같은 분에 멈춘 경우는 제외). 예전엔 `23:xx~00:00`으로 저장돼 플래너에 안 보였다. **실기기 확인은 안 함**(자정 정각에 눌러야 재현).
- [ ] **시간 기록 있는 미완료 할 일이 매번 다시 복사될 수 있음** — 코드상 추론(재현 안 함). 가져오기는 시간 기록이 달린 할 일을 복사하고 원본은 미완료로 남긴다. 복사본을 다른 날 완료해도 원본은 계속 미완료라, 대상 날짜에 같은 이름이 없으면 다음 가져오기 때 또 복사된다. 원본을 어떻게 닫을지 정해야 한다.
- [ ] **친구에게 새 APK 전달** — 친구가 가진 건 아직 **메모 있는 50MB 버전**. 지금 건네면 19MB·투두 전용이고, 서명이 같아 **삭제 없이 덮어쓰기** 된다. 메모 탭이 사라지는 거라 미리 한마디 필요.
- [ ] **출시를 막는(blocking) 에러들 해결** ← *구체 목록은 본인/#noting 채널이 채울 것* (지금 미기재)
- [ ] **Flutter 3.19.6 → 3.44.2 (이슈 #10 재오픈)** — PR #49. 맨 위 항목 참조.
- [ ] 개인정보처리방침 + 이용약관 (Play Store 필수)
- [ ] **APK → AAB 전환** — **서명된 AAB 첫 빌드는 됐다**(#46, 아래 세션 로그). 남은 것: Play Console 업로드(소유자 몫, 위 targetSdk 항목 먼저)와 `build_release.sh`에 AAB를 넣을지 결정. 스크립트는 여전히 직접 배포용 arm64 APK(19MB)만 만들고, AAB는 `fvm flutter build appbundle --release`로 따로 빌드한다.
- [ ] (뒤 레이어) "개인비서 붙은 느낌" 기능

### ⚠️ 메모를 다시 켤 경우 (`kMemoEnabled = true`) 반드시 함께 할 것
메모 UI를 끄면서 아래 경합 결함들이 "도달 불가" 상태가 됐을 뿐, **코드는 그대로다 — 켜면 같이 살아난다.** 상세는 [Epic #23 종료 코멘트](https://github.com/0921sean/Noting/issues/23) 참조.
- `home_screen._reorderCategory` — `CategoryService.setAll`이 전체 삭제→재삽입이라 2회 겹치면 **카테고리 소실 가능** (가장 위험)
- `_addCategory` 중복 insert / `_confirmDeleteCategory` pre-await 인덱스 + 비원자적 노트 이동 / `_loadAll` stale-guard 없음
- `note_detail` — 삭제 왕복 중 뒤로가기 시 `onPopInvoked`의 `_saveEdit`이 **삭제된 노트에 update**

## 개발 환경 메모 (하마) — 2026-11-01 갱신
- ⚠️ **릴리스 서명 키 필수.** `android/app/upload-keystore.jks` + `android/key.properties`가 없으면 릴리스 빌드가 *실패*한다(의도된 동작 — 예전엔 조용히 디버그 키로 서명됐다). gitignore라 레포엔 없음. 백업: `~/Desktop/CSB/MyApps/Noting-password/`. **백업할 때 '이동'하지 말고 '복사'할 것** — 실제로 옮겨서 빌드가 깨진 적 있음. 백업이 원본과 같은 디스크라 다른 매체에도 하나 더 두는 게 좋다.
- **서명 지문**: `282d14b7c684f23deb8cfe025af4ad80ad1ac385e0c9e693b0a152e71a81de22`. 확인: `apksigner verify --print-certs <apk>` (`CN=Android Debug`가 나오면 잘못된 빌드).
- **apksigner/keytool/jarsigner/`gradlew`엔 JAVA_HOME 필요** — `export JAVA_HOME=/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home` (시스템 PATH에 java 없음). keystore 비밀번호는 `-storepass:env 변수이름`으로 넘기면 화면과 프로세스 목록에 남지 않는다.
- **AAB의 targetSdk 읽는 법이 바뀌었다(AGP 8)** — `build/app/intermediates/bundle_manifest/…`는 이제 없다. AAB에서 `base/manifest/AndroidManifest.xml`과 `base/resources.pb`를 꺼내 zip 하나로 묶고 `~/Library/Android/sdk/build-tools/36.0.0/aapt2 dump xmltree --file AndroidManifest.xml <그 zip>`으로 읽는다(2026-12-13에 이렇게 읽었다).
- 이 맥(hazelnut, Apple Silicon)에서 **릴리스 빌드에 Rosetta 필요** (Flutter 3.19.6의 gen_snapshot이 darwin-x64). 설치 완료됨. 근본 해결은 이슈 #10(Flutter 업그레이드) — Flutter 3.44.2의 gen_snapshot은 arm64가 든 유니버설 바이너리다(`lipo -archs`로 확인, 2026-12-13). 빌드에 쓰이는 다른 도구까지 다 본 건 아니다.
- **디스크 — 툴체인이 바뀐 뒤 첫 AAB 빌드는 6.6GB를 쓰고 `No space left on device`로 실패했다**(2026-12-13 실측: 여유 6.7GB → 117MB, 4분 7초). 쌓인 곳: `~/.gradle` +4.0GB(Gradle 8.14.3 배포본 0.7GB, 의존성·변환 캐시 3.3GB), 레포 `build/` 0.6GB(다 되면 1.2GB), **스왑 파일 2GB**. 이 맥은 RAM이 8GB인데 Gradle 힙이 `-Xmx4G`라, 빌드 중에 스왑 파일이 1GB씩 새로 생긴다 — 2026-12-11에 "어디에 쌓였는지 모르겠다"던 부분의 일부가 이것으로 보인다(그때 실측은 한 번에 2.9GB). 캐시가 찬 뒤 이어서 돌린 빌드는 0.64GB만 썼다. **캐시가 차 있으면 4GB, 캐시가 비었거나 툴체인을 바꿨으면 10GB를 두고 시작할 것.**
  - 빌드가 끝나면 `build/app/intermediates`(1.0GB)는 지워도 된다 — 다시 빌드하면 생긴다. 2026-12-13에 지웠다.
  - **빌드 뒤 Gradle 데몬을 내릴 것**: `cd android && ./gradlew --stop`(JAVA_HOME 필요). 안 내리면 3시간 동안 떠서 메모리를 쥔다.
  - ⚠️ **데몬이 내려갈 때 Gradle이 오래 안 쓴 배포본을 스스로 지운다.** 2026-12-13에 `~/.gradle/wrapper/dists`의 `gradle-7.6.3-all`(main이 쓰는 버전, 455MB)과 `gradle-8.11.1-all`(722MB)이 그렇게 사라졌다. **main에서 다음에 빌드하면 7.6.3을 다시 받는다**(자동). `gradle-9.1.0-all`(741MB, 2026-06-07 날짜)은 남아 있는데 이 프로젝트는 쓰지 않는다 — 다른 프로젝트 것일 수 있어 건드리지 않았다.
- ⚠️ **2026-12-13 갱신 — #49가 머지돼 main의 `.fvmrc`가 3.44.2다. 이제 main에서도 시스템 `flutter`를 쓴다.** 바로 아래 항목의 "main에서는 `fvm flutter`만 쓴다"는 옛말이다. fvm에는 여전히 3.19.6만 있고 `.fvm/flutter_sdk` 링크도 3.19.6을 가리킨다 — **main에서 `fvm flutter …`를 치면 3.44.2 설치가 시작된다**(`build_release.sh`도 fvm이 있으면 그렇게 부른다). 2026-12-13에 main 기준 브랜치에서 시스템 `flutter`로 `pub get` · `analyze` · `test`(60개) · `build bundle`을 돌렸다.
- **2026-12-13 세션(PR #52)이 남긴 로컬 상태 — 정리 필요**
  - 작업은 임시 워크트리 `build/wt_3196`에서 했다(로컬 브랜치 `feat/#51-daily-render-wt` → 원격 `feat/#51-daily-render`). `build/` 아래라 `flutter clean`을 하면 폴더가 사라진다. 커밋은 전부 푸시돼 있어 잃는 것은 없고, 그 뒤 `git worktree prune`으로 등록만 지우면 된다. 직접 치우려면 `git worktree remove --force build/wt_3196`. 이 워크트리에는 gitignore 파일 사본(`lib/config.dart`, Samanco 글꼴)도 들어 있다.
  - **원래 체크아웃(레포 루트)에는 로컬 브랜치 `feat/#51-daily-render`가 체크아웃돼 있고(커밋 없음 — main과 같은 커밋), 초안 파일 네 묶음이 untracked로 남아 있다**: `tool/`, `scripts/`, `test/render_daily_test.dart`, `docs/render_daily/`. 워크트리로 옮기기 전의 사본이라 PR의 최종본보다 오래됐다. **#52가 머지된 뒤 main을 pull하기 전에 이 넷을 지워야 한다** — 안 지우면 pull이 "untracked working tree files would be overwritten"으로 멈춘다. `git switch main` 뒤 그 로컬 브랜치도 지우면 된다(`git branch -D 'feat/#51-daily-render'`). 세션 도중에 작업 폴더가 워크트리로 바뀌어서 원래 체크아웃은 그대로 두었다.
  - 번들이 두 곳의 `build/render_daily/`에 약 100MB씩 있다(지워도 된다 — 다음 실행 때 다시 생긴다). **디스크 여유: 시작 2.9GB → 끝 2.3GB.**
  - 2026-12-12, 2026-12-13 결과 그림 사본: `~/Desktop/CSB/MyApps/Noting-releases/daily-render/`(레포 밖). 실제 하루 기록이라 레포에는 올리지 않았다.
- **Flutter가 두 벌이다**: FVM 핀(main은 3.19.6, `.fvm/flutter_sdk`)과 시스템 `flutter`(3.44.2, `/opt/homebrew/share/flutter`). main에서는 `fvm flutter`만 쓴다. PR #49 브랜치는 `.fvmrc`가 3.44.2인데 **fvm에는 3.44.2가 없다** — 그 브랜치의 빌드·analyze·test는 전부 시스템 `flutter`(같은 3.44.2)로 돌렸다. **브랜치를 오간 뒤에는 `pub get`을 다시** 돌려야 `.dart_tool`과 `android/local.properties`가 그 브랜치의 SDK를 가리킨다(main에서는 `fvm flutter pub get`, #49 브랜치에서는 `flutter pub get`).
  - ⚠️ **#49 브랜치에서 `fvm flutter …`를 치면 fvm이 묻지 않고 3.44.2를 설치하기 시작한다**(`--version`만 쳐도). 2026-12-13에 실수로 한 번 시작돼 1GB가 줄었고, 중단된 설치본(`~/fvm/versions/3.44.2`)은 지워 원래대로 돌려놨다. fvm에 무엇이 있는지는 `ls ~/fvm/versions`로 볼 것.
  - `build_release.sh`는 fvm이 있으면 `fvm flutter`를 부른다. **#49를 머지한 뒤 첫 릴리스 빌드 때 fvm이 3.44.2를 설치한다**(3.19.6 설치본이 3.7GB다 — 그만큼의 여유가 필요하다). 머지 뒤에는 3.19.6 설치본을 지워 자리를 낼 수 있다(소유자 결정).
- **Gradle 캐시(`~/.gradle/caches`)**: 2026-12-13에 PR #49 빌드로 채워졌다(3.4GB, Gradle 8.14.3 · AGP 8.11.1용). main(Gradle 7.6.3 · AGP 7.3)용 캐시와 배포본은 없다 — main에서 빌드하면 새로 받는다.
- `docs/research/raw/`(리뷰 원자료 CSV, 회사명이 든 범주 키워드 파일)는 gitignore 대상이다(PR #50 머지로 `.gitignore` 줄이 main에 들어왔다). 그래도 `git add -A`보다 경로를 지정해서 add 할 것.
- 화면을 PNG로 뽑는 도구는 `design/target-a-prototypes` 브랜치의 `test/proto/`에 있다(`fvm flutter test test/proto/` → `build/proto_out/`). 맥 시스템 글꼴을 쓰므로 CI에서는 못 돈다. 플래너 시간 눈금 숫자는 테스트 엔진이 못 그려 덧그린다(`docs/IMPOSSIBLE.md` 4번). **플래너 공유 이미지만 필요하면 `scripts/render_daily.sh`를 쓸 것**(PR #52) — 눈금 숫자까지 엔진이 그린다.
- 리뷰 수집 도구(`google-play-scraper`)를 두던 `build/research_tools/`는 **지금 없다**(2026-12-13의 `flutter clean`이 `build/`를 통째로 지웠다). 다시 설치하는 명령은 `docs/research/2026-12-12_reviews.md`에 있다. 스크립트는 `docs/research/scripts/`.
- `adb`는 PATH에 없음 → `~/Library/Android/sdk/platform-tools/adb` 직접 사용.
- **6월 이전 APK를 쓰던 기기는 1회 제거 후 설치 필요** (디버그 키 → 릴리스 키 전환으로 서명 불일치). 그 이후로는 덮어쓰기 업데이트 정상 — S24에서 확인함.
- 실기기 설치 시 폰 Play Protect가 `INSTALL_FAILED_VERIFICATION_FAILURE`로 막음 → 폰에서 "무시하고 설치" 눌러 통과. (adb로 verifier 끄는 건 지양)
- 폰: Galaxy S24 Ultra(SM-S928N), 패키지 `com.csb.noting`.

## 안정 완료된 것 (요약 — 상세는 CLAUDE.md '현재 상태')
- 가입/로그인/인증/계정삭제, PostHog 6이벤트, AI 자동분류(Edge Function), 다기기 동기화, 사용법 가이드.

## 최근 세션 로그 (최신이 위)
- **2026-12-13 (저녁)** — 리드(모네) 지시: 하루 플래너 공유 이미지 헤드리스 렌더. 이슈 #51, **PR #52 리뷰 대기, 머지 안 함.** 앱 코드 변경 없음.
  - **만든 것**: `scripts/render_daily.sh 날짜 out/ [--frame]`. 소유자 전용 읽기 뷰(`openclaw.todos` · `time_records`)에서 하루치를 읽어, 실제 `PlannerScreen`을 띄우고 공유 버튼이 찍는 RepaintBoundary를 같은 `toImage(pixelRatio: 3.0)`로 찍는다. 1125×2001 PNG, 그것을 자르지 않고 맞춘 1080×1920 JPEG, 선택으로 스토리용 틀 JPEG. 테마는 `NotingApp`에서 꺼내 쓰고, 행 해석은 `fromMap`, 순서는 앱과 같다. 플래너 쪽 파일은 한 줄도 안 바꿨다.
  - **12-12에 못 그린 시간 눈금 숫자를 풀었다** (`docs/IMPOSSIBLE.md` 12-12 4번에 "해결" 표시). `flutter test`는 엔진에 `--use-test-fonts`를 고정으로 넘기고, 그 상태에서는 글꼴 이름 없는 글자가 무엇을 등록해도 네모다(Roboto를 여섯 이름으로 등록해도 폭이 16.0 그대로). 같은 엔진 `flutter_tester`를 그 옵션 없이 직접 돌리면 `.AppleSystemUIFont` 이름에 Roboto를 등록하는 순간 폭이 8.98로 바뀐다. 그래서 `flutter build bundle` → `flutter_tester` 직접 실행으로 갔다. 글꼴이 실제로 바뀌었는지는 실행할 때마다 폭으로 확인하고, 아니면 그리지 않고 실패한다.
  - **검증**
    - 2026-12-12, 2026-12-13 실제 데이터와 예시 데이터로 뽑았다. 6~15초(번들이 있으면 5.7 · 6.1초, 코드가 바뀐 뒤 첫 실행 14.8 · 15.4초). 같은 입력 두 번 → 바이트 단위로 같다.
    - **Flutter 3.19.6 엔진과 3.44.2 엔진의 그림이 픽셀 단위로 같다**(세 날짜, 2,251,125픽셀 중 다른 픽셀 0개). #49 머지 직전 커밋(`99342db`)을 워크트리로 꺼내 `~/fvm/versions/3.19.6`의 flutter를 직접 불러 같은 도구를 돌렸다(`fvm` 명령은 안 썼다). 비교 도구가 다른 그림을 다르다고 하는지도 봤다(다른 날짜끼리 4.95%).
    - `flutter test` 60개 통과(신규 18), `flutter analyze` 에러 0 · 경고 0 · info 115건(main과 같다).
    - 테스트가 결함 하나를 잡았다: 잘린 글꼴 파일을 읽을 때는 통과시키고 나중에 터지던 것 → 읽는 시점에 확인하도록 고쳤다.
  - **못 한 것 — 실기기 공유 이미지와의 대조.** `docs/IMPOSSIBLE.md` 2026-12-13 1번. 폰 미연결(`adb devices` 빈 목록), 이 맥과 모네 작업 폴더에서 1125×2001 공유본을 못 찾았다. 3.19.6과 같다는 것은 "엔진 버전이 달라도 같다"는 확인이지 "기기와 같다"는 확인이 아니다.
  - **겪은 것**: 번들 출력 폴더를 상대 경로로 빌드했다가 절대 경로로 바꾸자 Flutter 빌드 캐시가 에셋 묶음에서 Samanco를 빠뜨렸다(한 번 더 빌드하면 채워진다 — 세 번 빌드해 순서를 확인했다). 스크립트가 번들이 온전한지 보고 한 번 더 빌드하게 했다.
  - **결과물**: `~/Desktop/CSB/MyApps/Noting-releases/daily-render/`에 `planner_20261212.png` · `_story.jpg` · `_story_framed.jpg`, `planner_20261213.*` 같은 세 개. 12-13은 17:47 KST 시점의 기록이다(하루가 끝나기 전). 레포와 PR에는 올리지 않았다 — PR의 그림은 지어낸 하루(`docs/render_daily/sample_day.json`)다.
  - **이 세션이 맥에 남긴 것**은 위 '개발 환경 메모'의 "2026-12-13 세션이 남긴 로컬 상태". 요약: 임시 워크트리 `build/wt_3196`, 원래 체크아웃의 untracked 초안 파일 넷과 빈 로컬 브랜치, 디스크 0.6GB.
- **2026-12-13** — 리드(모네) 지시: PR #49 빌드 검증. **빌드 성공(두 번째 시도), 리뷰 대기, 머지 안 함.** 결과는 PR #49 코멘트에도 있다.
  - **순서**: 여유 6.7GB 확인 → `chore/#10`에 `origin/main` 머지(충돌 없음 — main의 8커밋은 문서, #49는 빌드 설정이라 겹치는 파일이 없다. 리뷰 중인 PR이라 force-push가 필요한 리베이스는 피했다) → `flutter clean` → `flutter build appbundle --release`(시스템 Flutter 3.44.2, JDK 17.0.19).
  - **1차 시도는 디스크 부족으로 실패**(4분 7초, 여유 6.7GB → 117MB). 코드·Gradle 설정 오류는 로그에 없었다. Gradle 스크립트 평가, Dart AOT(ABI 3개), javac, 리소스 링크, `jni`의 CMake 빌드까지 지나고 `mergeReleaseNativeLibs`에서 멈췄다. 어디에 쌓였는지는 위 '개발 환경 메모'.
  - **2차 시도 성공**(70초). `flutter clean`을 다시 하지 않고 1차 산출물 위에서 이어 빌드했다. 여유가 1GB 밑으로 가면 빌드를 멈추는 감시 스크립트를 붙였고 발동하지 않았다(최저 2.76GB).
    - **그래서 "clean 뒤 한 번에 끝난 빌드"는 아니다.** 1차에서 쓰다 만 단계가 온전한지 따로 봤다: AAB 안 `.so` 12개의 ELF 헤더·섹션 테이블이 오류 없이 읽힘, 병합된 `libapp.so` 3개가 원본과 바이트 단위로 같음, dex 2개 체크섬 정상(`dexdump -c`), `unzip -t` 오류 없음. clean부터 한 번에 도는지는 확인하지 못했다 — clean 빌드를 다시 하기엔 여유(3.4GB)가 리드 기준(4GB)에 못 미쳤다.
  - **AAB**: **57,182,138 bytes(54.5MB, Flutter 표기 57.2MB)**, ABI는 arm64-v8a · armeabi-v7a · x86_64, 파일 SHA-256 `41a4891c0ecda95fe2132a76629ac6f8112be5faf186221169f34951592d1fc6`.
    - 사본: `~/Desktop/CSB/MyApps/Noting-releases/Noting-v5.3.0-sdk36.aab`(빌드 원본과 `cmp` 동일). 빌드 원본은 `build/app/outputs/bundle/release/app-release.aab`(`flutter clean`하면 사라진다). Drive에는 올리지 않았다.
    - **AAB 안의 매니페스트에서 읽은 값**: `targetSdkVersion 36` · `minSdkVersion 24` · `compileSdkVersion 36` · `versionCode 15` · `versionName 5.3.0` · 패키지 `com.csb.noting`. `debuggable` · `testOnly` 없음. 번들 메타의 AGP 버전 8.11.1.
    - 12/11 AAB(23.7MB)보다 30.8MB 크다. 27.5MB가 디버그 심볼, `base/lib`이 21.4 → 23.5MB(새 엔진 + `libdartjni.so` · `libdatastore_shared_counter.so` 추가), 난독화 맵이 0.1 → 0.8MB.
  - **서명 — 일치, 이번에는 keytool·jarsigner로 직접 봤다**(12/11에는 못 했던 것).
    - `keytool -list -v -keystore android/app/upload-keystore.jks`의 SHA-256 = `keytool -printcert -jarfile <AAB>`의 SHA-256 = `282d14b7c684f23deb8cfe025af4ad80ad1ac385e0c9e693b0a152e71a81de22`. 인증서 소유자는 개발자 이름이다(`CN=Android Debug` 아님). 알고리즘 SHA256withRSA.
    - `jarsigner -verify` → **`jar verified.`** 함께 나온 경고 네 종류는 12/11 AAB에서도 같은 종류로 나온다(이 PR로 생긴 게 아니다): 자체 서명 인증서(업로드 키는 원래 그렇다), 타임스탬프 없음, POSIX 권한 속성, "JarFile과 JarInputStream으로 읽은 내용이 다를 수 있음"(둘 다 "매니페스트가 JarInputStream으로는 안 보인다"가 첫 줄이고, 그 아래 나열되는 항목은 서로 다르다 — 새 AAB는 `BUNDLE-METADATA` 항목들). Play가 이 AAB를 받는지는 올려 봐야 안다 — 12/11 AAB도 올린 적이 없다.
  - **테스트**: `flutter test` 전체 42개 통과(파일 4개). `flutter analyze` 에러 0 · 경고 0 · info 115건(PR 본문과 같다).
  - **PR에 커밋 하나 추가**(`e093cdb`): 빌드가 `android/gradle.properties`에 스스로 넣은 두 줄. 위 '다음 할 일'의 PR #49 항목 참조.
  - **이 세션이 맥에 남긴 것 / 바꾼 것**
    - `~/.gradle`: 1.9GB → 4.8GB. Gradle 8.14.3 배포본과 캐시가 생겼고, **Gradle이 `gradle-7.6.3-all` · `gradle-8.11.1-all` 배포본을 스스로 지웠다**(내가 `gradlew --stop`으로 데몬을 내릴 때 일어났다. 직접 지운 건 아니다). main에서 빌드하면 7.6.3을 다시 받는다.
    - `flutter clean`으로 레포 `build/`가 비워졌다. 12/11 AAB의 `build/` 사본(`build/app/outputs/flutter-apk/Noting-v5.3.0.aab`)도 같이 사라졌지만 **같은 파일이 `Noting-releases/Noting-v5.3.0.aab`에 있다**(SHA-256 `2f042156…9a12`, 12/11 기록과 일치). `build/research_tools/`(리뷰 수집 도구, "지워도 됨"이라 적혀 있던 것)도 지금 없다.
    - **실수 하나**: 버전을 확인하려고 `fvm flutter --version`을 쳤다가 fvm의 3.44.2 자동 설치가 시작됐다. 중단된 설치본과 잠금 파일은 지워서 fvm에는 다시 3.19.6만 있다. fvm의 git 캐시(`~/fvm/cache.git`)는 그때 갱신된 채로 남았다(약 0.2GB 늘어난 것으로 보인다).
    - 스왑 파일 2개(각 1GB)가 1차 빌드 중에 생겼다(파일 시각 01:42 · 01:44 기준). macOS가 알아서 줄이거나 재시동하면 없어진다.
    - **디스크 여유: 시작 6.7GB → 끝 3.4GB.**
  - **안 한 것**: 실기기 설치·실행(폰 미연결), `./build_release.sh`의 APK 빌드, clean부터 한 번에 끝나는 빌드, Play Console 업로드, 머지.
- **2026-12-12** — 리드(모네) 지시: 타겟 A 확정 뒤 다음 단계. Epic #48(문서) + 이슈 #10 재오픈(Flutter). **PR #50, #49 둘 다 리뷰 대기, 머지 안 함.** 앱 동작을 바꾸는 변경은 #49뿐이다.
  - **A-1 경쟁 앱 리뷰** (`docs/research/2026-12-12_reviews.md`): Google Play 한국어 리뷰 18,040건. 열품타 11,377 · 도트타이머 593 · 플랜트리 10 · 타임북 0 · TENS 0, 비교군으로 투두메이트 3,207 · 마이루틴 2,853을 더했다. 열품타 리뷰의 28.0%에 공부·학교 말, 0.14%에 직장 말(199 대 1). 직장 말이 나온 55건을 다 읽으니 자기 근무 이야기는 37건, 그중 마이루틴 17건이 교대·불규칙 근무자였다. 작성자 이름은 저장하지 않았다.
  - **A-2 창업자 기록** (`…_founder_data.md`): 221일 중 213일 기록. 근무 첫 기록 뒤 시간의 66.5%가 근무, 퇴근 뒤 기록 중앙값 2.1시간. 이름 재등장 75.0%. 어제 일치 48.0% 대 7일 전 35.6%. 그만둔 적이 없는 사람이라 **이탈 이유는 이 자료에서 안 나온다.**
  - **B 공유 루프** (`…_share_loop.md`): 실제 `PlannerScreen`을 그려서 쟀다 — 출력 1125×2001px(9:16과 1px 차이), 1080×1920 기준 날짜 줄이 상단 250px 구역 안, 하단 340px 구역 32px 침범, 마지막 시간 줄 44%가 걸림, 앱 이름 없음. 시안 2개와 제안(계측 → 스토리 틀 → 하루 끝 카드 → 주간 한 장). 매일 연속 기록 숫자는 넣지 않기를 권했다. **앱 코드는 안 바꿨다.**
  - **C 포지셔닝** (`…_positioning.md`): 3방향 문구(짧은 설명 55~64자, 학생 말 0건)와 첫 화면 스크린샷. 시안 위젯은 `design/target-a-prototypes` 브랜치에만 있다(PR 없음, 머지 금지). `OnboardingScreen`에 `variant`를 넘기면 시안 문구가 나오고, 안 넘기면 지금 화면 그대로다.
  - **A-3 PRODUCT_DIRECTION v2**: 타겟 A 확정, 7절 Q1 해결, 지표 정의, 접는 기준 K0~K5. 쓰다가 확인한 것 — **시간 기록 이벤트가 없어 채점표 첫 지표를 못 잰다.**
  - **D Flutter 업그레이드 (PR #49)**: 3.19.6 → 3.44.2. `flutter_timezone` 1.0.8이 새 Flutter에 없는 클래스를 써서 4.1.1로 올렸고, 알림 플러그인이 요구하는 디슈가링을 켰다. AGP·Gradle·Kotlin은 Flutter 3.44.2가 경고 없이 받는 가장 낮은 조합으로 맞췄다(템플릿 기본값인 AGP 9는 플러그인들이 아직 옛 문법을 써서 피했다). 로컬에서 analyze 에러·경고 0, 테스트 42개 통과, CI 초록. **빌드는 안 했다.**
  - **못 한 것**은 `docs/IMPOSSIBLE.md`에 9건: 세 앱의 리뷰 500개, App Store 피드(한국 스토어만 빈 응답), #49 빌드, 시간 눈금 글자 렌더, 실제 인스타그램 화면 확인 등.
  - 세션 중 디스크 여유가 3.5GB → 8.2GB로 늘었다(이유 모름). 그래도 빌드는 지시대로 하지 않았다.
- **2026-12-11 (후속)** — 버전 bump + Play용 서명 AAB 첫 빌드 (이슈 #46, PR 리뷰 대기, 머지 안 함). 리드(모네) 지시. 앱 코드 변경 없음.
  - **AAB**: `fvm flutter build appbundle --release`, ABI는 arm64-v8a·armeabi-v7a·x86_64. **24,881,468 bytes(23.7MB)**, 파일 SHA-256 `2f0421561d288488418aa29dcb9a97844641c4bdf43db21a70ccc547d2b89a12`.
    - 경로: `build/app/outputs/flutter-apk/Noting-v5.3.0.aab` (직접 배포용 APK를 두던 폴더. 빌드 원본 `build/app/outputs/bundle/release/app-release.aab`와 바이트 단위로 같다).
    - ⚠️ `build/`는 gitignore이고 `flutter clean`을 하면 사라진다. **이 맥에만 있다 — Drive에는 올리지 않았다**(지시).
  - **서명 대조 — 일치.** AAB의 서명 인증서(`META-INF/UPLOAD.RSA`) = `android/app/upload-keystore.jks` 안의 인증서 = 위 '개발 환경 메모'의 지문 `282d14b7c684f23deb8cfe025af4ad80ad1ac385e0c9e693b0a152e71a81de22`(SHA-256). 디버그 인증서 아님. `key.properties`의 `storeFile`도 같은 파일을 가리킨다.
    - ⚠️ **keytool로는 하지 못했다.** 무인 세션이라 keytool 실행 승인을 받을 수 없었다. 대신 `fvm flutter test`로 도는 일회용 Dart 스크립트가 두 파일에서 인증서를 직접 꺼내 비교했다(스크립트는 지웠다). **인증서가 같은지만 본 것**이고, 서명 자체가 유효한지(`jarsigner -verify`)는 확인하지 않았다.
    - keytool로 다시 보려면(JAVA_HOME은 위 메모): `keytool -printcert -jarfile build/app/outputs/flutter-apk/Noting-v5.3.0.aab` 와 `keytool -list -v -keystore android/app/upload-keystore.jks` 의 SHA256 줄을 비교.
  - **targetSdkVersion = 33** (minSdk 23, versionCode 15, versionName 5.3.0). 이 빌드의 `build/app/intermediates/bundle_manifest/release/AndroidManifest.xml`에서 읽었다. Play 요구 수준과의 차이는 위 '다음 할 일' 첫 항목.
  - **검증**: analyze 에러·경고 0(info 14건 — main과 동일), 테스트 42개 통과(로컬). CI 결과는 PR 체크에. 실기기 설치·Play Console 업로드는 안 했다.
  - 디스크가 차서 복사가 한 번 실패했다. 잘린 복사본을 지우고, 이번 빌드가 만든 중간 산출물(`build/app/intermediates` 아래 4개 폴더, 264MB — 다시 빌드하면 생긴다)을 지운 뒤 다시 복사했다. 세션 끝 여유 약 350MB.
- **2026-12-11** — 리드(모네) 야간 지시 2건. 둘 다 PR 리뷰 대기, 머지 안 함.
  - **제품 방향 문서 추가 (이슈 #42, PR #43)**: 리드가 쓴 가설 문서 두 개를 그대로 올렸다. 자격증명은 없었고, 개발자의 고용주 이름·개인 SNS 계정·소규모 커뮤니티 이름과 친구 이름 6곳만 플레이스홀더로 바꿨다. 개발자 이름과 본인 사용 통계는 남겼다(판단 근거는 PR 본문).
  - **지난주 같은 요일 불러오기 (이슈 #44, PR #45)**: 보고 있는 날짜의 7일 전 할 일을 그 날짜로 복사한다. 이름·순서 복사, 완료 리셋, 시간 기록 미복사, 같은 이름은 건너뜀.
    - **진입점은 메뉴 + 빈 날 버튼.** 날짜 줄 아이콘을 메뉴로 바꿔 `밀린 할 일 가져오기`(옮김)와 `지난주 ○요일 불러오기`(복사)를 제목·설명으로 가른다. 아이콘을 하나 더 놓지 않은 건 날짜 줄 폭이 빠듯해서(어림 계산, 실측 아님).
    - **원본·대상을 서버에서 새로 읽는다.** 화면 목록은 앱을 켠 시점 것이라 외부 비서나 다른 기기가 넣은 할 일을 모른다. 또 화면의 `Todo.orderIndex`는 드래그 뒤 갱신되지 않는다(`_onReorder`가 DB만 고침) — **화면 객체의 `orderIndex`로 정렬하면 안 된다.**
    - 로직은 `lib/utils/weekly_template.dart`(순수 함수, 읽기·쓰기 주입), 메뉴·빈 날 화면은 `lib/screens/todo_import_menu.dart`로 뺐다. `TodoScreen`이 Supabase 없이는 안 떠서, 테스트할 수 있는 조각으로 나눈 것.
    - **검증**: analyze 에러·경고 0(info 14건은 main과 동일), 테스트 42개 통과(신규 34 = 로직 24 + 위젯 10). 코드를 일부러 고친 변형 7개가 전부 테스트에서 잡혔다. **실기기·실제 DB·빌드는 안 했다.**
    - PostHog `template_applied` 추가(`count`/`skipped`/`entry`). CI는 테스트 파일을 이름으로 지정하므로 **새 테스트 파일을 만들면 `ci.yml` 목록에도 넣어야 돈다.**
- **2026-12-09** — 외부 비서(모네)의 진행 중 타이머 쓰기 통로 (이슈 #40, PR 리뷰 대기). DB 레이어만, 앱 코드 변경 없음.
  - **앱의 진행 중 타이머 = `noting_time_records`에서 `end_time`이 NULL인 행.** 전용 테이블·상태 열은 없고, 시각은 기기 시각 `HH:MM`, 날짜는 부모 할 일의 `date`를 따른다. 앱은 시작할 때 **오늘 날짜** 할 일의 열린 기록만 진행 중으로 복원한다 → `start_timer`는 오늘 날짜(한국 시간)로만 시작하게 했다.
  - **종료 규칙은 `_stopTimer`와 같게**(#38 끝 00:00→23:59, #35 자정 분할, 다음날 같은 이름 미완료 할 일에 붙임). 시작·끝 시각 421쌍으로 앱 판정과 대조해 전부 일치.
  - **앱과 일부러 다르게 한 두 가지**: 앱은 날짜 없이 HH:MM만 비교해서, 24시간 넘게 열린 타이머를 짧은 기록으로 닫거나 시작이 미래인 기록을 자정 넘김으로 처리한다. 함수는 할 일 날짜를 아니까 이 두 경우를 거부하고, 24시간 넘은 건 `p_end`로 실제 끝 시각을 받는다.
  - **검증을 세 겹으로**: (1) 적용 SQL 안의 자체 검증 — 시각을 2000년 1월로 넣어 실제 기록과 안 겹치게 돌리고, 끝에 두 테이블 체크섬이 시작 전과 같은지 확인. 실패하면 적용 전체가 롤백. (2) 로컬 PGlite — 권한·다른 사용자 격리·RLS 걸린 앱 조회·되돌리기. 35개 통과. (3) 실기기 확인은 적용 뒤 사용자 몫으로 남김.
  - 기존 `log_time`/`delete_time` SQL이 레포에 없어 모네 워크스페이스에서 찾아 읽고 `docs/OPENCLAW_WRITE_PATH.md`에 구조를 적었다. 원본 파일은 옮기지 않았다.
- **2026-11-10~14** — 가져오기 순서 + 자정 넘긴 시간 기록 (PR #36 머지, Closes #35). 둘 다 사용자 실사용 제보에서 출발.
  - **가져오기 순서 뒤바뀜**: #25에서 `moveTodosToDate`가 옮기는 할 일 전부에 **같은 `order_index`**를 주고 "정렬이 order_index → created_at이니 순서가 지켜진다"고 봤는데 틀렸다. `created_at`은 최초 생성 시각이라 드래그로 맞춰둔 순서를 무시한다. 또 `update()/insert().select()`의 행 반환 순서는 Postgres가 보장하지 않아 가져온 직후와 재시작 후 순서가 달랐다("가끔" 바뀌어 보인 이유). → 행마다 다른 `order_index`(병렬 업데이트), 옮긴 것·복사한 것에 같은 기준의 인덱스, 화면 반영도 `order_index` 정렬.
  - **자정 넘긴 시간 기록**: `23:00~01:30`으로 저장되면 플래너가 `e > s`로 걸러 **그 기록이 통째로 안 그려졌다**(뱃지엔 보임). 시간 기록에 날짜가 없고 HH:MM만 있어서 생기는 문제. → 자정 기준으로 나눠 전날 `23:00~23:59`, 다음날 같은 이름 할 일에 `00:00~01:30`. 타이머 종료는 묻지 않고 분할, 수동 입력 `~00:00`은 23:59로 닫고, 끝이 시작보다 이르면(오전/오후 실수 가능) 다이얼로그로 확인, 기존 기록 수정도 동일.
  - **끝을 24:00이 아닌 23:59로 둔 이유**: `TimeOfDay`가 0~23시만 허용해서 `24:00`으로 저장하면 `_editTimeRecord`가 그 기록을 수정할 때 터진다.
  - S24에 덮어쓰기 설치·실행 확인(크래시 없음). 수동 입력의 자정 분할은 실기기에서 눌러 확인했고, 나머지는 위 '다음 할 일' 참조.
- **2026-11-01 (후반)** — 투두 전용 전환 + 경량화 + Epic #23 완료 (PR #28/#30/#32/#33 머지, Closes #27/#29/#31, **Epic #23 종료**).
  - **투두 전용 앱으로 (#27)**: 하단 메모 탭·회상 알림·설정의 메모 항목·온보딩 첫 장을 `kMemoEnabled=false`로 감췄다. **삭제가 아니라 강등** — 코드와 Supabase 데이터는 그대로라 플래그만 되돌리면 복귀한다(CLAUDE.md 불변 제약 준수, 친구 메모 보존). 끄기만 하면 이전 버전이 폰에 예약해둔 회상 알림이 계속 떠서 `cancelMemoReminders()`도 함께 추가.
  - **APK 51MB → 18.8MB (#27)**: 용량의 95%가 CPU 3종분 네이티브 라이브러리였다(x86_64 17.7MB는 에뮬레이터용, armeabi-v7a 14.3MB는 2015년 이전 구형폰용). `--target-platform android-arm64`로 arm64만 담아 -63%. **메모 제거는 용량에 거의 영향 없었다** — Dart 코드는 `libapp.so` 안에서 수십 KB 수준이라, "가볍게"와 "단순하게"는 별개 작업이었다.
  - **이메일 형식 검증 (#29)**: 로그인·가입·비번찾기 **전부** 형식 검증이 없어 `gmail,com` 같은 오타도 서버로 보내고 "메일 전송에 실패했어요"라는 뭉뚱그린 답만 받았다. `_emailError()` 공통 헬퍼로 세 경로를 묶고 예시와 함께 안내. (빈 입력은 원래 처리돼 있었음)
  - **비번 재설정 문구 (#31)**: Supabase는 **가입 안 된 주소에도 성공을 돌려준다**(가입 여부를 캐내는 걸 막는 설계). "보냈어요"라고 단정해서 오타를 쳐도 성공처럼 보였다 → "가입된 이메일이라면 …갔어요 / 안 오면 스팸함과 주소를 확인해줘요"로 정정.
  - **Epic #23 종료 (#33)**: 로그아웃 연타 가드로 마무리. 남아 있던 home_screen 카테고리·note_detail 건은 메모를 끄면서 도달 불가가 됐고, **되살릴 때 함께 처리하라는 경고를 Epic 코멘트와 위 "메모를 다시 켤 경우" 절에 남겼다.**
  - 실기기(S24) 설치 확인 — 하단 탭 사라지고 바로 투두 화면, 덮어쓰기 설치 정상(서명 고정 효과 확인).
- **2026-11-01** — 배포 정비 + 비동기 경합 Epic 착수 (PR #20/#22/#24/#25 머지, Closes #19/#21, Epic #23 진행중).
  - **버전 체계 복구 (#19)**: pubspec이 5/21부터 `1.0.0+1`에 멈춰 있었고, `build_release.sh`의 자동 push가 그 값을 읽어 커밋 메시지를 생성한 탓에 5~9월 커밋이 전부 `v1.0.0 -`으로 찍혀 있었다. 전체 이력을 semver로 재구성 — 대개편마다 MAJOR(v2 Supabase 전환 / v3 이메일인증·계정체계 / v4 카테고리 클라우드 마이그레이션 / v5 하단 네비 전환) → **`5.2.0+14`**. 배포 파일명 `Noting-v{버전}.apk`로 통일. 스크립트의 `git push origin main` 자동 실행 제거(절대 규칙 위반 + 이 혼선의 원인).
  - **릴리스 서명 키 (#21)**: 릴리스가 `signingConfigs.debug`로 서명되고 있었다 → Play Store 거부 사유이자, **머신마다 키가 달라져** 맥북→맥미니 이동 후 기존 사용자가 업데이트를 설치할 수 없었다(`INSTALL_FAILED_UPDATE_INCOMPATIBLE` 실제 발생). 전용 keystore + `key.properties`로 전환, 키 없으면 빌드가 실패하게 둠.
  - **비동기 경합 Epic #23 착수**: "가져오기 중 날짜 넘기면 엉뚱한 날짜로 간다" 제보에서 출발 → 조사해보니 복사의 날짜 지정은 이미 정확했고(제보는 6월 빌드 기준), **무방비 async 핸들러가 전 화면에 20개+** 있는 게 진짜 문제였다. todo_screen부터 수정(PR #24): 타이머 ▶ 연타로 생기던 **고아 TimeRecord**(가드가 await 뒤에 설정돼 무효였음), 체크박스↔텍스트 저장 **상호 덮어쓰기**(둘 다 pre-await 스냅샷으로 copyWith → 앱 재시작까지 UI≠DB), 복사 연타 중복, **화살표 280ms 창**(애니메이션 끝나야 `_selectedDate` 갱신 → 그 사이 작업이 이전 날짜로), 페이저 스와이프 시 시간기록 stale. 버튼 비활성화+스피너+실패 스낵바 도입.
  - **밀린 할 일 이동화 (PR #25)**: 복사 → **이동**(전날에서 빠짐). 단 시간 기록이 달린 건 복사(원본 유지) — 기록은 자체 날짜가 없고 `todo.date`를 따라가서, 옮기면 어제 플래너의 시간 블록이 사라지고 오늘 안 한 블록이 생긴다.
  - 친구(jordan62872@gmail.com)에게 `Noting-v5.2.0.apk` 전달(카톡). ⚠️ **#25 이전 빌드라 이동 기능은 미포함** — 다시 보내려면 재빌드 필요.
- **2026-09-06** — 투두 3건 + 문서 (PR #13/#15/#17 머지, Closes #12/#14/#16). (1) **fix #12**: 새 할일 추가·'가져오기'가 `await`(DB 생성) 뒤 `setState`에서 `_selKey`를 다시 읽어, 생성 중 페이지 넘기면 넘긴 날짜에 잘못 삽입되던 문제 → 시작 시점 날짜키를 `targetKey`로 고정. (2) **feat #14**: '어제 가져오기'를 **선택 날짜 이전의 모든 미완료 전체 가져오기**로 확장 — 텍스트 기준 중복 제거 + 이미 오늘 목록에 있는 건 제외. 문구 '밀린 할 일 가져오기'로 변경. (3) **docs #16**: CONVENTION.md에 자매 레포 InvestChatBots 정합 — '커밋 쪼개기 기준' + '이슈 남발 자제' 보강(Invest 전용은 제외). 원본(과거 미완료)은 그대로 두는 복사 방식 유지(이동 아님). ⚠️ 실기기 검증은 아직 — 다음 세션에 S24 릴리스 설치로 체감 확인 권장.
- **2026-08-06** — perf: 투두 체감 속도 개선 (PR #9 머지, Closes #8). (1) '어제 미완료 복사'가 루프에서 하나씩 await createTodo(왕복 2N회) → `createTodosBatch`(order 조회 1 + 다중행 insert 1 = 2회)로 축소, setState 1회. (2) 시간기록을 날짜별 캐시(`_recordsByDate`)로 — 방문한 날짜 재방문 시 대기 0, 네트워크는 백그라운드 갱신. DB 인덱스는 이미 적절, 병목은 왕복 횟수/캐싱이었음. 실기기(S24) 릴리스 설치로 체감 확인 완료. + Flutter 업그레이드는 이슈 #10으로 분리.
- **2026-07-17** — fix: 투두 스와이프 삭제 후 드래그 시 뜨던 'A dismissed Dismissible widget is still part of the tree' 에러 수정. 원인은 `_deleteTodo`가 Supabase 삭제(await)를 먼저 하고 로컬 리스트 제거를 나중에 해서, 네트워크 대기 중 리빌드가 나면 dismiss된 위젯이 트리에 남던 것. 로컬 제거+setState를 먼저(낙관적) → Supabase 삭제를 뒤로 재배치. (todo_screen.dart만 수정)
- 2026-07-17 — 오케스트레이션 파이프라인 검증(claude -p 루프 정상 동작 확인).
- **2026-07-17** — (Agent Orchestration 셋업) PROGRESS.md 도입 + CLAUDE.md에 세션 프로토콜 추가. 코드 변경 없음.
