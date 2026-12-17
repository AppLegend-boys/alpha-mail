import 'dart:async';
import 'dart:collection';
import 'dart:isolate';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

import 'read_model.dart';

/// Runs Supertonic on its own isolate so voicing a sentence never freezes
/// the UI. Each request writes one WAV file there; the reply is how long it
/// plays, zero when it holds no sound.
class _TtsWorker {
  _TtsWorker._(this._inbox, this._outbox, this._waiting, this._died);

  final ReceivePort _inbox;
  final SendPort _outbox;
  final Queue<Completer<Duration>> _waiting;

  /// Completes once the isolate has crashed or exited.
  final Completer<void> _died;

  static Future<_TtsWorker> spawn(sherpa.OfflineTtsConfig config) async {
    final inbox = ReceivePort();
    final ready = Completer<SendPort>();
    final waiting = Queue<Completer<Duration>>();
    final died = Completer<void>();
    inbox.listen((message) {
      if (message is int && ready.isCompleted) {
        if (waiting.isNotEmpty) {
          waiting.removeFirst().complete(Duration(microseconds: message));
        }
      } else if (message is SendPort) {
        ready.complete(message);
      } else {
        // An init error (String), a crash ([error, stack]) or the exit (null).
        if (!ready.isCompleted) ready.completeError(Exception(message));
        if (!died.isCompleted) died.complete();
        for (final result in waiting) {
          result.complete(Duration.zero);
        }
        waiting.clear();
      }
    });
    await Isolate.spawn(
      _run,
      (inbox.sendPort, config),
      onError: inbox.sendPort,
      onExit: inbox.sendPort,
    );
    try {
      return _TtsWorker._(inbox, await ready.future, waiting, died);
    } catch (_) {
      inbox.close();
      rethrow;
    }
  }

  /// Voices [text] with speaker [sid] into a WAV at [path].
  Future<Duration> voice(String text, int sid, String path) {
    if (_died.isCompleted) return Future.value(Duration.zero);
    final result = Completer<Duration>();
    _waiting.add(result);
    _outbox.send((text, sid, path));
    return result.future;
  }

  /// Frees the native model inside the worker; the isolate then exits.
  void dispose() {
    _outbox.send(null);
    _inbox.close();
    for (final result in _waiting) {
      result.complete(Duration.zero);
    }
    _waiting.clear();
  }

  static void _run((SendPort, sherpa.OfflineTtsConfig) args) {
    final (reply, config) = args;
    final sherpa.OfflineTts tts;
    try {
      sherpa.initBindings();
      tts = sherpa.OfflineTts(config);
    } catch (error) {
      reply.send('$error');
      return;
    }
    final inbox = ReceivePort();
    reply.send(inbox.sendPort);
    inbox.listen((message) {
      if (message is! (String, int, String)) {
        tts.free();
        inbox.close();
        return;
      }
      final (text, sid, path) = message;
      final audio = tts.generateWithConfig(
        text: text,
        config: sherpa.OfflineTtsGenerationConfig(
          sid: sid,
          extra: const {'lang': 'ko'},
        ),
      );
      final written =
          audio.samples.isNotEmpty &&
          sherpa.writeWave(
            filename: path,
            samples: audio.samples,
            sampleRate: audio.sampleRate,
          );
      reply.send(
        written
            ? audio.samples.length *
                  Duration.microsecondsPerSecond ~/
                  audio.sampleRate
            : 0,
      );
    });
  }
}

/// Reads text aloud with Supertonic 3, on the phone: the text never leaves
/// it. Sentence by sentence, voicing the next while the current one plays.
class Reader {
  // shortcut: "천천히/빨리" lasts until the app restarts; save it in
  // AppSettings if people want it kept.
  static double _playbackRate = 1.25;

  /// "천천히"/"빨리": a step of 0.25 within 1–1.75x. Says what it did.
  static String changeSpeed({required bool faster}) {
    final next = (_playbackRate + (faster ? 0.25 : -0.25)).clamp(1.0, 1.75);
    if (next == _playbackRate) {
      return faster ? '지금이 가장 빠른 속도예요.' : '지금이 가장 느린 속도예요.';
    }
    _playbackRate = next;
    return faster ? '조금 빨리 읽을게요.' : '조금 천천히 읽을게요.';
  }

