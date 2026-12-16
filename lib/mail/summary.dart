import 'dart:async';
import 'dart:io';

import 'package:background_downloader/background_downloader.dart' as bd;
import 'package:flutter/foundation.dart';
import 'package:flutter_gemma/flutter_gemma.dart';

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
  static const _bytes = 2588147712;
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
    if (await downloader.taskForId(_task.taskId) != null) progress.value = 0;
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
        await file.length() != _bytes) {
      debugPrint('summary model of another build, deleted');
      await file.delete();
    }
    await FlutterGemma.initialize();
  }

  void _onStatus(bd.TaskStatusUpdate update) {
    switch (update.status) {
      case bd.TaskStatus.complete:
        failed = false;
        progress.value = null;
      case bd.TaskStatus.failed || bd.TaskStatus.notFound:
        debugPrint(
          'summary model download failed: '
          '${update.responseStatusCode} ${update.exception?.description}',
        );
        failed = true;
        progress.value = null;
      case bd.TaskStatus.canceled:
        progress.value = null;
      default:
    }
  }

  Future<File> get _path async => File(await _task.filePath());

  Future<InferenceChat>? _chat;
  final _done = <String, String>{};

  /// One summary at a time; the model holds a single session.
  Future<void> _lock = Future.value();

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

  /// At launch, without asking: 2.4 GB is too long a wait to put before
  /// the app, which works without the model meanwhile. Wi-Fi only, so no
  /// mobile data goes on it; a failed one is tried again next launch.
  // shortcut: queued for Wi-Fi it shows as 받는 중 0%, and a tap on 받기
  // can't move it to mobile data; add a "Wi-Fi 기다리는 중" state if asked.
  Future<void> fetchOnWifi() async {
    if (await installed || progress.value != null) return;
    progress.value = 0;
    await _enqueue(_task.copyWith(requiresWiFi: true));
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
    return model.createChat(temperature: 0.2, topK: 1);
  }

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
      await for (final response in chat.generateChatResponseAsync()) {
        if (response is TextResponse) {
          text += response.token;
          yield '${summaryLabel(mail)}${text.trim()}';
        }
      }
      finished = true;
      _done[key] = '${summaryLabel(mail)}${text.trim()}';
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
    try {
      final chat = await (_chat ??= _open().catchError((Object e) {
        _chat = null;
        throw e;
      }));
      await chat.clearHistory();
      await chat.addQueryChunk(Message.text(text: prompt, isUser: true));
      final text = StringBuffer();
      await for (final response in chat.generateChatResponseAsync()) {
        if (response is TextResponse) text.write(response.token);
      }
      return text.toString().trim();
    } finally {
      release.complete();
    }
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
