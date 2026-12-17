import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../bluetooth.dart';
import '../mail/mail.dart';
import '../mail/mail_account.dart';
import '../mail/summary.dart';
import '../mail/mail_inbox.dart';
import '../mail/profile.dart';
import '../voice/model_downloads.dart';
import '../voice/speech.dart';
import '../voice/commands.dart';
import '../voice/tts.dart';
import '../widgets.dart';
import 'compose.dart';
import 'connect.dart';
import 'help.dart';
import 'mail_list.dart';
import 'mail_view.dart';
import 'onboarding.dart';
import 'settings.dart';
import 'voice_home.dart';
import 'ai_models.dart';
import 'voice_settings.dart';

/// Voice home: a tile per account's unread count, the mic dock, and the
/// menu. Speech, downloads and mail live in their own classes; this screen
/// wires them up.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _speech = Recognizer();
  late final _downloads = ModelDownloads(
    onDone: (m) async {
      if (m is SpeechModel) await _speech.switchWhenFree(m);
      _autoRun(); // It waited for the read voice too.
    },
  );
  final _inbox = MailInbox();
  final _content = GlobalKey<NavigatorState>();
  AppSettings _settings = const AppSettings();
  bool _opening = false;

  /// Saying "읽어드릴까요?" before the mic turns on.
  bool _asking = false;

  /// Dock tab lit up; [_push] sets it, and it goes back to home once that
  /// screen closes.
  String _section = 'home';

  /// Bumped per [_push], so a screen closing after another menu item has
  /// opened leaves the newer highlight alone.
  int _pushes = 0;

  /// Screens [_push] has open over home; while any are, system back pops
  /// them instead of leaving the app.
  int _open = 0;

  /// The first-run onboarding is open; the dock hides, since its tabs go
  /// home and would close it without a skip.
  bool _onboarding = false;

  /// The screen [_push] opened last, for [_reopen].
  Route<void>? _top;

  /// Redraws on the hour so the greeting and date don't go stale.
  Timer? _clock;

  void _tickClock() =>
      _clock = Timer(Duration(minutes: 60 - DateTime.now().minute), () {
        if (!mounted) return;
        setState(() {});
        _tickClock();
      });

  /// 자동 실행: Bluetooth changes, coming back to the app, and the model
  /// and mail being ready each check whether it's time to ask.
  StreamSubscription<void>? _bluetooth;
  AppLifecycleListener? _lifecycle;
  bool _mailLoaded = false;
  bool _autoChecking = false;

  /// Bumped to make the voice mode home ask, like a tap on its mic.
  int _autoAsks = 0;

  @override
  void initState() {
    super.initState();
    for (final state in [_speech, _downloads, _inbox]) {
      state.addListener(_rebuild);
    }
    _inbox.addListener(_syncOwnAddresses);
    if (!isDesktop) {
      _bluetooth = Bluetooth.changes.listen((_) => _autoRun(), onError: (_) {});
      _lifecycle = AppLifecycleListener(onResume: _autoRun);
      _speech.addListener(_autoRun);
      _inbox.addListener(_autoRun);
    }
    _speech.onSpeech = _checkCommand;
    _speech.addListener(_keepAwake);
    Reader.instance.speaking.addListener(_keepAwake);
    _tickClock();
    // Desktop starts with mail only: no recogniser, no model downloads.
    if (!isDesktop) _init();
    _loadMail();
    AppSettings.load().then((settings) async {
      if (!mounted) return;
      setState(() => _settings = settings);
      _syncOwnAddresses();
      Reader.instance.voice.value = settings.readVoice;
      _inbox.checkEvery(settings.checkMinutes);
      if (!isDesktop) applyMobileData(settings.mobileData);
      // Only here, once: saves from the onboarding itself don't reopen it.
      // Before _autoRun, so [_open] already holds it back.
      // Skipped before its model step, the onboarding never asked.
      if (!settings.onboarded) {
        _openOnboarding();
      } else if (!isDesktop) {
        // Awaited, so 자동 실행 doesn't talk over the question.
        await askModelNetwork(
          context,
          settings,
          _saveSettings,
          summary: Summarizer.instance,
        );
        if (!mounted) return;
      }
      _autoRun();
    });
  }

  /// Over home until finished, skipped or backed out of (then it comes back
  /// next launch); [_push] counts it in [_open], so 자동 실행 waits.
  Future<void> _openOnboarding() async {
    setState(() => _onboarding = true);
    await _push(
      // Rebuilt as accounts are linked, so step 3 and 4 see them.
      ListenableBuilder(
        listenable: _inbox,
        builder: (context, _) => OnboardingScreen(
          settings: _settings,
          onChanged: _saveSettings,
          accounts: _inbox.accounts,
          onConnect: () => _push(_providerScreen(const ['처음 설정'])),
          // Its own route's navigator, whichever [_push] used.
          onDone: () => Navigator.of(context).pop(),
          downloads: isDesktop ? null : _downloads,
        ),
      ),
    );
    if (mounted) setState(() => _onboarding = false);
  }

  void _saveSettings(AppSettings settings) {
    if (!isDesktop && settings.mobileData != _settings.mobileData) {
      applyMobileData(
        settings.mobileData,
        reschedule: settings.mobileData == true,
      );
    }
    setState(() => _settings = settings);
    settings.save();
    _syncOwnAddresses();
    Reader.instance.voice.value = settings.readVoice;
    _inbox.checkEvery(settings.checkMinutes);
  }

  /// A screen's copy of the settings, taken when it opened: 자동 실행 may
  /// have run since, and the screen must not take that back.
  void _saveFromScreen(AppSettings settings) =>
      _saveSettings(settings.copyWith(autoRanOn: _settings.autoRanOn));

  /// 자동 실행: once a day, asks about the unread mail by itself when the
  /// chosen Bluetooth device is connected and home is up and idle.
  Future<void> _autoRun() async {
    final settings = _settings;
    if (!mounted ||
        _autoChecking ||
        !settings.autoRunDue(DateTime.now()) ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed ||
        _open > 0 ||
        !_mailLoaded ||
        _inbox.loading ||
        !_speech.loaded ||
        _downloads.readInstalling != null ||
        _speech.busy ||
        _speech.listening ||
        _asking ||
        Reader.instance.speaking.value) {
      return;
    }
    _autoChecking = true;
    final connected = await Bluetooth.connected();
    _autoChecking = false;
    if (!mounted ||
        _settings != settings ||
        !connected.contains(settings.autoDevice)) {
      return;
    }
    _saveSettings(
      settings.copyWith(autoRanOn: AppSettings.dayKey(DateTime.now())),
    );
    if (_settings.screenMode == 'voice') {
      setState(() => _autoAsks++);
    } else {
      _talk();
    }
  }

  void _rebuild() => setState(() {});

  Timer? _sleep;
  bool _awake = false;

  /// Keeps the screen on while the mic listens or a mail is read aloud:
  /// voice use has no touches, so the phone took it for idle. The phone's
  /// own timeout counts from the last touch, so letting go at once could
  /// blank the screen in the short gap between a question and listening.
  void _keepAwake() {
    if (_speech.listening || Reader.instance.speaking.value) {
      _sleep?.cancel();
      _sleep = null;
      // The recogniser notifies on every partial word; enable just once.
      if (!_awake) WakelockPlus.enable();
      _awake = true;
    } else if (_awake) {
      _awake = false;
      _sleep ??= Timer(const Duration(seconds: 30), WakelockPlus.disable);
    }
  }

  Future<void> _init() async {
    // A downloader that fails to start still leaves the models on the phone
    // usable.
    try {
      await _downloads.init();
    } catch (error) {
      debugPrint('Model downloads not started: $error');
    }
    await _speech.start();
    await _downloads.refreshOnPhone();
  }

  Future<void> _loadMail() async {
    try {
      await _inbox.load();
      _mailLoaded = true;
      _autoRun();
    } catch (_) {
      // Without this the accounts just looked unlinked, as if they were lost.
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            duration: const Duration(seconds: 10),
            content: Text(
              // Only macOS asks before the app may read its keychain item.
              Platform.isMacOS
                  ? '키체인 접근이 허용되지 않아 저장된 메일 계정을 불러오지 못했어요. '
                        '앱을 다시 켜고 허락 창에서 [항상 허용]을 눌러 주세요.'
                  : '저장된 메일 계정을 불러오지 못했어요. 앱을 다시 켜 주세요.',
            ),
          ),
        );
      }
    }
  }

  /// Hands the voice the user's addresses and call name, so it says their
  /// name or "내 메일 주소" for them.
  void _syncOwnAddresses() {
    Reader.instance.ownAddresses = {
      for (final a in _inbox.accounts) a.address.toLowerCase(),
    };
    Reader.instance.callName = callName(_settings.fullName);
  }

  @override
  void dispose() {
    _inbox.removeListener(_syncOwnAddresses);
    _bluetooth?.cancel();
    _lifecycle?.dispose();
    Reader.instance.speaking.removeListener(_keepAwake);
    _sleep?.cancel();
    WakelockPlus.disable();
    _speech.dispose();
    _downloads.dispose();
    _clock?.cancel();
    _inbox.dispose();
    super.dispose();
  }

  /// Screens open in the content pane, above the dock.
  Future<void> _push(Widget screen, {String? section}) async {
    final push = ++_pushes;
    setState(() {
      _open++;
      if (section != null) _section = section;
    });
    final route = _top = MaterialPageRoute<void>(builder: (_) => screen);
    await (_content.currentState ?? Navigator.of(context)).push(route);
    if (!mounted) return;
    setState(() => _open--);
    if (push == _pushes) {
      setState(() => _section = 'home');
      _inbox.retryFailed();
    }
    _autoRun();
  }

  /// A dock tap on the [section] already open goes back to its first screen
  /// instead of closing and reopening it, which flashed home in between.
  void _reopen(String section, VoidCallback open) {
    if (_section != section || _top == null) return open();
    _content.currentState?.popUntil((route) => route == _top);
  }

  /// Back to home, before a dock tab opens its screen.
  void _goHome() => _content.currentState?.popUntil((route) => route.isFirst);

  Widget _aiModels(
    List<String> from, {
    AppSettings? settings,
    ValueChanged<AppSettings>? onChanged,
  }) {
    _downloads.refreshOnPhone();
    return AiModelsScreen(
      from: from,
      speech: _speech,
      downloads: _downloads,
      settings: settings ?? _settings,
      onChanged: onChanged ?? _saveFromScreen,
      summary: isDesktop ? null : Summarizer.instance,
    );
  }

  void _openSettings() {
    _goHome();
    _push(
      section: 'settings',
      SettingsScreen(
        from: [homeLabel],
        accounts: _inbox.accounts,
        settings: _settings,
        onChanged: _saveFromScreen,
        accountsScreen: _providerScreen,
        aiModelsScreen: (from, settings, onChanged) =>
            _aiModels(from, settings: settings, onChanged: onChanged),
        voiceScreen: (from, settings, onChanged) {
          _downloads.refreshOnPhone();
          return VoiceSettingsScreen(
            from: from,
            downloads: _downloads,
            onVoice: (v) => onChanged(settings.copyWith(readVoice: v)),
          );
        },
      ),
    );
  }

  void _openMail() {
    _goHome();
    _push(
      section: 'mail',
      MailMenuScreen(
        from: [homeLabel],
        folderScreen: (folder, from) => _folderScreen(folder, from: from),
        inbox: _inbox,
        unreadCount: () => _unreadCount,
      ),
    );
  }

  void _openConnect() {
    _goHome();
    _push(section: 'connect', _providerScreen([homeLabel]));
  }

  Widget _providerScreen(List<String> from) => MailProviderScreen(
    from: from,
    accounts: _inbox.accounts,
    onAdded: _inbox.add,
    onRemoved: _inbox.remove,
  );

  /// Opens a [MailFolder] from a home card, [only] one account's mail when
  /// given.
  /// After a mail goes out: the sent list over where it was written, so
  /// back returns there.
  void _showSent() => _push(section: 'mail', _folderScreen(MailFolder.sent));

  void _openFolder(MailFolder folder, {MailAccount? only}) {
    _goHome();
    _push(section: 'mail', _folderScreen(folder, only: only));
  }

  Widget _folderScreen(
    MailFolder folder, {
    List<String>? from,
    MailAccount? only,
  }) => MailFolderScreen(
    onSent: _showSent,
    from: from ?? [homeLabel],
    folder: folder,
    accounts: _inbox.accounts,
    only: only,
    limit: _settings.listSize,
    onRead: _inbox.markRead,
    onOpenAll: (only) => _openFolder(MailFolder.all, only: only),
    speech: _speech,
    settings: _settings,
  );

  void _openCompose() {
    _goHome();
    _push(
      section: 'compose',
      ComposeScreen(
        onSent: _showSent,
        from: [homeLabel],
        accounts: _inbox.accounts,
        speech: _speech,
      ),
    );
  }

  void _checkCommand() {
    final said = '${_speech.heard} ${_speech.partial}';
    if (!_speech.listening || _opening) return;
    if (isLaterCommand(said)) {
      _opening = true;
      _speech.toggleListening().whenComplete(() {
        _opening = false;
        Reader.instance.speak('알겠어요. 필요하면 다시 불러 주세요.');
      });
    } else if (isYesCommand(said)) {
      _openBriefing();
    } else if (_speech.heard.trim().isNotEmpty &&
        !_judging &&
        _speech.heard.trim() != _judged) {
      // Not a plain answer: Gemma guesses what a mis-heard sentence meant.
      final heard = _speech.heard.trim();
      _judged = heard; // This runs on every update; ask once per sentence.
      _judging = true;
      judgeSaid(heard, reading: false).then((intent) {
        _judging = false;
        final a = intent?.action;
        if (!mounted || !_speech.listening || _opening) return;
        if (a == IntentAction.read || a == IntentAction.repeat) {
          _openBriefing();
        } else if (a == IntentAction.later || a == IntentAction.stop) {
          _opening = true;
          _speech.toggleListening().whenComplete(() {
            _opening = false;
            Reader.instance.speak('알겠어요. 필요하면 다시 불러 주세요.');
          });
        }
      });
    }
  }

  bool _judging = false;
  String _judged = '';

  /// The mic: asks aloud whether to read the unread mail, then listens for
  /// the answer. Tapping again stops either step.
  Future<void> _talk() async {
    final reader = Reader.instance;
    if (_speech.listening) return _speech.toggleListening();
    if (_asking) {
      reader.stop();
      return setState(() => _asking = false);
    }
    if (_inbox.toRead.isEmpty) {
      await reader.speak(
        _inbox.loading
            ? '메일을 불러오는 중이에요. 잠시 뒤에 다시 불러 주세요.'
            : _inbox.error != null
            ? '메일을 불러오지 못했어요.'
            : '읽을 새 메일이 없어요.',
      );
      return;
    }
    setState(() => _asking = true);
    // Listening only starts once the question ends, so the mic doesn't
    // hear the app's own voice.
    final problem = await reader.speak(_question);
    if (!mounted || !_asking) return;
    setState(() => _asking = false);
    // Cut off (a mail opened, or the mic tapped) or covered by another
    // screen: listening now would hear the app reading behind it.
    if (problem == Reader.cut || (_content.currentState?.canPop() ?? false)) {
      return;
    }
    // No voice: the question is still on screen, so listen anyway.
    if (problem != null) {
      showProblem(context, problem);
    }
    // A new session starts [heard] over, so the same sentence is new again.
    _judged = '';
    await _speech.toggleListening();
  }

  /// What the mic asks before listening.
  String get _question => '${_inbox.recentLine}. 읽어드릴까요?';

  /// Reads [mails] on the mail screen, then the next unread ones.
  Future<void> _brief(
    List<Mail> mails, {
    bool leaveOnStop = false,
    int? limit,
    ValueChanged<VoiceIntent>? onSearch,
    ValueChanged<Mail>? onLeave,
    VoidCallback? onEnd,
  }) => _push(
    BriefingScreen(
      onSent: _showSent,
      from: [homeLabel],
      mails: mails,
      onRead: _inbox.markRead,
      speech: _speech,
      settings: _settings,
      onMore: _inbox.accounts.isEmpty ? null : _inbox.more,
      limit: limit,
      leaveOnStop: leaveOnStop,
      onSearch: onSearch,
      onLeave: onLeave,
      onEnd: onEnd,
    ),
  );

  /// "답장해 줘" on the voice home: the reply to [mail], taking it by voice.
  Future<void> _replyByVoice(Mail mail) => _push(
    ComposeScreen(
      onSent: _showSent,
      mail: mail,
      from: [homeLabel],
      speech: _speech,
      byVoice: true,
      settings: _settings,
      signature: signatureOf(_settings),
    ),
  );

  Future<void> _openBriefing() async {
    if (_opening) return;
    final mails = _inbox.toRead;
    _opening = true;
    try {
      if (_speech.listening) await _speech.toggleListening();
      if (!mounted) return;
      if (mails.isEmpty) {
        showProblem(context, _inbox.error ?? '읽을 새 메일이 없어요');
        return;
      }
      await _brief(mails);
    } finally {
      _opening = false;
    }
    if (mounted) _speech.clear();
  }

  /// Unread mail across accounts: the server's count, or the example mails'.
  int get _unreadCount => _inbox.accounts.isEmpty
      ? mockMails.length
      : _inbox.accounts.fold(
          0,
          (n, a) => n + (_inbox.unreadTotal[a.address] ?? 0),
        );

  /// Accounts as one iOS-style group: each with its unread count, opening
  /// its unread mail, then 계정 추가.
  Widget _accountGroup(ColorScheme colors) {
    Widget row({
      required Widget lead,
      required String label,
      Widget? trailing,
      Color? color,
      required VoidCallback onTap,
    }) => InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 56),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              lead,
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 17, color: color),
                ),
              ),
              if (trailing != null) ...[trailing, const SizedBox(width: 8)],
              if (color == null)
                Icon(Icons.chevron_right_rounded, color: colors.outline),
            ],
          ),
        ),
      ),
    );
    final rows = [
      for (final a in _inbox.accounts)
        row(
          lead: ServiceBadge(a.service.mark, a.service.color, size: 30),
          label: a.service.label,
          onTap: () => _openFolder(MailFolder.unread, only: a),
          trailing:
              _inbox.unread[a.address] == null &&
                  _inbox.errors[a.address] == null
              ? const SizedBox.square(
                  dimension: 18,
                  child: CircularProgressIndicator(strokeWidth: 2.5),
                )
              : Text(
                  switch (_inbox.unread[a.address]) {
                    null => '실패',
                    _ => '${_inbox.unreadTotal[a.address] ?? 0}',
                  },
                  style: TextStyle(
                    fontSize: 17,
                    color: _inbox.unread[a.address] == null
                        ? colors.error
                        : colors.onSurfaceVariant,
                  ),
                ),
        ),
      row(
        lead: Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(
            color: colors.primaryContainer,
            shape: BoxShape.circle,
          ),
          child: Icon(Icons.add_rounded, size: 20, color: colors.primary),
        ),
        label: _inbox.accounts.isEmpty ? '메일 계정 연결하기' : '계정 추가',
        color: colors.primary,
        onTap: _openConnect,
      ),
    ];
    return MenuGroup(header: '계정', bottom: 0, children: rows);
  }

  /// Hides the "읽어드릴까요?" card until the app opens again.
  bool _notNow = false;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final wide = MediaQuery.sizeOf(context).width >= 840;
    final voice = !isDesktop && _settings.screenMode == 'voice';
    final needsModel = !_speech.busy && !_speech.loaded;
    // Nothing to talk with until this download lands, so the mic waits.
    final waiting = needsModel && _downloads.downloading is SpeechModel
        ? _downloads.downloading
        : null;
    // Nothing to answer with until the read voice lands, so talking waits.
    final installing = _downloads.readInstalling;
    final onMic = _speech.busy || waiting != null || installing != null
        ? null
        : _speech.loaded
        ? _talk
        : () => requestDownload(context, _speech, _downloads, _speech.model);
    // Beside the mic: what tapping it does, and what to say.
    final (micTitle, micHint) = _speech.error
        ? (_speech.status, '다시 눌러 주세요')
        : _speech.busy
        ? (_speech.status, '처음 한 번만 조금 걸려요')
        : waiting != null
        ? (
            '${waiting.label} 모델 ${(_downloads.fraction * 100).floor()}% 받았어요',
            '다 받으면 눌러서 말할 수 있어요',
          )
        : installing != null
        ? (installing, '다 받으면 눌러서 말할 수 있어요')
        : needsModel
        ? ('${_speech.model.label} 모델 내려받기', '${_speech.model.size}를 한 번 내려받아요')
        : _asking
        ? ('읽어드릴까요?', '질문이 끝나면 말씀해 주세요')
        : _speech.listening
        ? ('듣고 있어요', '말씀해 주세요')
        : _speech.partial == '…'
        ? ('말씀을 확인하고 있어요', '잠시만요')
        : (
            wide && !isDesktop ? '눌러서 말하기 (Space)' : '눌러서 말하기',
            _speech.status == Recognizer.missed
                ? Recognizer.missed
                : '"오늘 메일 온 거 읊어줘"',
          );
    final heard = '${_speech.heard} ${_speech.partial}'.trim();

    // Idle: the card suggests what to say; otherwise it shows what the mic
    // is doing.
    final idle =
        micTitle.startsWith('눌러서 말하기') && _speech.status != Recognizer.missed;
    // What the mic is doing, in a bubble rising from it; idle it says
    // nothing, as in draft C.
    final status = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Material(
          color: colors.surfaceContainer,
          elevation: 4,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          child: Semantics(
            liveRegion: true,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    micTitle,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: _speech.error ? colors.error : colors.onSurface,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    micHint,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        // The tail, pointing down at the mic's centre.
        Padding(
          padding: const EdgeInsets.only(right: 23),
          child: CustomPaint(
            size: const Size(16, 8),
            painter: _Tail(colors.surfaceContainer),
          ),
        ),
        const SizedBox(height: 6),
      ],
    );

    // Floating dock under every screen: a frosted pill of 홈 · 메일 · 설정
    // and the round mic beside it. Screens scroll on beneath it.
    Widget tab(
      String label,
      IconData icon,
      IconData selectedIcon,
      bool selected,
      VoidCallback onTap,
    ) {
      final color = selected ? colors.primary : colors.onSurface;
      return Expanded(
        child: Semantics(
          selected: selected,
          button: true,
          child: Material(
            color: selected ? const Color(0x0f000000) : Colors.transparent,
            shape: const StadiumBorder(),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onTap,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(selected ? selectedIcon : icon, size: 24, color: color),
                  const SizedBox(height: 1),
                  Text(
                    label,
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: 11,
                      color: color,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    final bar = Padding(
      padding: EdgeInsets.fromLTRB(
        16,
        0,
        16,
        _dockGap + MediaQuery.viewPaddingOf(context).bottom,
      ),
      child: Stack(
        // The bubble draws above the dock, over the screen.
        clipBehavior: Clip.none,
        children: [
          Row(
            children: [
              Expanded(
                child: Glass(
                  radius: _dockHeight / 2,
                  child: SizedBox(
                    height: _dockHeight,
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      child: Row(
                        children: [
                          tab(
                            homeLabel,
                            Icons.home_outlined,
                            Icons.home_rounded,
                            _section == 'home',
                            _goHome,
                          ),
                          tab(
                            '메일',
                            Icons.mail_outline_rounded,
                            Icons.mail_rounded,
                            _section == 'mail',
                            () => _reopen('mail', _openMail),
                          ),
                          tab(
                            '설정',
                            Icons.settings_outlined,
                            Icons.settings,
                            _section == 'settings',
                            () => _reopen('settings', _openSettings),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              _MicButton(
                busy: _speech.busy,
                active: _speech.listening || _asking,
                icon: needsModel
                    ? Icons.download_rounded
                    : _speech.listening || _asking
                    ? Icons.stop_rounded
                    : Icons.mic_none_rounded,
                label: waiting != null
                    ? '${waiting.label} 모델 받는 중, 다 받으면 말할 수 있어요'
                    : _speech.busy
                    ? '${_speech.status}, 잠시만요'
                    : needsModel
                    ? '${_speech.model.label} 모델 내려받기'
                    : _speech.listening || _asking
                    ? '듣기 멈추기'
                    : '말하기 시작, "오늘 메일 온 거 읊어줘"',
                // From another screen the mic goes home first, where the
                // voice chat shows.
                onPressed: onMic == null
                    ? null
                    : () {
                        _goHome();
                        onMic();
                      },
              ),
            ],
          ),
          if (!idle)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: FractionalTranslation(
                translation: const Offset(0, -1),
                child: IgnorePointer(
                  child: Align(alignment: Alignment.centerRight, child: status),
                ),
              ),
            ),
        ],
      ),
    );

    final now = DateTime.now();
    final greeting = switch (now.hour) {
      >= 5 && < 12 => '좋은 아침이에요',
      >= 12 && < 18 => '좋은 오후예요',
      >= 18 && < 23 => '좋은 저녁이에요',
      _ => '편안한 밤 보내세요',
    };
    final dateLine =
        '$greeting · ${now.month}월 ${now.day}일 '
        '${'월화수목금토일'[now.weekday - 1]}요일';
    final list = RefreshIndicator(
      onRefresh: _inbox.refresh,
      child: ListView(
        // Pullable even when the cards don't fill the screen.
        physics: const AlwaysScrollableScrollPhysics(),
        // The bottom clears the floating dock, which the list scrolls under.
        padding: wide
            ? EdgeInsets.fromLTRB(
                48,
                48,
                48,
                32 + MediaQuery.paddingOf(context).bottom,
              )
            : EdgeInsets.fromLTRB(
                16,
                8,
                16,
                24 + MediaQuery.paddingOf(context).bottom,
              ),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 8, 0, 0),
            child: Row(
              children: [
                const Brand(),
                const Spacer(),
                Glass(
                  child: SizedBox.square(
                    dimension: 44,
                    child: IconButton(
                      tooltip: '메일 작성',
                      onPressed: () => _reopen('compose', _openCompose),
                      icon: Icon(Icons.edit_outlined, color: colors.primary),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          if (!isDesktop && _downloads.shown != null) ...[
            DownloadBanner(_downloads),
            const SizedBox(height: 20),
          ],
          if (!isDesktop)
            SummaryNotice(onOpen: () => _push(_aiModels([homeLabel]))),
          // 01 voice home ⇄ 02 listening share this screen.
          if (_speech.listening || _asking) ...[
            _Bubble(_question, hint: '"어, 해줘" 또는 "나중에"'),
          ] else ...[
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: ScreenTitle(
                '',
                _inbox.accounts.isEmpty ? '예시 메일' : '받은 메일',
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 2, 4, 0),
              child: Text(
                dateLine,
                style: TextStyle(fontSize: 15, color: colors.onSurfaceVariant),
              ),
            ),
            if (_inbox.highlights case final line?)
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 6, 4, 0),
                child: Text(
                  line,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: colors.primary,
                  ),
                ),
              ),
            const SizedBox(height: 20),
            if (_inbox.toReadCount > 0 && !_notNow) ...[
              VoiceCard(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.graphic_eq_rounded,
                          size: 16,
                          color: colors.primary,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '말로 확인하기',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: colors.primary,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '${_inbox.recentLine}.\n읽어드릴까요?',
                      style: const TextStyle(
                        fontSize: 22,
                        height: 1.3,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.3,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        Expanded(
                          child: FilledButton(
                            onPressed: _openBriefing,
                            child: const Text('읽어 줘'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: FilledButton.tonal(
                            onPressed: () => setState(() => _notNow = true),
                            child: const Text('나중에'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 28),
            ],
            _accountGroup(colors),
            if (_inbox.error case final error?) ...[
              const SizedBox(height: 10),
              ProblemText(
                '$error\n아래로 당기면 다시 불러와요',
                style: TextStyle(fontSize: 13, color: colors.error),
              ),
            ],
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Icon(
                      Icons.lock_outline_rounded,
                      size: 14,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '음성 인식, 요약, 낭독은 모두 이 기기 안에서 처리돼요.',
                      style: TextStyle(
                        fontSize: 13,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          if (!isDesktop) ...[
            if (_speech.listening || heard.isNotEmpty) ...[
              const SizedBox(height: 12),
              _Bubble(
                heard.isEmpty ? '…' : heard,
                mine: true,
                listening: _speech.listening,
              ),
              const SizedBox(height: 16),
              Text(
                '음성은 기기 안에서 인식합니다',
                style: TextStyle(fontSize: 13, color: colors.onSurfaceVariant),
              ),
            ],
          ],
        ],
      ),
    );
    // Home and every screen opened from it share this navigator, so the dock
    // stays put underneath them all.
    final screens = NavigatorPopHandler(
      enabled: _open > 0,
      onPopWithResult: (_) => _content.currentState?.maybePop(),
      child: Navigator(
        key: _content,
        pages: [
          MaterialPage(
            key: const ValueKey('home'),
            child: Material(
              color: colors.surface,
              child: voice
                  ? VoiceHome(
                      speech: _speech,
                      downloads: _downloads,
                      inbox: _inbox,
                      unread: _inbox.toReadCount,
                      autoAsks: _autoAsks,
                      greeting: dateLine,
                      onDownload: onMic == null || _speech.loaded
                          ? null
                          : onMic,
                      onOpenMail: _openMail,
                      onCompose: _openCompose,
                      onReply: _replyByVoice,
                      onBrief: (mails, {limit, onSearch, onLeave, onEnd}) =>
                          _brief(
                            mails,
                            leaveOnStop: true,
                            limit: limit,
                            onSearch: onSearch,
                            onLeave: onLeave,
                            onEnd: onEnd,
                          ),
                      onSaveSettings: _saveSettings,
                      onSettings: _openSettings,
                      onConnect: _openConnect,
                    )
                  : wide
                  ? Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 760),
                        child: list,
                      ),
                    )
                  : list,
            ),
          ),
        ],
        onDidRemovePage: (_) {},
      ),
    );
    // Hidden while typing, so the keyboard doesn't push it up the screen.
    // Voice home has its own buttons and the mic, so no dock over it.
    final showBar =
        !isDesktop &&
        !_onboarding &&
        !(voice && _open == 0) &&
        MediaQuery.viewInsetsOf(context).bottom == 0;
    // This context sits above the SafeArea, so drop the status bar again
    // too, or every screen's top bar sits a status bar lower. The bottom
    // padding is the dock's room, which each screen's list scrolls under.
    final media = MediaQuery.of(context);
    final room = showBar
        ? _dockHeight + _dockGap + 8 + media.viewPadding.bottom
        : media.padding.bottom;
    final content = Stack(
      children: [
        Positioned.fill(
          child: MediaQuery(
            data: media.copyWith(
              padding: media.padding.copyWith(top: 0, bottom: room),
              viewPadding: media.viewPadding.copyWith(top: 0, bottom: room),
            ),
            child: screens,
          ),
        ),
        if (showBar) Positioned(left: 0, right: 0, bottom: 0, child: bar),
      ],
    );

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.dark.copyWith(
        // The grey background, which the floating dock sits on.
        systemNavigationBarColor: colors.surface,
        systemNavigationBarDividerColor: colors.surface,
        systemNavigationBarIconBrightness: Brightness.dark,
        systemNavigationBarContrastEnforced: false,
      ),
      child: CallbackShortcuts(
        bindings: {
          if (!isDesktop)
            const SingleActivator(LogicalKeyboardKey.space): () {
              // Only on the home pane, where the mic is.
              if (onMic != null &&
                  !voice &&
                  !(_content.currentState?.canPop() ?? false)) {
                onMic();
              }
            },
        },
        child: Focus(
          autofocus: true,
          child: Scaffold(
            // Each screen's own Scaffold moves up for the keyboard; this
            // one doing it too left the page above it twice as short.
            resizeToAvoidBottomInset: false,
            body: SafeArea(bottom: false, child: content),
          ),
        ),
      ),
    );
  }
}

const _dockHeight = 62.0;
const _dockGap = 12.0;

/// Round frosted mic beside the dock, ink-filled while it listens.
class _MicButton extends StatelessWidget {
  const _MicButton({
    required this.busy,
    required this.active,
    required this.icon,
    required this.label,
    required this.onPressed,
  });

  final bool busy;
  final bool active;
  final IconData icon;
  final String label;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final ink = active ? colors.onPrimary : colors.primary;
    final face = Material(
      color: active ? colors.primary : Colors.transparent,
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onPressed,
        child: SizedBox.square(
          dimension: _dockHeight,
          child: busy
              ? Padding(
                  padding: const EdgeInsets.all(20),
                  child: CircularProgressIndicator(strokeWidth: 3, color: ink),
                )
              : Icon(icon, size: 26, color: ink),
        ),
      ),
    );
    return Semantics(
      button: true,
      label: label,
      child: Tooltip(
        message: label,
        child: Opacity(
          opacity: onPressed == null ? 0.4 : 1,
          child: Glass(radius: _dockHeight / 2, child: face),
        ),
      ),
    );
  }
}

/// One line of the voice chat, as in a messenger: the app's on the left in
/// a card-white bubble, the user's on the right in grey, each with the
/// corner nearest its side as the tail.
class _Bubble extends StatelessWidget {
  const _Bubble(
    this.text, {
    this.mine = false,
    this.hint,
    this.listening = false,
  });

  final String text;
  final bool mine;
  final String? hint;

  /// Shows a dot beside the bubble while the mic is still hearing it.
  final bool listening;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    const round = Radius.circular(20);
    const tail = Radius.circular(4);
    final bubble = Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: mine ? colors.primaryContainer : colors.surfaceContainer,
        border: mine ? null : Border.all(color: colors.outlineVariant),
        borderRadius: BorderRadius.only(
          topLeft: round,
          topRight: round,
          bottomLeft: mine ? round : tail,
          bottomRight: mine ? tail : round,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            text,
            style: TextStyle(
              fontSize: mine ? 20 : 18,
              height: 1.4,
              fontWeight: FontWeight.w700,
              color: mine ? colors.onPrimaryContainer : colors.onSurface,
            ),
          ),
          if (hint case final hint?) ...[
            const SizedBox(height: 4),
            Text(hint, style: TextStyle(color: colors.onSurfaceVariant)),
          ],
        ],
      ),
    );
    return Row(
      mainAxisAlignment: mine ? MainAxisAlignment.end : MainAxisAlignment.start,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        if (listening) ...[
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Icon(Icons.circle, size: 8, color: colors.primary),
          ),
          const SizedBox(width: 8),
        ],
        Flexible(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: MediaQuery.sizeOf(context).width * 0.85,
            ),
            child: bubble,
          ),
        ),
      ],
    );
  }
}

/// A small downward triangle under the mic's status bubble.
class _Tail extends CustomPainter {
  const _Tail(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) => canvas.drawPath(
    Path()
      ..lineTo(size.width, 0)
      ..lineTo(size.width / 2, size.height)
      ..close(),
    Paint()..color = color,
  );

  @override
  bool shouldRepaint(_Tail old) => old.color != color;
}
