import 'mail.dart';

/// Raise this when the prompt changes, so saved verdicts are asked again.
const importanceVersion = 1;

/// Asks Gemma what [mail] is, in one word. One mail at a time: shown a list,
/// the small model picked either nothing or nearly every number.
String importancePrompt(Mail mail) {
  final text = mail.body
      .replaceAll(RegExp(r'(https?://|www\.)\S+'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  final body = text.length > 200 ? text.substring(0, 200) : text;
  return '메일 한 통을 보고 중요, 광고, 보통 중 한 낱말로만 답하세요.\n'
      '중요: 받는 사람 본인이 지켜야 하는 마감이나 참석해야 하는 일정, '
      '답장이나 확인을 해 달라는 요청, 장애·실패 알림\n'
      '광고: 상품·서비스·행사를 사거나 신청하라고 권하는 홍보\n'
      '보통: 그 밖의 모두. 뉴스레터, 약관이나 개인정보 처리방침 개정, 구글 플레이 '
      '같은 앱 스토어 안내, 결제 안내, 로그인 알림은 날짜가 있어도 보통\n'
      '애매하면 보통이에요.\n\n'
      '보낸 사람: ${mail.from}\n제목: ${mail.subject}\n본문: $body\n답:';
}

/// [MailKind.important], [MailKind.promo] or [MailKind.normal] from a one
/// word [answer]; null if it says anything else.
MailKind? parseVerdict(String answer) =>
    switch (answer.replaceAll(RegExp(r'''답:|[\s"'.*]'''), '')) {
      '중요' => MailKind.important,
      '광고' => MailKind.promo,
      '보통' => MailKind.normal,
      _ => null,
    };
