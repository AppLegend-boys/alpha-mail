# 온보딩과 내 정보 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 처음 켤 때 "내 정보"를 한 번 받아, 낭독이 내 주소를 내 이름으로 읽고, 말로 한 답장 초안 끝에 앱이 서명을 붙이게 한다.

**Architecture:** 프로필 값은 `AppSettings`에 두고, 호칭·서명·읽기 규칙은 순수 함수(`lib/mail/profile.dart`, `speakable`)로 만들어 단위 테스트한다. 화면(`onboarding.dart`, 설정의 "내 정보")은 공유하는 폼(`ProfileForm`) 위에 얹는다.

**Tech Stack:** Flutter, `flutter test`(`test/profile_test.dart` 새 파일 + 기존 파일), Gemma(`Summarizer`).

**Spec:** `docs/superpowers/specs/2026-12-14-onboarding-design.md`

## Global Constraints

- 내 정보는 `settings.json`(기기 안)에만 저장. 로그(`debugPrint`)와 외부 서버에 쓰지 않는다. 모델 프롬프트에는 용도와 마무리 인사만 넣고 이름·소속·연락처는 넣지 않는다.
- 연락처는 `phoneInSignature`가 켜졌을 때만 서명에 들어간다. 성명이 비어 있으면 서명이 없다.
- 서명은 `_draftText`(고치기·다시 쓰기용 초안)와 따로 두고, 보낼 때와 작성 화면으로 넘길 때에만 붙인다.
- 발송은 "보내"/버튼이 있어야만(바꾸지 않음), 말로 답장은 보낸 사람에게만(`repliesToSender`).
- 새 안내 문구는 한국어 한 줄. 모든 온보딩 단계는 건너뛸 수 있다. 온보딩은 권한을 요청하거나 모델 내려받기를 시작하지 않는다.
- 옛 `settings.json`이 계속 읽혀야 하고 새 문자열 필드는 `''`(비어 있음), 선택값은 알 수 없으면 기본값이다. `AGENTS.md`는 고치지 않는다.

## 이 계획이 정한 이름과 값 (모든 태스크가 따름)

- `AppSettings` 새 필드(모두 기본 `''`/`false`): `fullName`, `affiliation`, `phone` (String), `phoneInSignature` (bool, 끔), `closing` (`'thanks'`기본|`'wish'`|`'none'`), `signOff` (`'deurim'`기본|`'ollim'`|`'none'`), `purpose` (`''`|`'work'`|`'school'`|`'personal'`), `onboarded` (bool).
- 마무리 인사 문구: `thanks` → "감사합니다.", `wish` → "좋은 하루 보내세요.", `none` → 없음. 서명 끝말: `deurim` → "드림", `ollim` → "올림", `none` → 없음.
- 용도 문구(프롬프트용 `purposeNote`): `work` → "업무 메일이라 격식 있게", `school` → "학교(교수·조교)와 주고받는 정중한 글", `personal` → "개인 메일이라 부드럽게", `''` → 없음.

## Review Focus

- 성명이 공백뿐이거나 비어 있음 → 서명 없음, 읽기는 "내 메일 주소" (Task 1·2 테스트).
- 서명이 두 번 붙음("다시"/고치기 반복, 작성 화면으로 넘긴 뒤) → 서명은 보낼 때·넘길 때 한 번만, `_draftText`에는 절대 넣지 않음 (Task 3 테스트와 수동 확인).
- 옛 `settings.json`(새 필드 없음)·알 수 없는 `closing` 값 → 기본값으로 읽힘, 앱이 죽지 않음 (Task 1 테스트).
- `_pickTone`처럼 `AppSettings`를 손으로 복사하는 곳이 새 필드를 지워 버림 → 말투를 고쳐도 프로필이 유지됨 (Task 1 테스트).
- 연락처 스위치가 꺼져 있는데 서명에 연락처가 들어감 → 안 들어감 (Task 1 테스트).
- 온보딩을 건너뛴 뒤 다시 켰을 때 또 뜸 → 안 뜸 (Task 4 위젯 테스트).

---

### Task 1: 프로필 데이터와 순수 함수

