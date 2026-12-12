# 중요 메일 우선·광고 제외 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 음성으로 읽을 때 중요 메일부터 읽고 광고는 빼며, 목록에 `중요`를 표시한다.

**Architecture:** 목록을 받을 때 이미 오는 헤더·플래그를 `Mail`에 담고, `mail.dart`의 순수 함수가 분류·정렬한다. `MailInbox`가 읽을 목록과 건수를 내고, 음성 흐름은 그것만 본다.

**Tech Stack:** Flutter, `enough_mail` 2.1.7. 새 의존성 없음.

**Spec:** `docs/superpowers/specs/2026-12-08-mail-priority-design.md`

## Global Constraints

- 메일을 삭제·이동하지 않는다. 분류에 외부 서버·Gemma를 쓰지 않는다.
- 우선순위: 중요 > 광고 > 대량 발송 > 일반. 읽는 순서: 중요 → 일반 → 대량 발송, 같은 분류 안에서는 최신순. 광고는 읽지 않는다.
- 광고: 제목이 `(광고)` 또는 `[광고]`로 시작. 대량 발송: `List-Unsubscribe` 헤더. 중요: `\Flagged` 또는 보낸 상대.
- 보낸 상대: 계정마다 보낸 메일 최근 200건의 To·Cc, 소문자로 비교. 실패해도 오류를 띄우지 않는다.
- 화면 목록의 순서, 계정별 안 읽은 수, 메일 메뉴의 `(N건)`은 바꾸지 않는다.

## Review Focus

- 안 읽은 메일이 광고뿐: 빈 낭독 화면 없이 "읽을 새 메일이 없어요" (Task 2 테스트)
- 서버 안 읽은 수가 받은 20건보다 많음: 전체 수에서 받은 것 중 광고만 뺌 (Task 2 테스트)
- 보낸 상대와 대소문자만 다른 주소: 중요 (Task 1 테스트)
- 보낸 사람·헤더가 없는 메일: 일반, 예외 없음 (Task 1 테스트)
- 보낸 메일함이 없거나 비어 있음: 안 읽은 메일은 그대로 보이고 오류 없음 (Task 2, `onError`로 삼킴)

---

### Task 1: 분류와 순서

**Files:**
- Modify: `lib/mail/mail.dart` (`Mail`)
- Modify: `lib/mail/mail_account.dart` (`MailAccount` 필드, `_toMail`)
- Test: `test/mail_priority_test.dart` (새 파일)

**Interfaces:**
- Produces: `Mail`의 `String sender = ''`(From 주소, 소문자), `bool flagged = false`, `bool bulk = false`
- Produces: `MailAccount.sentTo` → `Set<String> sentTo = const {}` (소문자, 저장하지 않음)
- Produces: `enum MailKind { important, normal, bulk, ad }`, `MailKind mailKind(Mail mail)`, `List<Mail> readOrder(List<Mail> newestFirst)` (`mail.dart`)

- [ ] **Step 1: 실패하는 테스트 작성**

```dart
import 'package:alpha_mail/mail/mail.dart';
import 'package:alpha_mail/mail/mail_account.dart';
import 'package:flutter_test/flutter_test.dart';

final account = MailAccount('me', 'pw')..sentTo = {'minji@a.com'};

Mail mail(
  String subject, {
  String sender = 'x@b.com',
  bool flagged = false,
  bool bulk = false,
}) => Mail('보낸이', subject, '', '', '',
    account: account, sender: sender, flagged: flagged, bulk: bulk);

void main() {
  test('mailKind: 중요가 광고·대량 발송보다 우선', () {
    expect(mailKind(mail('(광고) 할인', flagged: true)), MailKind.important);
    expect(mailKind(mail('(광고) 안녕', sender: 'minji@a.com')), MailKind.important);
    expect(mailKind(mail('(광고) 할인', bulk: true)), MailKind.ad);
    expect(mailKind(mail('  [광고] 할인')), MailKind.ad);
    expect(mailKind(mail('Re: (광고) 문의')), MailKind.normal);
    expect(mailKind(mail('영수증', bulk: true)), MailKind.bulk);
    expect(mailKind(const Mail('', '', '', '', '')), MailKind.normal);
  });

  test('readOrder: 중요 → 일반 → 대량 발송, 광고 제외, 안에서는 받은 순서', () {
    final list = [
      mail('b1', bulk: true),
      mail('n1'),
      mail('(광고) a'),
      mail('i1', flagged: true),
      mail('n2'),
      mail('i2', sender: 'minji@a.com'),
    ];
    expect(readOrder(list).map((m) => m.subject), ['i1', 'i2', 'n1', 'n2', 'b1']);
  });
}
```

