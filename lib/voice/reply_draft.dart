/// A blank in a reply draft, written `[label]` in the text, and the question
/// that asks for its value.
class Blank {
  const Blank(this.label, this.question);
  final String label;
  final String question;

  @override
  bool operator ==(Object other) =>
      other is Blank && other.label == label && other.question == question;

  @override
  int get hashCode => Object.hash(label, question);
}

class ReplyDraft {
  const ReplyDraft({required this.text, required this.blanks});
  final String text;
  final List<Blank> blanks;
}

final _blank = RegExp(r'\[([^\[\]\n]+)\]');

/// True while any of [blanks] (each with its brackets) is still in [body].
bool openBlank(String body, List<String> blanks) => blanks.any(body.contains);

/// A line that is a question for a blank: `[label] question`, maybe with a
/// list bullet ("- ", "* ", "• ", "1. ", "1) ") a small model adds.
final _question = RegExp(r'^\s*(?:[-*•]|\d+[.)])?\s*\[([^\[\]]+)\]\s*(\S.*)$');

/// Gemma's "body, a `===` line, then `[label] question` lines", read
/// leniently since a small model often slips: each `[label]` in the body is
/// one blank, whatever the number of times it appears; a blank with no
/// question gets a plain one; questions for labels not in the body, lines
/// that aren't questions, and anything after a second `===` are dropped.
/// Null only when there is no body, or the questions were written into it
/// without a `===`.
ReplyDraft? parseReplyDraft(String raw) {
  final parts = raw.split(RegExp(r'^===[ \t]*$', multiLine: true));
  final text = parts[0].trim();
  if (text.isEmpty) return null;
  // No separator, yet question lines in the body: they would be sent.
  final asks = RegExp(
    r'^\s*(?:[-*•]|\d+[.)])?\s*\[[^\[\]]+\]\s+\S.*[?？]\s*$',
    multiLine: true,
  );
  if (parts.length == 1 && asks.hasMatch(text)) return null;
  final asked = <String, String>{};
  for (final line in (parts.length >= 2 ? parts[1] : '').split('\n')) {
    final m = _question.firstMatch(line);
    if (m != null) asked.putIfAbsent(m[1]!.trim(), () => m[2]!.trim());
  }
  final labels = <String>{
    for (final m in _blank.allMatches(text)) m[1]!.trim(),
  };
  return ReplyDraft(
    text: text,
    blanks: [
      for (final label in labels)
        Blank(label, asked[label] ?? '$label에 넣을 내용을 말씀해 주세요.'),
    ],
  );
}

/// A spoken answer as it goes into the text: no polite ending, no stops, no
/// brackets that would look like another blank.
String cleanAnswer(String said) => said
    .replaceAll(RegExp(r'[\[\]]'), '')
    .trim()
    .replaceFirst(RegExp(r'[.!?,。\s]+$'), '')
    .replaceFirst(RegExp(r'(이에요|예요|입니다|이요|요)$'), '')
    .trim();

/// Puts [answer] where `[label]` stands.
String fillBlank(String text, String label, String answer) {
  final value = cleanAnswer(answer);
  // "세 시까지" into "[시간]까지" must not say 까지 twice.
  final tail = value.endsWith('까지') ? '까지' : null;
  final key = '[$label]';
  return tail == null
      ? text.replaceAll(key, value)
      : text.replaceAll('$key$tail', value).replaceAll(key, value);
}

/// Each blank still in [text], with its brackets, once.
List<String> blanksIn(String text) =>
    {for (final m in _blank.allMatches(text)) m[0]!}.toList();

String _tight(String said) => said.replaceAll(RegExp(r'[\s.!?,]'), '');

/// "몰라", "잘 모르겠어요", "나중에" said alone, giving up on a blank. Not
/// "나중에 다시 드릴게요", which can be the answer.
bool isDontKnow(String said) => RegExp(
  r'^(잘)?(몰라|모르겠)(요|어|어요|네요|습니다)?$|^나중에(요|할게|할게요)?$',
).hasMatch(_tight(said));

/// "음", "어", "으음…": a hesitation, not an answer.
bool isFiller(String said) => RegExp(
  r'^(으*음+|어+|으+|그+|에+|아+)$',
).hasMatch(said.replaceAll(RegExp(r'[\s.!?,…]'), ''));
