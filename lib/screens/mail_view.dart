import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../mail/bundle.dart';
import '../mail/mail.dart';
import '../mail/mail_account.dart';
import '../mail/profile.dart';
import '../voice/commands.dart';
import '../voice/model_downloads.dart';
import '../voice/speech.dart';
import '../mail/summary.dart';
import '../voice/tts.dart';
import '../widgets.dart';
import 'compose.dart';
import 'help.dart';
import 'settings.dart';

/// When a mail came, for its page: "12월 16일 (수) 오후 3:05", with the
/// year when it isn't this year's.
String mailDateLabel(DateTime date, DateTime now) {
  final d = date.toLocal();
  final hour = d.hour % 12 == 0 ? 12 : d.hour % 12;
  final minute = d.minute.toString().padLeft(2, '0');
  return '${d.year == now.year ? '' : '${d.year}년 '}${d.month}월 ${d.day}일 '
      '(${'월화수목금토일'[d.weekday - 1]}) '
      '${d.hour < 12 ? '오전' : '오후'} $hour:$minute';
}

/// 03 — reads one unread mail aloud, with a waveform while it plays.
/// Whether [said] asks to skip to the next mail. Only a bare "다음" counts:
/// the mic also catches the app's own voice and mail text like "다음 주
/// 월요일까지".
bool isSkipCommand(String said) => _skip.hasMatch(tight(said));
final _skip = RegExp(r'^(다음|다음거|다음꺼|다음메일|넘겨|넘어가|건너뛰어)(줘|요)?[.!?]?$');

/// Whether [said] asks for the mail before this one.
bool isPreviousCommand(String said) => _previous.hasMatch(tight(said));
final _previous = RegExp(r'^(이전|이전거|이전꺼|이전메일|전메일|앞메일|앞에거|뒤로)(줘|요)?[.!?]?$');

/// [said] without spaces: SenseVoice writes "읽 어 줘" and "그 만" with a
/// space between syllables, which the plain words below would never match.
/// The recogniser also writes 메일 as 매일; commands are about mail, so it
/// counts as 메일 here (never in dictated text, where 매일 may be meant).
String tight(String said) =>
    said.replaceAll(RegExp(r'\s+'), '').replaceAll('매일', '메일');

// ponytail: keyword match, not intent parsing; enough for "어, 해줘" /
// "나중에" until a real assistant backend answers.
// A bare "응"/"네" only counts as the whole answer; inside other words it
// fired on background chatter.
bool isYesCommand(String said) => _yes.hasMatch(tight(said));
final _yes = RegExp(r'읽어|읊어|해줘|그래|좋아|^(응|네|예|어)[.!?]?$');

/// "나중에", "그만" or "취소".
bool isLaterCommand(String said) => _later.hasMatch(tight(said));
final _later = RegExp(r'나중|그만|취소');

/// Not for the example mails, nor for what the user sent.
bool canReply(Mail mail) =>
    mail.account != null &&
    mail.address.isNotEmpty &&
    mail.folder != MailFolder.sent;

class BriefingScreen extends StatefulWidget {
  const BriefingScreen({
    super.key,
    required this.from,
    this.index = 0,
    this.mails = mockMails,
    this.onRead,
    this.autoRead = true,
    this.speech,
    this.onMore,
    this.leaveOnStop = false,
    this.settings,
    this.limit,
    this.onSearch,
    this.onLeave,
    this.onEnd,
    this.onSent,
  });

  /// After a reply goes out: shows the sent mail list.
  final VoidCallback? onSent;

  /// Reading ran out (all read, or the "N건만" asked for): not stopped or
  /// backed out of, so whoever opened this can ask what next.
  final VoidCallback? onEnd;

  /// The mail shown when this screen closes, for "답장해 줘" said after.
  final ValueChanged<Mail>? onLeave;

  /// "3건만 읽어 줘": stops after this many, counted from [index].
  final int? limit;

  /// A search said while reading: this screen closes and hands it over.
  final ValueChanged<VoiceIntent>? onSearch;

  /// For a spoken reply Gemma writes up; null keeps the dictation as said.
  final AppSettings? settings;

  /// The recogniser, for replying by voice; null hides the mic.
  final Recognizer? speech;

  /// Menu path of the screen that opened this one.
  final List<String> from;
  final int index;
  final List<Mail> mails;

  /// Called once a mail shown here is marked read on the server.
  final void Function(Mail)? onRead;

  /// Starts reading as soon as a mail shows; off when opened from a list,
  /// where the user may just be looking.
  final bool autoRead;

  /// "그만" closes the screen once it's said so: the voice home, which can't
  /// be reached by voice from here, is where talking goes on.
  final bool leaveOnStop;

