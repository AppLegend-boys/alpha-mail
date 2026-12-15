import 'package:alpha_mail/voice/model_downloads.dart';
import 'package:alpha_mail/voice/read_model.dart';
import 'package:alpha_mail/voice/speech.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('ReadModel downloads the pinned fp32 files', () {
    const m = ReadModel.supertonic;
    expect(m.files, {
      'onnx/duration_predictor.onnx': 3700147,
      'onnx/text_encoder.onnx': 36416150,
      'onnx/vector_estimator.onnx': 256534781,
      'onnx/vocoder.onnx': 101424195,
      'onnx/tts.json': 8253,
      'voice.bin': 517168,
      'unicode_indexer.bin': 262144,
    });
    expect(
      ReadModel.urlOf('onnx/vocoder.onnx'),
      'https://huggingface.co/Supertone/supertonic-3/resolve/3cadd1ee6394adea1bd021217a0e650ede09a323/onnx/vocoder.onnx',
    );
    expect(
      ReadModel.urlOf('voice.bin'),
      'https://huggingface.co/csukuangfj2/sherpa-onnx-supertonic-3-tts-int8-2026-05-11/resolve/cca5a0e6c96e1d2c720986bf7e75fcc81dee3ae4/voice.bin',
    );
    expect(m.tasks.map((t) => t.group).toSet(), {'supertonic'});
    expect(
      m.tasks.firstWhere((t) => t.metaData == 'onnx/vocoder.onnx').directory,
      'models/supertonic/onnx',
    );
  });

  test('one download queue covers speech and read models', () {
    expect(
      ModelDownloads.models,
      containsAll([...SpeechModel.values, ReadModel.supertonic]),
    );
    expect(readVoices, hasLength(10));
  });

  test('reading waits, with a note, while the read voice installs', () {
    final downloads = ModelDownloads(onDone: (_) async {});
    expect(downloads.readInstalling, isNull);
    downloads.downloading = SpeechModel.senseVoice;
    expect(downloads.readInstalling, isNull);
    downloads.downloading = ReadModel.supertonic;
    expect(downloads.readInstalling, '읽기 목소리 설치 중 0%');
  });
}
