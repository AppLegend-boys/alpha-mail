import 'package:flutter_test/flutter_test.dart';
import 'package:alpha_mail/screens/mail_view.dart';
import 'package:alpha_mail/voice/commands.dart';
import 'package:alpha_mail/voice/tts.dart';

void main() {
  commandTests();
  moreCommandTests();
  test('title keeps Korean and known words, drops spelled-out tags', () {
    expect(
      spokenTitle('Re: [App-Legend/POPOL-ing] [공통] 수동 테스트· 설치 안내 (Issue #57)'),
      '공통 수동 테스트 설치 안내 이슈 57번',
    );
    expect(spokenTitle('Your weekly digest'), '제목은 영어예요');
  });
  test('sender: services and bots by Korean name', () {
    expect(spokenSender('github-actions[bot]'), '깃허브 봇');
    expect(spokenSender('noreply@foo.com'), '자동 발송');
    expect(spokenSender('김철수'), '김철수');
  });
  test('intro changes wording along a run from one sender', () {
    const from = 'github-actions[bot]';
    expect(
      spokenIntro(from, 'Re: 수동 테스트 (Issue #57)'),
      '깃허브 봇이 보낸 답장이에요.\n수동 테스트 이슈 57번.',
    );
    expect(spokenIntro(from, '빌드 실패', streak: 1), '이번에도 깃허브 봇이 보냈네요.\n빌드 실패.');
    expect(spokenIntro('네이버', '안내', streak: 2), '또 네이버가 보냈습니다.\n안내.');
  });
}

void commandTests() {
  test('commands match when the recognizer spaces every syllable', () {
    expect(isYesCommand('읽 어 줘.'), isTrue);
    expect(isLaterCommand('그 만'), isTrue);
    expect(isSkipCommand('다 음.'), isTrue);
    expect(isSkipCommand('다음 주 월요일까지'), isFalse);
    expect(quickCommand('그 만'), Quick.stop);
    expect(quickCommand('다 음'), Quick.next);
    expect(quickCommand('보 내', confirming: true), Quick.send);
  });
}

void moreCommandTests() {
  test('이전 is a command, and Gemma can answer stop/next/previous', () {
    expect(quickCommand('이 전'), Quick.previous);
    expect(isPreviousCommand('이전 메일'), isTrue);
    expect(isPreviousCommand('이전 주문 내역'), isFalse);
    expect(parseIntent('{"action":"stop"}')?.action, IntentAction.stop);
    expect(parseIntent('{"action":"previous"}')?.action, IntentAction.previous);
  });
}
