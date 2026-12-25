# 구글 로그인 켜기 — 손으로 할 설정 순서 (#97)

> 코드는 PR #98에 있다. **이 문서의 설정을 마치고 `lib/config.dart`에 ID를 넣기 전까지 로그인 화면에 구글 버튼은 없다** — 앱은 전과 똑같이 돈다.
>
> ⚠️ **이 문서를 쓴 세션은 콘솔을 하나도 보지 못했다**(Google Cloud · Play Console · Supabase Dashboard 모두 로그인이 필요하다). 메뉴 이름은 2026-12-25에 읽은 공식 문서의 표기(영어)다. 콘솔 언어가 한국어면 번역된 이름으로 보인다 — 그 번역은 확인하지 못했다. 문서끼리 서로 다른 곳은 그렇다고 적었다.
> **실제 구글 로그인 왕복은 한 번도 해 보지 못했다.** 5절이 그 확인 목록이다.

걸리는 시간은 30분쯤으로 본다(해 본 것이 아니라 단계 수로 어림한 것이다).

## 0. 먼저 — 값 세 가지

| 값 | 무엇 | 어디서 |
|---|---|---|
| 패키지 이름 | `com.csb.noting` | `android/app/build.gradle`의 `applicationId` |
| **업로드 키 SHA-1** | `5A:DC:0F:0B:B7:80:D0:49:A7:3D:51:19:4C:74:18:46:67:B7:60:8E` | 아래 설명 |
| **Play 앱 서명 키 SHA-1** | (Play Console에서 복사 — 이 세션은 못 봤다) | 2절 다 |

**업로드 키 SHA-1을 어떻게 얻었나.** 비밀이 아니다(인증서 지문 — 설치 파일을 가진 사람은 누구나 계산할 수 있다).

- 이 맥의 `build/app/outputs/bundle/release/app-release.aab`(57,482,724 bytes — `PROGRESS.md`가 적은 5.3.6+22 AAB와 크기가 같다)의 서명 블록 `META-INF/UPLOAD.RSA`에서 서명 인증서(853 bytes)를 꺼내 해시했다.
- 같은 인증서의 **SHA-256이 `28:2D:14:B7:C6:84:F2:3D:EB:8C:FE:02:5A:F4:AD:80:AD:1A:C3:85:E0:C9:E6:93:B0:A1:52:E7:1A:81:DE:22`** — `CLAUDE.md`의 "현재 서명 지문"(`282d14b7…de22`)과 같다. 그래서 위 SHA-1은 업로드 키(`android/app/upload-keystore.jks`)의 것이다.
- **keystore를 `keytool`로 직접 연 것은 아니다**(이 세션에서 `keytool` 실행이 권한에서 막혔다). 한 번 직접 확인하려면:

  ```sh
  keytool -list -v -alias upload -keystore android/app/upload-keystore.jks
  # 또는 비밀번호 없이, 만들어 둔 번들에서
  keytool -printcert -jarfile ~/Desktop/CSB/MyApps/Noting-releases/Noting-v5.3.6-22.aab
  ```

  (첫 줄의 별칭은 `android/key.properties`의 `keyAlias` 값으로 바꾼다 — 그 파일은 열어 보지 않았다. 서명 블록 이름이 `UPLOAD.RSA`라 `upload`로 적었다.) 출력의 `SHA1:` 줄이 위 값과 같아야 한다.

**어느 키가 언제 쓰이나** — 구글은 "패키지 이름 + 설치된 앱의 서명 지문"으로 앱을 알아본다. 설치 경로마다 서명이 다르다.

| 설치 경로 | 기기에 깔린 앱의 서명 | 필요한 Android 클라이언트 |
|---|---|---|
| Play 스토어(내부 · 비공개 · 공개 트랙 모두) | **Play 앱 서명 키** — 구글이 다시 서명한다 | 2절 다 |
| `./build_release.sh`의 APK를 직접 설치(드라이브로 받는 사람) | **업로드 키** | 2절 나 |
| `flutter run` · 디버그 APK | 그 컴퓨터의 **디버그 키** | 2절 라(선택) |

