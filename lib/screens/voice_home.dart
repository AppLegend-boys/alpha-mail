import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../mail/mail.dart';
import '../mail/mail_account.dart';
import '../mail/mail_inbox.dart';
import '../mail/search.dart';
import '../mail/summary.dart';
import '../voice/commands.dart';
import '../voice/model_downloads.dart';
import '../voice/speech.dart';
import '../voice/tts.dart';
import '../widgets.dart';
import 'help.dart';
import 'mail_view.dart';
import 'settings.dart';
import 'voice_settings.dart';

/// What the voice home is doing; everything but [idle] is the chat (B).
enum VoiceStep {
  idle,
  asking,
  listening,
  // The mail screen is open over this one, reading.
  reading,
  waiting,
  done,
  failed,
}

/// The pill's two lines. [again] is listening after a miss, [checking]
/// while the last words are still being written down. Without [gemma] only
/// the fixed answers are offered, which is all it then understands.
(String, String) pillText(
  VoiceStep step, {
  bool paused = false,
  bool again = false,
  bool checking = false,
  bool gemma = true,
  bool searching = false,
}) => paused
    ? ('멈췄어요', '눌러서 이어 듣기')
    : searching
    ? ('메일 찾는 중', '잠시만 기다려 주세요')
    : switch (step) {
        VoiceStep.asking => ('물어보는 중', '잠시 들어 주세요'),
        VoiceStep.listening when checking => ('확인하고 있어요', '잠시만요'),
        VoiceStep.listening when again => ('다시 듣고 있어요', '조용한 곳에서 조금 크게'),
        VoiceStep.listening => ('듣고 있어요', gemma ? '“지메일부터 읽어 줘”처럼' : _fixed),
        VoiceStep.reading => ('메일 읽는 중', '메일 화면에서 읽고 있어요'),
        VoiceStep.done => ('다 읽었어요', '눌러서 다시 말하기'),
        VoiceStep.failed => ('연결을 기다려요', '눌러서 다시 시도'),
        VoiceStep.waiting ||
        VoiceStep.idle => ('눌러서 말하기', gemma ? '“지메일부터 읽어 줘”처럼' : _fixed),
      };

const _fixed = '“어, 해줘” 또는 “나중에”';

/// 음성 모드 home: one big mic (A). Tapping it turns this screen into a
/// chat (B) that asks, listens and reads the unread mail aloud, with the
/// mic shrunk into a pill at the bottom showing what it's doing.
class VoiceHome extends StatefulWidget {
  const VoiceHome({
    super.key,
    required this.speech,
    required this.downloads,
    required this.inbox,
    required this.unread,
    this.autoAsks = 0,
    required this.greeting,
    required this.onDownload,
    required this.onOpenMail,
    required this.onCompose,
    required this.onBrief,
    required this.onReply,
    required this.onSaveSettings,
    required this.onSettings,
    required this.onConnect,
  });

  final Recognizer speech;
  final ModelDownloads downloads;
  final MailInbox inbox;

  /// Unread mail across accounts.
  final int unread;

  /// Changes when 자동 실행 asks, as if the big mic was tapped.
  final int autoAsks;

  /// "좋은 오후예요 · 11월 5일 목요일".
  final String greeting;

  /// Asks to download the speech model; null while one is on its way.
  final VoidCallback? onDownload;
  final VoidCallback onOpenMail;
  final VoidCallback onCompose;

  /// Reads [mails] one by one on the mail screen, as touch mode does, then
  /// the next unread ones, stopping after [limit] if given. A search said
  /// while reading leaves that screen and goes to [onSearch].
  final Future<void> Function(
    List<Mail> mails, {
    int? limit,
    ValueChanged<VoiceIntent>? onSearch,
    ValueChanged<Mail>? onLeave,
    VoidCallback? onEnd,
  })
  onBrief;

  /// Opens the reply to a mail, starting with dictating it.
  final Future<void> Function(Mail mail) onReply;
  final ValueChanged<AppSettings> onSaveSettings;
  final VoidCallback onSettings;
  final VoidCallback onConnect;

  @override
  State<VoiceHome> createState() => _VoiceHomeState();
}

/// One line of the chat.
class _Line {
  const _Line(this.text, {this.mine = false, this.miss = false});
  final String text;
  final bool mine;

  /// Nothing was heard: an outlined bubble on the user's side.
  final bool miss;
}

class _VoiceHomeState extends State<VoiceHome> {
  final _reader = Reader.instance;
  final _lines = <_Line>[];
  final _scroll = ScrollController();
  VoiceStep _step = VoiceStep.idle;
  bool _paused = false;
  int _misses = 0;

  /// Every unread mail when this conversation first started reading, for
  /// "처음부터" after some were read and left the inbox's list.
  List<Mail> _all = const [];

  /// What a search found, waiting for the answer to "읽어 드릴까요?".
  List<Mail>? _found;

  // shortcut: Gemma sees only this many mails, which keeps its wait near a
  // second; raise it if people with full inboxes ask for older ones.
  static const _listMax = 30;

