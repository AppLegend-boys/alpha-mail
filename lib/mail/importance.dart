import 'dart:convert';

import 'mail.dart';

/// Asks Gemma which of [mails] matter, answered by number.
String importancePrompt(List<Mail> mails) {
  String preview(String body) {
    final text = body
        .replaceAll(RegExp(r'(https?://|www\.)\S+'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return text.length > 100 ? text.substring(0, 100) : text;
  }

  final list = [
    for (final (i, m) in mails.indexed)
      '$i. ${m.from} · ${m.subject} · ${preview(m.body)}',
  ].join('\n');
  return '받은 메일 중 중요한 것의 번호를 고르세요. 중요한 메일은 다음 셋뿐이에요.\n'
      '1) 마감이나 일정이 있는 메일 2) 받는 사람에게 답장이나 확인을 해 달라는 메일 '
      '3) 장애·실패를 알리는 메일\n'
      '광고, 소식지, 홍보, 결제 안내, 로그인 알림은 고르지 마세요.\n'
      '설명 없이 JSON 한 줄로만 답하세요.\n\n'
      '예시 메일:\n'
      '0. 쇼핑몰 · 이번 주 특가 · 지금 확인하세요\n'
      '1. 김민지 · 자료 요청 · 금요일까지 보내 주실 수 있을까요\n'
      '2. CI · Build failed · main 브랜치 빌드가 실패했습니다\n'
      '예시 답: {"important":[1,2]}\n'
      '중요한 메일이 없으면: {"important":[]}\n\n'
      '지금 메일:\n$list\n답:';
}

/// The numbers in [answer] below [count]; none if it isn't the JSON asked
/// for.
List<int> parseImportant(String answer, int count) {
  final json = RegExp(r'\{[^{}]*\}').firstMatch(answer)?[0];
  if (json == null) return const [];
  try {
    return switch (jsonDecode(json)) {
      {'important': final List<dynamic> picked} =>
        picked.whereType<int>().where((i) => i >= 0 && i < count).toList(),
      _ => const [],
    };
  } on FormatException {
    return const [];
  }
}