하나라도 빠지면 그 경로로 깐 사람만 구글 로그인이 안 된다 — 그것도 오류 문구 없이 "계정을 골랐는데 아무 일도 없다"로 보일 수 있다(6절).

## 1. Google Cloud — 프로젝트와 OAuth 동의 화면

<https://console.cloud.google.com/> — 프로젝트를 고르거나 새로 만든다(이름은 자유, 예: `Noting`). 아래 클라이언트 3~4개는 **전부 같은 프로젝트**에 만든다.

왼쪽 메뉴에서 **Google Auth Platform**으로 간다(예전 이름: APIs & Services → OAuth consent screen). 도움말이 드는 항목은 **Overview · Branding · Audience · Clients · Data Access · Verification Center** 여섯이다.

1. 처음이면 **Overview**에서 **Get started**: 앱 이름(`Noting`), 지원 이메일, Audience는 **External**, 연락처 이메일을 넣고 만든다.
2. **Branding**
   - App name: `Noting` — 계정 선택 창에 보이는 이름이다.
   - User support email · Developer contact information: 운영 메일.
   - App logo: **안 올려도 된다.** 올리면 브랜드 확인(brand verification)을 거친다.
   - App domain(홈페이지 · 개인정보처리방침 · 약관 링크): 방침은 `https://0921sean.github.io/noting-legal/`.
   - Authorized domains: Supabase 가이드는 `<프로젝트 ref>.supabase.co`를 넣으라고 한다.
   - 안드로이드 문서: "Your brand must be verified for your app name to be visible to users" — **확인 전에는 계정 선택 창에 앱 이름이 어떻게 보이는지 보지 못했다.**
3. **Audience**
   - User type: External.
   - Publishing status가 **Testing**이면 원래는 목록에 올린 테스트 사용자(100명까지)만 쓸 수 있다. 다만 도움말은 이름 · 이메일 · 프로필 범위(`openid` · `userinfo.email` · `userinfo.profile`)만 쓰는 Sign in with Google에는 그 제한이 걸리지 않는다고 적는다("your users do not need to be in the trusted user list").
   - 그래도 출시 전에 **Publish app**을 눌러 **In production**으로 바꿔 둔다. 기본 범위만 쓰면 앱 확인(verification)은 필수가 아니라고 한 도움말이 있고, "All production apps must complete …"라고 적은 도움말도 있다 — **두 문서가 다르게 읽힌다. 눌러 보고 화면이 요구하는 대로 따른다.**
4. **Data Access** → Add or remove scopes: `.../auth/userinfo.email`, `.../auth/userinfo.profile`, `openid` 세 개. (Supabase 가이드: 앞의 둘은 기본으로 들어 있고 `openid`는 손으로 더한다.) **다른 범위는 넣지 않는다** — 넣으면 확인 절차가 붙는다.

## 2. Google Cloud — 클라이언트 만들기

**Clients** → **Create client**. 유형(Application type)을 골라 하나씩 만든다.

### 가. Web application — 앱과 Supabase가 쓰는 ID (필수)

- Name: 예 `Noting Web (Supabase)`.
- **Authorized redirect URIs**: Supabase의 콜백 주소 한 줄. 3절의 Google 제공자 화면에 **Callback URL (for OAuth)**로 적혀 있다(모양: `https://<프로젝트 ref>.supabase.co/auth/v1/callback`). 앱의 로그인 방식(ID 토큰)에서는 이 주소로 오가는 일이 없지만, 가이드대로 넣어 둔다.
- Authorized JavaScript origins: 비워 둔다(웹 앱이 없다).
- **Create**를 누르면 **Client ID**와 **Client secret**이 보인다.
  - ⚠️ **시크릿은 이때만 전부 보인다**(도움말: 만든 뒤에는 끝 네 글자만 보인다). 바로 3절에 붙여 넣거나 비밀번호 관리자에 적는다. 잃어버리면 그 클라이언트에서 새 시크릿을 더한다(Add Secret).
  - **시크릿은 Supabase Dashboard에만 넣는다.** 앱 코드 · `lib/config.dart` · 레포 어디에도 넣지 않는다(레포는 공개다).
