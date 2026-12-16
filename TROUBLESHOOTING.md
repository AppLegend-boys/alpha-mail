# 문제 해결 기록

한 번 겪은 문제를 **문제 → 원인 → 해결** 순서로 남겨요. 비슷한 증상이 보이면 여기부터 확인하세요. 새로 겪으면 맨 위에 추가해요.

---

## 말로 답장할 때 "초안을 못 썼어요"

- **날짜:** 2026-12-16
- **문제:** "답장해 줘" 뒤 말한 내용으로 초안을 쓰는데 "초안을 못 썼어요. 답장은 작성 화면에서 해 주세요."가 나옴. 폰 로그에 `Reply draft rejected: 형식이 맞지 않음`이 두 번(두 번 다 시도).
- **원인:** `parseReplyDraft`가 모델이 쓴 글의 `[빈칸]`과 `[빈칸] 질문` 줄이 정확히 한 쌍씩 맞아야만 받았어요. 같은 빈칸이 두 번 나오거나, 질문 줄이 하나라도 형식에서 벗어나거나, 질문이 본문에 없는 빈칸을 말하거나, `===`가 두 번 나오면 통째로 버렸어요. 작은 모델은 이런 실수를 자주 해요.
- **해결:** `lib/voice/reply_draft.dart`의 `parseReplyDraft`를 너그럽게 바꿈. 본문의 `[라벨]`마다 빈칸 하나(같은 라벨은 하나), 질문이 없으면 "OO에 넣을 내용을 말씀해 주세요.", 본문에 없는 라벨의 질문과 질문 형식이 아닌 줄과 두 번째 `===` 뒤는 버림. 본문이 없거나, `===` 없이 질문 줄이 본문에 섞인 경우만 거절(그대로 보내면 안 되니까). 빈칸이 남은 초안은 보내지 못하는 규칙은 그대로.
- **다음에:** 거절 이유가 `형식이 맞지 않음` 한 가지로 뭉쳐 있어서 어느 규칙에서 걸렸는지는 로그로 알 수 없어요. 또 걸리면 모델의 답(메일 내용이 섞일 수 있음)을 남기지 말고 어느 규칙인지만 남겨요.

## 메일 내용이 폰 시스템 로그에 남음

- **날짜:** 2026-12-08
- **문제:** `adb logcat`에 Gemma에게 보낸 입력(메일 보낸 사람·제목·본문)이 그대로 찍힘. `flutter`와 `native` 두 태그.
- **원인:** `flutter_gemma`가 입력과 답을 `debugPrint`하고, LiteRT-LM 엔진도 INFO 로그로 입력을 남겨요.
- **해결:** `lib/main.dart`의 `withoutGemma`가 라이브러리에서 부른 `debugPrint`를 버리고, `MainActivity.kt`에서 `Engine.setNativeMinLogSeverity(LogSeverity.ERROR)`. `android/app/build.gradle.kts`의 `litertlm-android` 버전은 `flutter_gemma`를 올릴 때 같이 맞춰요. iOS는 확인 안 함. 난독화 빌드(`--obfuscate`)에서는 Dart 쪽 거름이 동작하는지 다시 확인해야 해요.

## 메일 읽기 화면을 닫아도 낭독이 계속되고 예외가 남

- **날짜:** 2026-12-08
- **문제:** 로그에 `'_lifecycleState != _ElementLifecycle.defunct': is not true` (`_BriefingScreenState._readNext`). 화면은 닫혔는데 낭독은 다음 메일로 넘어가려 했어요.
- **원인:** `dispose()`가 부르는 `_unhear()` 안에서 `setState`를 호출했어요. `dispose` 중에도 `mounted`는 true라 걸러지지 않고 예외가 나서, 뒤의 `_reader.stop()`이 실행되지 않았어요. “다음”을 듣는 중일 때만 생겨요.
- **해결:** `lib/screens/mail_view.dart`의 `_unhear`에서 `setState`를 빼고, 다시 그려야 하는 호출부에서 해요. `test/mail_view_test.dart`로 확인.

## 음성 모드에서 메일을 읽는 중 “그만”·“다음”이 안 먹힘

