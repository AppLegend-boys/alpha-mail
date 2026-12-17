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
    // Past ten years is a mis-hearing; a huge one would break the dates.
    final far = MailQuery.fromJson({
      'olderThanDays': 1e12,
      'newerThanDays': 3651,
      'aroundDaysAgo': 3650,
    });
    expect(far.olderThanDays, isNull);
    expect(far.newerThanDays, isNull);
    expect(far.aroundDaysAgo, 3650);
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
    final many = narrowByBody(crowd, searchCandidates + 1, q);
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

  SearchResult found({
    List<Mail> mails = const [],
    int? total,
    bool tooMany = false,
    List<String> failed = const [],
    int? accounts,
  }) => (
    mails: mails,
    total: total ?? mails.length,
    tooMany: tooMany,
    failed: failed,
    accounts: accounts ?? failed.length + 1,
  );

  test('searchReply says the true count and what was left out', () {
    const q = MailQuery(from: '김민지');
    final three = [at('a', null), at('b', null), at('c', null)];
    expect(searchReply(found(mails: three), q), '3건 찾았어요. 읽어 드릴까요?');
    // 87 matched but ten are shown: don't call it ten found.
    expect(
      searchReply(found(mails: three, total: 87), q),
      '87건 중 최근 3건을 찾았어요. 읽어 드릴까요?',
    );
    expect(
      searchReply(found(mails: three, tooMany: true), q),
      '3건 찾았어요. 일부 계정은 후보가 너무 많아 빠졌어요. 읽어 드릴까요?',
    );
    expect(
      searchReply(found(mails: three, failed: ['a@naver.com']), q),
      '3건 찾았어요. 한 계정은 확인하지 못했어요. 읽어 드릴까요?',
    );
  });

  test('searchReply names the search when nothing was found', () {
    const q = MailQuery(from: '김민지', aroundDaysAgo: 30);
    expect(searchReply(found(), q), '김민지 님이 보낸 30일 전쯤의 메일은 없었어요.');
    expect(
      searchReply(found(tooMany: true), q),
      '후보가 너무 많아요. 보낸 사람이나 기간을 더 말해 주세요.',
    );
  });

  test('searchReply does not call mail missing from accounts it could not '
      'search', () {
    const q = MailQuery(from: '김민지', aroundDaysAgo: 30);
    // The only account failed: nothing was searched at all.
    expect(
      searchReply(found(failed: ['a@naver.com'], accounts: 1), q),
      '계정에 연결하지 못해 메일을 찾지 못했어요.',
    );
    expect(
      searchReply(
        found(failed: ['a@naver.com', 'b@gmail.com'], accounts: 2),
        q,
      ),
      '계정에 연결하지 못해 메일을 찾지 못했어요.',
    );
    // Some failed: only the others are known to have none.
    expect(
      searchReply(found(failed: ['a@naver.com'], accounts: 3), q),
      '확인한 계정에는 김민지 님이 보낸 30일 전쯤의 메일이 없었어요. 한 계정은 확인하지 못했어요.',
    );
    expect(
      searchReply(
        found(failed: ['a@naver.com', 'b@gmail.com'], accounts: 3),
        q,
      ),
      '확인한 계정에는 김민지 님이 보낸 30일 전쯤의 메일이 없었어요. 2개 계정은 확인하지 못했어요.',
    );
    final one = [at('a', null)];
    expect(
      searchReply(found(mails: one, failed: ['a', 'b'], accounts: 3), q),
      '1건 찾았어요. 2개 계정은 확인하지 못했어요. 읽어 드릴까요?',
    );
  });
}
