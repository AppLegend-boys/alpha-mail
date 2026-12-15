# 답장 초안 다듬기 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 사용자가 한 말을 비즈니스 답장으로 다듬되 말하지 않은 사실은 빈칸으로 두고, 빈칸마다 물어 채운 뒤에만 발송하며, 말투를 저장해 쓴다.

**Architecture:** 초안·빈칸·말투 설명의 파싱과 검사는 순수 함수(`lib/voice/reply_draft.dart`, `lib/mail/tone.dart`)로 두고 단위 테스트한다. `voice_home.dart`는 그 함수를 불러 흐름만 잇고, `compose.dart`는 빈칸이 남았는지만 본다. 말투는 `AppSettings`에 저장한다.

**Tech Stack:** Flutter, `flutter test`(`test/`의 기존 파일 + 새 `test/reply_draft_test.dart`), Gemma(`Summarizer`).

**Spec:** `docs/superpowers/specs/2026-12-14-reply-draft-design.md`

## Global Constraints

- 메일 내용·음성을 외부 서버로 보내지 않음. Gemma는 기기 안에서만.
- 발송은 "보내"/버튼이 있어야만, 빈칸이 남은 초안은 말로 발송하지 않음.
- 말로 답장은 읽는 메일의 보낸 사람(From)에게만 (`Mail.repliesToSender`, 바꾸지 않음).
- 보낸 메일 본문·제목·주소·이름은 답장 프롬프트에 넣지 않고 저장하지 않음. 저장하는 것은 말투 선택과 말투 설명 한 줄뿐.
- 새 안내 문구는 한국어 한 줄. 오류 코드 `(X-00)`는 `showProblem`으로 띄우는 오류에만.
- 빈칸은 4개 이상이면 말로 묻지 않고 작성 화면으로 넘긴다.
- 말투 설명은 100자 안팎, 이메일·URL·숫자가 있으면 버리고 단정한 말투(①)로 대신한다.
- `AGENTS.md`는 고치지 않는다. 폰 확인 항목은 PR 본문에 적는다.

## Gemma 출력 형식 (이 계획이 정함, 모든 태스크가 따름)

```
<본문. 빈칸은 [시간]처럼 대괄호 한 덩어리>
===
[시간] 몇 시까지라고 할까요?
```
`===`만 있는 줄이 본문과 질문을 가른다. 질문 줄은 `[라벨] 질문` 형태. 빈칸이 없으면 `===` 이후가 없다.

## Review Focus

- Gemma가 빈칸은 쓰고 질문은 안 씀(또는 질문만 있고 빈칸 없음) → 형식 불합격, 한 번 다시 쓰기 (Task 1 테스트).
- 사용자 대답이 "몰라"·"나중에" 또는 두 번 무응답 → 빈칸을 남겨 초안을 작성 화면으로 (Task 5 수동 확인).
- 빈칸 대답에 `[`·`]`가 들어 있음(음성인식은 거의 안 내지만) → 넣기 전에 걷어냄 (Task 1 테스트).
- 보낸 메일을 못 읽거나 말투 설명이 이메일·숫자를 품음 → 단정한 말투로 대신하고 알림 (Task 2 테스트).
- 작성 화면에서 빈칸이 하나라도 남은 채 보내기 → 막힘, 평소 메일의 `[공지]`는 안 막힘 (Task 4 테스트와 수동 확인).

---

### Task 1: 초안·빈칸 순수 함수와 프롬프트

**Files:**
- Create: `lib/voice/reply_draft.dart`
- Modify: `lib/voice/commands.dart` (`replyPrompt`, `draftProblem`)
- Test: `test/reply_draft_test.dart` (새 파일)

**Interfaces:**
- Produces: `class Blank { final String label; final String question; }`, `class ReplyDraft { final String text; final List<Blank> blanks; }`, `ReplyDraft? parseReplyDraft(String raw)`, `String fillBlank(String text, String label, String answer)`, `String cleanAnswer(String said)`, `bool hasBlank(String text)`, `String replyPrompt(Mail mail, String said, {required String tone, ReplyDraft? previous})`. `draftProblem(String text)`의 시그니처는 그대로, 본문 `text`만 검사한다.

