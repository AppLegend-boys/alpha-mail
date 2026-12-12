# 말로 메일 찾기 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 말로 "한 달 전쯤 김민지가 보낸 견적서 메일 찾아줘"처럼 말하면 Gemma가 검색 조건을 만들고, 코드가 메일 서버에서 찾아 읽어 준다.

**Architecture:** Gemma는 `{action:"search", from, aroundDaysAgo|newerThanDays|olderThanDays, keywords}` JSON만 만든다. `MailQuery`(순수 Dart)가 이를 검증하고 IMAP 검색 조건으로 바꾼다. `MailAccount.search`가 서버에서 후보를 좁히고, 네이버가 본문 한글 검색을 못 하므로 본문 낱말은 후보 50통 이하일 때만 앱이 거른다. 음성 홈이 결과를 알리고 기존 읽기로 넘긴다.

**Tech Stack:** Flutter/Dart, `enough_mail` 2.1.7(`SearchQueryBuilder`·`SearchTerm*`), `flutter_gemma`(`Summarizer.complete`), `flutter_test`.

**Spec:** `docs/superpowers/specs/2026-12-12-mail-search-design.md`

## Global Constraints

- 메일 내용·음성을 외부 AI 서버로 보내지 않는다. 메일 서버와만 통신한다.
- 사용자에게 보이거나 말하는 문구는 한국어, 오류 문구는 한 줄 + 끝에 `(S-01)` 같은 코드, 설명은 `lib/screens/help.dart`의 `problems`에 둔다.
- 검색은 받은 편지함만, 결과 최대 10통, "쯤"은 앞뒤 14일, 키워드 최대 3개, 본문을 앱이 거르는 후보 상한 50통(spec 값 그대로).
- 검색은 메일을 읽음 처리하지 않는다. `_newest`는 `BODY.PEEK`를 쓰므로 그대로 쓴다. 읽음 처리는 읽기가 시작된 뒤 기존 코드가 한다.
- Gemma는 날짜를 계산하지 않는다. 며칠 전인지만 말하고 날짜는 코드가 계산한다.
- 임시 시험 코드(`SPIKE`, `STT`, `MIC peak`)는 이미 지웠다. 새 디버그 출력은 만들지 않는다.
- 커밋은 훅이 TIMELINE.md를 물어본다. 사용자에게 물어 답대로 한다. `pubspec.lock`은 빌드 부수 변경이 섞이니 의도한 줄만 커밋한다.

## Review Focus

1. Gemma가 `search`라고 했지만 쓸 조건이 하나도 없음(빈 `from`·빈 키워드·음수 일수) → 검색하지 않고 "어떤 메일을 찾을지 말씀해 주세요"라고 되묻는다. (Task 1 `isEmpty`, Task 4)
2. 음성 인식이 이름을 틀리게 적음 → 0건일 때 **무엇을 찾았는지**(`describe()`)를 말해 사용자가 바로 고치게 한다. (Task 1, Task 4)
3. 계정 하나가 실패·시간 초과 → 나머지 계정 결과는 그대로 보이고 실패한 계정이 있으면 오류 코드 `S-01`을 함께 알린다. (Task 3)
4. 후보가 50통을 넘음 → 일부만 보여 주며 조용히 자르지 않고 "조건을 더 말해 주세요"라고 한다. (Task 3 `tooMany`, Task 4)
5. 검색이 메일을 읽음 처리하지 않음 → 찾기만 하고 읽지 않은 메일은 계속 안 읽음. (Task 3 구현 주의, Task 4 폰 확인)

---

### Task 0: 복사·붙여넣기 메뉴 수정을 따로 커밋 (선행 정리)

작업 폴더에 검색과 무관한 미커밋 변경이 있다(`lib/main.dart` 한국어 설정, `lib/widgets.dart`의 `appContextMenu`, `connect.dart`·`compose.dart`의 `contextMenuBuilder`, `pubspec.yaml`의 `flutter_localizations`). 검색 PR에 섞지 않는다.

**Files:** `lib/main.dart`, `lib/widgets.dart`, `lib/screens/connect.dart`, `lib/screens/compose.dart`, `pubspec.yaml`, `pubspec.lock`

- [ ] **Step 1:** `git switch -c feat/korean-text-menu` (미커밋 변경이 그대로 따라온다).
- [ ] **Step 2:** `git checkout pubspec.lock` 뒤 `flutter pub get`을 돌리지 말고, `pubspec.lock`의 `flutter_gemma` 항목 다음(알파벳 순)에 이 블록만 직접 넣는다.
  ```
    flutter_localizations:
      dependency: "direct main"
      description: flutter
      source: sdk
      version: "0.0.0"
  ```
