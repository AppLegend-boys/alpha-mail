import 'package:alpha_mail/screens/onboarding.dart';
import 'package:alpha_mail/screens/settings.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late List<AppSettings> saved;
  late int done;

  Future<void> pumpOnboarding(WidgetTester tester) async {
    saved = [];
    done = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: OnboardingScreen(
          settings: const AppSettings(),
          onChanged: saved.add,
          accounts: const [],
          onConnect: () {},
          onDone: () => done++,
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
}
