# AI 모델 화면 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 설정 → AI 모델 한 화면에서 음성인식·읽기 목소리·요약 모델을 관리하고, 저장되는 "모바일 데이터로도 받기" 스위치를 모든 모델 다운로드에 적용한다.

**Architecture:** 새 화면 `AiModelsScreen`이 기존 `ModelDownloads`(음성 모델)와 `Summarizer`(요약 모델)를 그대로 쓴다. 망 규칙은 `AppSettings.mobileData` 하나로 정하고, 다운로드 패키지의 전역 `requireWiFi`로 반영한다. 음성 설정에는 목소리 고르기만 남긴다.

**Tech Stack:** Flutter, `background_downloader`, `flutter_gemma`, `flutter_test`

**Spec:** `docs/superpowers/specs/2026-12-17-ai-models-screen-design.md`

## Global Constraints

- 폰 앱만. 새 데스크탑 코드 없음 (`isDesktop`이면 지금처럼 요약 줄·팝업 생략).
- 메일 내용·음성을 외부 AI 서버로 보내지 않음. 모델은 번들에 넣지 않음.
- 다운로더는 그룹별 콜백만 씀 (공용 업데이트 스트림 금지).
- 기존 기기의 계정·설정·받은 모델 보존. `flutter install` 금지. 설정 JSON에 없는 `mobileData`는 null로 읽음.
- 새 오류 문구는 한 줄 + `(X-00)` 코드, 설명은 `lib/screens/help.dart`의 `problems`.
- 화면은 `AppPage`·`ScreenTitle`·`MenuGroup`·`MenuRow`로 만듦 (`DESIGN.md`).

## Review Focus

1. Wi-Fi로 40% 받던 요약 모델이 있는데 스위치를 켬 → 그대로 이어 받아야 함 (다시 0%부터 아님). Task 2 테스트.
2. Wi-Fi 대기 중에 앱을 다시 엶 → "Wi-Fi 기다리는 중"으로 보이고, 실행 중이던 작업은 실제 진행률로 보여야 함. Task 2 테스트.
3. 요약 중에 요약 모델 삭제 → 세션을 닫은 뒤 파일 삭제, 예외 없이 "없음" 상태. Task 2 테스트.
4. 음성 모델이 받는 중일 때 다른 모델 받기 → 지금처럼 잠김. Task 3 테스트.
5. 예전 설정 파일(`mobileData` 없음) → null로 읽혀 팝업이 한 번 뜸. Task 1 테스트.

---

### Task 1: `AppSettings.mobileData`

**Files:**
- Modify: `lib/screens/settings.dart` (`AppSettings` 생성자·필드·`copyWith`·`toJson`·`fromJson`)
- Test: `test/widget_test.dart` (기존 `AppSettings` JSON 테스트 옆)

**Interfaces:**
- Produces: `final bool? mobileData;` (null = 아직 안 물음, true = 어느 망이든, false = Wi-Fi에서만). `copyWith({bool? mobileData})`. JSON 키 `'mobileData'`.

- [ ] **Step 1: 실패하는 테스트**

```dart
test('mobileData는 저장·불러오기, 예전 파일에는 null', () {
  expect(AppSettings.fromJson({}).mobileData, isNull);
  final on = const AppSettings().copyWith(mobileData: true);
  expect(AppSettings.fromJson(on.toJson()).mobileData, isTrue);
  final off = const AppSettings().copyWith(mobileData: false);
  expect(AppSettings.fromJson(off.toJson()).mobileData, isFalse);
});
```

- [ ] **Step 2:** `flutter test test/widget_test.dart` → FAIL (`mobileData` 없음)
- [ ] **Step 3:** 필드 추가 (기본값 null, `json['mobileData'] as bool?`)
- [ ] **Step 4:** `flutter test test/widget_test.dart` → PASS
- [ ] **Step 5:** 커밋 `Save whether models may download on mobile data`

### Task 2: 다운로더의 망 규칙·대기 판단·요약 모델 삭제

**Files:**
- Modify: `lib/mail/summary.dart` (`Summarizer`)
- Modify: `lib/voice/model_downloads.dart` (새 top-level 함수 두 개)
- Test: `test/model_network_test.dart` (새 파일)

