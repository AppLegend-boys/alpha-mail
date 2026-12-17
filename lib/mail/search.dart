import 'package:enough_mail/enough_mail.dart';

import 'mail.dart';

/// What to look for in the mailbox, as Gemma understood a spoken request.
/// Days are counted back from today: Gemma says how many days ago and the
/// code turns that into dates, since a small model gets date sums wrong.
class MailQuery {
  const MailQuery({
    this.from,
    this.aroundDaysAgo,
    this.newerThanDays,
    this.olderThanDays,
    this.keywords = const [],
  });

  /// Reads Gemma's JSON, dropping anything that isn't usable.
  factory MailQuery.fromJson(Map<String, dynamic> json) {
    // Past ten years is a mis-hearing, and a huge count breaks the dates.
    int? days(Object? v) => v is num && v > 0 && v <= 3650 ? v.toInt() : null;
    final from = json['from'];
    final words = json['keywords'];
    return MailQuery(
      from: from is String && from.trim().isNotEmpty ? from.trim() : null,
      aroundDaysAgo: days(json['aroundDaysAgo']),
      newerThanDays: days(json['newerThanDays']),
      olderThanDays: days(json['olderThanDays']),
      keywords: [
        if (words is List)
          for (final w in words)
            if (w is String && w.trim().isNotEmpty) w.trim(),
      ].take(3).toList(),
    );
  }

  final String? from;
  final int? aroundDaysAgo, newerThanDays, olderThanDays;
  final List<String> keywords;

  bool get isEmpty =>
      from == null &&
      aroundDaysAgo == null &&
      newerThanDays == null &&
      olderThanDays == null &&
      keywords.isEmpty;

  /// "…쯤" is a window of 14 days either side.
  static const _around = 14;

  /// The dates the mail must fall between: [since] on or after, [before]
  /// strictly before; null where there is no limit.
  ({DateTime? since, DateTime? before}) range(DateTime now) {
    DateTime ago(int d) => DateTime(now.year, now.month, now.day - d);
    DateTime? since, before;
    final a = aroundDaysAgo;
    if (a != null) {
      since = ago(a + _around);
      // A window that reaches past today has no upper limit.
      if (a - _around > 0) before = ago(a - _around);
    }
    if (newerThanDays != null) since = ago(newerThanDays!);
    if (olderThanDays != null) before = ago(olderThanDays!);
    return (since: since, before: before);
  }

  static bool _nonAscii(String s) => s.runes.any((r) => r >= 127);

  /// The IMAP search for the server. [withKeywords] puts the keywords in as
  /// "in the subject, any of them"; without it only sender and dates narrow.
  SearchQueryBuilder toSearch(DateTime now, {bool withKeywords = true}) {
    final words = withKeywords ? keywords : const <String>[];
    final r = range(now);
    final q = SearchQueryBuilder.from('', SearchQueryType.subject);
    if ((from != null && _nonAscii(from!)) || words.any(_nonAscii)) {
      q.add(const SearchTermCharsetUf8());
    }
    if (from != null) q.add(SearchTermFrom(from!));
    if (r.since != null) q.add(SearchTermSince(r.since!));
    if (r.before != null) q.add(SearchTermBefore(r.before!));
    if (words.isNotEmpty) q.add(_anySubject(words));
    return q;
  }

  /// "OR a OR b c": enough_mail's own OR refuses to nest, and up to three
  /// keywords need it.
  static SearchTerm _anySubject(List<String> words) {
    var s = SearchTermSubject(words.last).term;
    for (final w in words.reversed.skip(1)) {
      s = 'OR ${SearchTermSubject(w).term} $s';
    }
    return _Raw(s);
  }

  /// Whether one of the keywords is in [mail]'s subject or text. The
  /// server can't look in a Korean body, so this does it on what came back.
  bool matches(Mail mail) =>
      keywords.isEmpty ||
      keywords.any((k) {
        final w = k.toLowerCase();
        return mail.subject.toLowerCase().contains(w) ||
            mail.body.toLowerCase().contains(w);
      });

  /// What was looked for, to say aloud when nothing was found.
  String describe() {
    final time = aroundDaysAgo != null
        ? '$aroundDaysAgo일 전쯤의'
        : newerThanDays != null
        ? '최근 $newerThanDays일의'
        : olderThanDays != null
        ? '$olderThanDays일보다 오래된'
        : null;
    return [
      if (from != null) '$from 님이 보낸',
      ?time,
      if (keywords.isNotEmpty) keywords.first,
      '메일',
    ].join(' ');
  }
}

class _Raw extends SearchTerm {
  const _Raw(super.term);
}

/// What a search over the linked accounts found.
/// [total] is how many matched (the mails may be fewer than that);
/// [accounts] is how many were searched, [failed] the ones that didn't answer.
typedef SearchResult = ({
  List<Mail> mails,
  int total,
  bool tooMany,
  List<String> failed,
  int accounts,
});

/// How many mails a search shows, and how many candidates the app will read
/// through for a word the server can't find in a Korean body.
const searchShown = 10;
// shortcut: their text parts all come down at once, slow on a long
// newsletter-heavy inbox; page through them if 150 times out.
const searchCandidates = 150;

/// The [perAccount] finds as one list, newest first (undated last), at most
/// [limit].
List<Mail> mergeFound(List<List<Mail>> perAccount, {int limit = searchShown}) =>
    ([for (final list in perAccount) ...list]..sort(
          (a, b) => (b.date ?? DateTime(0)).compareTo(a.date ?? DateTime(0)),
        ))
        .take(limit)
        .toList();

/// Of the [candidates] the server narrowed to (out of [total]), the ones
/// with a keyword in their text. More than [searchCandidates] are too many
/// to look through, and none are shown rather than a few.
({List<Mail> mails, bool tooMany}) narrowByBody(
  List<Mail> candidates,
  int total,
  MailQuery q, {
  int limit = searchShown,
}) => total > searchCandidates
    ? (mails: <Mail>[], tooMany: true)
    : (mails: candidates.where(q.matches).take(limit).toList(), tooMany: false);

/// What to say about [r], the search for [q]: how many were found (the true
/// number, not just those shown), what was left out, and, when nothing was
/// found, what was looked for so a misheard name is noticed.
String searchReply(SearchResult r, MailQuery q) {
  final lost = r.failed.length;
  final failed = lost == 0
      ? ''
      : ' ${lost == 1 ? '한' : '$lost개'} 계정은 확인하지 못했어요.';
  if (r.mails.isEmpty) {
    if (r.tooMany) return '후보가 너무 많아요. 보낸 사람이나 기간을 더 말해 주세요.';
    // No account answered: nothing is known about the mail.
    if (lost > 0 && lost >= r.accounts) return '계정에 연결하지 못해 메일을 찾지 못했어요.';
    return lost == 0
        ? '${q.describe()}은 없었어요.'
        : '확인한 계정에는 ${q.describe()}이 없었어요.$failed';
  }
  final n = r.mails.length;
  final count = r.total > n ? '${r.total}건 중 최근 $n건을' : '$n건';
  final crowd = r.tooMany ? ' 일부 계정은 후보가 너무 많아 빠졌어요.' : '';
  return '$count 찾았어요.$crowd$failed 읽어 드릴까요?';
}
