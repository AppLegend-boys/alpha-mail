import 'package:flutter/material.dart';

import '../mail/mail_account.dart';
import '../mail/tone.dart';
import '../widgets.dart';
import 'settings.dart';

/// Which part of [ProfileForm] to show.
enum ProfileSection { who, style, all }

/// 내 정보 fields, shared by the onboarding and 설정. Every change goes to
/// [onChanged]; saving is up to the screen.
class ProfileForm extends StatelessWidget {
  const ProfileForm({
    super.key,
    required this.settings,
    required this.onChanged,
    this.section = ProfileSection.all,
  });

  final AppSettings settings;
  final ValueChanged<AppSettings> onChanged;
  final ProfileSection section;

  /// Trimmed, without a "님" the user added: callName('박건우님') gave '우님'.
  static String cleanName(String name) =>
      name.trim().replaceFirst(RegExp(r'\s*님$'), '');

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (section != ProfileSection.style) ..._who(),
      if (section != ProfileSection.who) ..._style(),
    ],
  );

  List<Widget> _who() {
    const bare = InputDecoration(
      border: InputBorder.none,
      contentPadding: EdgeInsets.symmetric(vertical: 14),
    );
    Widget field(
      String label,
      String value,
      String hint,
      void Function(String) set, {
      TextInputType? type,
    }) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      // One node, so a screen reader says the label beside the field with it.
      child: MergeSemantics(
        child: Row(
          children: [
            SizedBox(
              width: 92,
              child: Text(label, style: const TextStyle(fontSize: 15)),
            ),
            Expanded(
              child: TextFormField(
                contextMenuBuilder: appContextMenu,
                initialValue: value,
                keyboardType: type,
                textInputAction: TextInputAction.next,
                decoration: bare.copyWith(hintText: hint),
                onChanged: set,
              ),
            ),
          ],
        ),
      ),
    );
    return [
      MenuGroup(
        header: '답장 서명과 낭독에 쓰여요',
        indent: 16,
        children: [
          field(
            '성명',
            settings.fullName,
            '홍길동',
            (v) => onChanged(settings.copyWith(fullName: cleanName(v))),
          ),
          field(
            '소속·직책',
            settings.affiliation,
            '경영지원팀 대리',
            (v) => onChanged(settings.copyWith(affiliation: v.trim())),
          ),
          field(
            '연락처',
            settings.phone,
            '010-0000-0000',
            (v) => onChanged(settings.copyWith(phone: v.trim())),
            type: TextInputType.phone,
          ),
          MenuRow(
            '서명에 연락처 넣기',
            '켜면 답장 서명 끝에 연락처가 들어가요',
            trailing: Switch(
              value: settings.phoneInSignature,
              onChanged: (on) =>
                  onChanged(settings.copyWith(phoneInSignature: on)),
            ),
          ),
        ],
      ),
    ];
  }

  List<Widget> _style() => [
    _Choices('마무리 인사', settings.closing, const {
      'thanks': '감사합니다',
      'wish': '좋은 하루 보내세요',
      'none': '없음',
    }, (v) => onChanged(settings.copyWith(closing: v))),
    _Choices('서명 끝말', settings.signOff, const {
      'deurim': '드림',
      'ollim': '올림',
      'none': '없음',
    }, (v) => onChanged(settings.copyWith(signOff: v))),
    _Choices('용도', settings.purpose, const {
      'work': '업무',
      'school': '학교',
      'personal': '개인',
      '': '정하지 않음',
    }, (v) => onChanged(settings.copyWith(purpose: v))),
  ];
}

/// One pick out of [options] (value: label), under a grey [title].
/// [onPick] null disables all; [off] values can't be picked.
class _Choices extends StatelessWidget {
  const _Choices(
    this.title,
    this.value,
    this.options,
    this.onPick, {
    this.off = const {},
  });

  final String title;
  final String value;
  final Map<String, String> options;
  final void Function(String)? onPick;
  final Set<String> off;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 20),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GroupLabel(title),
        VoiceCard(
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final MapEntry(:key, value: label) in options.entries)
                ChoiceChip(
                  label: Text(label),
                  selected: key == value,
                  onSelected: onPick == null || off.contains(key)
                      ? null
                      : (_) => onPick!(key),
                ),
            ],
          ),
        ),
      ],
    ),
  );
}

/// 처음 설정: five skippable steps on first run. Each step's values are
/// saved through [onChanged] as it ends; [AppSettings.onboarded] only on
/// 건너뛰기 or 시작하기, so leaving midway asks again next time.
class OnboardingScreen extends StatefulWidget {
  const OnboardingScreen({
    super.key,
    required this.settings,
    required this.onChanged,
    required this.accounts,
    required this.onConnect,
    required this.onDone,
    this.summaryReady = _notReady,
  });

  static Future<bool> _notReady() async => false;

  final AppSettings settings;
  final ValueChanged<AppSettings> onChanged;
  final List<MailAccount> accounts;

  /// Opens the account linking screen over this one.
  final VoidCallback onConnect;
  final VoidCallback onDone;

