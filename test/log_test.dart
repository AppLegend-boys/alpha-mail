import 'package:alpha_mail/main.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('AI 라이브러리가 찍는 줄은 버리고 앱의 줄은 남김', () {
    final printed = <String?>[];
    var stack = '';
    final log = withoutGemma(
      (message, {wrapWidth}) => printed.add(message),
      () => StackTrace.fromString(stack),
    );
    stack =
        '#0 main.<fn> (package:alpha_mail/main.dart:1:1)\n'
        '#1 InferenceChat.generate (package:flutter_gemma/core/chat.dart:113:5)';
    log('Current Message:\n메일 본문');
    stack = '#0 MailInbox.judgeImportance (package:alpha_mail/mail/x.dart:1:1)';
    log('importance: 3 mails');
    expect(printed, ['importance: 3 mails']);
  });
}
