import 'dart:async';

import 'package:flutter/foundation.dart';

import 'importance.dart';
import 'mail.dart';
import 'mail_account.dart';
import 'summary.dart';
import '../widgets.dart';

/// Linked mail accounts, and each one's unread mails or load error by
/// address; mock mails until one is linked.
class MailInbox extends ChangeNotifier with SafeNotifier {
  MailInbox({Future<String?> Function(String prompt)? judge})
    : _judge = judge ?? _gemma;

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

  /// UIDs already put to the model, so each mail is judged once.
  final _judged = <MailAccount, Set<int>>{};

  /// Adds the unread mails the model finds important to those the rules
  /// found. Without the model, or if it fails, the rules stand alone.
  Future<void> judgeImportance(MailAccount account) async {
    final judged = _judged[account] ??= {};
    final asked = [
      for (final m in unread[account.address] ?? const <Mail>[])
        if (!judged.contains(m.uid) &&
            (mailKind(m) == MailKind.normal || mailKind(m) == MailKind.bulk))
          m,
    ];
    if (asked.isEmpty) return;
    final uids = [for (final m in asked) m.uid!];
    judged.addAll(uids);
    final clock = Stopwatch()..start();
    try {
      final answer = await _judge(importancePrompt(asked));
      final found = answer == null ? null : parseJudged(answer, asked.length);
      if (found == null) {
        // No model, or no usable answer: ask again next time.
        judged.removeAll(uids);
        return;
      }
      // Counts only: mail text stays out of the log.
      debugPrint(
        'importance: ${asked.length} mails, ${found.important.length} '
        'important, ${found.ads.length} ads, '
        '${clock.elapsedMilliseconds}ms',
      );
      if (found.important.isEmpty && found.ads.isEmpty) return;
      account.aiImportant = {
        ...account.aiImportant,
        for (final i in found.important) uids[i],
      };
      account.aiAds = {...account.aiAds, for (final i in found.ads) uids[i]};
      notifyListeners();
    } catch (e) {
      judged.removeAll(uids);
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
    notifyListeners();
  }

  @override
  void dispose() {
    _checker?.cancel();
    super.dispose();
  }
}
