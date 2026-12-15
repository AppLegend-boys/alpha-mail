import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:alpha_mail/mail/mail.dart';
import 'package:alpha_mail/mail/profile.dart';
import 'package:alpha_mail/mail/tone.dart';
import 'package:alpha_mail/screens/settings.dart';
import 'package:alpha_mail/voice/commands.dart';
import 'package:alpha_mail/voice/reply_draft.dart';

void main() {
  test('a draft with blanks is split from its questions', () {
    final d = parseReplyDraft(
      '안녕하세요. [시간]까지 보내 드리겠습니다.\n===\n[시간] 몇 시까지라고 할까요?',
    );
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
    expect(fillBlank('[시간]까지 드리겠습니다.', '시간', '세 시까지요'), '세 시까지 드리겠습니다.');
    expect(fillBlank('[시간]까지 드리겠습니다.', '시간', '세 시요'), '세 시까지 드리겠습니다.');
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
    final q = replyPrompt(
      mail,
      '짧게',
      tone: 't',
      previous: const ReplyDraft(text: '이전 초안', blanks: []),
    );
    expect(q, contains('이전 초안'));
    expect(p, contains('서명이나 보내는 사람의 이름은 쓰지 마세요.'));
    expect(p, isNot(contains('숫자, 이름')));
    expect(p, contains('사용자: "내일 보낼게요"'));
    expect(p, contains('[시간] 몇 시까지라고 할까요?'));
    expect(p, contains('사용자: "확인했어요"'));
  });

  test(
    'a tone note must be one short line with no address, link or number',
    () {
      expect(toneNoteProblem('짧고 단정한 ~드립니다 체, 인사는 안녕하세요로 시작'), isNull);
      for (final bad in [
        '',
        'ㄱ' * 101,
        'hong@naver.com으로 써요',
        'https://x.com 말투',
        '3시에 쓰는 말투',
      ]) {
        expect(toneNoteProblem(bad), isNotNull, reason: bad);
      }
      expect(toneNoteProblem('ㄱ' * 100), isNull);
    },
  );

  test('the tone is the saved note only when "past" has one', () {
    expect(toneFor(const AppSettings()), neatTone);
    expect(
      toneFor(const AppSettings(replyTone: 'past', replyToneNote: '짧고 단정함')),
      '짧고 단정함',
    );
    expect(toneFor(const AppSettings(replyTone: 'past')), neatTone);
    expect(
      toneFor(const AppSettings(replyTone: 'neat', replyToneNote: 'x')),
      neatTone,
    );
  });

  test('the tone settings round-trip and old files read as ask/null', () {
    final s = AppSettings.fromJson(
      jsonDecode(
            jsonEncode(
              const AppSettings(
                replyTone: 'past',
                replyToneNote: '단정함',
              ).toJson(),
            ),
          )
          as Map<String, dynamic>,
    );
    expect(s.replyTone, 'past');
    expect(s.replyToneNote, '단정함');
    final old = AppSettings.fromJson({'listSize': 10});
    expect(old.replyTone, 'ask');
    expect(old.replyToneNote, isNull);
  });

  test('the tone note prompt shows at most 3 mails of 300 characters', () {
    final p = toneNotePrompt(['가' * 400, '나', '다', '꽃' * 50]);
    expect(p, contains('내용·이름·숫자는 쓰지 마세요'));
    expect(p, contains('가' * 300));
    expect(p, isNot(contains('가' * 301)));
    expect(p, isNot(contains('꽃')));
    expect(p, contains("말투를 알 수 없으면 '정중한 존댓말'이라고만 답하세요."));
  });

  test('a tone note with full-width digits is rejected', () {
    expect(toneNoteProblem('３시에 쓰는 말투'), isNotNull);
  });

  test('an unknown saved tone falls back to ask', () {
    for (final bad in ['foo', 3, null, 'ask']) {
      expect(AppSettings.fromJson({'replyTone': bad}).replyTone, 'ask');
    }
    expect(AppSettings.fromJson({'replyTone': 'neat'}).replyTone, 'neat');
    expect(AppSettings.fromJson({'replyTone': 'past'}).replyTone, 'past');
  });

  test('openBlank holds only the listed blanks that are still there', () {
    expect(openBlank('안녕하세요 [시간]까지', ['[시간]']), isTrue);
    expect(openBlank('안녕하세요 세 시까지', ['[시간]']), isFalse);
    expect(openBlank('[공지] 안내', []), isFalse);
    expect(openBlank('[공지] 안내 [시간]', ['[시간]']), isTrue);
  });

  test('withDraft changes only the draft', () {
    const m = Mail(
      '보낸이',
      '제목',
      '본문',
      '1분',
      '',
      address: 'a@b.c',
      senderAddress: 'a@b.c',
      uid: 3,
      messageId: '<x>',
    );
    final d = m.withDraft('x');
    expect(d.draft, 'x');
    expect(
      [d.from, d.subject, d.body, d.address, d.uid, d.messageId],
      ['보낸이', '제목', '본문', 'a@b.c', 3, '<x>'],
    );
  });

  test('a tone answer picks neat or past, or nothing when unclear', () {
    for (final s in [
      '1',
      '1번',
      '일 번',
      '첫 번째',
      '첫째요',
      '단정',
      '단정한 말투로 해 줘',
      '하나',
    ]) {
      expect(parseToneChoice(s), 'neat', reason: s);
    }
    for (final s in ['2', '2번이요', '이 번', '두 번째', '둘째', '전에', '전에 보낸 메일 말투']) {
      expect(parseToneChoice(s), 'past', reason: s);
    }
    for (final s in ['', '음', '일단 써 줘', '단정한 거 말고 전에 보낸 거', '이번 메일']) {
      expect(parseToneChoice(s), isNull, reason: s);
    }
  });

  test('"몰라" and "나중에" said alone give up a blank', () {
    for (final s in [
      '몰라',
      '몰라요',
      '모르겠어',
      '잘 모르겠어요.',
      '모르겠습니다',
      '나중에',
      '나중에요',
    ]) {
      expect(isDontKnow(s), isTrue, reason: s);
    }
    for (final s in ['세 시', '나중에 다시 드릴게요', '모레요', '']) {
      expect(isDontKnow(s), isFalse, reason: s);
    }
  });

  test('blanksIn lists each blank still in the text once', () {
    expect(blanksIn('[시간]까지 [장소]에서, [시간]'), ['[시간]', '[장소]']);
    expect(blanksIn('세 시까지'), isEmpty);
  });

  test('an answer cleaned to nothing is empty', () {
    expect(cleanAnswer('요'), '');
  });

  test('question lines may carry list bullets', () {
    for (final q in [
      '- [시간] 몇 시?',
      '* [시간] 몇 시?',
      '• [시간] 몇 시?',
      '1. [시간] 몇 시?',
      '1) [시간] 몇 시?',
    ]) {
      final d = parseReplyDraft('[시간]까지 보내겠습니다.\n===\n$q');
      expect(d?.blanks.single, const Blank('시간', '몇 시?'), reason: q);
    }
    expect(parseReplyDraft('[시간]까지\n===\n- '), isNull);
    expect(parseReplyDraft('내일 보내겠습니다\n===\n- [시간] 몇 시?'), isNull);
    expect(parseReplyDraft('[시간]까지\n===\n- [시간] 몇 시?\n1. [시간] 언제?'), isNull);
  });

  test('a filler sound is no answer', () {
    for (final s in ['음', '어', '으음', '음…', '그', '음...']) {
      expect(isFiller(s), isTrue, reason: s);
    }
    for (final s in ['열 시', '내일', '어제', '세 시']) {
      expect(isFiller(s), isFalse, reason: s);
    }
  });

  test('replyPrompt ends the examples with the chosen closing', () {
    final mail = Mail('a', 's', 'b', '짧음', '');
    final wish = replyPrompt(mail, '좋아요', tone: 't', closing: '좋은 하루 보내세요.');
    expect(wish, contains('마무리 인사는 "좋은 하루 보내세요."'));
    expect(wish, contains('보내 드리겠습니다. 좋은 하루 보내세요.\n==='));
    expect(wish, contains('잘 확인했습니다. 좋은 하루 보내세요.\n'));
    expect(wish, isNot(contains('감사합니다.')));
    final none = replyPrompt(mail, '좋아요', tone: 't', closing: '');
    expect(none, contains('마무리 인사 줄은 쓰지 마세요.'));
    expect(none, isNot(contains('마무리 인사는')));
    expect(none, isNot(contains('마무리 인사로 끝나는')));
    expect(none, isNot(contains('감사합니다.')));
    expect(none, contains('보내 드리겠습니다.\n==='));
    expect(none, contains('잘 확인했습니다.\n'));
    final plain = replyPrompt(mail, '좋아요', tone: 't');
    expect(plain, contains('보내 드리겠습니다. 감사합니다.\n==='));
    expect(plain, isNot(contains('용도:')));
  });

  test('replyPrompt carries the purpose and never a name', () {
    final mail = Mail('a', 's', 'b', '짧음', '');
    final p = replyPrompt(
      mail,
      '좋아요',
      tone: 't',
      closing: closingPhrase('wish'),
      purpose: purposeNote('work'),
    );
    expect(p, contains('용도: 업무 메일이라 격식 있게.'));
    for (final q in [p, replyPrompt(mail, '좋아요', tone: 't', closing: '')]) {
      expect(q, isNot(contains('박건우')));
      expect(q, isNot(contains('드림')));
      expect(q, contains('서명이나 보내는 사람의 이름은 쓰지 마세요.'));
    }
  });

  test('outgoingReply signs once, and not at all without a name', () {
    const s = AppSettings(fullName: '박건우', affiliation: '경영지원팀 대리');
    final once = outgoingReply('안녕하세요.', s);
    expect(once, '안녕하세요.\n\n박건우 드림\n경영지원팀 대리');
    expect(outgoingReply(once, s), once);
    expect(outgoingReply('안녕하세요.', const AppSettings()), '안녕하세요.');
    expect(
      outgoingReply('안녕하세요.', const AppSettings(fullName: '  ')),
      '안녕하세요.',
    );
    const p = AppSettings(fullName: '박건우', phone: '010', signOff: 'none');
    expect(outgoingReply('a', p), 'a\n\n박건우');
    expect(
      outgoingReply('a', p.copyWith(phoneInSignature: true)),
      'a\n\n박건우\n010',
    );
  });
}
