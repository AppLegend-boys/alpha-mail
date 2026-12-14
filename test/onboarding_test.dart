import 'dart:async';

import 'package:alpha_mail/mail/mail.dart';
import 'package:alpha_mail/mail/mail_account.dart';
import 'package:alpha_mail/screens/my_info.dart';
import 'package:alpha_mail/screens/onboarding.dart';
import 'package:alpha_mail/screens/settings.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late List<AppSettings> saved;
  late int done;

  Future<void> pumpOnboarding(
    WidgetTester tester, {
    List<MailAccount> accounts = const [],
    Future<bool> Function()? summaryReady,
  }) async {
    saved = [];
    done = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: OnboardingScreen(
          settings: const AppSettings(),
          onChanged: saved.add,
          accounts: accounts,
          onConnect: () {},
          onDone: () => done++,
          summaryReady: summaryReady ?? () async => false,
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

  testWidgets('계정이 없으면 "전에 보낸 메일 말투"를 고를 수 없음', (tester) async {
    await pumpOnboarding(tester);
    for (var i = 0; i < 3; i++) {
      await next(tester);
    }
    expect(find.text('전에 보낸 메일 말투'), findsOneWidget);
    expect(find.text('마무리 인사'), findsOneWidget);
    await tester.tap(find.text('전에 보낸 메일 말투'));
    await tester.pumpAndSettle();
    await next(tester);
    expect(saved.last.replyTone, isNot('past'));
  });

  testWidgets('5단계는 안내 글만, 시작하기로 onboarded 저장 후 닫음', (tester) async {
    await pumpOnboarding(tester);
    for (var i = 0; i < 4; i++) {
      await next(tester);
    }
    expect(find.textContaining('마이크'), findsWidgets);
    expect(find.textContaining('알림'), findsWidgets);
    expect(find.textContaining('받기'), findsNothing);
    expect(find.textContaining('다운로드'), findsNothing);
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

  testWidgets('말투를 만드는 동안 뒤로는 무시', (tester) async {
    final note = Completer<String?>();
    final stalled = _StalledAccount(note);
    await pumpOnboarding(
      tester,
      accounts: [stalled],
      summaryReady: () async => true,
    );
    for (var i = 0; i < 3; i++) {
      await next(tester);
    }
    await tester.tap(find.text('전에 보낸 메일 말투'));
    await tester.pump();
    expect(find.text('말투를 확인하고 있어요'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(done, 0);
    expect(saved.where((s) => s.onboarded), isEmpty);
    note.complete(null);
    await tester.pumpAndSettle();
  });

  testWidgets('요약 모델이 없으면 계정이 있어도 "전에 보낸 메일 말투"를 못 고르고 안내가 보임', (tester) async {
    await pumpOnboarding(tester, accounts: [MailAccount('me', 'pw')]);
    for (var i = 0; i < 3; i++) {
      await next(tester);
    }
    expect(find.textContaining('요약 모델을 받은 뒤'), findsOneWidget);
    final chip = tester.widget<ChoiceChip>(
      find.widgetWithText(ChoiceChip, '전에 보낸 메일 말투'),
    );
    expect(chip.onSelected, isNull);
  });

  testWidgets('요약 모델과 계정이 있으면 "전에 보낸 메일 말투"를 고를 수 있음', (tester) async {
    await pumpOnboarding(
      tester,
      accounts: [MailAccount('me', 'pw')],
      summaryReady: () async => true,
    );
    for (var i = 0; i < 3; i++) {
      await next(tester);
    }
    expect(find.textContaining('요약 모델을 받은 뒤'), findsNothing);
    final chip = tester.widget<ChoiceChip>(
      find.widgetWithText(ChoiceChip, '전에 보낸 메일 말투'),
    );
    expect(chip.onSelected, isNotNull);
  });
  testWidgets('요약 확인이 실패해도 단계가 그려지고 "전에 보낸 메일 말투"는 못 고름', (tester) async {
    await pumpOnboarding(
      tester,
      accounts: [MailAccount('me', 'pw')],
      summaryReady: () async => throw StateError('no'),
    );
    for (var i = 0; i < 3; i++) {
      await next(tester);
    }
    final chip = tester.widget<ChoiceChip>(
      find.widgetWithText(ChoiceChip, '전에 보낸 메일 말투'),
    );
    expect(chip.onSelected, isNull);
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
          voiceScreen: (_) => const SizedBox(),
        ),
      ),
    );
  }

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

/// Its sent mail never arrives until [wait] completes, so the 말투 note stays busy.
class _StalledAccount extends MailAccount {
  _StalledAccount(this.wait) : super('me', 'pw');
  final Completer<String?> wait;
  @override
  Future<List<Mail>> fetchRecent({
    int limit = 20,
    MailFolder folder = MailFolder.all,
    int? before,
  }) async {
    await wait.future;
    return [];
  }
}
