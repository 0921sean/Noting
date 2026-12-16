// 한 줄 입력(#65) — 미리보기에서 고치는 초안, 겹침 정리, 저장 계획.
//
// 화면·Supabase와 떼어 둔 이유: "무엇이 무엇을 자르는가"와 "언제 저장을 막는가"를
// 네트워크 없이 테스트로 고정해 두려고(test/one_line_plan_test.dart).

import 'one_line_parser.dart';

/// 미리보기에서 고칠 수 있는 구간 하나.
class OneLineDraftRange {
  /// 문장에 적혀 있던 그대로. 화면에서 직접 고른 구간이면 빈 문자열.
  final String source;

  /// 파서가 돌려준 해석들. 2개 이상이면 오전/오후가 애매한 것.
  final List<MinuteRange> candidates;

  /// 시각이 하나뿐이었을 때 그 시각 — 선택기의 처음 값으로만 쓴다.
  final int? loneTime;

  /// 확정된 구간. **이게 null인 구간은 저장되지 않는다** — 애매한 걸 대신 골라 주지 않는다.
  MinuteRange? chosen;

  OneLineDraftRange.fromParsed(ParsedRange range)
      : source = range.source,
        candidates = range.candidates,
        loneTime = range.loneTime,
        chosen = range.resolved;

  /// 미리보기에서 시각 선택기로 직접 고른 구간.
  OneLineDraftRange.picked(MinuteRange range, {this.source = ''})
      : candidates = const [],
        loneTime = null,
        chosen = range;

  OneLineRangeIssue get issue {
    if (chosen != null) return OneLineRangeIssue.none;
    if (candidates.length > 1) return OneLineRangeIssue.ambiguous;
    return loneTime != null
        ? OneLineRangeIssue.incomplete
        : OneLineRangeIssue.backwards;
  }
}

/// 미리보기에서 고칠 수 있는 할 일 하나.
class OneLineDraft {
  String name;
  final List<OneLineDraftRange> ranges;

  OneLineDraft({required this.name, required this.ranges});
}

List<OneLineDraft> draftsFromParsed(List<ParsedItem> items) => [
      for (final item in items)
        OneLineDraft(
          name: item.name,
          ranges: [
            for (final r in item.ranges) OneLineDraftRange.fromParsed(r)
          ],
        ),
    ];

/// 이름이 같은 초안을 앞쪽 하나로 합친다. 미리보기에서 이름을 고쳐 다른 항목과 같아졌을 때
/// 부른다 — 저장하면 어차피 한 할 일이 되므로 화면에서도 한 줄로 보여야 한다.
void mergeDraftsByName(List<OneLineDraft> drafts) {
  final firstOf = <String, OneLineDraft>{};
  drafts.removeWhere((d) {
    final key = d.name.trim();
    if (key.isEmpty) return false;
    final first = firstOf[key];
    if (first == null) {
      firstOf[key] = d;
      return false;
    }
    first.ranges.addAll(d.ranges);
    return true;
  });
}

/// 그 날짜에 이미 저장돼 있는 시간 기록 한 건(끝 시각까지 있는 것).
class ExistingBlock {
  final String todoName;
  final MinuteRange range;

  const ExistingBlock(this.todoName, this.range);
}

/// 한 항목에서 잘려 나간 부분.
class OneLineCut {
  /// 자른 쪽의 이름.
  final String byName;
  final MinuteRange range;

  /// 자른 쪽이 이번 입력이 아니라 이미 저장돼 있던 기록인지.
  final bool byExisting;

  const OneLineCut(this.byName, this.range, {this.byExisting = false});
}

/// 한 항목이 실제로 어떻게 저장될지.
class OneLineItemLayout {
  /// 저장될 시간 블록. 시작 순.
  final List<MinuteRange> blocks;

  /// 더 짧은 항목(또는 이미 있는 기록)에 잘려 나간 부분.
  final List<OneLineCut> cuts;

  /// 겹치지만 **손대지 않는** 기존 기록 — 이번 항목보다 길어서 규칙대로라면 그쪽이
  /// 잘려야 하는데, 이미 저장된 기록은 고치지 않는다. 화면에서 알리기만 한다.
  final List<ExistingBlock> overlapsExisting;

  const OneLineItemLayout({
    required this.blocks,
    required this.cuts,
    required this.overlapsExisting,
  });
}

