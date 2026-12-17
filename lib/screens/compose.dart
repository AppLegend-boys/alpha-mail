import 'dart:async';

import 'package:flutter/material.dart';

import '../mail/mail.dart';
import '../mail/mail_account.dart';
import '../mail/profile.dart';
import '../mail/summary.dart';
import '../mail/tone.dart';
import '../voice/commands.dart';
import '../voice/model_downloads.dart';
import '../voice/reply_draft.dart';
import '../voice/speech.dart';
import '../voice/tts.dart';
import '../widgets.dart';
import 'help.dart';
import 'mail_view.dart' show tight;
import 'settings.dart';

enum SendAnswer { yes, no, again, unclear }

// ponytail: keyword match like home's commands. "보내지 마" is checked as a
// no first, and a yes is only a short one said alone: "보내면 안 돼" or
// "보내지 말고 고쳐 줘" must never send.
final _no = RegExp(r'취소|그만|나중|아니|말아|보내지\s*마');
final _again = RegExp(r'다시');

/// Mail domains offered after the recipient's ID, most used in Korea first.
const _domains = [
  'naver.com',
  'gmail.com',
  'daum.net',
  'hanmail.net',
  'kakao.com',
  'nate.com',
  'outlook.com',
];
final _yes = RegExp(r'^(응|네|예)?(보내|보내요|보내줘|보내주세요)?[.!?]?$');

/// Reads the answer to 보낼까요?. Only a clear yes sends.
SendAnswer sendAnswer(String said) => _no.hasMatch(said)
    ? SendAnswer.no
    : _again.hasMatch(said)
    ? SendAnswer.again
    // Not empty: the pattern's parts are all optional.
    : said.trim().isNotEmpty && _yes.hasMatch(tight(said))
    ? SendAnswer.yes
    : SendAnswer.unclear;

/// Where the voice flow is: the app talking, the user dictating, Gemma
/// writing the reply, a blank asked, the user answering 보낼까요?, or the
/// mail going out.
enum _Step { idle, talking, dictating, drafting, filling, confirming, sending }

/// 04 — writes a new mail, or with [mail] a reply to it; nothing is sent
/// without a clear yes.
class ComposeScreen extends StatefulWidget {
  const ComposeScreen({
    super.key,
    required this.from,
    this.mail,
    this.accounts = const [],
    this.account,
    this.speech,
    this.byVoice = false,
    this.signature = '',
    this.settings,
    this.onSent,
  });

  /// Once sent and closed: shows the sent mail list.
  final VoidCallback? onSent;

  final List<String> from;

  /// The mail being answered; null for a new mail.
  final Mail? mail;

  /// Accounts a new mail can go from, starting at [account].
  final List<MailAccount> accounts;
  final MailAccount? account;

  /// The recogniser for writing by voice; null hides the mic.
  final Recognizer? speech;

  /// Starts by asking for the body aloud and writing down the answer.
  final bool byVoice;

  /// The user's signature at the end of a handed-over draft: dictation goes
  /// above it and the read-back skips it.
  final String signature;

  /// Tone and closing for a reply Gemma writes from what was dictated;
  /// null keeps the dictation as it is.
  final AppSettings? settings;

  @override
  State<ComposeScreen> createState() => _ComposeScreenState();
}

class _ComposeScreenState extends State<ComposeScreen> {
  final _reader = Reader.instance;
  late final _to = TextEditingController(text: widget.mail?.address);

  /// Picked from the menu beside 받는 사람, joined to the ID at send time.
  String? _domain;

  /// The recipient: the field as typed, plus [_domain] when it holds only an
  /// ID.
  String get _address {
    final typed = _to.text.trim();
    return typed.isEmpty || typed.contains('@') || _domain == null
        ? typed
        : '$typed@$_domain';
  }

