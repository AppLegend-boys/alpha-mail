import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint;

import '../mail/mail.dart';
import '../mail/search.dart';
import '../mail/summary.dart';
import 'reply_draft.dart';
import '../screens/mail_view.dart' show isPreviousCommand, isSkipCommand, tight;

/// The few words the voice home takes on its own, without asking Gemma:
/// the ones that can't wait for it, and the ones a mail going out must
/// never hang on a model's guess.
enum Quick { stop, next, previous, send, cancel, again, reply }

/// [confirming] is a spoken reply's blank being asked, the only time
/// 보내·취소·다시 count. They count only said alone, so "4시로 보내자" or
/// "보내 주신 거" stays an answer.
Quick? quickCommand(String said, {bool confirming = false}) {
  said = tight(said);
  if (_stop.hasMatch(said)) return Quick.stop;
  if (!confirming) {
    if (isSkipCommand(said)) return Quick.next;
    return isPreviousCommand(said) ? Quick.previous : null;
  }
  if (_bare('보내').hasMatch(said)) return Quick.send;
  if (_bare('취소').hasMatch(said)) return Quick.cancel;
  if (_bare('다시').hasMatch(said)) return Quick.again;
  return null;
}

/// "답장", "답장해 줘", "답장할게" said alone, while a mail is read: the mic
/// hears the mail itself, whose text often has "답장" in it.
bool isReplyCommand(String said) =>
    RegExp(r'^답장(해|해요|해줘|해줘요|할게|할게요|할래|할래요|하자)?[.!?]?$').hasMatch(tight(said));

/// A command said over the reading. The mic can't take the phone's own voice
/// out, so it comes back inside a longer sentence ("…읽던 말 다음 …").
/// Said alone it is a command as ever; inside, only a word or three that the
/// text being read doesn't contain itself, so a mail saying "다음 주" never
/// skips itself.
Quick? commandInEcho(String said, String spoken) {
  Quick? of(String s) =>
      quickCommand(s) ?? (isReplyCommand(s) ? Quick.reply : null);
  if (of(said) case final alone?) return alone;
  final words = said.trim().split(RegExp(r'\s+'));
  final read = tight(spoken);
  for (var n = 1; n <= 3; n++) {
    for (var i = 0; i + n <= words.length; i++) {
      final window = words.sublist(i, i + n).join();
      if (of(window) case final q? when !read.contains(tight(window))) {
        return q;
      }
    }
  }
  return null;
}

// Said alone, like [_bare]: the mic hears the mail read aloud, and "그만큼"
// or "그만두기로" in it must not stop the reading.
final _stop = RegExp(r'^(그만|멈춰)(해|해요|해줘|요|줘|읽어|읽어줘|읽어요)?[.!?]?$');
RegExp _bare(String word) => RegExp('^$word(요|해|해줘|줘)?[.!?]?\$');

/// What Gemma understood a sentence to ask for.
enum IntentAction { read, later, reply, stop, next, previous, search, none }

class VoiceIntent {
  const VoiceIntent({
    required this.action,
    this.mails,
    this.content,
    this.query,
  });

  final IntentAction action;

  /// The listed mails to read, by number, in Gemma's order; null reads
  /// the unread ones as they come.
  final List<int>? mails;

  /// What to say in a reply, when it came with the request.
  final String? content;

  /// What to look for, for [IntentAction.search].
  final MailQuery? query;
}

/// Gemma's answer as an intent, or null when it isn't the JSON asked for.
VoiceIntent? parseIntent(String output) {
  final start = output.indexOf('{');
  final end = output.lastIndexOf('}');
  if (start < 0 || end < start) return null;
  try {
    final json = jsonDecode(output.substring(start, end + 1));
    if (json is! Map) return null;
    final action = IntentAction.values.asNameMap()[json['action']];
    if (action == null) return null;
    if (action == IntentAction.search) {
      final query = MailQuery.fromJson(Map<String, dynamic>.from(json));
      // Nothing to ask the server: a search with no query, so the app asks
      // what to look for.
      return VoiceIntent(action: action, query: query.isEmpty ? null : query);
    }
    final mails = json['mails'];
    final content = json['content'];
    return VoiceIntent(
      action: action,
      mails: mails is List ? mails.whereType<int>().toList() : null,
      content: content is String && content.trim().isNotEmpty
          ? content.trim()
          : null,
    );
  } on FormatException {
    return null;
  }
}

/// The [listed] mails Gemma [picked], skipping numbers that aren't there.
List<Mail> pickMails(List<Mail> listed, List<int> picked) => [
  for (final i in {...picked})
    if (i >= 0 && i < listed.length) listed[i],
];

