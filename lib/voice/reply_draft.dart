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

bool hasBlank(String text) => _blank.hasMatch(text);

/// True while any of [blanks] (each with its brackets) is still in [body].
bool openBlank(String body, List<String> blanks) => blanks.any(body.contains);

/// Gemma's "body, a `===` line, then `[label] question` lines". Null when the
/// blanks and the questions don't match one to one.
ReplyDraft? parseReplyDraft(String raw) {
  final parts = raw.split(RegExp(r'^===[ \t]*$', multiLine: true));
  if (parts.length > 2) return null;
  final text = parts[0].trim();
  if (text.isEmpty) return null;
  final labels = [for (final m in _blank.allMatches(text)) m[1]!.trim()];
  if (labels.toSet().length != labels.length) return null;
  final blanks = <Blank>[];
  for (final line in (parts.length == 2 ? parts[1] : '').split('\n')) {
    if (line.trim().isEmpty) continue;
    final m = RegExp(r'^\s*\[([^\[\]]+)\]\s*(\S.*)$').firstMatch(line);
    if (m == null) return null;
    blanks.add(Blank(m[1]!.trim(), m[2]!.trim()));
  }
  final asked = blanks.map((b) => b.label).toList();
  if (asked.toSet().length != asked.length) return null;
  if (!(asked.toSet().containsAll(labels) && labels.toSet().containsAll(asked))) {
    return null;
  }
  return ReplyDraft(text: text, blanks: blanks);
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