  /// The summary model is on the phone, so '전에 보낸 메일 말투' can work.
  final Future<bool> Function() summaryReady;

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  static const _last = 4;
  late var _settings = widget.settings;
  int _step = 0;

  /// The 말투 note is being made; the buttons wait, so its result isn't lost.
  bool _busy = false;
  bool _finished = false;
  bool _summaryReady = false;

  @override
  void initState() {
    super.initState();
    // A failing check just leaves 'past' hidden.
    widget.summaryReady().then((ready) {
      if (mounted) setState(() => _summaryReady = ready);
    }, onError: (_) {});
  }

  void _set(AppSettings s) => setState(() => _settings = s);

  void _finish() {
    if (_finished) return; // a double tap would pop home too
    _finished = true;
    widget.onChanged(_settings.copyWith(onboarded: true));
    widget.onDone();
  }

  void _next() {
    if (_step == _last) return _finish();
    widget.onChanged(_settings);
    setState(() => _step++);
  }

  Future<void> _pickTone(String choice) async {
    setState(() => _busy = true);
    final chosen = await chooseTone(_settings, choice, widget.accounts);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _settings = _settings.withTone(chosen.replyTone, chosen.replyToneNote);
    });
    if (choice == 'past' && chosen.replyTone != 'past') {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('보낸 메일에서 말투를 만들지 못해 단정한 말투로 했어요')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final note = TextStyle(
      fontSize: 15,
      height: 1.5,
      color: colors.onSurfaceVariant,
    );
    final canPast = widget.accounts.isNotEmpty && _summaryReady;
    final (title, body) = switch (_step) {
      0 => (
        'Alpha Mail에 오신 걸 환영해요',
        <Widget>[
          Text('여러 메일을 모아 듣고 말로 답장해요.', style: note),
          const SizedBox(height: 8),
          Text('음성·요약·낭독은 모두 이 기기 안에서 처리돼요.', style: note),
        ],
      ),
      1 => (
        '내 정보',
        <Widget>[
          Text('모두 비워 둬도 돼요. 이 기기에만 저장해요.', style: note),
          const SizedBox(height: 16),
          ProfileForm(
            settings: _settings,
            onChanged: _set,
            section: ProfileSection.who,
          ),
        ],
      ),
      2 => (
        '메일 계정 연결',
        <Widget>[
          if (widget.accounts.isEmpty)
            Text('네이버·Gmail·Outlook 계정을 연결해요. 나중에 해도 돼요.', style: note)
          else ...[
            MenuGroup(
              header: '연결된 계정',
              children: [
                for (final a in widget.accounts)
                  MenuRow(
                    a.address,
                    a.service.label,
                    icon: Icons.alternate_email_rounded,
                  ),
              ],
            ),
            Text('이미 연결돼 있어요. 다음으로 넘어가도 돼요.', style: note),
          ],
          const SizedBox(height: 16),
          OutlinedButton(
            onPressed: widget.onConnect,
            child: Text(widget.accounts.isEmpty ? '메일 계정 연결하기' : '다른 계정 연결하기'),
          ),
        ],
      ),
      3 => (
        '답장 말투',
        <Widget>[
          _Choices(
            '말로 한 답장 초안의 말투',
            _settings.replyTone,
            toneNames,
            _busy ? null : _pickTone,
            // It's made from sent mail by the summary model, so it needs both.
            off: {if (!canPast) 'past'},
          ),
          if (!canPast) ...[
            Text('전에 보낸 메일 말투는 요약 모델을 받은 뒤 설정에서 고를 수 있어요.', style: note),
            const SizedBox(height: 16),
          ],
          if (_busy) ...[
            Text('말투를 확인하고 있어요', style: note),
            const SizedBox(height: 16),
          ],
          ProfileForm(
            settings: _settings,
            onChanged: _set,
            section: ProfileSection.style,
          ),
        ],
      ),
      _ => (
        '준비 안내',
        <Widget>[
          Text('마이크와 알림 권한은 처음 쓸 때 앱이 물어봐요.', style: note),
          const SizedBox(height: 8),
          Text('음성 모델(약 240MB)과 요약 모델(약 2.6GB)은 필요할 때 받아요.', style: note),
        ],
      ),
    };
    // Back counts as 건너뛰기, so leaving keeps this step's input and
    // doesn't ask again; ignored while the 말투 note is being made.
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_busy) _finish();
      },
      child: AppPage(
        trail: const ['처음 설정'],
        floating: WritePill(
          _step == _last ? '시작하기' : '다음',
          icon: _step == _last
              ? Icons.check_rounded
              : Icons.arrow_forward_rounded,
          onWrite: _busy ? () {} : _next,
        ),
        children: [
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: _busy ? null : _finish,
              child: const Text('건너뛰기'),
            ),
          ),
          ScreenTitle('${_step + 1} / ${_last + 1}', title),
          const SizedBox(height: 20),
          // Keyed per step, so one step's fields don't keep another's text.
          Column(
            key: ValueKey(_step),
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: body,
          ),
          const SizedBox(height: 96), // room above the floating button
        ],
      ),
    );
  }
}
