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
            ],
          ),
        ),
      ),
    );
    expect(find.text('중요'), findsOneWidget);
  });
}
