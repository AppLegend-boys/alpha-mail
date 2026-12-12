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
}
