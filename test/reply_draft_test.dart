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

  test(
    'a draft is read leniently; only no body, or questions in the body, are refused',
    () {
      // A blank with no question gets a plain one.
      final noQuestion = parseReplyDraft('[시간]까지 보내 드리겠습니다.\n===\n');
      expect(noQuestion?.blanks.length, 1);
      expect(noQuestion?.blanks.first.question, contains('시간'));
      final noSeparator = parseReplyDraft('안녕하세요. [시간]까지 보내겠습니다.');
      expect(noSeparator?.blanks.map((b) => b.label), ['시간']);
      // Questions for blanks that aren't in the body are dropped.
      final extra = parseReplyDraft('내일 보내겠습니다\n===\n[시간] 몇 시?');
      expect(extra?.text, '내일 보내겠습니다');
      expect(extra?.blanks, isEmpty);
      // One blank written twice is one blank, filled everywhere.
      final twice = parseReplyDraft('[시간]과 [시간]\n===\n[시간] 몇 시?\n[시간] 언제?');
      expect(twice?.blanks.length, 1);
      expect(twice?.blanks.first.question, '몇 시?');
      // A line that is not a question is ignored; a second === ends it.
      final noisy = parseReplyDraft(
        '안녕하세요. [시간]까지 드리겠습니다.\n===\n[시간] 몇 시까지요?\n설명입니다\n===\n[장소] 어디?',
      );
      expect(noisy?.blanks.map((b) => b.label), ['시간']);
      expect(noisy?.blanks.first.question, '몇 시까지요?');
      // Refused: no body, or the question written into the body.
      expect(parseReplyDraft(''), isNull);
      expect(parseReplyDraft('===\n[시간] 몇 시?'), isNull);
      expect(
        parseReplyDraft('안녕하세요. [시간]까지 드리겠습니다.\n[시간] 몇 시까지라고 할까요?'),
        isNull,
      );
    },
  );

  test('an answer is cleaned and filled in', () {
    expect(cleanAnswer('세 시까지요'), '세 시까지');
    expect(cleanAnswer('오전 열 시예요.'), '오전 열 시');
    expect(cleanAnswer('내일이요'), '내일');
    expect(cleanAnswer('[급해요]'), '급해');
    expect(fillBlank('[시간]까지 드리겠습니다.', '시간', '세 시까지요'), '세 시까지 드리겠습니다.');
    expect(fillBlank('[시간]까지 드리겠습니다.', '시간', '세 시요'), '세 시까지 드리겠습니다.');
  });

  test('blanks do not count against a draft', () {
    expect(draftProblem('안녕하세요. [시간]까지 보내 드리겠습니다.'), isNull);
    expect(draftProblem('[시간]'), isNotNull);
  });

  test(
    'a draft is refused unparsed, empty-ish, or with a mislabelled blank',
    () {
      expect(replyDraftProblem(null), isNotNull);
      expect(replyDraftProblem(parseReplyDraft('안녕하세요. 잘 받았습니다.')), isNull);
      expect(
        replyDraftProblem(
          const ReplyDraft(text: '안녕하세요. [시간]까지요.', blanks: [Blank('일시', '?')]),
        ),
        isNotNull,
      );
    },
  );

  test('the reply prompt carries the tone', () {
    final mail = Mail('a', 's', 'b', '짧음', '');
    final p = replyPrompt(mail, '좋아요', tone: '단정한 말투');
    expect(p, contains('단정한 말투'));
    expect(p, contains('좋아요'));
    expect(p, contains('서명은 쓰지 마세요.'));
    expect(p, contains('"~라고 보내"'));
    expect(p, contains('사용자: "했다고 보내"'));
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
        '３시에 쓰는 말투',
      ]) {
        expect(toneNoteProblem(bad), isNotNull, reason: bad);
      }
      expect(toneNoteProblem('ㄱ' * 100), isNull);
    },
  );

  test('the tone is given for 단정한 말투 and a kept note only', () {
    expect(toneFor(const AppSettings()), isNull);
    expect(toneFor(const AppSettings(replyTone: 'neat')), neatTone);
    expect(
      toneFor(const AppSettings(replyTone: 'past', replyToneNote: '짧고 단정함')),
      '짧고 단정함',
    );
    expect(toneFor(const AppSettings(replyTone: 'past')), isNull);
    expect(
      replyPrompt(Mail('a', 's', 'b', '짧음', ''), '좋아요'),
      isNot(contains('말투:')),
    );
    expect(
      replyPrompt(Mail('a', 's', 'b', '짧음', ''), '좋아요', tone: 't'),
      contains('말투: t.'),
    );
  });

  test('the tone settings round-trip; old and unknown values read as none', () {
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
    expect(AppSettings.fromJson({'listSize': 10}).replyTone, 'none');
    for (final old in ['foo', 3, null, 'ask']) {
      expect(AppSettings.fromJson({'replyTone': old}).replyTone, 'none');
    }
    expect(AppSettings.fromJson({'replyTone': 'neat'}).replyTone, 'neat');
  });

  test('the tone note prompt shows at most 3 mails of 300 characters', () {
    final p = toneNotePrompt(['가' * 400, '나', '다', '꽃' * 50]);
    expect(p, contains('내용·이름·숫자는 쓰지 마세요'));
    expect(p, contains('가' * 300));
    expect(p, isNot(contains('가' * 301)));
    expect(p, isNot(contains('꽃')));
    expect(p, contains("말투를 알 수 없으면 '정중한 존댓말'이라고만 답하세요."));
  });

  test('openBlank holds only the listed blanks that are still there', () {
    expect(openBlank('안녕하세요 [시간]까지', ['[시간]']), isTrue);
    expect(openBlank('안녕하세요 세 시까지', ['[시간]']), isFalse);
    expect(openBlank('[공지] 안내', []), isFalse);
    expect(openBlank('[공지] 안내 [시간]', ['[시간]']), isTrue);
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
    // An empty bullet is no question: the blank gets a plain one.
    expect(parseReplyDraft('[시간]까지\n===\n- ')?.blanks.single.label, '시간');
    expect(parseReplyDraft('내일 보내겠습니다\n===\n- [시간] 몇 시?')?.blanks, isEmpty);
    expect(
      parseReplyDraft('[시간]까지\n===\n- [시간] 몇 시?\n1. [시간] 언제?')?.blanks.single,
      const Blank('시간', '몇 시?'),
    );
  });

  test('a filler sound is no answer', () {
    for (final s in ['음', '어', '으음', '음…', '그', '음...']) {
      expect(isFiller(s), isTrue, reason: s);
    }
    for (final s in ['열 시', '내일', '어제', '세 시']) {
      expect(isFiller(s), isFalse, reason: s);
    }
  });

  test('a reply starts with who is writing, when the name is known', () {
    expect(replyGreeting(const AppSettings()), '안녕하세요.');
    expect(replyGreeting(const AppSettings(fullName: '박건우')), '안녕하세요. 박건우입니다.');
    expect(
      replyGreeting(const AppSettings(fullName: '박건우', affiliation: '경영지원팀')),
      '안녕하세요. 경영지원팀 박건우입니다.',
    );
    final p = replyPrompt(
      Mail('a', 's', 'b', '짧음', ''),
      '좋아요',
      greeting: '안녕하세요. 경영지원팀 박건우입니다.',
    );
    expect(p, contains('첫 줄은 "안녕하세요. 경영지원팀 박건우입니다." 그대로'));
    expect(p, contains('안녕하세요. 경영지원팀 박건우입니다.\n보내 주신 메일'));
  });

  test('replyPrompt ends the examples with the chosen closing', () {
    final mail = Mail('a', 's', 'b', '짧음', '');
    final wish = replyPrompt(mail, '좋아요', tone: 't', closing: '좋은 하루 보내세요.');
    expect(wish, contains('마지막 줄은 "좋은 하루 보내세요."'));
    expect(wish, contains('보내 드리겠습니다.\n좋은 하루 보내세요.\n==='));
    expect(wish, contains('잘 확인했습니다.\n좋은 하루 보내세요.\n'));
    expect(wish, isNot(contains('감사합니다.')));
    final none = replyPrompt(mail, '좋아요', tone: 't', closing: '');
    expect(none, contains('마무리 인사 줄은 쓰지 마세요.'));
    expect(none, isNot(contains('마지막 줄은')));
    expect(none, isNot(contains('마무리 인사로 끝나는')));
    expect(none, isNot(contains('감사합니다.')));
    expect(none, contains('보내 드리겠습니다.\n==='));
    expect(none, contains('잘 확인했습니다.\n'));
    final plain = replyPrompt(mail, '좋아요', tone: 't');
    expect(plain, contains('보내 드리겠습니다.\n감사합니다.\n==='));
  });

  test('replyPrompt has no name but the greeting\'s, and no signature', () {
    final mail = Mail('a', 's', 'b', '짧음', '');
    final p = replyPrompt(
      mail,
      '좋아요',
      tone: 't',
      closing: closingPhrase('wish'),
    );
    for (final q in [p, replyPrompt(mail, '좋아요', tone: 't', closing: '')]) {
      expect(q, isNot(contains('박건우')));
      expect(q, isNot(contains('드림')));
      expect(q, contains('서명은 쓰지 마세요.'));
    }
  });

  test('a reply is signed once, and not at all without a name', () {
    const s = AppSettings(fullName: '박건우', affiliation: '경영지원팀 대리');
    final once = withSignature('안녕하세요.', signatureOf(s));
    expect(once, '안녕하세요.\n\n박건우 드림\n경영지원팀 대리');
    expect(withSignature(once, signatureOf(s)), once);
    expect(withSignature('안녕하세요.', signatureOf(const AppSettings())), '안녕하세요.');
    expect(
      withSignature('안녕하세요.', signatureOf(const AppSettings(fullName: '  '))),
      '안녕하세요.',
    );
    const p = AppSettings(fullName: '박건우', phone: '010', signOff: 'none');
    expect(withSignature('a', signatureOf(p)), 'a\n\n박건우');
    expect(
      withSignature('a', signatureOf(p.copyWith(phoneInSignature: true))),
      'a\n\n박건우\n010',
    );
  });
}
