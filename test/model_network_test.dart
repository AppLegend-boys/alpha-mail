import 'package:alpha_mail/voice/model_downloads.dart';
import 'package:background_downloader/background_downloader.dart' as bd;
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('망 규칙: 허용일 때만 조건 없음, 안 물었으면 Wi-Fi만', () {
    expect(wifiRule(true), bd.RequireWiFi.forNoTasks);
    expect(wifiRule(false), bd.RequireWiFi.forAllTasks);
    expect(wifiRule(null), bd.RequireWiFi.forAllTasks);
  });

  test('대기 상태만 기다리는 중으로 봄', () {
    expect(waitingForNetwork(bd.TaskStatus.enqueued), isTrue);
    expect(waitingForNetwork(bd.TaskStatus.waitingToRetry), isTrue);
    expect(waitingForNetwork(bd.TaskStatus.running), isFalse);
    expect(waitingForNetwork(bd.TaskStatus.paused), isFalse);
    expect(waitingForNetwork(bd.TaskStatus.complete), isFalse);
  });
}
