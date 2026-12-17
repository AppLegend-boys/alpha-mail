import 'package:alpha_mail/mail/mail.dart';
import 'package:alpha_mail/mail/mail_account.dart';
import 'package:alpha_mail/screens/my_info.dart';
import 'package:alpha_mail/screens/onboarding.dart';
import 'package:alpha_mail/screens/reply_tone.dart';
import 'package:alpha_mail/screens/settings.dart';
import 'package:alpha_mail/voice/model_downloads.dart';
import 'package:alpha_mail/voice/speech.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late List<AppSettings> saved;
  late int done;

  Future<void> pumpOnboarding(
    WidgetTester tester, {
    List<MailAccount> accounts = const [],
    ModelDownloads? downloads,
  }) async {
    saved = [];
    done = 0;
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
        home: OnboardingScreen(
          settings: const AppSettings(),
          onChanged: saved.add,
          accounts: accounts,
          onConnect: () {},
          onDone: () => done++,
          downloads: downloads,
        ),
      ),
    );
  }

  Future<void> next(WidgetTester tester) async {
    await tester.tap(find.text('다음'));
    await tester.pumpAndSettle();
  }

  Future<void> pumpForm(
    WidgetTester tester,
    ProfileSection section,
    void Function(AppSettings) onChanged,
  ) => tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: ListView(
          children: [
            ProfileForm(
              settings: const AppSettings(),
              onChanged: onChanged,
              section: section,
            ),
          ],
        ),
      ),
    ),
  );

  testWidgets('첫 화면에 환영 문구와 건너뛰기, 건너뛰면 onboarded로 저장하고 닫음', (tester) async {
    await pumpOnboarding(tester);
    expect(find.textContaining('이 기기 안에서 처리돼요'), findsOneWidget);
    await tester.tap(find.text('건너뛰기'));
    await tester.pumpAndSettle();
    expect(saved.last.onboarded, isTrue);
    expect(done, 1);
  });

  testWidgets('2단계 성명은 다음을 누를 때 저장되고 onboarded는 아직 false', (tester) async {
    await pumpOnboarding(tester);
    await next(tester);
    await tester.enterText(find.byType(TextField).first, '박건우');
    expect(saved.where((s) => s.fullName.isNotEmpty), isEmpty);
    await next(tester);
    expect(saved.last.fullName, '박건우');
    expect(saved.last.onboarded, isFalse);
    expect(done, 0);
  });

  testWidgets('말투는 "선택하지 않음"과 "단정한 말투" 둘뿐이고 고른 값이 저장됨', (tester) async {
    await pumpOnboarding(tester);
    for (var i = 0; i < 3; i++) {
      await next(tester);
    }
    expect(find.text('마무리 인사'), findsOneWidget);
    expect(find.text('내 보낸 메일 말투'), findsNothing);
    expect(find.text('전에 보낸 메일 말투'), findsNothing);
    expect(find.text('처음 쓸 때 물어봄'), findsNothing);
    final none = tester.widget<ChoiceChip>(
      find.widgetWithText(ChoiceChip, '선택하지 않음'),
    );
    expect(none.selected, isTrue);
    await tester.tap(find.text('단정한 말투'));
    await tester.pump();
    await next(tester);
    expect(saved.last.replyTone, 'neat');
  });

  testWidgets('이전은 1단계에는 없고, 누르면 앞 단계로 가며 입력은 남음', (tester) async {
    await pumpOnboarding(tester);
    expect(find.text('이전'), findsNothing);
    await next(tester);
    await tester.enterText(find.byType(TextField).first, '박건우');
    await tester.tap(find.text('이전'));
    await tester.pumpAndSettle();
    expect(find.text('1 / 5'), findsOneWidget);
    expect(find.text('이전'), findsNothing);
    expect(saved.last.fullName, '박건우');
    expect(done, 0);
  });

  testWidgets('5단계는 모델 안내(받기 큐 없이는 버튼 없음), 시작하기로 onboarded 저장 후 닫음', (
    tester,
  ) async {
    await pumpOnboarding(tester);
    for (var i = 0; i < 4; i++) {
      await next(tester);
    }
    expect(find.text('AI 모델 받기'), findsOneWidget);
    expect(find.textContaining('마이크'), findsWidgets);
    expect(find.textContaining('알림'), findsWidgets);
    expect(find.widgetWithText(FilledButton, '받기'), findsNothing);
    expect(find.text('다음'), findsNothing);
    await tester.tap(find.text('시작하기'));
    await tester.pumpAndSettle();
    expect(saved.last.onboarded, isTrue);
    expect(done, 1);
  });

  testWidgets('who에는 마무리 인사가 없고 style에는 있음', (tester) async {
    await pumpForm(tester, ProfileSection.who, (_) {});
    expect(find.text('성명'), findsOneWidget);
    expect(find.text('마무리 인사'), findsNothing);
    await pumpForm(tester, ProfileSection.style, (_) {});
    expect(find.text('마무리 인사'), findsOneWidget);
    expect(find.text('성명'), findsNothing);
  });

  testWidgets('연락처를 넣어도 스위치는 꺼진 채, 성명 끝 "님"은 뺌', (tester) async {
    AppSettings? last;
    await pumpForm(tester, ProfileSection.who, (s) => last = s);
    await tester.enterText(find.byType(TextField).at(2), '010-1234-5678');
    expect(last!.phone, '010-1234-5678');
    expect(last!.phoneInSignature, isFalse);
    await tester.enterText(find.byType(TextField).first, ' 박건우님 ');
    expect(last!.fullName, '박건우');
  });

  testWidgets('뒤로는 건너뛰기: 입력 중인 성명과 onboarded를 저장하고 닫음', (tester) async {
    await pumpOnboarding(tester);
    await next(tester);
    await tester.enterText(find.byType(TextField).first, '박건우');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(saved.last.fullName, '박건우');
    expect(saved.last.onboarded, isTrue);
    expect(done, 1);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(done, 1); // closes once
  });

  Future<void> pumpSettings(WidgetTester tester, AppSettings settings) {
    saved = [];
    return tester.pumpWidget(
      MaterialApp(
        home: SettingsScreen(
          from: const [],
          accounts: const [],
          settings: settings,
          onChanged: saved.add,
          accountsScreen: (_) => const SizedBox(),
          voiceScreen: (_, _, _) => const SizedBox(),
          aiModelsScreen: (_, _, _) => const SizedBox(),
        ),
      ),
    );
  }

  testWidgets('5단계 모델 받기: 모델마다 받기 버튼, 하나 받는 중이면 나머지 받기는 잠김', (tester) async {
    final downloads = ModelDownloads(onDone: (_) async {});
    addTearDown(downloads.dispose);
    await pumpOnboarding(tester, downloads: downloads);
    for (var i = 0; i < 4; i++) {
      await next(tester);
    }
    await tester.pump();
    expect(find.text('음성 인식'), findsOneWidget);
    expect(find.text('읽기 목소리'), findsOneWidget);
    expect(find.text('요약·답장'), findsNothing);
    expect(find.text('약 240MB'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, '받기'), findsNWidgets(2));
    // One at a time: while the speech model comes, the read voice waits.
    downloads.downloading = SpeechModel.senseVoice;
    downloads.notifyListeners();
    await tester.pump();
    expect(find.textContaining('받는 중 0%'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, '받기').first)
          .onPressed,
      isNull,
    );
  });

  testWidgets('온보딩 말투 단계: 이미 "내 보낸 메일 말투"로 저장돼 있으면 그 칩이 선택돼 보임', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: OnboardingScreen(
          settings: const AppSettings(
            replyTone: 'past',
            replyToneNote: '짧고 단정함',
          ),
          onChanged: (_) {},
          accounts: const [],
          onConnect: () {},
          onDone: () {},
        ),
      ),
    );
    for (var i = 0; i < 3; i++) {
      await next(tester);
    }
    final chip = tester.widget<ChoiceChip>(
      find.widgetWithText(ChoiceChip, '내 보낸 메일 말투'),
    );
    expect(chip.selected, isTrue);
  });

  testWidgets('설정의 답장 말투 화면: 고르면 저장, 계정이 없으면 보낸 메일 분석은 안내만', (tester) async {
    await pumpSettings(tester, const AppSettings());
    expect(find.text('선택하지 않음'), findsOneWidget);
    await tester.tap(find.text('답장 말투'));
    await tester.pumpAndSettle();
    expect(find.text('내 보낸 메일 말투'), findsOneWidget);
    await tester.tap(find.text('단정한 말투'));
    await tester.pumpAndSettle();
    expect(saved.last.replyTone, 'neat');
    await tester.tap(find.text('내 보낸 메일 말투'));
    await tester.pumpAndSettle();
    expect(find.text('메일 계정을 먼저 연결해 주세요'), findsOneWidget);
    expect(saved.last.replyTone, 'neat');
  });

  testWidgets('보낸 메일 고르기: 최신 3통이 켜져 있고 최대 3통, 끄면 다른 것을 켤 수 있음', (tester) async {
    final mails = [
      for (var i = 1; i <= 5; i++) Mail('김님에게', '제목$i', '본문$i', '', ''),
    ];
    tester.view.physicalSize = const Size(800, 1600); // all five rows fit
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    List<Mail>? picked;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => picked = await showModalBottomSheet(
              context: context,
              isScrollControlled: true,
              builder: (_) => SentMailPicker(mails),
            ),
            child: const Text('열기'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('열기'));
    await tester.pumpAndSettle();
    CheckboxListTile tile(String t) =>
        tester.widget(find.widgetWithText(CheckboxListTile, t));
    expect(tile('제목1').value, isTrue);
    expect(tile('제목3').value, isTrue);
    expect(tile('제목4').value, isFalse);
    expect(tile('제목4').onChanged, isNull); // already 3
    await tester.tap(find.text('제목2')); // off
    await tester.pump();
    expect(tile('제목4').onChanged, isNotNull);
    await tester.tap(find.text('제목4'));
    await tester.pump();
    await tester.tap(find.textContaining('이 메일로 분석'));
    await tester.pumpAndSettle();
    expect(picked!.map((m) => m.subject), ['제목1', '제목3', '제목4']);
  });

  testWidgets('설정의 "내 정보" 부제: 성명이 있으면 성명, 없으면 "아직 없어요"', (tester) async {
    await pumpSettings(tester, const AppSettings(fullName: '박건우'));
    expect(find.text('내 정보'), findsOneWidget);
    expect(find.text('박건우'), findsOneWidget);
    await tester.pumpWidget(const SizedBox()); // a fresh State for the next one
    await pumpSettings(tester, const AppSettings());
    expect(find.text('아직 없어요'), findsOneWidget);
  });

  testWidgets('내 정보에서 성명을 바꾸면 나머지는 그대로 저장, 지우면 빈 문자열', (tester) async {
    await pumpSettings(
      tester,
      const AppSettings(fullName: '박건우', affiliation: '경영지원팀'),
    );
    await tester.tap(find.text('내 정보'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '박서준');
    expect(saved.last.fullName, '박서준');
    expect(saved.last.affiliation, '경영지원팀');
    await tester.enterText(find.byType(TextField).first, '');
    expect(saved.last.fullName, '');
    expect(tester.takeException(), isNull);
  });

  testWidgets('내 정보에서 연락처만 넣으면 서명 스위치는 꺼진 채', (tester) async {
    AppSettings? last;
    await tester.pumpWidget(
      MaterialApp(
        home: MyInfoScreen(
          settings: const AppSettings(),
          onChanged: (s) => last = s,
        ),
      ),
    );
    await tester.enterText(find.byType(TextField).at(2), '010-1234-5678');
    expect(last!.phone, '010-1234-5678');
    expect(last!.phoneInSignature, isFalse);
  });
}
