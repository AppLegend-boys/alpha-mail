# Alpha Mail

[![최신 릴리즈](https://img.shields.io/github/v/release/AppLegend-boys/alpha-mail?include_prereleases&label=release&color=2E3F8F)](https://github.com/AppLegend-boys/alpha-mail/releases)
[![릴리즈 빌드](https://img.shields.io/github/actions/workflow/status/AppLegend-boys/alpha-mail/release.yml?label=release%20build)](https://github.com/AppLegend-boys/alpha-mail/actions/workflows/release.yml)
[![CI](https://img.shields.io/github/actions/workflow/status/AppLegend-boys/alpha-mail/ci.yml?branch=main&label=CI)](https://github.com/AppLegend-boys/alpha-mail/actions/workflows/ci.yml)
![플랫폼](https://img.shields.io/badge/platform-Android%20%7C%20iOS%2016%2B-555)
![Flutter](https://img.shields.io/badge/Flutter-3.47-02569B?logo=flutter)
![온디바이스 AI](https://img.shields.io/badge/AI-on--device-2E7D32)

여러 메일 계정을 한곳에 모아 보고, 말로 듣고 답하는 Android·iOS 앱입니다.
음성인식, 요약, 답장 쓰기, 낭독은 모두 폰 안에서 처리합니다. 메일 내용과 음성은 외부 AI 서버로 보내지 않고, 앱이 통신하는 곳은 메일 서버(IMAP·SMTP)와 로그인(OAuth)뿐입니다.

<p align="center">
  <img src="docs/screenshots/home.png" width="19%" alt="홈: 안 읽은 메일을 읽어 줄지 묻는 카드">
  <img src="docs/screenshots/list.png" width="19%" alt="안 읽은 메일 목록">
  <img src="docs/screenshots/voice.png" width="19%" alt="음성 모드 첫 화면: 메일 계정 연결">
  <img src="docs/screenshots/settings.png" width="19%" alt="설정 메뉴">
  <img src="docs/screenshots/models.png" width="19%" alt="AI 모델: 모델 받기·삭제와 모바일 데이터 스위치">
</p>
<p align="center"><sub>홈 · 안 읽은 메일 · 음성 모드 · 설정 · AI 모델 (계정을 연결하기 전의 예시 메일)</sub></p>

**이런 분께 맞아요**: 운전·이동 중처럼 화면을 보기 어려울 때 메일을 귀로 듣고 말로 답하고 싶은 분, 메일 내용이 외부 AI로 나가는 게 꺼려지는 분.

## 주요 기능

- **메일 연동**: 네이버, Gmail, Outlook (IMAP으로 받고 SMTP로 보냄. Gmail·Outlook은 OAuth 로그인)
- **메일함**: 연결한 계정의 메일과 안 읽은 메일을 모아 보고, 주기적으로 새 메일을 확인
- **중요 메일 우선**: 별표를 붙였거나 내가 메일을 보낸 적 있는 사람의 메일, 그리고 Gemma가 마감·일정, 답장 요청, 장애 알림으로 본 메일에 '중요'를 표시하고 먼저 읽음. 뉴스레터 같은 대량 발송 메일과 Gemma가 광고로 본 메일은 뒤에 읽고, 제목이 `(광고)`·`[광고]`인 메일은 읽지 않음. 광고에는 '광고' 표시 (계정마다 최신 안 읽은 20건 기준)
- **묶음**: 한 곳에서 3건 이상 온 알림 메일은 목록에서 한 줄로 접고, 읽을 때는 건수와 요약을 말한 뒤 하나씩 들을지 물음 ("아니요"나 무응답이면 모두 읽음 처리)
- **요약**: 메일 내용을 폰 안의 Gemma가 요약
- **처음 설정**: 이름·소속, 답장 말투, 메일 연동, AI 모델 받기를 단계별로 안내
- **답장 말투**: 선택하지 않음 / 단정한 말투 / 내 보낸 메일 말투 (보낸 메일 중 고른 최대 3통을 Gemma가 읽고 말투를 한 줄로 저장. 메일 내용은 저장하지 않음)
- **답장 쓰기**: 작성 화면의 "말로 쓰기"로 답장 내용을 말하면 Gemma가 초안을 쓰고, 빈칸은 말로 물어 채움. 서명은 앱이 붙임
- **화면 모드**: 터치 모드와 음성 모드 (설정 > 화면 모드)
- **음성 모드**: 마이크를 누르고 말하면 안 읽은 메일을 메일 화면에서 한 통씩 읽어 줌
  - 고정 명령: 그만·멈춰 / 다음 / 이전 / 답장 / (확인할 때) 보내·취소·다시. 묶음을 하나씩 들을지의 "네"·"아니요"도 고정 (읽음 처리는 되돌릴 수 없어서)
  - 그 밖의 말("중요한 메일만 읽어 줘", "지난달 김민지 메일 찾아 줘", "2건만", "다시 읽어 줘", "천천히")은 Gemma가 뜻을 판단. 찾기는 Gemma가 조건만 만들고 앱이 메일 서버에서 찾음
  - 다 읽으면 더 오래된 안 읽은 메일과 새 메일을 가져와 이어서 읽음
  - 말로 답장: "답장해 줘" → 받는 사람을 먼저 말함(답장 주소가 보낸 사람과 다르면 경고) → 내용 말하기 → Gemma가 초안 → 읽어 주고 "보낼까요?" → "보내"라고 해야 보냄
  - 말로 지우기: "이 메일 지워 줘" → "휴지통으로 옮길까요?" → "네"라고 해야 휴지통으로 옮김 (완전 삭제는 하지 않음)
- **자동 실행**: 고른 블루투스 기기가 연결되면 하루 한 번 "안 읽은 메일이 N건 있어요. 읽어드릴까요?"라고 물음
  - Android: 앱이 꺼져 있어도 앱을 켬 ('다른 앱 위에 표시' 허용 필요)
  - iOS: 앱이 스스로 켜질 수 없어서 단축어 앱 자동화(블루투스 연결 → 앱 열기)를 쓰도록 안내

## 모델

| 용도 | 모델 | 크기 | 엔진 |
|---|---|---|---|
| 요약·명령 판단·답장 쓰기 | Gemma 4 E2B (`gemma-4-E2B-it.litertlm`) | 약 2.6GB | `flutter_gemma` (LiteRT-LM, GPU) |
| 음성인식 | SenseVoice (INT8) | 약 240MB | sherpa-onnx `1.13.8` |
| 음성인식 (정확도 높음) | Qwen3-ASR 0.6B (INT8) | 약 980MB | sherpa-onnx `1.13.8` |
| 말소리 감지(VAD) | Silero VAD | 앱에 포함 | sherpa-onnx |
| 낭독 | Supertonic 3 (FP32) | 약 400MB | sherpa-onnx `1.13.8`, 재생은 `audioplayers` |

- 모델은 앱에 넣지 않습니다. 처음 쓸 때 HuggingFace에서 알림을 띄운 채 내려받고, 그 뒤로는 인터넷 없이 동작합니다. 앱에 들어 있는 건 VAD(`assets/models/vad/`)뿐입니다.
- 모든 모델은 **설정 > AI 모델**에서 상태·크기를 보고, 받고, 지웁니다. 폰에서 쓰는 용량 합계도 여기 보입니다. 음성인식·낭독 모델은 한 번에 하나씩 받습니다.
- 모델을 모바일 데이터로도 받을지는 처음 한 번 묻고, AI 모델 화면의 "모바일 데이터로도 받기" 스위치로 바꿉니다. 끄면 Wi-Fi에 연결됐을 때만 받습니다. 받는 중에 켜면 받던 곳부터 이어 받습니다.
- 낭독 목소리 10개(여자 5, 남자 5)는 **설정 > 음성 설정**에서 고릅니다. 낭독 모델을 받기 전에는 읽어 주지 않습니다.
- 주소: 음성인식 `lib/voice/speech.dart`의 `SpeechModel`, 낭독 `lib/voice/read_model.dart`의 `ReadModel`, Gemma `lib/mail/summary.dart`. Gemma는 지금 `flutter_gemma`가 여는 12월 10일 커밋(`0cf3bf1`)으로 고정했습니다.

## 설치

[GitHub 릴리즈](https://github.com/AppLegend-boys/alpha-mail/releases)에서 Android APK를 받습니다. 보통 폰은 `alpha-mail-<버전>-arm64-v8a.apk`입니다. 이름에 `-rc`가 붙은 버전은 시험 릴리즈입니다.

## 실행

```sh
flutter pub get
flutter run -d <device-id>
flutter test
flutter analyze
flutter build apk --split-per-abi   # → build/app/outputs/flutter-apk/
```

- 보통 Android 폰에는 `app-arm64-v8a-release.apk`를 설치합니다 (`adb install -r build/app/outputs/flutter-apk/app-arm64-v8a-release.apk`). `-r`은 기존 앱과 받은 모델(약 3GB)을 지우지 않고 업데이트합니다. `flutter install`은 기존 앱을 지우니 쓰지 않습니다.
- 릴리즈: `main`에 병합한 커밋에 `v1.0.0-rc.2` 같은 태그를 push하면 서명된 APK가 GitHub 릴리즈에 올라갑니다(`.github/workflows/release.yml`).
- iOS는 16 이상이 필요하고(`flutter_gemma` 요구 사항), Xcode에서 서명을 설정해야 합니다.
- 데스크탑은 지원하지 않습니다 (2026-10-15에 제외).

## 문서

- `AGENTS.md`: 코드 구조와 꼭 지킬 규칙
- `DESIGN.md`: 디자인 기준
- `TIMELINE.md`: 날짜별 작업 기록과 결정
- `TROUBLESHOOTING.md`: 겪은 문제와 해결