- **이 Client ID가 `kGoogleWebClientId`다**(4절). 안드로이드 앱인데 웹 ID를 쓰는 것이 맞다 — 앱은 이 값을 `serverClientId`로 넘기고, 구글은 이 값을 ID 토큰의 `aud`(받는 쪽)로 적고, Supabase는 `aud`가 자기에게 등록된 Client ID인지 본다.

### 나. Android — 업로드 키 (필수)

- Application type: **Android**. Name: 예 `Noting Android (upload key)`.
- **Package name**: `com.csb.noting`
- SHA-1 지문 칸: `5A:DC:0F:0B:B7:80:D0:49:A7:3D:51:19:4C:74:18:46:67:B7:60:8E`
- 만들어진 Client ID는 **어디에도 넣지 않는다.** 이 클라이언트는 "이 패키지 + 이 서명의 앱이 이 프로젝트의 것"이라고 구글에 알려 두는 용도다.

### 다. Android — Play 앱 서명 키 (필수)

- Play Console에서 앱 서명 키의 SHA-1을 복사한다. 경로는 공식 문서 둘이 다르게 적는다 — 보이는 쪽을 따른다.
  - Play Console 도움말: **Protected with Play** → Play Store distribution → *Go to Play app signing & Protected with Play* → Play Store protection → **Manage Play app signing** → **App signing key** 묶음의 SHA-1.
  - Google의 안드로이드 인증 안내: **Release → Setup → App Integrity** 화면.
- ⚠️ 같은 화면의 **Upload key certificate**는 나의 값(업로드 키)이다 — 헷갈리지 않는다. 여기서 넣는 것은 **App signing key** 쪽이다.
- ⚠️ 도움말은 새 앱이 지문을 **세 개** 등록해야 하는 방식(hybrid signing)에 자동으로 들 수 있다고 적는다("you must copy the fingerprints for three keys and register each of them with your API providers"). 그 화면에 SHA-1이 여러 개 보이면 **보이는 만큼 Android 클라이언트를 만든다**(이름만 다르게, 패키지는 같게).
- Application type: Android. Name: 예 `Noting Android (Play signing)`. Package name `com.csb.noting`. SHA-1은 위에서 복사한 값.

### 라. Android — 디버그 키 (선택: `flutter run`으로 시험할 때만)

- 컴퓨터마다 다르다. **이 맥**(작업한 컴퓨터)의 디버그 키 SHA-1은 `B9:0D:DC:4E:5B:E9:30:4D:62:57:EC:5F:C6:E1:40:8E:1D:72:6E:CC`다(이 맥에서 만든 디버그 APK의 서명에서 읽었다). 다른 컴퓨터에서는:

  ```sh
  keytool -list -v -alias androiddebugkey -keystore ~/.android/debug.keystore   # 비밀번호: android
  ```

- 2절 나와 같은 방법으로 Android 클라이언트를 하나 더 만든다. 릴리스에는 필요 없다.

## 3. Supabase — Google 제공자 켜기

Supabase Dashboard → (Noting 프로젝트) → **Authentication** → **Sign In / Providers** → **Google**. (주소: `https://supabase.com/dashboard/project/<프로젝트 ref>/auth/providers?provider=Google`)

1. **Enable Sign in with Google**을 켠다.
2. **Client IDs**: 2절 가의 **웹** Client ID. (여러 개를 넣을 때는 쉼표로 잇고 웹 ID를 맨 앞에 둔다 — 가이드. 앱이 받는 토큰의 `aud`는 웹 ID 하나라 그것만 있으면 된다.)
3. **Client Secret (for OAuth)**: 2절 가의 시크릿.
4. **Skip nonce checks**: **끈 채로 둔다.** 앱은 nonce를 쓰지 않는다(토큰에도 없고 서버에도 안 보낸다 → 서버 검사를 통과한다). 6절의 nonce 오류가 실제로 나올 때만 켠다.
5. 이 화면의 **Callback URL (for OAuth)**를 복사해 2절 가의 Authorized redirect URIs에 넣었는지 확인하고 **Save**.