  Reader._() {
    // An error event would otherwise leave a sentence waiting forever.
    _player.onPlayerComplete.listen(
      (_) => _endPlay(),
      onError: (_) => _endPlay(),
    );
    // Set once, before anything records: the plugin resets Android's audio
    // mode whenever the context changes, which would break the
    // in-communication recording that hears 그만 while reading. Play and
    // record share the iOS session for the same reason; A2DP keeps
    // Bluetooth output at full quality.
    _player.setAudioContext(
      AudioContext(
        android: const AudioContextAndroid(
          contentType: AndroidContentType.speech,
          usageType: AndroidUsageType.media,
          audioFocus: AndroidAudioFocus.gainTransientMayDuck,
        ),
        iOS: AudioContextIOS(
          category: AVAudioSessionCategory.playAndRecord,
          options: const {
            AVAudioSessionOptions.defaultToSpeaker,
            AVAudioSessionOptions.allowBluetoothA2DP,
          },
        ),
      ),
    );
  }
  static final instance = Reader._();

  final _player = AudioPlayer();

  /// True while something is being read.
  final speaking = ValueNotifier(false);

  /// What was last handed to [speak]: the mic hears it too, and this tells
  /// the phone's own voice from the user's (see `commandInEcho`).
  String spokenText = '';

  /// Supertonic speaker id, an index into [readVoices]. Takes effect from
  /// the next read; the model stays loaded.
  final voice = ValueNotifier(0);

  /// The linked accounts' addresses, lower case: read as "내 메일 주소", not spelled out.
  Set<String> ownAddresses = {};

  /// How the user is called (`callName`), read for their address + 님; '' if unknown.
  String callName = '';

  /// The loaded model, or why there is none. Kept once loaded.
  Future<(_TtsWorker?, String?)>? _loading;

  /// Bumped by every speak/stop so an older read stops between sentences
  /// and drops what it was still voicing.
  int _run = 0;

  /// Completes when the current sentence ends or is stopped.
  Completer<void>? _playing;

  /// Alternates WAV files so the next is written while one plays.
  int _file = 0;

  /// What [speak] returns without the model.
  static const noModel = '읽기 목소리 모델을 받아 주세요. (V-01)';

  /// What [speak] returns when the model is there but won't load.
  static const loadFailed = '읽기 목소리를 불러오지 못했어요. (V-02)';

  Future<(_TtsWorker?, String?)> _load() async {
    const model = ReadModel.supertonic;
    if (!await model.downloaded) return (null, noModel);
    try {
      return (await _TtsWorker.spawn(model.config(await model.dir)), null);
    } catch (_) {
      return (null, loadFailed);
    }
  }

  /// Reads [text], then [then] once it's ready, cutting off whatever was
  /// being read. A stop while waiting for [then] skips it. Returns why it
  /// couldn't read, [cut] if a later speak or stop cut it off, or null once
  /// it was read to the end. [voice] overrides [Reader.voice] for this read
  /// (음성 설정's preview).
  Future<String?> speak(String text, {Future<String>? then, int? voice}) async {
    spokenText = text;
    final sid = voice ?? this.voice.value;
    final run = ++_run;
    await _stopPlaying();
    final (worker, problem) = await (_loading ??= _load());
    if (worker == null) {
      _loading = null; // Try again next time: it may be downloaded by then.
      return run == _run ? problem : cut;
    }
    if (run != _run) return cut;
    speaking.value = true;
    await _say(worker, text, run, sid);
    if (then != null && run == _run) {
      // How long the reading falls silent waiting for it (the summary).
      final clock = Stopwatch()..start();
      final rest = await then;
      debugPrint('tts: waited ${clock.elapsedMilliseconds}ms for the rest');
      await _say(worker, rest, run, sid);
    }
    if (run != _run) return cut;
    speaking.value = false;
    return null;
  }

  /// What [speak] returns when it was cut off; not a problem to show.
  static const cut = 'cut';