**Interfaces:**
- Produces:
  - `bd.RequireWiFi wifiRule(bool? mobileData)` (`lib/voice/model_downloads.dart`): `true` → `forNoTasks`, `false`·`null` → `forAllTasks`.
  - `Future<void> applyMobileData(bool? mobileData)`: `bd.FileDownloader().requireWiFi(wifiRule(mobileData), rescheduleRunningTasks: false)`. 패키지가 대기 중인 작업만 새 조건으로 다시 잡고 받는 중인 작업은 그대로 둠 — 직접 취소·재등록하지 않음.
  - `bool waitingForNetwork(bd.TaskStatus status)`: `enqueued`·`waitingToRetry`면 true.
  - `Summarizer.download()`: 망 조건 없이 `_task`를 넣음 (조건은 `applyMobileData`가 정함). `fetchOnWifi()`·`waitingForWifi` 필드와 오늘 넣은 `waitingForWifi && progress == 0` 분기, `_onStatus`의 `canceled when` 조건은 제거.
  - `Summarizer.waiting` (`bool`): 기록 상태가 `waitingForNetwork`이면 true. 화면이 이걸로 "Wi-Fi 기다리는 중"을 보임.
  - `Summarizer.delete()` → `Future<bool>`: 진행 중이면 취소, 열린 `_chat` 닫기, 파일 삭제, `progress.value = null`.
- 호출: 앱 시작 때 설정을 읽은 직후(`lib/screens/home.dart`의 `AppSettings.load().then`)와 `mobileData`가 바뀔 때 `applyMobileData`.

- [ ] **Step 1: 실패하는 테스트**

```dart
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
```

- [ ] **Step 2:** `flutter test test/model_network_test.dart` → FAIL
- [ ] **Step 3:** 위 Interfaces 구현. `_init`에서 진행률을 0으로 두지 말고 `downloader.database.recordForId(_task.taskId)`의 `progress`로 복원하고, 상태도 같은 기록에서 읽음.
- [ ] **Step 4:** 호출부 정리: `askSummaryDownload`의 `fetchOnWifi` 호출(Task 4에서 다시 바뀜)은 `download()`로, `voice_settings.dart`의 대기 문구는 `waiting`으로.
- [ ] **Step 5:** `flutter test` 전체 → PASS, `flutter analyze` → 새 error·warning 없음
- [ ] **Step 6:** 커밋 `Download models on Wi-Fi unless mobile data is allowed`

### Task 3: AI 모델 화면, 음성 설정 정리, 설정 메뉴 연결

**Files:**
- Create: `lib/screens/ai_models.dart`
- Modify: `lib/screens/voice_settings.dart` (모델 줄·삭제·배너 사용 부분을 새 파일로 이동, 목소리만 남김)
- Modify: `lib/screens/settings.dart` (`SettingsScreen`에 `aiModelsScreen` 빌더, 메뉴 줄 추가)
- Modify: `lib/screens/home.dart:318` (빌더 연결), `lib/screens.dart` (export)
- Test: `test/ai_models_test.dart` (새 파일)

**Interfaces:**
- Consumes: Task 1의 `mobileData`, Task 2의 `applyMobileData`·`download()`·`delete()`·`waiting`.
- Produces: `AiModelsScreen({required List<String> from, required Recognizer speech, required ModelDownloads downloads, required AppSettings settings, required ValueChanged<AppSettings> onChanged, Summarizer? summary})` — `summary`가 null이면(데스크탑·테스트) 요약 줄을 그리지 않음.
- `SettingsScreen`에 `required Widget Function(List<String> from) aiModelsScreen`.

화면 내용(스펙 그대로):
- `ScreenTitle('', 'AI 모델')`, 아래 한 줄 "폰에서 쓰는 용량 {합계}". 합계는 `downloads.onPhone`의 알려진 크기 + 요약 모델이 설치돼 있으면 `Summarizer.sizeLabel` 크기 (실제 파일 크기 대신 알려진 크기 — Claude 판단).
- `SwitchListTile` "모바일 데이터로도 받기" (값: `mobileData == true`). 바뀌면 `onChanged(copyWith(mobileData: on))` 뒤 `applyMobileData(on)` (받는 중인 작업은 그대로).
- `MenuGroup` 세 개: "말 알아듣기"(기존 `_modelRow` 이동), "읽어 주는 목소리"(기존 `_readRow`), "요약·답장"(새 줄: 없음→받기 / 받는 중 N%→취소 / Wi-Fi 기다리는 중 / 설치됨→삭제, 삭제는 `confirmDelete` 재사용).
- `downloads.shown != null`이면 맨 위에 `DownloadBanner`.
- 음성 설정 메뉴 설명: `'읽는 목소리 변경'`. 새 메뉴 줄: `MenuRow('AI 모델', '음성인식·읽기·요약 모델 받기와 삭제', icon: Icons.memory_rounded, ...)`를 음성 설정 위에.
- 음성 설정의 목소리 줄은 Supertonic이 없으면 "AI 모델에서 읽기 목소리를 먼저 받아 주세요" 한 줄.

- [ ] **Step 1: 실패하는 테스트** (`test/onboarding_test.dart`가 `ModelDownloads`를 만드는 방식을 따름)