/// 확정된 구간들을 겹치지 않는 블록으로 정리한다.
///
/// 규칙은 하나다 — **겹치면 짧은 쪽이 긴 쪽을 자른다.** 근무 8~19:30 안에 헬스 12~13이
/// 있으면 근무가 8~12, 13~19:30 두 블록이 된다. 길이가 같으면 나중에 적은 쪽이 남는다.
///
/// [existing](그 날짜에 이미 있는 기록)도 같은 규칙으로 새 항목을 자른다 — 길이가 같을
/// 때는 기존 기록이 이긴다(같은 문장을 두 번 저장해도 기록이 두 벌 생기지 않는다).
/// 반대 방향, 즉 새 항목이 더 짧아서 기존 기록이 잘려야 하는 경우에는 **기존 기록을
/// 건드리지 않고** [OneLineItemLayout.overlapsExisting]으로 알리기만 한다.
///
/// 확정되지 않은(애매한) 구간은 여기에 끼지 않는다. 돌려주는 목록은 [drafts]와 같은 순서.
List<OneLineItemLayout> layoutDrafts(
  List<OneLineDraft> drafts, {
  List<ExistingBlock> existing = const [],
}) {
  final units = <({int owner, MinuteRange range})>[];
  for (int i = 0; i < drafts.length; i++) {
    final chosen = [
      for (final r in drafts[i].ranges)
        if (r.chosen != null) r.chosen!
    ];
    // 같은 항목 안에서 겹치거나 맞닿은 구간은 자르지 않고 잇는다.
    for (final range in _union(chosen)) {
      units.add((owner: i, range: range));
    }
  }
  units.sort((a, b) {
    final byLength = a.range.length.compareTo(b.range.length);
    if (byLength != 0) return byLength;
    final byOwner = b.owner.compareTo(a.owner); // 나중에 적은 쪽이 먼저 자리를 잡는다
    return byOwner != 0 ? byOwner : a.range.start.compareTo(b.range.start);
  });

  final blocks = [for (final _ in drafts) <MinuteRange>[]];
  final cuts = [for (final _ in drafts) <OneLineCut>[]];
  final overlaps = [for (final _ in drafts) <ExistingBlock>[]];
  final claimed = <({int owner, MinuteRange range})>[];

  for (final unit in units) {
    final holes = <MinuteRange>[];
    for (final ex in existing) {
      if (!ex.range.overlaps(unit.range)) continue;
      if (ex.range.length <= unit.range.length) {
        holes.add(ex.range);
        cuts[unit.owner].add(OneLineCut(
            ex.todoName, _intersection(ex.range, unit.range),
            byExisting: true));
      } else if (!overlaps[unit.owner].contains(ex)) {
        overlaps[unit.owner].add(ex);
      }
    }
    for (final c in claimed) {
      if (c.owner == unit.owner || !c.range.overlaps(unit.range)) continue;
      holes.add(c.range);
      cuts[unit.owner].add(OneLineCut(
          drafts[c.owner].name.trim(), _intersection(c.range, unit.range)));
    }
    for (final piece in _subtract(unit.range, _union(holes))) {
      blocks[unit.owner].add(piece);
      claimed.add((owner: unit.owner, range: piece));
    }
  }

  return [
    for (int i = 0; i < drafts.length; i++)
      OneLineItemLayout(
        blocks: blocks[i]..sort((a, b) => a.start.compareTo(b.start)),
        cuts: cuts[i]..sort((a, b) => a.range.start.compareTo(b.range.start)),
        overlapsExisting: overlaps[i],
      ),
  ];
}

MinuteRange _intersection(MinuteRange a, MinuteRange b) => MinuteRange(
    a.start > b.start ? a.start : b.start, a.end < b.end ? a.end : b.end);

/// 겹치거나 맞닿은 구간을 이어 붙인 목록. 시작 순.
List<MinuteRange> _union(List<MinuteRange> ranges) {
  final sorted = List.of(ranges)..sort((a, b) => a.start.compareTo(b.start));
  final out = <MinuteRange>[];
  for (final r in sorted) {
    if (out.isNotEmpty && r.start <= out.last.end) {
      if (r.end > out.last.end) out.last = MinuteRange(out.last.start, r.end);
    } else {
      out.add(r);
    }
  }
  return out;
}

/// [range]에서 [holes](겹치지 않게 정리된, 시작 순)를 뺀 나머지 조각들.
List<MinuteRange> _subtract(MinuteRange range, List<MinuteRange> holes) {
  final out = <MinuteRange>[];
  var cursor = range.start;
  for (final h in holes) {
    if (h.end <= cursor) continue;
    if (h.start >= range.end) break;
    if (h.start > cursor) out.add(MinuteRange(cursor, h.start));
    cursor = h.end;
    if (cursor >= range.end) break;
  }
  if (cursor < range.end) out.add(MinuteRange(cursor, range.end));
  return out;
}

/// 저장할 할 일 하나 — 이름과 그 아래 들어갈 시간 블록.
class PlannedTodo {
  final String name;

  /// 비어 있으면 시간 기록 없이 할 일만 만든다.
  final List<MinuteRange> blocks;

  const PlannedTodo(this.name, this.blocks);
}

/// 사용자가 미리보기에서 확인한, 저장할 내용 전부.
class OneLineSavePlan {
  final List<PlannedTodo> todos;

  const OneLineSavePlan(this.todos);

  int get blockCount => todos.fold(0, (n, t) => n + t.blocks.length);

  /// 저장해도 달라지는 게 없는지 — 시간 블록이 하나도 없고, 이름도 전부 이미 있는 할 일.
  bool addsNothingTo(Set<String> existingTodoNames) =>
      blockCount == 0 && todos.every((t) => existingTodoNames.contains(t.name));
}

/// 초안이 저장할 수 있는 상태면 저장 계획을, 아니면 null을 돌려준다.
///
/// 저장할 수 없는 경우: 항목이 없다 / 이름 없는 항목이 있다 / **확정되지 않은 구간이
/// 하나라도 있다**(오전·오후가 애매하거나, 끝이 시작보다 이르거나, 시각이 하나뿐).
/// 애매한 항목만 빼고 나머지를 저장하지도 않는다 — 화면에 보이는 것과 저장되는 것이
/// 달라지면 "확인하고 저장한다"가 깨진다.
OneLineSavePlan? buildSavePlan(
    List<OneLineDraft> drafts, List<OneLineItemLayout> layouts) {
  assert(drafts.length == layouts.length);
  if (drafts.isEmpty) return null;
  final todos = <PlannedTodo>[];
  for (int i = 0; i < drafts.length; i++) {
    final name = drafts[i].name.trim();
    if (name.isEmpty) return null;
    if (drafts[i].ranges.any((r) => r.chosen == null)) return null;
    todos.add(PlannedTodo(name, List.unmodifiable(layouts[i].blocks)));
  }
  return OneLineSavePlan(todos);
}
