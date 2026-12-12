import 'package:alpha_mail/mail/mail.dart';
import 'package:alpha_mail/mail/search.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime(2026, 12, 12);

  test('fromJson keeps good fields', () {
    final q = MailQuery.fromJson({
      'from': '김민지',
      'aroundDaysAgo': 30,
      'keywords': ['견적서', '견적'],
    });
    expect(q.from, '김민지');
    expect(q.aroundDaysAgo, 30);
    expect(q.keywords, ['견적서', '견적']);
  });

  test('fromJson drops bad values', () {
    final q = MailQuery.fromJson({
      'from': '  ',
      'aroundDaysAgo': -3,
      'newerThanDays': '7',
      'keywords': ['a', '', 'b', 'c', 'd'],
    });
    expect(q.from, isNull);
    expect(q.aroundDaysAgo, isNull);
    expect(q.newerThanDays, isNull);
    expect(q.keywords, ['a', 'b', 'c']);
  });

  test('a query with no usable condition is empty', () {
    expect(const MailQuery().isEmpty, isTrue);
    expect(MailQuery.fromJson({}).isEmpty, isTrue);
    expect(const MailQuery(from: '김').isEmpty, isFalse);
  });

  test('range turns days ago into dates, with 쯤 as plus or minus 14 days', () {
    var r = const MailQuery(aroundDaysAgo: 30).range(now);
    expect(r.since, DateTime(2026, 10, 29));
    expect(r.before, DateTime(2026, 11, 26));
    // The window would end after today: no upper bound.
    r = const MailQuery(aroundDaysAgo: 10).range(now);
    expect(r.before, isNull);
    r = const MailQuery(newerThanDays: 7).range(now);
    expect(r.since, DateTime(2026, 12, 5));
    expect(r.before, isNull);
    r = const MailQuery(olderThanDays: 90).range(now);
    expect(r.before, DateTime(2026, 9, 13));
  });

  test('toSearch asks the server in UTF-8 for sender, dates and subject', () {
    const q = MailQuery(
      from: '김민지',
      aroundDaysAgo: 30,
      keywords: ['견적서', '견적'],
    );
    final s = q.toSearch(now).toString();
    for (final part in ['CHARSET "UTF-8"', 'FROM', 'SINCE', 'BEFORE', ' OR ']) {
      expect(s, contains(part));
    }
    final bare = q.toSearch(now, withKeywords: false).toString();
    expect(bare, isNot(contains('SUBJECT')));
    expect(bare, isNot(contains(' OR ')));
    expect(const MailQuery().toSearch(now).toString().trim(), isEmpty);
  });

  test('matches finds a keyword in the subject or the body', () {
    const q = MailQuery(keywords: ['견적']);
    expect(q.matches(const Mail('a', '견적서 부탁', '본문', '1분', '')), isTrue);
    expect(q.matches(const Mail('a', '안내', '견적을 보냅니다', '1분', '')), isTrue);
    expect(q.matches(const Mail('a', '안내', '다른 내용', '1분', '')), isFalse);
    expect(
      const MailQuery().matches(const Mail('a', '안내', '다른 내용', '1분', '')),
      isTrue,
    );
  });

  test('describe says what was looked for', () {
    expect(
      const MailQuery(
        from: '김민지',
        aroundDaysAgo: 30,
        keywords: ['견적서'],
      ).describe(),
      '김민지 님이 보낸 30일 전쯤의 견적서 메일',
    );
    expect(const MailQuery(from: '김민지').describe(), '김민지 님이 보낸 메일');
    expect(const MailQuery(keywords: ['견적서']).describe(), '견적서 메일');
    expect(const MailQuery(newerThanDays: 7).describe(), '최근 7일의 메일');
  });

  Mail at(String subject, DateTime? date, {String body = ''}) =>
      Mail('a', subject, body, '1분', '', date: date);

  test(
    'mergeFound puts the newest first, undated last, and stops at limit',
    () {
      final a = [
        at('a1', DateTime(2026, 12, 1)),
        at('a2', DateTime(2026, 10, 1)),
      ];
      final b = [at('b1', DateTime(2026, 11, 1)), at('b2', null)];
      expect(
        [
          for (final m in mergeFound([a, b])) m.subject,
        ],
        ['a1', 'b1', 'a2', 'b2'],
      );
      expect(mergeFound([a, b], limit: 2).length, 2);
    },
  );

  test('narrowByBody checks the text, and refuses a crowd of candidates', () {
    const q = MailQuery(keywords: ['견적']);
    final crowd = [for (var i = 0; i < 50; i++) at('m$i', null)];
    // Too many to look in: say so rather than showing a few.
    final many = narrowByBody(crowd, 51, q);
    expect(many.tooMany, isTrue);
    expect(many.mails, isEmpty);
    final few = narrowByBody(
      [at('안내', null, body: '견적을 보냅니다'), at('공지', null, body: '다른 내용')],
      2,
      q,
    );
    expect(few.tooMany, isFalse);
    expect([for (final m in few.mails) m.subject], ['안내']);
  });
}
