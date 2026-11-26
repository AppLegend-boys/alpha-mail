# Supertonic 3로 메일 읽기 — 설계

2026-11-26

## 왜

폰 내장 TTS(`flutter_tts`)는 목소리 품질이 낮고 폰마다 다르다. 메일 낭독 품질을 올리려고 기기 안에서 도는 Supertonic 3(한국어 지원, 44.1kHz)로 바꾼다.

## 목표

- 메일·안내 문장을 모두 Supertonic 3로 읽는다. 내장 TTS는 앱에서 뺀다(`flutter_tts` 의존성 제거).
- 음성 설정에서 목소리 10개(F1~F5, M1~M5) 중 하나를 고르고 미리 들을 수 있다.
- 바깥에서 본 `Reader` 동작은 지금과 같다: 끊기(`stop`), 새 `speak`가 앞 낭독을 끊음, `then`(요약을 기다렸다가 이어 읽기), `speaking` 알림, 반환값(문제 문구 / `Reader.cut` / null).

## 하지 않을 것

- 내장 TTS로 대신 읽기(모델이 없을 때 포함). 모델이 없으면 안내만 한다.
- 속도·높낮이 조절, 다국어 낭독(항상 `ko`).
- int8 압축본 사용. 품질이 목적이라 원본 fp32를 쓴다.
- 데스크탑(macOS) 지원.

## 실패로 보는 것

- 메일 내용이 기기 밖으로 나감 (외부 서버로 텍스트 전송 금지 규칙 그대로).
- `그만`이 낭독을 바로 멈추지 못함, 또는 끊긴 낭독의 다음 문장이 뒤늦게 재생됨.
- 소리를 만드는 동안 화면이 멈춤.

## 제약

- 모델은 앱 번들에 넣지 않고 처음 쓸 때 `background_downloader` 포그라운드 다운로드로 받는다(AGENTS.md). 다운로더는 그룹별 콜백으로 쓴다.
- 라이선스 BigScience OpenRAIL-M: 상업 사용 가능. 앱에 라이선스 사본과 사용 제한 조항을 넣어야 한다.
- 공식 GitHub 저장소는 2026-09-09에 보관 처리됨(업데이트 없음). 그래서 파일은 고정 revision으로 받는다.
- 같은 폰에서 Gemma 4 E2B(2.6GB)·음성인식 모델이 함께 돈다. 메모리 여유가 크지 않다.
- 폰에서 fp32 속도는 공개된 수치가 없다(전자책 단말기 RTF 0.3 정도만 알려짐).

## 방식

검토한 것:

1. **sherpa_onnx로 실행 (선택)** — 음성인식에 이미 쓰는 `sherpa_onnx 1.13.8`이 `OfflineTtsSupertonicModelConfig`를 지원한다(설치된 패키지에서 확인). 새 의존성은 재생용 하나뿐.
2. 공식 Flutter 예제(`flutter_onnxruntime`) — 의존성이 늘고 macOS에서만 테스트됨. 제외.
3. 모델: sherpa int8 압축본(약 145MB) vs 공식 fp32(약 400MB) — 사용자가 품질 때문에 **fp32**를 골랐다.

## 정한 것

### 모델 파일

sherpa의 int8은 공식 onnx를 양자화만 한 것이라 입출력이 같다(`k2-fsa/sherpa-onnx` `scripts/supertonic/`). 그래서 onnx는 공식 fp32를 쓰고, sherpa 전용 형식 두 파일만 sherpa 저장소에서 받는다(이 둘은 양자화와 무관한 같은 데이터).

| 파일 | 출처 | 크기(바이트) |
|---|---|---|
| `onnx/duration_predictor.onnx` | `Supertone/supertonic-3` @ `3cadd1ee6394adea1bd021217a0e650ede09a323` | 3700147 |
| `onnx/text_encoder.onnx` | 〃 | 36416150 |
| `onnx/vector_estimator.onnx` | 〃 | 256534781 |
| `onnx/vocoder.onnx` | 〃 | 101424195 |
| `onnx/tts.json` | 〃 | 8253 |
| `voice.bin` (목소리 10개, sid 0~9) | `csukuangfj2/sherpa-onnx-supertonic-3-tts-int8-2026-05-11` @ `cca5a0e6c96e1d2c720986bf7e75fcc81dee3ae4` | 517168 |
| `unicode_indexer.bin` | 〃 | 262144 |

합계 약 399MB. URL은 `https://huggingface.co/<repo>/resolve/<revision>/<file>`. 크기는 지금 `SpeechModel.files`처럼 완료 확인에 쓴다.

### 구조