  /// Gemma's summary model is downloaded, so it judges what was said;
  /// without it only the fixed words work. Checked each time the mic asks.
  bool _gemma = false;

  /// Waiting on Gemma's reading of what was said.
  bool _thinking = false;

  /// A search is out to the mail servers: the pill spins a ring.
  bool _searching = false;

  /// Bumped when the conversation ends, so Gemma's answer about an earlier
  /// one is dropped. Not [_run]: that moves on with every mail read.
  int _talk = 0;

  /// The latest sentence sent to Gemma; older answers still queued are
  /// dropped.
  int _thought = 0;

  /// Bumped by every new step, pause and reset, so an older step still
  /// waiting on speech or the network stops there.
  int _run = 0;

  /// Gives up listening after a stretch of silence.
  Timer? _silence;

  /// The recogniser's callback before this screen took it, given back after.
  VoidCallback? _homeOnSpeech;

  Recognizer get _s => widget.speech;

  @override
  void initState() {
    super.initState();
    _homeOnSpeech = _s.onSpeech;
    _s.onSpeech = _onSpeech;
    // For the pill's hint before the first ask; each ask looks again.
    Summarizer.instance.installed.then(
      (on) => mounted ? setState(() => _gemma = on) : null,
      onError: (_) {},
    );
  }

  @override
  void didUpdateWidget(VoiceHome old) {
    super.didUpdateWidget(old);
    if (widget.autoAsks != old.autoAsks && _step == VoiceStep.idle) _ask();
  }

  @override
  void dispose() {
    _run++;
    _silence?.cancel();
    if (_s.onSpeech == _onSpeech) _s.onSpeech = _homeOnSpeech;
    if (_step != VoiceStep.idle) {
      _reader.stop();
      if (_s.listening) _s.toggleListening();
    }
    _scroll.dispose();
    super.dispose();
  }

