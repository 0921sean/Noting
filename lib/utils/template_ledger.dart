// 불러오기로 만든 할 일이 어느 것인지 기기에 적어 두는 장부 (#90).
//
// 재려는 것은 "불러온 것 가운데 몇 개를 지워야 했나"다. 그런데 DB의 할 일에는 "불러와서
// 만들었다"는 표시가 없고(Todo 필드는 건드리지 않는다), 지우는 일은 불러온 직후가 아니라
// 하루에 걸쳐 일어난다 — 그 사이 앱이 꺼졌다 켜진다. 그래서 id를 기기에만 적어 둔다.
//
// - **밖으로 나가는 것은 없다.** 여기 적힌 id는 서버로도 PostHog로도 가지 않는다. 지울 때
//   이벤트로 나가는 것은 출처(어제/지난주) · 개수 · 지운 방법뿐이다(analytics_service.dart).
// - 대상 날짜의 **다음 날까지** 지운 것만 센다. 몇 주 뒤에 지운 것은 "불러온 것이 안 맞아서"가
//   아니다. 그보다 오래된 줄은 장부에서 치운다 — 끝없이 자라지 않는다.
// - 장부를 읽고 쓰다 실패해도 던지지 않는다. 세는 일이 할 일 지우기를 막으면 안 된다.

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'weekly_template.dart' show TemplateSource;

class TemplateLedger {
  /// 기기에 적히는 이름. 형식: `{"<할 일 id>": "<출처>|<대상 날짜 YYYY-MM-DD>"}` (JSON 문자열).
  static const storageKey = 'template_loaded_todos';

  // 읽고 → 고치고 → 쓰는 일이 겹치면 한쪽이 쓴 것을 다른 쪽이 덮는다(밀어서 지우기를 연달아
  // 하면 겹친다). 한 줄로 세워 차례로 돌린다.
  static Future<void> _tail = Future<void>.value();

  static Future<T> _inOrder<T>(Future<T> Function() job) {
    final next = _tail.then((_) => job());
    _tail = next.then<void>((_) {}, onError: (_) {});
    return next;
  }

  static String _key(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  /// 이 날짜보다 앞선 대상 날짜의 줄은 더 세지 않는다(= 대상 날짜의 다음 날까지 센다).
  static String _oldestCounted(DateTime now) =>
      _key(DateTime(now.year, now.month, now.day - 1));

  static Map<String, String> _decode(String? raw) {
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      return {
        for (final e in decoded.entries)
          if (e.key is String && e.value is String)
            e.key as String: e.value as String,
      };
    } catch (_) {
      return {}; // 읽을 수 없으면 빈 장부로 — 다음 쓰기에서 덮인다
    }
  }

  static ({TemplateSource source, String targetKey})? _parse(String value) {
    final parts = value.split('|');
    if (parts.length != 2) return null;
    for (final s in TemplateSource.values) {
      if (s.analyticsName == parts[0]) return (source: s, targetKey: parts[1]);
    }
    return null;
  }

  static void _dropOld(Map<String, String> book, DateTime now) {
    final oldest = _oldestCounted(now);
    book.removeWhere((_, value) {
      final entry = _parse(value);
      return entry == null || entry.targetKey.compareTo(oldest) < 0;
    });
  }

  /// 방금 불러와 만든 할 일의 id를 적는다.
  static Future<void> record({
    required Iterable<int> ids,
    required TemplateSource source,
    required String targetKey,
    DateTime? now,
  }) =>
      _inOrder(() async {
        try {
          final prefs = await SharedPreferences.getInstance();
          final book = _decode(prefs.getString(storageKey));
          _dropOld(book, now ?? DateTime.now());
          for (final id in ids) {
            book['$id'] = '${source.analyticsName}|$targetKey';
          }
          await prefs.setString(storageKey, jsonEncode(book));
        } catch (_) {}
      });

  /// [ids] 가운데 장부에 있는 것(= 불러와서 만든 것)을 꺼내 지우고, 출처별 개수를 돌려준다.
  /// 지워지는 할 일마다 한 번 부른다 — 같은 id를 두 번 물으면 두 번째는 0이다.
  static Future<Map<TemplateSource, int>> take(Iterable<int> ids,
          {DateTime? now}) =>
      _inOrder(() async {
        final counts = <TemplateSource, int>{};
        try {
          final prefs = await SharedPreferences.getInstance();
          final raw = prefs.getString(storageKey);
          if (raw == null) return counts;
          final book = _decode(raw);
          final before = book.length;
          _dropOld(book, now ?? DateTime.now());
          for (final id in ids) {
            final value = book.remove('$id');
            if (value == null) continue;
            final entry = _parse(value);
            if (entry == null) continue;
            counts[entry.source] = (counts[entry.source] ?? 0) + 1;
          }
          if (book.length != before) {
            await prefs.setString(storageKey, jsonEncode(book));
          }
        } catch (_) {}
        return counts;
      });
}