**Files:**
- Modify: `lib/screens/settings.dart` (`AppSettings` 필드·`copyWith`·`fromJson`·`toJson`, `_pickTone`의 손 복사)
- Create: `lib/mail/profile.dart`
- Test: `test/profile_test.dart` (새 파일)

**Interfaces:**
- Produces: `String callName(String fullName)`, `String closingPhrase(String closing)` (`''`이면 없음), `String signOffWord(String signOff)`, `String purposeNote(String purpose)`, `String buildSignature({required String fullName, String affiliation = '', String phone = '', bool phoneInSignature = false, String signOff = 'deurim'})` (성명이 비면 `''`), `String withSignature(String body, String signature)` (서명이 비면 본문 그대로, 아니면 `body` 끝 공백을 걷고 빈 줄 하나 뒤에 서명, 이미 같은 서명으로 끝나면 그대로), `AppSettings`의 위 새 필드들.

- [ ] **Step 1: 실패하는 테스트** (`test/profile_test.dart`, 값은 위 "이름과 값"과 설계 §4·§6):
  - `callName('박건우')=='건우'`, `'남궁민수'=='민수'`, `'김수'=='김수'`, `'Gunwoo Park'=='Gunwoo Park'`, `' 박 건우 '=='건우'`(공백 제거 후), `''==''`.
  - `buildSignature(fullName:'박건우')=='박건우 드림'`; `signOff:'none'` → `'박건우'`; `signOff:'ollim'` → `'박건우 올림'`; `affiliation:'경영지원팀 대리'` → 둘째 줄에 소속; `phone:'010-1234-5678'`는 `phoneInSignature:false`이면 안 들어가고 `true`이면 마지막 줄; `fullName:''` 또는 `'  '` → `''`.
  - `withSignature('안녕하세요.\n감사합니다.\n\n','박건우 드림')=='안녕하세요.\n감사합니다.\n\n박건우 드림'`; 같은 서명을 두 번 넘겨도 한 번만; 서명이 `''`이면 본문 그대로.
  - `closingPhrase`/`signOffWord`/`purposeNote`: 위 값, 알 수 없는 값은 기본(`closingPhrase('x')=='감사합니다.'`, `signOffWord('x')=='드림'`, `purposeNote('x')==''`).
  - `AppSettings`: `toJson`→`fromJson` 왕복에서 새 필드 모두 유지; 새 필드가 없는 옛 JSON → `''`/`false`/`'thanks'`/`'deurim'`; `closing:'foo'`, `signOff:3`(문자열 아님) → 기본값; 말투 고르기(`_pickTone`이 만드는 `AppSettings`)가 프로필 필드를 유지(`_pickTone`의 손 복사를 새 필드까지 늘리거나, 손 복사를 `copyWith`로 바꾸되 말투 설명을 지우는 방법을 따로 둔다).
- [ ] **Step 2: 실패 확인** — `flutter test test/profile_test.dart` → FAIL
- [ ] **Step 3: 구현** 위 시그니처. 새 문자열은 `''` 기본값으로 `copyWith(String? ...)`가 `??`를 쓰므로 비우기는 `''`로 한다. 알 수 없는 선택값은 `fromJson`에서 허용 목록에 없으면 기본값. `callName`: 공백을 모두 없앤 문자열이 한글(`[가-힣]`)만이고 길이 3 또는 4면 마지막 두 글자, 아니면 공백 제거 전 문자열을 `trim`한 전체.
- [ ] **Step 4: 통과 확인** — `flutter test` 전체 PASS, `flutter analyze` 새 경고 없음
- [ ] **Step 5: 커밋** — `git add lib/mail/profile.dart lib/screens/settings.dart test/profile_test.dart && git commit -m "Keep the user's own info and build a call name and a signature from it"`

### Task 2: 낭독에서 내 주소를 내 이름으로 읽기

**Files:**
- Modify: `lib/voice/tts.dart` (`speakable`, `Reader`), `lib/screens/home.dart` (`_syncOwnAddresses`)
- Test: `test/widget_test.dart` (기존 "나"로 읽는 테스트를 새 규칙으로 바꿈)