- **날짜:** 2026-11-07
- **문제:** 낭독 중에 말해도 반응이 없음. 로그를 보면 음성 감지가 14~17초짜리 덩어리를 넘기고, 받아쓴 글자는 폰이 읽은 문장 그대로였어요.
- **원인:** `echoCancel: true`만으로는 안드로이드 에코 제거가 통화로 나오는 소리만 기준으로 삼아요. TTS는 미디어로 나와서 전혀 걸러지지 않았고, 폰 목소리가 사용자 말을 덮었어요 (갤럭시 SM S948N, API 37).
- **2026-12-16 다시:** 같은 폰에서 낭독 중 “다음·그만·답장”이 모두 안 먹힌다는 제보. 새어 드는 소리가 줄긴 했어도 명령이 읽던 말과 한 문장으로 붙어 들어와서 혼자 말한 명령만 인정하는 규칙에 걸렸어요. `commandInEcho`(`lib/voice/commands.dart`)가 문장 안의 1~3어절 명령도 받되, 지금 읽는 글(`Reader.spokenText`)에 그 낱말이 있으면 무시해요(“다음 주”, “그만큼”). 폰에서 직접 말해 보며 확인이 필요해요.
- **2026-12-16 원인 하나 더:** 낭독 중엔 마이크가 아예 멈춰 있었어요. `record`의 기본값 `audioInterruption: pause`는 녹음이 오디오 포커스를 잡게 하는데, 낭독 플레이어가 문장마다 포커스를 가져가면(로그 `AudioRecorder … onAudioFocusChange(-3)`) 녹음을 일시정지하고 다시 켜지 않아요. 에코 제거로 들을 때는 `audioInterruption: AudioInterruptionMode.none`으로 바꿔 포커스를 잡지 않게 했어요.
- **해결:** `lib/voice/speech.dart`의 `toggleListening`: 에코 제거로 들을 때 `AndroidRecordConfig(audioSource: voiceCommunication, audioManagerMode: modeInCommunication, speakerphone: true)`. 새어 드는 조각이 0.4~3초로 줄고 “그만”을 알아들어요. 완벽하진 않아서 짧은 낭독 조각은 여전히 들어올 수 있어요.

## Gmail·Outlook을 같이 연결하면 한쪽(또는 둘 다)이 로그인 실패

- **날짜:** 2026-11-02
- **문제:** 앱을 켜면 Gmail은 '구글 로그인에 실패했어요. (L-02)', Outlook은 '마이크로소프트 로그인에 실패했어요. (L-03)'. 네이버는 정상.
- **원인:** `flutter_appauth`는 토큰 요청을 한 번에 하나만 받아요. 두 계정이 동시에 액세스 토큰을 받으려 하면 뒤 요청은 `PlatformException(token_failed, Concurrent operations detected: token, token)`으로 바로 거절되고, 앞 요청도 응답 없이 20초 제한에 걸렸어요.
- **해결:** `lib/mail/mail_account.dart`의 `_accessToken`: 토큰 요청을 `_tokenTurn`으로 한 줄로 세우고, 받은 토큰은 만료 5분 전까지 다시 써요.

## 홈 밖 화면의 위쪽 줄이 한 칸 내려와 있음

- **날짜:** 2026-10-28
- **문제:** 메일함·설정 같은 화면에서 뒤로가기·경로 줄 위에 상태 표시줄 높이만큼 빈 칸이 생김.
- **원인:** `lib/screens/home.dart`가 화면들에 `MediaQuery.removePadding(context: context, ...)`을 씌울 때, 그 `context`가 `SafeArea` 바깥이라 SafeArea가 뺀 위쪽 여백이 다시 들어갔어요. AppBar가 그걸 보고 상태 표시줄 칸을 한 번 더 비웠어요.
- **해결:** 같은 곳에서 `removeTop: !wide`로 위쪽 여백도 다시 빼요.

## 하단 독의 같은 칸을 연타하면 홈이 잠깐 보임

- **날짜:** 2026-10-28
- **문제:** 설정을 여러 번 빠르게 누르면 설정 화면이 사라졌다 다시 나오며 그 사이 홈이 비침.
- **원인:** 독을 누를 때마다 홈까지 닫고(`_goHome`) 새로 열었어요. 이미 열린 칸이어도 닫히는 동안 홈이 보였어요.
- **해결:** `lib/screens/home.dart`의 `_reopen`: 이미 열린 칸이면 닫지 않고 그 칸의 첫 화면까지만 돌아가요.

## 말로 메일을 보내고 홈에 오면 받아쓴 말이 말풍선으로 남음

