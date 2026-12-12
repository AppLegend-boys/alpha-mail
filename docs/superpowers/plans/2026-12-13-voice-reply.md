# 말로 답장 다듬기 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 말로 보내는 답장은 읽고 있는 메일의 보낸 사람(From)에게만 가고, 초안은 읽어 주기 전에 코드가 검사하며, 작성 화면에서는 받는 사람을 말로 고르지 않는다.

**Architecture:** 검사·판정은 `lib/voice/commands.dart`와 `lib/mail/mail.dart`의 순수 함수로 두고 단위 테스트한다. `voice_home.dart`와 `compose.dart`는 그 함수를 부르거나 단계를 지우기만 한다.

**Tech Stack:** Flutter, `flutter test`(`test/widget_test.dart` 한 파일), Gemma(`Summarizer`).

**Spec:** `docs/superpowers/specs/2026-12-13-voice-reply-design.md`

## Global Constraints

- 메일 내용·음성을 외부 AI 서버로 보내지 않음.
- 새 안내 문구는 한국어 한 줄. 오류 코드 `(X-00)`는 `showProblem`으로 띄우는 오류에만 붙임(여기 안내는 말로만 하므로 안 붙임).
- 발송은 "보내"라고 말하거나 버튼을 눌러야만 됨(바꾸지 않음).
- 앱 설정 파일(`AGENTS.md`)은 고치지 않음.

## Review Focus

- Reply-To와 From이 대소문자만 다른 같은 주소 → 막지 않음 (Task 2 테스트).
- Gemma가 초안을 따옴표나 마크다운으로 감싸 돌려줌 → 불합격 (Task 1 테스트).
- 초안을 고치라고 했는데 고친 결과가 불합격 두 번 → 이전 초안을 그대로 다시 읽어 줌 (Task 1 수동 확인).
- 작성 화면에서 받는 사람 칸이 비었는데 말로 보내려 함 → 되묻는 반복에 빠지지 않고 멈춤 (Task 4 수동 확인).
- 예시 메일(주소 없음)에 답장 → 지금처럼 "예시 메일에는 답장할 수 없어요." (바뀌지 않음, Task 2에서 순서 유지).

---

### Task 1: 초안 검사

**Files:**
- Modify: `lib/voice/commands.dart` (끝에 추가)
- Modify: `lib/screens/voice_home.dart` (`_draft`, 약 752줄)
- Test: `test/widget_test.dart`

**Interfaces:**
- Produces: `String? draftProblem(String text)` — 합격이면 null, 아니면 이유 한 줄(로그용).

- [ ] **Step 1: 실패하는 테스트** — 테스트 이름 `'a spoken reply draft is checked before it is read'`:
  - `draftProblem('안녕하세요. 내일 보내 드리겠습니다.')` → `isNull`
  - 불합격(`isNotNull`): `''`, `'네'`(2자 미만), `'가' * 601`, `'"내일 보내겠습니다."'`(따옴표로 시작), `'**내일** 보내겠습니다'`(마크다운), `'초안: 내일 보내겠습니다'`, `'Sure, I will send it tomorrow.'`(한글 거의 없음)
- [ ] **Step 2: 실행해 실패 확인** — `flutter test test/widget_test.dart --plain-name "a spoken reply draft"` → `draftProblem` 없음으로 FAIL
- [ ] **Step 3: 구현** `String? draftProblem(String text)`. 앞뒤 공백을 자른 뒤: 길이 2 미만 또는 600 초과, 첫 글자가 `"`·`'`·`“`·`‘`·`` ` ``, `*`·`#`·`` ` `` 포함, `초안` 또는 `답장`으로 시작하고 바로 `:` 가 오는 머리말, 한글 글자 수가 (한글+영문 글자 수)의 절반 미만이면 이유를 돌려줌. 숫자·기호만 있는 글도 불합격.
- [ ] **Step 4: 통과 확인** — 같은 명령 → PASS
- [ ] **Step 5: `_draft`에 연결** — Gemma 호출을 최대 2번 시도: 첫 결과가 `draftProblem != null`이면 `debugPrint`로 이유를 남기고 한 번 더 쓴다(같은 프롬프트). 둘 다 불합격이면: `previous == null`이면 "초안을 못 썼어요. 답장은 작성 화면에서 해 주세요."라고 말하고 `widget.onReply(_replyTo!)`로 작성 화면을 연다. `previous != null`이면 "고치지 못했어요."라고 말한 뒤 `_draftText`는 그대로 두고 `_readDraft()`로 이전 초안을 다시 읽는다. 기존의 빈 글 처리(`text.isEmpty` → "답장을 쓰지 못했어요. 다시 말씀해 주세요.")도 이 불합격 처리에 합친다.
- [ ] **Step 6: 확인** — `flutter analyze` 오류 없음, `flutter test` 전체 PASS
- [ ] **Step 7: 커밋** — `git add lib/voice/commands.dart lib/screens/voice_home.dart test/widget_test.dart && git commit -m "Check a spoken reply draft before reading it back"`

### Task 2: 말로 답장은 보낸 사람에게만

**Files:**
- Modify: `lib/mail/mail.dart` (`Mail`에 필드·getter)
- Modify: `lib/mail/mail_account.dart:622` 근처 `_toMail`
- Modify: `lib/screens/voice_home.dart` (`_startReply`, 약 709줄)
- Test: `test/widget_test.dart`