- [ ] **Step 3:** `flutter analyze`(오류 0), `flutter test`(통과). 폰에서 글 입력칸을 길게 눌러 "복사/붙여넣기"가 한글 흰색 카드로 뜨는지 확인(폰이 연결돼 있을 때).
- [ ] **Step 4:** 위 파일과 `TIMELINE.md`(오늘 항목에 한 줄)를 커밋 `Show the copy and paste menu in Korean and in the app's look`. 그 뒤 `git switch feat/mail-search`.

---

### Task 1: `MailQuery` — 조건·검증·날짜·IMAP 조건

**Files:**
- Create: `lib/mail/search.dart`
- Test: `test/mail_search_test.dart`

**Interfaces:**
- Produces:
  ```dart
  class MailQuery {
    const MailQuery({this.from, this.aroundDaysAgo, this.newerThanDays,
        this.olderThanDays, this.keywords = const []});
    final String? from;
    final int? aroundDaysAgo, newerThanDays, olderThanDays; // 양수만
    final List<String> keywords; // 최대 3개, 공백 없는 비어 있지 않은 글
    factory MailQuery.fromJson(Map<String, dynamic> json);
    bool get isEmpty; // from·날짜·키워드가 모두 없음
    ({DateTime? since, DateTime? before}) range(DateTime now);
    SearchQueryBuilder toSearch(DateTime now, {bool withKeywords = true});
    bool matches(Mail mail); // 키워드 중 하나가 제목·본문에 있음(대소문자 무시), 키워드 없으면 true
    String describe(); // 말로 읽는 조건 설명
  }
  ```

- [ ] **Step 1: 실패하는 테스트** `test/mail_search_test.dart`에 다음을 쓴다.
  - `fromJson keeps good fields`: `{"from":"김민지","aroundDaysAgo":30,"keywords":["견적서","견적"]}` → `from=='김민지'`, `aroundDaysAgo==30`, `keywords==['견적서','견적']`.
  - `fromJson drops bad values`: `{"from":"  ","aroundDaysAgo":-3,"newerThanDays":"7","keywords":["a","","b","c","d"]}` → `from==null`, 두 일수 모두 `null`, `keywords==['a','b','c']`.
  - `isEmpty`: `MailQuery()` 와 `MailQuery.fromJson({})`는 `isEmpty`, `MailQuery(from:'김')`는 아님.
  - `range`: `now = DateTime(2026,12,12)`일 때 `aroundDaysAgo:30` → `since == DateTime(2026,10,29)`(44일 전), `before == DateTime(2026,11,26)`(16일 전); `aroundDaysAgo:10` → `before == null`(앞 14일이 오늘을 넘음); `newerThanDays:7` → `since == DateTime(2026,12,5)`, `before == null`; `olderThanDays:90` → `before == DateTime(2026,9,13)`.
  - `toSearch` : 한글 `from`+`aroundDaysAgo:30`+키워드 2개의 `toString()`이 `CHARSET UTF-8`, `FROM`, `SINCE`, `BEFORE`, `OR`를 포함하고, `withKeywords:false`면 `OR`/`SUBJECT`를 포함하지 않는다. 조건이 아무것도 없으면(`MailQuery()`) 빈 문자열.
  - `matches`: 키워드 `['견적']`일 때 제목에 있는 메일 true, 본문에만 있는 메일 true, 둘 다 없는 메일 false; 키워드가 없으면 항상 true. (`Mail`은 `const Mail('보낸이','제목','본문','1분','')` 형태로 만든다.)
  - `describe`: `MailQuery(from:'김민지', aroundDaysAgo:30, keywords:['견적서'])` → `'김민지 님이 보낸 30일 전쯤의 견적서 메일'`; `MailQuery(from:'김민지')` → `'김민지 님이 보낸 메일'`; `MailQuery(keywords:['견적서'])` → `'견적서 메일'`; `MailQuery(newerThanDays:7)` → `'최근 7일의 메일'`.