- **날짜:** 2026-10-21
- **문제:** 말로 답장·메일 쓰기를 마치고 홈으로 돌아오면, 홈에 내가 한 말(예: "보내")이 내 말풍선으로 그대로 보임.
- **원인:** 음성 인식기(`Recognizer`)는 앱에 하나라 홈과 답장 화면이 같이 씀. 홈은 `heard`에 글자가 있으면 내 말풍선을 그림. 답장 화면은 마이크를 홈에 돌려줄 때 녹음만 멈추고 `heard`를 비우지 않았음.
- **해결:** 마이크를 돌려줄 때(`ComposeScreen._release`, 메일 내용 화면의 `_unhear`) 녹음을 멈춘 **다음** `clear(dropPending: true)`로 비움. 멈추기 전에 비우면 "잘 듣지 못했어요"가 남고, 아직 받아쓰는 중이던 문장이 나중에 다시 채워지므로 그것까지 버림.
- **다음에:** 인식기를 빌려 쓰는 화면을 새로 만들면 돌려줄 때 같은 방법으로 비워요.

## 가로로 넓은 메일 본문 오른쪽이 잘림

- **날짜:** 2026-10-21
- **문제:** 뉴스레터처럼 폭이 넓은 HTML 메일을 열면 오른쪽 내용이 잘려 안 보임.
- **원인:** 이런 메일은 표를 600~700px 고정 폭으로 짬. 본문 WebView는 화면 폭(`width=device-width`)으로 그려서 넘치는 부분이 오른쪽으로 빠져나감. 이미지는 `max-width:100%`로 줄었지만 고정 폭 표는 줄지 않음.
- **해결:** 페이지를 다 불러온 뒤 높이를 잴 때, 본문 폭이 화면보다 넓으면 화면 폭에 맞게 통째로 줄임(`transform: scale`). 높이도 줄인 비율만큼 계산함 (`lib/screens/mail_view.dart`의 `_MailHtmlState._fitAndMeasure`). 메일 앱들이 쓰는 방식이라 글자가 작아질 수 있음.
- **한 번 더 고침:** 본문 폭(`scrollWidth`)만 재면, 메일이 넓은 표를 자기 `overflow:hidden` 상자로 감싼 경우 넘침이 안 잡혀서 그대로 잘렸음 → 모든 요소의 오른쪽 끝 중 가장 먼 곳으로 폭을 잼. 데스크탑 크롬(헤드리스)에서 고정 폭 표·고정 폭 div·`min-width` body·`overflow:hidden` 상자 모두 줄어드는 것 확인.
- **주의:** 상수 문자열을 바꾼 거라 핫 리로드로는 반영이 안 될 수 있음. 앱을 완전히 다시 실행해서 확인.
- **2026-12-16 다시 (원인 추정, 확인 전):** 폭을 페이지를 다 불러온 순간 한 번만 재서, 그 뒤 이미지가 로드되며 표가 넓어지면 오른쪽이 다시 잘릴 수 있어요. 1초·3초 뒤에 다시 재고, 다시 잴 때는 앞서 줄인 것을 먼저 풀어요(`_fitAndMeasure`).

## 홈에 '불러오지 못했어요'가 남음 (메일함에서는 보임)

- **날짜:** 2026-10-19
- **문제:** 홈 카드가 '불러오지 못했어요'인데 눌러 들어가면 메일이 보이고, 홈으로 돌아와도 그대로임.
- **원인:** 홈의 안 읽은 메일은 앱을 켤 때 한 번만 받고, 주기 확인은 기본값이 '안 함'. 켤 때 한 번 실패하면 다시 받지 않았음. 메일함 화면은 따로 받아서 성공함. 첫 실패 이유는 아직 모름 (카드 아랫줄에 오류 문구가 나옴).
- **해결:** 다른 화면에서 홈으로 돌아올 때 실패한 계정만 다시 받음 (`MailInbox.retryFailed`).

## 홈에서 Gmail이 계속 '불러오는 중'

