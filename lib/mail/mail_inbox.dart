import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'importance.dart';
import 'mail.dart';
import 'mail_account.dart';
import 'search.dart';
import 'summary.dart';
import '../widgets.dart';

/// Linked mail accounts, and each one's unread mails or load error by
/// address; mock mails until one is linked.
class MailInbox extends ChangeNotifier with SafeNotifier {
  MailInbox({
    Future<String?> Function(String prompt)? judge,
    Future<Directory> Function()? directory,
  }) : _judge = judge ?? _gemma,
       _directory = directory ?? getApplicationSupportDirectory;

  /// Where the model's verdicts are kept between launches.
  final Future<Directory> Function() _directory;

  /// The on-device model's answer to a prompt; null without the model.
  final Future<String?> Function(String prompt) _judge;

  static Future<String?> _gemma(String prompt) async =>
      await Summarizer.instance.installed
      ? Summarizer.instance.complete(prompt)
      : null;

  List<MailAccount> accounts = const [];
  final Map<String, List<Mail>> unread = {};
  final Map<String, int> unreadTotal = {};
  final Map<String, String> errors = {};
  Timer? _checker;

  /// Unread mails of every account, newest first. Sorted once per change,
  /// not on every rebuild.
  List<Mail> get mails => _mails ??= accounts.isEmpty
      ? mockMails
      : ([for (final a in accounts) ...?unread[a.address]]..sort(
          (a, b) => (b.date ?? DateTime(0)).compareTo(a.date ?? DateTime(0)),
        ));
  List<Mail>? _mails;

  // Every change notifies, so this is where the sorted list goes stale.
  @override
  void notifyListeners() {
    _mails = null;
    super.notifyListeners();
  }

  /// Searches every linked account at once. One that fails or doesn't
  /// answer in 15 seconds is named in `failed`; the others still count.
  Future<SearchResult> search(MailQuery q) async {
    final failed = <String>[];
    Future<({List<Mail> mails, int total, bool tooMany})?> one(
      MailAccount a,
    ) async {
      try {
        // Long enough to read through [searchCandidates] mails' text.
        return await a.search(q).timeout(const Duration(seconds: 30));
      } catch (e) {
        debugPrint('Search on ${a.address} failed: $e');
        failed.add(a.address);
        return null;
      }
    }

    final found = [for (final r in await Future.wait(accounts.map(one))) ?r];
    return (
      mails: mergeFound([for (final r in found) r.mails]),
      // An account that was too crowded to read has no count to add.
      total: found.fold(0, (n, r) => r.tooMany ? n : n + r.total),
      tooMany: found.any((r) => r.tooMany),
      failed: failed,
      accounts: accounts.length,
    );
  }

  /// The unread mail to read after [done]: what arrived since, then up to
  /// 20 per account older than the oldest of [done] there (the page fetched
  /// at launch holds only the newest 20). [done] and ads left out, important
  /// first.
  Future<List<Mail>> more(List<Mail> done) async {
    final seen = {for (final m in done) mailKey(m)};
    await refresh();
    final older = await Future.wait([
      for (final a in accounts)
        if (_oldestUid(done, a) case final before?)
          a
              .fetchUnread(before: before)
              .then(
                (u) => u.mails,
                onError: (Object e) {
                  debugPrint('Older unread on ${a.address} failed: $e');
                  return const <Mail>[];
                },
              )
              .then((mails) => (a, mails)),
    ]);
    // Judged like the first page, so important mail goes first; waited for
    // only briefly, the rest is judged behind the reading for next time.
    // shortcut: 8 s is a guess; tune it once judging is timed on a phone.
    await Future.any([
      Future.wait([for (final (a, mails) in older) judgeImportance(a, mails)]),
      Future<void>.delayed(const Duration(seconds: 8)),
    ]);
    return readOrder([
      for (final m in mergeFound([
        mails,
        for (final (_, page) in older) page,
      ], limit: 1 << 30))
        if (seen.add(mailKey(m))) m,
    ]);
  }