  Future<void> _say(_TtsWorker worker, String text, int run, int sid) async {
    final sentences = speechSentences(
      speakable(text, own: ownAddresses, name: callName),
    ).toList();
    final dir = (await getTemporaryDirectory()).path;
    Future<(String, Duration)> voiced(String sentence) async {
      final path = '$dir/read-${_file++ % 2}.wav';
      return (path, await worker.voice(sentence, sid, path));
    }

    final clock = Stopwatch()..start();
    var next = sentences.isEmpty ? null : voiced(sentences.first);
    // Time to the first sound; no text in the log.
    next?.then(
      (_) =>
          debugPrint('tts: first sentence in ${clock.elapsedMilliseconds}ms'),
      onError: (_) {},
    );
    for (var i = 0; i < sentences.length; i++) {
      final (path, length) = await next!;
      if (run != _run) return;
      next = i + 1 < sentences.length ? voiced(sentences[i + 1]) : null;
      if (length == Duration.zero) continue;
      final playing = _playing = Completer();
      try {
        await _player.setPlaybackRate(_playbackRate);
        await _player.play(DeviceFileSource(path));
        // Android pauses without telling on a lost or refused audio focus
        // (a call, another app's music), and no completion ever comes.
        await playing.future.timeout(
          Duration(
                microseconds: (length.inMicroseconds / _playbackRate).round(),
              ) +
              const Duration(seconds: 2),
          onTimeout: _player.stop,
        );
      } catch (_) {
        // A player error: skip the sentence rather than hang the read.
      }
      if (run != _run) return;
    }
  }

  void _endPlay() {
    if (_playing case final p? when !p.isCompleted) p.complete();
  }

  Future<void> _stopPlaying() async {
    _endPlay();
    await _player.stop();
  }

  Future<void> stop() async {
    _run++;
    speaking.value = false;
    await _stopPlaying();
  }

  /// Stops and frees the model, e.g. before its files are deleted. The
  /// next [speak] loads it again.
  Future<void> unload() async {
    await stop();
    final loading = _loading;
    _loading = null;
    (await loading)?.$1?.dispose();
  }
}

/// Engines cap one utterance (Android at ~4000 chars), so long mails are
/// read in line-sized parts of at most [max] chars.
@visibleForTesting
Iterable<String> speechParts(String text, {int max = 1000}) sync* {
  final buffer = StringBuffer();
  for (var line in text.split(RegExp(r'\n+'))) {
    line = line.trim();
    // What came before goes first, or the long line jumps ahead of it.
    if (line.length > max && buffer.isNotEmpty) {
      yield buffer.toString();
      buffer.clear();
    }
    while (line.length > max) {
      yield line.substring(0, max);
      line = line.substring(max);
    }
    if (buffer.length + line.length > max) {
      yield buffer.toString();
      buffer.clear();
    }
    if (line.isNotEmpty) buffer.writeln(line);
  }
  if (buffer.isNotEmpty) yield buffer.toString();
}

/// [speechParts] cut further into sentences and lines, and a run without
/// stops near [max] chars at a comma or space, so the first sound comes
/// quickly, the next is made while one plays, and a cut-off read leaves at
/// most one short sentence for the voice to finish. A stop needs a space
/// after it, which keeps 3.5 and v1.2 whole.
@visibleForTesting
Iterable<String> speechSentences(String text, {int max = 200}) sync* {
  for (final part in speechParts(text)) {
    for (var s in part.split(RegExp(r'(?<=[.?!])\s+|\n'))) {
      s = s.trim();
      while (s.length > max) {
        final head = s.substring(0, max);
        final at = [
          head.lastIndexOf(', '),
          head.lastIndexOf(' '),
        ].reduce((a, b) => a > b ? a : b);
        final end = at > 0 ? at + (head.startsWith(', ', at) ? 1 : 0) : max;
        yield s.substring(0, end).trim();
        s = s.substring(end).trim();
      }
      if (s.isNotEmpty) yield s;
    }
  }
}

/// English words a title often has, as the phone's voice should say them.
const _titleWords = {
  'issue': '이슈',
  'pr': '피알',
  'bug': '버그',
  'merge': '머지',
  'merged': '머지',
  'build': '빌드',
  'test': '테스트',
  'release': '릴리스',
  'commit': '커밋',
  'deploy': '배포',
  'update': '업데이트',
  'error': '에러',
  'alert': '알림',
  'invoice': '청구서',
  'order': '주문',
  'security': '보안',
  'newsletter': '뉴스레터',
  'welcome': '환영',
  'code': '코드',
};

