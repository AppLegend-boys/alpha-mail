# Supertonic 3 TTS Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 폰 내장 TTS(`flutter_tts`)를 기기 안 Supertonic 3 fp32(sherpa_onnx)로 바꾸고, 음성 설정에서 목소리 10개 중 하나를 고르게 한다.

**Architecture:** `Reader`(lib/voice/tts.dart)의 바깥 사용법은 그대로 두고 안쪽만 바꾼다. 소리 만들기는 별도 isolate의 `sherpa.OfflineTts`, 재생은 `audioplayers`. 모델 파일은 기존 `ModelDownloads`를 음성인식·읽기 모델 공통으로 넓혀 받는다.

**Tech Stack:** Flutter, `sherpa_onnx 1.13.8`(이미 있음), `audioplayers`(새로), `background_downloader`(이미 있음).

**Spec:** `docs/superpowers/specs/2026-11-26-supertonic-tts-design.md`

## Global Constraints

- 메일 내용·음성을 외부 서버로 보내지 않는다. 모델 다운로드만 네트워크를 쓴다.
- 모델은 앱 번들에 넣지 않는다. `background_downloader` 포그라운드 다운로드, 그룹별 콜백(공용 업데이트 스트림 금지).
- 모델 파일·revision·바이트 크기는 스펙 "모델 파일" 표 그대로(합계 약 399MB, 화면 문구 "약 400MB").
- 낭독 언어는 항상 `ko`. 목소리 sid: 0~4 = F1~F5(여자 1~5), 5~9 = M1~M5(남자 1~5). (`voice.bin`은 JSON 파일명 정렬 순으로 합쳐짐)
- `Reader`의 공개 API(`instance`, `speaking`, `speak(text, {then})`, `stop()`, `cut`)와 반환 규칙(문제 문구 / `Reader.cut` / null)은 바꾸지 않는다.
- 낭독 중에도 녹음(`record`)이 동작해야 한다. 오디오 설정을 재생 전용으로 두지 않는다.
- 새 오류 문구는 한 줄, 끝에 `(X-00)` 코드, 설명은 `lib/screens/help.dart`의 `problems`에.
- 폰 앱만. 새 macOS 코드는 넣지 않는다.

## Review Focus

1. **끊긴 뒤 늦게 나오는 소리**: isolate가 문장을 만드는 중에 `stop()`/새 `speak`가 오면, 그 결과는 재생되지 않아야 한다. → Task 2 Step 6 기기 확인 + Task 4 체크리스트.
2. **첫 읽기의 모델 불러오기(수 초)** 중 `stop()`: `speaking`이 false로 돌아오고 불러오기가 끝난 뒤에도 소리가 나지 않아야 한다. → Task 4 체크리스트.
3. **모델 삭제 시 Reader가 모델을 들고 있음**: 삭제 전에 worker를 내려야 하고, 삭제 뒤 `speak`는 V-01을 돌려줘야 한다. → Task 3 Step 3, Task 4 체크리스트.
4. **음성인식 모델을 받는 중 읽기 모델 받기** (또는 반대): 한 번에 하나만. "…받는 중이에요" 안내. → Task 1 테스트 `ModelDownloads.models`가 둘 다 포함, Task 3 `requestReadDownload`.
5. **읽을 게 없는 글** (링크·이모지뿐이라 `speakable` 뒤 빈 글): 빈 문장은 만들지 않고 바로 null. → Task 2 `speechSentences` 테스트.

---

### Task 1: 공통 다운로드 모델 + `ReadModel`

**Files:**
- Create: `lib/voice/read_model.dart`
- Modify: `lib/voice/speech.dart:30-135` (`SpeechModel`), `lib/voice/model_downloads.dart`, `lib/screens/home.dart:37`
- Test: `test/read_model_test.dart`

