import '../screens/settings.dart';
import 'mail.dart';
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

/// The tone line for the reply prompt; null for 선택하지 않음 (and for 내 보낸
/// 메일 말투 with no note), so the model is told none.
String? toneFor(AppSettings s) => switch (s.replyTone) {
  'neat' => neatTone,
  'past' => s.replyToneNote,
  _ => null,
};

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

/// A one-line note on how the user writes, from the [picked] sent mails (at
/// most 3 are read), by Gemma on the phone. Null if none has text, it fails,
/// or the note fails [toneNoteProblem]. The mails themselves are never
/// returned.
Future<String?> makeToneNote(List<Mail> picked) async {
  try {
    final snippets = [
      for (final m in picked)
        if (m.body.trim().isNotEmpty) m.body.trim(),
    ];
    if (snippets.isEmpty) return null;
    final note = (await Summarizer.instance.complete(
      toneNotePrompt(snippets),
    )).trim();
    return toneNoteProblem(note) == null ? note : null;
  } catch (_) {
    return null;
  }
}
