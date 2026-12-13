import 'package:flutter_test/flutter_test.dart';

import 'package:alpha_mail/mail/mail.dart';
import 'package:alpha_mail/voice/commands.dart';
import 'package:alpha_mail/voice/reply_draft.dart';

void main() {
  test('a draft with blanks is split from its questions', () {
    final d = parseReplyDraft(
        '안녕하세요. [시간]까지 보내 드리겠습니다.\n===\n[시간] 몇 시까지라고 할까요?');
    expect(d?.text, '안녕하세요. [시간]까지 보내 드리겠습니다.');
    expect(d?.blanks.length, 1);
    expect(d?.blanks.first.label, '시간');
    expect(d?.blanks.first.question, '몇 시까지라고 할까요?');
    expect(parseReplyDraft('안녕하세요. 내일 보내 드리겠습니다.')?.blanks, isEmpty);
  });

  test('a malformed draft is refused', () {
    expect(parseReplyDraft('[시간]까지\n===\n'), isNull);
    expect(parseReplyDraft('내일 보내겠습니다\n===\n[시간] 몇 시?'), isNull);
    expect(parseReplyDraft('[시간]과 [시간]\n===\n[시간] 몇 시?\n[시간] 언제?'), isNull);
  });

  test('an answer is cleaned and filled in', () {
    expect(cleanAnswer('세 시까지요'), '세 시까지');
    expect(cleanAnswer('오전 열 시예요.'), '오전 열 시');
    expect(cleanAnswer('내일이요'), '내일');
    expect(cleanAnswer('[급해요]'), '급해');
    expect(fillBlank('[시간]까지 드리겠습니다.', '시간', '세 시까지요'),
        '세 시까지 드리겠습니다.');
    expect(fillBlank('[시간]까지 드리겠습니다.', '시간', '세 시요'),
        '세 시까지 드리겠습니다.');
    expect(hasBlank('안녕하세요 [시간]'), isTrue);
    expect(hasBlank('안녕하세요'), isFalse);
  });

  test('blanks do not count against a draft', () {
    expect(draftProblem('안녕하세요. [시간]까지 보내 드리겠습니다.'), isNull);
    expect(draftProblem('[시간]'), isNotNull);
  });

  test('the reply prompt carries tone and the previous draft', () {
    final mail = Mail('a', 's', 'b', '짧음', '');
    final p = replyPrompt(mail, '좋아요', tone: '단정한 말투');
    expect(p, contains('단정한 말투'));
    expect(p, contains('좋아요'));
    final q = replyPrompt(mail, '짧게',
        tone: 't', previous: const ReplyDraft(text: '이전 초안', blanks: []));
    expect(q, contains('이전 초안'));
  });
}