**Interfaces:**
- Produces:
  - `abstract interface class DownloadModel { String get name; String get label; String get size; Map<String, int> get files; List<bd.DownloadTask> get tasks; Future<bool> get downloaded; Future<String> get dir; }` — `lib/voice/read_model.dart`에 둔다. `SpeechModel implements DownloadModel`.
  - `enum ReadModel implements DownloadModel { supertonic }` — `label: '읽기 목소리'`, `size: '약 400MB'`, `files`: 스펙 표의 7개(키는 저장 경로 `onnx/vocoder.onnx`, `voice.bin` 등, 값은 바이트). 파일별 URL은 `static String urlOf(String file)`(onnx/ 로 시작하면 Supertone revision, 아니면 csukuangfj2 revision).
  - `ReadModel.supertonic.config(String dir) → sherpa.OfflineTtsConfig` (numThreads는 빌더 판단, 기본 2).
  - `const readVoices = ['여자 1', '여자 2', '여자 3', '여자 4', '여자 5', '남자 1', '남자 2', '남자 3', '남자 4', '남자 5'];` (인덱스 = sid)
  - `ModelDownloads.models → List<DownloadModel>` = `[...SpeechModel.values, ...ReadModel.values]`; `downloading`/`failed`/`shown`/`onPhone`는 `DownloadModel` 타입으로; `onDone: Future<void> Function(DownloadModel)`.
  - `static Future<bool> fileDone(bd.DownloadTask task)`는 `ModelDownloads.models`에서 그룹을 찾도록(지금 `SpeechModel.forGroup`만 봄).
  - `static ModelDownloads? current` — `init()`에서 `this`로 설정. Task 6의 안내 창이 쓴다.

- [ ] **Step 1: Write the failing test** (`test/read_model_test.dart`)

```dart
test('ReadModel downloads the pinned fp32 files', () {
  final m = ReadModel.supertonic;
  expect(m.files, {
    'onnx/duration_predictor.onnx': 3700147,
    'onnx/text_encoder.onnx': 36416150,
    'onnx/vector_estimator.onnx': 256534781,
    'onnx/vocoder.onnx': 101424195,
    'onnx/tts.json': 8253,
    'voice.bin': 517168,
    'unicode_indexer.bin': 262144,
  });
  expect(ReadModel.urlOf('onnx/vocoder.onnx'),
      'https://huggingface.co/Supertone/supertonic-3/resolve/3cadd1ee6394adea1bd021217a0e650ede09a323/onnx/vocoder.onnx');
  expect(ReadModel.urlOf('voice.bin'),
      'https://huggingface.co/csukuangfj2/sherpa-onnx-supertonic-3-tts-int8-2026-05-11/resolve/cca5a0e6c96e1d2c720986bf7e75fcc81dee3ae4/voice.bin');
  expect(m.tasks.map((t) => t.group).toSet(), {'supertonic'});
  expect(m.tasks.firstWhere((t) => t.metaData == 'onnx/vocoder.onnx').directory, 'models/supertonic/onnx');
});

test('one download queue covers speech and read models', () {
  expect(ModelDownloads.models, containsAll([...SpeechModel.values, ReadModel.supertonic]));
  expect(readVoices, hasLength(10));
});
```

- [ ] **Step 2: Run** `flutter test test/read_model_test.dart` — Expected: FAIL (`ReadModel` 없음)
- [ ] **Step 3: Implement** — `ReadModel.tasks`는 `SpeechModel.tasks`와 같은 옵션(applicationSupport, allowPause, retries 3, statusAndProgress)에 `url: urlOf(file)`. `ModelDownloads`의 `SpeechModel.values` 순회를 `models`로, 알림 문구는 `'${model.label} 모델을 내려받고 있어요'`처럼 `label`을 그대로 쓰면 읽기 모델은 "읽기 목소리 모델을…"이 된다(음성인식은 지금 문구 유지). `home.dart:37`의 `onDone`은 `(m) async { if (m is SpeechModel) await _speech.switchWhenFree(m); }`. `voice_settings.dart`의 `DownloadBanner`, `requestDownload`가 `DownloadModel`로 컴파일되게 맞춘다(`downloads.downloading case final busyWith?`의 `.label`은 인터페이스에 있음).
- [ ] **Step 4: Run** `flutter test && flutter analyze` — Expected: all pass, No issues found
- [ ] **Step 5: Commit** `git commit -m "Let model downloads carry the Supertonic read model"`

---

### Task 2: `Reader`를 Supertonic으로

**Files:**
- Modify: `lib/voice/tts.dart` (`Reader` 클래스만; `speechParts`·`spokenBody`·`speakable`는 유지), `pubspec.yaml` (`flutter_tts` 제거, `audioplayers` 추가), `lib/screens/settings.dart` (`AppSettings.readVoice`), `lib/screens/home.dart` (설정을 Reader에 전달)
- Test: `test/widget_test.dart` (기존 tts 테스트 옆)