  /// The next unread mails once the last of [mails] was read, given what
  /// was read; read on without asking. Null ends there.
  final Future<List<Mail>> Function(List<Mail> done)? onMore;

  @override
  State<BriefingScreen> createState() => _BriefingScreenState();
}

class _BriefingScreenState extends State<BriefingScreen>
    with SingleTickerProviderStateMixin {
  late int _index = widget.index;

  /// The last mail to read hands-free, for "N건만"; null reads on.
  late int? _last = switch (widget.limit) {
    final n? => widget.index + n - 1,
    null => null,
  };
  String? _lastFrom;
  int _streak = 0;

  /// Reading hands-free tells a sender's mails as one, so they sit together.
  late final List<List<Mail>> _units = widget.autoRead
      ? bundle(widget.mails)
      : [
          for (final m in widget.mails) [m],
        ];
  late final _mails = [for (final unit in _units) ...unit];

  /// Bundles not yet answered about, by their first mail.
  late final Map<Mail, List<Mail>> _bundles = {
    for (final unit in _units)
      if (unit.length > 1) unit.first: unit,
  };

  /// The bundle being asked about, what was said of it, and the wait for
  /// an answer.
  List<Mail>? _asking;
  String _question = '';
  Timer? _answerWait;

  /// The mic was restarted after the question, so what it hears is a reply.
  bool _answering = false;

  /// Marks the mail shown read; a bundle waits for its answer.
  void _markShown() {
    if (!_bundles.containsKey(_mails[_index])) {
      markRead(_mails[_index], widget.onRead);
    }
  }

  /// Goes on to the next mail when one finishes; off once the user stops.
  late bool _auto = widget.autoRead;
  late final _wave = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1200),
  );
  final _reader = Reader.instance;

  /// Mails the list fetched without attachments, once fetched whole.
  final _fetching = <int, Future<Mail>>{};
  final _loaded = <int, Mail>{};

  /// Mail [i], fetched whole first if the list only had its text. A failed
  /// fetch keeps the text, so it can still be read aloud.
  Future<Mail> _load(int i) {
    final mail = _mails[i];
    if (!mail.partial) return Future.value(mail);
    return _fetching[i] ??= mail.account!
        .fetchWhole(mail)
        .then(
          (whole) {
            if (mounted) setState(() => _loaded[i] = whole);
            return whole;
          },
          onError: (Object e) {
            if (mounted) {
              setState(() => _fetching.remove(i));
              showProblem(context, mailError(mail.account!.service, e));
            }
            return mail;
          },
        );
  }

  void _rebuild() => setState(() {});

  @override
  void initState() {
    super.initState();
    _reader.speaking.addListener(_syncWave);
    ModelDownloads.current?.addListener(_rebuild);
    _markShown();
    _load(_index);
    if (widget.autoRead) {
      _read();
      _hearNext();
    }
  }

  @override
  void dispose() {
    widget.onLeave?.call(_loaded[_index] ?? _mails[_index]);
    _reader.speaking.removeListener(_syncWave);
    ModelDownloads.current?.removeListener(_rebuild);
    _answerWait?.cancel();
    _deleteWait?.cancel();
    _unhear();
    _reader.stop();
    _wave.dispose();
    super.dispose();
  }

  void _syncWave() {
    // The wave holds still under the phone's reduce-motion setting.
    _reader.speaking.value && !MediaQuery.disableAnimationsOf(context)
        ? _wave.repeat()
        : _wave.stop();
    setState(() {});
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

  /// Reads who and what, then the AI summary once it's written (the whole
  /// body if [whole], or the summary model isn't downloaded or fails).
  Future<void> _read({bool next = false, bool whole = false}) async {
    if (_bundles[_mails[_index]] case final group?) return _askBundle(group);
    final i = _index;
    final mail = await _load(i);
    if (!mounted || _index != i) return;
    final summarizer = Summarizer.instance;
    final rest = !whole && await summarizer.installed
        ? summarizer
              .summarize(mail)
              .last
              .then(
                (summary) => '요약입니다. $summary',
                onError: (Object e) {
                  debugPrint('summary for reading failed: $e');
                  return spokenBody(mail.body);
                },
              )
        : Future.value(spokenBody(mail.body));
    if (!mounted || _index != i) return;
    final problem = await _reader.speak(
      // Not "다음 메일": the mic listening for "다음" would hear it.
      '${next ? '이어서 읽을게요.\n' : ''}${_intro(mail, next)}',
      then: rest,
    );
    // Cut off by a tap or another read: that one decides what comes next.
    if (!mounted || problem == Reader.cut) return;
    if (problem != null) {
      showProblem(context, problem);
    } else if (_auto && _index == i) {
      _readNext();
    }
  }

  /// Tells [group] as one and asks whether to go through it.
  Future<void> _askBundle(List<Mail> group) async {
    _answerWait?.cancel();
    _answering = false;
    setState(() {
      _asking = group;
      _question = '';
    });
    final text = '${await bundleSpeech(group)} 하나하나 요약해 드릴까요?';
    if (!mounted || _asking != group) return;
    setState(() => _question = text);
    final problem = await _reader.speak(text);
    if (!mounted || _asking != group || problem == Reader.cut) return;
    // None of it was heard, so only the buttons answer.
    if (problem != null) return showProblem(context, problem);
    _awaitAnswer(group);
  }

  /// Restarts the mic, dropping what it caught of the app's own voice.
  Future<void> _restartMic(Recognizer s, {required bool echoCancel}) async {
    if (s.listening) await s.toggleListening();
    s.clear(dropPending: true);
    if (!mounted || s.onSpeech != _onSpeech) return;
    await s.toggleListening(echoCancel: echoCancel);
  }

  /// Silence means no, but only while the mic can actually hear one.
  Future<void> _awaitAnswer(List<Mail> group) async {
    final s = widget.speech;
    if (s == null || s.onSpeech != _onSpeech) return;
    await _restartMic(s, echoCancel: false);
    if (!mounted || _asking != group || !s.listening) return;
    _answering = true;
    _waitQuiet(s, group);
  }

  void _waitQuiet(Recognizer s, List<Mail> group) {
    _answerWait = Timer(const Duration(seconds: 8), () {
      if (!mounted || _asking != group) return;
      if (s.hearing || s.partial.isNotEmpty) return _waitQuiet(s, group);
      // Behind another screen or app (a call), quiet isn't an answer.
      if (ModalRoute.of(context)?.isCurrent != false &&
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed) {
        _answer(false);
      }
    });
  }

  /// [each] goes through the bundle; otherwise it's all marked read.
  void _answer(bool each) {
    final group = _asking;
    if (group == null) return;
    _answerWait?.cancel();
    _reader.stop();
    _bundles.remove(group.first);
    setState(() => _asking = null);
    // Back to hearing "다음" over the reading.
    if (_answering) _restartMic(widget.speech!, echoCancel: true);
    _answering = false;
    if (each) {
      _markShown();
      _read();
    } else {
      markAllRead(group, widget.onRead);
      setState(() => _index += group.length - 1);
      _readNext(skipped: true);
    }
  }

  /// The recogniser's callback before this screen took it, given back after.
  VoidCallback? _homeOnSpeech;

  /// Hands-free reading listens for "다음" to skip to the next mail. Only
  /// with mic permission already given: reading never asks for it.
  Future<void> _hearNext() async {
    final s = widget.speech;
    if (s == null || !s.loaded || s.listening) return;
    if (!await s.micAllowed) return;
    if (!mounted || !_auto) return;
    // Again after the mic stopped by itself: what to give back is kept, or
    // this screen would hand the mic to itself and home would go deaf.
    if (s.onSpeech != _onSpeech) _homeOnSpeech = s.onSpeech;
    s.onSpeech = _onSpeech;
    await s.toggleListening(echoCancel: true);
    if (mounted) setState(() {});
  }

  /// No setState: [dispose] runs this, and one there would throw and skip
  /// the rest of it, leaving the mail being read aloud.
  void _unhear() {
    final s = widget.speech;
    if (s == null || s.onSpeech != _onSpeech) return;
    s.onSpeech = _homeOnSpeech;
    // Clear after the stop, which would otherwise set "잘 듣지 못했어요".
    if (s.listening) {
      s.toggleListening().whenComplete(() => s.clear(dropPending: true));
    } else {
      s.clear(dropPending: true);
    }
  }

  bool _judging = false;

  void _onSpeech() {
    final s = widget.speech!;
    if (s.heard.isEmpty) return;
    if (_deleting != null) {
      final said = s.heard.trim();
      s.clear();
      // Until the mic restarts it may hear the question itself.
      if (!_deleteListening) return;
      // Anything but a plain yes keeps the mail.
      _deleteAnswered(deleteAnswer(said) ?? false);
      return;
    }
    if (_asking != null) {
      final said = s.heard.trim();
      s.clear();
      // "그만" leaves the bundle unread.
      if (quickCommand(said) == Quick.stop) return _quit();
      // Until the mic restarts it may hear the app, so only "다음" counts.
      final each = _answering
          ? bundleAnswer(said)
          : (isSkipCommand(said) ? false : null);
      if (each != null) return _answer(each);
      // Not a fixed word: Gemma judges it; silence still means no.
      if (!_answering) return;
      final group = _asking;
      judgeBundleAnswer(said).then((judged) {
        if (mounted && judged != null && _asking == group) _answer(judged);
      });
      return;
    }
    final said = s.heard;
    // shortcut: each sentence is judged alone and then dropped; good enough
    // for one-word commands, not for longer ones.
    s.clear();
    if (!_auto) return;
    final quick = commandInEcho(said, _reader.spokenText);
    // The mail being heard when it was said, not when Gemma is done.
    final heard = _heardIndex();
    if (quick == Quick.reply) return _voiceReply(heard);
    if (quick != null) return _obey(quick);
    // Not a plain command: Gemma guesses what a mis-heard sentence meant,
    // unless it's mostly the reading itself.
    if (isEcho(said, _reader.spokenText)) return;
    if (_judging) return;
    _judging = true;
    judgeSaid(said, reading: true).then((intent) {
      _judging = false;
      if (!mounted || !_auto) return;
      switch (intent?.action) {
        case IntentAction.stop || IntentAction.later:
          _obey(Quick.stop);
        case IntentAction.next:
          _obey(Quick.next);
        case IntentAction.previous:
          _obey(Quick.previous);
        case IntentAction.reply:
          _voiceReply(heard);
        case IntentAction.repeat:
          _again('다시 읽어드릴게요.');
        case IntentAction.delete:
          _askDelete(heard);
        case IntentAction.whole:
          _again('본문 전체를 읽어드릴게요.', whole: true);
        case IntentAction.slower || IntentAction.faster:
          _again(
            Reader.changeSpeed(faster: intent!.action == IntentAction.faster),
          );
        case IntentAction.read
            when intent!.important && widget.onSearch != null:
          _stopReading();
          Navigator.of(context).pop();
          widget.onSearch!(intent);
        case IntentAction.read when intent!.count != null:
          final n = intent.count!;
          _last = _index + n - 1;
          _again('지금 메일부터 $n건만 읽어드릴게요.');
        case IntentAction.search
            when intent!.query != null && widget.onSearch != null:
          _stopReading();
          Navigator.of(context).pop();
          widget.onSearch!(intent);
        case _:
      }
    });
  }

  /// Mail [_deleting] (at [_deletingAt]) is waiting on "휴지통으로 옮길까요?".
  Mail? _deleting;
  int _deletingAt = 0;

  /// The mic was restarted after the question, so what it hears is a reply.
  bool _deleteListening = false;

  /// Mails moved to the trash here: reading passes over them.
  final _trashed = <Mail>{};
  Timer? _deleteWait;

  /// "지워 줘": asks first, out loud and with buttons; only a yes moves it.
  Future<void> _askDelete(int at) async {
    final mail = _loaded[at] ?? _mails[at];
    final inbox =
        mail.folder == MailFolder.all || mail.folder == MailFolder.unread;
    if (mail.account == null || mail.uid == null || !inbox) {
      return _again('이 메일은 지울 수 없어요.');
    }
    _reader.stop();
    setState(() {
      if (at != _index) _index = at;
      _deleting = mail;
      _deletingAt = at;
      _deleteListening = false;
    });
    final problem = await _reader.speak(
      '${mail.from} 메일을 휴지통으로 옮길까요? 네 또는 아니요로 말씀해 주세요.',
    );
    if (!mounted || _deleting != mail || problem == Reader.cut) return;
    final s = widget.speech;
    if (s == null || s.onSpeech != _onSpeech) return;
    await _restartMic(s, echoCancel: false);
    if (!mounted || _deleting != mail) return;
    _deleteListening = true;
    _deleteWait?.cancel();
    // Quiet is a no.
    _deleteWait = Timer(const Duration(seconds: 8), () {
      if (mounted && _deleting == mail && !s.hearing && s.partial.isEmpty) {
        _deleteAnswered(false);
      }
    });
  }

  Future<void> _deleteAnswered(bool yes) async {
    final mail = _deleting;
    if (mail == null) return;
    _deleteWait?.cancel();
    _deleteListening = false;
    setState(() => _deleting = null);
    final s = widget.speech;
    if (s != null) _restartMic(s, echoCancel: true);
    if (!yes) return _again('지우지 않았어요. 이어서 읽을게요.');
    try {
      await mail.account!.moveToTrash(mail.uid!);
    } catch (e) {
      debugPrint('move to trash failed: $e');
      if (mounted) showProblem(context, '메일을 지우지 못했어요. (D-01)');
      return _again('메일을 지우지 못했어요.');
    }
    widget.onRead?.call(mail); // out of the unread list
    if (!mounted) return;
    _trashed.add(_mails[_deletingAt]);
    await _reader.speak('휴지통으로 옮겼어요.');
    if (!mounted || !_auto) return;
    _readNext(skipped: true);
  }

  /// Says what was understood, then reads the mail shown from its top;
  /// with [whole], all of its body instead of the summary.
  Future<void> _again(String text, {bool whole = false}) async {
    _reader.stop();
    final problem = await _reader.speak(text);
    if (!mounted || !_auto || problem == Reader.cut) return;
    _whole = whole;
    _read(whole: whole);
  }

  void _obey(Quick q) {
    switch (q) {
      case Quick.stop:
        _quit();
      case Quick.next:
        _reader.stop();
        _readNext(skipped: true);
      case Quick.previous:
        _reader.stop();
        _readPrevious();
      case _:
    }
  }

  void _readPrevious() {
    _movedAt = null;
    if (stepPast(_mails, _index, -1, _trashed) case final i?) {
      setState(() => _index = i);
      _markShown();
    }
    // Not next: going back is no run of one sender, nor "이어서".
    _read();
  }

  // Not "다 읽었어요": a bundle passed over was marked read, not read.
  static const _end = '더 읽을 안 읽은 메일이 없어요.';

  /// Hands-free reading: on to the next mail, or the next unread ones.
  /// [skipped]: the user moved on ("다음", a delete), so commands said now
  /// mean the new mail, not the one left.
  void _readNext({bool skipped = false}) {
    if (!mounted) return; // The screen was left while the last mail read.
    if (_last case final last? when _index >= last) {
      return _stopAtEnd(leave: true, text: '말씀하신 메일을 다 읽었어요.');
    }
    if (stepPast(_mails, _index, 1, _trashed) case final i?) {
      _movedOn(skipped: skipped);
      setState(() => _index = i);
      _markShown();
      _read(next: true);
      return;
    }
    if (widget.onMore case final onMore? when _auto) {
      _readMore(onMore, skipped: skipped);
    } else {
      _stopAtEnd();
    }
  }

  /// Fetches the next unread mails and reads on, as if they'd been there.
  Future<void> _readMore(
    Future<List<Mail>> Function(List<Mail> done) onMore, {
    bool skipped = false,
  }) async {
    _reader.speak('안 읽은 메일을 더 찾아볼게요.');
    final more = await onMore(_mails);
    // Stopped or left meanwhile.
    if (!mounted || !_auto) return;
    if (more.isEmpty) return _stopAtEnd(leave: true);
    final units = bundle(more);
    setState(() {
      // Past any trashed ones at the end.
      final start = _mails.length;
      _mails.addAll([for (final unit in units) ...unit]);
      for (final unit in units) {
        if (unit.length > 1) _bundles[unit.first] = unit;
      }
      _movedOn(skipped: skipped);
      _index = start;
    });
    _markShown();
    _read(next: true);
  }

  /// Says nothing is left; with [leave], back to the screen that opened
  /// this one, unless something was opened over it meanwhile.
  void _stopAtEnd({bool leave = false, String text = _end}) {
    if (leave) widget.onEnd?.call();
    setState(() => _auto = false);
    _unhear();
    _reader.speak(text).then((problem) {
      if (!leave || !mounted || problem == Reader.cut) return;
      if (ModalRoute.of(context)?.isCurrent != true) return;
      Navigator.of(context).pop();
    });
  }

  /// What the running read covers, for the card's "읽는 중" line.
  bool _whole = false;

  void _listen({required bool whole}) {
    _auto = widget.autoRead;
    _whole = whole;
    _read(whole: whole);
  }

  /// "그만" (or Gemma hearing one): stops, and with [leaveOnStop] goes back
  /// once that's been said.
  void _quit() {
    _stopReading();
    if (!widget.leaveOnStop) return;
    _reader.speak('알겠어요. 필요하면 다시 불러 주세요.').then((problem) {
      if (!mounted || problem == Reader.cut) return;
      if (ModalRoute.of(context)?.isCurrent != true) return;
      Navigator.of(context).pop();
    });
  }

  void _stopReading() {
    _answerWait?.cancel();
    _asking = null;
    _unhear();
    setState(() => _auto = false);
    _reader.stop();
  }

  /// A screen is open on top, so the mail's WebView is put away.
  bool _covered = false;

  /// When reading last moved on, and from which mail.
  DateTime? _movedAt;
  int _movedFrom = 0;

  void _movedOn({bool skipped = false}) {
    _movedAt = skipped ? null : DateTime.now();
    _movedFrom = _index;
  }

  /// The mail a command was meant for: right after reading moved on, while
  /// the next one's intro plays, still the one just finished.
  int _heardIndex() =>
      _movedAt != null &&
          DateTime.now().difference(_movedAt!) < const Duration(seconds: 6)
      ? _movedFrom
      : _index;

  /// "답장해 줘" while reading: back at mail [i] (the one heard), reading
  /// stops there and its reply opens, starting by taking what to say.
  void _voiceReply([int? i]) {
    final at = i ?? _index;
    final mail = _loaded[at] ?? _mails[at];
    if (!canReply(mail)) return;
    if (at != _index) setState(() => _index = at);
    _reply(mail, byVoice: true);
  }

  /// Opens the reply to [mail] over this screen; [byVoice] starts with
  /// dictating it.
  Future<void> _reply(Mail mail, {bool byVoice = false}) async {
    _stopReading();
    setState(() => _covered = true);
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ComposeScreen(
          onSent: widget.onSent,
          mail: mail,
          from: [...widget.from, '메일 내용'],
          speech: widget.speech,
          byVoice: byVoice,
          settings: widget.settings,
          signature: switch (widget.settings) {
            final s? => signatureOf(s),
            null => '',
          },
        ),
      ),
    );
    if (mounted) setState(() => _covered = false);
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final mail = _loaded[_index] ?? _mails[_index];
    // No voice to read with until it lands.
    final installing = ModelDownloads.current?.readInstalling;
    final replyable = canReply(mail);
    return AppPage(
      trail: [...widget.from, '메일 내용'],
      floating: replyable
          ? WritePill(
              '답장하기',
              icon: Icons.reply_rounded,
              onWrite: () => _reply(mail),
            )
          : null,
      children: [
        if (_deleting case final mail?) ...[
          VoiceCard(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${mail.from} 메일을 휴지통으로 옮길까요?',
                  style: const TextStyle(fontSize: 18, height: 1.5),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton(
                        onPressed: () => _deleteAnswered(true),
                        child: const Text('휴지통으로'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => _deleteAnswered(false),
                        child: const Text('취소'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
        ],
        if (_asking case final group?) ...[
          VoiceCard(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _question.isEmpty
                      ? '${bundleName(group)} ${group.length}건을 정리하고 있어요'
                      : _question,
                  style: const TextStyle(fontSize: 18, height: 1.5),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton(
                        onPressed: () => _answer(true),
                        child: const Text('네'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: FilledButton.tonal(
                        onPressed: () => _answer(false),
                        child: const Text('아니요'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
        ],
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: colors.surfaceContainer,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text(
            '${mail.source}, ${_index + 1} / ${_mails.length}',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: colors.primary,
            ),
          ),
        ),
        const SizedBox(height: 24),
        Text(
          mail.from,
          style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 6),
        Text(
          mail.subject,
          style: TextStyle(fontSize: 16, color: colors.onSurfaceVariant),
        ),
        if (mail.date case final date?) ...[
          const SizedBox(height: 4),
          Text(
            mailDateLabel(date, DateTime.now()),
            style: TextStyle(fontSize: 14, color: colors.onSurfaceVariant),
          ),
        ],
        const SizedBox(height: 16),
        Divider(color: colors.outlineVariant),
        const SizedBox(height: 16),
        // Summarising only the text part would cache a summary of it.
        if (mail.partial && _fetching.containsKey(_index))
          const Center(child: CircularProgressIndicator())
        else ...[
          _SummaryCard(
            mail,
            listen: (summaryReady) => _reader.speaking.value
                ? Row(
                    children: [
                      Expanded(
                        child: SizedBox(
                          height: 32,
                          child: AnimatedBuilder(
                            animation: _wave,
                            builder: (context, _) => CustomPaint(
                              painter: _WavePainter(
                                _wave.value,
                                colors.primary,
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Text(
                        widget.speech?.onSpeech == _onSpeech
                            ? '"다음" 하면 넘겨요'
                            : _whole
                            ? '전체 읽는 중'
                            : '요약 읽는 중',
                        style: TextStyle(color: colors.onSurfaceVariant),
                      ),
                      const SizedBox(width: 10),
                      FilledButton.icon(
                        // The theme's full-width minimum breaks inside a Row.
                        style: FilledButton.styleFrom(
                          minimumSize: const Size(0, 44),
                        ),
                        onPressed: _stopReading,
                        icon: const Icon(Icons.stop_rounded),
                        label: const Text('멈추기'),
                      ),
                    ],
                  )
                : Row(
                    children: [
                      Expanded(
                        child: FilledButton.icon(
                          // Reads the whole body anyway while there's no summary.
                          onPressed: summaryReady && installing == null
                              ? () => _listen(whole: false)
                              : null,
                          icon: const Icon(Icons.play_arrow_rounded),
                          label: Text(installing ?? '요약 듣기'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton.icon(
                          // Same box as the filled 요약 듣기 beside it.
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size.fromHeight(56),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                            side: BorderSide(color: colors.outlineVariant),
                            textStyle: const TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          onPressed: installing == null
                              ? () => _listen(whole: true)
                              : null,
                          icon: const Icon(Icons.play_arrow_rounded),
                          label: Text(
                            mail.length.isEmpty
                                ? '전체 듣기'
                                : '전체 듣기 ${mail.length}',
                          ),
                        ),
                      ),
                    ],
                  ),
          ),
          const SizedBox(height: 16),
          if (mail.html case final html? when !_covered)
            _MailHtml(html)
          else
            Text(mail.body, style: const TextStyle(fontSize: 18, height: 1.7)),
        ],
        // Room so the last line can scroll out from under the reply pill.
        const SizedBox(height: 104),
      ],
    );
  }
}

/// AI summary of [mail], written on the phone as it's read; offers the
/// model download the first time. [listen] builds the listen buttons
/// under it, told whether the summary is ready to read.
class _SummaryCard extends StatefulWidget {
  const _SummaryCard(this.mail, {required this.listen});
  final Mail mail;
  final Widget Function(bool summaryReady) listen;

  @override
  State<_SummaryCard> createState() => _SummaryCardState();
}

class _SummaryCardState extends State<_SummaryCard> {
  final _summarizer = Summarizer.instance;
  bool? _installed;
  String _text = '';
  bool _writing = false;
  Object? _error;
  StreamSubscription<String>? _sub;

  @override
  void initState() {
    super.initState();
    _summarizer.progress.addListener(_onProgress);
    _check();
  }

  @override
  void didUpdateWidget(_SummaryCard old) {
    super.didUpdateWidget(old);
    if (old.mail != widget.mail && _installed == true) _start();
  }

  @override
  void dispose() {
    _summarizer.progress.removeListener(_onProgress);
    _sub?.cancel();
    super.dispose();
  }

  /// A download started from another mail may finish while this one shows.
  void _onProgress() {
    if (_summarizer.progress.value == null && _installed == false) {
      _check();
    } else {
      setState(() {});
    }
  }

  Future<void> _check() async {
    final installed = await _summarizer.installed;
    if (!mounted) return;
    setState(() => _installed = installed);
    if (installed) _start();
  }

  void _start() {
    _sub?.cancel();
    setState(() {
      _text = '';
      _error = null;
      _writing = true;
    });
    _sub = _summarizer
        .summarize(widget.mail)
        .listen(
          (text) => setState(() => _text = text),
          onError: (Object e) {
            debugPrint('summary failed: $e');
            setState(() {
              _error = e;
              _writing = false;
            });
          },
          onDone: () => setState(() => _writing = false),
        );
  }

  Future<void> _download() async {
    try {
      await _summarizer.download();
    } catch (e) {
      debugPrint('summary model download failed: $e');
      _summarizer.failed = true;
      if (mounted) setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final hint = TextStyle(fontSize: 13, color: colors.onSurfaceVariant);
    final progress = _summarizer.progress.value;
    final done = _text.isNotEmpty && !_writing && _error == null;
    final Widget body;
    if (progress != null) {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('요약 모델 $progress% 받았어요. 앱을 닫아도 계속 받아요', style: hint),
          const SizedBox(height: 8),
          LinearProgressIndicator(value: progress / 100),
        ],
      );
    } else if (_installed == false) {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            !_summarizer.failed
                ? '요약 모델(${Summarizer.sizeLabel})을 한 번 받으면 폰 안에서 메일을 '
                      '요약해요. 와이파이에서 받아 주세요.'
                : '요약 모델을 받지 못했어요. 연결을 확인하고 다시 받아 주세요.',
            style: const TextStyle(fontSize: 15, height: 1.6),
          ),
          TextButton(onPressed: _download, child: const Text('요약 모델 받기')),
        ],
      );
    } else if (_error != null) {
      body = Row(
        children: [
          const Expanded(child: Text('요약하지 못했어요')),
          TextButton(onPressed: _start, child: const Text('다시 시도')),
        ],
      );
    } else if (_text.isEmpty) {
      body = Text(_installed == null ? '' : '요약하는 중…', style: hint);
    } else {
      body = Text(_text, style: const TextStyle(fontSize: 17, height: 1.6));
    }
    return VoiceCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('AI 요약', style: hint),
          const SizedBox(height: 8),
          body,
          const SizedBox(height: 14),
          widget.listen(done),
        ],
      ),
    );
  }
}

/// Renders a mail's HTML as its sender laid it out, images included, as
/// tall as the mail so the page scrolls as one. The mail's own scripts are
/// blocked and links open in the browser, never inside the app.
class _MailHtml extends StatefulWidget {
  const _MailHtml(this.html);
  final String html;

  @override
  State<_MailHtml> createState() => _MailHtmlState();
}

class _MailHtmlState extends State<_MailHtml> {
  /// Content height once the page has loaded; a placeholder until then.
  double _height = 520;

  // JavaScript is on only so the app can measure the page; the CSP in
  // [_page] keeps every script inside the mail from running.
  late final _web = WebViewController()
    ..setJavaScriptMode(JavaScriptMode.unrestricted)
    ..setNavigationDelegate(
      NavigationDelegate(
        // shortcut: images still loading after this can widen the page, so
        // it is measured again twice; a load listener would need a script.
        onPageFinished: (_) {
          _measure();
          for (final s in const [1, 3]) {
            Future.delayed(Duration(seconds: s), () {
              if (mounted) _measure();
            });
          }
        },
        onNavigationRequest: (request) {
          if (!request.url.startsWith('http')) {
            return NavigationDecision.navigate;
          }
          launchUrl(Uri.parse(request.url));
          return NavigationDecision.prevent;
        },
      ),
    );

  // Mails are designed on white, so they keep a white page of their own
  // inside the dark app instead of being recoloured.
  String get _page =>
      '<!doctype html><html><head><meta charset="utf-8">'
      '<meta http-equiv="Content-Security-Policy" content="script-src \'none\'">'
      '<meta name="viewport" content="width=device-width, initial-scale=1">'
      '<style>html,body{margin:0;background:#fff;color:#111}'
      'body{padding:16px;font:15px/1.6 -apple-system,sans-serif;'
      'overflow-wrap:anywhere}img{max-width:100%;height:auto}</style>'
      '</head><body>${widget.html}</body></html>';

  // Newsletters laid out at a fixed width (often 600–700px) ran off the
  // right edge; shrink those to the screen width, as mail apps do. The
  // widest element counts too: a mail's own overflow:hidden box hid its
  // table from scrollWidth. 16 is the body's right padding. Undoes an
  // earlier fit first, since it runs again once late images widen the page.
  static const _fitAndMeasure =
      "(function(){var b=document.body;b.style.transform='';b.style.width='';"
      'var w=window.innerWidth,s=b.scrollWidth;'
      "document.querySelectorAll('body *').forEach(function(e){"
      'var r=Math.ceil(e.getBoundingClientRect().right)+16;if(r>s)s=r;});'
      'if(s<=w+1)return b.scrollHeight;var k=w/s;'
      "b.style.boxSizing='border-box';b.style.width=s+'px';"
      "b.style.transformOrigin='0 0';b.style.transform='scale('+k+')';"
      "document.documentElement.style.overflowX='hidden';"
      'return b.scrollHeight*k;})()';

  Future<void> _measure() async {
    try {
      // The body, not the document: the document is never shorter than the
      // box itself, so a short mail kept the placeholder height.
      final result = await _web.runJavaScriptReturningResult(_fitAndMeasure);
      final height = double.tryParse('$result');
      if (height == null || !mounted) return;
      // shortcut: past ~15000 device pixels a WebView texture can fail to
      // draw, so very long mails scroll inside the box; paginate if needed.
      final max = 15000 / MediaQuery.devicePixelRatioOf(context);
      setState(() => _height = height.clamp(120, max));
    } catch (e) {
      debugPrint('mail height probe failed: $e');
    }
  }

  @override
  void initState() {
    super.initState();
    _web.loadHtmlString(_page);
  }

  // "다음 메일" reuses this widget with the next mail's HTML.
  @override
  void didUpdateWidget(_MailHtml old) {
    super.didUpdateWidget(old);
    if (old.html != widget.html) _web.loadHtmlString(_page);
  }

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(14),
    child: SizedBox(
      height: _height,
      child: WebViewWidget(controller: _web),
    ),
  );
}

/// Bars whose heights ripple left to right, like the design's waveform.
class _WavePainter extends CustomPainter {
  _WavePainter(this.t, this.color);
  final double t;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const bars = 28;
    final gap = size.width / bars;
    final paint = Paint()
      ..color = color
      ..strokeWidth = math.min(4, gap * 0.5)
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < bars; i++) {
      final phase = (i / bars + t) * 2 * math.pi;
      final h =
          size.height *
          (0.2 +
              0.8 *
                  (0.5 + 0.5 * math.sin(phase * 2) * math.cos(i * 1.7)).abs());
      final x = gap * (i + 0.5);
      canvas.drawLine(
        Offset(x, (size.height - h) / 2),
        Offset(x, (size.height + h) / 2),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(_WavePainter old) => old.t != t;
}

/// The mail [step] away from [at] (1 on, -1 back), passing over [trashed]
/// ones; null when there is none that way.
int? stepPast(List<Mail> mails, int at, int step, Set<Mail> trashed) {
  for (var i = at + step; i >= 0 && i < mails.length; i += step) {
    if (!trashed.contains(mails[i])) return i;
  }
  return null;
}
