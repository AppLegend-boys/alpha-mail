import 'package:flutter/foundation.dart';

import '../screens/mail_view.dart' show isSkipCommand;
import 'mail.dart';
import 'summary.dart';

/// Enough from one sender to be worth hearing about as one.
const _bundleAt = 3;

/// Automated mail only, and none that's important: a skipped bundle is
/// marked read unheard.
String? _key(Mail m) =>
    m.bulk &&
        m.sender.isNotEmpty &&
        m.account != null &&
        mailKind(m) != MailKind.important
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

// Whole replies, so neither chatter nor the app's own question answers.
final _asked = RegExp(
  r'^\s*((네|응|예|어|그래|아니)(요)?[\s,.!]*)?((그냥|하나씩|하나하나)\s*)*'
  r'(요약해|읽어|해)\s*(줘|주세요|줘요)\s*[.!?]*\s*$',
);
final _bare = RegExp(r'^\s*(네|응|예|어|그래|좋아)(요)?\s*[.!?]*\s*$');
final _no = RegExp(r'^\s*(아니(요|오)?|아뇨|됐어(요)?|괜찮아(요)?|나중에)([\s,.!?]|$)');

/// What Gemma makes of an answer [bundleAnswer] couldn't place ("하나하나
/// 읽지 마"); null without the model, or when it can't tell either.
Future<bool?> judgeBundleAnswer(String said) async {
  try {
    if (!await Summarizer.instance.installed) return null;
    final out = await Summarizer.instance.complete(
      '앱이 "같은 곳에서 온 메일들을 하나하나 요약해 드릴까요?"라고 물었고 사용자가 '
      '"$said"라고 답했어요. 음성인식이라 글자가 틀릴 수 있어요. 요약해 달라는 뜻이면 '
      'yes, 하지 말라는 뜻이면 no, 둘 다 아니면 none 한 단어로만 답하세요.',
    );
    return switch (out.trim().toLowerCase()) {
      final a when a.startsWith('yes') => true,
      final a when a.startsWith('no') && !a.startsWith('none') => false,
      _ => null,
    };
  } catch (e) {
    debugPrint('Gemma could not judge the bundle answer "$said": $e');
    return null;
  }
}

/// The answer to "하나하나 요약해 드릴까요?"; null if it's neither. Fixed
/// words, not Gemma: "no" marks mail read, which can't be undone.
bool? bundleAnswer(String said) => _asked.hasMatch(said) || _bare.hasMatch(said)
    ? true
    : _no.hasMatch(said) || isSkipCommand(said)
    ? false
    : null;