  static int? _oldestUid(List<Mail> mails, MailAccount account) {
    int? oldest;
    for (final m in mails) {
      if (m.account?.address != account.address) continue;
      if (m.uid case final uid? when oldest == null || uid < oldest) {
        oldest = uid;
      }
    }
    return oldest;
  }

  /// Important mail, read or not, newest first: the unread ones fetched
  /// already and each account's newest [perAccount] mails.
  // shortcut: read mail the model never judged (it judges unread only)
  // counts as important only by the rules (starred, people written to).
  Future<List<Mail>> important({int perAccount = 30}) async {
    final recent = await Future.wait([
      for (final a in accounts)
        a.fetchRecent(limit: perAccount).catchError((Object e) {
          debugPrint('Recent mail of ${a.service.label} failed: $e');
          return <Mail>[];
        }),
    ]);
    final seen = <String>{};
    return [
      for (final m in [...mails, ...recent.expand((l) => l)])
        if (mailKind(m) == MailKind.important && seen.add(mailKey(m))) m,
    ]..sort((a, b) => (b.date ?? DateTime(0)).compareTo(a.date ?? DateTime(0)));
  }

  /// What gets read aloud: important first, without ads.
  List<Mail> get toRead => readOrder(mails);

  /// The server's unread count less the ads among those fetched. Zero when
  /// all of those are ads, so no count is offered with nothing to read.
  // shortcut: mail older than the fetched page is neither classified nor
  // read; search the server for it if the number looks wrong.
  int toReadIn(MailAccount account) {
    final fetched = unread[account.address] ?? const <Mail>[];
    final ads = fetched.where((m) => mailKind(m) == MailKind.ad).length;
    return ads == fetched.length
        ? 0
        : (unreadTotal[account.address] ?? 0) - ads;
  }

  int get toReadCount => accounts.isEmpty
      ? toRead.length
      : accounts.fold(0, (n, a) => n + toReadIn(a));

  /// The recent unread mails a reading covers (ads left out), not the
  /// server's count of every unread mail, which can be hundreds.
  int get recentCount => toRead.length;

  int get recentImportant => _importantIn(toRead);

  static int _importantIn(List<Mail> mails) =>
      mails.where((m) => mailKind(m) == MailKind.important).length;

  /// "최근 중요 메일 3건이 있어요", or "최근 안 읽은 메일 20건이 있어요" when
  /// none is important. Short, so the voice home's mic doesn't cover it.
  String get recentLine => lineFor(toRead);

  /// [recentLine] for [mails] (the ones still to read).
  String lineFor(List<Mail> mails) => _importantIn(mails) > 0
      ? '최근 중요 메일 ${_importantIn(mails)}건이 있어요'
      : '최근 안 읽은 메일 ${mails.length}건이 있어요';

  /// Home's line about the mails fetched (each account's newest unread, not
  /// all of them); null when none is important or advertising.
  String? get highlights {
    if (accounts.isEmpty) return null;
    final kinds = mails.map(mailKind).toList();
    final important = kinds.where((k) => k == MailKind.important).length;
    final ads = kinds
        .where((k) => k == MailKind.promo || k == MailKind.ad)
        .length;
    final parts = [
      if (important > 0) '중요 $important건',
      if (ads > 0) '광고 $ads건',
    ];
    return parts.isEmpty ? null : '최근 메일 중 ${parts.join(', ')}';
  }

  String? get error => errors.isEmpty ? null : errors.values.join('\n');

  /// Still fetching some account, with nothing failed or loaded for it.
  bool get loading => accounts.any(
    (a) => unread[a.address] == null && errors[a.address] == null,
  );

  String get source => switch (accounts) {
    [] => '예시 메일',
    [final only] => only.service.label,
    _ => '메일 ${accounts.length}개 계정',
  };

