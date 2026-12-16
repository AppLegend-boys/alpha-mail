import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'mail_account.dart';

class Mail {
  const Mail(
    this.from,
    this.subject,
    this.body,
    this.length,
    this.draft, {
    this.html,
    this.source = '예시 메일',
    this.date,
    this.account,
    this.uid,
    this.seen = false,
    this.address = '',
    this.senderAddress = '',
    this.messageId,
    this.partial = false,
    this.folder = MailFolder.all,
    this.sender = '',
    this.flagged = false,
    this.bulk = false,
  });

  Mail withDraft(String draft) => Mail(
    from,
    subject,
    body,
    length,
    draft,
    html: html,
    source: source,
    date: date,
    account: account,
    uid: uid,
    seen: seen,
    address: address,
    senderAddress: senderAddress,
    messageId: messageId,
    partial: partial,
    folder: folder,
    sender: sender,
    flagged: flagged,
    bulk: bulk,
  );

  /// Fetched without its attachments for the list: [body] is only the text
  /// part and [html] is missing. [MailAccount.fetchWhole] gets the rest.
  final bool partial;

  /// Mailbox it's in, to fetch it again from.
  final MailFolder folder;

  /// Message-ID header, so a reply threads under this mail.
  final String? messageId;
  final String from;

  /// Where a reply goes: the reply-to or sender address (the recipient's
  /// for sent mail); empty for the example mails.
  final String address;

  /// The From address, which [address] differs from when a Reply-To is set.
  final String senderAddress;

  /// A spoken reply is sent without the chance to check the recipient, so it
  /// only goes to the sender.
  bool get repliesToSender =>
      address.toLowerCase() == senderAddress.toLowerCase();
  final String subject;
  final String body;

  /// How long reading it aloud takes, shown beside the waveform.
  final String length;
  final String draft;

  /// Original HTML body, shown as sent so its images and layout survive;
  /// [body] stays the plain text to read aloud.
  final String? html;

  /// Mail service it came from, e.g. 네이버 메일.
  final String source;
  final DateTime? date;

  /// Where to mark it read; null for the example mails.
  final MailAccount? account;
  final int? uid;

  /// Already read when fetched, or sent by the user.
  final bool seen;

  /// From address in lower case; [address] may be the reply-to.
  final String sender;

  /// Starred (\\Flagged).
  final bool flagged;

  /// Mass mail: it has a List-Unsubscribe header.
  final bool bulk;
}

/// Declared in the order mail is read aloud. [promo] is advertising only by
/// the model's judgement, so it is still read, last; [ad] carries the legal
/// mark and is never read.
enum MailKind { important, normal, bulk, promo, ad }

/// Tells the same mail apart after a refresh: account and inbox UID.
String mailKey(Mail mail) => '${mail.account?.address}/${mail.uid}';

/// Important wins, so an ad mark never hides mail from someone the user
/// writes to.
MailKind mailKind(Mail mail) {
  // UIDs are per mailbox, so the inbox's mean nothing in sent or trash.
  final inInbox =
      mail.folder != MailFolder.sent && mail.folder != MailFolder.trash;
  bool judged(Set<int>? uids) => inInbox && (uids?.contains(mail.uid) ?? false);
  if (mail.flagged ||
      judged(mail.account?.aiImportant) ||
      (mail.account?.sentTo.contains(mail.sender) ?? false)) {
    return MailKind.important;
  }
  // The mark Korean law requires on advertising mail.
  if (mail.subject.trimLeft().startsWith(RegExp(r'\(광고\)|\[광고\]'))) {
    return MailKind.ad;
  }
  if (judged(mail.account?.aiAds)) return MailKind.promo;
  return mail.bulk ? MailKind.bulk : MailKind.normal;
}

/// [newestFirst] in the order to read aloud, without ads.
List<Mail> readOrder(List<Mail> newestFirst) => [
  for (final kind in MailKind.values)
    if (kind != MailKind.ad) ...newestFirst.where((m) => mailKind(m) == kind),
];

/// Marks [mail] read on its server, then tells [onRead]. Best effort: a
/// failure just leaves it unread.
void markRead(Mail mail, void Function(Mail)? onRead) {
  if (mail case Mail(:final account?, :final uid?, seen: false)) {
    account
        .markSeen(uid)
        .then(
          (_) => onRead?.call(mail),
          onError: (Object e) {
            debugPrint('mark read failed: $e');
          },
        );
  }
}

/// [markRead] for mails of one account, as a bundle is.
void markAllRead(List<Mail> mails, void Function(Mail)? onRead) {
  final unread = [
    for (final m in mails)
      if (!m.seen && m.uid != null) m,
  ];
  final account = unread.firstOrNull?.account;
  if (account == null) return;
  account
      .markSeenAll([for (final m in unread) m.uid!])
      .then(
        (_) {
          for (final m in unread) {
            onRead?.call(m);
          }
        },
        onError: (Object e) {
          debugPrint('mark read failed: $e');
        },
      );
}

const mockMails = [
  Mail(
    '프로젝트 운영팀',
    '오늘 일정 안내',
    '오늘 오후 3시 기획 회의가\n4층 회의실에서 열립니다.\n자료를 미리 확인해 주세요.',
    '0:18',
    '안녕하세요,\n메일 확인했습니다.\n오늘 오후 회의에\n참석하겠습니다.\n감사합니다.',
  ),
  Mail(
    '김서연 매니저',
    '견적서 회신 부탁드립니다',
    '지난주 요청하신 견적서를 첨부합니다.\n금요일까지 검토 후\n회신 부탁드립니다.',
    '0:14',
    '안녕하세요,\n견적서 잘 받았습니다.\n금요일까지 검토 후\n회신드리겠습니다.',
  ),
  Mail(
    '네이버페이',
    '결제 완료 안내',
    '주문하신 상품의 결제가\n정상적으로 완료되었습니다.',
    '0:09',
    '확인했습니다.\n감사합니다.',
  ),
];

/// Mail lists in the menu, each across every linked account.
enum MailFolder {
  all('전체 메일'),
  unread('안 읽은 메일'),
  sent('보낸 메일'),
  starred('즐겨찾기'),
  trash('휴지통');

  const MailFolder(this.label);
  final String label;
}