**손대지 않는 것**: 이메일 제공자 설정(확인 메일 · 비밀번호 길이)은 그대로 둔다. 계정 연결(같은 이메일이면 한 계정)은 켜고 끄는 설정이 따로 없다 — 8절.

## 4. 앱 — `lib/config.dart`에 ID 넣기

`lib/config.dart`(gitignore — 커밋되지 않는다)의 맨 아래 줄을 채운다.

```dart
const kGoogleWebClientId = '여기에-2절-가의-웹-Client-ID.apps.googleusercontent.com';
```

- 값이 빈 문자열(또는 빈칸뿐)이면 구글 버튼은 없다 — **끄는 방법도 이 한 줄이다.**
- 웹 Client ID는 비밀이 아니다(앱 안에 들어가 배포된다). 그래도 이 파일에는 다른 키가 같이 있으니 계속 커밋하지 않는다.
- 다른 컴퓨터에서 빌드할 때는 `config.dart`에 이 줄이 있어야 한다. 없으면 컴파일이 안 된다(`kGoogleWebClientId`를 못 찾는다) — CI는 빈 값으로 채운다(`.github/workflows/ci.yml`).
- 그다음 평소대로 빌드한다. **이번 PR은 버전을 올리지 않았다**(다음 릴리스 +23에 묶는다).

## 5. 확인 — 기기에서 볼 것 (이 세션이 못 한 것 전부)

깐 경로에 맞는 클라이언트가 있어야 한다(0절의 표). 순서대로:

1. 로그인 화면에 **Google로 계속하기**가 보인다 — 로그인 탭, 회원가입 탭 둘 다. 흰 바탕에 색 G.
2. 누르면 구글 계정 선택 창이 뜬다. **창을 닫으면** 아무 말 없이 원래 화면이다(입력해 둔 이메일도 그대로).
3. 처음 쓰는 구글 계정을 고르면: **"Noting을 어디서 알게 되셨나요?"** → 답하면 홈. PostHog에 `sign_up`(`method` = `google`)과 `signup_source`가 한 건씩 들어온다.
4. **로그아웃 → 다시 Google로 계속하기**: 계정 선택 창이 다시 뜨고(바로 들어가지 않는다), 들어가면 문항 없이 홈이다. `sign_up`이 또 찍히지 않는다.
5. **이메일로 가입해 둔 계정과 같은 주소의 구글 계정**으로 들어가면: 할 일이 그대로 보인다(같은 계정). 문항 · `sign_up` 없음. 그 뒤 **이메일 + 비밀번호로도 여전히 로그인된다.** → 8절
6. Supabase Dashboard → Authentication → Users에서 그 사용자를 열어 무엇이 저장됐는지 본다(이름 · 사진 주소 — `docs/legal/privacy-update-draft.md` 5절 11번이 이 확인을 기다린다).
7. 구글로 만든 계정에서 **설정 → 계정 삭제**: 로그인 화면으로 돌아오고, Supabase의 Users에서 그 사용자가 사라진다. 같은 구글 계정으로 다시 들어가면 새 계정이다(문항이 다시 뜨지는 않는다 — 기기당 한 번).
8. 설정 → 개인정보 → **사용 통계 보내기를 끄고** 새 구글 계정으로 가입: 문항이 안 뜨고 PostHog에 아무것도 안 들어온다.
9. **Play로 깐 빌드**와 **APK를 직접 깐 빌드** 둘 다에서 2~3번이 된다(서명이 다르다).

## 6. 안 될 때

앱이 보이는 문구 → 볼 곳. 원문 오류는 Supabase Dashboard → Logs → Auth, 기기 쪽은 `adb logcat`에서 본다.