- `lib/voice/tts.dart`의 `Reader` 안쪽만 바꾼다. `speechParts`, `spokenBody`, `speakable`는 그대로 쓴다.
- 소리 만들기(`OfflineTts.generate`)는 별도 isolate에서 돌린다. 음성인식의 `_OfflineWorker`(`lib/voice/speech.dart`)와 같은 방식.
- 재생은 `audioplayers`를 새로 넣는다(sherpa 공식 Flutter TTS 예제와 같음). 만든 샘플을 WAV로 써서 재생하든 바이트로 넘기든 빌더가 정한다.
- 문장 단위로 만들고, 앞 문장을 재생하는 동안 다음 문장을 미리 만든다. `speechParts`(최대 1000자)는 엔진 한도용이라, 첫 소리가 늦지 않도록 그 안을 문장 단위로 더 나누는 건 빌더가 정한다.
- 모델은 처음 읽을 때 불러와 계속 들고 있는다. 목소리를 바꿔도 다시 불러오지 않는다(`sid`만 바꿈).
- `stop`/새 `speak`: 재생을 멈추고, 만들고 있던 문장의 결과는 버린다(지금의 `_run` 번호 방식 유지).
- **낭독 중에도 마이크는 켜져 있다**: `voice_home.dart`의 `_hearCommands`가 읽는 동안 `toggleListening(echoCancel: true)`로 "다음"·"그만"을 듣고, Android는 이때 통화 모드(`modeInCommunication`)로 녹음한다(`speech.dart` 493~507행). 이 동작을 지킨다. 오디오 설정을 재생 전용으로 두지 말고, `audioplayers`가 재생할 때 `record`의 녹음 설정을 덮어쓰지 않게 녹음과 재생이 함께 되도록 맞춘다(iOS playAndRecord 계열 등, 구체 값은 빌더가 실기기로 정함). (Claude의 판단)
- 알려진 손해: 차량 블루투스에서는 낭독 중 통화 음질(모노)로 들릴 수 있다. 지금 내장 TTS도 같은 조건이라 새 문제는 아니다. 실기기 확인 항목에 넣는다.

### 다운로드

- 지금 `ModelDownloads`는 `SpeechModel` 전용이다. 읽기 모델도 같은 큐(한 번에 하나), 같은 알림·이어받기·실패 배너를 쓰도록 넓힌다. 어떻게 넓힐지(공통 모델 정보 타입, 파일별 전체 URL 등)는 빌더가 정한다. `SpeechModel.values`를 음성인식 목록으로 쓰는 곳(`voice_settings`, `Recognizer.start`)에 읽기 모델이 섞이면 안 된다.
- 알림 문구는 "읽기 목소리 모델을 내려받고 있어요"처럼 음성인식과 구분한다.

### 화면 (음성 설정)

- "읽기 목소리" 칸을 새로 둔다. 모델이 없으면: 크기(약 400MB)와 `내려받기`. 받는 중이면: 기존 `DownloadBanner`. 받았으면: 목소리 10개 목록(여자 1~5, 남자 1~5), 고른 것 표시, 항목마다 미리 듣기, `삭제`.
- 미리 듣기 문장은 짧은 한국어 한 줄(예: "새 메일 세 통이 있어요.").
- 고른 목소리는 기기에 저장한다(기본값은 빌더가 한국어로 들어 보고 정함).
- 부품은 `widgets.dart`의 기존 것(`VoiceCard` 등)과 `DESIGN.md`를 따른다.

### 모델이 없을 때

- `speak`는 지금 `V-01`을 돌려주던 자리에서 "읽기 목소리 모델을 받아 주세요. (V-01)"을 돌려준다. 코드는 그대로 `V-01`을 쓰고, `help.dart`의 `V-01` 제목·원인·해결 순서를 "음성 설정 → 읽기 목소리 → 내려받기"로 바꾼다.
- **막히는 곳에서 바로 받기** (사용자 결정): 업데이트한 기존 사용자는 모델을 받기 전까지 앱이 말을 못 한다. 그래서 음성 홈 마이크, 메일 보기의 읽기, 작성 화면의 말로 보내기처럼 낭독이 필요한 곳에서 모델이 없으면, 지금 음성인식 모델에 하듯(`requestDownload`, 음성 홈의 `onDownload`) "읽기 목소리 모델을 내려받을까요? (약 400MB)" 창을 띄운다. 음성 설정에서도 받을 수 있다.
- 블루투스 자동 실행처럼 화면을 보지 않는 흐름에서는 창을 띄울 수 없으니, 알림 등으로 안내만 하고 넘어간다(방법은 빌더가 정함).

### 라이선스

- Supertonic LICENSE(OpenRAIL-M 전문, 사용 제한 Attachment A 포함)를 `assets/`에 넣고, `lib/main.dart`의 `OFL.txt`처럼 `LicenseRegistry`에 등록한다.

### 정리

- `pubspec.yaml`에서 `flutter_tts` 제거, `audioplayers` 추가.
- AGENTS.md: `tts.dart` 설명을 Supertonic으로, "Android TTS는 오프라인 목소리만" 규칙은 삭제.
- 테스트: 기존 `speechParts`·`speakable`·`spokenBody` 테스트 유지. 새 순수 로직(문장 나누기, 다운로드 파일 목록 등)에 작은 테스트.

## 순서: 속도부터 확인 (사용자 결정)

1. **첫 단계**: `Reader`만 Supertonic fp32로 바꾸고(모델은 개발용으로 폰에 직접 넣어도 됨), 사용자의 폰에서 잰다. 통과 기준: 첫 소리 2초 안, 문장 사이 끊김 없음(생성이 재생보다 빠름).
2. 통과하지 못하면 **멈추고 사용자에게 묻는다** (int8로 바꿀지 등). 화면·다운로드는 만들지 않는다.
3. 통과하면 다운로드, 음성 설정 화면, 막히는 곳 안내, 라이선스, 정리 순으로 진행한다.

## 빌더에게 맡기는 것

- `ModelDownloads`를 넓히는 방법.
- 재생 방식(WAV 파일 vs 바이트), 문장 나누기 규칙, 미리 만들기 개수.
- isolate·스레드 수(`numThreads`), 기본 목소리.
- 화면 세부 배치(DESIGN.md 안에서).

## 열려 있는 위험

- 폰에서 fp32 속도 — 첫 단계에서 확인한다.
- 메모리. 문제가 생기면 읽기 전후로 모델을 내리는 방식으로 바꾼다.