- [ ] **Step 2: 실패 확인** — `flutter test test/mail_priority_test.dart` → `sentTo`·`mailKind` 미정의로 컴파일 실패
- [ ] **Step 3: 위 Interfaces 구현.** `mailKind`는 `mail.account?.sentTo`에 `mail.sender`가 있는지 본다(보낸 상대는 계정별). `readOrder`는 분류별로 걸러 이어 붙인다(`List.sort`는 순서를 보장하지 않음).
- [ ] **Step 4: `_toMail`에서 채우기** — `sender: m.from?.firstOrNull?.email.toLowerCase() ?? ''`, `flagged: m.isFlagged`, `bulk: m.getHeaderValue('list-unsubscribe') != null`. `address`는 회신 주소(Reply-To)라 쓰지 않는다.
- [ ] **Step 5: 통과 확인** — `flutter test test/mail_priority_test.dart` → PASS
- [ ] **Step 6: 커밋** — `feat: classify mails as important, normal, bulk or ad`

### Task 2: 읽을 목록·건수와 보낸 상대

**Files:**
- Modify: `lib/mail/mail_inbox.dart`
- Modify: `lib/mail/mail_account.dart` (`fetchSentTo`)
- Test: `test/mail_priority_test.dart`

**Interfaces:**
- Consumes: Task 1의 `readOrder`, `mailKind`, `MailAccount.sentTo`
- Produces: `Future<Set<String>> MailAccount.fetchSentTo()` (소문자 주소)
- Produces: `List<Mail> MailInbox.toRead`, `int MailInbox.toReadCount`, `int MailInbox.toReadIn(MailAccount account)`

- [ ] **Step 1: 실패하는 테스트 추가** (`import 'package:alpha_mail/mail/mail_inbox.dart';`)

```dart
  test('건수는 서버 수에서 받은 광고만 뺌', () {
    final inbox = MailInbox()
      ..accounts = [account]
      ..unread[account.address] = [mail('(광고) a'), mail('n1')]
      ..unreadTotal[account.address] = 30;
    expect(inbox.toReadIn(account), 29);
    expect(inbox.toReadCount, 29);
  });

  test('광고뿐이면 읽을 것이 없음', () {
    final inbox = MailInbox()
      ..accounts = [account]
      ..unread[account.address] = [mail('(광고) a')]
      ..unreadTotal[account.address] = 1;
    expect(inbox.toRead, isEmpty);
    expect(inbox.toReadCount, 0);
  });

  test('계정이 없으면 예시 메일 전부', () {
    expect(MailInbox().toReadCount, mockMails.length);
  });
```

- [ ] **Step 2: 실패 확인** — `flutter test test/mail_priority_test.dart` → 미정의
- [ ] **Step 3: `MailInbox` 구현.** `toRead => readOrder(mails)`. `toReadIn`은 `unreadTotal - 광고 수`. `toReadCount`는 계정 합, 계정이 없으면 `toRead.length`.
- [ ] **Step 4: `fetchSentTo` 구현.** `_inInbox(folder: MailFolder.sent, …)`에서 비어 있지 않으면 `fetchRecentMessages(messageCount: 200, criteria: '(UID ENVELOPE)')`, `m.envelope?.to`와 `m.envelope?.cc`의 `email`을 소문자로 모아 돌려준다. 이 방식에서는 `m.to`·`m.cc`가 비어 있다(2.1.7은 봉투의 받는 사람을 헤더에 넣지 않음).
- [ ] **Step 5: `_setUnread`에서 시작** (새 계정 연결과 새로고침이 모두 지남). 기다리지 않고, 앱 실행 중 계정마다 한 번만(진행 중·성공한 주소를 `Set<String>`에 기억). 성공하면 연결된 내 주소들(소문자)을 뺀 값을 `account.sentTo`에 넣고 `notifyListeners()`, 실패하면 `debugPrint`하고 주소를 빼 다음 새로고침에 다시 시도. `errors`에는 넣지 않는다.
- [ ] **Step 6: 통과 확인** — `flutter test` → 전부 PASS
- [ ] **Step 7: 커밋** — `feat: order unread mail for reading and learn who the user writes to`

