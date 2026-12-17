import 'dart:async';
import 'dart:io';

import 'package:background_downloader/background_downloader.dart' as bd;
import 'package:flutter/foundation.dart';
import 'package:flutter_gemma/flutter_gemma.dart';

import '../voice/model_downloads.dart';
import 'mail.dart';

/// What of [text] the model reads: a short mail whole, and for a long one the
/// start plus the end. Reading the input is most of the wait, but a request,
/// amount or deadline often closes a long mail, so the end is kept too.
String summaryBody(
  String text, {
  int max = 2500,
  int head = 1500,
  int tail = 1000,
}) {
  if (text.length <= max) return text;
  return '${text.substring(0, head)}\n…(중간 생략)…\n'
      '${text.substring(text.length - tail)}';
}

/// [text] without what the model must never say: digit runs that make no sense
/// read aloud (order, phone and account numbers) and the unsubscribe or legal
/// footer lines. The small model follows "leave it out" only now and then, so
/// the app takes it out before the model sees it.
// shortcut: a line that merely mentions 수신 거부 is dropped too; narrow this if
// a real mail loses a sentence to it.
String cleanForSummary(String text) {
  final lines = [
    for (final line in text.split('\n'))
      if (!RegExp(
        r'수신\s*거부|수신거부|정보통신망법|unsubscribe',
        caseSensitive: false,
      ).hasMatch(line))
        line,
  ];
  // 9 or more digits, hyphens allowed: phone, account and order numbers.
  // A date such as 2026-12-22 has 8, and an amount has commas, so both stay.
  return lines
      .join('\n')
      .replaceAllMapped(RegExp(r'\d[\d-]{7,}\d'), (m) {
        final digits = m[0]!.replaceAll('-', '').length;
        return digits >= 9 ? '' : m[0]!;
      })
      // Seconds mean nothing read aloud: 05:06:44 becomes 05:06.
      .replaceAllMapped(RegExp(r'(\d{1,2}:\d{2}):\d{2}'), (m) => m[1]!)
      // A commit hash: 7 to 40 hex digits holding both a digit and a letter.
      .replaceAll(
        RegExp(r'\(?\b(?=[0-9a-f]*\d)(?=[0-9a-f]*[a-f])[0-9a-f]{7,40}\b\)?'),
        '',
      );
}

/// What the app says before the summary of advertising mail. The small model
/// ignores an instruction for it, but the app already knows which mail is one.
String summaryLabel(Mail mail) => switch (mailKind(mail)) {
  MailKind.ad || MailKind.promo => '광고 메일이에요. ',
  _ => '',
};

/// Summarises mail on the phone with Gemma 4 E2B on LiteRT-LM, on the GPU
/// when it can. The model is downloaded once; mail never leaves the device.
class Summarizer {
  Summarizer._();
  static final instance = Summarizer._();

  // Pinned: on 2026-12-14 main got a new build that this flutter_gemma's
  // LiteRT-LM can't open ("Weights section offset is only supported for GPU
  // backend"). Move both together, after checking it opens on a phone.
  static const _url =
      'https://huggingface.co/litert-community/gemma-4-E2B-it-litert-lm/resolve/0cf3bf1bda4b23e529296ca85ea8ba97807e027c/gemma-4-E2B-it.litertlm';

  /// The pinned file's size, to tell it from the build main served.
  static const bytes = 2588147712;
  static const _file = 'gemma-4-E2B-it.litertlm';
  static const sizeLabel = '2.6GB';

  /// `--dart-define=SUMMARY_CPU=true` for emulators, which have no OpenCL: the
  /// GPU model opens there but fails when it starts writing.
  static const _forceCpu = bool.fromEnvironment('SUMMARY_CPU');

  /// Download percentage while the model is being fetched, else null.
  final progress = ValueNotifier<int?>(null);

  /// The last download stopped without finishing.
  bool failed = false;

  static const _group = 'summary';

  /// Fetched by the OS downloader with a notification, like the speech
  /// models, so it keeps going while the app is closed. flutter_gemma's own
  /// downloader can't: a file that finishes while the app is closed is
  /// never marked installed and would be fetched again.
  static final _task = bd.DownloadTask(
    taskId: 'summary-model',
    url: _url,
    baseDirectory: bd.BaseDirectory.applicationSupport,
    directory: 'models/summary',
    filename: _file,
    group: _group,
    updates: bd.Updates.statusAndProgress,
    // Android stops workers after 9 minutes; pausing lets it resume.
    allowPause: true,
    retries: 3,
  );

  /// Set up on first use rather than at launch, which most runs never need.
  Future<void>? _setup;
  Future<void> _ready() => _setup ??= _init();

