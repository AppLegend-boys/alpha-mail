import 'dart:async';

import 'package:alpha_mail/mail/mail.dart';
import 'package:alpha_mail/mail/mail_account.dart';
import 'package:alpha_mail/screens/mail_view.dart';
import 'package:alpha_mail/voice/speech.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// A mic that is allowed and ready, without the platform behind it.
class FakeRecognizer extends Fake implements Recognizer {
  @override
  bool listening = false;
  @override
  bool get loaded => true;
  @override
  Future<bool> get micAllowed async => true;
  @override
  VoidCallback? onSpeech;
  @override
  Future<void> toggleListening({bool echoCancel = false}) async =>
      listening = !listening;
  @override
  void clear({bool dropPending = false}) {}
}

/// Never answers, so the read stays waiting for the mail.
class StalledAccount extends MailAccount {
  StalledAccount() : super('me', 'pw');
  @override
  Future<Mail> fetchWhole(Mail mail) => Completer<Mail>().future;
}

void main() {
  test('메일 날짜는 요일·오전/오후로, 올해가 아니면 연도까지', () {
    final now = DateTime(2026, 12, 16);
    expect(
      mailDateLabel(DateTime(2026, 12, 16, 15, 5), now),
      '12월 16일 (수) 오후 3:05',
    );
    expect(
      mailDateLabel(DateTime(2026, 1, 4, 0, 30), now),
      '1월 4일 (일) 오전 12:30',
    );
    expect(
      mailDateLabel(DateTime(2025, 3, 3, 12), now),
      '2025년 3월 3일 (월) 오후 12:00',
    );
  });

  test('휴지통으로 옮긴 메일은 앞뒤로 넘길 때 건너뜀', () {
    final mails = [for (var i = 0; i < 4; i++) Mail('보낸이$i', '제목', '', '', '')];
    final trashed = {mails[1], mails[3]};
    expect(stepPast(mails, 0, 1, trashed), 2);
    expect(stepPast(mails, 2, 1, trashed), isNull);
    expect(stepPast(mails, 2, -1, trashed), 0);
    expect(stepPast(mails, 0, -1, trashed), isNull);
  });

  testWidgets('"다음"을 듣던 읽기 화면을 닫아도 예외가 없음', (tester) async {
    final speech = FakeRecognizer();
    await tester.pumpWidget(
      MaterialApp(
        home: BriefingScreen(
          from: const [],
          speech: speech,
          mails: [
            Mail(
              '보낸이',
              '제목',
              '',
              '',
              '',
              account: StalledAccount(),
              uid: 1,
              seen: true,
              partial: true,
            ),
          ],
        ),
      ),
    );
    await tester.pump();
    expect(speech.listening, isTrue);
    await tester.pumpWidget(const SizedBox());
    expect(tester.takeException(), isNull);
    expect(speech.listening, isFalse);
  });

  group('메일 내용의 답장하기', () {
    Future<void> show(WidgetTester tester, Mail mail) => tester.pumpWidget(
      MaterialApp(
        home: BriefingScreen(from: const [], mails: [mail], autoRead: false),
      ),
    );

    Mail from(MailFolder folder, {String address = 'a@b.com'}) => Mail(
      '보낸이',
      '제목',
      '본문',
      '',
      '',
      account: MailAccount('me', 'pw'),
      uid: 1,
      seen: true,
      address: address,
      folder: folder,
    );

    testWidgets('받은 메일에는 답장하기가 있음', (tester) async {
      await show(tester, from(MailFolder.all));
      await tester.pump();
      expect(find.text('답장하기'), findsOneWidget);
    });

    testWidgets('예시 메일·보낸 메일·주소 없는 메일에는 없음', (tester) async {
      await show(tester, mockMails.first);
      await tester.pump();
      expect(find.text('답장하기'), findsNothing);
      await show(tester, from(MailFolder.sent));
      await tester.pump();
      expect(find.text('답장하기'), findsNothing);
      await show(tester, from(MailFolder.all, address: ''));
      await tester.pump();
      expect(find.text('답장하기'), findsNothing);
    });
  });
}