**Interfaces:**
- Consumes: Task 1의 `callName`, `AppSettings.fullName`.
- Produces: `String speakable(String text, {Set<String> own = const {}, String name = ''})` — `name`은 호출명(`callName` 결과, 없으면 `''`), `Reader.callName` (String, 기본 `''`).

- [ ] **Step 1: 테스트를 바꿔 실패시킴** (`speakable`):
  - `speakable('gunwoo405@naver.com 님에게 발송된 메일입니다.', own: {'gunwoo405@naver.com'}, name:'건우')` → `'건우님에게 발송된 메일입니다.'`; 대소문자 다른 주소도 같음.
  - 이름이 없을 때(`name:''`): `'gunwoo405@naver.com 님에게'` → `'내 메일 주소에게'`, `'me@gmail.com으로 보냈어요'` → `'내 메일 주소로 보냈어요'`, `'me@gmail.com은'` → `'내 메일 주소는'`, `'me@gmail.com을'` → `'내 메일 주소를'`.
  - 이름이 있고 "님" 없는 주소(`me@gmail.com으로`)도 `'내 메일 주소로'`(이름으로 바꾸지 않는다, "님"이 있을 때만 이름).
  - `own`에 없는 주소는 `'이메일 주소'`, `<주소>`는 삭제(기존 테스트 유지).
- [ ] **Step 2: 실패 확인** — FAIL ("나"로 읽던 기존 규칙)
- [ ] **Step 3: 구현** — `speakable`의 내 주소 처리를 위 규칙으로 바꾼다(기존 "나" 처리와 조사 변환 매핑을 재사용, "님" 있고 `name`이 비지 않으면 `'$name님'`, 그 밖은 `'내 메일 주소'` + 조사 변환 `으로→로, 은→는, 을→를`). `Reader`에 `callName` 필드를 두고 `_say`가 `speakable(text, own: ownAddresses, name: callName)`로 부른다. `home.dart`의 `_syncOwnAddresses`가 설정이 읽히거나 저장될 때도 `Reader.instance.callName = callName(_settings.fullName)`을 갱신하게 하고(`_saveSettings`, 설정 로드 직후), 계정이 바뀔 때도 그대로 유지한다.
- [ ] **Step 4: 통과 확인** — `flutter test` 전체 PASS
- [ ] **Step 5: 커밋** — `git add lib/voice/tts.dart lib/screens/home.dart test && git commit -m "Read the user's own address as their name"`

### Task 3: 답장 초안에 용도·마무리 인사를 넣고 서명을 붙이기

**Files:**
- Modify: `lib/voice/commands.dart` (`replyPrompt`), `lib/screens/voice_home.dart` (`_draft`, `_readDraft`, `_sendReply`, `_handOver`, 서명이 쓰는 설정)
- Test: `test/reply_draft_test.dart`

**Interfaces:**
- Consumes: Task 1의 `closingPhrase`, `purposeNote`, `buildSignature`, `withSignature`, `AppSettings`의 프로필 필드. `VoiceHome`은 이미 `settings`를 받는다(읽기만).
- Produces: `replyPrompt(Mail mail, String said, {required String tone, ReplyDraft? previous, String closing = '감사합니다.', String purpose = ''})` — `closing`이 `''`이면 마무리 인사 줄을 쓰지 말라고 하고 예시도 마무리 줄 없이 만든다. `purpose`가 비지 않으면 한 줄로 넣는다.