- [ ] **Step 2:** `flutter test test/mail_search_test.dart` → 파일이 없어 실패한다.
- [ ] **Step 3:** `lib/mail/search.dart`에 위 시그니처대로 구현한다. `SearchQueryBuilder.from('', SearchQueryType.subject)`로 빈 빌더를 만들고 `add(...)`로 항을 붙이며(spec 확인대로 한글이면 `SearchTermCharsetUf8`을 맨 앞에 한 번만 붙인다), 보낸 사람은 `SearchTermFrom`, 키워드는 `SearchTermSubject` 하나면 그대로 둘 이상이면 `SearchTermOr`를 겹쳐서 묶고, 날짜는 `SearchTermSince`·`SearchTermBefore`를 쓴다. `fromJson`은 타입이 틀린 값을 던지지 않고 버린다.
- [ ] **Step 4:** `flutter test test/mail_search_test.dart` → 통과.
- [ ] **Step 5:** 커밋 `Turn a spoken search into a validated mail query`.

---

### Task 2: Gemma 의도에 `search` 추가

**Files:**
- Modify: `lib/voice/commands.dart` (`IntentAction`, `VoiceIntent`, `parseIntent`, `intentPrompt`)
- Test: `test/voice_commands_test.dart`

**Interfaces:**
- Consumes: `MailQuery.fromJson`, `MailQuery.isEmpty` (Task 1)
- Produces:
  ```dart
  enum IntentAction { read, later, reply, stop, next, previous, search, none }
  // VoiceIntent에 추가: final MailQuery? query; (search일 때만)
  String intentPrompt(String said, {required List<Mail> mails, required int unread,
      required bool reading, required DateTime now, List<String> senders = const []});
  ```

- [ ] **Step 1: 실패하는 테스트**
  - `parseIntent` 가 `{"action":"search","from":"김민지","aroundDaysAgo":30}`를 `IntentAction.search`, `query.from=='김민지'`로 읽는다.
  - 조건이 하나도 없는 `{"action":"search"}`는 `action == IntentAction.none`(Review Focus 1: 쓸 수 없는 검색은 없음으로 본다).
  - `intentPrompt(..., senders: ['김민지','박서준'])`가 `김민지`와 `"action":"search"` 예시를 포함한다.
- [ ] **Step 2:** `flutter test test/voice_commands_test.dart` → 실패 확인.
- [ ] **Step 3:** 구현. `parseIntent`에서 `action == search`면 `MailQuery.fromJson(json)`을 만들고 `isEmpty`면 `none`을 돌려준다. `intentPrompt`에 `senders`가 있으면 "아는 보낸 사람" 목록 줄을 넣고(없으면 줄 생략), 예시에 아래를 더한다(작은 모델이 필드만 채우도록 예시로 보인다).
  - `"김민지가 보낸 메일만 볼 수 있어?"` → `{"action":"search","from":"김민지"}`
  - `"한 달 전쯤에 김민지한테 온 메일 찾아줘"` → `{"action":"search","from":"김민지","aroundDaysAgo":30}`
  - `"견적서 관련된 메일 찾아줘"` → `{"action":"search","keywords":["견적서","견적"]}`
  - `"지난주에 온 거"` → `{"action":"search","newerThanDays":7}`
  - 이름은 "아는 보낸 사람" 중 가장 비슷한 것으로 쓰되 없으면 들은 그대로 쓰고, 날짜는 며칠 전인지로만 쓰라는 한 줄을 더한다.
- [ ] **Step 4:** 테스트 통과 + `flutter analyze` 오류 0.
- [ ] **Step 5:** 커밋 `Let Gemma ask for a mail search`.

---

### Task 3: 서버 검색과 계정 합치기

**Files:**
- Modify: `lib/mail/mail_account.dart` (`MailAccount.search`), `lib/mail/mail_inbox.dart` (`MailInbox.search`), `lib/screens/help.dart` (`problems['S-01']`)
- Test: `test/mail_search_test.dart` (합치기 함수), `test/widget_test.dart`의 오류 코드 설명 검사가 그대로 통과해야 함

**Interfaces:**
- Consumes: `MailQuery.toSearch/matches` (Task 1), 기존 `_inInbox`, `_newest(client, criteria, limit)`
- Produces:
  ```dart
  typedef SearchResult = ({List<Mail> mails, bool tooMany, List<String> failed});
  // MailAccount
  Future<({List<Mail> mails, bool tooMany})> search(MailQuery q, {DateTime? now});
  // MailInbox
  Future<SearchResult> search(MailQuery q);
  // 순수 함수(테스트용, 검색 파일에 둔다)
  List<Mail> mergeFound(List<List<Mail>> perAccount, {int limit = 10}); // 날짜 최신순, 날짜 없으면 뒤
  ```

