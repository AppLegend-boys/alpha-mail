import 'package:flutter/material.dart';

import '../mail/mail.dart';
import '../mail/mail_account.dart';
import '../mail/summary.dart';
import '../mail/tone.dart';
import '../widgets.dart';
import 'help.dart';
import 'onboarding.dart';
import 'settings.dart';

/// 답장 말투: 선택하지 않음, 단정한 말투, or one made from the user's sent
/// mail by Gemma on the phone, shown here as the one line that is kept.
class ReplyToneScreen extends StatefulWidget {
  const ReplyToneScreen({
    super.key,
    required this.settings,
    required this.accounts,
    required this.onChanged,
  });

  final AppSettings settings;
  final List<MailAccount> accounts;
  final ValueChanged<AppSettings> onChanged;

  @override
  State<ReplyToneScreen> createState() => _ReplyToneScreenState();
}

class _ReplyToneScreenState extends State<ReplyToneScreen> {
  late var _settings = widget.settings;

  /// 'load' while the sent mails are fetched, 'make' while Gemma reads the
  /// chosen ones; the choices wait so the result isn't lost.
  String? _busy;

  /// An error with its code, whose 자세히 opens what to do.
  void _problem(String message) => showProblem(context, message);

  void _save(AppSettings s) {
    if (mounted) setState(() => _settings = s);
    widget.onChanged(s);
  }

  void _say(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  Future<void> _pick(String tone) async {
    if (tone == 'past') return _analyze();
    _save(_settings.withTone(tone, null));
  }

  /// Lists the first account's newest sent mails for the user to choose
  /// from, then makes a new note from the chosen ones. A failure or a
  /// cancel keeps the tone and note as they were.
  Future<void> _analyze() async {
    if (widget.accounts.isEmpty) return _say('메일 계정을 먼저 연결해 주세요');
    setState(() => _busy = 'load');
    List<Mail>? sent;
    var ready = false;
    try {
      ready = await Summarizer.instance.installed;
      if (ready) {
        sent = await widget.accounts.first
            .fetchRecent(limit: 10, folder: MailFolder.sent)
            .timeout(const Duration(seconds: 15));
      }
    } catch (_) {
      // sent stays null: said below.
    }
    if (!mounted) return;
    setState(() => _busy = null);
    if (!ready) return _say('요약 모델을 먼저 받아 주세요');
    if (sent == null) return _problem('보낸 메일을 불러오지 못했어요 (T-01)');
    if (sent.isEmpty) return _say('보낸 메일이 없어요');
    // Newest first, whatever order the server gave them in.
    final choices = [
      ...sent,
    ]..sort((a, b) => (b.date ?? DateTime(0)).compareTo(a.date ?? DateTime(0)));
    final picked = await showModalBottomSheet<List<Mail>>(
      context: context,
      isScrollControlled: true,
      builder: (_) => SentMailPicker(choices),
    );
    if (picked == null || !mounted) return;
    if (picked.every((m) => m.body.trim().isEmpty)) {
      return _say('고른 메일에 읽을 글이 없어요');
    }
    setState(() => _busy = 'make');
    final note = await makeToneNote(picked);
    if (!mounted) return;
    setState(() => _busy = null);
    if (note == null) return _problem('보낸 메일에서 말투를 만들지 못했어요 (T-02)');
    _save(_settings.withTone('past', note));
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final hint = TextStyle(
      fontSize: 15,
      height: 1.5,
      color: colors.onSurfaceVariant,
    );
    final note = _settings.replyToneNote;
    return AppPage(
      trail: const ['설정', '답장 말투'],
      children: [
        const ScreenTitle('', '답장 말투'),
        const SizedBox(height: 20),
        Choices(
          '말로 한 답장 초안의 말투',
          _settings.replyTone,
          toneNames,
          _busy != null ? null : _pick,
        ),
        if (_busy != null)
          Text(
            _busy == 'load' ? '보낸 메일을 불러오고 있어요' : '고른 메일에서 말투를 확인하고 있어요',
            style: hint,
          ),
        if (_settings.replyTone == 'past' && _busy == null) ...[
          const GroupLabel('내 보낸 메일에서 찾은 말투'),
          VoiceCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  note ?? '아직 분석하지 못했어요',
                  style: const TextStyle(fontSize: 17, height: 1.5),
                ),
                const SizedBox(height: 12),
                Align(
                  alignment: Alignment.centerLeft,
                  child: OutlinedButton(
                    onPressed: _analyze,
                    child: const Text('다시 분석'),
                  ),
                ),
              ],
            ),
          ),
        ],
        if (_settings.replyTone != 'past' && _busy == null)
          Text(
            '“내 보낸 메일 말투”는 보낸 메일 중 읽을 것을 직접 골라요(최대 3통). '
            '고른 메일은 이 기기 안에서만 읽고, 말투를 한 줄로만 남겨요. 메일 내용은 저장하지 않아요.',
            style: hint,
          ),
      ],
    );
  }
}

/// Sent mails to read for the 말투: the newest [max] start checked, and the
/// ones the user doesn't want read are unchecked. Pops the chosen mails.
class SentMailPicker extends StatefulWidget {
  const SentMailPicker(this.mails, {super.key, this.max = 3});

  final List<Mail> mails;
  final int max;

  @override
  State<SentMailPicker> createState() => _SentMailPickerState();
}

class _SentMailPickerState extends State<SentMailPicker> {
  late final _on = {
    for (var i = 0; i < widget.mails.length && i < widget.max; i++) i,
  };

  static String _day(DateTime? d) =>
      d == null ? '' : ' · ${d.month}월 ${d.day}일';

  @override
  Widget build(BuildContext context) {
    final full = _on.length >= widget.max;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.85,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(24, 20, 24, 4),
              child: Text(
                '말투를 볼 보낸 메일',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Text(
                '읽지 않았으면 하는 메일은 체크를 꺼 주세요. 최대 ${widget.max}통까지 골라요.',
                style: TextStyle(
                  fontSize: 15,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (var i = 0; i < widget.mails.length; i++)
                    CheckboxListTile(
                      value: _on.contains(i),
                      // A full pick can only be unchecked.
                      onChanged: full && !_on.contains(i)
                          ? null
                          : (v) => setState(
                              () => v == true ? _on.add(i) : _on.remove(i),
                            ),
                      title: Text(
                        widget.mails[i].subject,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        '${widget.mails[i].from}${_day(widget.mails[i].date)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: FilledButton(
                onPressed: _on.isEmpty
                    ? null
                    : () => Navigator.pop(context, [
                        for (final i in _on.toList()..sort()) widget.mails[i],
                      ]),
                child: Text('이 메일로 분석 (${_on.length})'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
