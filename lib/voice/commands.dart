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

/// The answer to "휴지통으로 옮길까요?": true only for a plain yes or
/// "삭제해/지워" said alone, false for a no, null for anything else. Fixed
/// words, never Gemma: a guess must not throw mail away.
bool? deleteAnswer(String said) {
  final t = tight(said);
  if (RegExp(
    r'^(네|응|예|어|그래|좋아|옮겨|삭제|지워|버려)(요|해|해요|해줘|줘|줘요|주세요)?[.!?]?$',
  ).hasMatch(t)) {
    return true;
  }
  if (RegExp(r'^(아니|아니요|아뇨|아니야|취소|하지마|됐어|그만)').hasMatch(t)) return false;
  return null;
}

/// Whether [said] is mostly the app's own reading coming back through the
/// mic: a long fragment (commands are short) whose words of two or more
/// letters are half or more in [spoken]. One-letter words (다, 줘, 거) are
/// in almost any Korean text, so they don't count. Not worth asking Gemma,
/// which would only hold up the model and might find a command in it.
bool isEcho(String said, String spoken) {
  if (tight(said).length < 10) return false;
  final words = [
    for (final w in said.trim().split(RegExp(r'\s+')))
      if (tight(w).length >= 2) tight(w),
  ];
  if (words.isEmpty) return false;
  final read = tight(spoken);
  return words.where(read.contains).length * 2 >= words.length;
}

// Said alone, like [_bare]: the mic hears the mail read aloud, and "그만큼"
// or "그만두기로" in it must not stop the reading.
final _stop = RegExp(r'^(그만|멈춰)(해|해요|해줘|요|줘|읽어|읽어줘|읽어요)?[.!?]?$');
RegExp _bare(String word) => RegExp('^$word(요|해|해줘|줘)?[.!?]?\$');

/// What Gemma understood a sentence to ask for.
enum IntentAction {
  read,
  later,
  reply,
  stop,
  next,
  previous,
  search,

  /// The mail being read, again from the top.
  repeat,

  /// How many unread mails there are.
  howMany,

  /// The mail being read, its whole body instead of the summary.
  whole,

  /// Reading speed, a step down or up.
  slower,
  faster,

  /// The mail being read, to the trash once the user says yes.
  delete,
  none,
}

class VoiceIntent {
  const VoiceIntent({
    required this.action,
    this.mails,
    this.content,
    this.query,
    this.count,
    this.read = false,
    this.important = false,
  });

  final IntentAction action;

  /// The listed mails to read, by number, in Gemma's order; null reads
  /// the unread ones as they come.
  final List<int>? mails;

  /// What to say in a reply, when it came with the request.
  final String? content;

  /// What to look for, for [IntentAction.search].
  final MailQuery? query;

  /// "2건만 읽어 줘": read no more than this many.
  final int? count;

  /// A search asked to be read, not only found: "노션에서 온 거 읽어 줘".
  final bool read;