**Interfaces:**
- Consumes: `ReadModel.supertonic.downloaded`, `.dir`, `.config(dir)` (Task 1)
- Produces:
  - `Reader.voice` (`int`, sid 0~9) — 바꾸면 다음 문장부터 적용, 모델은 다시 안 불러옴.
  - `Future<void> Reader.unload()` — worker를 내리고 다음 `speak`에서 다시 불러옴. Task 3 삭제가 쓴다.
  - `Iterable<String> speechSentences(String text)` (`@visibleForTesting`, top-level) — `speechParts` 결과를 문장 끝(`.?!` + 공백, 줄바꿈, `다.`/`요.` 포함)에서 더 나눔. 빈 문장·공백뿐인 문장은 내보내지 않음.
  - `AppSettings.readVoice` (`int`, JSON 키 `'readVoice'`, 기본값은 Task 4에서 들어 보고 정함; 그 전엔 0).
  - 모델이 없을 때 `speak`의 반환: `'읽기 목소리 모델을 받아 주세요. (V-01)'` — 상수 `Reader.noModel`.

- [ ] **Step 1: Write the failing test**

```dart
test('speechSentences cuts at sentence ends and drops empty ones', () {
  expect(speechSentences('안녕하세요. 회의는 3시예요!\n\n내일 봬요?'),
      ['안녕하세요.', '회의는 3시예요!', '내일 봬요?']);
  expect(speechSentences(speakable('🙂 https://a.b/c')).where((s) => s.trim().isEmpty), isEmpty);
  expect(speechSentences(''), isEmpty);
  // A 1000-char line without stops still comes out, within the engine cap.
  expect(speechSentences('가' * 2500).every((s) => s.length <= 1000), isTrue);
});
```

- [ ] **Step 2: Run** `flutter test test/widget_test.dart` — Expected: FAIL (`speechSentences` 없음)
- [ ] **Step 3: Implement `speechSentences`**, run test — Expected: PASS
- [ ] **Step 4: Implement the new `Reader`**
  - isolate worker: `_OfflineWorker`(`speech.dart:138`)와 같은 모양으로 `_TtsWorker`를 `tts.dart`에 둔다. 메시지 `(String text, int sid)` → 응답 `Float32List` 샘플(실패 시 빈 리스트). isolate 안에서 `sherpa.initBindings()`, `OfflineTts(config)`, `generateWithConfig(text:, config: OfflineTtsGenerationConfig(sid: sid, extra: {'lang': 'ko'}))`. `numSteps`/`speed`는 기본값으로 시작(Task 4에서 조정 가능).
  - 첫 `speak`에서 `ReadModel.supertonic.downloaded`가 false면 `Reader.noModel` 반환. true면 worker를 띄우고 계속 들고 있는다.
  - 재생: 문장마다 `sherpa.writeWave`로 임시 폴더에 WAV를 쓰고 `AudioPlayer.play(DeviceFileSource(path))`, `onPlayerComplete`를 기다린다. 재생하는 동안 다음 문장을 worker에 미리 보낸다(1개 앞).
  - 끊기: 지금의 `_run` 번호 방식. 결과가 도착했을 때 `run != _run`이면 버린다. `stop()`은 `_player.stop()`.
  - 오디오 설정: `AudioPlayer.global.setAudioContext`로 iOS `playAndRecord`(+ `defaultToSpeaker`, `allowBluetoothA2DP`), Android는 `record`의 통화 모드 녹음과 함께 들리는 값. 정확한 값은 Step 6 기기 확인으로 정한다.
  - `then`·`speaking`·반환 규칙은 지금 코드와 같게.
  - `home.dart`: 설정을 불러온 뒤 `Reader.instance.voice = _settings.readVoice`.
- [ ] **Step 5: Run** `flutter pub get && flutter analyze && flutter test` — Expected: No issues found, all pass. `grep -rn flutter_tts lib pubspec.yaml` — Expected: 결과 없음
- [ ] **Step 6: 기기 확인** (모델은 Task 3 전이라 개발 중엔 `ReadModel` 폴더에 직접 넣어도 됨): 메일 하나 읽기 → 읽는 중 "그만" → 즉시 멈춤, 늦게 나오는 문장 없음. 낭독 중 "다음"이 인식됨.
- [ ] **Step 7: Commit** `git commit -m "Read aloud with Supertonic 3 instead of the phone's voice"`

---

### Task 3: 음성 설정 — 읽기 모델 받기·삭제

