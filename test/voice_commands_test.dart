import 'package:alpha_mail/mail/mail.dart';
import 'package:alpha_mail/mail/mail_account.dart';
import 'package:alpha_mail/voice/commands.dart';
import 'package:alpha_mail/voice/tts.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('commandInEcho: 낭독 소리가 섞여 들어온 문장 속 명령', () {
    const spoken = '안녕하세요. 내일 회의 자료를 보내 드립니다. 확인 부탁드립니다.';

    test('혼자 말한 명령은 그대로 통함', () {
      expect(commandInEcho('그만', spoken), Quick.stop);
      expect(commandInEcho('다음', spoken), Quick.next);
      expect(commandInEcho('이전', spoken), Quick.previous);
      expect(commandInEcho('답장해 줘', spoken), Quick.reply);
    });

    test('읽던 말 뒤·앞·가운데에 붙어 들어와도 통함', () {
      expect(commandInEcho('내일 회의 자료를 보내 드립니다 그만', spoken), Quick.stop);
      expect(commandInEcho('다음 확인 부탁드립니다', spoken), Quick.next);
      expect(commandInEcho('자료를 보내 답장해 줘 드립니다', spoken), Quick.reply);
      expect(commandInEcho('내일 회 의 자료 그 만', spoken), Quick.stop);
    });

    test('읽는 글에 그 낱말이 있으면 섞인 문장은 명령이 아님', () {
      const withWord = '다음 주 월요일까지 확인 부탁드립니다. 그만큼 급합니다.';
      expect(commandInEcho('다음 주 월요일까지 확인 부탁드립니다', withWord), isNull);
      expect(commandInEcho('그만큼 급합니다', withWord), isNull);
      // Said alone it still counts.
      expect(commandInEcho('다음', withWord), Quick.next);
    });

    test('isEcho: 길게 섞여 들어온 읽던 글만, 짧은 명령은 AI에게 감', () {
      const reading =
          '이어서 읽을게요. 노신용 님이 보낸 메일이에요. 요약입니다. '
          '회의 자료를 다시 정리했습니다. 전체 일정은 다음 주에 공유하겠습니다.';
      for (final command in [
        '전체 다 읽어 줘',
        '천천히 읽어 줘',
        '다시 읽어 줘',
        '스타벅스 메일 찾아 줘',
        '노션에서 온 거 최근 거만 읽어 줘',
      ]) {
        expect(isEcho(command, reading), isFalse, reason: command);
      }
      expect(isEcho('회의 자료를 다시 정리했습니다 전체 일정은', reading), isTrue);
      expect(isEcho('', reading), isFalse);
    });

    test('"메일"이 "매일"로 적혀도 같은 명령', () {
      expect(commandInEcho('다음 매일', spoken), Quick.next);
      expect(commandInEcho('다음 메일', spoken), Quick.next);
    });

    test('명령이 없으면 null', () {
      expect(commandInEcho('내일 회의 자료를 보내 드립니다', spoken), isNull);
      expect(commandInEcho('', spoken), isNull);
    });
  });

  test(
    '"답장" is a reply command only said alone, not inside the mail read aloud',
    () {
      for (final yes in ['답장', '답장해', '답장 해 줘', '답장해줘요', '답장할게', '답장하자.']) {
        expect(isReplyCommand(yes), isTrue, reason: yes);
      }
      for (final no in [
        '',
        '답장 주세요',
        '내일까지 답장 부탁드립니다',
        '답장을 기다리겠습니다',
        '보내주신 답장 잘 받았습니다',
      ]) {
        expect(isReplyCommand(no), isFalse, reason: no);
      }
    },
  );

  test(
    'quick rules: stop always, send only bare and only while confirming',
    () {
      expect(quickCommand('그만'), Quick.stop);
      expect(quickCommand('그만 읽어'), Quick.stop);
      expect(quickCommand('멈춰'), Quick.stop);
      expect(quickCommand('다음'), Quick.next);
      expect(quickCommand('다음 주 월요일까지'), isNull);
      expect(quickCommand('보내'), isNull); // not confirming
      expect(quickCommand('보내', confirming: true), Quick.send);
      expect(quickCommand('보내요.', confirming: true), Quick.send);
      expect(quickCommand('4시로 보내자', confirming: true), isNull);
      expect(quickCommand('보내지 마', confirming: true), isNull);
      expect(quickCommand('보내 주신 거 말고', confirming: true), isNull);
      expect(quickCommand('응', confirming: true), isNull);
      expect(quickCommand('취소', confirming: true), Quick.cancel);
      expect(quickCommand('다시', confirming: true), Quick.again);
      expect(quickCommand('다음', confirming: true), isNull);
    },
  );

  test('stop only as a short command, not inside mail text read aloud', () {
    for (final said in ['그만해', '그만 읽어 줘', '멈춰 줘', '그만.', '멈춰요']) {
      expect(quickCommand(said), Quick.stop, reason: said);
    }
    // The mic hears the mail being read; these must not cut it off.
    expect(quickCommand('그만큼 바빴어요'), isNull);
    expect(quickCommand('일을 그만두기로 했습니다'), isNull);
    expect(quickCommand('기계가 멈춰 있었어요'), isNull);
  });

  test('parseIntent reads the JSON and refuses anything else', () {
    final i = parseIntent('네! {"action":"read","mails":[2,0,"x",2]}')!;
    expect(i.action, IntentAction.read);
    expect(i.mails, [2, 0, 2]);
    expect(parseIntent('{"action":"read"}')!.mails, isNull);
    expect(parseIntent('{"action":"reply","content":"괜찮다고"}')!.content, '괜찮다고');
    expect(parseIntent('{"action":"reply","content":""}')!.content, isNull);
    expect(parseIntent('{"action":"none"}')!.action, IntentAction.none);
    expect(parseIntent('{"action":"delete"}')!.action, IntentAction.delete);
    expect(parseIntent('{"action":"format"}'), isNull);
    expect(parseIntent('지메일 메일을 읽어 드릴게요'), isNull);
    expect(parseIntent('{"action":'), isNull);
  });

  test('천천히·빨리는 0.25씩, 1~1.75배 안에서만', () {
    // Starts at 1.25.
    expect(Reader.changeSpeed(faster: false), '조금 천천히 읽을게요.');
    expect(Reader.changeSpeed(faster: false), '지금이 가장 느린 속도예요.');
    for (var i = 0; i < 3; i++) {
      Reader.changeSpeed(faster: true);
    }
    expect(Reader.changeSpeed(faster: true), '지금이 가장 빠른 속도예요.');
  });

  test('deleteAnswer: 정해 둔 "네/지워"만 지움, 그 밖은 지우지 않음', () {
    for (final yes in ['네', '응', '네.', '삭제해', '지워 줘', '옮겨']) {
      expect(deleteAnswer(yes), isTrue, reason: yes);
    }
    for (final no in ['아니요', '아니 지우지 마', '취소', '하지 마']) {
      expect(deleteAnswer(no), isFalse, reason: no);
    }
    // A sentence, or the question coming back through the mic, decides nothing.
    expect(deleteAnswer('네 그런데 이건 남겨 줘'), isNull);
    expect(deleteAnswer('노신용 메일을 휴지통으로 옮길까요'), isNull);
  });

  test('parseIntent: "N건만"의 개수와 다시 읽기·몇 개야', () {
    expect(parseIntent('{"action":"read","count":3}')!.count, 3);
    expect(parseIntent('{"action":"read","count":0}')!.count, isNull);
    expect(parseIntent('{"action":"read","count":"3"}')!.count, isNull);
    expect(parseIntent('{"action":"repeat"}')!.action, IntentAction.repeat);
    expect(parseIntent('{"action":"howMany"}')!.action, IntentAction.howMany);
    expect(parseIntent('{"action":"whole"}')!.action, IntentAction.whole);
    expect(parseIntent('{"action":"slower"}')!.action, IntentAction.slower);
    final find = parseIntent(
      '{"action":"search","from":"Notion","read":true,"count":1}',
    )!;
    expect(find.query!.from, 'Notion');
    expect(find.read, isTrue);
    expect(find.count, 1);
    expect(parseIntent('{"action":"search","from":"Notion"}')!.read, isFalse);
    final important = parseIntent(
      '{"action":"read","important":true,"count":2}',
    )!;
    expect(important.important, isTrue);
    expect(important.count, 2);
    expect(parseIntent('{"action":"read"}')!.important, isFalse);
  });

  final naver = MailAccount('minji', 'pw');
  final gmail = MailAccount.google('minji@gmail.com', 'token');
  Mail mail(String s, MailAccount a, int day) =>
      Mail('보낸이', s, '', '', '', account: a, date: DateTime(2026, 11, day, 9));

  test('pickMails keeps the numbers Gemma chose that exist, once each', () {
    final n1 = mail('n1', naver, 6);
    final g1 = mail('g1', gmail, 7);
    final n2 = mail('n2', naver, 7);
    final listed = [n1, g1, n2];
    expect(pickMails(listed, [1, 0]), [g1, n1]);
    expect(pickMails(listed, [2, 2, 7, -1]), [n2]);
    expect(pickMails(listed, []), isEmpty);
  });

  test('intentPrompt marks important and ad mails, so "중요한 것만" can pick', () {
    final prompt = intentPrompt(
      '중요한 것만',
      mails: [
        Mail('보낸이', '회의', '', '', '', account: naver, uid: 1, flagged: true),
        Mail('보낸이', '(광고) 할인', '', '', '', account: naver, uid: 2),
      ],
      unread: 2,
      reading: false,
      now: DateTime(2026, 11, 7, 15),
    );
    expect(prompt, contains('0. 네이버 메일 · 보낸이 · 회의 ·  · 중요'));
    expect(prompt, contains('1. 네이버 메일 · 보낸이 · (광고) 할인 ·  · 광고'));
  });

  test('intentPrompt numbers the mails and warns of misheard words', () {
    final prompt = intentPrompt(
      '이거줘',
      mails: [mail('견적서', naver, 6), mail('배송 안내', gmail, 7)],
      unread: 1,
      reading: false,
      now: DateTime(2026, 11, 7, 15),
    );
    // A "true|false" template had Gemma fill keys at random.
    expect(prompt, isNot(contains('true|false')));
    expect(prompt, contains('0. 네이버 메일 · 보낸이 · 견적서 · 어제'));
    expect(prompt, contains('1. Gmail · 보낸이 · 배송 안내 · 오늘 · 이미 읽음'));
    expect(prompt, contains('이거줘'));
    expect(prompt, contains('"mails":['));
  });

  test('replySubject adds Re: once', () {
    expect(replySubject('회의'), 'Re: 회의');
    expect(replySubject('RE: 회의'), 'RE: 회의');
  });

  test(
    'parseIntent reads a search, and refuses one with nothing to search',
    () {
      final i = parseIntent(
        '{"action":"search","from":"김민지","aroundDaysAgo":30}',
      )!;
      expect(i.action, IntentAction.search);
      expect(i.query!.from, '김민지');
      expect(i.query!.aroundDaysAgo, 30);
      // No usable condition: nothing to ask the server, so it asks the user
      // what to look for (a search with no query).
      final empty = parseIntent('{"action":"search"}')!;
      expect(empty.action, IntentAction.search);
      expect(empty.query, isNull);
      expect(
        parseIntent('{"action":"search","from":" ","aroundDaysAgo":-1}')!.query,
        isNull,
      );
    },
  );

  test('intentPrompt shows searches and keeps names as heard', () {
    final prompt = intentPrompt(
      '노신용한테 온 거 읽어 줘',
      mails: const [],
      unread: 0,
      reading: false,
      now: DateTime(2026, 12, 12),
    );
    expect(prompt, contains('"action":"search"'));
    expect(prompt, contains('"aroundDaysAgo":30'));
    // A list of known senders made Gemma swap 노신용 for 송윤서.
    expect(prompt, isNot(contains('아는 보낸 사람')));
    expect(prompt, contains('들은 그대로'));
  });
}