- [ ] **Step 1: 실패하는 테스트** `mergeFound`: 두 계정의 메일을 날짜 최신순으로 섞고 `limit`에서 자르며, 날짜 없는 메일은 맨 뒤에 둔다.
- [ ] **Step 2:** 실패 확인.
- [ ] **Step 3:** 구현.
  - `MailAccount.search`: `_inInbox`로 연 뒤 ① `_newest(client, q.toSearch(now).toString(), 10)`로 키워드를 제목에 넣은 검색. 1통 이상이면 `tooMany:false`로 끝. ② 0통이고 키워드가 있으면 `_newest(client, q.toSearch(now, withKeywords:false).toString(), 50)`. 그 `total > 50`이면 `tooMany:true`와 빈 목록, 아니면 받은 `mails`를 `q.matches`로 거른다(`Mail.body`에 글 부분이 들어 있다. 별도 가져오기 없음). 키워드가 없으면 ①이 이미 최종이다. 결과는 최대 10통.
  - `MailInbox.search`: 모든 `accounts`에 동시에 `search`를 걸고 각각 `.timeout(const Duration(seconds: 15))`. 던지는 계정은 `failed`에 그 계정 `address`를 넣고 나머지는 계속한다. `mergeFound`로 합치고 어느 한 계정이라도 `tooMany`면 `tooMany:true`.
  - `problems['S-01']`: 제목 `메일 찾기 실패`, 원인은 메일 서버가 시간 안에 답하지 않았거나 검색을 받지 않았음, 해야 할 일은 인터넷 확인·잠시 뒤 다시·계속되면 계정 다시 연결. 말하는 문구는 `메일을 찾지 못했어요. (S-01)`.
- [ ] **Step 4:** `flutter test`(전체 통과, 특히 오류 코드 설명 검사) + `flutter analyze`.
- [ ] **Step 5:** 커밋 `Search each linked mail server and merge what it finds`.
- [ ] 이 작업의 IMAP 동작(한글 FROM·SUBJECT·기간)은 Task 4 폰 확인에서 실제 계정으로 본다. 자동 테스트로는 못 본다.

---

### Task 4: 음성 홈 연결 + 폰 확인

**Files:**
- Modify: `lib/screens/voice_home.dart` (`_think`, 새 `_search`)
- Modify: `TIMELINE.md`

**Interfaces:**
- Consumes: `IntentAction.search`, `VoiceIntent.query` (Task 2), `MailInbox.search` (Task 3), `MailQuery.describe/isEmpty` (Task 1), 기존 `_startReading(List<Mail>?)`, `_say`, `_reader.speak`, `_listen(run)`.

- [ ] **Step 1:** `_think`가 `intentPrompt`에 `senders`를 넘긴다(`listed`의 `from` 이름, 중복 없이).
- [ ] **Step 2:** `_think`의 `switch`에 `IntentAction.search`를 더해 `_search(intent!.query!)`를 부른다.
- [ ] **Step 3:** `_search(MailQuery q)`를 구현한다: 말하기(`"찾는 중이에요"`) → `widget.inbox.search(q)` → 결과별로 말한다.
  - 찾음: `"${n}건 찾았어요. 읽어 드릴까요?"`, 찾은 메일을 `_pending`에 두고 `_listen(run)`. 다음 대답이 `IntentAction.read`면 `_startReading(_pending)`로 읽고 `_pending`을 비운다.
  - 0건: `"${q.describe()}은(는) 없었어요."`(조건을 말해 틀린 이름을 알아듣게 함). 이어서 `failed`가 있으면 `showProblem`으로 `S-01`.
  - `tooMany`: `"후보가 너무 많아요. 보낸 사람이나 기간을 더 말해 주세요."`
  - 계정 일부 실패: 찾은 것은 그대로 보여 주고 `S-01` 안내를 덧붙인다(Review Focus 3).
- [ ] **Step 4:** `flutter analyze`, `flutter test`.
- [ ] **Step 5: 폰 확인**(네이버 연결, `flutter run`). 말해 보고 결과를 적는다.
  - "누구한테 온 메일만 볼 수 있어?" 류(실제 보낸 사람 이름)
  - "한 달 전쯤에 ○○한테 온 메일 찾아줘"
  - "~ 관련된 내용 들어간 메일 찾아줘"(제목에 있는 낱말, 본문에만 있는 낱말 각각)
  - 없는 이름으로 말해 0건 안내 문구가 조건을 말하는지, 찾기 전후로 안 읽은 메일 수가 그대로인지(Review Focus 5).
- [ ] **Step 6:** `TIMELINE.md` 오늘 항목에 결과를 적고 커밋 `Talk to the voice home to find mail`. 그 뒤 PR(`Closes` 줄 없이, 이 기능의 이슈가 있으면 번호를 사용자에게 물어 넣는다).