| 보이는 것 | 뜻 | 볼 곳 |
|---|---|---|
| 버튼이 아예 없다 | `kGoogleWebClientId`가 비었다. 또는 안드로이드가 아니다(iOS · 맥에서는 숨긴다) | 4절 |
| **계정을 골랐는데 아무 일도 없이 원래 화면** | 안드로이드의 Credential Manager는 설정이 틀렸을 때도 '취소'로 알려 주는 경우가 있고, 플러그인은 진짜 취소와 구분하지 못한다(`google_sign_in_android` README의 Troubleshooting). 앱은 취소를 조용히 넘기므로 **문구가 없다** | 깐 경로의 서명 SHA-1(0절 표) · 패키지 이름 · `kGoogleWebClientId`가 **웹** 클라이언트 ID인지(Android 클라이언트 ID를 넣으면 안 된다) · 클라이언트들이 같은 Cloud 프로젝트인지 |
| "구글 로그인에 실패했어요. 기기에 구글 계정이 있는지 확인하고 다시 시도해봐요" | 기기에 구글 계정이 없거나 Google Play 서비스가 없다 · 오래됐다(플러그인: `No credential available`) | 기기 설정 → 계정 |
| "구글 로그인을 쓸 수 없는 상태예요. 이메일로 로그인해봐요" | 플러그인이 설정 오류를 알렸다(`clientConfigurationError` · `providerConfigurationError`) | 위 '아무 일도 없이'와 같은 곳 |
| "구글 로그인이 아직 열려 있지 않아요. 이메일로 로그인해봐요" | Supabase에서 Google 제공자가 꺼져 있다(`provider_disabled`) | 3절 1번 |
| "구글 로그인에 실패했어요. 다시 시도해봐요" | 서버가 토큰을 거절했다. Auth 로그의 원문이 `Unacceptable audience in id_token`이면 Supabase의 Client IDs에 웹 ID가 없거나 오타다. nonce 이야기(`Passed nonce and nonce in id_token should either both exist or not`)면 3절 4번의 Skip nonce checks를 켜고 이슈로 남긴다 — 앱이 nonce를 보내게 고쳐야 하는 경우다 | 3절 2 · 4번 |
| "이 구글 계정의 이메일이 인증되지 않아 로그인할 수 없어요" | 구글이 그 계정의 이메일을 미인증으로 알려 줬다(`provider_email_needs_verification`) | 그 구글 계정 |
| "서버에 연결하지 못했어요" | 네트워크 또는 Supabase 장애 | — |

## 7. 버튼 모양 — 브랜드 가이드와 다른 곳 하나

