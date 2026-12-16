import 'package:flutter/material.dart';

import '../mail/mail_account.dart';
import '../mail/summary.dart';
import '../voice/model_downloads.dart';
import '../voice/read_model.dart';
import '../voice/speech.dart';
import '../widgets.dart';
import 'settings.dart';
import 'voice_settings.dart';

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
    Choices('마무리 인사', settings.closing, const {
      'thanks': '감사합니다',
      'wish': '좋은 하루 보내세요',
      'none': '없음',
    }, (v) => onChanged(settings.copyWith(closing: v))),
    Choices('서명 끝말', settings.signOff, const {
      'deurim': '드림',
      'ollim': '올림',
      'none': '없음',
    }, (v) => onChanged(settings.copyWith(signOff: v))),
  ];
}

/// One pick out of [options] (value: label), under a grey [title].
/// [onPick] null disables all.
class Choices extends StatelessWidget {
  const Choices(this.title, this.value, this.options, this.onPick, {super.key});

  final String title;
  final String value;
  final Map<String, String> options;
  final void Function(String)? onPick;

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
                  onSelected: onPick == null ? null : (_) => onPick!(key),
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
    this.downloads,
  });

  final AppSettings settings;
  final ValueChanged<AppSettings> onChanged;
  final List<MailAccount> accounts;

  /// Opens the account linking screen over this one.
  final VoidCallback onConnect;
  final VoidCallback onDone;

  /// The app's model download queue; without it the last step only explains.
  final ModelDownloads? downloads;

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen> {
  static const _last = 4;
  late var _settings = widget.settings;
  int _step = 0;
  bool _finished = false;

  void _set(AppSettings s) => setState(() => _settings = s);

  void _finish() {
    if (_finished) return; // a double tap would pop home too
    _finished = true;
    widget.onChanged(_settings.copyWith(onboarded: true));
    widget.onDone();
  }

  void _previous() {
    widget.onChanged(_settings);
    setState(() => _step--);
  }

  void _next() {
    if (_step == _last) return _finish();
    widget.onChanged(_settings);
    setState(() => _step++);
    if (_step == _last && !isDesktop) {
      // Kept here too, so 시작하기 doesn't save the old answer over it.
      askModelNetwork(context, _settings, (s) {
        _set(s);
        widget.onChanged(s);
      }, summary: Summarizer.instance);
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
          Choices(
            '말로 한 답장 초안의 말투',
            _settings.replyTone,
            {
              for (final e in toneNames.entries)
                // 내 보낸 메일 말투 is picked in 설정; shown only when it is
                // already the saved one, so the step doesn't look unset.
                if (e.key != 'past' || _settings.replyTone == 'past')
                  e.key: e.value,
            },
            (tone) =>
                setState(() => _settings = _settings.copyWith(replyTone: tone)),
          ),
          ProfileForm(
            settings: _settings,
            onChanged: _set,
            section: ProfileSection.style,
          ),
        ],
      ),
      _ => (
        'AI 모델 받기',
        <Widget>[
          Text(
            '음성 인식·읽기는 이 기기 안의 AI 모델이 해요. 합쳐 약 640MB라 '
            'Wi-Fi 연결을 권장해요. 화면을 꺼도, 이 화면을 닫아도 계속 받아요.',
            style: note,
          ),
          const SizedBox(height: 16),
          if (widget.downloads case final downloads?)
            _ModelsStep(downloads)
          else
            Text('음성 모델(약 240MB)은 필요할 때 받아요.', style: note),
          const SizedBox(height: 8),
          Text('지금 안 받아도 돼요. 처음 쓸 때 앱이 물어보고, 설정에서도 받을 수 있어요.', style: note),
          const SizedBox(height: 8),
          Text(
            '요약·답장 모델(약 ${Summarizer.sizeLabel})은 고른 방법대로 알아서 받아요. '
            '그동안에도 앱은 그대로 쓸 수 있어요.',
            style: note,
          ),
          const SizedBox(height: 8),
          Text('마이크와 알림 권한은 처음 쓸 때 앱이 물어봐요.', style: note),
        ],
      ),
    };
    // Back counts as 건너뛰기, so leaving keeps this step's input and
    // doesn't ask again.
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _finish();
      },
      child: AppPage(
        trail: const ['처음 설정'],
        floating: WritePill(
          _step == _last ? '시작하기' : '다음',
          icon: _step == _last
              ? Icons.check_rounded
              : Icons.arrow_forward_rounded,
          onWrite: _next,
        ),
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              // Not on step 1; an empty box keeps 건너뛰기 on the right.
              _step == 0
                  ? const SizedBox.shrink()
                  : TextButton(onPressed: _previous, child: const Text('이전')),
              TextButton(onPressed: _finish, child: const Text('건너뛰기')),
            ],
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

/// The speech and read models to download, each with its own 받기 button,
/// one at a time through [ModelDownloads]. The summary model isn't here: a
/// popup on reaching this step asks how to fetch it.
class _ModelsStep extends StatefulWidget {
  const _ModelsStep(this.downloads);

  final ModelDownloads downloads;

  @override
  State<_ModelsStep> createState() => _ModelsStepState();
}

class _ModelsStepState extends State<_ModelsStep> {
  @override
  void initState() {
    super.initState();
    widget.downloads.refreshOnPhone();
  }

  Widget _row(
    String title,
    String size,
    IconData icon, {
    required bool done,
    int? percent,
    required bool failed,
    required VoidCallback? onGet,
  }) {
    final colors = Theme.of(context).colorScheme;
    return MenuRow(
      title,
      done
          ? '받았어요'
          : percent != null
          ? '받는 중 $percent%'
          : failed
          ? '받지 못했어요. 다시 받아 보세요'
          : size,
      icon: icon,
      trailing: done
          ? Icon(Icons.check_circle_rounded, color: colors.primary)
          : percent != null
          ? SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(
                strokeWidth: 3,
                value: percent / 100,
              ),
            )
          : FilledButton.tonal(
              onPressed: onGet,
              // The app theme's full-width minimum can't sit in a row.
              style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
              child: Text(failed ? '다시 받기' : '받기'),
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final downloads = widget.downloads;
    return ListenableBuilder(
      listenable: downloads,
      builder: (context, _) {
        // One model at a time through [downloads]; the others wait.
        final busy = downloads.downloading != null;
        int? percentOf(DownloadModel m) => downloads.downloading == m
            ? (downloads.fraction * 100).floor()
            : null;
        return MenuGroup(
          children: [
            _row(
              '음성 인식',
              SpeechModel.senseVoice.size,
              Icons.mic_none_rounded,
              done: downloads.onPhone.contains(SpeechModel.senseVoice),
              percent: percentOf(SpeechModel.senseVoice),
              failed: downloads.failed == SpeechModel.senseVoice,
              onGet: busy
                  ? null
                  : () => downloads.start(SpeechModel.senseVoice),
            ),
            _row(
              '읽기 목소리',
              ReadModel.supertonic.size,
              Icons.record_voice_over_outlined,
              done: downloads.onPhone.contains(ReadModel.supertonic),
              percent: percentOf(ReadModel.supertonic),
              failed: downloads.failed == ReadModel.supertonic,
              onGet: busy ? null : () => downloads.start(ReadModel.supertonic),
            ),
          ],
        );
      },
    );
  }
}