  Future<void> _init() async {
    final downloader = bd.FileDownloader();
    downloader
      ..registerCallbacks(
        group: _group,
        taskStatusCallback: _onStatus,
        taskProgressCallback: (update) {
          if (update.progress >= 0) {
            progress.value = (update.progress * 100).floor();
          }
        },
      )
      ..configureNotificationForGroup(
        _group,
        running: const bd.TaskNotification(
          '요약 모델을 내려받고 있어요',
          '{progress} 받았어요. 앱을 닫아도 계속 받아요',
        ),
        complete: const bd.TaskNotification(
          '요약 모델을 다 받았어요',
          '이제 중요 메일 분류·요약·답장 초안을 써요',
        ),
        error: const bd.TaskNotification('요약 모델을 받지 못했어요', '앱을 열고 다시 받아 주세요'),
        progressBar: true,
      );
    // Leftovers of flutter_gemma's own downloader, used by an early build.
    await downloader.cancelAll(group: 'smart_downloads');
    // Still running from an earlier session, or paused by Android.
    // The saved record has how far it got and whether it is still queued.
    if (await downloader.taskForId(_task.taskId) != null) {
      final record = await downloader.database.recordForId(_task.taskId);
      progress.value = ((record?.progress ?? 0).clamp(0, 1) * 100).floor();
      waiting.value = record != null && waitingForNetwork(record.status);
    }
    final paused = await downloader.database.allRecordsWithStatus(
      bd.TaskStatus.paused,
      group: _group,
    );
    for (final record in paused) {
      if (record.task case final bd.DownloadTask task
          when await downloader.resume(task)) {
        progress.value ??= (record.progress * 100).floor();
      }
    }
    // A finished file of another build (main's, fetched before the pin)
    // never opens: dropped, so it's fetched again on Wi-Fi.
    final file = await _path;
    if (await downloader.taskForId(_task.taskId) == null &&
        await file.exists() &&
        await file.length() != bytes) {
      debugPrint('summary model of another build, deleted');
      await file.delete();
    }
    await FlutterGemma.initialize();
  }

  /// Shows "waiting" only once queued for a while: a resume (the mobile
  /// data switch, Android's 9-minute restart) queues it for a moment too.
  Timer? _waitingSoon;

  void _onStatus(bd.TaskStatusUpdate update) {
    _waitingSoon?.cancel();
    switch (update.status) {
      case bd.TaskStatus.enqueued || bd.TaskStatus.waitingToRetry:
        _waitingSoon = Timer(
          const Duration(seconds: 3),
          () => waiting.value = true,
        );
      case bd.TaskStatus.running:
        waiting.value = false;
      case bd.TaskStatus.complete:
        waiting.value = false;
        failed = false;
        progress.value = null;
      case bd.TaskStatus.failed || bd.TaskStatus.notFound:
        debugPrint(
          'summary model download failed: '
          '${update.responseStatusCode} ${update.exception?.description}',
        );
        waiting.value = false;
        failed = true;
        progress.value = null;
      case bd.TaskStatus.canceled:
        waiting.value = false;
        progress.value = null;
      default:
    }
  }

  Future<File> get _path async => File(await _task.filePath());

  Future<InferenceChat>? _chat;
  final _done = <String, String>{};

  /// One summary at a time; the model holds a single session.
  Future<void> _lock = Future.value();

  /// No token for this long means a stuck answer: it is cancelled, so the
  /// lock frees and later commands, summaries and judging still run. The
  /// first token waits longer: reading a long prompt on a phone CPU is slow.
  static const _stalled = Duration(seconds: 30);
  static const _firstToken = Duration(minutes: 2);

  /// The OS downloader writes the file under its name only once complete.
  Future<bool> get installed async {
    await _ready();
    return (await _path).exists();
  }

  /// Starts the download and returns; [progress] follows it.
  Future<void> download() async {
    await _ready();
    if (progress.value != null) return;
    progress.value = 0;
    // Lets the progress notification show while the app is closed; the
    // download works without it.
    await bd.FileDownloader().permissions.request(
      bd.PermissionType.notifications,
    );
    await _enqueue(_task);
  }

  /// Queued but not started: waiting for Wi-Fi ([applyMobileData]) or for
  /// any working connection.
  final waiting = ValueNotifier<bool>(false);

  /// Stops a download or removes the model, after any summary running.
  /// False if the file couldn't be removed.
  Future<bool> delete() async {
    await _ready();
    await bd.FileDownloader().cancelTaskWithId(_task.taskId);
    // Held, so no summary or judging opens the model while it goes.
    final prior = _lock;
    final release = Completer<void>();
    _lock = release.future;
    try {
      await prior;
      await _dropChat();
      final model = _model;
      _model = null;
      try {
        await model?.close();
      } catch (_) {}
      _done.clear();
      final file = await _path;
      if (await file.exists()) await file.delete();
    } on FileSystemException {
      return false;
    } finally {
      release.complete();
    }
    _waitingSoon?.cancel();
    waiting.value = false;
    progress.value = null;
    return true;
  }

  Future<void> _enqueue(bd.DownloadTask task) async {
    failed = false;
    if (!await bd.FileDownloader().enqueue(task)) {
      failed = true;
      progress.value = null;
    }
  }