- **날짜:** 2026-10-18
- **문제:** 네이버는 불러왔는데 Gmail만 몇십 분째 '불러오는 중'. 로그에 오류 없음. 앱을 다시 켜니 바로 됨.
- **원인:** 앱 쪽 Gmail 연결(IMAP 소켓)이 하나도 없었어요. 네트워크가 아니라 **구글 토큰 갱신(`flutter_appauth`) 호출이 답을 안 주고 멈춘** 것으로 보여요. 화면이 잠긴 상태에서 앱이 켜졌을 때 생겼어요. 시간 제한이 없어서 영원히 기다렸어요. (정확한 원인은 재현하지 못함)
- **해결:** 토큰 요청은 20초, IMAP 서버 응답은 2분이 지나면 포기하고 '인터넷 연결을 확인해 주세요'를 보여요 (`lib/mail/mail_account.dart`의 `_login`, `_inInbox`).
- **확인:** 앱 소켓 보기 — 연결이 없는데 '불러오는 중'이면 앱 안에서 멈춘 거예요.
  ```sh
  adb shell "cat /proc/net/tcp6 /proc/net/tcp" | awk '$8==<앱 uid>'
  ```

## 메일 제목·보낸 사람이 `=?EUC-KR?B?xL+4rr7u...?=`처럼 깨져 보임

- **날짜:** 2026-10-18
- **문제:** 일부 한국 메일의 제목과 보낸 사람이 암호 같은 글자로 보이고, 본문도 깨짐. 로그에 `Error: no encoding found for [euc-kr].`
- **원인:** 메일 라이브러리 `enough_mail`이 EUC-KR(옛 한국어 인코딩, CP949·`ks_c_5601-1987`이라고도 씀)을 지원하지 않아요. 그래서 풀지 못한 채로 남겨 둬요.
- **해결:** `lib/mail/mail_account.dart`의 `koreanHeader`(제목·이름)와 `koreanText`(본문)가 `cp949_codec`으로 직접 풀어요. 로그의 `no encoding found`는 라이브러리가 찍는 거라 계속 보여도 괜찮아요.
- **다음에:** `charset` 패키지의 EUC-KR은 **틀린 글자를 내요**(안 → 陑). 한국어 인코딩 패키지를 바꿀 땐 `test/korean_mail_test.dart`의 표준 바이트 테스트(`BE C8` = 안)로 먼저 확인해요.

## 답장 화면에 들어가면 `setRequestedFrameRate` 로그가 계속 뜸

- **날짜:** 2026-10-17 · **기기:** 갤럭시 S26 Ultra (Android)
- **문제:** 메일 내용 화면에서 답장 화면으로 들어가면 아래 로그가 초당 약 24번씩 계속 찍힘. 앱을 뒤로 보내도 멈추지 않음. 메일함에서 연 '메일 작성'에서는 안 생김.
  ```
  I/View: setRequestedFrameRate frameRate=33.333332, this=io.flutter.plugins.webviewflutter.WebViewProxyApi$WebViewPlatformView{...}
  I/VRI[MainActivity]: Requested frameRateCategory 1 by io.flutter.plugins.webviewflutter...
  ```
- **원인:** 답장 화면은 메일 내용 화면 **위에 쌓여서** 열려요. 그래서 아래에 깔린 메일 본문 WebView(`_MailHtml`)도 살아 있어요. Android WebView는 다른 화면에 가려 안 보여도 계속 다시 그렸어요. 단순한 로그가 아니라 **배터리를 쓰는 문제**예요. '메일 작성'은 뒤에 WebView가 없어서 괜찮았던 거예요.
- **해결:** 답장 화면이 열려 있는 동안에는 WebView를 화면에서 떼어 둬요(`_MailHtml(hidden: true)`). 컨트롤러는 그대로 두기 때문에 돌아오면 같은 내용과 높이로 다시 붙어요. (`lib/screens/mail_view.dart`의 `_BriefingScreenState._reply`)
- **확인:** 답장 화면에서 아래 명령의 결과가 0에 가까우면 고쳐진 거예요.
  ```sh
  adb logcat -c; sleep 3; adb logcat -d | grep -c setRequestedFrameRate
  ```
- **다음에:** WebView가 있는 화면 위에 새 화면을 띄울 때는 같은 방법으로 WebView를 떼어 둬요.

## 음성 설정 화면에 들어가면 아무것도 안 뜸 (빈 화면)

- **날짜:** 2026-10-17
- **문제:** 음성 설정 화면이 하얗게 비어 있음. 받아 둔 모델 중 지금 쓰지 않는 게 있을 때만 생김.
- **원인:** 앱 공통 설정(`lib/main.dart`의 `filledButtonTheme`)에서 FilledButton의 최소 크기가 `Size.fromHeight(56)`, 즉 **가로를 꽉 채우기**로 돼 있어요. 이 버튼('이 모델 쓰기')을 `Row` 안에 넣으면 채울 가로 폭이 정해져 있지 않아서 화면 배치 단계에서 오류가 나고, 화면 전체가 안 그려져요.
- **해결:** Row 안의 FilledButton에는 최소 크기를 직접 줘요.
  ```dart
  style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
  ```