  /// Throws when the saved accounts can't be read.
  Future<void> load() async {
    accounts = await MailAccount.loadAll();
    // Keep Microsoft's rotated refresh tokens, or Outlook logs out in 90 days.
    MailAccount.onRenewed = () => MailAccount.saveAll(accounts);
    await restoreVerdicts();
    notifyListeners();
    await refresh();
  }

  /// Fetches every account again, for 아래로 당겨 새로고침.
  Future<void> refresh() => Future.wait(accounts.map(fetch));

  Future<void> fetch(MailAccount account) async {
    Unread? mails;
    Object? failure;
    try {
      mails = await account.fetchUnread();
    } catch (error) {
      failure = error;
    }
    // Removed while fetching: don't bring its mail or error back.
    if (!accounts.any((a) => a.address == account.address)) return;
    if (mails != null) {
      _setUnread(account, mails);
    } else {
      errors[account.address] =
          '${account.address}: ${mailError(account.service, failure!)}';
    }
    notifyListeners();
  }

  void _setUnread(MailAccount account, Unread mails) {
    unread[account.address] = mails.mails;
    unreadTotal[account.address] = mails.total;
    errors.remove(account.address);
    _learnSentTo(account);
    judgeImportance(account);
  }

  /// The model's verdict by address and inbox UID, so each mail is judged
  /// once. Saved: numbers and verdicts only, never mail text.
  // shortcut: UIDVALIDITY isn't checked; key by it too if a server ever
  // renumbers its inbox and marks land on the wrong mails.
  final _verdicts = <String, Map<int, MailKind>>{};

  /// Newest UIDs saved per account, so the file stays small.
  static const _kept = 500;

  Future<File> get _file async =>
      File('${(await _directory()).path}/verdicts.json');

  /// Brings back the last launch's verdicts. A missing or broken file, or one
  /// made under an older prompt, just means the mails are judged again.
  Future<void> restoreVerdicts() async {
    try {
      final saved = jsonDecode(await (await _file).readAsString());
      if (saved['version'] != importanceVersion) return;
      for (final MapEntry(:key, :value) in (saved['accounts'] as Map).entries) {
        _verdicts[key as String] = {
          for (final v in (value as Map).entries)
            int.parse(v.key as String): MailKind.values.byName(
              v.value as String,
            ),
        };
      }
    } catch (_) {}
    accounts.forEach(_applyVerdicts);
  }

  void _applyVerdicts(MailAccount account) {
    Set<int> of(MailKind kind) => {
      for (final v in (_verdicts[account.address] ?? const {}).entries)
        if (v.value == kind) v.key,
    };
    account.aiImportant = of(MailKind.important);
    account.aiAds = of(MailKind.promo);
  }

  /// One write at a time, so two never land in the file together.
  Future<void> _saving = Future.value();

  Future<void> _saveVerdicts() => _saving = _saving.then((_) async {
    try {
      await (await _file).writeAsString(
        jsonEncode({
          'version': importanceVersion,
          'accounts': {
            for (final MapEntry(:key, :value) in _verdicts.entries)
              key: {
                for (final uid in (value.keys.toList()..sort()).reversed.take(
                  _kept,
                ))
                  '$uid': value[uid]!.name,
              },
          },
        }),
      );
    } catch (e) {
      debugPrint('verdicts not saved: $e');
    }
  });

  /// The judging in line, so the model has one request of ours at a time: a
  /// voice command or a summary then waits for one mail at most.
  Future<void> _judging = Future.value();

  /// Adds what the model finds among the unread to what the rules found.
  /// Without the model, or if it fails, the rules stand alone.
  /// Judges [account]'s unread mail, or [mails] of it (an older page).
  Future<void> judgeImportance(MailAccount account, [List<Mail>? mails]) =>
      _judging = _judging.then((_) => _judgeUnread(account, mails));