  Future<InferenceChat> _open() async {
    await _ready();
    // Registers the downloaded file in place and marks it active.
    await FlutterGemma.installModel(
      modelType: ModelType.gemmaIt,
    ).fromFile((await _path).path).install();
    InferenceModel model;
    try {
      model = await FlutterGemma.getActiveModel(
        maxTokens: 4096,
        preferredBackend: _forceCpu
            ? PreferredBackend.cpu
            : PreferredBackend.gpu,
      );
    } catch (e) {
      debugPrint('GPU model failed, using CPU: $e');
      model = await FlutterGemma.getActiveModel(
        maxTokens: 4096,
        preferredBackend: PreferredBackend.cpu,
      );
    }
    _model = model;
    return model.createChat(temperature: 0.2, topK: 1);
  }

  /// The loaded model, which holds the file open until closed.
  InferenceModel? _model;

  /// The summary of [mail] so far, growing as the model writes it.
  Stream<String> summarize(Mail mail) async* {
    final key = '${mail.account?.address}/${mail.uid}/${mail.subject}';
    if (_done[key] case final summary?) {
      yield summary;
      return;
    }
    final prior = _lock;
    final release = Completer<void>();
    _lock = release.future;
    await prior;
    InferenceChat? chat;
    var finished = false;
    try {
      chat = await (_chat ??= _open().catchError((Object e) {
        _chat = null;
        throw e;
      }));
      await chat.clearHistory();
      await chat.addQueryChunk(Message.text(text: _prompt(mail), isUser: true));
      var text = '';
      await for (final response in stallGuard(
        chat.generateChatResponseAsync(),
        first: _firstToken,
        gap: _stalled,
      )) {
        if (response is TextResponse) {
          text += response.token;
          yield '${summaryLabel(mail)}${text.trim()}';
        }
      }
      finished = true;
      _done[key] = '${summaryLabel(mail)}${text.trim()}';
    } on TimeoutException {
      // Stopped before the session is closed under it.
      await chat?.stopGeneration().catchError((_) {});
      finished = true;
      await _dropChat();
      rethrow;
    } finally {
      // Left the screen mid-summary: stop so the next one isn't kept waiting.
      if (!finished) await chat?.stopGeneration().catchError((_) {});
      release.complete();
    }
  }

  /// Gemma's whole answer to [prompt], for voice commands and replies.
  /// Waits its turn behind a summary: reading only starts once the
  /// summary is written, so while the user talks over it the model is free.
  Future<String> complete(String prompt) async {
    final prior = _lock;
    final release = Completer<void>();
    _lock = release.future;
    await prior;
    InferenceChat? chat;
    try {
      chat = await (_chat ??= _open().catchError((Object e) {
        _chat = null;
        throw e;
      }));
      await chat.clearHistory();
      await chat.addQueryChunk(Message.text(text: prompt, isUser: true));
      final text = StringBuffer();
      await for (final response in stallGuard(
        chat.generateChatResponseAsync(),
        first: _firstToken,
        gap: _stalled,
      )) {
        if (response is TextResponse) text.write(response.token);
      }
      return text.toString().trim();
    } on TimeoutException {
      await chat?.stopGeneration().catchError((_) {});
      await _dropChat();
      rethrow;
    } finally {
      release.complete();
    }
  }

  /// After a stalled answer the session may be wedged: it's closed, and the
  /// next call opens a fresh one instead of stalling again.
  Future<void> _dropChat() async {
    final stuck = _chat;
    _chat = null;
    try {
      await (await stuck)?.close();
    } catch (_) {}
  }

  static String _prompt(Mail mail) {
    // Links mean nothing read aloud and cost tokens, so the model never sees them.
    final text = cleanForSummary(
      mail.body.replaceAll(RegExp(r'(https?://|www\.)\S+'), ''),
    );
    final body = summaryBody(text);
    return '다음 메일을 한국어 2~3문장으로 요약해 주세요. '
        '소리 내어 읽어 줄 글이니 목록 기호나 마크다운 없이 자연스러운 문장으로 쓰고, '
        '누가 보냈는지, 왜 보냈는지, 핵심 내용 순서로 써 주세요. '
        '날짜·마감·금액이 있으면 꼭 넣고, '
        '링크와 웹 주소는 빼 주세요.\n\n'
        '보낸 사람: ${mail.from}\n제목: ${mail.subject}\n\n$body';
  }
}

/// [source], failing with a [TimeoutException] when nothing comes within
/// [first] at the start or within [gap] after that.
Stream<T> stallGuard<T>(
  Stream<T> source, {
  required Duration first,
  required Duration gap,
}) async* {
  final tokens = StreamIterator(source);
  try {
    var wait = first;
    while (await tokens.moveNext().timeout(wait)) {
      yield tokens.current;
      wait = gap;
    }
  } finally {
    await tokens.cancel();
  }
}