  late final _subject = TextEditingController(
    text: switch (widget.mail?.subject) {
      null => '',
      final s => replySubject(s),
    },
  );
  late final _body = TextEditingController(text: widget.mail?.draft);
  late MailAccount? _sender =
      widget.mail?.account ?? widget.account ?? widget.accounts.firstOrNull;

  _Step _step = _Step.idle;

  /// Blanks like `[시간]` the body must lose before it can go.
  List<String> _open = const [];

  /// Blanks of Gemma's draft still to ask, and misses on the one asked.
  List<Blank> _asking = const [];
  int _misses = 0;

  /// The body before dictating, so 다시 can start over from it.
  String _base = '';

  /// Why the voice flow stopped, shown until it starts again.
  String? _note;

  /// Times 보낼까요? was asked again after an answer it didn't
  /// understand.
  int _asked = 0;

  /// The body came from dictating, so the mic picks up at
  /// 보낼까요? instead of asking for the body again.
  bool _dictated = false;

  /// How long the mic has heard nothing, to tell when the user is done.
  Duration _quiet = Duration.zero;
  Timer? _ticker;
  static const _tick = Duration(milliseconds: 400);

  /// Home's command handler, given back when the voice flow ends.
  VoidCallback? _homeOnSpeech;

  /// Set once 보냈어요 is said, so closing the screen doesn't cut it off.
  bool _keepVoice = false;

  Recognizer? get _speech => widget.speech;

