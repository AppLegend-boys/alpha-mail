import 'dart:io';

import 'package:flutter/material.dart';

import '../mail/summary.dart';
import '../voice/model_downloads.dart';
import '../voice/read_model.dart';
import '../voice/speech.dart';
import '../voice/tts.dart';
import '../widgets.dart';
import 'settings.dart';
import 'voice_settings.dart';

/// AI 모델: every model the app downloads, with its state, size, and what
/// can be done with it, plus whether downloads may use mobile data.
class AiModelsScreen extends StatefulWidget {
  const AiModelsScreen({
    super.key,
    required this.from,
    required this.speech,
    required this.downloads,
    required this.settings,
    required this.onChanged,
    this.summary,
  });

  /// Menu path to this screen.
  final List<String> from;
  final Recognizer speech;
  final ModelDownloads downloads;
  final AppSettings settings;
  final ValueChanged<AppSettings> onChanged;

  /// Null on desktop (and in tests): no summary model there.
  final Summarizer? summary;

  @override
  State<AiModelsScreen> createState() => _AiModelsScreenState();
}

class _AiModelsScreenState extends State<AiModelsScreen> {
  late var _settings = widget.settings;

  /// The summary model file is on the phone; null while looked up.
  bool? _summaryOn;

  Recognizer get _speech => widget.speech;
  ModelDownloads get _downloads => widget.downloads;

  @override
  void initState() {
    super.initState();
    widget.summary?.progress.addListener(_summaryMoved);
    _checkSummary();
  }

  @override
  void dispose() {
    widget.summary?.progress.removeListener(_summaryMoved);
    super.dispose();
  }

  /// A finished, failed or cancelled download leaves the progress null.
  void _summaryMoved() {
    if (widget.summary?.progress.value == null) _checkSummary();
  }

  Future<void> _checkSummary() async {
    final summary = widget.summary;
    if (summary == null) return;
    var on = false;
    try {
      on = await summary.installed;
    } catch (_) {
      // Shown as missing; looked up again when the download moves.
    }
    if (mounted) setState(() => _summaryOn = on);
  }

  void _setMobileData(bool on) {
    setState(() => _settings = _settings.copyWith(mobileData: on));
    widget.onChanged(_settings);
  }

  /// Known sizes of what's on the phone, as 1.2GB or 450MB.
  String get _used {
    var bytes = 0;
    for (final model in _downloads.onPhone) {
      bytes += model.files.values.fold(0, (a, b) => a + b);
    }
    if (_summaryOn == true) bytes += Summarizer.bytes;
    return bytes >= 1e9
        ? '${(bytes / 1e9).toStringAsFixed(1)}GB'
        : '${(bytes / 1e6).round()}MB';
  }

  @override
  Widget build(BuildContext context) {
    final summary = widget.summary;
    return ListenableBuilder(
      listenable: Listenable.merge([
        _speech,
        _downloads,
        wifiOnly,
        if (summary != null) ...[summary.progress, summary.waiting],
      ]),
      builder: (context, _) {
        final colors = Theme.of(context).colorScheme;
        final locked = _speech.busy || _speech.listening;
        final mobile = _settings.mobileData == true;
        return AppPage(
          trail: [...widget.from, 'AI 모델'],
          children: [
            const ScreenTitle('', 'AI 모델'),
            const SizedBox(height: 4),
            Text(
              '폰에서 쓰는 용량 $_used · 받은 모델은 인터넷 없이 휴대폰 안에서만 써요',
              style: TextStyle(fontSize: 15, color: colors.onSurfaceVariant),
            ),
            const SizedBox(height: 20),
            if (_downloads.shown != null) ...[
              DownloadBanner(_downloads),
              const SizedBox(height: 16),
            ],
            MenuGroup(
              children: [
                MenuRow(
                  '모바일 데이터로도 받기',
                  mobile ? 'Wi-Fi가 없어도 받아요' : 'Wi-Fi에 연결됐을 때만 받아요',
                  icon: Icons.signal_cellular_alt_rounded,
                  onTap: () => _setMobileData(!mobile),
                  trailing: Switch(value: mobile, onChanged: _setMobileData),
                ),
              ],
            ),
            MenuGroup(
              header: '말 알아듣기',
              indent: 16,
              bottom: 24,
              children: [
                for (final m in SpeechModel.values)
                  _modelRow(context, m, colors, locked),
              ],
            ),
            MenuGroup(
              header: '읽어 주는 목소리',
              children: [_readRow(context, colors)],
            ),
            if (summary != null)
              MenuGroup(
                header: '요약·답장',
                children: [_summaryRow(context, summary, colors)],
              ),
          ],
        );
      },
    );
  }

  /// Gemma: download, follow it, or delete it.
  Widget _summaryRow(
    BuildContext context,
    Summarizer summary,
    ColorScheme colors,
  ) {
    final percent = summary.progress.value;
    final (String sub, Widget trailing) = switch (percent) {
      _ when _summaryOn == true => (
        '휴대폰 안에서 요약·답장 초안을 써요 · ${Summarizer.sizeLabel}',
        TextButton.icon(
          onPressed: () => _deleteSummary(context, summary),
          icon: const Icon(Icons.delete_outline_rounded),
          label: const Text('삭제'),
          style: TextButton.styleFrom(foregroundColor: colors.error),
        ),
      ),
      final _? when summary.waiting.value => (
        '${wifiOnly.value ? 'Wi-Fi' : '인터넷'}에 연결되면 받아요',
        TextButton(onPressed: summary.delete, child: const Text('취소')),
      ),
      final p? => (
        '받는 중 $p%',
        TextButton(onPressed: summary.delete, child: const Text('취소')),
      ),
      null => (
        summary.failed
            ? '받지 못했어요. 인터넷 연결을 확인해 주세요'
            : '중요 메일 분류·요약·답장 초안에 써요 · ${Summarizer.sizeLabel}',
        OutlinedButton.icon(
          // One download at a time, as for the other models.
          onPressed: _summaryOn == null || _downloads.downloading != null
              ? null
              : summary.download,
          icon: const Icon(Icons.download_rounded),
          label: Text(summary.failed ? '다시 받기' : '내려받기'),
        ),
      ),
    };
    return MenuRow(
      'Gemma 4',
      sub,
      icon: Icons.auto_awesome_outlined,
      trailing: trailing,
    );
  }