버튼(`lib/screens/google_continue_button.dart`)은 구글의 [Sign in with Google 브랜드 가이드](https://developers.google.com/identity/branding-guidelines)(2026-12-25에 읽음)의 Light 테마 값을 따른다: 바탕 `#FFFFFF`, 테두리 `#747775` 1px, 글자 `#1F1F1F` 14/20 Medium, 로고 앞 12 · 로고와 글자 사이 10 · 글자 뒤 12 이상, 모양은 Pill. G 로고는 구글이 내려주는 버튼 자산(`web_light_rd_na.svg`)의 네 경로를 좌표 그대로 옮겨 그렸고, 테스트가 그 경로로 그린 그림과 픽셀까지 대조한다. 앱 테마가 어두워도 이 버튼은 흰색이다(가이드의 Light 버튼).

- **다른 곳 — 글꼴.** 가이드는 글자를 **Google Sans Medium**으로 적는다. 앱에는 그 글꼴 파일이 없어서 기기 기본 글꼴(안드로이드에서는 Roboto)의 Medium(w500)으로 그린다. 글꼴을 앱에 넣어 써도 되는지(라이선스)는 **확인하지 않았다.** 넣기로 하면 `assets/fonts/`와 `pubspec.yaml`에 더하고 버튼의 `TextStyle`에 `fontFamily` 한 줄이다.
- 글자는 가이드가 허용하는 "Continue with Google"을 한국어로 옮긴 **Google로 계속하기**다(가이드: 현지화를 허용하고 권한다).
- 버튼 높이는 위의 로그인 버튼과 같은 52다. 구글이 내려주는 버튼 그림은 높이 40이고, 직접 만드는 버튼에 대해 가이드가 적는 것은 색 · 글꼴 · 여백이다 — 높이 52가 가이드에 어긋난다고 읽지는 않았다(구글에 승인받은 것은 아니다).
- **실제 화면에서 본 것이 아니다.** 테스트는 색 · 간격 · 로고를 값으로 본다. 기기에서 어떻게 보이는지는 5절 1번.

## 8. 이미 이메일로 가입한 사람이 구글로 들어오면

**같은 이메일 주소면 같은 계정으로 들어간다(자동 연결). 할 일 · 기록이 그대로 보인다.** 켜고 끄는 설정은 없다.

근거는 둘이고, **운영 서버에서 해 본 것은 아니다**(5절 5번이 그 확인이다).

- Supabase 문서(Identity Linking): "Supabase Auth automatically links identities with the same email address to a single user."
- Supabase Auth 공개 소스(`supabase/auth` master `513f514`, 2026-12-25에 읽음) — `internal/models/linking.go` `DetermineAccountLinking`:
  1. 그 구글 계정(`sub`)의 identity가 이미 있으면 → 그 계정으로 로그인.
  2. 없고, **구글이 그 이메일을 인증된 것으로 알려 주고**, 같은 이메일의 계정이 있으면 → **그 계정에 구글 identity를 붙인다**(같은 `user_id` → RLS가 보는 `auth.uid()`가 같으므로 같은 데이터).
  3. 같은 이메일의 계정이 없으면 → 새 계정.

알아 둘 것:

- **주소가 다르면 다른 계정이다.** 이메일 가입을 `a@naver.com`으로 하고 구글 계정이 `a@gmail.com`이면 새 빈 계정이 생긴다 — 할 일이 "사라진" 것처럼 보인다. 기존 테스터 12명 가운데 가입 주소가 구글 주소가 아닌 사람에게 미리 알려 둘 만하다. 두 계정을 합치는 기능은 앱에 없다.
- **확인 메일을 아직 안 누른 이메일 가입**이 있는 주소로 구글 로그인을 하면: 서버가 그 계정을 구글 쪽으로 넘기고 인증된 것으로 만든다. 이때 **미인증 상태의 비밀번호는 지워진다**(`internal/api/external.go` `createAccountFromExternalIdentity` → `RemoveUnconfirmedIdentities` — 남이 먼저 그 주소로 가입해 둔 비밀번호가 살아남지 않게 하는 보호다). 그 사람은 이후 구글로 들어오거나 '비밀번호를 잊으셨나요?'로 비밀번호를 다시 정하면 된다.
- 이미 인증을 마친 이메일 계정은 구글이 붙은 뒤에도 이메일 + 비밀번호로 계속 로그인된다.
- 앱은 이렇게 붙은 사람을 **새 가입으로 세지 않는다**(`sign_up` · 가입 직후 문항 없음) — 계정이 전부터 있었기 때문이다.

## 9. 그 밖에

- **개인정보처리방침**: 구글로 들어오면 이름 · 프로필 사진 주소 · 구글 계정 식별자가 Supabase에 더 저장된다. 방침 수정안 ④(`docs/legal/privacy-update-draft.md`)를 **구글 로그인을 켠 빌드보다 먼저 게시**한다.
- **로그아웃**하면 기기의 구글 로그인 상태도 지운다 — 다음에 누르면 계정을 다시 고른다. 구글 계정의 '연결된 앱' 목록에서 Noting이 지워지는 것은 아니다(계정 삭제 때도 같다 — 수정안 5절 14번).
- **iOS**: 버튼을 숨긴다. iOS는 클라이언트 ID · URL 스킴 설정이 따로 필요하고 아직 없다.
- **PostHog**: `sign_up`에 `method`(`email` / `google`)가 붙는다. 이 변경 전 빌드의 `sign_up`에는 속성이 없다 — 전부 이메일 가입이다. 두 방법의 `sign_up`은 세는 시점이 다르다: 이메일은 가입 버튼이 받아들여진 때(메일 확인 전), 구글은 계정이 실제로 만들어진 때.