  /// "중요한 거 읽어 줘": the important mail, read or not, which the app
  /// picks itself rather than Gemma by number.
  final bool important;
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
    final count = json['count'];
    final n = count is int && count > 0 && count <= 50 ? count : null;
    if (action == IntentAction.search) {
      final query = MailQuery.fromJson(Map<String, dynamic>.from(json));
      // Nothing to ask the server: a search with no query, so the app asks
      // what to look for.
      return VoiceIntent(
        action: action,
        query: query.isEmpty ? null : query,
        count: n,
        read: json['read'] == true,
      );
    }
    final mails = json['mails'];
    final content = json['content'];
    return VoiceIntent(
      action: action,
      count: n,
      important: json['important'] == true,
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
        ...switch (mailKind(m)) {
          MailKind.important => ['중요'],
          MailKind.promo || MailKind.ad => ['광고'],
          _ => <String>[],
        },
        if (i >= unread) '이미 읽음',
      ].join(' · '),
  ].join('\n');
  // Examples, not a "true|false" template: given one, Gemma filled every
  // key and "네이버만" came back as only today's mail.
  return '메일을 소리로 읽어 주는 앱이에요. 사용자가 한 말을 아래 예시처럼 JSON 한 줄로만 '
      '바꿔 주세요. 설명은 쓰지 마세요.\n'
      '사용자의 말은 음성인식으로 받아 적은 것이라 소리가 비슷한 다른 말로 '
      '잘못 적혀 있을 수 있어요. 예를 들어 "이거줘"는 "읽어 줘", '
      '"네이버 메 말"은 "네이버 메일"일 수 있고, "메일"은 "매일"로 자주 적혀요'
      '("노션 매일 읽어 줘"는 "노션 메일 읽어 줘"). "그만"은 "구만", "그 마", '
      '"다음"은 "다 음", "이전"은 "이 전"처럼 적힐 수 있으니 소리를 떠올려 뜻을 짐작하세요.\n\n'
      '예시 메일 목록:\n'
      '0. 네이버 메일 · 김민지 · 회의 일정 · 어제 · 중요\n'
      '1. Gmail · 쿠팡 · 배송 안내 · 오늘 · 광고\n'
      '2. 네이버 메일 · 박서준 · 견적서 · 오늘 · 이미 읽음\n'
      '예시:\n'
      '"응 읽어 줘" → {"action":"read"}\n'
      '"네이버 메일만 읽어 줘" → {"action":"read","mails":[0]}\n'
      '"지메일로 바꿔 줘" → {"action":"read","mails":[1]}\n'
      '"지메일부터 읽어 줘" → {"action":"read","mails":[1,0]}\n'
      '"오늘 온 거 읽어 줘" → {"action":"read","mails":[1]}\n'
      '"처음부터 다시" → {"action":"read","mails":[0,1,2]}\n'
      '"2건만 읽어 줘" → {"action":"read","count":2}\n'
      '"중요한 것만 읽어 줘", "중요한 거 읽어 줘" → {"action":"read","important":true}\n'
      '"중요한 거 2개만" → {"action":"read","important":true,"count":2}\n'
      '"광고 빼고 읽어 줘" → {"action":"read","mails":[0]}\n'
      '"안 읽은 메일 몇 개야?" → {"action":"howMany"}\n'
      '"두 번째 거 읽어 줘" → {"action":"read","mails":[1]}\n'
      '"마지막 거 읽어 줘" → {"action":"read","mails":[2]}\n'
      '"좀 천천히 읽어 줘", "너무 빨라" → {"action":"slower"}\n'
      '"빨리 읽어 줘", "너무 느려" → {"action":"faster"}\n'
      '"박서준 메일 읽어 줘" → {"action":"read","mails":[2]}\n'
      '"최근 스타벅스에서 온 메일 읽어 줘"(목록에 스타벅스가 없음) → '
      '{"action":"search","from":"Starbucks","read":true}\n'
      '"노션에서 온 거 최근 거만 읽어 줘"(목록에 노션이 없음) → '
      '{"action":"search","from":"Notion","read":true,"count":1}\n'
      '"아웃룩 메일 읽어 줘" → {"action":"read","mails":[]}\n'
      '"김민지가 보낸 메일만 볼 수 있어?" → {"action":"search","from":"김민지"}\n'
      '"한 달 전쯤에 김민지한테 온 메일 찾아줘" → '
      '{"action":"search","from":"김민지","aroundDaysAgo":30}\n'
      '"스타벅스에서 온 거 있나?" → {"action":"search","from":"Starbucks"}\n'
      '"견적서 관련된 메일 찾아줘" → '
      '{"action":"search","keywords":["견적서","견적"]}\n'
      '"지난주에 온 거" → {"action":"search","newerThanDays":7}\n'
      '"나중에 할게" → {"action":"later"}\n'
      '"그만" → {"action":"stop"}\n'
      '"다음 메일" → {"action":"next"}\n'
      '"이전 메일" → {"action":"previous"}\n'
      '메일을 읽어 주는 중에 "다시 읽어 줘", "방금 거 다시" → {"action":"repeat"}\n'
      '메일을 읽어 주는 중에 "전체 다 읽어 줘", "본문 읽어 줘", "요약 말고" → {"action":"whole"}\n'
      '"이 메일 지워 줘", "삭제해 줘", "휴지통에 버려" → {"action":"delete"}\n'
      '"답장해 줘" → {"action":"reply"}\n'
      '"괜찮다고 보내자" → {"action":"reply","content":"괜찮다"}\n'
      '"내일 보내겠다고 답장해 줘" → {"action":"reply","content":"내일 보내겠다"}\n'
      '메일을 찾아 달라는 말은 search로, 날짜는 며칠 전인지로만 쓰고 계산하지 마세요.\n'
      '"○○에서 온", "○○가 보낸", "○○ 메일"의 ○○는 from에 쓰고, keywords에는 제목이나 내용에 '
      '들어간 말만 쓰세요. 회사·서비스 이름은 메일에 영어로 적히는 일이 많으니 영어 이름을 알면 '
      '영어로 쓰세요(노션→Notion, 스타벅스→Starbucks, 쿠팡→Coupang).\n'
      '찾아서 읽어 달라는 말이면 "read":true를, 개수를 말하면 "count"를 붙이세요. '
      '"최근 거", "최근 거만"은 가장 최근 1건이에요.\n'
      '읽어 달라는 보낸 사람이나 내용이 지금 메일 목록에 없으면 다른 메일을 고르지 말고 search로 하세요.\n'
      '앱에게 하는 말이 아니면(다른 사람과의 대화, 앱이 읽어 준 메일 문장) '
      '→ {"action":"none"}\n'
      '이미 읽은 메일은 사용자가 처음부터, 다시, 또는 그 메일을 콕 집어 말할 때만 고르세요.\n\n'
      // No list of known senders to match names to: the small model
      // swapped a name not in it for one that was (노신용 → 송윤서).
      '사람 이름은 들은 그대로 쓰고 다른 이름으로 바꾸지 마세요.\n'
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
Future<VoiceIntent?> judgeSaid(String said, {required bool reading}) async {
  try {
    if (!await Summarizer.instance.installed) return null;
    final clock = Stopwatch()..start();
    final out = await Summarizer.instance.complete(
      intentPrompt(
        said,
        mails: const [],
        unread: 0,
        reading: reading,
        now: DateTime.now(),
      ),
    );
    final intent = parseIntent(out);
    debugPrint('judge: ${intent?.action.name} ${clock.elapsedMilliseconds}ms');
    return intent;
  } catch (e) {
    debugPrint('Gemma could not judge a sentence: $e');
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