```dart
testWidgets('AI 모델 화면은 스위치와 두 그룹(요약 없음)을 보임', (tester) async {
  // summary: null → 요약 그룹 없음
  await tester.pumpWidget(/* MaterialApp(home: AiModelsScreen(...)) */);
  expect(find.text('모바일 데이터로도 받기'), findsOneWidget);
  expect(find.text('말 알아듣기'), findsOneWidget);
  expect(find.text('읽어 주는 목소리'), findsOneWidget);
  expect(find.text('요약·답장'), findsNothing);
});

testWidgets('스위치를 켜면 mobileData true로 저장', (tester) async {
  // onChanged로 받은 값 확인
  await tester.tap(find.text('모바일 데이터로도 받기'));
  expect(saved.last.mobileData, isTrue);
});

testWidgets('하나 받는 중이면 다른 모델 내려받기는 잠김', (tester) async {
  // downloads.downloading = SpeechModel 하나 → 나머지 '내려받기' 버튼 onPressed null
});
```

- [ ] **Step 2:** `flutter test test/ai_models_test.dart` → FAIL
- [ ] **Step 3:** 화면 구현·이동·메뉴 연결
- [ ] **Step 4:** `flutter test` 전체 → PASS (음성 설정을 찾던 기존 테스트가 있으면 새 위치로 고침), `flutter analyze` → 새 error·warning 없음
- [ ] **Step 5:** 커밋 `Gather model downloads on one AI models screen`

### Task 4: 한 번만 묻는 팝업, 홈 안내 카드 연결, 문서

**Files:**
- Modify: `lib/screens/voice_settings.dart` (`askSummaryDownload` → `askModelNetwork`, `SummaryNotice`)
- Modify: `lib/screens/home.dart:122-126`, `lib/screens/onboarding.dart:218`, `lib/screens/voice_home.dart:854`
- Modify: `AGENTS.md` (구조 목록에 `ai_models` 한 줄), `TIMELINE.md` (오늘 항목, **결정:** 표시)
- Test: `test/ai_models_test.dart`

**Interfaces:**
- Produces: `Future<void> askModelNetwork(BuildContext context, AppSettings settings, ValueChanged<AppSettings> onChanged)` — `settings.mobileData != null`이면 묻지 않고, 요약 모델이 없으면 `download()`만. null이면 (요약 모델이 이미 있어도) 묻고, 답을 저장하고 `applyMobileData`한 뒤 같은 방식으로 받음.
  - 제목 `'AI 모델을 어떻게 받을까요?'`, 본문 `'음성인식·읽기·요약 모델은 모두 합쳐 약 3.2GB예요. 모바일 데이터로 받으면 요금제에 따라 데이터 요금이 나올 수 있어요. 설정 → AI 모델에서 언제든 바꿀 수 있어요.'`, 버튼 `'Wi-Fi에서만 받기'`(false) / `'모바일 데이터로도 받기'`(true).
- `SummaryNotice({bool compact = false, VoidCallback? onOpen})` — 카드 전체를 누르면 `onOpen`. 오늘 붙인 `'지금 받기'` 버튼 제거. 대기 문구는 `Summarizer.waiting` 기준.
- 홈에서는 `askModelNetwork`를 `await`한 뒤 `_autoRun()` (리뷰 지적: 팝업과 자동 실행이 겹침).

- [ ] **Step 1: 실패하는 테스트**

```dart
testWidgets('mobileData가 정해져 있으면 팝업을 띄우지 않음', (tester) async {
  // settings.copyWith(mobileData: false)로 askModelNetwork 호출
  expect(find.text('AI 모델을 어떻게 받을까요?'), findsNothing);
});

testWidgets('처음이면 묻고, 고른 값을 저장', (tester) async {
  // AppSettings()로 호출 → 'Wi-Fi에서만 받기' 탭
  expect(saved.last.mobileData, isFalse);
});
```

  (요약 다운로드는 `Summarizer` 대신 테스트에서 넘길 수 있게 `askModelNetwork`에 `{Summarizer? summary}` 선택 인자를 두고, null이면 받기를 건너뜀.)

- [ ] **Step 2:** `flutter test test/ai_models_test.dart` → FAIL
- [ ] **Step 3:** 구현, 호출부 세 곳 교체, `AGENTS.md`·`TIMELINE.md` 갱신
- [ ] **Step 4:** `flutter test` 전체 → PASS, `flutter analyze` → 새 error·warning 없음
- [ ] **Step 5:** 에뮬레이터에서 확인 (`flutter run -d emulator-5554`, `flutter install` 금지): 설정 → AI 모델에 세 그룹과 스위치가 보이고, 스위치를 켜도 받는 중인 요약 모델 진행률이 이어짐.
- [ ] **Step 6:** 커밋 `Ask once how models download, and open AI models from the summary card`
