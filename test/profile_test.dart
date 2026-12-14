import 'dart:convert';
import 'dart:io';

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
    expect(purposeNote('work'), '업무 메일이라 격식 있게');
    expect(purposeNote('school'), '학교(교수·조교)와 주고받는 정중한 글');
    expect(purposeNote('personal'), '개인 메일이라 부드럽게');
    expect(purposeNote(''), '');
    expect(purposeNote('x'), '');
  });

  test('AppSettings profile fields', () {
    const s = AppSettings(
      fullName: '박건우',
      affiliation: '팀',
      phone: '010',
      phoneInSignature: true,
      closing: 'wish',
      signOff: 'ollim',
      purpose: 'work',
      onboarded: true,
    );
    final r = AppSettings.fromJson(s.toJson());
    expect(r.fullName, '박건우');
    expect(r.affiliation, '팀');
    expect(r.phone, '010');
    expect(r.phoneInSignature, isTrue);
    expect(r.closing, 'wish');
    expect(r.signOff, 'ollim');
    expect(r.purpose, 'work');
    expect(r.onboarded, isTrue);

    final old = AppSettings.fromJson({'listSize': 10});
    expect(old.fullName, '');
    expect(old.phoneInSignature, isFalse);
    expect(old.onboarded, isFalse);
    expect(old.closing, 'thanks');
    expect(old.signOff, 'deurim');
    expect(old.purpose, '');

    final bad = AppSettings.fromJson({
      'closing': 'foo',
      'signOff': 3,
      'purpose': 'foo',
    });
    expect(bad.closing, 'thanks');
    expect(bad.signOff, 'deurim');
    expect(bad.purpose, '');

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
      final base = stripSignature(signed, sig);
      expect(
        addDictation(base, '내일 뵙겠습니다', sig),
        '회의 시간 확인했습니다. 내일 뵙겠습니다\n\n$sig',
      );
      // Saying 다시 goes back to the signed draft, signed once.
      expect(addDictation(base, '', sig), signed);
      // No signature: as before, base and words joined.
      expect(addDictation('안녕하세요', '반갑습니다', ''), '안녕하세요 반갑습니다');
      expect(addDictation('', '', sig), '');
    });
  });

  test('recipientForSpeech survives speakable', () {
    final spoken = speakable(recipientForSpeech('minji@naver.com'));
    expect(spoken, contains('minji'));
    expect(spoken, contains('naver'));
    expect(spoken, isNot(contains('이메일 주소')));
    expect(recipientForSpeech('minji@naver.com', name: '김민지'), '김민지');
    // A "name" that is just the address again is spelled out instead.
    expect(
      recipientForSpeech('minji@naver.com', name: 'minji@naver.com'),
      'minji 골뱅이 naver.com',
    );
    expect(recipientForSpeech('minji@naver.com', name: ' '), contains('골뱅이'));
  });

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