**Files:**
- Modify: `lib/screens/voice_settings.dart:104-114` ('읽어 주는 목소리' 자리의 "변경 곧 지원" 줄)
- Test: 없음 (화면 배선; Task 4 기기 확인으로 검증)

**Interfaces:**
- Consumes: `ModelDownloads.start(DownloadModel)`, `onPhone`, `forget`, `Reader.unload()`
- Produces: `Future<void> requestReadDownload(BuildContext context, ModelDownloads downloads)` (`voice_settings.dart`) — 다른 모델을 받는 중이면 지금 `requestDownload`처럼 스낵바, 아니면 창: 제목 `'읽기 목소리 모델을 내려받을까요?'`, 본문 `'메일을 읽어 주는 Supertonic 목소리 파일 약 400MB를 한 번 내려받아요. Wi-Fi 연결을 권장해요.\n\n화면이 꺼지거나 다른 앱을 써도 계속 받아요. 받은 뒤에는 인터넷 없이 이 휴대폰 안에서만 읽어요.'`, 버튼 `나중에`/`내려받기`.

- [ ] **Step 1: '읽어 주는 목소리' 그룹을 바꾼다**: 모델 없음 → `Supertonic · 약 400MB` + `내려받기`(→ `requestReadDownload`); 받는 중 → `내려받는 중…`(위 `DownloadBanner`가 진행률); 받음 → `삭제`(확인 창 문구는 음성인식 `_delete`와 같은 형식, `휴대폰 공간 약 400MB가 비워져요…`).
- [ ] **Step 2: 삭제 구현** — `await Reader.instance.unload()` 뒤 `Directory(await ReadModel.supertonic.dir)`의 상위 `models/supertonic` 삭제, `downloads.forget(ReadModel.supertonic)`.
- [ ] **Step 3: Run** `flutter analyze && flutter test` — Expected: No issues found, all pass
- [ ] **Step 4: Commit** `git commit -m "Download and delete the read voice in 음성 설정"`

---

### Task 4: 속도 확인 (멈춤 지점)

사용자 폰에서 직접 잰다. 코드 변경 없음(재기 위한 임시 로그는 커밋하지 않음).

- [ ] **Step 1**: `flutter run -d <device-id>` (release 또는 profile 모드), 음성 설정에서 읽기 모델을 받는다.
- [ ] **Step 2**: 긴 메일 하나를 읽히며 잰다: (a) `speak` 호출 → 첫 소리까지 시간(모델 첫 불러오기 포함/제외 둘 다), (b) 문장 사이 끊김 여부, (c) 문장별 생성 시간 ÷ 재생 길이.
- [ ] **Step 3**: 체크리스트 — Review Focus 1·2·3: 생성 중 "그만" / 첫 불러오기 중 "그만" / 삭제 뒤 읽기 → V-01. 차량·이어폰 블루투스에서 낭독 음질과 "그만" 인식.
- [ ] **Step 4**: 목소리 10개를 한국어로 들어 보고 기본 목소리를 정해 `AppSettings.readVoice` 기본값에 넣는다(커밋).
- [ ] **Step 5: 판정** — 기준: 첫 소리 2초 안(첫 불러오기 제외), 문장 사이 끊김 없음. **못 미치면 여기서 멈추고 사용자에게 결과를 보여 주고 묻는다**(int8 전환 등). 통과하면 Task 5로.

---

### Task 5: 목소리 고르기·미리 듣기

**Files:**
- Modify: `lib/screens/voice_settings.dart` (Task 3의 '받음' 상태), `lib/screens/settings.dart`(저장), `lib/screens/home.dart`(VoiceSettingsScreen에 설정·저장 콜백 전달; 기존 화면이 설정을 넘기는 방식 따름)
- Test: `test/widget_test.dart`

**Interfaces:**
- Consumes: `readVoices`, `Reader.voice`, `AppSettings.readVoice`
- Produces: 없음

- [ ] **Step 1: Write the failing test**

```dart
test('AppSettings keeps the read voice', () {
  final json = jsonDecode(jsonEncode(const AppSettings(readVoice: 7).toJson()));
  expect(AppSettings.fromJson(json).readVoice, 7);
});
```
(`load`/`save`가 쓰는 JSON 변환을 `toJson`/`fromJson`으로 꺼낸다 — 지금은 인라인.)

