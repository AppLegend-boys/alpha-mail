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

  test('홈의 중요·광고 건수는 받은 메일 기준, 없는 쪽은 빼고 말함', () {
    final inbox = MailInbox()..accounts = [account];
    inbox.unread[account.address] = [
      mail('i', flagged: true),
      mail('(광고) a'),
      mail('n'),
    ];
    expect(inbox.highlights, '최근 메일 중 중요 1건, 광고 1건');
    inbox.unread[account.address] = [mail('(광고) a')];
    inbox.notifyListeners();
    expect(inbox.highlights, '최근 메일 중 광고 1건');
    inbox.unread[account.address] = [mail('n')];
    inbox.notifyListeners();
    expect(inbox.highlights, isNull);
    expect(MailInbox().highlights, isNull);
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

  /// Answers by the subject in the prompt's last "제목:" line.
  MailInbox judging(Map<String, String> answers, [List<String>? asked]) =>
      MailInbox(
        judge: (prompt) async {
          final subject = prompt
              .split('\n')
              .lastWhere((line) => line.startsWith('제목: '))
              .substring(4);
          asked?.add(subject);
          return answers[subject] ?? '보통';
        },
      )..accounts = [account];

  test('AI 답은 세 낱말 중 하나만 받음', () {
    expect(parseVerdict('중요'), MailKind.important);
    expect(parseVerdict(' 광고.\n'), MailKind.promo);
    expect(parseVerdict('답: "보통"'), MailKind.normal);
    expect(parseVerdict('중요하지 않아요'), isNull);
    expect(parseVerdict('중요, 광고'), isNull);
    expect(parseVerdict(''), isNull);
  });

  test('한 통씩 묻고, (광고)는 묻지 않고, 한 번 본 메일은 다시 묻지 않음', () async {
    final asked = <String>[];
    final inbox = judging({'빌드 실패': '중요', '여름 특가': '광고'}, asked);
    inbox.unread[account.address] = [
      unread(1, '여름 특가'),
      unread(2, '(광고) 할인'),
      unread(3, '안부'),
      unread(4, '빌드 실패'),
    ];
    await inbox.judgeImportance(account);
    await inbox.judgeImportance(account);
    expect(asked, ['여름 특가', '안부', '빌드 실패']);
    // The model's ad is still read, last; the marked one never.
    expect(inbox.toRead.map((m) => m.subject), ['빌드 실패', '안부', '여름 특가']);
  });

  test('AI에게는 한 번에 하나만 걸어 둠', () async {
    var running = 0, most = 0;
    final other = MailAccount('other', 'pw');
    final inbox = MailInbox(
      judge: (_) async {
        most = ++running > most ? running : most;
        await Future<void>.delayed(Duration.zero);
        running--;
        return '보통';
      },
    )..accounts = [account, other];
    inbox.unread[account.address] = [unread(1, 'a'), unread(2, 'b')];
    inbox.unread[other.address] = [
      Mail('', 'c', '', '', '', account: other, uid: 1),
    ];
    await Future.wait([
      inbox.judgeImportance(account),
      inbox.judgeImportance(other),
    ]);
    expect(most, 1);
  });

  test('모델이 없거나 실패하거나 답이 이상하면 다음에 다시 물음', () async {
    var calls = 0;
    final inbox = MailInbox(
      judge: (_) async => switch (++calls) {
        1 => null,
        2 => throw StateError('gpu'),
        3 => '모르겠어요',
        _ => '중요',
      },
    )..accounts = [account];
    inbox.unread[account.address] = [unread(1, '회의')];
    for (var i = 0; i < 4; i++) {
      await inbox.judgeImportance(account);
    }
    expect(calls, 4);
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