- [ ] **Step 1: 실패하는 테스트**: `replyPrompt(..., closing:'좋은 하루 보내세요.')`에 그 문구가 있고 "감사합니다."는 예시에 없음; `closing:''`이면 "마무리 인사" 지시가 없고 예시에 마무리 줄이 없음; `purpose:'업무 메일이라 격식 있게'`가 프롬프트에 있음; 이름·"드림"은 어떤 경우에도 프롬프트에 없음(`fullName`이 인자로 들어가지 않으므로 시그니처로 보장하고, 예시 텍스트에 특정 이름이 없음을 `isNot(contains('박건우'))`로 확인).
- [ ] **Step 2: 실패 확인** — `flutter test test/reply_draft_test.dart --plain-name "replyPrompt"` → FAIL
- [ ] **Step 3: 구현 (프롬프트)** 위 시그니처. 기존 지시("서명이나 보내는 사람의 이름은 쓰지 마세요")와 빈칸 규칙·출력 형식은 그대로 둔다. 예시 두 개의 마무리 줄은 `closing`에서 만든다.
- [ ] **Step 4: 구현 (흐름)** — `_draft`가 `replyPrompt`를 부를 때 `widget.settings`의 `closingPhrase(closing)`과 `purposeNote(purpose)`를 넘긴다. 서명 `final sig = buildSignature(...)`은 `widget.settings`에서 만든다. `_sendReply`는 **보내는 글**만 `withSignature(_draftText, sig)`로 만들고 `_draftText`는 바꾸지 않는다. `_handOver`(작성 화면으로 넘김)가 `onReplyDraft`에 넘기는 초안도 `withSignature`를 거친다(빈칸 목록은 그대로). `_readDraft`는 `_draftText`(본문)만 읽고, 서명이 있으면 "이렇게 보낼게요. {본문}. 서명은 자동으로 붙어요. 보낼까요?" 처럼 서명을 읽지 않는 한 문장을 덧붙인다.
- [ ] **Step 5: 확인** — `flutter analyze`, `flutter test` 전체 PASS. 폰 확인(수동, 사용자): 이름을 넣은 뒤 말로 답장 → 본문 + 서명이 한 번만 나가는지, "다시"·고치기를 해도 서명이 겹치지 않는지, 작성 화면으로 넘어갔을 때 서명이 본문 끝에 보이는지, 서명이 소리로 읽히지 않고 "서명은 자동으로 붙어요"만 나오는지.
- [ ] **Step 6: 커밋** — `git add lib/voice lib/screens/voice_home.dart test && git commit -m "Put the user's purpose and closing in reply drafts and sign them in code"`

### Task 4: 온보딩 화면과 공유 폼

**Files:**
- Create: `lib/screens/onboarding.dart` (`OnboardingScreen`, `ProfileForm`)
- Modify: `lib/screens.dart`(내보내기), `lib/screens/home.dart`(처음 한 번 띄우기), `lib/screens/settings.dart`·`lib/mail/tone.dart`(말투 고르는 로직을 두 곳이 쓰도록 꺼냄)
- Test: `test/onboarding_test.dart` (새 파일, 위젯 테스트)

**Interfaces:**
- Consumes: Task 1의 `AppSettings` 필드, `makeToneNote`(기존).
- Produces: `class ProfileForm extends StatelessWidget` — 생성자 `ProfileForm({required AppSettings settings, required ValueChanged<AppSettings> onChanged, ProfileSection section = ProfileSection.all})`, `enum ProfileSection { who, style, all }` (`who`=성명·소속·연락처+스위치, `style`=마무리 인사·서명 끝말·용도, `all`=둘 다); `Future<AppSettings> chooseTone(AppSettings s, String choice, List<MailAccount> accounts)` (기존 설정 화면 `_pickTone`의 저장 로직을 그대로 옮겨 `past` 선택 시 `makeToneNote`를 부르고 실패하면 `neat`로 저장, 말투 설명을 지움); `class OnboardingScreen extends StatefulWidget` — `OnboardingScreen({required AppSettings settings, required ValueChanged<AppSettings> onChanged, required List<MailAccount> accounts, required VoidCallback onConnect, required VoidCallback onDone})`.

- [ ] **Step 1: 실패하는 위젯 테스트** (`test/onboarding_test.dart`):
  - 첫 화면에 환영 문구와 "건너뛰기"가 보이고, "건너뛰기"를 누르면 `onChanged`가 `onboarded: true`로 불리고 `onDone`이 불림.
  - 단계를 "다음"으로 넘기며 2단계에서 성명 `박건우`를 입력하면 그 단계가 끝날 때 `onChanged`가 `fullName:'박건우'`를 담아 불림(그때까지 `onboarded`는 false).
  - 마지막 단계의 "시작하기"는 `onboarded: true`로 저장하고 `onDone`을 부름. 계정이 없으면 4단계에서 "전에 보낸 메일 말투"는 선택할 수 없음.
  - 5단계는 글만 있고 권한을 요청하는 버튼이 없음(안내 문구에 "마이크"와 "알림"이 있고, 위젯 트리에 다운로드 버튼이 없음).
  - `ProfileForm(section: ProfileSection.who)`에 "마무리 인사"가 없고 `style`에는 있음; `phone`을 입력해도 스위치가 꺼져 있으면 `phoneInSignature`는 false로 저장됨.