/// Gemma reads [mails] itself and picks by number, so "네이버만",
/// "오늘 온 거" or "민지 메일" need no rule each. The first [unread] are
/// unread; the rest were read in this conversation.
String intentPrompt(
  String said, {
  required List<Mail> mails,
  required int unread,
  required bool reading,
  required DateTime now,
  List<String> senders = const [],
}) {
  String day(DateTime? d) => d == null
      ? ''
      : _sameDay(d, now)
      ? '오늘'
      : _sameDay(d, now.subtract(const Duration(days: 1)))
      ? '어제'
      : '${d.month}월 ${d.day}일';
  final list = [
    for (final (i, m) in mails.indexed)
      [
        '$i. ${m.account?.service.label ?? ''}',
        m.from,
        m.subject,
        day(m.date?.toLocal()),
        if (i >= unread) '이미 읽음',
      ].join(' · '),
  ].join('\n');
  // Examples, not a "true|false" template: given one, Gemma filled every
  // key and "네이버만" came back as only today's mail.
  return '메일을 소리로 읽어 주는 앱이에요. 사용자가 한 말을 아래 예시처럼 JSON 한 줄로만 '
      '바꿔 주세요. 설명은 쓰지 마세요.\n'
      '사용자의 말은 음성인식으로 받아 적은 것이라 소리가 비슷한 다른 말로 '
      '잘못 적혀 있을 수 있어요. 예를 들어 "이거줘"는 "읽어 줘", '
      '"네이버 메 말"은 "네이버 메일"일 수 있고, "그만"은 "구만", "그 마", '
      '"다음"은 "다 음", "이전"은 "이 전"처럼 적힐 수 있으니 소리를 떠올려 뜻을 짐작하세요.\n\n'
      '예시 메일 목록:\n'
      '0. 네이버 메일 · 김민지 · 회의 일정 · 어제\n'
      '1. Gmail · 쿠팡 · 배송 안내 · 오늘\n'
      '2. 네이버 메일 · 박서준 · 견적서 · 오늘 · 이미 읽음\n'
      '예시:\n'
      '"응 읽어 줘" → {"action":"read"}\n'
      '"네이버 메일만 읽어 줘" → {"action":"read","mails":[0]}\n'
      '"지메일로 바꿔 줘" → {"action":"read","mails":[1]}\n'
      '"지메일부터 읽어 줘" → {"action":"read","mails":[1,0]}\n'
      '"오늘 온 거 읽어 줘" → {"action":"read","mails":[1]}\n'
      '"처음부터 다시" → {"action":"read","mails":[0,1,2]}\n'
      '"박서준 메일 읽어 줘" → {"action":"read","mails":[2]}\n'
      '"아웃룩 메일 읽어 줘" → {"action":"read","mails":[]}\n'
      '"김민지가 보낸 메일만 볼 수 있어?" → {"action":"search","from":"김민지"}\n'
      '"한 달 전쯤에 김민지한테 온 메일 찾아줘" → '
      '{"action":"search","from":"김민지","aroundDaysAgo":30}\n'
      '"견적서 관련된 메일 찾아줘" → '
      '{"action":"search","keywords":["견적서","견적"]}\n'
      '"지난주에 온 거" → {"action":"search","newerThanDays":7}\n'
      '"나중에 할게" → {"action":"later"}\n'
      '"그만" → {"action":"stop"}\n'
      '"다음 메일" → {"action":"next"}\n'
      '"이전 메일" → {"action":"previous"}\n'
      '"답장해 줘" → {"action":"reply"}\n'
      '"괜찮다고 보내자" → {"action":"reply","content":"괜찮다"}\n'
      '"내일 보내겠다고 답장해 줘" → {"action":"reply","content":"내일 보내겠다"}\n'
      '메일을 찾아 달라는 말은 search로, 날짜는 며칠 전인지로만 쓰고 계산하지 마세요.\n'
      '앱에게 하는 말이 아니면(다른 사람과의 대화, 앱이 읽어 준 메일 문장) '
      '→ {"action":"none"}\n'
      '이미 읽은 메일은 사용자가 처음부터, 다시, 또는 그 메일을 콕 집어 말할 때만 고르세요.\n\n'
      '${senders.isEmpty ? '' : '아는 보낸 사람: ${senders.join(', ')}\n'
                '보낸 사람 이름은 이 중 가장 비슷한 것으로, 없으면 들은 그대로 쓰세요.\n'}'
      '지금 메일 목록:\n$list\n'
      '지금 상태: ${reading ? '메일을 읽어 주는 중' : '읽어 드릴지 묻는 중'}\n'
      '사용자: "$said" →';
}

bool _sameDay(DateTime a, DateTime b) =>
    a.year == b.year && a.month == b.month && a.day == b.day;

