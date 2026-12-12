import 'package:alpha_mail/mail/bundle.dart';
import 'package:alpha_mail/mail/mail.dart';
import 'package:alpha_mail/mail/mail_account.dart';
import 'package:alpha_mail/screens/mail_list.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class MarkingAccount extends MailAccount {
  MarkingAccount() : super('me', 'pw');
  final marked = <List<int>>[];
  @override
  Future<void> markSeenAll(List<int> uids) async => marked.add(uids);
}

final account = MarkingAccount()..sentTo = {'minji@a.com'};
var _uid = 0;

Mail mail(
  String subject, {
  String sender = 'notifications@github.com',
  String from = '작성자',
  bool bulk = true,
  bool flagged = false,
  bool seen = false,
  MailAccount? of,
}) => Mail(
  from,
  subject,
  '',
  '',
  '',
  account: of ?? account,
  uid: ++_uid,
  sender: sender,
  bulk: bulk,
  flagged: flagged,
  seen: seen,
);

List<List<String>> subjects(List<List<Mail>> units) => [
  for (final unit in units) [for (final m in unit) m.subject],
];

void main() {
  test('같은 주소의 자동 발송 3건 이상만 묶고, 첫 메일 자리에 둠', () {
    final list = [
      mail('g1'),
      mail('n', sender: 'news@b.com'),
      mail('g2'),
      mail('g3'),
      mail('n2', sender: 'news@b.com'),
    ];
    expect(subjects(bundle(list)), [
      ['g1', 'g2', 'g3'],
      ['n'],
      ['n2'],
    ]);
  });

  test('사람·별표 메일과 다른 계정은 섞어 묶지 않음', () {
    final other = MailAccount('other', 'pw');
    final list = [
      for (var i = 0; i < 3; i++) mail('p$i', sender: 'kim@c.com', bulk: false),
      for (var i = 0; i < 3; i++) mail('m$i', sender: 'minji@a.com'),
      mail('s1', flagged: true),
      mail('s2'),
      mail('s3'),
      mail('s4', of: other),
    ];
    expect(bundle(list).every((unit) => unit.length == 1), isTrue);
  });

  test('AI가 중요로 본 메일은 묶지 않고 따로 둠', () {
    final list = [mail('g1'), mail('실패'), mail('g2'), mail('g3')];
    account.aiImportant = {list[1].uid!};
    addTearDown(() => account.aiImportant = {});
    expect(subjects(bundle(list)), [
      ['g1', 'g2', 'g3'],
      ['실패'],
    ]);
  });

  test('보낸 곳 이름: 이름이 같으면 그 이름, 다르면 주소의 도메인', () {
    expect(
      bundleName([mail('a', from: 'GitHub'), mail('b', from: 'GitHub')]),
      'GitHub',
    );
    expect(bundleName([mail('a', from: '가'), mail('b', from: '나')]), 'github');
    expect(
      bundleName([
        mail('a', from: '가', sender: 'no-reply@mail.shop.co.kr'),
        mail('b', from: '나', sender: 'no-reply@mail.shop.co.kr'),
      ]),
      'shop',
    );
  });

  test('"하나하나 요약해 드릴까요?"의 대답', () {
    for (final said in [
      '네',
      '응.',
      '네, 해 주세요',
      '그래',
      '요약해 줘',
      '읽어 줘',
      '아니 그냥 읽어 줘',
    ]) {
      expect(bundleAnswer(said), isTrue, reason: said);
    }
    for (final said in ['아니', '아니요', '아뇨 됐어요', '괜찮아', '나중에', '다음']) {
      expect(bundleAnswer(said), isFalse, reason: said);
    }
    // Chatter, and the app's own voice leaking back into the mic.
    for (final said in [
      '오늘 날씨',
      '네이버 말고',
      '',
      '다음 PR에서 빌드가 실패했어요',
      '하나하나 요약해 드릴까요',
      '네 또는 아니요로 말씀해 주세요',
    ]) {
      expect(bundleAnswer(said), isNull, reason: said);
    }
  });

  test('묶음 읽음 처리는 한 번에, 안 읽은 것만', () async {
    account.marked.clear();
    final read = <String>[];
    final group = [mail('a'), mail('b', seen: true), mail('c')];
    markAllRead(group, (m) => read.add(m.subject));
    await Future<void>.delayed(Duration.zero);
    expect(account.marked.single, [group[0].uid, group[2].uid]);
    expect(read, ['a', 'c']);
  });

  testWidgets('묶음 줄은 건수와 최신 제목을 보이고 누르면 펼침', (tester) async {
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Material(
          child: BundleTile(
            [mail('최신 실패', from: '가'), mail('b', from: '나'), mail('c')],
            read: false,
            open: false,
            onTap: () => taps++,
          ),
        ),
      ),
    );
    expect(find.text('github'), findsOneWidget);
    expect(find.text('묶음 3건'), findsOneWidget);
    expect(find.text('최신 실패 외 2건'), findsOneWidget);
    await tester.tap(find.text('묶음 3건'));
    expect(taps, 1);
  });
}