/// Services whose mail the voice would spell out letter by letter.
const _senderNames = {
  'github': '깃허브',
  'google': '구글',
  'slack': '슬랙',
  'notion': '노션',
  'naver': '네이버',
  'kakao': '카카오',
  'linkedin': '링크드인',
  'apple': '애플',
  'amazon': '아마존',
  'microsoft': '마이크로소프트',
  'figma': '피그마',
  'atlassian': '아틀라시안',
  'jira': '지라',
};

/// A mail title as read aloud, without its Re:/Fwd: lead (see
/// [spokenIntro]). Words in [_titleWords] become Korean; other English
/// words and tags like [App-Legend/POPOL-ing], which the voice would spell
/// out, are dropped.
String spokenTitle(String subject) {
  final body = _withoutLead(subject)
      .replaceAllMapped(RegExp(r'#(\d+)'), (m) => '${m[1]}번')
      .replaceAllMapped(
        RegExp(r'[A-Za-z][A-Za-z0-9_\-/.]*'),
        (m) => _titleWords[m[0]!.toLowerCase()] ?? '',
      )
      .replaceAll(RegExp(r'[()\[\]{}·|]'), ' ')
      .replaceAll(RegExp(r'\s{2,}'), ' ')
      .trim();
  return RegExp(r'[가-힣0-9]').hasMatch(body) ? body : '제목은 영어예요';
}

final _lead = RegExp(r'^\s*(re|fwd?|회신|전달)\s*:\s*', caseSensitive: false);

String _withoutLead(String subject) {
  for (
    var m = _lead.firstMatch(subject);
    m != null;
    m = _lead.firstMatch(subject)
  ) {
    subject = subject.substring(m.end);
  }
  return subject;
}

/// When a mail came, as it is said before the sender: "오늘", "어제",
/// "3일 전에", then from a week back the date ("11월 12일에"), with the year
/// when it isn't this one. Empty without a date.
String _spokenWhen(DateTime? date, DateTime now) {
  if (date == null) return '';
  final d = date.toLocal();
  final days = DateTime(
    now.year,
    now.month,
    now.day,
  ).difference(DateTime(d.year, d.month, d.day)).inDays;
  if (days <= 0) return '오늘 ';
  if (days == 1) return '어제 ';
  if (days < 7) return '$days일 전에 ';
  return '${d.year == now.year ? '' : '${d.year}년 '}${d.month}월 ${d.day}일에 ';
}

/// "어제 깃허브 봇이 보냈어요. 수동 테스트 설치 안내 이슈 57번." [streak] is
/// how many mails just before this one came from the same sender; it changes
/// the wording so a run of them doesn't repeat itself. [date] is when the
/// mail came ([now] is for tests).
String spokenIntro(
  String from,
  String subject, {
  int streak = 0,
  DateTime? date,
  DateTime? now,
}) {
  // An empty address would leave no last syllable for the particle.
  final name = spokenSender(from.trim().isEmpty ? '보낸 사람 없음' : from);
  final last = name.runes.last;
  // A syllable with a final consonant takes 이, otherwise 가.
  final g = last >= 0xAC00 && last <= 0xD7A3 && (last - 0xAC00) % 28 == 0
      ? '가'
      : '이';
  final lead = _lead.firstMatch(subject)?[1]?.toLowerCase();
  final what = lead == null
      ? ['보냈어요', '보냈네요', '보냈습니다', '보냈어요'][streak.clamp(0, 3)]
      : lead.startsWith('f') || lead == '전달'
      ? '보낸 전달 메일이에요'
      : '보낸 답장이에요';
  final also = ['', '이번에도 ', '또 ', '계속 '][streak.clamp(0, 3)];
  final when = _spokenWhen(date, now ?? DateTime.now());
  return '$also$when$name$g $what.\n${spokenTitle(subject)}.';
}

/// A sender as read aloud: a known service by its Korean name, "봇" added
/// to a bot, and any other bot as "자동 발송". People's names stay as is.
String spokenSender(String from) {
  final lower = from.toLowerCase();
  final bot = lower.contains('[bot]') || RegExp(r'no-?reply').hasMatch(lower);
  for (final e in _senderNames.entries) {
    if (lower.contains(e.key)) return bot ? '${e.value} 봇' : e.value;
  }
  return bot ? '자동 발송' : from;
}

