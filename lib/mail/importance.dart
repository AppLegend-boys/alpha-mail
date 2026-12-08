import 'dart:convert';

import 'mail.dart';

/// Asks Gemma which of [mails] matter and which are ads, by number.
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
  return '받은 메일에서 중요한 메일과 광고 메일의 번호를 고르세요.\n'
      '중요한 메일은 다음 셋뿐이에요. 1) 받는 사람 본인이 지켜야 하는 마감이나 '
      '참석해야 하는 일정 2) 받는 사람에게 답장이나 확인을 해 달라는 메일 '
      '3) 장애·실패를 알리는 메일\n'
      '뉴스레터, 약관이나 개인정보 처리방침 개정 안내, 구글 플레이 같은 앱 스토어 '
      '안내는 시행일이나 날짜가 적혀 있어도 중요하지 않아요. 결제 안내와 로그인 '
      '알림도 중요하지 않아요.\n'
      '광고 메일은 상품·서비스·행사를 사거나 신청하라고 권하는 홍보 메일이에요.\n'
      '대부분의 메일은 둘 다 아니에요. 확실하지 않으면 고르지 마세요.\n'
      '설명 없이 JSON 한 줄로만 답하세요.\n\n'
      '예시 메일:\n'
      '0. 쇼핑몰 · 이번 주 특가 · 지금 구매하면 반값\n'
      '1. 김민지 · 자료 요청 · 금요일까지 보내 주실 수 있을까요\n'
      '2. CI · Build failed · main 브랜치 빌드가 실패했습니다\n'
      '3. Google Play · 정책 업데이트 안내 · 다음 달 1일부터 변경됩니다\n'
      '4. 개발 소식 · 이번 주 뉴스레터 · 새 글을 모았어요\n'
      '예시 답: {"important":[1,2],"ads":[0]}\n'
      '해당하는 메일이 없으면: {"important":[],"ads":[]}\n\n'
      '지금 메일:\n$list\n답:';
}

/// The numbers in [answer] below [count]; null if it isn't the JSON asked
/// for.
({List<int> important, List<int> ads})? parseJudged(String answer, int count) {
  final Object? json;
  try {
    json = jsonDecode(RegExp(r'\{[^{}]*\}').firstMatch(answer)?[0] ?? '');
  } on FormatException {
    return null;
  }
  if (json is! Map ||
      !(json.containsKey('important') || json.containsKey('ads'))) {
    return null;
  }
  List<int> numbers(Object? value) => value is List
      ? value.whereType<int>().where((i) => i >= 0 && i < count).toList()
      : const [];
  return (important: numbers(json['important']), ads: numbers(json['ads']));
}