  Future<void> _deleteSummary(BuildContext context, Summarizer summary) async {
    if (!await confirmDelete(context, '요약', Summarizer.sizeLabel)) return;
    final deleted = await summary.delete();
    if (!context.mounted) return;
    if (!deleted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('요약 모델을 삭제하지 못했어요. 다시 시도해 주세요.')),
      );
    }
    await _checkSummary();
  }

  /// Deletes [model]'s files after asking.
  Future<void> _delete(BuildContext context, SpeechModel model) async {
    if (!await confirmDelete(context, model.label, model.size)) return;
    final deleted = await _speech.delete(
      model,
      removed: () => _downloads.forget(model),
    );
    if (!deleted && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${model.label} 모델을 삭제하지 못했어요. 다시 시도해 주세요.')),
      );
    }
  }

  /// The read voice: download it, or delete it once it's on the phone.
  Widget _readRow(BuildContext context, ColorScheme colors) {
    const model = ReadModel.supertonic;
    final onPhone = _downloads.onPhone.contains(model);
    return MenuRow(
      'Supertonic',
      onPhone ? '휴대폰 안에서 만든 목소리로 읽어요' : '메일을 읽으려면 한 번 내려받아요 · ${model.size}',
      icon: Icons.volume_up_rounded,
      trailing: _downloads.downloading == model
          // The banner above has the progress and 취소.
          ? Text('내려받는 중…', style: TextStyle(color: colors.onSurfaceVariant))
          : onPhone
          ? TextButton.icon(
              onPressed: () => _deleteRead(context),
              icon: const Icon(Icons.delete_outline_rounded),
              label: const Text('삭제'),
              style: TextButton.styleFrom(foregroundColor: colors.error),
            )
          : OutlinedButton.icon(
              onPressed: _downloads.downloading != null
                  ? null
                  : () => requestReadDownload(context, _downloads),
              icon: const Icon(Icons.download_rounded),
              label: const Text('내려받기'),
            ),
    );
  }

  Future<void> _deleteRead(BuildContext context) async {
    const model = ReadModel.supertonic;
    if (!await confirmDelete(context, model.label, model.size)) return;
    try {
      // The loaded model holds its files open.
      await Reader.instance.unload();
      await Directory(await model.dir).delete(recursive: true);
    } on FileSystemException {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('${model.label} 모델을 삭제하지 못했어요. 다시 시도해 주세요.')),
        );
      }
    }
    await _downloads.forget(model);
  }

  /// One model in the 말 알아듣기 group: name, size and what it's good for,
  /// then its state (사용 중, downloading) and what can be done with it.
  Widget _modelRow(
    BuildContext context,
    SpeechModel m,
    ColorScheme colors,
    bool locked,
  ) {
    final onPhone = _downloads.onPhone.contains(m);
    final inUse = m == _speech.model && _speech.loaded;
    final downloading = _downloads.downloading == m;
    final deleting = _speech.deleting == m;
    final applying = deleting || _speech.busy && m == _speech.model;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 8, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text.rich(
            TextSpan(
              text: m.label,
              children: [
                TextSpan(
                  text: '  ${m.title} · ${m.size}',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w400,
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 2),
          Text(
            '${m.blurb}. ${m.recommend} 좋아요.',
            style: TextStyle(fontSize: 15, color: colors.onSurfaceVariant),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              if (inUse && !applying)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: colors.primaryContainer,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    '사용 중',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: colors.primary,
                    ),
                  ),
                )
              else if (applying)
                Row(
                  children: [
                    const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    const SizedBox(width: 10),
                    Text(
                      deleting ? '삭제 중…' : '적용 중…',
                      style: TextStyle(color: colors.onSurfaceVariant),
                    ),
                  ],
                )
              // The banner above has the progress and 취소.
              else if (downloading)
                Text(
                  '내려받는 중…',
                  style: TextStyle(color: colors.onSurfaceVariant),
                )
              else if (!onPhone)
                OutlinedButton.icon(
                  onPressed: locked || _downloads.downloading != null
                      ? null
                      : () => useModel(context, _speech, _downloads, m),
                  icon: const Icon(Icons.download_rounded),
                  label: const Text('내려받기'),
                )
              else if (!inUse)
                FilledButton(
                  onPressed: locked
                      ? null
                      : () => useModel(context, _speech, _downloads, m),
                  // The theme's full-width minimum has no width to fill in
                  // a Row, which threw in layout and left the screen blank.
                  style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
                  child: const Text('이 모델 쓰기'),
                ),
              const Spacer(),
              if (onPhone)
                TextButton.icon(
                  onPressed: locked ? null : () => _delete(context, m),
                  icon: const Icon(Icons.delete_outline_rounded),
                  label: const Text('삭제'),
                  style: TextButton.styleFrom(foregroundColor: colors.error),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
