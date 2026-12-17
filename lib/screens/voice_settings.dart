import 'package:flutter/material.dart';

import '../mail/summary.dart';
import '../voice/model_downloads.dart';
import '../voice/read_model.dart';
import '../voice/speech.dart';
import '../voice/tts.dart';
import '../widgets.dart';
import 'settings.dart';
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

/// 음성 설정: the read voice to use, with a sample of each. The models
/// themselves are on [AiModelsScreen].
/// The voice [VoiceSettingsScreen._preview] is playing.
int? _previewing;

class VoiceSettingsScreen extends StatelessWidget {
  const VoiceSettingsScreen({
    super.key,
    required this.from,
    required this.downloads,
    required this.onVoice,
  });

  /// Menu path to this screen.
  final List<String> from;
  final ModelDownloads downloads;

  /// Saves the chosen read voice (an index into [readVoices]).
  final ValueChanged<int> onVoice;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      downloads,
      Reader.instance.voice,
      Reader.instance.speaking,
    ]),
    builder: (context, _) {
      final colors = Theme.of(context).colorScheme;
      final onPhone = downloads.onPhone.contains(ReadModel.supertonic);
      return AppPage(
        trail: [...from, '음성 설정'],
        children: [
          const ScreenTitle('', '음성 설정'),
          const SizedBox(height: 4),
          Text(
            onPhone ? '메일을 읽어 줄 목소리를 골라요' : 'AI 모델에서 읽기 목소리를 먼저 받아 주세요',
            style: TextStyle(fontSize: 15, color: colors.onSurfaceVariant),
          ),
          const SizedBox(height: 20),
          if (onPhone)
            MenuGroup(
              header: '읽어 주는 목소리',
              children: [
                for (final (i, name) in readVoices.indexed)
                  _voiceRow(context, i, name, colors),
              ],
            ),
        ],
      );
    },
  );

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
/// Asks once, the first time, whether models may download on mobile data
/// (they total about 3.2 GB), and saves the answer through [onChanged]. Only
/// then queues the summary model ([summary], if not on the phone): later
/// launches leave it, so a model the user removed stays removed.
Future<void> askModelNetwork(
  BuildContext context,
  AppSettings settings,
  ValueChanged<AppSettings> onChanged, {
  Summarizer? summary,
}) async {
  if (settings.mobileData != null) return;
  final mobile = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (context) => AlertDialog(
      title: const Text('AI 모델을 어떻게 받을까요?'),
      content: const Text(
        '음성인식·읽기·요약 모델은 모두 합쳐 약 3.2GB예요. 모바일 데이터로 받으면 '
        '요금제에 따라 데이터 요금이 나올 수 있어요. '
        '설정 → AI 모델에서 언제든 바꿀 수 있어요.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Wi-Fi에서만 받기'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('모바일 데이터로도 받기'),
        ),
      ],
    ),
  );
  if (mobile == null) return;
  onChanged(settings.copyWith(mobileData: mobile));
  if (summary == null || await summary.installed) return;
  await summary.download();
}

class SummaryNotice extends StatefulWidget {
  const SummaryNotice({super.key, this.compact = false, this.onOpen});

  /// A short line, for the voice home's greeting.
  final bool compact;

  /// Opens AI 모델, where the download can be followed, cancelled or redone.
  final VoidCallback? onOpen;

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
    _summary.waiting.addListener(_moved);
    wifiOnly.addListener(_moved);
    _check();
  }

  @override
  void dispose() {
    _summary.progress.removeListener(_moved);
    _summary.waiting.removeListener(_moved);
    wifiOnly.removeListener(_moved);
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
    // Queued: Wi-Fi only without Wi-Fi, or no working connection.
    final onWifi = _summary.waiting.value;
    final title = switch (percent) {
      _ when onWifi => '${wifiOnly.value ? 'Wi-Fi' : '인터넷'}에 연결되면 요약 모델을 받아요',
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
    final card = Container(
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
    if (widget.onOpen == null) return card;
    return InkWell(
      onTap: widget.onOpen,
      borderRadius: BorderRadius.circular(12),
      child: card,
    );
  }
}
