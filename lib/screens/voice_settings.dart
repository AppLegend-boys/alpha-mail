import 'package:flutter/material.dart';

import 'dart:io';

import '../mail/summary.dart';
import '../voice/model_downloads.dart';
import '../voice/read_model.dart';
import '../voice/speech.dart';
import '../voice/tts.dart';
import '../widgets.dart';
import 'help.dart';

/// Loads [m], or asks to download it first. The current model stays in use
/// while the OS downloads in the background.
Future<void> useModel(
  BuildContext context,
  Recognizer speech,
  ModelDownloads downloads,
  SpeechModel m,
) async {
  if (!await speech.switchTo(m) && context.mounted) {
    await requestDownload(context, speech, downloads, m);
  }
}

/// Asks, then hands the model's missing files to the OS downloader.
Future<void> requestDownload(
  BuildContext context,
  Recognizer speech,
  ModelDownloads downloads,
  SpeechModel model,
) async {
  if (downloads.downloading case final busyWith?) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('${busyWith.label} 모델을 받는 중이에요. 다 받은 뒤에 골라 주세요.')),
    );
    return;
  }
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text('${model.label} 모델을 내려받을까요?'),
      content: Text(
        '${model.title} 모델 파일 ${model.size}를 한 번 내려받아요. '
        'Wi-Fi 연결을 권장해요.\n\n'
        '${isDesktop ? '앱을 닫아도 다음에 열면 이어서 받아요. ' : '화면이 꺼지거나 다른 앱을 써도 계속 받아요. '}'
        '${speech.loaded ? '받는 동안에는 지금 모델을 그대로 쓸 수 있어요. ' : ''}'
        '받은 뒤에는 인터넷 없이 이 기기 안에서만 인식해요.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('나중에'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('내려받기'),
        ),
      ],
    ),
  );
  if (ok == true) await downloads.start(model);
}

/// Asks, then hands the read voice's files to the OS downloader.
Future<void> requestReadDownload(
  BuildContext context,
  ModelDownloads downloads,
) async {
  if (downloads.downloading case final busyWith?) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('${busyWith.label} 모델을 받는 중이에요. 다 받은 뒤에 받아 주세요.')),
    );
    return;
  }
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('읽기 목소리 모델을 내려받을까요?'),
      content: const Text(
        '메일을 읽어 주는 Supertonic 목소리 파일 약 400MB를 한 번 내려받아요. '
        'Wi-Fi 연결을 권장해요.\n\n'
        '화면이 꺼지거나 다른 앱을 써도 계속 받아요. '
        '받은 뒤에는 인터넷 없이 이 휴대폰 안에서만 읽어요.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('나중에'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('내려받기'),
        ),
      ],
    ),
  );
  if (ok == true) await downloads.start(ReadModel.supertonic);
}

/// Asks before deleting a model of [label] taking [size].
Future<bool> confirmDelete(
  BuildContext context,
  String label,
  String size,
) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('$label 모델을 삭제할까요?'),
        content: Text('휴대폰 공간 $size가 비워져요. 다시 쓰려면 새로 내려받아야 해요.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('취소'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('삭제'),
          ),
        ],
      ),
    ) ==
    true;

/// 음성 설정: pick, download or delete a speech model.
/// The voice [VoiceSettingsScreen._preview] is playing.
int? _previewing;

class VoiceSettingsScreen extends StatelessWidget {
  const VoiceSettingsScreen({
    super.key,
    required this.from,
    required this.speech,
    required this.downloads,
    required this.onVoice,
  });

  /// Menu path to this screen.
  final List<String> from;
  final Recognizer speech;
  final ModelDownloads downloads;