/// A mail body as read aloud: without the quoted mail it answers, the
/// signature and a newsletter's 수신거부 footer. Falls back to the whole
/// body if that would leave nothing.
String spokenBody(String body) {
  final kept = <String>[];
  // IMAP bodies keep their CRLFs, which hid the '-- ' signature line.
  final lines = body.replaceAll('\r\n', '\n').split('\n');
  // Outlook's quoted header is a From: line followed by Sent: or To:;
  // a From: alone is just a line of the mail (a flight's "From: ICN").
  bool header(int i) =>
      _fromLine.hasMatch(lines[i].trim()) &&
      i + 1 < lines.length &&
      _headerLine.hasMatch(lines[i + 1].trim());
  for (final (i, raw) in lines.indexed) {
    final line = raw.trim();
    // What follows is an earlier mail or a signature.
    if (_quoteStart.hasMatch(line) || header(i) || raw == '-- ') break;
    // A footer: only in the latter half, where newsletters put it.
    if (i > lines.length / 2 && _footer.hasMatch(line)) break;
    if (line.startsWith('>') || _sentFrom.hasMatch(line)) continue;
    kept.add(raw);
  }
  final text = kept.join('\n').trim();
  return text.isEmpty ? body : text;
}

/// The line that starts a quoted or forwarded mail: Gmail's "2026년 … 님이
/// 작성:" and "On … wrote:", and "-----Original Message-----". Outlook's
/// header block is [_fromLine] then [_headerLine].
final _quoteStart = RegExp(
  r'^\d.*님이 작성:$|^on\s.+\swrote:$|^-{3,}\s*(original message|원본 메일|forwarded message|전달된 메일)',
  caseSensitive: false,
);
final _fromLine = RegExp(r'^(from|보낸 사람)\s*:', caseSensitive: false);
final _headerLine = RegExp(
  r'^(sent|date|to|보낸 날짜|날짜|받는 사람)\s*:',
  caseSensitive: false,
);
final _sentFrom = RegExp(
  r'^(sent from my \w+|\S+에서 보냄)$',
  caseSensitive: false,
);

/// A newsletter's footer, phrased as one: "수신거부는 여기", "[수신거부]",
/// "수신을 원하지 않으시면", "Unsubscribe". Not "수신거부 요청드립니다".
final _footer = RegExp(
  r'수신\s*거부\s*(하|를|는|안내|링크|\]|$)|수신을 원하지|unsubscribe|발신\s*전용',
  caseSensitive: false,
);

const _digits = ['공', '일', '이', '삼', '사', '오', '육', '칠', '팔', '구'];

const _smallNumbers = ['영', '일', '이', '삼', '사', '오', '육', '칠', '팔', '구'];
const _smallUnits = ['', '십', '백', '천'];
const _largeUnits = ['', '만', '억', '조'];

/// Reads ordinary quantities in Korean; phone numbers keep their digit-by-
/// digit pronunciation above.
String _koreanNumber(String raw) {
  final value = int.tryParse(raw.replaceAll(',', ''));
  if (value == null) return raw;
  if (value >= 10000000000000000) return raw;
  if (value == 0) return '영';
  var rest = value;
  var groupIndex = 0;
  final groups = <String>[];
  while (rest > 0 && groupIndex < _largeUnits.length) {
    final group = rest % 10000;
    if (group > 0) {
      final buffer = StringBuffer();
      for (var position = 3; position >= 0; position--) {
        final digit = group ~/ _pow10(position) % 10;
        if (digit == 0) continue;
        if (digit != 1 || position == 0) {
          buffer.write(_smallNumbers[digit]);
        }
        buffer.write(_smallUnits[position]);
      }
      if (group == 1 && groupIndex == 1) buffer.clear();
      groups.insert(0, '$buffer${_largeUnits[groupIndex]}');
    }
    rest ~/= 10000;
    groupIndex++;
  }
  return groups.isEmpty ? raw : groups.join();
}

int _pow10(int exponent) => switch (exponent) {
  0 => 1,
  1 => 10,
  2 => 100,
  _ => 1000,
};

