import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../mail/bundle.dart';
import '../mail/mail.dart';
import '../mail/mail_account.dart';
import '../mail/mail_inbox.dart';
import '../mail/profile.dart';
import '../mail/search.dart';
import '../mail/summary.dart';
import '../mail/tone.dart';
import '../voice/commands.dart';
import '../voice/model_downloads.dart';
import '../voice/reply_draft.dart';
import '../voice/speech.dart';
import '../voice/tts.dart';
import '../widgets.dart';
import 'help.dart';
import 'mail_view.dart';
import 'settings.dart';

/// What the voice home is doing; everything but [idle] is the chat (B).
enum VoiceStep {
  idle,
  asking,
  listening,
  reading,
  // A sender's mails told as one: "하나하나 요약해 드릴까요?".
  bundle,
  waiting,
  done,
  failed,
  // A spoken reply: the tone the first time, what to say, Gemma writing
  // it, each blank asked, "보낼까요?", sending.
  toning,
  dictating,
  drafting,
  filling,
  confirming,
  sending,
}

/// The pill's two lines. [again] is listening after a miss, [checking]
/// while the last words are still being written down.
(String, String) pillText(
  VoiceStep step, {
  bool paused = false,
  bool again = false,
  bool checking = false,
  int index = 0,
  Mail? mail,
}) => paused
    ? ('멈췄어요', '눌러서 이어 듣기')
    : switch (step) {
        VoiceStep.asking => ('물어보는 중', '잠시 들어 주세요'),
        VoiceStep.listening when checking => ('확인하고 있어요', '잠시만요'),
        VoiceStep.listening when again => ('다시 듣고 있어요', '조용한 곳에서 조금 크게'),
        VoiceStep.listening => ('듣고 있어요', '“지메일부터 읽어 줘”처럼'),
        VoiceStep.reading => (
          '${index + 1}번째 메일 읽는 중',
          mail == null ? '“다음” 하면 넘겨요' : '${mail.from}, ${mail.subject}',
        ),
        VoiceStep.bundle => ('하나씩 들을까요?', '“네” 또는 “아니요”'),
        VoiceStep.dictating => ('듣고 있어요', '말을 마치면 잠깐 기다려 주세요'),
        VoiceStep.toning => ('말투를 골라 주세요', '“단정” 또는 “전에”'),
        VoiceStep.drafting => ('답장 쓰는 중', '잠시만요'),
        VoiceStep.filling => ('빈칸 채우는 중', '“몰라” 하면 작성 화면으로'),
        VoiceStep.confirming => ('보낼까요?', '“보내”, “다시”, “취소”'),
        VoiceStep.sending => ('보내는 중', '잠시만요'),
        VoiceStep.done => ('다 읽었어요', '눌러서 다시 말하기'),
        VoiceStep.failed => ('연결을 기다려요', '눌러서 다시 시도'),
        VoiceStep.waiting || VoiceStep.idle => ('눌러서 말하기', '“지메일부터 읽어 줘”처럼'),
      };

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
    required this.onReply,
    required this.onReplyDraft,
    required this.settings,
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
  final void Function(Mail) onReply;

  /// Opens compose with a drafted reply and the blanks left in it.
  final void Function(Mail mail, String draft, List<String> blanks)
  onReplyDraft;

  /// For the reply tone, asked and saved the first time a reply is drafted.
  final AppSettings settings;
  final ValueChanged<AppSettings> onSaveSettings;
  final VoidCallback onSettings;
  final VoidCallback onConnect;

  @override
  State<VoiceHome> createState() => _VoiceHomeState();
}

/// One line of the chat.
class _Line {
  const _Line(this.text, {this.mine = false, this.miss = false, this.mail});
  final String text;
  final bool mine;

  /// Nothing was heard: an outlined bubble on the user's side.
  final bool miss;

  /// A mail being read, shown as a card.
  final Mail? mail;
}

class _VoiceHomeState extends State<VoiceHome> {
  final _reader = Reader.instance;
  final _lines = <_Line>[];
  final _scroll = ScrollController();
  VoiceStep _step = VoiceStep.idle;
  bool _paused = false;
  int _misses = 0;

  /// The unread mail as it was when reading began; reading marks them read,
  /// which takes them off the inbox's list.
  List<Mail> _mails = const [];
  int _index = 0;

  /// Bundles in [_mails] not yet answered about, by their first mail.
  Map<Mail, List<Mail>> _bundles = {};

  /// The bundle asked about, whether its answer is being listened for, and
  /// how many answers made no sense.
  List<Mail> _group = const [];
  bool _answering = false;
  int _unclear = 0;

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

  /// Bumped when the conversation ends, so Gemma's answer about an earlier
  /// one is dropped. Not [_run]: that moves on with every mail read.
  int _talk = 0;

