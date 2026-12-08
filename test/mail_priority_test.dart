import 'package:alpha_mail/mail/mail.dart';
import 'package:alpha_mail/mail/mail_account.dart';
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
}