- [ ] **Step 1: 실패하는 테스트** (`test/reply_draft_test.dart`):
  - `parseReplyDraft('안녕하세요. [시간]까지 보내 드리겠습니다.\n===\n[시간] 몇 시까지라고 할까요?')` → `text`가 본문, `blanks`가 `[Blank('시간','몇 시까지라고 할까요?')]`.
  - 빈칸 없는 `'안녕하세요. 내일 보내 드리겠습니다.'` → `blanks`가 비어 있음.
  - 질문 없는 빈칸(`'[시간]까지\n===\n'`), 빈칸 없는 질문(`'내일 보내겠습니다\n===\n[시간] 몇 시?'`), 같은 라벨 두 번 → `null`.
  - `cleanAnswer('세 시까지요')` → `'세 시까지'`, `cleanAnswer('오전 열 시예요.')` → `'오전 열 시'`, `cleanAnswer('내일이요')` → `'내일'`, `cleanAnswer('[급해요]')` → `'급해'`. (끝의 요·이요·예요·입니다·이에요와 구두점을 걷어내고, `[`·`]`를 지운다.)
  - `fillBlank('[시간]까지 드리겠습니다.', '시간', '세 시까지요')` → `'세 시까지 드리겠습니다.'` (값이 이미 `까지`로 끝나고 빈칸 바로 뒤가 `까지`이면 조사를 한 번만 둔다).
  - `hasBlank('안녕하세요 [시간]')` → true, `hasBlank('안녕하세요')` → false.
  - `draftProblem('안녕하세요. [시간]까지 보내 드리겠습니다.')` → `isNull`(빈칸은 한글/영문 비율에서 뺀다). 기존 draftProblem 테스트는 그대로 통과.
- [ ] **Step 2: 실패 확인** — `flutter test test/reply_draft_test.dart` → FAIL (파일·함수 없음)
- [ ] **Step 3: 구현** 위 시그니처. `parseReplyDraft`는 `===` 줄로 가르고 `[라벨]` 정규식으로 빈칸·질문을 맞춰 보며, 이상하면 `null`. `replyPrompt`는 새 지시를 담는다: 사용자가 한 말을 `tone`에 맞춰 비즈니스 답장으로 풀어 쓴다(인사·마무리 포함), 말하지 않은 사실은 지어내지 말고 `[이름]` 빈칸과 질문으로 둔다, 사용자의 말이 받은 메일 제안에 대한 답일 때만 그 사실을 되받아 쓴다, 출력은 위 "Gemma 출력 형식". `previous`가 있으면 고치는 요청이며 이미 채운 값은 유지하고 새 빈칸을 만들지 않는다. 받은 메일의 말투에 맞추라는 지시는 뺀다. `draftProblem`은 `[...]` 덩어리를 지운 글로 길이·한글 비율을 본다(빈칸만 있는 글은 불합격).
- [ ] **Step 4: 통과 확인** — `flutter test` 전체 PASS, `flutter analyze` 새 경고 없음
- [ ] **Step 5: 커밋** — `git add lib/voice/reply_draft.dart lib/voice/commands.dart test/reply_draft_test.dart && git commit -m "Parse a reply draft with blanks and ask Gemma for it"`

### Task 2: 말투 저장과 말투 설명 만들기

**Files:**
- Modify: `lib/screens/settings.dart` (`AppSettings` 필드·`copyWith`·`fromJson`·`toJson`)
- Create: `lib/mail/tone.dart`
- Test: `test/reply_draft_test.dart`

**Interfaces:**
- Produces: `AppSettings.replyTone` (`String`, `'ask'`(기본)|`'neat'`|`'past'`), `AppSettings.replyToneNote` (`String?`), `const neatTone = '정중하고 단정한 존댓말, 짧은 문장'`, `String? toneNoteProblem(String note)` (합격이면 null), `Future<String?> makeToneNote(MailAccount account)` (실패·불합격이면 null), `String toneFor(AppSettings s)` (`past`이고 설명이 있으면 설명, 아니면 `neatTone`).
- Consumes: `MailAccount.fetchRecent({limit, folder: MailFolder.sent})`, `Summarizer.instance.complete`.

- [ ] **Step 1: 실패하는 테스트**: `toneNoteProblem('짧고 단정한 ~드립니다 체, 인사는 안녕하세요로 시작')` → null; 불합격: `''`, 101자 이상, `'hong@naver.com으로 써요'`, `'https://x.com 말투'`, `'3시에 쓰는 말투'`(숫자). `toneFor`: 기본 설정 → `neatTone`, `replyTone:'past', replyToneNote:'짧고 단정함'` → `'짧고 단정함'`, `replyTone:'past'`인데 설명 null → `neatTone`. `AppSettings`의 `toJson`/`fromJson`이 두 필드를 오가며, 필드가 없는 옛 `settings.json`은 `ask`/null로 읽힌다.
- [ ] **Step 2: 실패 확인** — FAIL
- [ ] **Step 3: 구현** 위 시그니처. `makeToneNote`는 `fetchRecent(limit: 3, folder: MailFolder.sent)`로 본문 앞 300자씩만 Gemma에게 한 번 보여 "말투를 한 줄로만 설명하고 내용·이름·숫자는 쓰지 마세요"라고 시키고 결과를 `toneNoteProblem`으로 검사한다. 보낸 메일이 0통이면 null. 읽은 메일 본문은 반환·저장하지 않는다.
- [ ] **Step 4: 통과 확인** — `flutter test` 전체 PASS
- [ ] **Step 5: 커밋** — `git add lib/screens/settings.dart lib/mail/tone.dart test && git commit -m "Keep a reply tone and make its one-line note from sent mail"`