- [ ] **Step 2: 실패 확인** — `flutter test test/onboarding_test.dart` → FAIL
- [ ] **Step 3: 구현** — 5단계: 1 환영+개인정보 안내, 2 `ProfileForm(section: who)`, 3 계정 연결(`onConnect`를 부르는 버튼, 이미 `accounts`가 있으면 연결된 계정을 보여 주고 이 단계는 건너뜀), 4 말투(`replyTone`은 `chooseTone`, 나머지는 `ProfileForm(section: style)`), 5 안내만. 단계가 끝날 때마다 `onChanged`로 저장하고(건너뛰기·시작하기는 `onboarded: true`). `home.dart`는 설정이 읽힌 직후 `!settings.onboarded`이면 `_push`로 `OnboardingScreen`을 한 번 띄운다(`onConnect`는 기존 계정 연결 화면을 연다). 설정 화면의 `_pickTone`은 `chooseTone`을 부르게 바꾼다.
- [ ] **Step 4: 통과 확인** — `flutter test` 전체 PASS, `flutter analyze` 새 경고 없음. 폰 확인(수동, 사용자): 처음 설치와 기존 사용자 둘 다 한 번만 뜨는지, 건너뛰기, 계정 연결 후 돌아오는지, 앱을 중간에 종료해도 입력한 값이 남는지, 5단계에서 권한 창이나 다운로드가 시작되지 않는지.
- [ ] **Step 5: 커밋** — `git add lib test && git commit -m "Add the first-run onboarding and a shared profile form"`

### Task 5: 설정의 "내 정보"

**Files:**
- Modify: `lib/screens/settings.dart` (`SettingsScreen`에 "내 정보" 항목), `lib/screens/onboarding.dart`(재사용만)
- Create: `lib/screens/my_info.dart` (`MyInfoScreen`)
- Test: `test/onboarding_test.dart`에 추가

**Interfaces:**
- Consumes: Task 4의 `ProfileForm`(`section: all`).
- Produces: `class MyInfoScreen extends StatefulWidget` — `MyInfoScreen({required AppSettings settings, required ValueChanged<AppSettings> onChanged})`; 설정 화면의 "내 정보" 행(현재 성명을 부제로 보여 주고, 비어 있으면 "아직 없어요").

- [ ] **Step 1: 실패하는 위젯 테스트**: 설정 화면에 "내 정보" 행이 있고 `fullName:'박건우'`이면 부제에 `박건우`가 보임; 행을 눌러 `MyInfoScreen`에서 성명을 `박건우`→`박서준`으로 바꾸면 `onChanged`가 새 값을 담아 불림; 성명을 지우고 저장하면 `fullName:''`로 저장되어 앱이 그대로 동작(예외 없음).
- [ ] **Step 2: 실패 확인** — FAIL
- [ ] **Step 3: 구현** — `MyInfoScreen`은 `AppPage` 위에 `ProfileForm(section: all)`을 둔다(기존 화면 부품 `AppPage`·`MenuRow`를 쓴다). 설정 화면의 "답장 말투" 행은 그대로 둔다.
- [ ] **Step 4: 통과 확인** — `flutter test` 전체 PASS, `flutter analyze` 새 경고 없음. 폰 확인(수동, 사용자): 설정에서 이름을 바꾸면 낭독의 "○○님에게"와 답장 서명이 바로 바뀌는지, 모두 비우면 "내 메일 주소"와 서명 없음으로 돌아가는지.
- [ ] **Step 5: 커밋** — `git add lib test && git commit -m "Edit the user's own info in settings"`
