import 'dart:convert';
import 'dart:io';

import 'package:alpha_mail/mail/mail.dart';
import 'package:alpha_mail/mail/profile.dart';
import 'package:alpha_mail/screens/settings.dart';
import 'package:alpha_mail/voice/tts.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('callName', () {
    expect(callName('박건우'), '건우');
    expect(callName('남궁민수'), '민수');
    expect(callName('김수'), '김수');
    expect(callName('Gunwoo Park'), 'Gunwoo Park');
    expect(callName(' 박 건우 '), '건우');
    expect(callName(''), '');
  });

  test('buildSignature', () {
    expect(buildSignature(fullName: '박건우'), '박건우 드림');
    expect(buildSignature(fullName: '박건우', signOff: 'none'), '박건우');
    expect(buildSignature(fullName: '박건우', signOff: 'ollim'), '박건우 올림');
    expect(
      buildSignature(fullName: '박건우', affiliation: '경영지원팀 대리').split('\n')[1],
      '경영지원팀 대리',
    );
    expect(
      buildSignature(fullName: '박건우', phone: '010-1234-5678'),
      isNot(contains('010')),
    );
    expect(
      buildSignature(
        fullName: '박건우',
        affiliation: '경영지원팀 대리',
        phone: '010-1234-5678',
        phoneInSignature: true,
      ).split('\n').last,
      '010-1234-5678',
    );
    expect(buildSignature(fullName: ''), '');
    expect(buildSignature(fullName: '  '), '');
  });

  test('withSignature', () {
    const sig = '박건우 드림';
    const out = '안녕하세요.\n감사합니다.\n\n박건우 드림';
    expect(withSignature('안녕하세요.\n감사합니다.\n\n', sig), out);
    expect(withSignature(withSignature('안녕하세요.\n감사합니다.', sig), sig), out);
    expect(withSignature('본문 ', ''), '본문 ');
  });

  test('phrases', () {
    expect(closingPhrase('thanks'), '감사합니다.');
    expect(closingPhrase('wish'), '좋은 하루 보내세요.');
    expect(closingPhrase('none'), '');
    expect(closingPhrase('x'), '감사합니다.');
    expect(signOffWord('deurim'), '드림');
    expect(signOffWord('ollim'), '올림');
    expect(signOffWord('none'), '');
    expect(signOffWord('x'), '드림');
  });

  test('AppSettings profile fields', () {
    const s = AppSettings(
      fullName: '박건우',
      affiliation: '팀',
      phone: '010',
      phoneInSignature: true,
      closing: 'wish',
      signOff: 'ollim',
      onboarded: true,
    );
    final r = AppSettings.fromJson(s.toJson());
    expect(r.fullName, '박건우');
    expect(r.affiliation, '팀');
    expect(r.phone, '010');
    expect(r.phoneInSignature, isTrue);
    expect(r.closing, 'wish');
    expect(r.signOff, 'ollim');
    expect(r.onboarded, isTrue);

    final old = AppSettings.fromJson({'listSize': 10});
    expect(old.fullName, '');
    expect(old.phoneInSignature, isFalse);
    expect(old.onboarded, isFalse);
    expect(old.closing, 'thanks');
    expect(old.signOff, 'deurim');

    final bad = AppSettings.fromJson({'closing': 'foo', 'signOff': 3});
    expect(bad.closing, 'thanks');
    expect(bad.signOff, 'deurim');

    expect(s.copyWith(fullName: '').fullName, '');
  });

  test('picking a tone keeps the profile and can clear the note', () {
    const s = AppSettings(
      fullName: '박건우',
      closing: 'wish',
      onboarded: true,
      replyTone: 'past',
      replyToneNote: '짧음',
    );
    final n = s.withTone('neat', null);
    expect(n.replyTone, 'neat');
    expect(n.replyToneNote, isNull);
    expect(n.fullName, '박건우');
    expect(n.closing, 'wish');
    expect(n.onboarded, isTrue);
  });

  group('a handed-over draft keeps its signature last', () {
    const sig = '박건우 드림\n경영지원팀 대리';
    const signed = '회의 시간 확인했습니다.\n\n$sig';

    test('stripSignature', () {
      expect(stripSignature(signed, sig), '회의 시간 확인했습니다.');
      expect(stripSignature('$signed\n', sig), '회의 시간 확인했습니다.');
      expect(stripSignature('본문만', sig), '본문만');
      expect(stripSignature(signed, ''), signed);
      // Idempotent.
      expect(stripSignature(stripSignature(signed, sig), sig), '회의 시간 확인했습니다.');
    });

    test('addDictation puts the words above the signature', () {
      expect(
        addDictation(signed, '내일 뵙겠습니다', sig),
        '회의 시간 확인했습니다. 내일 뵙겠습니다\n\n$sig',
      );
      expect(
        RegExp('박건우 드림').allMatches(addDictation(signed, '네', sig)).length,
        1,
      );
      // No signature: as before, text and words joined.
      expect(addDictation('안녕하세요', '반갑습니다', ''), '안녕하세요 반갑습니다');
      expect(addDictation('', '', sig), '');
    });

    test('addDictation adds no signature the user edited or removed', () {
      const edited = '회의 시간 확인했습니다.\n\n박건우 올림\n경영지원팀 대리';
      final out = addDictation(edited, '내일 뵙겠습니다', sig);
      expect(out, '$edited 내일 뵙겠습니다');
      expect(out, isNot(contains('박건우 드림')));
      expect(
        addDictation('회의 시간 확인했습니다.', '내일 뵙겠습니다', sig),
        '회의 시간 확인했습니다. 내일 뵙겠습니다',
      );
    });
  });

  test('GitHub 같은 다른 답장 주소는 경고하고, 긴 ID 대신 어디로 가는지만 말함', () {
    const github = Mail(
      '노신용',
      '[App-Legend/POPOL-ing] Issue #223',
      '',
      '',
      '',
      address: 'reply+AO2YXB7KJBVIOCIW72DMHWLLRTMBXEVBNHHQ@reply.github.com',
      senderAddress: 'notifications@github.com',
    );
    expect(
      recipientForSpeech(github.address, answering: github),
      'reply.github.com 주소',
    );
    expect(
      replyElsewhereWarning(github.address, github),
      '주의하세요. 이 답장은 노신용 님이 아니라 reply.github.com 주소로 가요. ',
    );
    const direct = Mail(
      '노신용',
      '안녕',
      '',
      '',
      '',
      address: 'shtlsdyd@naver.com',
      senderAddress: 'shtlsdyd@naver.com',
    );
    expect(replyElsewhereWarning(direct.address, direct), '');
    expect(replyElsewhereWarning('a@b.com', null), '');
  });

  test('사람이 쓰는 긴 주소는 그대로 읽고, 만들어진 ID만 줄임', () {
    expect(
      recipientForSpeech('kim.minji.marketing.team@gmail.com'),
      'kim.minji.marketing.team 골뱅이 gmail.com',
    );
    expect(
      recipientForSpeech('noreply+a1b2c3d4e5f6g7h8@mailer.example.com'),
      'mailer.example.com 주소',
    );
    expect(
      recipientForSpeech('AO2YXB7KJBVIOCIW72DMHWLLRT@bounce.example.com'),
      'bounce.example.com 주소',
    );
  });

  test('recipientForSpeech survives speakable', () {
    final spoken = speakable(recipientForSpeech('minji@naver.com'));
    expect(spoken, contains('minji'));
    expect(spoken, contains('네이버'));
    expect(spoken, isNot(contains('이메일 주소')));
  });

  test(
    'recipientForSpeech says the name only for the sender\'s own address',
    () {
      const fromMinji = Mail(
        '김민지',
        '회의',
        '',
        '',
        '',
        address: 'minji@naver.com',
        senderAddress: 'minji@naver.com',
      );
      expect(
        recipientForSpeech('Minji@naver.com', answering: fromMinji),
        '김민지',
      );
      // Edited by the user: the address.
      expect(
        recipientForSpeech('other@naver.com', answering: fromMinji),
        'other 골뱅이 naver.com',
      );
      // Reply-To differs from the sender: the address it really goes to.
      const replyTo = Mail(
        '김민지',
        '회의',
        '',
        '',
        '',
        address: 'team@corp.com',
        senderAddress: 'minji@naver.com',
      );
      final spoken = speakable(
        recipientForSpeech('team@corp.com', answering: replyTo),
      );
      expect(spoken, contains('team'));
      expect(spoken, contains('corp'));
      expect(spoken, isNot(contains('김민지')));
      // A "name" that is just the address is spelled out instead.
      const noName = Mail(
        'minji@naver.com',
        '회의',
        '',
        '',
        '',
        address: 'minji@naver.com',
        senderAddress: 'minji@naver.com',
      );
      expect(
        recipientForSpeech('minji@naver.com', answering: noName),
        'minji 골뱅이 naver.com',
      );
    },
  );

  test('overlapping saves leave the last settings, whole', () async {
    final dir = await Directory.systemTemp.createTemp('settings');
    addTearDown(() => dir.delete(recursive: true));
    final file = Future.value(File('${dir.path}/settings.json'));
    // Long, then short: an overlap would leave the long one's tail.
    Future<void>? last;
    for (var i = 0; i < 30; i++) {
      final name = i.isEven ? '가' * 500 : '박건우$i';
      last = AppSettings(fullName: name).saveTo(file);
    }
    await last;
    final json = jsonDecode(await (await file).readAsString());
    expect(
      AppSettings.fromJson(json as Map<String, dynamic>).fullName,
      '박건우29',
    );
  });
}