  /// Saves the chosen read voice (an index into [readVoices]).
  final ValueChanged<int> onVoice;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      speech,
      downloads,
      Reader.instance.voice,
      Reader.instance.speaking,
    ]),
    builder: (context, _) {
      final colors = Theme.of(context).colorScheme;
      final locked = speech.busy || speech.listening;
      return AppPage(
        trail: [...from, '음성 설정'],
        children: [
          const ScreenTitle('', '음성 설정'),
          const SizedBox(height: 4),
          Text(
            locked
                ? '듣는 중이거나 모델을 적용 중일 때는 바꿀 수 없어요'
                : '받은 모델은 인터넷 없이 이 휴대폰 안에서만 인식해요',
            style: TextStyle(fontSize: 15, color: colors.onSurfaceVariant),
          ),
          const SizedBox(height: 20),
          if (downloads.shown != null) ...[
            DownloadBanner(downloads),
            const SizedBox(height: 16),
          ],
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
            children: [
              _readRow(context, colors),
              if (downloads.onPhone.contains(ReadModel.supertonic))
                for (final (i, name) in readVoices.indexed)
                  _voiceRow(context, i, name, colors),
            ],
          ),
        ],
      );
    },
  );

  /// Deletes [model]'s files after asking.
  Future<void> _delete(BuildContext context, SpeechModel model) async {
    if (!await confirmDelete(context, model.label, model.size)) return;
    final deleted = await speech.delete(
      model,
      removed: () => downloads.forget(model),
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
    final onPhone = downloads.onPhone.contains(model);
    return MenuRow(
      'Supertonic',
      onPhone ? '휴대폰 안에서 만든 목소리로 읽어요' : '메일을 읽으려면 한 번 내려받아요 · ${model.size}',
      icon: Icons.volume_up_rounded,
      trailing: downloads.downloading == model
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
              onPressed: downloads.downloading != null
                  ? null
                  : () => requestReadDownload(context, downloads),
              icon: const Icon(Icons.download_rounded),
              label: const Text('내려받기'),
            ),
    );
  }

  /// One voice: tap to use it, ▶ to hear it.
  Widget _voiceRow(
    BuildContext context,
    int sid,
    String name,
    ColorScheme colors,
  ) {
    final reader = Reader.instance;
    final chosen = reader.voice.value == sid;
    return MenuRow(
      name,
      chosen ? '사용 중' : '눌러서 이 목소리로 바꿔요',
      icon: chosen ? Icons.check_circle_rounded : Icons.circle_outlined,
      onTap: chosen ? null : () => onVoice(sid),
      trailing: IconButton(
        tooltip: '$name 미리 듣기',
        icon: Icon(
          _previewing == sid && reader.speaking.value
              ? Icons.stop_rounded
              : Icons.play_arrow_rounded,
        ),
        onPressed: () => _preview(context, sid),
      ),
    );
  }

  /// Plays the sample in voice [sid], or stops the one playing.
  Future<void> _preview(BuildContext context, int sid) async {
    final reader = Reader.instance;
    if (_previewing == sid && reader.speaking.value) return reader.stop();
    _previewing = sid;
    final problem = await reader.speak('새 메일 세 통이 있어요.', voice: sid);
    if (problem != null && problem != Reader.cut && context.mounted) {
      showProblem(context, problem);
    }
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
    await downloads.forget(model);
  }

  /// One model in the 말 알아듣기 group: name, size and what it's good for,
  /// then its state (사용 중, downloading) and what can be done with it.
  Widget _modelRow(
    BuildContext context,
    SpeechModel m,
    ColorScheme colors,
    bool locked,
  ) {
    final onPhone = downloads.onPhone.contains(m);
    final inUse = m == speech.model && speech.loaded;
    final downloading = downloads.downloading == m;
    final deleting = speech.deleting == m;
    final applying = deleting || speech.busy && m == speech.model;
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
                  onPressed: locked || downloads.downloading != null
                      ? null
                      : () => useModel(context, speech, downloads, m),
                  icon: const Icon(Icons.download_rounded),
                  label: const Text('내려받기'),
                )
              else if (!inUse)
                FilledButton(
                  onPressed: locked
                      ? null
                      : () => useModel(context, speech, downloads, m),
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

/// Shows the background model download without blocking the current model,
/// or why it failed. Only built while [ModelDownloads.shown] is set.
class DownloadBanner extends StatelessWidget {
  const DownloadBanner(this.downloads, {super.key});
  final ModelDownloads downloads;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final label = downloads.shown!.label;
    final progress = downloads.fraction;
    final percent = (progress * 100).floor();
    final failed = downloads.downloading == null;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
      decoration: BoxDecoration(
        color: colors.surfaceContainer,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: failed ? colors.error : colors.outlineVariant,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                failed ? Icons.error_outline : Icons.downloading_rounded,
                size: 20,
                color: failed ? colors.error : colors.primary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    failed
                        ? '$label 모델을 내려받지 못했어요. 인터넷 연결을 확인해 주세요.'
                        : '$label 모델 내려받는 중 ($percent%)',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: failed ? colors.error : colors.onSurface,
                    ),
                  ),
                ),
              ),
              if (failed) ...[
                TextButton(
                  onPressed: () => downloads.start(downloads.shown!),
                  child: const Text('다시 시도'),
                ),
                TextButton(
                  onPressed: downloads.dismiss,
                  child: const Text('닫기'),
                ),
              ] else
                TextButton(
                  onPressed: downloads.cancel,
                  child: const Text('취소'),
                ),
            ],
          ),
          if (!failed) ...[
            const SizedBox(height: 4),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(2),
                child: LinearProgressIndicator(
                  value: progress,
                  minHeight: 4,
                  backgroundColor: colors.outlineVariant,
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '파일 ${downloads.filesDone}/${downloads.shown!.files.length}개 받았어요. '
              '${isDesktop ? '앱을 닫아도 이어서 받아요' : '화면을 꺼도 계속 받아요'}',
              style: TextStyle(fontSize: 13, color: colors.onSurfaceVariant),
            ),
          ],
        ],
      ),
    );
  }
}

