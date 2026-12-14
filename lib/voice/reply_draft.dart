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
    // Small models may add a list bullet: "- ", "* ", "• ", "1. ", "1) ".
    final m = RegExp(
      r'^\s*(?:[-*•]|\d+[.)])?\s*\[([^\[\]]+)\]\s*(\S.*)$',
    ).firstMatch(line);
    if (m == null) return null;
    blanks.add(Blank(m[1]!.trim(), m[2]!.trim()));
  }
  final asked = blanks.map((b) => b.label).toList();
  if (asked.toSet().length != asked.length) return null;
  if (!(asked.toSet().containsAll(labels) &&
      labels.toSet().containsAll(asked))) {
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

/// Each blank still in [text], with its brackets, once.
List<String> blanksIn(String text) =>
    {for (final m in _blank.allMatches(text)) m[0]!}.toList();

String _tight(String said) => said.replaceAll(RegExp(r'[\s.!?,]'), '');

// A number said alone, as in "1번", "두 번째", "둘째요", "일 번으로 해 줘".
const _picked = r'(번|번째|째)?(이요|요|으로|로)?(해|해요|해줘|할게|할게요|하자)?$';

/// 'neat' for 단정한 말투 (1), 'past' for 전에 보낸 메일 말투 (2), null when
/// unclear or both.
String? parseToneChoice(String said) {
  final t = _tight(said);
  final neat = RegExp('^(1|일|하나|첫)$_picked').hasMatch(t) || t.contains('단정');
  final past =
      RegExp('^(2|이|둘|두)$_picked').hasMatch(t) ||
      t.contains('전에') ||
      t.contains('보낸');
  return neat == past ? null : (neat ? 'neat' : 'past');
}

/// "몰라", "잘 모르겠어요", "나중에" said alone, giving up on a blank. Not
/// "나중에 다시 드릴게요", which can be the answer.
bool isDontKnow(String said) => RegExp(
  r'^(잘)?(몰라|모르겠)(요|어|어요|네요|습니다)?$|^나중에(요|할게|할게요)?$',
).hasMatch(_tight(said));

/// "음", "어", "으음…": a hesitation, not an answer.
bool isFiller(String said) => RegExp(
  r'^(으*음+|어+|으+|그+|에+|아+)$',
).hasMatch(said.replaceAll(RegExp(r'[\s.!?,…]'), ''));