### Task 3: 화면 연결

**Files:**
- Modify: `lib/screens/home.dart` (`_talk`, `_openBriefing`, 말풍선, 말로 확인하기 카드, `VoiceHome(unread:)`)
- Modify: `lib/screens/voice_home.dart` (`_ask`, Gemma 목록, `_startReading`, 첫 화면 계정별 건수)
- Modify: `lib/screens/mail_list.dart` (`MailTile`)
- Modify: `TIMELINE.md`
- Test: `test/mail_priority_test.dart`

**Interfaces:**
- Consumes: `MailInbox.toRead`, `toReadCount`, `toReadIn`, `mailKind`

- [ ] **Step 1: 실패하는 테스트 추가** (`flutter/material.dart`, `package:alpha_mail/screens/mail_list.dart` import)

```dart
  testWidgets('목록은 중요 메일에만 표시', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Material(
        child: Column(children: [
          MailTile(mail('i', flagged: true), read: false, onTap: () {}),
          MailTile(mail('n'), read: false, onTap: () {}),
        ]),
      ),
    ));
    expect(find.text('중요'), findsOneWidget);
  });
```

- [ ] **Step 2: 실패 확인** → `findsOneWidget` 실패 (0개)
- [ ] **Step 3: `MailTile`에 표시.** 보낸 사람 이름 바로 뒤에 `StatusChip('중요', colors.primary)`. 긴 이름은 계속 말줄임. 보낸 메일함과 즐겨찾기(`MailFolder.sent`·`starred`, 즐겨찾기는 전부 별표라 의미 없음)에는 붙이지 않는다. 즐겨찾기 메일의 `Mail.folder`가 `starred`가 아니면 `MailTile`에 `bool showImportant = true`를 두고 목록 화면에서 끈다.
- [ ] **Step 4: `home.dart` 교체.** 낭독 쪽의 `_inbox.mails` → `_inbox.toRead`, `_unreadCount` → `_inbox.toReadCount` (`_talk`, `_openBriefing`, 말풍선, 카드, `VoiceHome(unread:)`). 메일 메뉴의 `unreadCount:`와 작성 화면의 `contacts`는 그대로. "안 읽은 메일이 없어요" 두 곳은 "읽을 새 메일이 없어요"로.
- [ ] **Step 5: `voice_home.dart` 교체.** `widget.inbox.mails` → `widget.inbox.toRead` (`_ask`의 빈 목록 확인, Gemma 목록, `_startReading`의 두 곳). 첫 화면의 계정별 건수는 표시 값과 `> 0` 조건 모두 `inbox.toReadIn(a)` (광고만 있는 계정이 "0건"으로 뜨지 않게). 빈 안내 문구는 "읽을 새 메일이 없어요.", 첫 화면 부제는 "읽을 메일을 모두 확인했어요".
- [ ] **Step 6: 남은 곳 확인** — `rg -n 'inbox\.mails|_unreadCount|unreadTotal' lib/screens` 의 각 줄이 낭독이 아니라 화면 숫자·연락처·로딩 판단인지 확인
- [ ] **Step 7: `TIMELINE.md` 맨 위에 2026-12-08 항목** — 분류 기준, **결정:** 광고는 말없이 건너뜀·규칙부터, 남은 것: 실제 네이버·Gmail·Outlook 메일로 분류 확인
- [ ] **Step 8: 전체 확인** — `flutter analyze` → No issues found, `flutter test` → 전부 PASS
- [ ] **Step 9: 커밋** — `feat: read important mail first and skip ads`
