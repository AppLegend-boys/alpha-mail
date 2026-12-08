import 'package:flutter/foundation.dart';

import 'mail.dart';
import 'summary.dart';

/// Enough from one sender to be worth hearing about as one.
const _bundleAt = 3;

/// Automated mail only: a person's mails are never folded into a summary.
String? _key(Mail m) =>
    m.bulk &&
        !m.flagged &&
        m.sender.isNotEmpty &&
        m.account != null &&
        !m.account!.sentTo.contains(m.sender)
    ? '${m.account!.address}/${m.sender}'
    : null;

/// [mails] with each sender's automated ones, three or more, gathered where
/// its first one was; every other mail on its own.
List<List<Mail>> bundle(List<Mail> mails) {
  final groups = <String, List<Mail>>{};
  for (final m in mails) {
    if (_key(m) case final key?) (groups[key] ??= []).add(m);
  }
  return [
    for (final m in mails)
      if (groups[_key(m)] case final group? when group.length >= _bundleAt) ...[
        if (identical(group.first, m)) group,
      ] else
        [m],
  ];
}

/// Who [group] is from: the name if they share one, else the address's
/// domain (GitHub puts whoever opened the PR in the name).
String bundleName(List<Mail> group) {
  if (group.every((m) => m.from == group.first.from)) return group.first.from;
  final parts = group.first.sender.split('@').last.split('.');
  if (parts.length < 2) return group.first.from;
  final second =
      parts.length > 2 &&
      const {'co', 'or', 'go', 'ne', 'ac'}.contains(parts[parts.length - 2]);
  return parts[parts.length - (second ? 3 : 2)];
}

/// What's said before asking about [group]: how many, then Gemma's gist of
/// the titles, or the newest title without it.
Future<String> bundleSpeech(List<Mail> group) async {
  final intro = '${bundleName(group)}에서 ${group.length}건 왔어요.';
  try {
    if (await Summarizer.instance.installed) {
      final titles = [for (final m in group.take(10)) '- ${m.subject}'];
      final gist = await Summarizer.instance.complete(
        '같은 곳에서 온 메일 제목들이에요. 무슨 일인지 한국어 한두 문장으로 알려 주세요. '
        '소리 내어 읽을 글이니 목록 기호나 마크다운 없이 쓰고, 제목에 없는 내용은 '
        '지어내지 마세요.\n\n${titles.join('\n')}',
      );
      if (gist.isNotEmpty) return '$intro $gist';
    }
  } catch (e) {
    debugPrint('bundle summary failed: $e');
  }
  return '$intro 가장 최근 것은 ${group.first.subject}.';
}

final _no = RegExp(r'^\s*(아니|아뇨|됐|괜찮)|나중|다음|넘겨');
final _yes = RegExp(r'^\s*(네|응|예|어|그래|좋아)([\s,.!?]|$)|요약|읽어|해 ?줘|해 ?주');

/// The answer to "하나하나 요약해 드릴까요?"; null if it's neither.
bool? bundleAnswer(String said) => _no.hasMatch(said)
    ? false
    : _yes.hasMatch(said)
    ? true
    : null;
