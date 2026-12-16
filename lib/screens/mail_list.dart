import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../mail/mail.dart';
import '../mail/bundle.dart';
import '../mail/mail_account.dart';
import '../voice/speech.dart';
import '../widgets.dart';
import 'help.dart';
import 'mail_view.dart';
import 'settings.dart';

/// 메일: a menu of every [MailFolder].
class MailMenuScreen extends StatelessWidget {
  const MailMenuScreen({
    super.key,
    required this.from,
    required this.folderScreen,
    required this.inbox,
    required this.unreadCount,
  });

  final List<String> from;

  /// Redraws [unreadCount], shown beside 안 읽은 메일, as mail comes in.
  final Listenable inbox;
  final int Function() unreadCount;

  /// The folder to open, given its breadcrumb.
  final Widget Function(MailFolder folder, List<String> from) folderScreen;

  @override
  Widget build(BuildContext context) {
    final trail = [...from, '메일'];
    return AppPage(
      trail: trail,
      children: [
        const ScreenTitle('메일', '어떤 메일함을 열까요?'),
        const SizedBox(height: 20),
        MenuGroup(
          children: [
            for (final (folder, icon, sub) in const [
              (MailFolder.all, Icons.inbox_outlined, '받은 메일 모두'),
              (
                MailFolder.unread,
                Icons.mark_email_unread_outlined,
                '아직 읽지 않은 메일',
              ),
              (MailFolder.sent, Icons.send_outlined, '내가 보낸 메일'),
              (MailFolder.starred, Icons.star_outline_rounded, '별표·중요 표시한 메일'),
              (MailFolder.trash, Icons.delete_outline_rounded, '지운 메일'),
            ])
              ListenableBuilder(
                listenable: inbox,
                builder: (context, _) => MenuRow(
                  folder == MailFolder.all ? '전체 메일함' : folder.label,
                  sub,
                  note: folder == MailFolder.unread && unreadCount() > 0
                      ? '(${unreadCount()}건)'
                      : null,
                  icon: icon,
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => folderScreen(folder, trail),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

/// One [MailFolder] of every linked account, newest first, with a chip per
/// account to look at one alone. No accounts shows the example mails.
class MailFolderScreen extends StatefulWidget {
  const MailFolderScreen({
    super.key,
    required this.from,
    required this.folder,
    required this.accounts,
    this.only,
    this.limit = 20,
    this.onRead,
    this.onOpenAll,
    this.speech,
    this.settings,
    this.onSent,
  });

  /// After a reply from a mail opened here goes out.
  final VoidCallback? onSent;

  /// The recogniser, for replying and writing by voice; null hides the mic.
  final Recognizer? speech;

  /// Passed to the mail screen, for a spoken reply Gemma writes up.
  final AppSettings? settings;

  final List<String> from;
  final MailFolder folder;

  /// Mails per account, from [AppSettings.listSize].
  final int limit;
  final List<MailAccount> accounts;

  /// The account picked first; null shows every account.
  final MailAccount? only;

  /// Called once an unread mail opened from here is marked read.
  final void Function(Mail)? onRead;

  /// Opens 전체 메일, for [only] that account when given; the unread list
  /// links there at its end.
  final void Function(MailAccount? only)? onOpenAll;

  @override
  State<MailFolderScreen> createState() => _MailFolderScreenState();
}

/// Each folder's newest page per account (and unread total) from the last
/// time it was opened, shown at once while it is fetched again.
// shortcut: kept in memory only, so the first open after launch still
// waits; save to disk if that gets slow.
final _shownBefore = <(MailFolder, String), (List<Mail>, int)>{};

class _MailFolderScreenState extends State<MailFolderScreen> {
  late String? _only = widget.only?.address;
  final _mails = <String, List<Mail>>{};
  final _errors = <String, String>{};

  /// Unread folder: the inbox's whole unread count per account.
  final _totals = <String, int>{};

  /// (address, UID) of mails read since the list opened.
  final _read = <(String, int)>{};

  /// Accounts whose last page came back full, so older mail may be left.
  final _more = <String>{};
  bool _loadingMore = false;

  @override
  void initState() {
    super.initState();
    for (final account in widget.accounts) {
      if (_shownBefore[(widget.folder, account.address)]
          case (final mails, final total)?) {
        _mails[account.address] = mails;
        _totals[account.address] = total;
        if (mails.length >= widget.limit) _more.add(account.address);
      }
      _fetch(account);
    }
  }

  /// Fetches the newest page, or with [before] the page older than that UID
  /// added to the end.
  Future<void> _fetch(MailAccount account, {int? before}) async {
    try {
      final mails = switch (widget.folder) {
        MailFolder.unread =>
          await account.fetchUnread(limit: widget.limit, before: before).then((
            unread,
          ) {
            // An older page counts only what's older, not the inbox.
            if (before == null) _totals[account.address] = unread.total;
            return unread.mails;
          }),
        MailFolder.starred =>
          await account
              .fetchStarred(limit: widget.limit, before: before)
              .then((starred) => starred.mails),
        _ => await account.fetchRecent(
          limit: widget.limit,
          folder: widget.folder,
          before: before,
        ),
      };
      if (!mounted) return;
      if (before == null) {
        _shownBefore[(widget.folder, account.address)] = (
          mails,
          _totals[account.address] ?? 0,
        );
      }
      setState(() {
        // The newest page replaces what was shown from last time.
        _mails[account.address] = [
          if (before != null) ...?_mails[account.address],
          ...mails,
        ];
        mails.length >= widget.limit
            ? _more.add(account.address)
            : _more.remove(account.address);
      });
    } catch (error) {
      final message =
          '${account.address}: ${mailError(account.service, error)}';
      if (mounted) setState(() => _errors[account.address] = message);
    }
  }

  /// 더 보기: the next older page of every shown account that has one.
  Future<void> _loadMore() async {
    setState(() => _loadingMore = true);
    await Future.wait([
      for (final a in _shown)
        if (_more.contains(a.address))
          _fetch(
            a,
            before: _mails[a.address]!.map((m) => m.uid!).reduce(math.min),
          ),
    ]);
    if (mounted) setState(() => _loadingMore = false);
  }

  List<MailAccount> get _shown => [
    for (final a in widget.accounts)
      if (_only == null || a.address == _only) a,
  ];

  bool get _loading => _shown.any(
    (a) => !_mails.containsKey(a.address) && !_errors.containsKey(a.address),
  );

  List<Mail> get _list => widget.accounts.isEmpty
      ? mockMails
      : ([for (final a in _shown) ...?_mails[a.address]]..sort(
          (a, b) => (b.date ?? DateTime(0)).compareTo(a.date ?? DateTime(0)),
        ));

  bool _isRead(Mail mail) => switch (mail) {
    Mail(seen: true) => true,
    Mail(:final account?, :final uid?) => _read.contains((
      account.address,
      uid,
    )),
    _ => false,
  };

  int get _left => widget.accounts.isEmpty
      ? mockMails.length
      : [
          for (final a in _shown)
            (_totals[a.address] ?? 0) -
                (_mails[a.address] ?? const []).where(_isRead).length,
        ].fold(0, (sum, n) => sum + n);

  void _onRead(Mail mail) {
    if (mounted) setState(() => _read.add((mail.account!.address, mail.uid!)));
    widget.onRead?.call(mail);
  }

  /// The service name ("Gmail"), or the address when two accounts share it.
  String _name(MailAccount a) =>
      widget.accounts.where((b) => b.service == a.service).length > 1
      ? a.address
      : a.service.label;

  /// Bundles the user opened.
  final _unfolded = <String>{};

  static String _bundleKey(List<Mail> unit) =>
      '${unit.first.account!.address}/${unit.first.sender}';

  List<List<Mail>> _units(List<Mail> mails) =>
      widget.folder == MailFolder.unread || widget.folder == MailFolder.all
      ? bundle(mails)
      : [
          for (final m in mails) [m],
        ];

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final hint = TextStyle(fontSize: 13, color: colors.onSurfaceVariant);
    final accounts = widget.accounts;
    final mails = _list;
    final unread = widget.folder == MailFolder.unread;
    return AppPage(
      trail: [...widget.from, widget.folder.label],
      children: [
        ScreenTitle(switch (accounts) {
          [] => '예시 메일',
          [final single] => single.service.label,
          _ when _only != null => _name(
            accounts.firstWhere((a) => a.address == _only),
          ),
          _ => '메일 ${accounts.length}개 계정',
        }, unread ? '안 읽은 메일 $_left건' : widget.folder.label),
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(
              // One line that scrolls sideways, so more accounts don't push
              // the mails down.
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  spacing: 8,
                  children: [
                    if (accounts.length > 1)
                      for (final a in [null, ...accounts])
                        ChoiceChip(
                          // The service's badge says which account; a tick
                          // would only repeat the chip's selected fill.
                          showCheckmark: false,
                          avatar: a == null
                              ? null
                              : ServiceBadge(a.service.mark, a.service.color),
                          label: Text(a == null ? '전체 계정' : _name(a)),
                          selected: _only == a?.address,
                          onSelected: (_) => setState(() => _only = a?.address),
                        ),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        for (final a in _shown)
          if (_errors[a.address] case final error?) ...[
            ProblemText(error, style: hint),
            const SizedBox(height: 8),
          ],
        if (mails.isEmpty)
          _loading
              ? const Center(child: CircularProgressIndicator())
              : Text('메일이 없어요', textAlign: TextAlign.center, style: hint),
        if (mails.isNotEmpty)
          MenuGroup(
            indent: 32,
            bottom: 0,
            children: [
              for (final unit in _units(mails)) ...[
                if (unit.length > 1)
                  BundleTile(
                    unit,
                    read: unit.every(_isRead),
                    open: _unfolded.contains(_bundleKey(unit)),
                    onTap: () => setState(() {
                      final key = _bundleKey(unit);
                      if (!_unfolded.remove(key)) _unfolded.add(key);
                    }),
                  ),
                for (final mail
                    in unit.length == 1 || _unfolded.contains(_bundleKey(unit))
                        ? unit
                        : const <Mail>[])
                  _Nested(
                    nested: unit.length > 1,
                    child: MailTile(
                      mail,
                      read: _isRead(mail),
                      showSource: _only == null && accounts.length > 1,
                      showMarks:
                          widget.folder != MailFolder.sent &&
                          widget.folder != MailFolder.starred,
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => BriefingScreen(
                            from: [...widget.from, widget.folder.label],
                            mails: mails,
                            index: mails.indexOf(mail),
                            onRead: _onRead,
                            autoRead: false,
                            speech: widget.speech,
                            settings: widget.settings,
                            onSent: widget.onSent,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ],
          ),
        if (_loading && mails.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text('다른 계정 메일을 불러오는 중…', textAlign: TextAlign.center, style: hint),
        ] else if (_shown.any((a) => _more.contains(a.address))) ...[
          const SizedBox(height: 16),
          OutlinedButton(
            onPressed: _loadingMore ? null : _loadMore,
            style: OutlinedButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
            ),
            child: _loadingMore
                ? const SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text('더 보기'),
          ),
        ],
        if (unread && accounts.isNotEmpty && widget.onOpenAll != null) ...[
          const SizedBox(height: 8),
          TextButton.icon(
            onPressed: () => widget.onOpenAll!(
              accounts.where((a) => a.address == _only).firstOrNull,
            ),
            icon: const Icon(Icons.inbox_rounded),
            label: const Text('전체 메일함 가기'),
          ),
        ],
        // Room so the last mail can scroll out from under the write pill.
        const SizedBox(height: 104),
      ],
    );
  }
}

/// One row of a mail list: sender, time, subject and the first body line.
/// Read ones fade, as in a mail app's list.
final _spaces = RegExp(r'\s+');

class MailTile extends StatelessWidget {
  const MailTile(
    this.mail, {
    super.key,
    required this.read,
    required this.onTap,
    this.showSource = false,
    this.showMarks = true,
  });

  final Mail mail;
  final bool read;
  final VoidCallback onTap;

  /// Prefix the time with the mail service, for lists mixing accounts.
  final bool showSource;

  /// Off where every mail would carry the mark, or it means nothing.
  final bool showMarks;

  static String _when(DateTime? date) {
    if (date == null) return '';
    final d = date.toLocal();
    final now = DateTime.now();
    final ago = now.difference(d);
    final days = DateTime(
      now.year,
      now.month,
      now.day,
    ).difference(DateTime(d.year, d.month, d.day)).inDays;
    if (ago.inMinutes < 1) return '방금';
    if (ago.inHours < 1) return '${ago.inMinutes}분 전';
    if (days == 0) return '${ago.inHours}시간 전';
    if (days == 1) return '어제';
    if (days < 7) return '$days일 전';
    return d.year == now.year
        ? '${d.month}/${d.day}'
        : '${d.year}/${d.month}/${d.day}';
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final when = _when(mail.date);
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(0, 10, 16, 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Unread mail gets an ink dot, as in iOS Mail.
            SizedBox(
              width: 32,
              child: Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Center(
                  child: Container(
                    width: 10,
                    height: 10,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: read ? Colors.transparent : colors.primary,
                    ),
                  ),
                ),
              ),
            ),
            Expanded(
              // Read mails step back in weight and grey, not opacity, so their text
              // keeps its contrast.
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Row(
                          children: [
                            Flexible(
                              child: Text(
                                mail.from,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 16,
                                  fontWeight: read
                                      ? FontWeight.w500
                                      : FontWeight.w700,
                                  color: read ? colors.onSurfaceVariant : null,
                                ),
                              ),
                            ),
                            if (showMarks)
                              ...switch (mailKind(mail)) {
                                MailKind.important => [
                                  const SizedBox(width: 6),
                                  StatusChip('중요', colors.primary),
                                ],
                                MailKind.promo || MailKind.ad => [
                                  const SizedBox(width: 6),
                                  StatusChip('광고', colors.onSurfaceVariant),
                                ],
                                _ => const <Widget>[],
                              },
                          ],
                        ),
                      ),
                      // The badge stands for the service's name; example mails
                      // have no account, so they keep the name as text.
                      if (mail.account?.service case final service?
                          when showSource) ...[
                        Semantics(
                          label: service.label,
                          child: ExcludeSemantics(
                            child: ServiceBadge(
                              service.mark,
                              service.color,
                              size: 14,
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                      ],
                      Text(
                        showSource && mail.account == null
                            ? '${mail.source}, $when'
                            : when,
                        style: TextStyle(
                          fontSize: 13,
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    mail.subject,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15,
                      color: read ? colors.onSurfaceVariant : null,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    // Two lines show at most a few hundred characters; tidying the
                    // whole body on every rebuild made long lists stutter.
                    (mail.body.length > 300
                            ? mail.body.substring(0, 300)
                            : mail.body)
                        .replaceAll(_spaces, ' '),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A sender's automated mails folded into one row; tapping it opens them.
/// A mail inside an unfolded bundle: set in, with a line down its side.
class _Nested extends StatelessWidget {
  const _Nested({required this.nested, required this.child});

  final bool nested;
  final Widget child;

  @override
  Widget build(BuildContext context) => !nested
      ? child
      : Container(
          margin: const EdgeInsets.only(left: 16),
          decoration: BoxDecoration(
            border: Border(
              left: BorderSide(
                color: Theme.of(context).colorScheme.primary,
                width: 2,
              ),
            ),
          ),
          child: child,
        );
}

class BundleTile extends StatelessWidget {
  const BundleTile(
    this.mails, {
    super.key,
    required this.read,
    required this.open,
    required this.onTap,
  });

  final List<Mail> mails;
  final bool read;
  final bool open;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final grey = read ? colors.onSurfaceVariant : null;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(0, 10, 16, 10),
        child: Row(
          children: [
            SizedBox(
              width: 32,
              child: Center(
                child: Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: read ? Colors.transparent : colors.primary,
                  ),
                ),
              ),
            ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          bundleName(mails),
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: read
                                ? FontWeight.w500
                                : FontWeight.w700,
                            color: grey,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      StatusChip('묶음 ${mails.length}건', colors.primary),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${mails.first.subject} 외 ${mails.length - 1}건',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 15, color: grey),
                  ),
                ],
              ),
            ),
            Icon(
              open ? Icons.expand_less : Icons.expand_more,
              color: colors.onSurfaceVariant,
              semanticLabel: open ? '접기' : '펼치기',
            ),
          ],
        ),
      ),
    );
  }
}