  void _say(String text, {bool mine = false, bool miss = false}) {
    _lines.add(_Line(text, mine: mine, miss: miss));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(
          _scroll.position.maxScrollExtent,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<void> _stopMic() async {
    _silence?.cancel();
    if (_s.listening) await _s.toggleListening();
    _s.clear(dropPending: true);
  }

  /// Back to the big mic.
  void _reset() {
    _run++;
    _talk++;
    _all = const [];
    _found = null;
    _reader.stop();
    _stopMic();
    setState(() {
      _step = VoiceStep.idle;
      _paused = false;
      _misses = 0;
      _thinking = false;
      _lines.clear();
    });
  }

  /// No unread mail: with Gemma there is still a search to ask for.
  Future<void> _noUnread(int run) async {
    _gemma = await Summarizer.instance.installed;
    if (!mounted || run != _run) return;
    const none = '읽을 새 메일이 없어요.';
    if (!_gemma) {
      _reader.speak(none);
      return;
    }
    const text = '$none 찾을 메일이 있으면 말씀해 주세요.';
    setState(() {
      _paused = false;
      _step = VoiceStep.asking;
      _lines.clear();
      _say(text);
    });
    await _reader.speak(text);
    if (!mounted || run != _run) return;
    _listen(run);
  }

  /// The big mic: asks whether to read the unread mail, then listens.
  Future<void> _ask() async {
    final run = ++_run;
    if (widget.inbox.toRead.isEmpty) {
      if (widget.inbox.error case final error?) {
        setState(() {
          _step = VoiceStep.failed;
          _lines.clear();
          _say(error);
        });
        _reader.speak('메일을 불러오지 못했어요.');
      } else {
        if (widget.inbox.loading) {
          _reader.speak('메일을 불러오는 중이에요. 잠시 뒤에 다시 불러 주세요.');
        } else {
          _noUnread(run);
        }
      }
      return;
    }
    _gemma = await Summarizer.instance.installed;
    if (!mounted || run != _run) return;
    final question = '${widget.inbox.recentLine}. 읽어드릴까요?';
    setState(() {
      _paused = false;
      _step = VoiceStep.asking;
      if (_lines.lastOrNull?.text != question) _say(question);
    });
    // Listening only starts once the question ends, so the mic doesn't
    // hear the app's own voice. No voice: the question is on screen anyway.
    final problem = await _reader.speak(question);
    if (!mounted || run != _run) return;
    if (problem != null && problem != Reader.cut) showProblem(context, problem);
    await _listen(run);
  }

  Future<void> _listen(int run) async {
    await _s.toggleListening();
    if (!mounted || run != _run) return;
    // No mic permission: back to the big mic, which says so. Not [_reset],
    // whose clear would wipe that status.
    if (!_s.listening) {
      return setState(() {
        _step = VoiceStep.idle;
        _lines.clear();
      });
    }
    setState(() => _step = VoiceStep.listening);
    _waitForWords(const Duration(seconds: 8));
  }

  void _waitForWords(Duration wait) => _onQuiet(
    wait,
    VoiceStep.listening,
    () => _s.heard.isNotEmpty
        ? _waitForWords(const Duration(seconds: 3))
        : _missed(heard: false),
  );

  /// Calls [then] once nothing has been said for [wait] in [step]. Still
  /// talking, or still being written down: gives it [more].
  void _onQuiet(
    Duration wait,
    VoiceStep step,
    VoidCallback then, {
    Duration more = const Duration(seconds: 3),
  }) {
    _silence?.cancel();
    _silence = Timer(wait, () {
      if (!mounted || _step != step || _paused) return;
      if (_s.hearing || _s.partial.isNotEmpty) {
        return _onQuiet(more, step, then, more: more);
      }
      then();
    });
  }

  void _onSpeech() {
    final said = _s.heard.trim();
    if (said.isEmpty) return;
    if (_step != VoiceStep.listening || _paused || _thinking) return;
    setState(() => _say(said, mine: true));
    if (quickCommand(said) == Quick.stop) return _quit();
    if (_gemma) {
      _think(said);
    } else {
      // Without the model the question is only "읽어드릴까요?".
      isLaterCommand(said) ? _quit() : _startReading();
    }
  }

  /// Asks Gemma what [said] wants and does it.
  Future<void> _think(String said) async {
    final talk = _talk;
    final thought = ++_thought;
    // Set before the mic stops: the same sentence comes in twice (heard,
    // then partial cleared) and must be judged once.
    setState(() => _thinking = true);
    await _stopMic();
    if (!mounted) return;
    VoiceIntent? intent;
    // After a search "두 번째 읽어 줘" picks from what it found.
    final found = _found;
    // Unread first, then the ones read in this talk, for "처음부터".
    final unread = widget.inbox.toRead.take(_listMax).toList();
    final listed =
        found ??
        [
          ...unread,
          ..._all.where((m) => !unread.contains(m)),
        ].take(_listMax).toList();
    final clock = Stopwatch()..start();
    try {
      intent = parseIntent(
        await Summarizer.instance.complete(
          intentPrompt(
            said,
            mails: listed,
            // Found mails may be read already, but were asked for.
            unread: found?.length ?? unread.length,
            reading: false,
            now: DateTime.now(),
          ),
        ),
      );
      // What it made of the sentence and how long that took; no words of
      // it, which may be a reply being dictated.
      debugPrint(
        'intent: ${intent?.action.name} mails=${intent?.mails} '
        'count=${intent?.count} read=${intent?.read} '
        '${clock.elapsedMilliseconds}ms',
      );
    } catch (e) {
      debugPrint('Gemma could not judge a sentence: $e');
    }
    if (!mounted || talk != _talk || thought != _thought) return;
    setState(() => _thinking = false);
    if (_paused) return;
    switch (intent?.action) {
      case IntentAction.later:
        _quit();
      // "전체 다 읽어 줘" before any reading is just "읽어 줘".
      case IntentAction.read || IntentAction.repeat || IntentAction.whole:
        // After a search, "읽어 줘" reads what it found.
        _found = null;
        if (intent!.important) {
          _readImportant(intent.count);
          return;
        }
        final picked = switch (intent.mails) {
          final picked? => pickMails(listed, picked),
          null => found,
        };
        _readMails(
          picked,
          intent.count,
          announce: intent.mails != null || intent.count != null,
        );
      case IntentAction.howMany:
        _howMany();
      case IntentAction.reply:
        _replyTo(found?.firstOrNull ?? _lastRead);
      case IntentAction.delete:
        _answer('지울 메일은 읽는 중에 말씀해 주세요. 읽어 드릴까요?');
      case IntentAction.slower || IntentAction.faster:
        _answer(
          '${Reader.changeSpeed(faster: intent!.action == IntentAction.faster)} '
          '읽어 드릴까요?',
        );
      case IntentAction.stop:
        _quit();
      case IntentAction.search:
        final q = intent!.query;
        q == null
            ? _askWhat()
            : _search(q, read: intent.read, count: intent.count);
      // Reading-only answers (다음·이전·답장) mean nothing before reading.
      case IntentAction.next ||
          IntentAction.previous ||
          IntentAction.none ||
          null:
        _missed(heard: true);
    }
  }

  /// Gemma heard a search but no condition in it: asks what to look for.
  Future<void> _askWhat() async {
    final run = ++_run;
    _reader.stop();
    await _stopMic();
    const text = '어떤 메일을 찾을까요? 보낸 사람이나 시기, 낱말을 말씀해 주세요.';
    setState(() {
      _step = VoiceStep.asking;
      _say(text);
    });
    await _reader.speak(text);
    if (!mounted || run != _run) return;
    _listen(run);
  }

  /// Looks for the mail [q] describes on every account, says what it found
  /// and asks whether to read it; with [read], reads the newest [count] (or
  /// all) of it straight away.
  Future<void> _search(MailQuery q, {bool read = false, int? count}) async {
    final run = ++_run;
    _reader.stop();
    await _stopMic();
    setState(() => _searching = true);
    final searching = widget.inbox
        .search(q)
        .whenComplete(
          () => mounted ? setState(() => _searching = false) : null,
        );
    final start = '${q.describe()}을 찾아볼게요.';
    setState(() {
      _step = VoiceStep.asking;
      _say(start);
    });
    await _reader.speak(start);
    final r = await searching;
    if (!mounted || run != _run) return;
    if (read && r.mails.isNotEmpty) {
      _found = null;
      if (r.failed.isNotEmpty) showProblem(context, '메일을 찾지 못했어요. (S-01)');
      return _readMails(r.mails, count, announce: true);
    }
    final text = searchReply(r, q);
    _found = r.mails.isEmpty ? null : r.mails;
    setState(() => _say(text));
    if (r.failed.isNotEmpty) showProblem(context, '메일을 찾지 못했어요. (S-01)');
    await _reader.speak(text);
    if (!mounted || run != _run) return;
    _listen(run);
  }

  /// Nothing heard, or nothing it understood: says what it can take and
  /// listens once more, then leaves it to the buttons.
  Future<void> _missed({required bool heard}) async {
    final run = ++_run;
    final again = ++_misses < 2;
    final reply = again ? '다시 말씀해 주세요.' : '아래 버튼으로 골라 주세요.';
    setState(() {
      _step = again ? VoiceStep.asking : VoiceStep.waiting;
      if (!heard) _say('잘 들리지 않았어요', mine: true, miss: true);
      _say(reply);
    });
    await _stopMic();
    await _reader.speak(reply);
    if (!mounted || run != _run || !again) return;
    await _listen(run);
  }

  /// "나중에" or "그만".
  void _quit() {
    _reset();
    _reader.speak('알겠어요. 필요하면 다시 불러 주세요.');
  }

  Future<void> _startReading() => _readMails(null, null, announce: false);

  /// Reads the unread mail, or the ones Gemma [picked], on the mail screen
  /// as touch mode does; back here once it's closed. [count] reads only that
  /// many, and none after them; [announce] says first what was understood:
  /// "최근 3건만 읽어드릴게요".
  Future<void> _readMails(
    List<Mail>? picked,
    int? count, {
    required bool announce,
    String? what,
  }) async {
    if (_all.isEmpty) _all = widget.inbox.toRead;
    final mails = picked ?? widget.inbox.toRead;
    if (mails.isEmpty) return _nothing();
    // Picked mails are all there is: no reading on into the other unread.
    // shortcut: unpicked, more may come past the fetched page; says the
    // asked count.
    final n = picked == null
        ? count ?? mails.length
        : math.min(count ?? mails.length, mails.length);
    // Names the sender when it's one, so a wrong pick is heard at once.
    final senders = {for (final m in mails.take(n)) m.from};
    final who = what ?? (senders.length == 1 ? '${senders.first} 메일 ' : '');
    final text = !announce
        ? null
        : picked == null
        ? '최근 $n건만 읽어드릴게요.'
        : count != null
        ? '$who$n건만 읽어드릴게요.'
        : '$who$n건 읽어드릴게요.';
    final run = ++_run;
    _misses = 0;
    // Not idle while the mail screen covers this one: a new autoAsks would
    // start the mic underneath it.
    setState(() => _step = VoiceStep.reading);
    _reader.stop();
    await _stopMic();
    if (!mounted || run != _run) return;
    if (text != null) {
      setState(() => _say(text));
      await _reader.speak(text);
      if (!mounted || run != _run) return;
    }
    var ended = false;
    await widget.onBrief(
      mails,
      limit: picked == null ? count : n,
      onSearch: (i) => i.important
          ? _readImportant(i.count)
          : _search(i.query!, read: i.read, count: i.count),
      onLeave: (mail) => _lastRead = mail,
      onEnd: () => ended = true,
    );
    if (!mounted || run != _run) return;
    // Read to the end: the talk goes on ("답장해 줘", "다른 메일도 찾아 줘").
    if (ended) {
      setState(() {
        _misses = 0;
        _step = VoiceStep.asking;
      });
      return _answer('다음엔 어떻게 할까요? 답장이나 다른 메일 찾기도 돼요.');
    }
    _reset();
  }

  /// The mail on screen when reading last ended, for "답장해 줘" after.
  Mail? _lastRead;

  /// "답장해 줘": to the newest mail just found, else the one just read;
  /// says whose first, so a wrong one is heard.
  Future<void> _replyTo(Mail? mail) async {
    if (mail == null || !canReply(mail)) {
      return _answer('어떤 메일에 답장할까요? 먼저 메일을 읽어 드릴게요. 읽어 드릴까요?');
    }
    final run = ++_run;
    final text = '${mail.from}에게 답장할게요.';
    setState(() {
      _step = VoiceStep.reading; // covered by the reply screen
      _say(text);
    });
    await _stopMic();
    await _reader.speak(text);
    if (!mounted || run != _run) return;
    await widget.onReply(mail);
    if (!mounted || run != _run) return;
    _reset();
  }

  /// "중요한 거 읽어 줘": the important mail, read or not, newest first.
  Future<void> _readImportant(int? count) async {
    final run = ++_run;
    _found = null;
    _reader.stop();
    await _stopMic();
    setState(() {
      _step = VoiceStep.asking;
      _searching = true;
      _say('중요 메일을 찾아볼게요.');
    });
    final finding = widget.inbox.important();
    await _reader.speak('중요 메일을 찾아볼게요.');
    final mails = await finding;
    if (!mounted) return;
    setState(() => _searching = false);
    if (run != _run) return;
    if (mails.isEmpty) return _answer('최근 메일 중에 중요 메일이 없어요.');
    return _readMails(mails, count, announce: true, what: '중요 메일 ');
  }

  /// "몇 개야?": says how many unread there are and asks again.
  Future<void> _howMany() {
    final n = widget.unread;
    return _answer(n == 0 ? '안 읽은 메일이 없어요.' : '안 읽은 메일이 $n통이에요. 읽어 드릴까요?');
  }

  /// Says [text] and listens again.
  Future<void> _answer(String text) async {
    final run = ++_run;
    setState(() => _say(text));
    await _stopMic();
    await _reader.speak(text);
    if (!mounted || run != _run) return;
    _listen(run);
  }

  /// Nothing matched what was asked: says so and listens again.
  Future<void> _nothing() async {
    final run = ++_run;
    const text = '말씀하신 메일이 없어요.';
    setState(() => _say(text));
    await _stopMic();
    await _reader.speak(text);
    if (!mounted || run != _run) return;
    _listen(run);
  }

  void _pause() {
    _run++;
    setState(() => _paused = true);
    _reader.stop();
    _stopMic();
  }

  void _resume() => _ask();

  void _tapMic() {
    if (_s.loaded) {
      _ask();
    } else {
      widget.onDownload?.call();
    }
  }

  void _tapPill() {
    switch (_step) {
      case VoiceStep.idle:
        _tapMic();
      case VoiceStep.done:
        _ask();
      case VoiceStep.failed:
        _retry();
      case VoiceStep.waiting:
        _misses = 0;
        _listen(++_run);
      case VoiceStep.reading:
        break;
      case _:
        _paused ? _resume() : _pause();
    }
  }

  Future<void> _retry() async {
    await widget.inbox.refresh();
    if (!mounted) return;
    _reset();
    _ask();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final still = MediaQuery.disableAnimationsOf(context);
    final motion = still ? Duration.zero : const Duration(milliseconds: 520);
    const curve = Cubic(.32, .72, 0, 1);
    final bottom = MediaQuery.paddingOf(context).bottom;
    final on = _step != VoiceStep.idle;
    final inbox = widget.inbox;
    final noAccounts = inbox.accounts.isEmpty;
    final needsModel = !_s.busy && !_s.loaded;
    final waiting = needsModel && widget.downloads.downloading is SpeechModel
        ? widget.downloads.downloading
        : null;
    final noMic = _s.error && _s.status == Recognizer.noMic;
    final installing = widget.downloads.readInstalling;

    // A: what the big mic does.
    final (big, hint) = waiting != null
        ? ('음성 모델 받는 중', '다 받으면 눌러서 말할 수 있어요')
        : installing != null
        ? (installing, '다 받으면 눌러서 말할 수 있어요')
        : _s.busy
        ? (_s.status, '처음 한 번만 조금 걸려요')
        : needsModel
        ? ('${_s.model.label} 모델 내려받기', '${_s.model.size}를 한 번 내려받아요')
        : _s.error
        ? (_s.status, '다시 눌러 주세요')
        : widget.unread == 0
        ? ('눌러서 말하기', '새 메일이 오면 눌러서 들어 보세요')
        : ('눌러서 말하기', '“중요한 메일만 읽어 줘”처럼\n편하게 말씀하세요');
    final (title, sub) = noAccounts
        ? ('메일을 먼저\n연결해 주세요', '연결하면 안 읽은 메일을 말로 알려 드려요')
        : inbox.mails.isEmpty && inbox.loading
        ? ('메일을\n불러오는 중이에요', '잠시만 기다려 주세요')
        : widget.unread == 0
        ? ('새 메일이\n없어요', '읽을 메일을 모두 확인했어요')
        : inbox.recentImportant > 0
        // Only this, so the mic below doesn't cover it.
        ? ('최근 중요 메일\n${inbox.recentImportant}건이 있어요', '')
        : ('최근 안 읽은 메일\n${inbox.recentCount}건이 있어요', inbox.highlights ?? '');

    final (pillTitle, pillHint) = pillText(
      _step,
      paused: _paused,
      again: _misses > 0,
      checking: _s.partial == '…' || _thinking,
      gemma: _gemma,
      searching: _searching,
    );
    final soft =
        _paused ||
        const [
          VoiceStep.waiting,
          VoiceStep.done,
          VoiceStep.failed,
        ].contains(_step);
    final micFill = needsModel || noMic ? colors.outline : colors.primary;
    final onTap = !on && (_s.busy || waiting != null || installing != null)
        ? null
        : on
        ? _tapPill
        : _tapMic;

    Widget fade(bool shown, Widget child, {Offset slide = Offset.zero}) =>
        IgnorePointer(
          ignoring: !shown,
          child: AnimatedOpacity(
            opacity: shown ? 1 : 0,
            duration: motion * 0.8,
            curve: curve,
            child: AnimatedSlide(
              offset: shown ? Offset.zero : slide,
              duration: motion,
              curve: curve,
              child: child,
            ),
          ),
        );

    Widget chip(String label, VoidCallback onPressed) => FilledButton.tonal(
      // The theme's full-width minimum breaks inside a Wrap.
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 44),
        padding: const EdgeInsets.symmetric(horizontal: 18),
        shape: const StadiumBorder(),
        textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
      ),
      onPressed: onPressed,
      child: Text(label),
    );
    final chips = switch (_step) {
      VoiceStep.waiting => [chip('읽어 줘', _startReading), chip('나중에', _quit)],
      VoiceStep.done => [chip('처음 화면으로', _reset)],
      VoiceStep.failed => [chip('다시 시도', _retry)],
      _ => const <Widget>[],
    };

    return LayoutBuilder(
      builder: (context, box) {
        final w = box.maxWidth;
        final h = box.maxHeight;
        const micSize = 184.0;
        final micTop = math.max(230.0, h * 0.5 - micSize / 2 - 30);
        final pillTop = h - bottom - 16 - 72;
        return Stack(
          children: [
            // A: greeting and the unread count.
            Positioned(
              left: 24,
              right: 76,
              top: 24,
              child: fade(
                !on,
                slide: const Offset(0, -0.1),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      noAccounts ? '처음 오셨네요' : widget.greeting,
                      style: TextStyle(
                        fontSize: 15,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 24),
                    Semantics(
                      header: true,
                      child: Text(
                        title,
                        style: const TextStyle(
                          fontSize: 40,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.8,
                          height: 1.2,
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      sub,
                      style: TextStyle(
                        fontSize: 17,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 8),
                    const SummaryNotice(compact: true),
                  ],
                ),
              ),
            ),
            Positioned(
              right: 20,
              top: 20,
              child: fade(
                !on,
                Glass(
                  child: SizedBox.square(
                    dimension: 44,
                    child: IconButton(
                      tooltip: '설정',
                      onPressed: widget.onSettings,
                      icon: Icon(
                        Icons.settings_outlined,
                        color: colors.primary,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            if (noAccounts)
              Positioned(
                left: 24,
                right: 24,
                top: micTop,
                child: Column(
                  children: [
                    for (final service in MailService.values) ...[
                      Material(
                        color: colors.surfaceContainer,
                        borderRadius: BorderRadius.circular(20),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: widget.onConnect,
                          child: SizedBox(
                            height: 62,
                            child: Row(
                              children: [
                                const SizedBox(width: 20),
                                ServiceBadge(
                                  service.mark,
                                  service.color,
                                  size: 32,
                                ),
                                const SizedBox(width: 12),
                                Text(
                                  '${service.label} 연결',
                                  style: const TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                    ],
                    const SizedBox(height: 2),
                    Text(
                      '메일 내용과 목소리는 이 휴대폰 안에서만 처리해요',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 15,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              )
            else ...[
              // A: the halo behind the mic, a progress ring while the model
              // downloads.
              Positioned(
                left: (w - 248) / 2,
                top: micTop - 32,
                child: IgnorePointer(
                  child: AnimatedOpacity(
                    opacity: on ? 0 : 1,
                    duration: motion,
                    child: AnimatedScale(
                      scale: on ? 1.4 : 1,
                      duration: motion,
                      curve: curve,
                      child: Container(
                        width: 248,
                        height: 248,
                        decoration: BoxDecoration(
                          color: noMic
                              ? colors.outlineVariant
                              : colors.primaryContainer,
                          shape: BoxShape.circle,
                        ),
                        child: waiting == null
                            ? null
                            : Padding(
                                padding: const EdgeInsets.all(3),
                                child: CircularProgressIndicator(
                                  value: widget.downloads.fraction,
                                  strokeWidth: 6,
                                  color: colors.primary,
                                  backgroundColor: colors.outlineVariant,
                                ),
                              ),
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                left: 24,
                right: 24,
                top: micTop + micSize + 52,
                child: fade(
                  !on,
                  noMic
                      ? Container(
                          padding: const EdgeInsets.all(18),
                          decoration: BoxDecoration(
                            color: colors.surfaceContainer,
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: const Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '마이크 권한이 꺼져 있어요',
                                style: TextStyle(
                                  fontSize: 19,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              SizedBox(height: 8),
                              Text(
                                '말로 메일을 들으려면 휴대폰 설정 앱에서 Alpha-mail의 '
                                '마이크를 켜 주세요. 목소리는 휴대폰 밖으로 나가지 않아요.',
                                style: TextStyle(fontSize: 15, height: 1.5),
                              ),
                            ],
                          ),
                        )
                      : Column(
                          children: [
                            Text(
                              big,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.w700,
                                color: _s.error ? colors.error : null,
                              ),
                            ),
                            const SizedBox(height: 10),
                            Text(
                              hint,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 15,
                                height: 1.5,
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                ),
              ),
            ],
            Positioned(
              left: 24,
              right: 24,
              bottom: bottom + 24,
              child: fade(
                !on && !noAccounts,
                slide: const Offset(0, 0.4),
                Row(
                  children: [
                    for (final (label, onTap) in [
                      ('메일 목록', widget.onOpenMail),
                      ('새 메일 쓰기', widget.onCompose),
                    ]) ...[
                      if (label != '메일 목록') const SizedBox(width: 10),
                      Expanded(
                        child: FilledButton(
                          style: FilledButton.styleFrom(
                            minimumSize: const Size.fromHeight(52),
                            backgroundColor: colors.surfaceContainer,
                            foregroundColor: colors.onSurface,
                            shape: const StadiumBorder(),
                            textStyle: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          onPressed: onTap,
                          child: Text(label),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),

            // B: back, the title and how far reading has got.
            Positioned(
              left: 20,
              right: 20,
              top: 16,
              child: fade(
                on,
                slide: const Offset(0, -0.3),
                Column(
                  children: [
                    Row(
                      children: [
                        Material(
                          color: colors.surfaceContainer,
                          shape: const CircleBorder(),
                          child: IconButton(
                            tooltip: '처음 화면으로',
                            onPressed: _reset,
                            icon: const Icon(Icons.chevron_left_rounded),
                          ),
                        ),
                        const SizedBox(width: 14),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _step == VoiceStep.failed
                                  ? '안 읽은 메일 확인 못 함'
                                  : '최근 안 읽은 메일 ${widget.inbox.recentCount}건',
                              style: TextStyle(
                                fontSize: 14,
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                            const Text(
                              'Alpha와 대화',
                              style: TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.4,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            // B: the chat, between the title and the buttons.
            if (on)
              Positioned(
                left: 0,
                right: 0,
                top: 120,
                bottom: h - pillTop + (chips.isEmpty ? 16 : 76),
                child: ListView(
                  controller: _scroll,
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
                  children: [
                    for (final line in _lines)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: _ChatLine(
                          line,
                          failed: _step == VoiceStep.failed,
                        ),
                      ),
                  ],
                ),
              ),
            Positioned(
              left: 20,
              right: 20,
              top: pillTop - 60,
              child: fade(
                chips.isNotEmpty,
                slide: const Offset(0, 0.2),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 8,
                  runSpacing: 8,
                  children: chips,
                ),
              ),
            ),

            // The mic, which shrinks into the pill.
            if (!noAccounts)
              AnimatedPositioned(
                duration: motion,
                curve: curve,
                left: on ? 20 : (w - micSize) / 2,
                top: on ? pillTop : micTop,
                width: on ? w - 40 : micSize,
                height: on ? 72 : micSize,
                child: Semantics(
                  button: true,
                  liveRegion: on,
                  label: !on
                      ? waiting != null
                            ? '음성 모델을 받는 중이라 아직 말할 수 없어요'
                            : needsModel
                            ? big
                            : '눌러서 말하기'
                      : _paused
                      ? '이어 듣기'
                      : soft
                      ? '$pillTitle, $pillHint'
                      : '$pillTitle, 눌러서 멈추기',
                  onTap: onTap,
                  excludeSemantics: true,
                  child: AnimatedContainer(
                    duration: motion,
                    curve: curve,
                    decoration: BoxDecoration(
                      color: on
                          ? soft
                                ? colors.primaryContainer
                                : colors.primary
                          : micFill,
                      borderRadius: BorderRadius.circular(on ? 36 : 92),
                      boxShadow: soft || needsModel || noMic
                          ? null
                          : [
                              BoxShadow(
                                color: colors.primary.withValues(alpha: 0.3),
                                blurRadius: 24,
                                offset: const Offset(0, 8),
                              ),
                            ],
                    ),
                    child: Material(
                      type: MaterialType.transparency,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(on ? 36 : 92),
                        onTap: onTap,
                        child: LayoutBuilder(
                          // Each face shows once the box has room for it.
                          builder: (context, c) => c.maxWidth > 240
                              ? _PillFace(
                                  title: pillTitle,
                                  hint: pillHint,
                                  loading: _searching,
                                  soft: soft,
                                  moving:
                                      !soft &&
                                      !still &&
                                      _step != VoiceStep.idle,
                                  fast:
                                      _step == VoiceStep.listening &&
                                      _s.partial == '…',
                                  icon: _paused
                                      ? Icons.play_arrow_rounded
                                      : soft
                                      ? Icons.mic_none_rounded
                                      : Icons.stop_rounded,
                                )
                              : c.maxWidth < 120
                              ? const SizedBox()
                              : Center(
                                  child: waiting != null
                                      ? Text(
                                          '${(widget.downloads.fraction * 100).floor()}%',
                                          style: TextStyle(
                                            fontSize: 44,
                                            fontWeight: FontWeight.w800,
                                            color: colors.onPrimary,
                                          ),
                                        )
                                      : _s.busy
                                      ? SizedBox.square(
                                          dimension: 56,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 4,
                                            color: colors.onPrimary,
                                          ),
                                        )
                                      : Icon(
                                          needsModel
                                              ? Icons.download_rounded
                                              : noMic
                                              ? Icons.mic_off_outlined
                                              : Icons.mic_none_rounded,
                                          size: 72,
                                          color: colors.onPrimary,
                                        ),
                                ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// The pill's inside: bars, what it's doing, and the stop/play circle.
class _PillFace extends StatelessWidget {
  const _PillFace({
    required this.title,
    required this.hint,
    required this.soft,
    required this.moving,
    required this.fast,
    required this.icon,
    this.loading = false,
  });

  /// A ring in place of the bars, while waiting on the mail servers.
  final bool loading;
  final String title;
  final String hint;
  final bool soft;
  final bool moving;
  final bool fast;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final fg = soft ? colors.primary : colors.onPrimary;
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 0, 10, 0),
      child: Row(
        children: [
          if (loading)
            SizedBox.square(
              dimension: 24,
              child: CircularProgressIndicator(
                strokeWidth: 3,
                color: soft ? colors.primary : colors.inversePrimary,
              ),
            )
          else
            _Bars(
              moving: moving,
              fast: fast,
              color: soft ? colors.primary : colors.inversePrimary,
            ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w700,
                    color: fg,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  hint,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    color: soft ? colors.primary : colors.inversePrimary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              color: soft
                  ? colors.primary
                  : colors.onPrimary.withValues(alpha: 0.14),
              shape: BoxShape.circle,
            ),
            child: Icon(icon, color: colors.onPrimary),
          ),
        ],
      ),
    );
  }
}

/// Five bars bobbing while the app talks or listens; flat when [moving] is
/// off (paused, done, or the phone's reduce-motion setting).
class _Bars extends StatefulWidget {
  const _Bars({required this.moving, required this.fast, required this.color});
  final bool moving;
  final bool fast;
  final Color color;

  @override
  State<_Bars> createState() => _BarsState();
}

class _BarsState extends State<_Bars> with SingleTickerProviderStateMixin {
  late final _wave = AnimationController(vsync: this);

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(_Bars old) {
    super.didUpdateWidget(old);
    if (old.moving != widget.moving || old.fast != widget.fast) _sync();
  }

  void _sync() {
    _wave.duration = Duration(milliseconds: widget.fast ? 500 : 900);
    widget.moving ? _wave.repeat() : _wave.stop();
  }

  @override
  void dispose() {
    _wave.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 36,
    height: 28,
    child: AnimatedBuilder(
      animation: _wave,
      builder: (context, _) => Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          for (final shift in const [0.0, 0.33, 0.67, 0.17, 0.5])
            Container(
              width: 4,
              height: widget.moving
                  ? 28 *
                        (0.3 +
                            0.7 *
                                (0.5 -
                                    0.5 *
                                        math.cos(
                                          2 * math.pi * (_wave.value + shift),
                                        )))
                  : 6,
              decoration: BoxDecoration(
                color: widget.color,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
        ],
      ),
    ),
  );
}

class _ChatLine extends StatelessWidget {
  const _ChatLine(this.line, {required this.failed});
  final _Line line;

  /// The chat holds just the error that stopped it.
  final bool failed;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    const round = Radius.circular(20);
    const tail = Radius.circular(6);
    final mine = line.mine;
    final Widget body = failed && !mine
        ? Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Icon(
                  Icons.error_outline_rounded,
                  size: 20,
                  color: colors.error,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: ProblemText(
                  line.text,
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    color: colors.error,
                  ),
                ),
              ),
            ],
          )
        : Text(
            line.text,
            style: TextStyle(
              fontSize: mine && !line.miss ? 20 : 17,
              height: 1.45,
              fontWeight: mine && !line.miss ? FontWeight.w700 : null,
              color: line.miss
                  ? colors.onSurfaceVariant
                  : mine
                  ? colors.onPrimary
                  : colors.onSurface,
            ),
          );
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: failed ? double.infinity : 300),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(
            color: line.miss
                ? Colors.transparent
                : mine
                ? colors.primary
                : colors.surfaceContainer,
            border: line.miss
                ? Border.all(color: colors.outline, width: 1.5)
                : null,
            borderRadius: BorderRadius.only(
              topLeft: round,
              topRight: round,
              bottomLeft: mine ? round : tail,
              bottomRight: mine ? tail : round,
            ),
          ),
          child: body,
        ),
      ),
    );
  }
}