String _nativeCounter(int value) {
  const ones = ['', '한', '두', '세', '네', '다섯', '여섯', '일곱', '여덟', '아홉'];
  const tens = {
    1: '열',
    2: '스물',
    3: '서른',
    4: '마흔',
    5: '쉰',
    6: '예순',
    7: '일흔',
    8: '여든',
    9: '아흔',
  };
  if (value == 20) return '스무';
  if (value < 10) return ones[value];
  final ten = value ~/ 10;
  final one = value % 10;
  return '${tens[ten] ?? _koreanNumber('$ten')}${one == 0 ? '' : ones[one]}';
}

const _spokenEnglish = <String, String>{
  'Android': '안드로이드',
  'Amazon': '아마존',
  'Apple': '애플',
  'API': '에이피아이',
  'AI': '에이아이',
  'ASAP': '에이에스에이피',
  'AWS': '에이더블유에스',
  'CEO': '씨이오',
  'Cloud': '클라우드',
  'deadline': '데드라인',
  'email': '이메일',
  'Excel': '엑셀',
  'Facebook': '페이스북',
  'GitHub': '깃허브',
  'Gmail': '지메일',
  'Google': '구글',
  'HTML': '에이치티엠엘',
  'HTTP': '에이치티티피',
  'iPhone': '아이폰',
  'Instagram': '인스타그램',
  'invoice': '인보이스',
  'iOS': '아이오에스',
  'MacBook': '맥북',
  'Microsoft': '마이크로소프트',
  'Naver': '네이버',
  'Notion': '노션',
  'OK': '오케이',
  'OTP': '오티피',
  'Outlook': '아웃룩',
  'PDF': '피디에프',
  'payment': '페이먼트',
  'PR': '피알',
  'release': '릴리스',
  'security': '시큐리티',
  'Slack': '슬랙',
  'SMS': '에스엠에스',
  'URL': '유알엘',
  'USB': '유에스비',
  'update': '업데이트',
  'YouTube': '유튜브',
};

final _spokenEnglishPattern = RegExp(
  '\\b(?:${(_spokenEnglish.keys.toList()..sort((a, b) => b.length.compareTo(a.length))).map(RegExp.escape).join('|')})\\b',
  caseSensitive: false,
);