  @override
  void initState() {
    super.initState();
    _speech?.addListener(_redraw);
    ModelDownloads.current?.addListener(_redraw);
    if (widget.byVoice) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _dictate());
    }
  }

  @override
  void dispose() {
    ModelDownloads.current?.removeListener(_redraw);
    _release();
    _speech?.removeListener(_redraw);
    if (!_keepVoice) _reader.stop();
    _to.dispose();
    _subject.dispose();
    _body.dispose();
    super.dispose();
  }

  void _redraw() => setState(() {});

  void _snack(String text) => showProblem(context, text);

  /// Takes the mic's speech callback from home, which would otherwise hear
  /// "응" in the reply as its own command.
  void _take() {
    final s = _speech!;
    if (s.onSpeech == _onSpeech) return;
    _homeOnSpeech = s.onSpeech;
    s.onSpeech = _onSpeech;
  }

  /// Stops listening and gives the mic back to home.
  void _release() {
    _ticker?.cancel();
    _ticker = null;
    final s = _speech;
    if (s == null || s.onSpeech != _onSpeech) return;
    s.onSpeech = _homeOnSpeech;
    // Home shows whatever is in heard as its own bubble, so leave it empty;
    // after the stop, which would otherwise set "잘 듣지 못했어요".
    if (s.listening) {
      s.toggleListening().whenComplete(() => s.clear(dropPending: true));
    } else {
      s.clear(dropPending: true);
    }
  }

  Future<void> _mute() async {
    final s = _speech!;
    if (s.listening) await s.toggleListening();
  }

  /// Says [text] before the mic goes on, so it doesn't hear the app.
  /// False if the flow was stopped meanwhile.
  Future<bool> _say(String text) async {
    setState(() => _step = _Step.talking);
    final problem = await _reader.speak(text);
    if (!mounted || _step != _Step.talking || problem == Reader.cut) {
      return false;
    }
    // No voice: the status card shows the same words, so carry on.
    if (problem != null) _snack(problem);
    return true;
  }

  Future<void> _listen(_Step step) async {
    final s = _speech!;
    _quiet = Duration.zero;
    setState(() => _step = step);
    if (!s.listening) await s.toggleListening();
    if (!mounted || _step != step) return;
    if (!s.listening) return _stop(s.status);
    _ticker ??= Timer.periodic(_tick, _onTick);
  }

  /// The voice flow: asks for the mail, writes down what is said, reads it
  /// back and sends it only on a clear yes.
  Future<void> _dictate() async {
    final s = _speech;
    if (s == null || !s.loaded || s.busy) {
      return _snack('음성 모델을 준비하고 있어요. 잠시 뒤에 다시 눌러 주세요.');
    }
    _reader.stop();
    _take();
    _note = null;
    _asked = 0;
    if (_dictated && _body.text.trim().isNotEmpty) return _confirm();
    _base = _body.text.trim();
    if (!await _say(
      widget.mail == null
          ? '메일 내용을 말씀해 주세요.'
          // Whose reply it is, so one opened at the wrong mail is heard.
          : '${replyElsewhereWarning(_address, widget.mail)}'
                '${recipientForSpeech(_address, answering: widget.mail)}에게 '
                '보낼 답장 내용을 말씀해 주세요.',
    )) {
      return;
    }
    await _listen(_Step.dictating);
  }

  void _onSpeech() {
    final s = _speech!;
    switch (_step) {
      case _Step.dictating:
        _body.text = addDictation(_base, s.heard, widget.signature);
        if (s.heard.isNotEmpty) _dictated = true;
      case _Step.confirming when s.heard.isNotEmpty:
        _answer(s.heard);
      default:
    }
  }

  void _onTick(Timer _) {
    final s = _speech!;
    if (!s.listening) return;
    _quiet = s.hearing || s.partial == '…' ? Duration.zero : _quiet + _tick;
    switch (_step) {
      // A 2-second pause after the last sentence ends the dictation.
      case _Step.dictating
          when s.heard.isNotEmpty && _quiet >= const Duration(seconds: 2):
        _draft(s.heard);
      case _Step.dictating when _quiet >= const Duration(seconds: 8):
        _stopSaying('잘 듣지 못했어요. 마이크를 눌러 다시 말씀해 주세요.');
      case _Step.filling
          when s.heard.isNotEmpty && _quiet >= const Duration(seconds: 2):
        _fill(s.heard);
      case _Step.filling when _quiet >= const Duration(seconds: 8):
        _fill('');
      case _Step.confirming when _quiet >= const Duration(seconds: 8):
        _stopSaying('대답이 없어서 보내지 않았어요.');
      default:
    }
  }

  /// A reply said aloud: Gemma writes it up with a `[blank]` for each fact
  /// not said, the blanks are asked, then it's read back. Without Gemma, or
  /// when its draft is unusable, the dictation stays as it was.
  Future<void> _draft(String said) async {
    final mail = widget.mail;
    final settings = widget.settings;
    setState(() => _step = _Step.drafting);
    await _mute();
    // A new mail, or a screen opened without settings: dictation as ever.
    if (mail == null || settings == null) return _confirm();
    // Said, not just shown: the user may not be looking at the card.
    if (!await Summarizer.instance.installed) {
      return _confirm(lead: '요약 모델을 받기 전이라 말씀하신 그대로 적었어요.');
    }
    ReplyDraft? draft;
    // A second try with the same prompt: a bad first draft is often a fluke.
    for (var i = 0; i < 2 && draft == null; i++) {
      if (!mounted || _step != _Step.drafting) return;
      try {
        final raw = await Summarizer.instance.complete(
          replyPrompt(
            mail,
            said,
            tone: toneFor(settings),
            greeting: replyGreeting(settings),
            closing: closingPhrase(settings.closing),
          ),
        );
        draft = parseReplyDraft(raw.replaceAll('\r\n', '\n'));
      } catch (e) {
        debugPrint('Gemma could not write the reply: $e');
      }
      if (replyDraftProblem(draft) case final problem?) {
        debugPrint('Reply draft rejected: $problem');
        draft = null;
      }
    }
    if (!mounted || _step != _Step.drafting) return;
    if (draft == null) {
      return _confirm(lead: '초안을 쓰지 못해서 말씀하신 그대로 적었어요.');
    }
    _body.text = withSignature(draft.text, widget.signature);
    _open = blanksIn(draft.text);
    _asking = draft.blanks;
    if (_asking.length > 3) return _stopSaying('빈칸이 많아서 직접 채워 주세요.');
    if (_asking.isEmpty) return _drafted();
    _misses = 0;
    _askBlank('초안을 작성했어요. ${_asking.first.question}');
  }

  Future<void> _askBlank(String question) async {
    setState(() => _step = _Step.talking);
    await _mute();
    if (!mounted || _step != _Step.talking) return;
    if (!await _say(question)) return;
    await _listen(_Step.filling);
  }

  /// Puts [said] where the blank asked stands; "몰라" or a second miss
  /// leaves the rest to the keyboard.
  Future<void> _fill(String said) async {
    final quick = quickCommand(said, confirming: true);
    if (quick == Quick.stop || quick == Quick.cancel || isDontKnow(said)) {
      return _stopSaying('빈칸을 직접 채워 주세요.');
    }
    // "요" alone cleans to nothing, "음" is a hesitation: a miss, never a fill.
    if (cleanAnswer(said).isEmpty || isFiller(said)) {
      if (++_misses >= 2) return _stopSaying('빈칸을 직접 채워 주세요.');
      return _askBlank('잘 들리지 않았어요. ${_asking.first.question}');
    }
    _body.text = fillBlank(_body.text, _asking.first.label, said);
    _asking = _asking.skip(1).toList();
    _misses = 0;
    if (_asking.isEmpty) return _drafted();
    _askBlank(_asking.first.question);
  }

  /// The draft is written: voice mode, used without looking, asks
  /// 보낼까요? (a bare yes only); otherwise it waits for the button.
  void _drafted() => widget.settings?.screenMode == 'voice'
      ? _confirm()
      : _stopSaying('초안을 띄웠어요. 확인하고 보내기를 눌러 주세요.');

  /// [lead] says first why the body is as it is.
  Future<void> _confirm({String lead = ''}) async {
    setState(() => _step = _Step.talking);
    await _mute();
    if (!mounted || _step != _Step.talking) return;
    if (_address.isEmpty) {
      return _stopSaying('받는 사람 주소를 입력해 주세요.');
    }
    // The recipient is read out too: a misheard name must not slip by.
    final to = recipientForSpeech(_address, answering: widget.mail);
    final whole = _body.text.trim();
    final body = stripSignature(whole, widget.signature);
    if (!await _say(
      '$lead ${replyElsewhereWarning(_address, widget.mail)}'
      '$to에게 이렇게 보낼게요. $body. '
      '${body == whole ? '' : '서명은 자동으로 붙어요. '}'
      '보낼까요? 보내, 다시, 취소 중에 말씀해 주세요.',
    )) {
      return;
    }
    await _listen(_Step.confirming);
  }

  /// Every branch moves [_step] on at once, so the same answer is never
  /// handled twice.
  void _answer(String said) {
    switch (sendAnswer(said)) {
      case SendAnswer.no:
        _stopSaying('보내지 않았어요. 고치거나 보내기를 눌러 주세요.');
      case SendAnswer.again:
        _body.text = _base;
        _retry('다시 말씀해 주세요.', _Step.dictating);
      case SendAnswer.yes:
        setState(() => _step = _Step.sending);
        _mute().then((_) => _send(byVoice: true));
      case SendAnswer.unclear when ++_asked > 2:
        _stopSaying('대답을 알아듣지 못해서 보내지 않았어요.');
      case SendAnswer.unclear:
        _retry('보내, 다시, 취소 중에 말씀해 주세요.', _Step.confirming);
    }
  }

  Future<void> _retry(String prompt, _Step next) async {
    setState(() => _step = _Step.talking);
    await _mute();
    if (!mounted || _step != _Step.talking) return;
    if (!await _say(prompt)) return;
    await _listen(next);
  }

  /// Ends the voice flow, leaving what was written for the user to edit.
  void _stop([String? note]) {
    _release();
    _reader.stop();
    setState(() {
      _step = _Step.idle;
      _note = note;
    });
  }

  /// Typing fixes what the note complained about, so it goes.
  void _edited(String _) {
    if (_note != null) setState(() => _note = null);
  }

  /// [_stop], saying why aloud: the user may not be looking.
  void _stopSaying(String note) {
    _stop(note);
    _reader.speak(withoutCode(note));
  }

  Future<void> _send({bool byVoice = false}) async {
    final sender = _sender;
    final to = _address;
    final messenger = ScaffoldMessenger.of(context);
    void fail(String message) {
      if (byVoice) return _stopSaying(message);
      _stop(message);
      _snack(message);
    }

    if (openBlank(_body.text, _open)) {
      final open = _open.firstWhere(_body.text.contains);
      return fail('빈칸 $open을 채워 주세요.');
    }
    if (sender == null) {
      // The example mails have no account to send from.
      if (byVoice) {
        _stopSaying('예시 메일이라 실제로 보내지 않았어요.');
        _keepVoice = true;
      }
      Navigator.pop(context);
      messenger.showSnackBar(
        const SnackBar(content: Text('예시 메일이라 실제로 보내지 않았어요')),
      );
      return;
    }
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(to)) {
      return fail('받는 사람 메일 주소를 확인해 주세요.');
    }
    if (_body.text.trim().isEmpty) return fail('보낼 내용이 없어요.');
    _release();
    setState(() => _step = _Step.sending);
    try {
      await sender.send(
        to: to,
        subject: _subject.text.trim(),
        text: _body.text.trim(),
        replyTo: widget.mail,
      );
    } catch (error) {
      debugPrint('Send failed: $error');
      if (mounted) fail('보내지 못했어요. ${mailError(sender.service, error)}');
      return;
    }
    if (byVoice) {
      _keepVoice = true;
      _reader.speak('보냈어요.');
    }
    messenger.showSnackBar(const SnackBar(content: Text('보냈어요')));
    if (!mounted) return;
    Navigator.pop(context);
    widget.onSent?.call();
  }

  /// What the status card says, or null to hide it.
  (String, String)? get _status => switch (_step) {
    _Step.talking => ('잠시만요', '안내가 끝나면 말씀해 주세요'),
    _Step.dictating => ('듣고 있어요', '다 말씀하시고 잠시 멈추면 읽어 드려요'),
    _Step.drafting => ('답장 쓰는 중', '잠시만요'),
    _Step.filling => ('빈칸 채우는 중', '"몰라" 하면 직접 채워요'),
    _Step.confirming => ('보낼까요?', '"보내", "다시", "취소"로 말씀해 주세요'),
    _Step.sending => ('보내는 중이에요', _address),
    _Step.idle => switch (_note) {
      final note? => (note, '마이크를 누르면 다시 말로 쓸 수 있어요'),
      null => null,
    },
  };

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final reply = widget.mail != null;
    final running = _step != _Step.idle;
    // Talking reads the draft back, which needs the read voice.
    final installing = ModelDownloads.current?.readInstalling;
    final canTalk = _speech?.loaded == true && installing == null;
    const text = TextStyle(fontSize: 16);
    const bare = InputDecoration.collapsed(hintText: '');
    return AppPage(
      trail: [...widget.from, reply ? '답장' : '메일 작성'],
      floating: WritePill(
        _step == _Step.sending ? '보내는 중' : '보내기',
        icon: Icons.send_rounded,
        onWrite: () {
          if (_step != _Step.sending) _send();
        },
        onVoice: running
            ? _stop
            : canTalk
            ? _dictate
            : null,
        voiceIcon: running ? Icons.stop_rounded : Icons.mic_none_rounded,
        voiceLabel: running ? '멈추기' : installing ?? '말로 쓰기',
      ),
      children: [
        if (_status case (final title, final hint)) ...[
          VoiceCard(
            // Ink-tinted while the voice flow runs, as mockup B's 듣고 있어요.
            color: running ? colors.primaryContainer : null,
            child: Semantics(
              liveRegion: true,
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          hint,
                          style: TextStyle(color: colors.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                  if (_speech?.listening == true && running)
                    Icon(Icons.circle, size: 12, color: colors.primary),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
        ],
        // The headers and the body in one white group, a line per header,
        // like a mail app's compose screen.
        MenuGroup(
          indent: 16,
          bottom: 0,
          children: [
            for (final (label, field) in [
              (
                '보내는 사람',
                !reply && widget.accounts.length > 1
                    ? DropdownButton<MailAccount>(
                        value: _sender,
                        isDense: true,
                        isExpanded: true,
                        underline: const SizedBox(),
                        style: text.copyWith(color: colors.onSurface),
                        items: [
                          for (final a in widget.accounts)
                            DropdownMenuItem(value: a, child: Text(a.address)),
                        ],
                        onChanged: (a) => setState(() => _sender = a),
                      )
                    : Text(_sender?.address ?? '예시 계정', style: text),
              ),
              (
                '받는 사람',
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        contextMenuBuilder: appContextMenu,
                        controller: _to,
                        style: text,
                        keyboardType: TextInputType.emailAddress,
                        onChanged: (typed) {
                          // A typed @ means a whole address; the menu steps aside.
                          setState(() {
                            if (typed.contains('@')) _domain = null;
                          });
                          _edited(typed);
                        },
                        decoration: bare.copyWith(
                          hintText: _domain == null ? '메일 주소' : '아이디',
                        ),
                      ),
                    ),
                    // The field keeps the ID; the address after @ sits here
                    // until sending. Empty means 직접 입력. Hidden while the
                    // field holds a whole address, as a reply's does.
                    if (!_to.text.contains('@'))
                      PopupMenuButton<String>(
                        tooltip: '@ 뒤 주소 고르기',
                        onSelected: (domain) {
                          // 직접 입력 puts the whole address in the field to edit;
                          // a domain keeps only the ID.
                          final typed = domain.isEmpty
                              ? _address
                              : _to.text.trim().split('@').first;
                          _to.value = TextEditingValue(
                            text: typed,
                            selection: TextSelection.collapsed(
                              offset: typed.length,
                            ),
                          );
                          setState(
                            () => _domain = domain.isEmpty ? null : domain,
                          );
                          _edited(typed);
                        },
                        itemBuilder: (_) => [
                          for (final d in _domains)
                            PopupMenuItem(value: d, child: Text('@$d')),
                          const PopupMenuItem(value: '', child: Text('직접 입력')),
                        ],
                        child: Padding(
                          padding: const EdgeInsets.only(left: 8),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                _domain == null ? '@주소' : '@$_domain',
                                style: _domain == null
                                    ? TextStyle(
                                        fontSize: 15,
                                        color: colors.onSurfaceVariant,
                                      )
                                    : text,
                              ),
                              Icon(
                                Icons.arrow_drop_down_rounded,
                                color: colors.onSurfaceVariant,
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              (
                '제목',
                TextField(
                  contextMenuBuilder: appContextMenu,
                  controller: _subject,
                  style: text,
                  onChanged: _edited,
                  decoration: bare,
                ),
              ),
            ])
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 14,
                ),
                child: Row(
                  children: [
                    SizedBox(
                      width: 84,
                      child: Text(
                        label,
                        style: TextStyle(
                          fontSize: 15,
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ),
                    Expanded(child: field),
                  ],
                ),
              ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: TextField(
                contextMenuBuilder: appContextMenu,
                controller: _body,
                minLines: 8,
                maxLines: null,
                keyboardType: TextInputType.multiline,
                onChanged: _edited,
                style: const TextStyle(fontSize: 17, height: 1.6),
                decoration: bare.copyWith(hintText: '내용을 입력하세요'),
              ),
            ),
          ],
        ),
        // Room so the last line can scroll out from under the send pill.
        const SizedBox(height: 104),
      ],
    );
  }
}