**Interfaces:**
- Produces: `Mail.senderAddress` (`String`, 기본 `''`, From 주소), `bool get Mail.repliesToSender` — `address`와 `senderAddress`가 대소문자 무시하고 같으면 true.

- [ ] **Step 1: 실패하는 테스트** — `'a spoken reply goes only to the sender'`:
  - `Mail('a','s','b','','', address:'x@naver.com', senderAddress:'X@Naver.com').repliesToSender` → `isTrue`
  - `address:'reply@other.com', senderAddress:'x@naver.com'` → `isFalse`
  - 기본값(둘 다 비었음, 예시 메일) → `isTrue`
- [ ] **Step 2: 실패 확인** — `flutter test test/widget_test.dart --plain-name "a spoken reply goes only"` → FAIL
- [ ] **Step 3: 구현** `Mail`에 `this.senderAddress = ''` 선택 인자, `bool get repliesToSender => address.toLowerCase() == senderAddress.toLowerCase();`. `_toMail`에서 `senderAddress: from?.email ?? ''`. 보낸 편지함 메일은 `address`가 받는 사람이라 둘이 다르지만 말로 답장 대상이 아니므로(읽는 목록은 받은 메일) 건드리지 않는다.
- [ ] **Step 4: 통과 확인** — PASS
- [ ] **Step 5: `_startReply`에 연결** — 기존 `mail.account == null || mail.address.isEmpty` 검사 바로 뒤에 `if (!mail.repliesToSender) return _sayThenNext('받는 사람이 달라서 말로는 못 보내요. 작성 화면에서 확인해 주세요.', run);`
- [ ] **Step 6: 확인** — `flutter analyze`, `flutter test` 전체 PASS
- [ ] **Step 7: 커밋** — `git add lib/mail test lib/screens/voice_home.dart && git commit -m "Send spoken replies only to the sender, not a Reply-To elsewhere"`

### Task 3: 내용이 함께 온 답장을 테스트로 고정

**Files:**
- Modify: `lib/voice/commands.dart` (`intentPrompt` 예시, 154줄 근처)
- Test: `test/widget_test.dart`

- [ ] **Step 1: 테스트** — `'a reply with its content is parsed in one go'`: `parseIntent('{"action":"reply","content":"내일 보내겠다"}')`의 `action`이 `IntentAction.reply`, `content`가 `'내일 보내겠다'`. (이미 통과하면 그대로 두고 Step 2로.)
- [ ] **Step 2: 예시 한 줄 추가** — `"괜찮다고 보내자"` 예시 다음에 `'"내일 보내겠다고 답장해 줘" → {"action":"reply","content":"내일 보내겠다"}\n'`
- [ ] **Step 3: 확인** — `flutter test` 전체 PASS
- [ ] **Step 4: 커밋** — `git add lib/voice/commands.dart test/widget_test.dart && git commit -m "Show Gemma a reply that comes with what to say"`

### Task 4: 작성 화면에서 말로 받는 사람 고르기 삭제

**Files:**
- Modify: `lib/screens/compose.dart` (`findRecipient` 44~79줄, `_Step.naming`, `contacts`, `_name`, `_confirm`, `_onSpeech`, `_onTick`, 상태 문구 440줄)
- Modify: `lib/screens/home.dart:338` (`contacts:` 인자)
- Modify: `test/widget_test.dart:145~162` (`findRecipient` 테스트 삭제)

- [ ] **Step 1: 지우기** — `findRecipient`, `_Step.naming`, `ComposeScreen.contacts`와 `home.dart`의 `contacts:` 인자, `_name`, `_onSpeech`·`_onTick`의 `naming` 분기, 상태 문구의 `naming`, `widget_test.dart`의 `'a recipient can be named or spelled aloud'` 테스트. `grep -rn "findRecipient\|naming\|contacts" lib test`로 남은 곳이 없는지 확인.
- [ ] **Step 2: 받는 사람이 빌 때** — `_confirm`의 `_address.isEmpty` 분기를 `return _stopSaying('받는 사람 주소를 입력해 주세요.');`로 바꾼다(말로 되묻지 않고 멈춰서 사용자가 입력하게 함). `_confirm`을 부르는 곳이 이미 `_Step.talking`으로 바꾼 뒤이므로 `_stopSaying`이 단계를 `idle`로 돌리는지 확인하고 아니면 맞춘다.
- [ ] **Step 3: 확인** — `flutter analyze` 오류·경고 없음(안 쓰는 import 포함), `flutter test` 전체 PASS
- [ ] **Step 4: 폰 확인(수동, 사용자)** — ① 새 메일 작성에서 받는 사람 칸을 비우고 마이크로 내용을 말함 → "받는 사람 주소를 입력해 주세요" 후 멈춤 ② 받는 사람을 입력하고 말로 쓰기 → 보낼까요 → 보내 ③ 말로 답장 흐름은 Task 1~3 동작(초안 → 보낼까요 → 보내/다시/취소)이 그대로인지
- [ ] **Step 5: 커밋** — `git add lib test && git commit -m "Drop naming the recipient by voice in compose"`