/// While the summary model isn't on the phone: how far it got, and what
/// waits for it, so a missing summary or 중요 mark isn't a mystery.
class SummaryNotice extends StatefulWidget {
  const SummaryNotice({super.key, this.compact = false});

  /// A short line, for the voice home's greeting.
  final bool compact;

  /// What the app can't do until the model is here.
  static const lacks =
      '받기 전에는 중요 메일 분류, 메일 요약, 답장 초안, "지메일부터 읽어 줘" 같은 '
      '자유로운 말을 쓸 수 없어요. 메일은 본문 그대로 읽어 드려요.';

  @override
  State<SummaryNotice> createState() => _SummaryNoticeState();
}

class _SummaryNoticeState extends State<SummaryNotice> {
  final _summary = Summarizer.instance;

  /// Null while it is being looked up.
  bool? _on;

  @override
  void initState() {
    super.initState();
    _summary.progress.addListener(_moved);
    _check();
  }

  @override
  void dispose() {
    _summary.progress.removeListener(_moved);
    super.dispose();
  }

  /// A finished (or failed) download leaves the progress null.
  void _moved() {
    if (_summary.progress.value == null) _check();
    if (mounted) setState(() {});
  }

  Future<void> _check() async {
    var on = false;
    try {
      on = await _summary.installed;
    } catch (_) {
      // Shown as missing; looked up again when the download moves.
    }
    if (mounted) setState(() => _on = on);
  }

  @override
  Widget build(BuildContext context) {
    if (_on != false) return const SizedBox.shrink();
    final colors = Theme.of(context).colorScheme;
    final percent = _summary.progress.value;
    final title = switch (percent) {
      // Queued until Wi-Fi, or just started.
      0 => '요약 모델을 Wi-Fi에서 받을 거예요',
      final p? => '요약 모델 받는 중 $p%',
      null when _summary.failed => '요약 모델을 받지 못했어요',
      null => '요약 모델이 아직 없어요',
    };
    if (widget.compact) {
      return Text(
        '$title · 받기 전엔 분류·요약·답장 초안이 안 돼요',
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 14, color: colors.onSurfaceVariant),
      );
    }
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
      decoration: BoxDecoration(
        color: colors.surfaceContainer,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: _summary.failed ? colors.error : colors.outlineVariant,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.auto_awesome_outlined,
                size: 20,
                color: _summary.failed ? colors.error : colors.primary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    title,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
              if (percent == null)
                TextButton(
                  onPressed: _summary.download,
                  child: Text(_summary.failed ? '다시 받기' : '받기'),
                ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(left: 28, right: 8, top: 4),
            child: Text(
              SummaryNotice.lacks,
              style: TextStyle(fontSize: 14, color: colors.onSurfaceVariant),
            ),
          ),
        ],
      ),
    );
  }
}
