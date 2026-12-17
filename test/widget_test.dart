import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:alpha_mail/voice/commands.dart';
import 'package:alpha_mail/voice/model_downloads.dart';
import 'package:alpha_mail/voice/speech.dart';
import 'package:alpha_mail/mail/mail.dart';
import 'package:alpha_mail/mail/mail_account.dart';
import 'package:alpha_mail/screens/compose.dart';
import 'package:alpha_mail/screens/help.dart';
import 'package:alpha_mail/screens/mail_view.dart';
import 'package:alpha_mail/screens/settings.dart';
import 'package:alpha_mail/screens/voice_home.dart';
import 'package:alpha_mail/voice/tts.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('말투 분석의 오류 문구는 도움말 코드가 있음', () {
    expect(problemCode('보낸 메일을 불러오지 못했어요 (T-01)'), 'T-01');
    expect(problemCode('보낸 메일에서 말투를 만들지 못했어요 (T-02)'), 'T-02');
    expect(withoutCode('보낸 메일을 불러오지 못했어요 (T-01)'), '보낸 메일을 불러오지 못했어요');
  });

  testWidgets('V-01 offers the read model download instead of a snackbar', (
    tester,
  ) async {
    ModelDownloads.current = ModelDownloads(onDone: (_) async {});
    addTearDown(() => ModelDownloads.current = null);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showProblem(context, Reader.noModel),
              child: const Text('read'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('read'));
    await tester.pumpAndSettle();
    expect(find.text('읽기 목소리 모델을 내려받을까요?'), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
  });

  test('a spoken reply goes only to the sender', () {
    Mail m(String a, String s) =>
        Mail('a', 's', 'b', '', '', address: a, senderAddress: s);
    expect(m('x@naver.com', 'X@Naver.com').repliesToSender, isTrue);
    expect(m('reply@other.com', 'x@naver.com').repliesToSender, isFalse);
    expect(m('', '').repliesToSender, isTrue);
  });

  test('AppSettings keeps the read voice', () {
    final json = jsonDecode(
      jsonEncode(const AppSettings(readVoice: 7).toJson()),
    );
    expect(AppSettings.fromJson(json as Map<String, dynamic>).readVoice, 7);
    expect(AppSettings.fromJson({}).readVoice, 0);
  });

  test('mobileData는 저장·불러오기, 예전 파일에는 null', () {
    expect(AppSettings.fromJson({}).mobileData, isNull);
    final on = const AppSettings().copyWith(mobileData: true);
    expect(AppSettings.fromJson(on.toJson()).mobileData, isTrue);
    final off = const AppSettings().copyWith(mobileData: false);
    expect(AppSettings.fromJson(off.toJson()).mobileData, isFalse);
  });

  test('speechSentences cuts at sentence ends and drops empty ones', () {
    expect(speechSentences('안녕하세요. 회의는 3시예요!\n\n내일 봬요?'), [
      '안녕하세요.',
      '회의는 3시예요!',
      '내일 봬요?',
    ]);
    expect(speechSentences(speakable('🙂 https://a.b/c 🙂')), ['링크']);
    expect(speechSentences(speakable('🙂 ━━━')), isEmpty);
    expect(speechSentences(''), isEmpty);
    // A long line without stops still comes out, within the engine cap.
    final long = speechSentences('가' * 2500).toList();
    expect(long.join(), '가' * 2500);
    expect(long.every((s) => s.length <= 200), isTrue);
    // A long run without stops is cut near 200 chars at a space or comma,
    // so the first sound and a 그만 never wait on a huge sentence.
    final words = List.filled(120, '회의는').join(' ');
    final cut = speechSentences(words).toList();
    expect(cut.length, greaterThan(1));
    expect(cut.every((s) => s.length <= 200), isTrue);
    expect(cut.join(' '), words);
    // Decimals and versions are not sentence ends.
    expect(speechSentences('3.5% 올랐어요. v1.2 나왔어요.'), [
      '3.5% 올랐어요.',
      'v1.2 나왔어요.',
    ]);
  });

  test('자동 실행 asks once a day, only with a device picked', () {
    final morning = DateTime(2026, 11, 11, 8);
    const on = AppSettings(autoRun: true, autoDevice: 'AA:BB');
    expect(on.autoRunDue(morning), isTrue);
    final ran = on.copyWith(autoRanOn: AppSettings.dayKey(morning));
    expect(ran.autoRunDue(DateTime(2026, 11, 11, 23)), isFalse);
    expect(ran.autoRunDue(DateTime(2026, 11, 12, 7)), isTrue);
    expect(const AppSettings(autoRun: true).autoRunDue(morning), isFalse);
    expect(on.copyWith(autoRun: false).autoRunDue(morning), isFalse);
  });

  test('pcm16ToFloat32 decodes little-endian samples to [-1, 1)', () {
    // 0, +1, -1, max, min as little-endian int16 pairs.
    final bytes = Uint8List.fromList([
      0x00, 0x00, // 0
      0x01, 0x00, // 1
      0xff, 0xff, // -1
      0xff, 0x7f, // 32767
      0x00, 0x80, // -32768
    ]);
    final samples = pcm16ToFloat32(bytes);

    expect(samples.length, 5);
    expect(samples[0], 0.0);
    expect(samples[1], closeTo(1 / 32768, 1e-9));
    expect(samples[2], closeTo(-1 / 32768, 1e-9));
    expect(samples[3], closeTo(32767 / 32768, 1e-6));
    expect(samples[4], -1.0);
  });

  test('pcm16ToFloat32 ignores a trailing odd byte', () {
    expect(pcm16ToFloat32(Uint8List.fromList([0x00, 0x00, 0x11])).length, 1);
  });

  test('model tasks keep subfolders and one group per model', () {
    final qwen = {for (final t in SpeechModel.qwen3.tasks) t.metaData: t};
    expect(qwen['decoder.int8.onnx']!.directory, 'models/qwen3');
    expect(qwen['tokenizer/vocab.json']!.directory, 'models/qwen3/tokenizer');
    expect(qwen['tokenizer/vocab.json']!.filename, 'vocab.json');
    for (final model in SpeechModel.values) {
      expect(model.tasks.length, model.files.length);
      expect(model.tasks.every((t) => t.group == model.name), isTrue);
      expect(SpeechModel.forGroup(model.name), model);
    }
  });

  test('only a clear yes sends a mail by voice', () {
    expect(sendAnswer('보내'), SendAnswer.yes);
    expect(sendAnswer('응 보내 줘'), SendAnswer.yes);
    expect(sendAnswer('네.'), SendAnswer.yes);
    expect(sendAnswer('보내지 마'), SendAnswer.no);
    expect(sendAnswer('아니요'), SendAnswer.no);
    expect(sendAnswer('취소해 줘'), SendAnswer.no);
    expect(sendAnswer('다시 할게'), SendAnswer.again);
    // "네" inside other words is chatter, not an answer.
    expect(sendAnswer('네 그런데 잠깐만'), SendAnswer.unclear);
    expect(sendAnswer('음'), SendAnswer.unclear);
    expect(sendAnswer('보내면 안 돼'), isNot(SendAnswer.yes));
    expect(sendAnswer('보내지 말고 고쳐 줘'), isNot(SendAnswer.yes));
    expect(sendAnswer(''), SendAnswer.unclear);
  });

  test('only a bare "다음" skips to the next mail', () {
    expect(isSkipCommand('다음'), isTrue);
    expect(isSkipCommand('다음.'), isTrue);
    expect(isSkipCommand('다음 거'), isTrue);
    expect(isSkipCommand('넘겨 줘'), isTrue);
    // The app's own voice or mail text read aloud.
    expect(isSkipCommand('다음 주 월요일까지 제출해 주세요'), isFalse);
    expect(isSkipCommand('다음 메일입니다'), isFalse);
  });

  test('speakable puts what the voice would spell out into words', () {
    expect(
      speakable('회의는 2026.11.11 14:30, 문의 010-1234-5678'),
      '회의는 이천이십육년 십일월 십일일 십사시 삼십분, 문의 공일공, 일이삼사, 오육칠팔',
    );
    expect(speakable('hong@naver.com 으로 회신 😀👍🏻'), '이메일 주소 으로 회신 ');
    expect(speakable('₩10,000 / \$5 / 3~5일 ㅋㅋㅋ!!!'), '만원 / 오달러 / 삼일에서 오일 !');
    expect(speakable('=====\n★ 공지 ★\nhttps://a.com/x'), ' \n 공지 \n링크');
    expect(speakable('9:00 출발'), '구시 출발');
  });

  test('spokenBody leaves out quoted mail, signature and footer', () {
    expect(
      spokenBody(
        '네 좋아요.\n\n2026년 11월 1일 (일) 오후 3:00, 홍길동 <a@b.com>님이 작성:\n> 내일 볼까요?',
      ),
      '네 좋아요.',
    );
    expect(spokenBody('확인했습니다.\n-- \n홍길동 드림'), '확인했습니다.');
    expect(spokenBody('고마워요\niPhone에서 보냄'), '고마워요');
    expect(
      spokenBody('이번 주 소식\n본문 하나\n본문 둘\n본문 셋\n수신거부는 여기\n주소'),
      '이번 주 소식\n본문 하나\n본문 둘\n본문 셋',
    );
    // Nothing would be left: read it all.
    expect(spokenBody('보낸 사람: 홍길동\n안녕'), '보낸 사람: 홍길동\n안녕');
  });

  test('code review cases: what reading aloud got wrong', () {
    // 1. A line over the cap must not jump ahead of the lines before it.
    final long = '가' * 1500;
    expect(speechParts('인사\n$long').toList(), [
      '인사\n',
      '가' * 1000,
      '${'가' * 500}\n',
    ]);
    // 2. IMAP bodies keep CRLF; the signature still goes.
    expect(spokenBody('확인했습니다.\r\n-- \r\n홍길동 010-1234-5678'), '확인했습니다.');
    // 3. Ordinary lines that only look like a quote or a footer stay.
    expect(
      spokenBody('일정 안내\nFrom: ICN  To: NRT\n출발 9시'),
      '일정 안내\nFrom: ICN  To: NRT\n출발 9시',
    );
    expect(
      spokenBody('하나\n둘\nHere is what he wrote:\n그 내용'),
      '하나\n둘\nHere is what he wrote:\n그 내용',
    );
    expect(
      spokenBody('하나\n둘\n셋\n광고 수신거부 요청드립니다\n감사합니다'),
      '하나\n둘\n셋\n광고 수신거부 요청드립니다\n감사합니다',
    );
    // ...while real Outlook and Gmail quote headers still cut.
    expect(spokenBody('네.\nFrom: 홍길동 <a@b.com>\nSent: Monday\n이전 내용'), '네.');
    expect(
      spokenBody(
        '네.\nOn Mon, Nov 2, 2026 at 3:00 PM Hong <a@b.com> wrote:\n> x',
      ),
      '네.',
    );
    // 5. Years and price ranges are not phone numbers; 1588 numbers are.
    expect(speakable('1990-2000년대'), '천구백구십년에서 이천년대');
    expect(speakable('1500-2000원'), '천오백에서 이천원');
    expect(speakable('고객센터 1588-1234'), '고객센터 일오팔팔, 일이삼사');
    // 6. A time range keeps its 에서.
    expect(speakable('10:00~12:00'), '십시에서 십이시');
  });

  test('htmlToText keeps line breaks and drops markup', () {
    const html =
        '<html><head><style>p{color:red}</style></head><body>'
        '<p>안녕하세요&nbsp;김서연입니다.</p><div>견적서 &amp; 일정</div>'
        'A&lt;B<br>끝</body></html>';
    expect(htmlToText(html), '안녕하세요 김서연입니다.\n견적서 & 일정\nA<B\n끝');
  });

  test('MailAccount keeps only the ID part of a Naver address', () {
    expect(MailAccount(' minji@naver.com ', 'pw').id, 'minji');
    expect(MailAccount('minji', 'pw').address, 'minji@naver.com');
    // Gmail keeps the whole address, Workspace domains included.
    final gmail = MailAccount.google('minji@company.com', 'token');
    expect(gmail.service, MailService.gmail);
    expect(gmail.address, 'minji@company.com');
  });

  test('MailAccount reads every saved format', () {
    final legacy = MailAccount.fromJson({'id': 'minji', 'password': 'pw'})!;
    expect(
      (legacy.service, legacy.address),
      (MailService.naver, 'minji@naver.com'),
    );
    final gmail = MailAccount.fromJson({
      'service': 'gmail',
      'address': 'minji@gmail.com',
      'secret': 'token',
    })!;
    expect((gmail.service, gmail.secret), (MailService.gmail, 'token'));
    final outlook = MailAccount.fromJson({
      'service': 'outlook',
      'address': 'minji@outlook.com',
      'secret': 'token',
    })!;
    expect(
      (outlook.service, outlook.address),
      (MailService.outlook, 'minji@outlook.com'),
    );
    expect(MailAccount.fromJson({'nope': 1}), isNull);
  });

  test('every error code in a message is explained in 도움말', () {
    final message = mailError(MailService.naver, const SocketException('down'));
    expect(problemCode('a@naver.com: $message'), 'C-01');
    expect(withoutCode(message), '인터넷 연결을 확인해 주세요.');
    expect(problemCode('안 읽은 메일이 없어요'), isNull);
    // Codes written in the sources must all be in the table.
    final used = {
      for (final f in Directory('lib').listSync(recursive: true))
        if (f is File &&
            f.path.endsWith('.dart') &&
            !f.path.endsWith('help.dart'))
          for (final m in RegExp(
            r"\(([A-Z]-\d\d)\)'",
          ).allMatches(f.readAsStringSync()))
            m[1]!,
    };
    expect(used, isNotEmpty);
    expect(problems.keys, containsAll(used));
  });

  test('voice pill says what the app is doing, and paused wins', () {
    expect(pillText(VoiceStep.asking).$1, '물어보는 중');
    expect(pillText(VoiceStep.listening).$1, '듣고 있어요');
    expect(pillText(VoiceStep.listening, again: true).$1, '다시 듣고 있어요');
    expect(pillText(VoiceStep.asking, searching: true).$1, '메일 찾는 중');
    expect(
      pillText(VoiceStep.listening, again: true, checking: true).$1,
      '확인하고 있어요',
    );
    expect(pillText(VoiceStep.reading).$1, '메일 읽는 중');
    // Without the model only the fixed answers work, so only they're offered.
    expect(pillText(VoiceStep.idle, gemma: false).$2, '“어, 해줘” 또는 “나중에”');
    expect(pillText(VoiceStep.idle).$2, '“지메일부터 읽어 줘”처럼');
    expect(pillText(VoiceStep.reading, paused: true), ('멈췄어요', '눌러서 이어 듣기'));
  });

  test('voice answers: a bare 어 is yes, chatter around it is not', () {
    expect(isYesCommand('어, 해줘'), isTrue);
    expect(isYesCommand('어'), isTrue);
    expect(isYesCommand('어제 회의'), isFalse);
    expect(isLaterCommand('나중에'), isTrue);
    expect(isLaterCommand('그만 읽어'), isTrue);
  });

  test('a spoken reply draft is checked before it is read', () {
    expect(draftProblem('안녕하세요. 내일 보내 드리겠습니다.'), isNull);
    for (final ok in [
      '3시에 John과 회의 괜찮습니다.',
      '주문번호 #1234 확인했습니다.',
      'hong@naver.com으로 보내 드리겠습니다.',
    ]) {
      expect(draftProblem(ok), isNull, reason: ok);
    }
    for (final bad in [
      '',
      '네',
      '가' * 601,
      '"내일 보내겠습니다."',
      '**내일** 보내겠습니다',
      '초안: 내일 보내겠습니다',
      'Sure, I will send it tomorrow.',
      '12345 !!!',
      '# 제목\n내일 보내겠습니다',
      '**굵게** 보내겠습니다',
    ]) {
      expect(draftProblem(bad), isNotNull, reason: bad);
    }
  });

  test('a reply with its content is parsed in one go', () {
    final intent = parseIntent('{"action":"reply","content":"내일 보내겠다"}');
    expect(intent?.action, IntentAction.reply);
    expect(intent?.content, '내일 보내겠다');
  });

  test(
    'speakable reads the user\'s own address as their name or "내 메일 주소"',
    () {
      const own = {'gunwoo405@naver.com', 'me@gmail.com'};
      expect(
        speakable('gunwoo405@naver.com 님에게 발송된 메일입니다.', own: own, name: '건우'),
        '건우님에게 발송된 메일입니다.',
      );
      expect(speakable('GunWoo405@Naver.com 님께', own: own, name: '건우'), '건우님께');
      // The name only replaces an address that has a 님 after it.
      expect(
        speakable('me@gmail.com으로 보냈어요', own: own, name: '건우'),
        '내 메일 주소로 보냈어요',
      );
      // No name: "내 메일 주소", even with 님.
      expect(speakable('gunwoo405@naver.com 님에게', own: own), '내 메일 주소에게');
      expect(speakable('me@gmail.com으로 보냈어요', own: own), '내 메일 주소로 보냈어요');
      expect(speakable('me@gmail.com은 맞아요', own: own), '내 메일 주소는 맞아요');
      expect(speakable('me@gmail.com을 확인', own: own), '내 메일 주소를 확인');
      // Space before another word stays, so the words don't run together.
      expect(speakable('me@gmail.com 보냈어요', own: own), '내 메일 주소 보냈어요');
      expect(speakable('me@gmail.com\n보냈어요', own: own), '내 메일 주소\n보냈어요');
      expect(speakable('me@gmail.com 으로 회신', own: own), '내 메일 주소로 회신');
      expect(speakable('me@gmail.com으로부터', own: own), '내 메일 주소로부터');
      // Anyone else's address, with or without the angle brackets of a header.
      expect(speakable('문의: help@shop.com 로 연락', own: own), '문의: 이메일 주소 로 연락');
      expect(speakable('박지훈 <jihoon@example.com>', own: own), '박지훈');
      // Without known accounts nothing is treated as the user's own.
      expect(speakable('gunwoo405@naver.com 님에게'), '이메일 주소 님에게');
    },
  );
}
