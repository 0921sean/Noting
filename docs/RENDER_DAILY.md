# 하루 플래너 이미지 뽑기 — `scripts/render_daily.sh`

폰 없이, 화면 없이, 명령 한 줄로 **앱 공유 버튼이 만드는 플래너 그림**을 뽑는다. 외부 비서(모네)가 하루 끝에 이 그림을 받아 인스타그램 스토리에 올리는 데 쓴다(이슈 #51). 인스타그램 연동은 이 도구의 범위가 아니다.

```bash
scripts/render_daily.sh 2026-12-13 out/            # 소유자 계정의 그 날짜
scripts/render_daily.sh 2026-12-13 out/ --frame    # 스토리용 틀도 같이
scripts/render_daily.sh --json docs/render_daily/sample_day.json out/   # DB 없이 파일로
scripts/render_daily.sh 2026-12-13 out/ --app-story   # 앱의 '스토리용' 공유와 같은 그림도 같이 (#95)
```

| 파일 | 크기 | 내용 |
|---|---|---|
| `planner_YYYYMMDD.png` | 1125×2001 | 앱 공유 버튼이 만드는 것과 같은 그림. 파일 이름도 앱과 같다 |
| `planner_YYYYMMDD_story.jpg` | 1080×1920 | 위 그림을 **자르지 않고** 스토리 크기에 맞춘 것 |
| `planner_YYYYMMDD_story_framed.jpg` | 1080×1920 | `--frame`일 때만. 스토리용 틀(3절) |
| `planner_YYYYMMDD_story_app.png` | 1080×1920 | `--app-story`일 때만. 앱의 '스토리용' 버튼이 내보내는 것과 같은 함수로 만든 그림(`▶ Noting` 포함) — [`STORY_SHARE.md`](STORY_SHARE.md) |

걸리는 시간은 이 맥미니에서 6~15초다(2026-12-13 실측: 번들이 이미 있으면 5.7초 · 6.1초, 코드가 바뀐 뒤 첫 실행은 14.8초 · 15.4초). JPEG는 100~160KB로 인스타그램 한도(8MB)와 거리가 멀다. 같은 입력으로 두 번 돌리면 세 파일 모두 바이트 단위로 같다.

| 예시 하루(지어낸 데이터) | 스토리용 틀 |
|---|---|
| ![예시](render_daily/sample_planner.png) | ![틀](render_daily/sample_story_framed.jpg) |

> ⚠️ **결과물에는 실제 하루 기록이 들어 있고 이 레포는 공개다.** `out/`은 gitignore에 넣어 두었다. 다른 폴더에 뽑았다면 커밋에 섞이지 않게 할 것. 이 문서의 그림은 `docs/render_daily/sample_day.json`(지어낸 하루)으로 만든 것이다.

## 1. 어떻게 앱과 같은 그림이 나오는가

플래너를 다시 그리지 않는다. 앱의 화면을 그대로 띄우고, 공유 버튼이 하는 일을 똑같이 한다. `planner_screen.dart` · `planner_colors.dart` · `Todo` / `TimeRecord`는 한 줄도 바꾸지 않았다.

| 무엇 | 앱 | 이 도구 |
|---|---|---|
| 그리는 위젯 | `PlannerScreen` | **같은 클래스**를 그대로 띄운다 |
| 찍는 영역 | `_plannerKey`가 걸린 RepaintBoundary | 같은 것을 찾아서 쓴다 — PlannerScreen 안에서 GlobalKey가 걸린 유일한 RepaintBoundary (`tool/render_daily/capture.dart`) |
| 찍는 방법 | `toImage(pixelRatio: 3.0)` → PNG | 같은 호출 |
| 테마 | `NotingApp`의 테마 | `NotingApp`이 만드는 `MaterialApp`에서 테마를 꺼내 쓴다. 옮겨 적지 않았다 |
| 플래너 글꼴 | 에셋의 Samanco, MaterialIcons | 같은 에셋 묶음을 엔진이 같은 방법(FontManifest)으로 읽는다 |
| 시간 눈금 숫자 | 글꼴 이름 없음 → Android 기본 글꼴 | Roboto를 기본 글꼴 자리에 등록한다(아래) |
| 행 → 객체 | `Todo.fromMap` · `TimeRecord.fromMap` | 같은 함수 |
| 할 일 순서 | `order_index` → `created_at` | 같은 순서 (`tool/render_daily/day_data.dart`) |

### 왜 `flutter test`가 아닌가

2026-12-12에는 `flutter test`로 그렸다가 시간 눈금 숫자가 네모로 나왔다(`docs/IMPOSSIBLE.md` 2026-12-12 4번). 원인을 이번에 확인했다.

- 플래너는 눈금 숫자에 글꼴 이름을 주지 않는다. 엔진은 그런 글자를 빈 이름(`""`)으로 찾는다.
- `flutter test`는 엔진을 `--use-test-fonts`로 띄운다. 이 옵션은 명령에 고정돼 있어 끌 수 없다(Flutter 3.44.2의 `flutter_tools/lib/src/test/flutter_tester_device.dart` 118행).
- 이 옵션이 켜져 있으면 이름 없는 글자는 무엇을 등록해도 시험용 글꼴(네모)로 나온다. **잰 것**: Roboto를 `Roboto` · `.AppleSystemUIFont` · `.SF NS` · `Helvetica` · `sans-serif` · `Arial`로 등록해도 이름 없는 "12"의 폭이 16.0(글자당 1em)에서 움직이지 않았다. 옵션을 빼고 같은 실험을 하면 `.AppleSystemUIFont`로 등록하는 순간 8.98(Roboto의 값)로 바뀌었다.
- 이유는 엔진의 시험용 글꼴 관리자가 모르는 이름에도 시험용 글꼴을 돌려주기 때문으로 이해하고 있다. 엔진 소스를 이 맥에서 열어 확인한 것은 아니고, 위 측정과 맞아떨어지는 설명이다.

그래서 테스트가 쓰는 바로 그 화면 없는 엔진(`flutter_tester`)을 **테스트 글꼴 없이 직접** 돌린다.

1. `flutter build bundle --debug --target=tool/render_daily/main.dart` — 코드와 에셋(글꼴 포함)을 묶는다.
2. `flutter_tester --flutter-assets-dir=… kernel_blob.bin` — `--use-test-fonts` 없이 실행한다.
3. 이 상태에서는 엔진이 이름 없는 글자를 **호스트 OS의 기본 글꼴 이름**으로 찾고, 동적으로 등록한 글꼴을 시스템 글꼴보다 먼저 본다. 그 이름(맥에서는 `.AppleSystemUIFont`)에 Flutter SDK에 들어 있는 `Roboto-Regular.ttf`를 등록한다.
4. 등록한 뒤 "글꼴 이름 없이 잰 폭 = Roboto로 잰 폭"인지 확인하고, 다르면 **그리지 않고 실패**한다. Samanco도 같은 방식으로 확인한다. 글꼴이 조용히 바뀐 그림은 나오지 않는다.

## 2. 확인한 것과 확인하지 못한 것

**확인한 것** (2026-12-13)

- 출력 크기 1125×2001(PNG), 1080×1920(JPEG 두 종). 2026-12-12, 2026-12-13 실제 데이터와 예시 데이터로 뽑았다.
- 같은 입력 → 바이트 단위로 같은 출력(두 번 실행해 `cmp`).
- **Flutter 3.19.6 엔진과 3.44.2 엔진의 그림이 픽셀 하나 다르지 않다.** 지금 폰에 깔린 앱은 3.19.6으로 빌드한 것이고 main은 3.44.2라, #49 머지 직전 커밋을 따로 체크아웃해 같은 도구를 3.19.6으로 돌려 견줬다. 세 날짜 모두 1125×2001 = 2,251,125픽셀 중 다른 픽셀 0개. (비교 도구가 다른 그림은 다르다고 하는지도 확인했다 — 서로 다른 날짜끼리는 4.95%.)
- 테스트 18개(`test/render_daily_test.dart`): 입력 순서, 공유 영역 찾기와 크기, 스토리 배치 계산, 글꼴 글자 목록 읽기.

**확인하지 못한 것 — 실기기 공유 이미지와의 대조**

폰이 연결돼 있지 않았고, 이 맥에서 실기기 공유본(1125×2001)을 찾지 못했다. 그래서 아래는 코드에서 읽은 근거만 있고 눈으로 맞춰 본 적이 없다.

| 항목 | 이 도구의 전제 | 틀렸을 때 보이는 것 |
|---|---|---|
| 시간 눈금 숫자의 글꼴 | 기기에서 Roboto(Android의 `sans-serif`)로 그려진다 | 숫자 모양·폭이 조금 다르다 (회색 8pt 숫자) |
| 폰의 글자 크기 설정 | 기본값(1.0). 앱은 이 설정을 막지 않는다 | 날짜 줄과 할 일 글자가 기기 쪽이 더 크거나 작다 → `--text-scale` |
| Samanco에 없는 글자 | 이모지 · 한자 · `é` 같은 글자는 OS의 대체 글꼴로 그려진다. 기기와 맥의 대체 글꼴이 다르다 | 그 글자만 모양이 다르다. 그런 글자가 있으면 실행할 때 알려 준다 |
| 글자 가장자리 | 기기(Android)와 맥은 글자를 픽셀로 옮기는 방식이 다르다 | 글자·둥근 모서리의 테두리가 한두 픽셀 폭으로 다르다. 고칠 수 없고, 배치·글꼴·색과는 무관하다 |

Samanco는 한글 11,172자와 ASCII 94자를 모두 갖고 있다(글꼴 파일에서 읽었다). 한글·영문·숫자만 쓴 날은 위 표의 셋째 줄에 해당하지 않는다.

### 실기기 이미지가 생기면

같은 날짜를 폰의 공유 버튼으로 저장한 PNG 한 장이면 된다(메신저로 보내면 크기가 줄어드니 원본 파일로).

```bash
scripts/render_daily.sh 2026-12-13 out/
scripts/render_daily_compare.py 기기에서_받은.png out/planner_20261213.png out/대조.png
```

숫자(다른 픽셀 수, 범위)와 `[기기 | 이 도구 | 다른 곳]` 세 칸짜리 그림이 나온다. 글자 테두리만 옅게 다르면 정상이다. 글자가 통째로 빨갛거나 밀려 있으면 위 표에서 원인을 찾는다. 폰에서 공유한 뒤 할 일을 고쳤다면 당연히 다르게 나온다.

## 3. 스토리용 틀 (`--frame`)

기존 그림은 그대로 두고, 스토리에 올렸을 때의 문제 두 가지를 덜어 낸 **다른 형식 하나**다(소유자 결정 2026-12-12). 앱의 공유 버튼에는 넣지 않았다 — 별도 작업이다.

> 2026-12-25 덧붙임(#95): 그 별도 작업이 들어갔다 — 앱의 플래너 화면에 '스토리용' 버튼이 생겼다([`STORY_SHARE.md`](STORY_SHARE.md)). 배치 계산은 이 틀과 같은 함수(`frameLayout`)를 쓰고, 앱 쪽은 아래에 `▶ Noting`을 얹는다. **이 `--frame` 출력은 바꾸지 않았다**(#57 뒤로 아래 중앙의 앱 이름은 없다 — 아래 셋째 · 넷째 줄의 '앱 이름 한 줄'은 그 전의 설명이다). 앱과 같은 그림이 필요하면 `--app-story`를 쓴다.

- 원본을 1080×1920에 꽉 채우면 날짜 줄이 위쪽 250px 구역에, 시간표 마지막 줄이 아래쪽 340px 구역에 걸린다(`docs/research/2026-12-12_share_loop.md` 1.2절).
- 틀은 그림 전체를 원본의 약 82% 크기(1125×2001 → 927×1649)로 줄여, **날짜 줄 위부터 시간표 끝까지**와 그 아래 앱 이름 한 줄이 y 250~1580 안에 들어오게 놓는다. 그림은 잘리지 않는다. 안전영역 밖으로 나가는 것은 흰 여백과 카드의 빈 아래쪽뿐이다.
- 앱 이름은 `Noting` 한 줄, Samanco, 카드의 빈 아래 여백 가운데. 플래너 그림 자체에는 손대지 않고 줄인 그림 위에 얹는다.
- "내용이 어디부터 어디까지인지"는 플래너의 여백 값을 옮겨 적지 않고 그려진 화면에서 잰다(글자와 시간표를 감싸는 사각형).

안전영역 값(위 250 / 아래 340)은 지시서의 값이고 실제 인스타그램 화면에서 잰 것이 아니다(`docs/IMPOSSIBLE.md` 2026-12-12 5번). 값은 `lib/utils/story_layout.dart` 위쪽에 있다(#95에서 `tool/render_daily/`에서 옮겼다 — 앱의 스토리용 형식과 같이 쓴다).

## 4. 데이터 경로

- 읽는 곳은 `openclaw` 스키마의 뷰 `todos`, `time_records` 둘뿐이다. 접속 역할은 원본 테이블 권한이 없고, 뷰는 DB에서 이미 소유자 한 명으로 걸러져 있다(`docs/OPENCLAW_WRITE_PATH.md` 1절).
- 스크립트에는 **사용자를 고르는 인자가 없다.** 다른 사용자의 데이터를 요청할 방법이 없다. 서비스 키도 쓰지 않는다.
- 접속은 읽기 전용으로 연다.
- 접속 주소는 레포에 없다. 환경변수 `NOTING_PG_URL`, 없으면 `NOTING_ENV_FILE`(기본 `~/.openclaw/workspace/.noting.env`)에서 읽는다.
- 가져온 하루치는 `build/render_daily/날짜.json`에 남는다(gitignore).

## 5. 필요한 것 · 막힐 때

| 필요한 것 | 없으면 |
|---|---|
| 맥 (`sips`로 JPEG 변환) | 다른 OS에서는 멈춘다 |
| `flutter`가 PATH에 (프로젝트 핀 3.44.2) | 버전이 다르면 경고만 하고 그린다. **`fvm`은 부르지 않는다** — 핀 버전이 없으면 묻지 않고 설치를 시작하기 때문 |
| `assets/fonts/BinggraeSamanco-Bold.otf` (gitignore) | "글꼴 파일이 비어 있다"로 실패 |
| `psycopg`가 깔린 python3 — 이 맥은 `/usr/bin/python3` | `--json`으로 파일을 주면 필요 없다. 다른 인터프리터는 `RENDER_DAILY_PYTHON` |
| 디스크 100MB (`build/render_daily/`) | `flutter clean`이 지운다. 다음 실행 때 다시 생긴다 |

- **글꼴 확인에서 실패한다** — Flutter를 올린 뒤라면 엔진이 찾는 기본 글꼴 이름이 바뀌었을 수 있다. `tool/render_daily/main.dart`의 `_useRobotoAsDefaultFont` 목록에 이름을 더한다.
- **"GlobalKey가 걸린 RepaintBoundary가 N개다" / "공유 영역 크기가 …"** — `planner_screen.dart`의 구조나 크기가 바뀐 것이다. 출력 불변 규칙에 걸리는 변경인지 먼저 볼 것.
- **"번들이 온전하지 않다"** — Flutter의 빌드 캐시가 에셋 묶음에서 글꼴을 빠뜨린 경우다. 같은 폴더를 다른 경로 표기(상대/절대)로 빌드한 직후에 실제로 겪었다. 스크립트가 한 번 더 빌드해서 스스로 고치고, 그래도 안 되면 이 메시지로 멈춘다. `build/render_daily/`를 지우고 다시 돌린다.
- **CI는 그림을 그리지 않는다.** CI에는 Samanco가 없다(빈 파일). 테스트는 그림과 무관한 부분만 본다.

## 6. 파일

```
scripts/render_daily.sh            # 한 줄 명령: 가져오기 → 빌드 → 그리기 → JPEG
scripts/render_daily_fetch.py      # 하루치를 JSON으로 (읽기 전용 뷰)
scripts/render_daily_compare.py    # 두 그림 픽셀 대조 (실기기 확인용)
tool/render_daily/main.dart        # 엔진 안에서 도는 본체
tool/render_daily/capture.dart     # 공유 영역 찾기 · 찍기 · 내용 테두리 재기
tool/render_daily/day_data.dart    # JSON → PlannerScreen 입력
lib/utils/story_layout.dart        # 스토리 배치 계산 (앱의 스토리용 형식과 같이 쓴다 — #95)
tool/render_daily/font_coverage.dart  # 글꼴에 있는 글자 읽기
test/render_daily_test.dart
docs/render_daily/sample_day.json  # 지어낸 하루
```