  Future<void> _judgeUnread(MailAccount account, List<Mail>? mails) async {
    final judged = _verdicts[account.address] ??= {};
    final asked = [
      for (final m in mails ?? unread[account.address] ?? const <Mail>[])
        if (!judged.containsKey(m.uid) &&
            (mailKind(m) == MailKind.normal || mailKind(m) == MailKind.bulk))
          m,
    ];
    if (asked.isEmpty) return;
    final clock = Stopwatch()..start();
    var important = 0, ads = 0, unusable = 0;
    try {
      for (final mail in asked) {
        if (!accounts.contains(account)) return;
        final answer = await _judge(importancePrompt(mail));
        if (answer == null) return;
        // An unusable answer is asked again on a later fetch.
        final verdict = parseVerdict(answer);
        if (verdict == null) {
          unusable++;
          continue;
        }
        // Removed while the model was answering: don't save it again.
        if (!accounts.contains(account)) return;
        judged[mail.uid!] = verdict;
        _applyVerdicts(account);
        await _saveVerdicts();
        if (verdict == MailKind.important) {
          important++;
        } else if (verdict == MailKind.promo) {
          ads++;
        } else {
          continue;
        }
        notifyListeners();
      }
      // Counts only: mail text stays out of the log.
      debugPrint(
        'importance: ${asked.length} mails, $important important, $ads ads, '
        '$unusable unusable, '
        '${clock.elapsedMilliseconds}ms',
      );
    } catch (e) {
      debugPrint('importance of ${account.service.label} not judged: $e');
    }
  }

  /// Asked or answered already, so each account's sent mail is read once.
  final _learned = <MailAccount>{};

  /// Runs behind the unread list; until it lands only stars mark mail
  /// important. A failure is not shown, and the next fetch tries again.
  Future<void> _learnSentTo(MailAccount account) async {
    if (!_learned.add(account)) return;
    try {
      final sentTo = await account.fetchSentTo();
      // Mail between the user's own accounts isn't a contact.
      account.sentTo = sentTo.difference({
        for (final a in accounts) a.address.toLowerCase(),
      });
      notifyListeners();
    } catch (e) {
      _learned.remove(account);
      debugPrint('sent mail of ${account.service.label} not read: $e');
    }
  }

  /// Fetches again each account that failed. The check interval defaults to
  /// never, so a failed launch fetch otherwise stayed failed for good.
  void retryFailed() {
    for (final account in accounts) {
      if (errors.remove(account.address) != null) fetch(account);
    }
    notifyListeners();
  }

  /// Re-fetches every account's unread count every [minutes]; 0 stops.
  void checkEvery(int minutes) {
    _checker?.cancel();
    _checker = minutes == 0
        ? null
        : Timer.periodic(Duration(minutes: minutes), (_) {
            for (final account in accounts) {
              fetch(account);
            }
          });
  }

  /// Drops a mail just marked read from its account's unread list.
  void markRead(Mail mail) {
    final address = mail.account?.address;
    if (address == null) return;
    final mails = unread[address];
    // Opened twice: already counted. Matched by UID, since 전체 메일
    // fetches its own copy of the same mail.
    if (mails == null || !mails.any((m) => m.uid == mail.uid)) return;
    // A new list: the open screens still page through the old one.
    unread[address] = [
      for (final m in mails)
        if (m.uid != mail.uid) m,
    ];
    unreadTotal.update(address, (n) => n - 1);
    notifyListeners();
  }

  Future<void> add(MailAccount account, Unread mails) async {
    final next = [
      for (final a in accounts)
        if (a.address != account.address) a,
      account,
    ];
    await MailAccount.saveAll(next);
    accounts = next;
    // A new sign-in of a linked address starts from what is already known.
    _applyVerdicts(account);
    _setUnread(account, mails);
    notifyListeners();
  }

  Future<void> remove(MailAccount account) async {
    final next = [
      for (final a in accounts)
        if (a.address != account.address) a,
    ];
    await MailAccount.saveAll(next);
    accounts = next;
    unread.remove(account.address);
    unreadTotal.remove(account.address);
    errors.remove(account.address);
    _verdicts.remove(account.address);
    notifyListeners();
    await _saveVerdicts();
  }

  @override
  void dispose() {
    _checker?.cancel();
    super.dispose();
  }
}