/// [text] as the phone's voice should hear it: links, symbols and emoji
/// that it would spell out or name are dropped or put into words. An address
/// can't be followed by ear: the user's own ([own], lower case) is "건우님" when
/// [name] is known and 님 follows it, else "내 메일 주소"; the "<address>" after
/// a name in a header is dropped, any other is "이메일 주소".
String speakable(String text, {Set<String> own = const {}, String name = ''}) {
  String digits(String n) =>
      [for (final c in n.split('')) _digits[int.parse(c)]].join();
  return text
      .replaceAll(RegExp(r'(https?://|www\.)\S+'), '링크')
      // Before addresses and dates, whose dots and dashes they share.
      .replaceAllMapped(
        RegExp(
          // 15xx/16xx/18xx-xxxx are company lines; not years or amounts.
          r'(?<![\d.])(0\d{1,2}-\d{3,4}|1[568]\d{2}-\d{4})(?:-(\d{4}))?(?![\d.]|\s*[년원대])',
        ),
        (m) => [...m[1]!.split('-'), ?m[2]].map(digits).join(', '),
      )
      // The user's own address: with 님 after it and a name, "건우님"; else
      // "내 메일 주소", whose particle changes: 으로, 은, 을 become 로, 는, 를.
      .replaceAllMapped(
        // Space is taken only before 님 or a lone particle, never before
        // another word ("me@gmail.com 보냈어요").
        RegExp(
          r'([\w.+-]+@[\w-]+(?:\.[\w-]+)+)(?:\s*(님))?'
          r'(?:\s+(?=(?:으로|은|을)(?![가-힣])))?(으로|은|을)?',
        ),
        (m) {
          if (!own.contains(m[1]!.toLowerCase())) return m[0]!;
          if (m[2] != null && name.isNotEmpty) return '$name님${m[3] ?? ''}';
          return '내 메일 주소${switch (m[3]) {
            '으로' => '로',
            '은' => '는',
            '을' => '를',
            _ => '',
          }}';
        },
      )
      // A header's "박지훈 <jihoon@example.com>": the name is enough.
      .replaceAll(RegExp(r'\s*<[^<>\s]+@[^<>\s]+>'), '')
      .replaceAll(RegExp(r'[\w.+-]+@[\w-]+(?:\.[\w-]+)+'), '이메일 주소')
      .replaceAllMapped(
        _spokenEnglishPattern,
        (m) => _spokenEnglish.entries
            .firstWhere(
              (e) => e.key.trim().toLowerCase() == m[0]!.toLowerCase(),
            )
            .value,
      )
      .replaceAllMapped(
        RegExp(r'(?<!\d)(20\d\d)[.\-/](\d{1,2})[.\-/](\d{1,2})\.?(?!\d)'),
        (m) => '${m[1]}년 ${int.parse(m[2]!)}월 ${int.parse(m[3]!)}일',
      )
      // Before times, which would turn 10:00~12:00 into 10시~12시. A time
      // range first: the count range below skips digits next to a colon.
      .replaceAllMapped(
        RegExp(r'(\d{1,2}:\d{2})\s*~\s*(\d{1,2}:\d{2})'),
        (m) => '${m[1]}에서 ${m[2]}',
      )
      .replaceAllMapped(
        RegExp(r'(?<![\d:])(\d{1,3})\s*~\s*(\d{1,3})(일|명|개|마리|잔|살)?(?![\d:])'),
        (m) =>
            '${_koreanNumber(m[1]!)}${m[3] ?? ''}에서 '
            '${_koreanNumber(m[2]!)}${m[3] ?? ''}',
      )
      .replaceAllMapped(
        RegExp(r'(?<![\d:])([01]?\d|2[0-3]):([0-5]\d)(?![\d:])'),
        (m) =>
            '${int.parse(m[1]!)}시${m[2] == '00' ? '' : ' ${int.parse(m[2]!)}분'}',
      )
      .replaceAllMapped(RegExp(r'₩\s?([\d,]+)'), (m) => '${m[1]}원')
      .replaceAllMapped(RegExp(r'\$\s?([\d,.]+)'), (m) => '${m[1]}달러')
      .replaceAllMapped(RegExp(r'€\s?([\d,.]+)'), (m) => '${m[1]}유로')
      .replaceAllMapped(
        RegExp(r'(?<!\d)(\d[\d,]*)-(\d[\d,]*)(원|달러|유로)'),
        (m) => '${_koreanNumber(m[1]!)}에서 ${_koreanNumber(m[2]!)}${m[3]}',
      )
      .replaceAllMapped(
        RegExp(r'(?<!\d)(\d{4})-(\d{4})년대'),
        (m) => '${_koreanNumber(m[1]!)}년에서 ${_koreanNumber(m[2]!)}년대',
      )
      .replaceAllMapped(
        RegExp(r'(?<![\d,])(\d{1,2})(명|개|마리|잔|살|번)'),
        (m) => '${_nativeCounter(int.parse(m[1]!))}${m[2]}',
      )
      .replaceAllMapped(
        RegExp(
          r'(?<![\d,])(\d[\d,]*)(원|달러|유로|%|퍼센트|명|개|건|회|층|번|일|주|개월|년|월|시|분)',
        ),
        (m) => '${_koreanNumber(m[1]!)}${m[2] == '%' ? '퍼센트' : m[2]}',
      )
      // Emoji (with their joiners and variation selectors), drawn lines,
      // bullets and boxes the voice would name one by one.
      .replaceAll(
        RegExp(
          // The analyzer doesn't know this property; the Dart VM does.
          // ignore: valid_regexps
          r'[\p{Extended_Pictographic}\u{200D}\u{FE0F}\u{20E3}\u{1F3FB}-\u{1F3FF}]',
          unicode: true,
        ),
        '',
      )
      .replaceAll(RegExp(r'[─━│┃┌┐└┘├┤■□▶▷◀◁▲△▼▽●○◆◇★☆※♥♡◎•·~]'), ' ')
      .replaceAll(RegExp(r'([-=_*#+])\1{2,}'), ' ')
      .replaceAll(RegExp(r'[ㅋㅎㅠㅜ]{2,}'), '')
      .replaceAllMapped(RegExp(r'([!?.])\1+'), (m) => m[1]!)
      .replaceAll(RegExp(r'[ \t]{2,}'), ' ');
}