  /// The mail being answered, and Gemma's reply to it.
  Mail? _replyTo;
  String _draftText = '';

  /// What came along with "답장해 줘", kept while the tone is asked.
  String? _content;

  /// The tone just picked, until [VoiceHome.settings] comes back with it.
  String? _tone;

  /// Blanks of the draft still to ask, in order, and how many answers to
  /// the one asked now made no sense.
  List<Blank> _blanks = const [];
  int _blankMisses = 0;

  /// The latest sentence sent to Gemma; older answers still queued are
  /// dropped.
  int _thought = 0;

  /// Bumped by every new step, pause and reset, so an older step still
  /// waiting on speech or the network stops there.
  int _run = 0;
  String? _lastFrom;
  int _streak = 0;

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
  }

  @override
  void didUpdateWidget(VoiceHome old) {
    super.didUpdateWidget(old);
    if (widget.autoAsks != old.autoAsks && _step == VoiceStep.idle) _ask();
    if (widget.settings != old.settings) _tone = null;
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

  void _say(String text, {Mail? mail, bool mine = false, bool miss = false}) {
    _lines.add(_Line(text, mail: mail, mine: mine, miss: miss));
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
    final question = '안 읽은 메일이 ${widget.unread}건 있어요. 읽어드릴까요?';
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
    if (said.isEmpty) {
      // Still being written down: the reply isn't over yet.
      if (_step == VoiceStep.dictating) _waitForReply(_replyPause);
      if (_step == VoiceStep.filling && _s.listening && !_paused) {
        _waitForAnswer(_replyPause);
      }
      return;
    }
    if (_step == VoiceStep.dictating) {
      if (quickCommand(said) == Quick.stop) return _quit();
      // Sentences add up in [heard] until a pause ends the reply.
      return _waitForReply(_replyPause);
    }
    if (_step == VoiceStep.filling) {
      if (!_s.listening || _paused) return;
      // A bare "보내" or "다시" here is dropped: it must not send a draft
      // with a blank, nor be written into it as the answer.
      return switch (quickCommand(said, confirming: true)) {
        Quick.stop => _quit(),
        Quick.cancel => _cancelReply(),
        Quick.send || Quick.again => _s.clear(),
        _ => _waitForAnswer(_replyPause),
      };
    }
    if (_step == VoiceStep.toning) {
      if (!_s.listening || _paused || !_answering) return;
      _s.clear();
      final quick = quickCommand(said, confirming: true);
      // "보내"/"다시" are no tone answer: dropped, the question still waits.
      if (quick == Quick.send || quick == Quick.again) return;
      setState(() => _say(said, mine: true));
      return switch (quick) {
        Quick.stop => _quit(),
        Quick.cancel => _cancelReply(),
        _ => _toneAnswer(said),
      };
    }
    if (_step == VoiceStep.confirming) {
      if (!_s.listening || _paused) return;
      setState(() => _say(said, mine: true));
      switch (quickCommand(said, confirming: true)) {
        case Quick.send:
          _sendReply();
        case Quick.cancel:
          _cancelReply();
        case Quick.again:
          _startReply();
        case Quick.stop:
          _quit();
        case _:
          _draft(said, previous: _draftText);
      }
      return;
    }
    if (_step == VoiceStep.bundle) {
      if (_paused) return;
      _s.clear();
      final quick = quickCommand(said);
      // "그만" leaves the bundle unread.
      if (quick == Quick.stop) return _quit();
      // While it talks the mic may hear the app, so only "다음" counts.
      if (!_answering) {
        if (quick == Quick.next) _skipBundle();
        return;
      }
      setState(() => _say(said, mine: true));
      switch (bundleAnswer(said)) {
        case true:
          _openBundle();
        case false:
          _skipBundle();
        case null:
          // Twice unclear is noise, not a "no": leave it unread.
          ++_unclear > 1 ? _passBundle() : _askAgain();
      }
      return;
    }
    if (_step == VoiceStep.reading) {
      // shortcut: each sentence is judged alone and then dropped; good enough
      // for one-word commands, not for longer ones.
      _s.clear();
      switch (quickCommand(said)) {
        case Quick.stop:
          _quit();
        case Quick.next:
          _reader.stop();
          _next();
        case Quick.previous:
          _reader.stop();
          _previous();
        case _:
          // Talking over the mail without the model: nothing to judge it.
          if (_gemma) _think(said, reading: true);
      }
      return;
    }
    if (_step != VoiceStep.listening || _paused || _thinking) return;
    setState(() => _say(said, mine: true));
    if (quickCommand(said) == Quick.stop) return _quit();
    if (_gemma) {
      _think(said, reading: false);
    } else {
      // Without the model the question is only "읽어드릴까요?".
      isLaterCommand(said) ? _quit() : _startReading();
    }
  }

  /// Asks Gemma what [said] wants and does it. While [reading] the mail
  /// goes on meanwhile, and anything it doesn't take is let go.
  Future<void> _think(String said, {required bool reading}) async {
    final talk = _talk;
    final thought = ++_thought;
    // Set before the mic stops: the same sentence comes in twice (heard,
    // then partial cleared) and must be judged once.
    setState(() => _thinking = true);
    if (!reading) await _stopMic();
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
    try {
      intent = parseIntent(
        await Summarizer.instance.complete(
          intentPrompt(
            said,
            mails: listed,
            // Found mails may be read already, but were asked for.
            unread: found?.length ?? unread.length,
            reading: reading,
            now: DateTime.now(),
            senders: {
              for (final m in listed) m.from.replaceAll(RegExp(r'에게$'), ''),
            }.toList(),
          ),
        ),
      );
    } catch (e) {
      debugPrint('Gemma could not judge "$said": $e');
    }
    if (!mounted || talk != _talk || thought != _thought) return;
    setState(() => _thinking = false);
    if (_paused) return;
    switch (intent?.action) {
      case IntentAction.later:
        _quit();
      case IntentAction.read:
        // After a search, "읽어 줘" reads what it found.
        _found = null;
        _startReading(switch (intent!.mails) {
          final picked? => pickMails(listed, picked),
          null => found,
        });
      case IntentAction.reply:
        if (reading) _startReply(content: intent!.content);
      case IntentAction.stop:
        if (reading) _quit();
      case IntentAction.next:
        if (reading) {
          _reader.stop();
          _next();
        }
      case IntentAction.previous:
        if (reading) {
          _reader.stop();
          _previous();
        }
      case IntentAction.search:
        final q = intent!.query;
        q == null ? _askWhat() : _search(q);
      case IntentAction.none || null:
        if (!reading) _missed(heard: true);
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
  /// and asks whether to read it.
  Future<void> _search(MailQuery q) async {
    final run = ++_run;
    _reader.stop();
    await _stopMic();
    final searching = widget.inbox.search(q);
    setState(() {
      _step = VoiceStep.asking;
      _say('찾는 중이에요.');
    });
    await _reader.speak('찾는 중이에요.');
    final r = await searching;
    if (!mounted || run != _run) return;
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
    final reply = !again
        ? '아래 버튼으로 골라 주세요.'
        : _gemma
        ? '“메일 읽어 줘”, “네이버만”처럼 말씀해 주세요.'
        : '“어, 해줘” 또는 “나중에”라고 말씀해 주세요.';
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

  /// Reads the unread mail, or the ones Gemma [picked].
  void _startReading([List<Mail>? picked]) {
    if (_all.isEmpty) _all = widget.inbox.toRead;
    final mails = picked ?? widget.inbox.toRead;
    if (mails.isEmpty) {
      _nothing(reading: _step == VoiceStep.reading);
      return;
    }
    // Asked for by name, they're read as asked, not folded.
    final units = picked == null
        ? bundle(mails)
        : [
            for (final m in mails) [m],
          ];
    _mails = [for (final unit in units) ...unit];
    _bundles = {
      for (final unit in units)
        if (unit.length > 1) unit.first: unit,
    };
    _index = 0;
    _misses = 0;
    _readMail();
  }

  /// Nothing matched what was asked: says so, then goes back to the mail
  /// being read, or listens again.
  Future<void> _nothing({required bool reading}) async {
    final run = ++_run;
    const text = '말씀하신 메일이 없어요.';
    setState(() => _say(text));
    await _stopMic();
    await _reader.speak(text);
    if (!mounted || run != _run) return;
    reading ? _readMail() : _listen(run);
  }

  /// How many mails in a row came from this sender changes the wording.
  String _intro(Mail mail, bool next) {
    _streak = next && _lastFrom == mail.from ? _streak + 1 : 0;
    _lastFrom = mail.from;
    return spokenIntro(
      mail.from,
      mail.subject,
      streak: _streak,
      date: mail.date,
    );
  }

  /// Reads who and what, then the summary once it's written (the whole
  /// body when the summary model isn't downloaded or fails).
  Future<void> _readMail({bool next = false}) async {
    if (_bundles[_mails[_index]] case final group?) return _askBundle(group);
    final run = ++_run;
    var mail = _mails[_index];
    setState(() {
      _paused = false;
      _step = VoiceStep.reading;
      if (_lines.lastOrNull?.mail != mail) _say('', mail: mail);
    });
    await _stopMic();
    markRead(mail, widget.inbox.markRead);
    _hearCommands(run);
    if (mail.partial) {
      // A failed fetch keeps the text, so it can still be read aloud.
      mail = await mail.account!.fetchWhole(mail).catchError((Object e) {
        debugPrint('fetch for reading failed: $e');
        return mail;
      });
    }
    if (!mounted || run != _run) return;
    final summarizer = Summarizer.instance;
    final rest = await summarizer.installed
        ? summarizer
              .summarize(mail)
              .last
              .then(
                (summary) => '요약입니다. $summary',
                onError: (Object e) => spokenBody(mail.body),
              )
        : Future.value(spokenBody(mail.body));
    if (!mounted || run != _run) return;
    final problem = await _reader.speak(
      // Not "다음 메일": the mic listening for "다음" would hear it.
      '${next ? '이어서 읽을게요.\n' : ''}${_intro(mail, next)}',
      then: rest,
    );
    if (!mounted || run != _run || problem == Reader.cut) return;
    if (problem != null) {
      showProblem(context, problem);
      return _pause();
    }
    _next();
  }

  /// Tells [group] as one and asks whether to go through it.
  Future<void> _askBundle(List<Mail> group) async {
    final run = ++_run;
    _group = group;
    _answering = false;
    _unclear = 0;
    setState(() {
      _paused = false;
      _step = VoiceStep.bundle;
    });
    await _stopMic();
    _hearCommands(run);
    final text = '${await bundleSpeech(group)} 하나하나 요약해 드릴까요?';
    if (!mounted || run != _run) return;
    setState(() => _say(text));
    final problem = await _reader.speak(text);
    if (!mounted || run != _run || problem == Reader.cut) return;
    // None of it was heard, so silence must not mark anything read.
    if (problem != null) {
      showProblem(context, problem);
      return _pause();
    }
    await _hearAnswer(run);
  }

  Future<void> _hearAnswer(int run) async {
    await _stopMic();
    await _s.toggleListening();
    // No mic: silence would mean nothing, so the buttons wait.
    if (!mounted || run != _run || !_s.listening) return;
    _answering = true;
    _onQuiet(const Duration(seconds: 8), VoiceStep.bundle, () {
      // Behind another screen or app (a call), quiet isn't an answer.
      if (_inFront) _skipBundle();
    });
  }

  bool get _inFront =>
      ModalRoute.of(context)?.isCurrent != false &&
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;

  Future<void> _askAgain() async {
    final run = ++_run;
    _answering = false;
    _silence?.cancel();
    const text = '네 또는 아니요로 말씀해 주세요.';
    setState(() => _say(text));
    await _stopMic();
    await _reader.speak(text);
    if (!mounted || run != _run) return;
    await _hearAnswer(run);
  }

  /// "네": each of the bundle in turn, marked read as it's read.
  void _openBundle() {
    _answering = false;
    _silence?.cancel();
    _reader.stop();
    _bundles.remove(_group.first);
    _readMail();
  }

  /// "아니요" or silence: the whole bundle is read, and on to what follows.
  void _skipBundle() {
    markAllRead(_group, widget.inbox.markRead);
    _passBundle();
  }

  /// On past the bundle, leaving it as it is.
  void _passBundle() {
    _answering = false;
    _silence?.cancel();
    _reader.stop();
    _bundles.remove(_group.first);
    _index += _group.length - 1;
    _next();
  }

  /// While reading, listens for "다음" and "그만", with the phone's own
  /// voice filtered out. Only with mic permission already given.
  Future<void> _hearCommands(int run) async {
    if (!_s.loaded || _s.listening || !await _s.micAllowed) return;
    if (!mounted || run != _run) return;
    await _s.toggleListening(echoCancel: true);
  }

  void _next() {
    if (_index == _mails.length - 1) {
      _finish();
      return;
    }
    _index++;
    _readMail(next: true);
  }

  /// The mail before this one, or this one again from the start.
  void _previous() {
    if (_index > 0) _index--;
    // Not next: going back is no run of one sender, nor "이어서".
    _readMail();
  }

  Future<void> _finish() async {
    _run++;
    final text = '${_mails.length}건을 모두 읽었어요. 다시 들으려면 아래 알약을 눌러 주세요.';
    setState(() {
      _step = VoiceStep.done;
      _say(text);
    });
    await _stopMic();
    _reader.speak(text);
  }

  void _pause() {
    _run++;
    setState(() => _paused = true);
    _reader.stop();
    _stopMic();
  }

  void _resume() => switch (_step) {
    VoiceStep.reading || VoiceStep.bundle => _readMail(),
    VoiceStep.dictating => _startReply(),
    VoiceStep.toning => _askTone(),
    VoiceStep.filling => _askBlank(),
    VoiceStep.confirming => _readDraft(),
    _ => _ask(),
  };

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
      case VoiceStep.drafting || VoiceStep.sending:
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

  Future<void> _reply() async {
    _pause();
    widget.onReply(_mails[_index]);
  }

  /// The quiet that ends a spoken reply; [Recognizer] already cuts a
  /// sentence at 0.6 s, so pauses inside the reply stay in it.
  static const _replyPause = Duration(seconds: 2);

  /// "답장해 줘" for the mail being read, with what to say if it came
  /// along ("괜찮다고 보내자"). Only with Gemma, which writes it.
  Future<void> _startReply({String? content}) async {
    final run = ++_run;
    final mail = _mails[_index];
    setState(() {
      _paused = false;
      _step = VoiceStep.asking;
    });
    _reader.stop();
    await _stopMic();
    if (!mounted || run != _run) return;
    if (mail.account == null || mail.address.isEmpty) {
      return _sayThenNext('예시 메일에는 답장할 수 없어요.', run);
    }
    if (!mail.repliesToSender) {
      return _sayThenNext('받는 사람이 달라서 말로는 못 보내요. 메일 화면에서 답장해 주세요.', run);
    }
    _replyTo = mail;
    _misses = 0;
    _content = content;
    if (_tone == null && widget.settings.replyTone == 'ask') {
      return _chooseTone(run);
    }
    await _goOnReply(run);
  }

  Future<void> _goOnReply(int run) async {
    if (_content case final content?) return _draft(content);
    await _askReply(run, '뭐라고 보낼까요?');
  }

  /// The first reply: with no sent mail to take a tone from, 단정한 말투
  /// without asking; otherwise asks which.
  Future<void> _chooseTone(int run) async {
    bool? sent;
    try {
      final mails = await _replyTo!.account!
          .fetchRecent(limit: 1, folder: MailFolder.sent)
          .timeout(const Duration(seconds: 8));
      sent = mails.isNotEmpty;
    } catch (e) {
      debugPrint('Could not look at sent mail: $e');
    }
    if (!mounted || run != _run) return;
    _unclear = 0;
    switch (sent) {
      case true:
        _askTone();
      case false:
        _setTone('neat');
      case null:
        // Couldn't look: 단정한 말투 for this reply only, asked again next time.
        _tone = neatTone;
        await _goOnReply(run);
    }
  }

  Future<void> _askTone({bool again = false}) async {
    final run = ++_run;
    _answering = false;
    final text = again
        ? '“단정” 또는 “전에”라고 말씀해 주세요.'
        : '단정한 말투로 할까요, 전에 보낸 메일 말투로 할까요?';
    setState(() {
      _paused = false;
      _step = VoiceStep.toning;
      _say(text);
    });
    await _stopMic();
    if (!mounted || run != _run) return;
    final problem = await _reader.speak(text);
    if (!mounted || run != _run) return;
    if (problem != null && problem != Reader.cut) showProblem(context, problem);
    await _s.toggleListening();
    if (!mounted || run != _run || !_s.listening) return;
    _answering = true;
    _onQuiet(
      const Duration(seconds: 8),
      VoiceStep.toning,
      () => _toneAnswer(''),
    );
  }

  /// Twice unclear, or unanswered, is 단정한 말투.
  void _toneAnswer(String said) {
    _answering = false;
    _silence?.cancel();
    final tone = parseToneChoice(said);
    if (tone != null) {
      _setTone(tone);
    } else {
      ++_unclear > 1 ? _setTone('neat') : _askTone(again: true);
    }
  }

  /// Saves [tone]; for 'past' first makes its note from the replied mail's
  /// account, or falls back to 단정한 말투.
  Future<void> _setTone(String tone) async {
    final run = ++_run;
    // The answer came with the mic on; what follows speaks, then toggles it.
    await _stopMic();
    if (!mounted || run != _run) return;
    String? note;
    if (tone == 'past') {
      const wait = '말투를 확인하고 있어요.';
      setState(() {
        _step = VoiceStep.drafting;
        _say(wait);
      });
      final making = makeToneNote(_replyTo!.account!);
      await _reader.speak(wait);
      note = await making;
    }
    final failed = tone == 'past' && note == null;
    if (failed) tone = 'neat';
    // Saved even if the talk moved on meanwhile: the pick was made.
    widget.onSaveSettings(
      widget.settings.copyWith(replyTone: tone, replyToneNote: note),
    );
    _tone = note ?? neatTone;
    if (!mounted || run != _run) return;
    setState(() => _step = VoiceStep.asking);
    if (failed) {
      const notice = '보낸 메일에서 말투를 만들지 못해 단정한 말투로 할게요.';
      setState(() => _say(notice));
      await _reader.speak(notice);
      if (!mounted || run != _run) return;
    }
    await _goOnReply(run);
  }

  Future<void> _askReply(int run, String question) async {
    setState(() => _say(question));
    await _reader.speak(question);
    if (!mounted || run != _run) return;
    await _s.toggleListening();
    if (!mounted || run != _run || !_s.listening) return;
    setState(() => _step = VoiceStep.dictating);
    _waitForReply(const Duration(seconds: 8));
  }

  void _waitForReply(Duration wait) => _onQuiet(wait, VoiceStep.dictating, () {
    final said = _s.heard.trim();
    if (said.isNotEmpty) {
      _draft(said);
    } else if (++_misses < 2) {
      final run = ++_run;
      _stopMic().then((_) => _askReply(run, '잘 들리지 않았어요. 뭐라고 보낼까요?'));
    } else {
      _sayThenNext('답장은 그만둘게요.', ++_run);
    }
  }, more: _replyPause);

  /// Gemma writes the reply from [said], or changes [previous] the way
  /// [said] asks; then its blanks are asked, or it's read back.
  Future<void> _draft(String said, {String? previous}) async {
    final run = ++_run;
    setState(() {
      _step = VoiceStep.drafting;
      if (previous == null) _say(said, mine: true);
    });
    await _stopMic();
    ReplyDraft? draft;
    // A second try with the same prompt: a bad first draft is often a fluke.
    for (var i = 0; i < 2; i++) {
      if (!mounted || run != _run) return;
      try {
        final raw = await Summarizer.instance.complete(
          replyPrompt(
            _replyTo!,
            said,
            tone: _tone ?? toneFor(widget.settings),
            closing: closingPhrase(widget.settings.closing),
            purpose: purposeNote(widget.settings.purpose),
            previous: previous == null
                ? null
                : ReplyDraft(text: previous, blanks: const []),
          ),
        );
        draft = parseReplyDraft(raw.replaceAll('\r\n', '\n'));
      } catch (e) {
        debugPrint('Gemma could not write the reply: $e');
        draft = null;
      }
      final problem = _draftRefused(draft, changing: previous != null);
      if (problem == null) break;
      debugPrint('Reply draft rejected: $problem');
      draft = null;
    }
    if (!mounted || run != _run) return;
    if (draft == null) {
      _misses = 0;
      if (previous != null) {
        setState(() => _say('고치지 못했어요.'));
        await _stopMic();
        await _reader.speak('고치지 못했어요.');
        if (!mounted || run != _run) return;
        return _readDraft();
      }
      const notice = '초안을 못 썼어요. 답장은 작성 화면에서 해 주세요.';
      setState(() => _say(notice));
      await _stopMic();
      await _reader.speak(notice);
      if (!mounted || run != _run) return;
      // Back from compose the pill must work: idle -> _tapMic -> _ask().
      _run++;
      setState(() => _step = VoiceStep.idle);
      // What was said goes along, so it isn't lost.
      return said.trim().isEmpty
          ? widget.onReply(_replyTo!)
          : widget.onReplyDraft(_replyTo!, said.trim(), const []);
    }
    _draftText = draft.text;
    _blanks = draft.blanks;
    setState(() => _say(_draftText));
    if (_blanks.isEmpty) return _readDraft();
    if (_blanks.length > 3) return _handOver('빈칸이 많아서 작성 화면에서 채워 주세요.');
    _askBlank(first: true);
  }

  /// Why [draft] can't be used, or null. Unparsed output (raw `===` and
  /// question lines) is never read aloud, and a change may add no blank.
  String? _draftRefused(ReplyDraft? draft, {required bool changing}) {
    if (draft == null) return '형식이 맞지 않음';
    if (draftProblem(draft.text) case final problem?) return problem;
    if (changing && hasBlank(draft.text)) return '고치다 빈칸이 생김';
    // "[ 시간 ]" parses as 시간, which fillBlank would never find.
    if (draft.blanks.any((b) => !draft.text.contains('[${b.label}]'))) {
      return '빈칸 이름이 본문과 다름';
    }
    return null;
  }

  /// Asks the first blank left, the mic off while it speaks.
  Future<void> _askBlank({bool first = false, bool again = false}) async {
    final run = ++_run;
    if (!again) _blankMisses = 0;
    final question = _blanks.first.question;
    final text = first
        ? '초안을 작성했어요. $question'
        : again
        ? '잘 들리지 않았어요. $question'
        : question;
    setState(() {
      _paused = false;
      _step = VoiceStep.filling;
      _say(text);
    });
    await _stopMic();
    if (!mounted || run != _run) return;
    final problem = await _reader.speak(text);
    if (!mounted || run != _run) return;
    if (problem != null && problem != Reader.cut) showProblem(context, problem);
    await _s.toggleListening();
    if (!mounted || run != _run || !_s.listening) return;
    _waitForAnswer(const Duration(seconds: 8));
  }

  void _waitForAnswer(Duration wait) =>
      _onQuiet(wait, VoiceStep.filling, _takeAnswer, more: _replyPause);

  /// Puts what was said into the blank asked; "몰라" or a second miss
  /// leaves the rest to compose.
  Future<void> _takeAnswer() async {
    // A timer from before the question: its mic is off, nothing was asked.
    if (!_s.listening) return;
    final said = _s.heard.trim();
    if (said.isNotEmpty) setState(() => _say(said, mine: true));
    if (isDontKnow(said)) return _handOver('작성 화면에서 마저 채워 주세요.');
    // "요" alone cleans to nothing, "음" is a hesitation: a miss, never a fill.
    if (cleanAnswer(said).isEmpty || isFiller(said)) {
      if (++_blankMisses >= 2) return _handOver('작성 화면에서 마저 채워 주세요.');
      return _askBlank(again: true);
    }
    _draftText = fillBlank(_draftText, _blanks.first.label, said);
    _blanks = _blanks.skip(1).toList();
    if (_blanks.isNotEmpty) return _askBlank();
    setState(() => _say(_draftText));
    _readDraft();
  }

  /// Says [notice], then opens compose with the draft and its blanks.
  Future<void> _handOver(String notice) async {
    final run = ++_run;
    setState(() {
      _step = VoiceStep.drafting;
      _say(notice);
    });
    await _stopMic();
    if (!mounted || run != _run) return;
    await _reader.speak(notice);
    if (!mounted || run != _run) return;
    _run++;
    setState(() => _step = VoiceStep.idle);
    // Signed only here and when sent: _draftText stays unsigned for 다시·고치기.
    widget.onReplyDraft(
      _replyTo!,
      outgoingReply(_draftText, widget.settings),
      blanksIn(_draftText),
    );
  }

  /// Reads the draft with the mic off, so its own "보내" can't send it,
  /// then listens for 보내·다시·취소 or a change.
  Future<void> _readDraft() async {
    final run = ++_run;
    setState(() {
      _paused = false;
      _step = VoiceStep.confirming;
    });
    await _stopMic();
    final signed = outgoingReply(_draftText, widget.settings) != _draftText;
    final problem = await _reader.speak(
      '이렇게 보낼게요.\n$_draftText\n'
      '${signed ? '서명은 자동으로 붙어요.\n' : ''}보낼까요?',
    );
    if (!mounted || run != _run) return;
    if (problem != null && problem != Reader.cut) showProblem(context, problem);
    _misses = 0;
    await _listenConfirm(run);
  }

  Future<void> _listenConfirm(int run) async {
    await _s.toggleListening();
    if (!mounted || run != _run || !_s.listening) return;
    _onQuiet(const Duration(seconds: 8), VoiceStep.confirming, () async {
      final run = ++_run;
      await _stopMic();
      // Twice unanswered: the buttons stay for later.
      if (++_misses >= 2) return;
      const again = '“보내”, “다시”, “취소” 중에 말씀해 주세요.';
      setState(() => _say(again));
      await _reader.speak(again);
      if (!mounted || run != _run) return;
      await _listenConfirm(run);
    });
  }

  /// Only on a bare "보내" or the button.
  Future<void> _sendReply() async {
    if (hasBlank(_draftText)) return _blankLeft();
    final run = ++_run;
    final mail = _replyTo!;
    final account = mail.account!;
    setState(() => _step = VoiceStep.sending);
    await _stopMic();
    try {
      await account.send(
        to: mail.address,
        subject: replySubject(mail.subject),
        text: outgoingReply(_draftText, widget.settings),
        replyTo: mail,
      );
    } catch (e) {
      debugPrint('Voice reply failed: $e');
      if (!mounted || run != _run) return;
      final problem = '보내지 못했어요. ${mailError(account.service, e)}';
      setState(() {
        _step = VoiceStep.confirming;
        _say(problem);
      });
      await _reader.speak('${withoutCode(problem)}\n다시 보낼까요?');
      if (!mounted || run != _run) return;
      _misses = 0;
      return _listenConfirm(run);
    }
    if (!mounted || run != _run) return;
    _sayThenNext('보냈어요.', run);
  }

  /// Never sent with a blank: back to asking it, or to compose when no
  /// question is known for it.
  Future<void> _blankLeft() async {
    final run = ++_run;
    const text = '빈칸이 남아 있어요. 채워 주세요.';
    setState(() {
      // Not filling: a pause here would resume on blanks not yet checked.
      _step = VoiceStep.drafting;
      _say(text);
    });
    await _stopMic();
    if (!mounted || run != _run) return;
    await _reader.speak(text);
    if (!mounted || run != _run) return;
    _blanks = [
      for (final b in _blanks)
        if (_draftText.contains('[${b.label}]')) b,
    ];
    if (_blanks.isEmpty) return _handOver('작성 화면에서 마저 채워 주세요.');
    _askBlank();
  }

  void _cancelReply() {
    // The pill ignores this step, so a tap can't resume the cancelled reply.
    setState(() => _step = VoiceStep.drafting);
    _sayThenNext('안 보냈어요.', ++_run);
  }

  /// Says [text], then reads on from the next mail.
  Future<void> _sayThenNext(String text, int run) async {
    setState(() => _say(text));
    await _stopMic();
    await _reader.speak(text);
    if (!mounted || run != _run) return;
    _next();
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
        : ('눌러서 말하기', '“메일 읽어 줘”처럼\n편하게 말씀하세요');
    final (title, sub) = noAccounts
        ? ('메일을 먼저\n연결해 주세요', '연결하면 안 읽은 메일을 말로 알려 드려요')
        : inbox.mails.isEmpty && inbox.loading
        ? ('메일을\n불러오는 중이에요', '잠시만 기다려 주세요')
        : widget.unread == 0
        ? ('새 메일이\n없어요', '읽을 메일을 모두 확인했어요')
        : (
            '안 읽은 메일\n${widget.unread}건이 있어요',
            [
                  for (final a in inbox.accounts)
                    if (inbox.toReadIn(a) > 0)
                      '${a.service.label} ${inbox.toReadIn(a)}건',
                ].join(', ') +
                (inbox.highlights == null ? '' : '\n${inbox.highlights}'),
          );

    final (pillTitle, pillHint) = pillText(
      _step,
      paused: _paused,
      again: _misses > 0,
      checking: _s.partial == '…' || _thinking,
      index: _index,
      mail: _step == VoiceStep.reading ? _mails[_index] : null,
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
      VoiceStep.reading when !_paused => [
        chip('답장할래', _gemma ? _startReply : _reply),
        chip('다음 메일', () {
          _reader.stop();
          _next();
        }),
        chip('그만', _quit),
      ],
      VoiceStep.bundle when !_paused => [
        chip('네', _openBundle),
        chip('아니요', _skipBundle),
        chip('그만', _quit),
      ],
      VoiceStep.waiting => [chip('읽어 줘', _startReading), chip('나중에', _quit)],
      VoiceStep.confirming when !_paused => [
        chip('보내기', _sendReply),
        chip('다시', _startReply),
        chip('취소', _cancelReply),
      ],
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
                                  : '안 읽은 메일 ${widget.unread}건',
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
                    if (_mails.isNotEmpty && _step != VoiceStep.failed) ...[
                      const SizedBox(height: 14),
                      _Progress(
                        done: switch (_step) {
                          VoiceStep.reading || VoiceStep.bundle => _index + 1,
                          VoiceStep.done => _mails.length,
                          _ => 0,
                        },
                        of: _mails.length,
                      ),
                    ],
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

/// Segments for a few mails, one bar for many, and "1 / 8" beside.
class _Progress extends StatelessWidget {
  const _Progress({required this.done, required this.of});
  final int done;
  final int of;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Row(
      children: [
        Expanded(
          child: of <= 12
              ? Row(
                  children: [
                    for (var i = 0; i < of; i++) ...[
                      if (i > 0) const SizedBox(width: 4),
                      Expanded(
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 600),
                          height: 4,
                          decoration: BoxDecoration(
                            color: i < done
                                ? colors.primary
                                : colors.outlineVariant,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                    ],
                  ],
                )
              : ClipRRect(
                  borderRadius: BorderRadius.circular(2),
                  child: LinearProgressIndicator(
                    value: done / of,
                    minHeight: 4,
                    color: colors.primary,
                    backgroundColor: colors.outlineVariant,
                  ),
                ),
        ),
        const SizedBox(width: 12),
        Text(
          '$done / $of',
          style: TextStyle(fontSize: 14, color: colors.onSurfaceVariant),
        ),
      ],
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
  });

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
    final mail = line.mail;
    final Widget body = mail != null
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  if (mail.account case final a?) ...[
                    ServiceBadge(a.service.mark, a.service.color, size: 22),
                    const SizedBox(width: 8),
                  ],
                  Flexible(
                    child: Text(
                      mail.from,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  if (mail.date case final d?) ...[
                    const SizedBox(width: 8),
                    Text(
                      '${d.hour < 12 ? '오전' : '오후'} '
                      '${(d.hour + 11) % 12 + 1}:${'${d.minute}'.padLeft(2, '0')}',
                      style: TextStyle(
                        fontSize: 13,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 8),
              Text(
                mail.subject,
                style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                spokenBody(mail.body),
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 15,
                  height: 1.5,
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
          )
        : failed && !mine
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
        constraints: BoxConstraints(
          maxWidth: mail != null || failed ? double.infinity : 300,
        ),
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