### Task 3: 설정의 "답장 말투"

**Files:**
- Modify: `lib/screens/settings.dart` (설정 화면에 항목 하나), `lib/screens/home.dart` (설정 저장은 이미 `_saveSettings`로 하므로 거기에 이어 붙임)

**Interfaces:**
- Consumes: Task 2의 `replyTone`·`replyToneNote`·`makeToneNote`.

- [ ] **Step 1: 설정 화면에 "답장 말투" 항목** — 현재 값(`단정한 말투`/`전에 보낸 메일 말투`/`처음 쓸 때 물어봄`)을 보여 주고 누르면 세 가지를 고른다. `전에 보낸 메일 말투`를 고르면 첫 번째 연동 계정으로 `makeToneNote`를 불러 "말투를 확인하고 있어요"를 보이고, 성공하면 `past`+설명을 저장, 실패(null)면 `neat`를 저장하고 "보낸 메일에서 말투를 만들지 못해 단정한 말투로 했어요" 한 줄을 보여 준다. 계정이 없으면 이 항목은 `단정한 말투`만 고를 수 있다.
- [ ] **Step 2: 확인** — `flutter analyze`, `flutter test` PASS. 폰 확인(수동, 사용자): 설정에서 말투를 바꾸고 앱을 다시 열어도 유지되는지.
- [ ] **Step 3: 커밋** — `git add lib/screens && git commit -m "Choose the reply tone in settings"`

### Task 4: 작성 화면이 초안과 빈칸을 받고, 빈칸이 남으면 막기

**Files:**
- Modify: `lib/screens/compose.dart` (`ComposeScreen`에 `blanks`, 보내기 막기), `lib/screens/home.dart` (`onReplyDraft` 연결), `lib/mail/mail.dart` (`Mail`에 초안을 담은 사본을 만드는 도우미)
- Test: `test/reply_draft_test.dart`

**Interfaces:**
- Produces (아래 Task 5가 부른다): `VoiceHome`의 새 인자 `final void Function(Mail mail, String draft, List<String> blanks) onReplyDraft`.
- Produces: `Mail Mail.withDraft(String draft)` (같은 메일, `draft`만 바뀐 사본), `ComposeScreen(blanks: List<String> = const [])`, `bool openBlank(String body, List<String> blanks)` (본문에 `[라벨]` 문자열이 하나라도 그대로 남아 있으면 true).

- [ ] **Step 1: 실패하는 테스트**: `openBlank('안녕하세요 [시간]까지', ['[시간]'])` → true, `openBlank('안녕하세요 세 시까지', ['[시간]'])` → false, `openBlank('[공지] 안내', [])` → false(평소 메일은 안 막힘). `Mail.withDraft('x').draft` → `'x'`, 나머지 필드(`from`, `address`, `account`, `uid`, `messageId` 등)는 그대로.
- [ ] **Step 2: 실패 확인** — FAIL
- [ ] **Step 3: 구현** — `home.dart`의 `VoiceHome`에 `onReplyDraft` 인자를 추가하고(아직 부르는 곳이 없으면 호출은 Task 5가 한다), `home.dart`에서 `onReplyDraft: (mail, draft, blanks) => _push(ComposeScreen(mail: mail.withDraft(draft), blanks: blanks, ...))`로 연결한다. 기존 `onReply`(Gemma 없을 때의 "답장할래")는 그대로 둔다. 작성 화면의 보내기 버튼(터치)과 말로 보내기(`_send`) 모두 `openBlank(_body.text, widget.blanks)`이면 막고 "빈칸 [시간]을 채워 주세요"라고 한 줄로 알린다.
- [ ] **Step 4: 통과 확인** — `flutter test` 전체 PASS, `flutter analyze` 새 경고 없음. 폰 확인(수동, 사용자): 빈칸이 남은 초안이 작성 화면에 `[시간]`으로 보이는지, 남아 있으면 보내기가 막히는지, 채우면 보내지는지, 평소 새 메일의 `[공지]`는 안 막히는지.
- [ ] **Step 5: 커밋** — `git add lib test && git commit -m "Open compose with a draft and hold sending while a blank is left"`