- [ ] **Step 2: Run** — Expected: FAIL
- [ ] **Step 3: Implement** — '받음' 상태에 `readVoices` 10줄: 고른 것 표시, 줄을 누르면 선택(→ `Reader.instance.voice`, 설정 저장), 줄마다 미리 듣기 버튼(`Reader.instance.speak('새 메일 세 통이 있어요.')`를 그 목소리로; 다시 누르면 `stop`). 부품은 `MenuGroup`/`MenuRow`, `DESIGN.md` 따름.
- [ ] **Step 4: Run** `flutter analyze && flutter test` — Expected: pass
- [ ] **Step 5: Commit** `git commit -m "Pick and preview the read voice"`

---

### Task 6: 막히는 곳에서 바로 받기 + V-01 문구

**Files:**
- Modify: `lib/screens/help.dart:81-95` (`V-01`), `lib/screens/help.dart:108` (`showProblem`), `lib/screens/compose.dart:236` (`_snack(problem)` → `showProblem`)
- Test: `test/widget_test.dart`

**Interfaces:**
- Consumes: `Reader.noModel`, `requestReadDownload` (Task 3), `ModelDownloads.current` (Task 1)

판단: 낭독이 필요한 모든 곳(음성 홈 질문, 메일 읽기, 말로 보내기 확인, 블루투스 자동 실행의 첫 질문)은 이미 `speak`의 문제를 `showProblem`으로 보낸다. 그래서 `showProblem`이 V-01을 받으면 스낵바 대신 `requestReadDownload` 창을 띄우는 한 곳 수정으로 모두 덮는다. 블루투스 자동 실행도 앱이 앞에 떠 있으니 같은 창이 뜬다(스펙의 "알림으로 안내"는 이걸로 대신함 — Claude의 판단).

- [ ] **Step 1: Write the failing test**

```dart
testWidgets('V-01 offers the read model download instead of a snackbar', (tester) async {
  // pump a Scaffold with a button calling showProblem(context, Reader.noModel)
  // with ModelDownloads.current = a ModelDownloads(onDone: (_) async {})
  // tap → expect(find.text('읽기 목소리 모델을 내려받을까요?'), findsOneWidget)
});
```
기존 `every error code in a message is explained in 도움말` 테스트가 `Reader.noModel`의 V-01도 보도록 목록에 넣는다.

- [ ] **Step 2: Run** — Expected: FAIL
- [ ] **Step 3: Implement** — `showProblem`: `problemCode(message) == 'V-01' && ModelDownloads.current != null`이면 `requestReadDownload`. `V-01` 항목: title `'읽기 목소리 모델 없음'`, cause `'메일 내용이 밖으로 나가지 않도록 휴대폰 안에서 목소리를 만들어요. 그 목소리 모델이 아직 없어요.'`, steps `['설정 > 음성 설정 > 읽어 주는 목소리에서 내려받기를 눌러요.', '다 받으면 바로 읽어 드려요.']`.
- [ ] **Step 4: Run** `flutter analyze && flutter test` — Expected: pass
- [ ] **Step 5: Commit** `git commit -m "Offer the read voice download where reading is blocked"`

---

### Task 7: 라이선스·문서 정리

**Files:**
- Create: `assets/licenses/supertonic-LICENSE.txt` (`https://huggingface.co/Supertone/supertonic-3/resolve/3cadd1ee6394adea1bd021217a0e650ede09a323/LICENSE` 전문 그대로)
- Modify: `pubspec.yaml` (assets), `lib/main.dart:13` 옆 (`LicenseRegistry.addLicense`로 `['Supertonic 3']` 등록, `OFL.txt`와 같은 방식), `AGENTS.md`, `TIMELINE.md`
- Test: `flutter test` 전체

- [ ] **Step 1**: LICENSE 받아 넣고 등록.
- [ ] **Step 2**: AGENTS.md — `tts.dart` 줄을 "`Reader`, Supertonic 3 fp32(sherpa-onnx) 낭독, `audioplayers` 재생"으로, `mail/`·`voice/` 옆에 `read_model.dart` 추가, "Android TTS는 오프라인 목소리만 씀…" 줄 삭제.
- [ ] **Step 3**: TIMELINE.md 맨 위 2026-11-26에 작업과 **결정:**(fp32, 내장 TTS 제거, 막히는 곳에서 받기, 속도 결과) 기록.
- [ ] **Step 4: Run** `flutter analyze && flutter test` — Expected: No issues found, all pass
- [ ] **Step 5: Commit** `git commit -m "Ship the Supertonic license and update the docs"`
