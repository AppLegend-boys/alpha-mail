import 'package:alpha_mail/mail/importance.dart';
import 'package:alpha_mail/mail/mail.dart';
import 'package:alpha_mail/mail/mail_account.dart';
import 'package:alpha_mail/mail/mail_inbox.dart';
import 'package:alpha_mail/screens/mail_list.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

final account = MailAccount('me', 'pw')..sentTo = {'minji@a.com'};

Mail mail(
  String subject, {
  String sender = 'x@b.com',
  bool flagged = false,
  bool bulk = false,
}) => Mail(
  '보낸이',
  subject,
  '',
  '',
  '',
  account: account,
  sender: sender,
  flagged: flagged,
  bulk: bulk,
);

void main() {
  group('AI 중요 판단', aiTests);

  test('mailKind: 중요가 광고·대량 발송보다 우선', () {
    expect(mailKind(mail('(광고) 할인', flagged: true)), MailKind.important);
    expect(
      mailKind(mail('(광고) 안녕', sender: 'minji@a.com')),
      MailKind.important,
    );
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
    expect(readOrder(list).map((m) => m.subject), [
      'i1',
      'i2',
      'n1',
      'n2',
      'b1',
    ]);
  });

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

  test('받은 것이 전부 광고면 서버 수가 더 많아도 0건', () {
    final inbox = MailInbox()
      ..accounts = [account]
      ..unread[account.address] = [mail('(광고) a')]
      ..unreadTotal[account.address] = 30;
    expect(inbox.toReadCount, 0);
  });

  test('계정이 없으면 예시 메일 전부', () {
    expect(MailInbox().toReadCount, mockMails.length);
  });

  testWidgets('목록은 중요 메일에만 표시', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Material(
          child: Column(
            children: [
              MailTile(mail('i', flagged: true), read: false, onTap: () {}),
              MailTile(mail('n'), read: false, onTap: () {}),
              MailTile(mail('(광고) 할인'), read: false, onTap: () {}),
            ],
          ),
        ),
      ),
    );
    expect(find.text('중요'), findsOneWidget);
    expect(find.text('광고'), findsOneWidget);
  });
}

void aiTests() {
  Mail unread(int uid, String subject) =>
      Mail('보낸이', subject, '본문', '', '', account: account, uid: uid);

  setUp(() {
    account.aiImportant = {};
    account.aiAds = {};
  });

  test('AI 답에서 있는 번호만 받음', () {
    final judged = parseJudged('{"important":[0,2,9,-1],"ads":[1]}', 3)!;
    expect(judged.important, [0, 2]);
    expect(judged.ads, [1]);
    expect(parseJudged('```json\n{"important":[1]}\n```', 3)!.important, [1]);
    expect(parseJudged('{"important":"1","ads":[]}', 3)!.important, isEmpty);
    // Not an answer at all, unlike one that picks nothing.
    expect(parseJudged('모르겠어요', 3), isNull);
    expect(parseJudged('{"important":[1', 3), isNull);
    expect(parseJudged('{"action":"read"}', 3), isNull);
  });

  test('형식에 안 맞는 답이면 다음에 다시 물음', () async {
    var calls = 0;
    final inbox = MailInbox(
      judge: (_) async => ++calls == 1 ? '모르겠어요' : '{"important":[0]}',
    )..accounts = [account];
    inbox.unread[account.address] = [unread(1, '회의')];
    await inbox.judgeImportance(account);
    await inbox.judgeImportance(account);
    expect(account.aiImportant, {1});
  });

  test('AI가 본 광고는 광고 표시만 하고 맨 뒤에 읽음', () async {
    final inbox = MailInbox(judge: (_) async => '{"important":[2],"ads":[0,2]}')
      ..accounts = [account];
    inbox.unread[account.address] = [
      unread(1, '여름 특가'),
      unread(2, '안부'),
      unread(3, '빌드 실패'),
    ];
    await inbox.judgeImportance(account);
    expect(mailKind(inbox.mails.first), MailKind.promo);
    // Picked as both: important wins.
    expect(inbox.toRead.map((m) => m.subject), ['빌드 실패', '안부', '여름 특가']);
  });

  test('AI가 고른 메일은 중요, 광고는 묻지 않고 한 번 본 메일은 다시 묻지 않음', () async {
    final prompts = <String>[];
    final inbox = MailInbox(
      judge: (prompt) async {
        prompts.add(prompt);
        return '{"important":[1]}';
      },
    )..accounts = [account];
    inbox.unread[account.address] = [
      unread(1, '소식지'),
      unread(2, '(광고) 할인'),
      unread(3, '빌드 실패'),
    ];
    await inbox.judgeImportance(account);
    await inbox.judgeImportance(account);
    expect(prompts, hasLength(1));
    expect(prompts.single, isNot(contains('할인')));
    expect(inbox.toRead.map((m) => m.subject), ['빌드 실패', '소식지']);
  });

  test('모델이 없거나 실패하면 다음에 다시 시도', () async {
    String? answer;
    var calls = 0;
    final inbox = MailInbox(
      judge: (_) async {
        calls++;
        if (calls == 2) throw StateError('gpu');
        return answer;
      },
    )..accounts = [account];
    inbox.unread[account.address] = [unread(1, '회의')];
    await inbox.judgeImportance(account);
    await inbox.judgeImportance(account);
    answer = '{"important":[0]}';
    await inbox.judgeImportance(account);
    expect(calls, 3);
    expect(account.aiImportant, {1});
  });

  test('받은편지함의 번호는 보낸 메일·휴지통에 적용하지 않음', () {
    account.aiImportant = {1};
    for (final folder in [MailFolder.sent, MailFolder.trash]) {
      final other = Mail(
        '',
        '',
        '',
        '',
        '',
        account: account,
        uid: 1,
        folder: folder,
      );
      expect(mailKind(other), MailKind.normal);
    }
  });
}