### Task 5: 말로 답장의 새 흐름 (말투 고르기, 빈칸 묻기)

**Files:**
- Modify: `lib/screens/voice_home.dart` (`_draft`, `_readDraft`, `_sendReply`, `_startReply`, `_resume`, 상태 enum `VoiceStep`), `lib/screens/home.dart` (`VoiceHome`에 설정 읽기·저장 인자 전달)
- Test: 수동(Gemma 필요). 순수 함수는 Task 1·2에서 테스트됨.

**Interfaces:**
- Consumes: `parseReplyDraft`, `fillBlank`, `cleanAnswer`, `hasBlank`, `replyPrompt(..., tone:, previous:)`, `toneFor`, `makeToneNote`, `AppSettings.replyTone`·`replyToneNote` (`VoiceHome`이 설정을 받는 방법은 기존 위젯 인자를 따른다: 설정 읽기·저장 콜백을 `VoiceHome`에 인자로 추가).
- Consumes: Task 4가 만든 `VoiceHome.onReplyDraft(Mail mail, String draft, List<String> blanks)`를 작성 화면으로 넘길 때 부른다.

- [ ] **Step 1: 말투 고르기** — `replyTone == 'ask'`이고 처음 초안을 쓰려 할 때: 보낸 메일이 없으면 묻지 않고 `neat`로 저장. 있으면 "단정한 말투로 할까요, 전에 보낸 메일 말투로 할까요?"라고 묻고 "1/첫 번째/단정", "2/두 번째/전에"로 알아듣는다. ②면 "말투를 확인하고 있어요"라고 하고 `makeToneNote`, null이면 `neat`로 저장하고 "보낸 메일에서 말투를 만들지 못해 단정한 말투로 할게요"라고 알린다. 선택은 저장한다. 두 번 못 알아들으면 `neat`로 간다.
- [ ] **Step 2: 초안 받기** — `_draft`가 `replyPrompt(..., tone: toneFor(설정), previous: 이전 초안)`을 쓰고 결과를 `parseReplyDraft`로 가른다. `null`이거나 `draftProblem`이 걸리면 기존대로 한 번 더 쓴다(두 번 실패 시 기존 대체 동작 그대로).
- [ ] **Step 3: 빈칸 묻기** — 빈칸이 1~3개면 하나씩 묻는다. 첫 질문은 "초안을 작성했어요. {질문}", 다음부터는 질문만. 대답을 `cleanAnswer`로 다듬어 `fillBlank`. "몰라/나중에/잘 모르겠어" 또는 두 번 무응답이면 중단하고 현재 초안과 남은 빈칸으로 `onReplyDraft`를 불러 작성 화면으로 넘긴다("작성 화면에서 마저 채워 주세요"라고 말한다). 빈칸이 4개 이상이면 묻지 않고 바로 `onReplyDraft`. 도중 "그만"·"취소"는 통한다. 빈칸 질문 단계를 `VoiceStep`에 추가하고 `_resume`이 그 단계를 처리하게 한다(일시정지 뒤 같은 질문부터 다시).
- [ ] **Step 4: 읽고 보내기** — 빈칸이 다 채워지면 기존 `_readDraft`로 읽고 "보낼까요?". `_sendReply` 맨 앞에 안전장치: `hasBlank(_draftText)`이면 보내지 않고 "빈칸이 남아 있어요. 채워 주세요"라고 하고 빈칸 질문으로 돌아간다. 고치기(`_draft(said, previous:)`)로 새 빈칸이 생긴 결과는 불합격 처리해 한 번 더 쓰고, 두 번 실패면 이전 초안을 읽어 준다.
- [ ] **Step 5: 확인** — `flutter analyze`, `flutter test` 전체 PASS. 폰 확인(수동, 사용자): ① "내일 보낼게요" → 빈칸 질문 → 답 → 읽어 주고 → 보내 ② "괜찮아요"만(받은 메일에 3시 제안이 있을 때) → 사실을 되받아 쓰는지 ③ "몰라"로 답하면 작성 화면으로 가고 빈칸이 보이는지 ④ 처음 말투 묻기, 설정 변경 후 다시 묻지 않는지 ⑤ 초안 쓰는 시간.
- [ ] **Step 6: 커밋** — `git add lib/screens && git commit -m "Ask each blank of a spoken reply, and the tone the first time"`
