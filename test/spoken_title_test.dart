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
  test('speakable reads common English names and numeric formats naturally', () {
    expect(
      speakable(
        'Google Gmail에서 API 업데이트, PDF invoice 2026.11.11 14:30 ₩10,000 15% 3~5일 3명 2개',
      ),
      '구글 지메일에서 에이피아이 업데이트, 피디에프 인보이스 '
      '이천이십육년 십일월 십일일 십사시 삼십분 만원 십오퍼센트 '
      '삼일에서 오일 세명 두개',
    );
    expect(
      speakable('GitHub Slack OTP USB 010-1234-5678'),
      '깃허브 슬랙 오티피 유에스비 공일공, 일이삼사, 오육칠팔',
    );
  });
  test('intro changes wording along a run from one sender', () {
    const from = 'github-actions[bot]';
    expect(
      spokenIntro(from, 'Re: 수동 테스트 (Issue #57)'),
      '깃허브 봇이 보낸 답장이에요.\n수동 테스트 이슈 57번.',
    );
    expect(spokenIntro(from, '빌드 실패', streak: 1), '이번에도 깃허브 봇이 보냈네요.\n빌드 실패.');
    expect(spokenIntro('네이버', '안내', streak: 2), '또 네이버가 보냈습니다.\n안내.');
    expect(spokenIntro('', '안내'), '보낸 사람 없음이 보냈어요.\n안내.');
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

  test('intro says when the mail came, by the day', () {
    final now = DateTime(2026, 12, 12, 15);
    String say(DateTime? date, {int streak = 0, String subject = '빌드 실패'}) =>
        spokenIntro(
          'github-actions[bot]',
          subject,
          streak: streak,
          date: date,
          now: now,
        );
    expect(say(DateTime(2026, 12, 12, 9)), '오늘 깃허브 봇이 보냈어요.\n빌드 실패.');
    expect(say(DateTime(2026, 12, 11, 23)), '어제 깃허브 봇이 보냈어요.\n빌드 실패.');
    expect(say(DateTime(2026, 12, 9)), '3일 전에 깃허브 봇이 보냈어요.\n빌드 실패.');
    // A week or more back: the date itself, as in "한 달 전쯤" mail.
    expect(say(DateTime(2026, 12, 5)), '12월 5일에 깃허브 봇이 보냈어요.\n빌드 실패.');
    expect(say(DateTime(2026, 11, 12)), '11월 12일에 깃허브 봇이 보냈어요.\n빌드 실패.');
    expect(say(DateTime(2025, 11, 12)), '2025년 11월 12일에 깃허브 봇이 보냈어요.\n빌드 실패.');
    expect(
      say(DateTime(2026, 12, 11), streak: 1),
      '이번에도 어제 깃허브 봇이 보냈네요.\n빌드 실패.',
    );
    expect(
      say(DateTime(2026, 11, 12), subject: 'Re: 견적'),
      '11월 12일에 깃허브 봇이 보낸 답장이에요.\n견적.',
    );
    // No date on the mail: as before.
    expect(say(null), '깃허브 봇이 보냈어요.\n빌드 실패.');
  });
}
