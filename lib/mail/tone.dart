import '../screens/settings.dart';
import 'mail.dart';
import 'mail_account.dart';
import 'summary.dart';

const neatTone = '정중하고 단정한 존댓말, 짧은 문장';

/// Null when [note] is fit to keep: one short line with no address, link or
/// number, so nothing from a sent mail can ride along.
String? toneNoteProblem(String note) {
  if (note.trim().isEmpty) return '비었어요';
  if (note.length > 100) return '너무 길어요';
  if (note.contains('\n')) return '한 줄이 아니에요';
  if (note.contains('@')) return '메일 주소가 있어요';
  if (RegExp(r'https?://|www\.', caseSensitive: false).hasMatch(note)) {
    return '링크가 있어요';
  }
  if (RegExp(r'\p{Nd}', unicode: true).hasMatch(note)) return '숫자가 있어요';
  return null;
}

String toneFor(AppSettings s) =>
    s.replyTone == 'past' && s.replyToneNote != null ? s.replyToneNote! : neatTone;

/// At most 3 snippets, each cut to its first 300 characters.
String toneNotePrompt(List<String> sentSnippets) {
  final shown = [
    for (final s in sentSnippets.take(3))
      s.length > 300 ? s.substring(0, 300) : s,
  ];
  return '다음은 제가 보낸 메일들입니다.\n'
      '${[for (var i = 0; i < shown.length; i++) '--- 메일 ${i + 1} ---\n${shown[i]}'].join('\n')}\n\n'
      '제가 메일을 쓰는 말투를 한 줄로만 설명하고 내용·이름·숫자는 쓰지 마세요. '
      '설명만 답하세요. 말투를 알 수 없으면 \'정중한 존댓말\'이라고만 답하세요.';
}

/// [s] with 답장 말투 [choice] and the old note dropped. 'past' makes a new
/// note from the first account's sent mail, or falls back to 'neat'.
Future<AppSettings> chooseTone(
  AppSettings s,
  String choice,
  List<MailAccount> accounts,
) async {
  if (choice != 'past') return s.withTone(choice, null);
  final note = accounts.isEmpty ? null : await makeToneNote(accounts.first);
  return s.withTone(note == null ? 'neat' : 'past', note);
}

/// A one-line note on how the user writes, from their last sent mails, by
/// Gemma on the phone. Null if there are none, it fails, or the note fails
/// [toneNoteProblem]. The mails themselves are never returned.
Future<String?> makeToneNote(MailAccount account) async {
  try {
    final sent = await account.fetchRecent(limit: 3, folder: MailFolder.sent);
    final snippets = [
      for (final m in sent)
        if (m.body.trim().isNotEmpty) m.body.trim(),
    ];
    if (snippets.isEmpty) return null;
    final note = (await Summarizer.instance.complete(toneNotePrompt(snippets)))
        .trim();
    return toneNoteProblem(note) == null ? note : null;
  } catch (_) {
    return null;
  }
}