- **다음에:** FilledButton을 Row 안에 넣을 때는 항상 위처럼 최소 크기를 직접 지정하거나 `Expanded`로 감싸요.
- **또 생김 (2026-10-20):** 메일 내용 화면에서 듣기를 누르면 화면이 사라지고 `BoxConstraints forces an infinite width`, `RenderBox was not laid out`이 끝없이 찍힘. 읽는 동안 나오는 ‘멈추기’ FilledButton이 Row 안에 최소 크기 없이 있었음. 같은 방법으로 고침

## 요약 모델 다운로드가 시작하자마자 실패

- **날짜:** 2026-10-15
- **문제:** 요약 모델(Gemma, 2.6GB) 다운로드가 바로 실패함.
- **원인:** 음성 모델 다운로드가 `background_downloader`의 **공용 알림 스트림(`updates`)을 혼자 잡고** 있었어요. 이 스트림은 한 곳에서만 들을 수 있어서, 요약 모델 다운로드는 결과를 받지 못했어요.
- **해결:** 음성 모델은 `registerCallbacks(group: ...)`로 **그룹별 콜백**을 써요.
- **다음에:** 다운로드를 새로 추가할 때도 공용 스트림 말고 그룹별 콜백을 써요.

## `adb pair` 오류: `protocol fault (couldn't read status message)`

- **날짜:** 2026-10-16
- **문제:** 와이파이로 무선 디버깅 페어링을 하면 위 오류가 남. 폰 핫스팟에 연결하면 됨.
- **원인:** 그 와이파이가 **같은 네트워크 기기끼리의 통신을 막아요**(AP 격리, 클라이언트 격리). 회사·학교·카페 와이파이에서 흔해요. 무선 디버깅 첫 화면의 포트(연결용)를 페어링에 넣어도 같은 오류가 나요.
- **해결:** 핫스팟을 쓰거나 USB 케이블로 연결해요. 페어링은 한 번만 하면 되고, 그다음부터는 `adb connect <IP>:<포트>`만 하면 돼요. 무선 디버깅을 껐다 켜면 포트가 바뀌어요.

## 빌드할 때마다 Kotlin Gradle Plugin(KGP) 경고

- **날짜:** 2026-10-16
- **문제:** `flutter run`을 할 때마다 "plugins that apply Kotlin Gradle Plugin" 경고가 뜸 (`flutter_gemma`, `flutter_tts`, `large_file_handler`, `record_android`).
- **원인:** 우리 코드가 아니라 플러그인들이 옛날 방식으로 Kotlin을 써서 나와요. `flutter_tts`는 이미 최신 버전이라 우리 쪽에서 고칠 수 없어요.
- **해결:** 지금은 무시해도 돼요. 경고일 뿐이고 빌드에는 영향이 없어요. `flutter_gemma`는 개발이 중단됐으니(후속 `flutter_edge_ai`) 옮길 때 일부가 같이 사라질 수 있어요.

## 말로 답장에서 "고치지 못했어요 … 안녕하세요. 보낼까요?"가 끝없이 반복됨
- **문제:** 초안 확인 단계에서 "보내지 마", "메일 읽어 줘"라고 해도 같은 초안을 계속 다시 읽음 (2026-12-16, SM S948N).
- **원인:** 확인 단계는 단독으로 말한 보내·다시·취소·그만이 아니면 모두 "이렇게 고쳐 달라"로 Gemma에 넘겼음. Gemma가 고친 초안에 빈칸을 넣어 두 번 다 거절(`Reply draft rejected: 고치다 빈칸이 생김`)되고, 앱은 옛 초안을 다시 읽고 또 물었음.
- **해결:** 음성 홈의 확인 단계와 말로 고치기를 없앰. 음성 모드도 메일 상세 화면에서 읽고, Gemma 초안은 작성 화면의 "말로 쓰기"에서 씀(`lib/screens/compose.dart`의 `_draft`). 초안을 띄운 뒤에는 "보낼까요?"를 묻지 않고 보내기 버튼으로만 보냄.
