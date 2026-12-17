// The user's own info turned into a call name and a signature. Pure text, no UI.

import '../screens/settings.dart';
import 'mail.dart';

/// The name to call the user by: the last two syllables of a 3-4 syllable
/// Korean name (박건우 -> 건우), else the name as typed.
String callName(String fullName) {
  final compact = fullName.replaceAll(RegExp(r'\s'), '');
  if (RegExp(r'^[가-힣]{3,4}$').hasMatch(compact)) {
    return compact.substring(compact.length - 2);
  }
  return fullName.trim();
}

/// A reply's first line: "안녕하세요. 경영지원팀 박건우입니다.", or just
/// "안녕하세요." without a name.
String replyGreeting(AppSettings s) {
  final who = [
    s.affiliation.trim(),
    s.fullName.trim(),
  ].where((p) => p.isNotEmpty).join(' ');
  return s.fullName.trim().isEmpty ? '안녕하세요.' : '안녕하세요. $who입니다.';
}

/// 마무리 인사; '' for none. Unknown values fall back to the default.
String closingPhrase(String closing) => switch (closing) {
  'wish' => '좋은 하루 보내세요.',
  'none' => '',
  _ => '감사합니다.',
};

/// 서명 끝말; '' for none.
String signOffWord(String signOff) => switch (signOff) {
  'ollim' => '올림',
  'none' => '',
  _ => '드림',
};

/// Name (+ 끝말), then 소속, then 연락처 only if [phoneInSignature]. '' without a name.
String buildSignature({
  required String fullName,
  String affiliation = '',
  String phone = '',
  bool phoneInSignature = false,
  String signOff = 'deurim',
}) {
  final name = fullName.trim();
  if (name.isEmpty) return '';
  final word = signOffWord(signOff);
  return [
    word.isEmpty ? name : '$name $word',
    affiliation.trim(),
    if (phoneInSignature) phone.trim(),
  ].where((l) => l.isNotEmpty).join('\n');
}

/// [body] followed by a blank line and [signature]; once only.
String withSignature(String body, String signature) {
  if (signature.isEmpty) return body;
  final trimmed = body.trimRight();
  if (trimmed.endsWith(signature)) return trimmed;
  return '$trimmed\n\n$signature';
}

/// [text] without a trailing [signature] and the blank line before it;
/// unchanged when it doesn't end with it.
String stripSignature(String text, String signature) {
  final trimmed = text.trimRight();
  if (signature.isEmpty || !trimmed.endsWith(signature)) return text;
  return trimmed.substring(0, trimmed.length - signature.length).trimRight();
}

/// Dictated [heard] added to [text], the body as it was before dictating.
/// Above [signature] when [text] ends with it; else after everything, with
/// no signature added (the user edited or removed it).
String addDictation(String text, String heard, String signature) {
  final body = stripSignature(text, signature);
  final joined = '${body.trim()} $heard'.trim();
  if (body == text || joined.isEmpty) return joined;
  return withSignature(joined, signature);
}

/// Who a mail goes to, read before 보낼게요: the sender's name when
/// answering their inbox mail at their own address (not a Reply-To, not
/// changed), else the address with 골뱅이, so `speakable` doesn't turn it
/// into "이메일 주소".
String recipientForSpeech(String address, {Mail? answering}) {
  final m = answering;
  final n =
      m != null &&
          m.folder != MailFolder.sent &&
          m.repliesToSender &&
          m.address.toLowerCase() == address.toLowerCase()
      ? m.from.trim()
      : '';
  if (n.isNotEmpty && !n.contains('@')) return n;
  // A long generated ID (reply+AO2YXB…@reply.github.com) means nothing
  // read aloud; the place it goes does. A long name people chose
  // (kim.minji.marketing.team) is still read whole.
  final at = address.indexOf('@');
  if (at > 20 && _generated(address.substring(0, at))) {
    return '${address.substring(at + 1)} 주소';
  }
  return address.replaceFirst('@', ' 골뱅이 ');
}

/// A tag (+…), or one unbroken run of 16 or more characters.
bool _generated(String local) =>
    local.contains('+') ||
    local.split(RegExp(r'[._-]')).any((w) => w.length >= 16);

/// Said before a spoken reply when it goes somewhere other than the
/// sender (a Reply-To, like GitHub's, which posts it on the issue); '' when
/// it goes to the sender.
String replyElsewhereWarning(String address, Mail? answering) {
  final m = answering;
  if (m == null ||
      m.senderAddress.isEmpty ||
      address.toLowerCase() == m.senderAddress.toLowerCase()) {
    return '';
  }
  final who = m.from.trim().isEmpty ? '보낸 사람이' : '${m.from.trim()} 님이';
  return '주의하세요. 이 답장은 $who 아니라 '
      '${recipientForSpeech(address)}로 가요. ';
}

/// The user's signature from [s]; '' without a name.
String signatureOf(AppSettings s) => buildSignature(
  fullName: s.fullName,
  affiliation: s.affiliation,
  phone: s.phone,
  phoneInSignature: s.phoneInSignature,
  signOff: s.signOff,
);
