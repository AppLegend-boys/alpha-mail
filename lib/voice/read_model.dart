import 'dart:io';

import 'package:background_downloader/background_downloader.dart' as bd;
import 'package:path_provider/path_provider.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

/// A model the OS downloads file by file into app support storage: the
/// speech recognisers ([SpeechModel]) and the read-aloud voice ([ReadModel]).
/// An enum, so its `name` is the download group and folder under `models/`.
abstract interface class DownloadModel implements Enum {
  String get label;
  String get size;

  /// File path under the model's folder → byte size; the size doubles as a
  /// completeness check.
  Map<String, int> get files;
  List<bd.DownloadTask> get tasks;
}

/// One background download per file; `metaData` holds the file's key and
/// `group` the model's name.
// ponytail: iOS backs up app support to iCloud; exclude the models with
// NSURLIsExcludedFromBackupKey if backup size becomes a complaint.
List<bd.DownloadTask> modelTasks(
  String name,
  Iterable<String> files,
  String Function(String file) url,
) => [
  for (final file in files)
    bd.DownloadTask(
      url: url(file),
      baseDirectory: bd.BaseDirectory.applicationSupport,
      directory: file.contains('/')
          ? 'models/$name/${file.substring(0, file.lastIndexOf('/'))}'
          : 'models/$name',
      filename: file.split('/').last,
      group: name,
      metaData: file,
      updates: bd.Updates.statusAndProgress,
      // Android stops workers after 9 minutes; pausing lets it resume.
      allowPause: true,
      retries: 3,
    ),
];

/// Every file of [model] is on the phone at full size.
Future<bool> modelDownloaded(DownloadModel model) async {
  for (final task in model.tasks) {
    if (!await fileDone(task, model.files[task.metaData])) return false;
  }
  return true;
}

/// Folder holding [model]'s files.
Future<String> modelDir(DownloadModel model) async =>
    '${(await getApplicationSupportDirectory()).path}/models/${model.name}';

/// [task]'s file is on the phone at [size] bytes, after moving one an older
/// build left in the cache.
Future<bool> fileDone(bd.DownloadTask task, int? size) async {
  final file = File(await task.filePath());
  if (await file.exists()) return await file.length() == size;
  // Older builds saved models in the cache; move any that survived.
  final old = File(
    await task.copyWith(baseDirectory: bd.BaseDirectory.temporary).filePath(),
  );
  if (!await old.exists() || await old.length() != size) return false;
  await file.parent.create(recursive: true);
  try {
    await old.rename(file.path);
  } on FileSystemException {
    await old.copy(file.path); // Different volume on some phones.
    await old.delete();
  }
  return true;
}

/// Supertonic 3 voice names; the index is the sherpa speaker id, as
/// `voice.bin` merges the F1…F5, M1…M5 style files in name order.
const readVoices = [
  '여자 1',
  '여자 2',
  '여자 3',
  '여자 4',
  '여자 5',
  '남자 1',
  '남자 2',
  '남자 3',
  '남자 4',
  '남자 5',
];

/// The read-aloud voice: Supertonic 3 at full precision (fp32), chosen over
/// the int8 build for sound quality. The ONNX files come from Supertone; the
/// two files sherpa-onnx needs in its own format (same data) from its repo.
/// Both are pinned so an upstream change can't break the size check.
enum ReadModel implements DownloadModel {
  supertonic;

  @override
  String get label => '읽기 목소리';
  @override
  String get size => '약 400MB';

  @override
  Map<String, int> get files => const {
    'onnx/duration_predictor.onnx': 3700147,
    'onnx/text_encoder.onnx': 36416150,
    'onnx/vector_estimator.onnx': 256534781,
    'onnx/vocoder.onnx': 101424195,
    'onnx/tts.json': 8253,
    'voice.bin': 517168,
    'unicode_indexer.bin': 262144,
  };

  static String urlOf(String file) => file.startsWith('onnx/')
      ? 'https://huggingface.co/Supertone/supertonic-3/resolve/3cadd1ee6394adea1bd021217a0e650ede09a323/$file'
      : 'https://huggingface.co/csukuangfj2/sherpa-onnx-supertonic-3-tts-int8-2026-05-11/resolve/cca5a0e6c96e1d2c720986bf7e75fcc81dee3ae4/$file';

  @override
  List<bd.DownloadTask> get tasks => modelTasks(name, files.keys, urlOf);

  Future<bool> get downloaded => modelDownloaded(this);
  Future<String> get dir => modelDir(this);

  sherpa.OfflineTtsConfig config(String dir) => sherpa.OfflineTtsConfig(
    model: sherpa.OfflineTtsModelConfig(
      supertonic: sherpa.OfflineTtsSupertonicModelConfig(
        durationPredictor: '$dir/onnx/duration_predictor.onnx',
        textEncoder: '$dir/onnx/text_encoder.onnx',
        vectorEstimator: '$dir/onnx/vector_estimator.onnx',
        vocoder: '$dir/onnx/vocoder.onnx',
        ttsJson: '$dir/onnx/tts.json',
        unicodeIndexer: '$dir/unicode_indexer.bin',
        voiceStyle: '$dir/voice.bin',
      ),
      numThreads: 2,
      debug: false,
    ),
  );
}
