import 'dart:async';

import 'package:alpha_mail/mail/mail.dart';
import 'package:alpha_mail/mail/summary.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'stallGuard waits longer for the first token than between tokens',
    () async {
      Future<void> after(int ms) => Future.delayed(Duration(milliseconds: ms));
      Stream<int> tokens(int firstAfter, int gapAfter) async* {
        await after(firstAfter);
        yield 1;
        await after(gapAfter);
        yield 2;
      }

      const first = Duration(milliseconds: 400);
      const gap = Duration(milliseconds: 100);
      // A slow start is no stall.
      expect(
        await stallGuard(tokens(250, 20), first: first, gap: gap).toList(),
        [1, 2],
      );
      // But a long gap after it is.
      expect(
        stallGuard(tokens(20, 250), first: first, gap: gap).toList(),
        throwsA(isA<TimeoutException>()),
      );
    },
  );

  test('summaryBody keeps a short mail whole', () {
    final text = '가' * 2500;
    expect(summaryBody(text), text);
    expect(summaryBody('안녕하세요'), '안녕하세요');
  });

  test('summaryBody keeps the start and the end of a long mail', () {
    // The ask and the deadline close a long mail, so the end must be read.
    final text = '처음${'가' * 4000}마감은 12월 22일까지입니다.';
    final body = summaryBody(text);
    expect(body.startsWith('처음'), isTrue);
    expect(body.endsWith('마감은 12월 22일까지입니다.'), isTrue);
    expect(body, contains('중간 생략'));
    expect(body.length, lessThanOrEqualTo(2600));
  });

  test('summaryLabel marks advertising mail, nothing else', () {
    const ad = Mail('쇼핑몰', '(광고) 연말 대잔치', '본문', '0:10', '');
    const ad2 = Mail('쇼핑몰', '[광고] 할인', '본문', '0:10', '');
    const normal = Mail('팀', '회의 안내', '본문', '0:10', '');
    expect(summaryLabel(ad), '광고 메일이에요. ');
    expect(summaryLabel(ad2), '광고 메일이에요. ');
    expect(summaryLabel(normal), '');
  });

  test('cleanForSummary drops long numbers and unsubscribe lines only', () {
    const body =
        '주문번호: 20261214-883201\n'
        '문의 010-1234-5678 로 연락 주세요.\n'
        '계좌 국민은행 000000-00-000000 입니다.\n'
        '결제 금액은 1,280,000원이고 마감은 2026-12-22 입니다.\n'
        '수신을 원하지 않으시면 하단의 수신 거부를 눌러 주세요.\n'
        '본 메일은 정보통신망법에 따라 발송되었습니다.\n'
        '회의는 3시에 4층에서 합니다.';
    final out = cleanForSummary(body);
    expect(out, isNot(contains('20261214')));
    expect(out, isNot(contains('010-1234')));
    expect(out, isNot(contains('000000-00')));
    expect(out, isNot(contains('수신 거부')));
    expect(out, isNot(contains('정보통신망법')));
    // Amounts, dates and ordinary lines stay.
    expect(out, contains('1,280,000원'));
    expect(out, contains('2026-12-22'));
    expect(out, contains('회의는 3시에 4층에서 합니다.'));
  });

  test('cleanForSummary drops seconds and commit hashes', () {
    const body =
        'Finished: 2026-12-11 05:06:44 UTC\n'
        'Run failed: CI - main (02574e7)\n'
        '회의는 14:30에 시작합니다. 커밋 f250ae7b3c1d 확인.';
    final out = cleanForSummary(body);
    expect(out, contains('05:06 UTC'));
    expect(out, isNot(contains('05:06:44')));
    expect(out, isNot(contains('02574e7')));
    expect(out, isNot(contains('f250ae7b3c1d')));
    // Times without seconds and ordinary words stay.
    expect(out, contains('14:30에 시작합니다'));
    expect(out, contains('Run failed: CI - main'));
  });
}
