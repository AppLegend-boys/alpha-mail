import 'package:alpha_mail/mail/summary.dart';
import 'package:alpha_mail/screens/ai_models.dart';
import 'package:alpha_mail/screens/settings.dart';
import 'package:alpha_mail/screens/voice_settings.dart';
import 'package:alpha_mail/voice/model_downloads.dart';
import 'package:alpha_mail/voice/speech.dart';
import 'package:alpha_mail/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late List<AppSettings> saved;
  late ModelDownloads downloads;

  Future<void> pumpModels(
    WidgetTester tester,
    AppSettings settings, {
    Summarizer? summary,
  }) async {
    saved = [];
    downloads = ModelDownloads(onDone: (_) async {});
    addTearDown(downloads.dispose);
    final speech = Recognizer();
    addTearDown(speech.dispose);
    await tester.pumpWidget(
      MaterialApp(
        // As in main.dart: a full-width minimum that breaks buttons in a row.
        theme: ThemeData(
          filledButtonTheme: FilledButtonThemeData(
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(50),
            ),
          ),
        ),
        home: AiModelsScreen(
          from: const [],
          speech: speech,
          downloads: downloads,
          settings: settings,
          onChanged: saved.add,
          summary: summary,
        ),
      ),
    );
  }

  testWidgets('AI 모델 화면은 스위치와 두 그룹(요약 없음)을 보임', (tester) async {
    await pumpModels(tester, const AppSettings());
    // The title, and the path at the top.
    expect(find.text('AI 모델'), findsWidgets);
    expect(find.text('모바일 데이터로도 받기'), findsOneWidget);
    expect(find.text('말 알아듣기'), findsOneWidget);
    expect(find.text('읽어 주는 목소리'), findsOneWidget);
    expect(find.text('요약·답장'), findsNothing);
  });

  testWidgets('스위치를 켜면 mobileData true로 저장', (tester) async {
    await pumpModels(tester, const AppSettings(mobileData: false));
    await tester.tap(find.text('모바일 데이터로도 받기'));
    await tester.pump();
    expect(saved.last.mobileData, isTrue);
  });

  testWidgets('하나 받는 중이면 다른 모델 내려받기는 잠김', (tester) async {
    await pumpModels(tester, const AppSettings());
    downloads.downloading = SpeechModel.senseVoice;
    downloads.notifyListeners();
    await tester.pump();
    final buttons = tester.widgetList<OutlinedButton>(
      find.widgetWithText(OutlinedButton, '내려받기'),
    );
    expect(buttons, isNotEmpty);
    expect(buttons.every((b) => b.onPressed == null), isTrue);
  });

  testWidgets('음성 모델을 받는 중이면 Gemma 내려받기도 잠김', (tester) async {
    await pumpModels(tester, const AppSettings(), summary: _FakeSummarizer());
    await tester.pump();
    downloads.downloading = SpeechModel.senseVoice;
    downloads.notifyListeners();
    await tester.pump();
    // The last group, below the first screenful.
    await tester.scrollUntilVisible(find.text('Gemma 4'), 300);
    final gemma = tester.widget<OutlinedButton>(
      find.descendant(
        of: find.widgetWithText(MenuRow, 'Gemma 4'),
        matching: find.byWidgetPredicate((w) => w is OutlinedButton),
      ),
    );
    expect(gemma.onPressed, isNull);
  });

  testWidgets('음성 설정에서 고른 목소리를 설정 화면이 되돌리지 않음', (tester) async {
    final saved = <AppSettings>[];
    late ValueChanged<AppSettings> fromVoice;
    late AppSettings shown;
    await tester.pumpWidget(
      MaterialApp(
        home: SettingsScreen(
          from: const [],
          accounts: const [],
          settings: const AppSettings(),
          onChanged: saved.add,
          accountsScreen: (_) => const SizedBox(),
          voiceScreen: (_, settings, onChanged) {
            shown = settings;
            fromVoice = onChanged;
            return const SizedBox();
          },
          aiModelsScreen: (_, _, _) => const SizedBox(),
        ),
      ),
    );
    await tester.tap(find.text('음성 설정'));
    await tester.pumpAndSettle();
    fromVoice(shown.copyWith(readVoice: 3));
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pumpAndSettle();
    await tester.tap(find.text('음성'));
    await tester.pump();
    expect(saved.last.screenMode, 'voice');
    expect(saved.last.readVoice, 3);
  });

  testWidgets('설정 메뉴에 AI 모델이 있고 음성 설정은 목소리만', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: SettingsScreen(
          from: const [],
          accounts: const [],
          settings: const AppSettings(),
          onChanged: (_) {},
          accountsScreen: (_) => const SizedBox(),
          voiceScreen: (_, _, _) => const SizedBox(),
          aiModelsScreen: (_, _, _) => const SizedBox(),
        ),
      ),
    );
    expect(find.text('AI 모델'), findsOneWidget);
    expect(find.text('읽는 목소리 변경'), findsOneWidget);
  });

  Future<void> pumpAsk(WidgetTester tester, AppSettings settings) async {
    saved = [];
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => askModelNetwork(context, settings, saved.add),
            child: const Text('열기'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('열기'));
    await tester.pumpAndSettle();
  }

  testWidgets('mobileData가 정해져 있으면 팝업을 띄우지 않음', (tester) async {
    await pumpAsk(tester, const AppSettings(mobileData: false));
    expect(find.text('AI 모델을 어떻게 받을까요?'), findsNothing);
    expect(saved, isEmpty);
  });

  testWidgets('처음이면 묻고, 고른 값을 저장', (tester) async {
    await pumpAsk(tester, const AppSettings());
    expect(find.text('AI 모델을 어떻게 받을까요?'), findsOneWidget);
    await tester.tap(find.text('Wi-Fi에서만 받기'));
    await tester.pumpAndSettle();
    expect(saved.single.mobileData, isFalse);
  });

  testWidgets('AI 모델에서 바꾼 mobileData를 설정 화면이 덮어쓰지 않음', (tester) async {
    final saved = <AppSettings>[];
    late ValueChanged<AppSettings> fromModels;
    late AppSettings shown;
    await tester.pumpWidget(
      MaterialApp(
        home: SettingsScreen(
          from: const [],
          accounts: const [],
          settings: const AppSettings(mobileData: false),
          onChanged: saved.add,
          accountsScreen: (_) => const SizedBox(),
          voiceScreen: (_, _, _) => const SizedBox(),
          aiModelsScreen: (_, settings, onChanged) {
            shown = settings;
            fromModels = onChanged;
            return const SizedBox();
          },
        ),
      ),
    );
    await tester.tap(find.text('AI 모델'));
    await tester.pumpAndSettle();
    expect(shown.mobileData, isFalse);
    fromModels(shown.copyWith(mobileData: true));
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await tester.pumpAndSettle();
    await tester.tap(find.text('음성'));
    await tester.pump();
    expect(saved.last.screenMode, 'voice');
    expect(saved.last.mobileData, isTrue);
  });

  testWidgets('이미 답한 뒤에는 요약 모델을 다시 받지 않음 (지운 뒤 실행해도)', (tester) async {
    final summary = _FakeSummarizer();
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => askModelNetwork(
              context,
              const AppSettings(mobileData: false),
              (_) {},
              summary: summary,
            ),
            child: const Text('열기'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('열기'));
    await tester.pumpAndSettle();
    expect(summary.downloads, 0);
  });
}

class _FakeSummarizer extends Fake implements Summarizer {
  int downloads = 0;
  @override
  final progress = ValueNotifier<int?>(null);
  @override
  final waiting = ValueNotifier<bool>(false);
  @override
  bool failed = false;
  @override
  Future<bool> get installed async => false;
  @override
  Future<void> download() async => downloads++;
}