/// Asks Gemma for a business reply to [mail] from what the user [said], in
/// [tone] (none if null), with a `[blank]` and a question for each fact not
/// said. It starts with the line [greeting] and ends with [closing] ('' for
/// none), each on a line of its own; no signature goes in.
String replyPrompt(
  Mail mail,
  String said, {
  String? tone,
  String greeting = '안녕하세요.',
  String closing = '감사합니다.',
}) {
  final text = mail.body.replaceAll(RegExp(r'(https?://|www\.)\S+'), '');
  final body = text.length > 1500 ? '${text.substring(0, 1500)}…' : text;
  final ask = '사용자가 답장으로 하고 싶은 말: $said\n';
  final end = closing.isEmpty ? '' : '\n$closing';
  final finish = closing.isEmpty
      ? '마무리 인사 줄은 쓰지 마세요'
      : '마지막 줄은 "$closing"로 쓰세요';
  return '받은 메일에 보낼 답장 본문을 한국어로 써 주세요. '
      '${tone == null ? '' : '말투: $tone. '}'
      '비즈니스 답장으로, 첫 줄은 "$greeting" 그대로 쓰고, 그다음 줄부터 '
      '본문을 쓰고, $finish. '
      '사용자가 한 말을 정중한 문장으로 풀어서 쓰세요. 말 끝의 "~라고 보내", '
      '"~다고 답장해"는 보내 달라는 지시라서 본문에 넣지 말고, 그 앞의 내용만 쓰세요. '
      '사용자가 말하지 않은 사실(시간, 날짜, 숫자 등)은 지어내지 말고 '
      '[시간]처럼 대괄호 한 덩어리 빈칸으로 두세요. '
      '서명은 쓰지 마세요. 보내는 사람의 이름은 첫 줄에만 쓰세요. '
      '사용자의 말이 받은 메일의 제안이나 요청에 대한 답일 때만 그것을 되받아 쓰세요. '
      '마크다운, 제목, 따옴표, 설명은 쓰지 마세요.\n'
      '출력 형식: 본문, 그다음 줄에 ===만 쓰고, 빈칸마다 한 줄씩 '
      '"[라벨] 질문"을 쓰세요. 빈칸이 없으면 ===와 질문은 쓰지 마세요.\n'
      '예 1) 사용자: "내일 보낼게요"\n'
      '$greeting\n내일 [시간]까지 보내 드리겠습니다.$end\n===\n'
      '[시간] 몇 시까지라고 할까요?\n'
      '예 2) 사용자: "확인했어요"\n'
      '$greeting\n보내 주신 메일 잘 확인했습니다.$end\n'
      '예 3) 사용자: "했다고 보내" (받은 메일: 견적서 요청)\n'
      '$greeting\n말씀하신 견적서 건은 완료했습니다.$end\n\n'
      '$ask\n'
      '받은 메일\n보낸 사람: ${mail.from}\n제목: ${mail.subject}\n\n$body';
}

/// "Re: " once, like every mail app.
String replySubject(String subject) =>
    subject.toLowerCase().startsWith('re:') ? subject : 'Re: $subject';

/// What Gemma makes of [said] where no mail list is needed: while a mail is
/// being read ([reading]) or when asked whether to read. Null when it isn't
/// installed, fails, or gives no action.
Future<IntentAction?> judgeSaid(String said, {required bool reading}) async {
  try {
    if (!await Summarizer.instance.installed) return null;
    final out = await Summarizer.instance.complete(
      intentPrompt(
        said,
        mails: const [],
        unread: 0,
        reading: reading,
        now: DateTime.now(),
      ),
    );
    return parseIntent(out)?.action;
  } catch (e) {
    debugPrint('Gemma could not judge "$said": $e');
    return null;
  }
}

/// Why [draft] can't be used, or null. Unparsed output (raw `===` and
/// question lines) is never shown or read aloud.
String? replyDraftProblem(ReplyDraft? draft) {
  if (draft == null) return '형식이 맞지 않음';
  if (draftProblem(draft.text) case final problem?) return problem;
  // "[ 시간 ]" parses as 시간, which fillBlank would never find.
  if (draft.blanks.any((b) => !draft.text.contains('[${b.label}]'))) {
    return '빈칸 이름이 본문과 다름';
  }
  return null;
}

/// Why a reply draft from Gemma must not be read back (for the log), or null
/// when it is fine.
String? draftProblem(String text) {
  final t = text.trim();
  if (t.length < 2) return '너무 짧음';
  if (t.length > 600) return '너무 김';
  if ('"\'“‘`'.contains(t[0])) return '따옴표로 시작';
  if (t.contains(RegExp(r'\*\*|`|^#', multiLine: true))) return '마크다운';
  if (RegExp(r'^(초안|답장)\s*:').hasMatch(t)) return '머리말';
  // Addresses and links are Latin by nature; they don't make a draft foreign.
  final words = t
      .replaceAll(RegExp(r'\[[^\[\]\n]+\]'), '')
      .replaceAll(RegExp(r'\S+@\S+\.[A-Za-z]+|https?://\S+'), '');
  final ko = RegExp(r'[가-힣]').allMatches(words).length;
  final en = RegExp(r'[A-Za-z]').allMatches(words).length;
  if (ko == 0 || ko * 2 < ko + en) return '한글이 아님';
  return null;
}
