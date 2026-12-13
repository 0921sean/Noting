// 글꼴 파일에 어떤 글자가 들어 있는지 읽는다 (OpenType `cmap` 표).
//
// 왜 필요한가: 플래너 글꼴(Samanco)에 없는 글자는 기기에서는 Android의 대체 글꼴로,
// 이 도구에서는 맥의 대체 글꼴로 그려진다. 배치는 같아도 그 글자의 모양이 달라지므로,
// 그런 글자가 들어 있는 날에는 알려 준다. 엔진은 "이 글자를 어느 글꼴로 그렸는지"를
// 알려 주지 않아서 글꼴 파일을 직접 읽는다.

import 'dart:typed_data';

class FontCoverage {
  final List<_Range> _ranges;
  const FontCoverage._(this._ranges);

  bool has(int rune) {
    for (final r in _ranges) {
      if (rune >= r.start && rune <= r.end) return r.glyphFor(rune) != 0;
    }
    return false;
  }

  /// [text]에서 이 글꼴에 없는 글자(공백·제어문자 제외)를 처음 나온 순서로.
  List<String> missingIn(String text) {
    final seen = <int>{};
    final out = <String>[];
    for (final rune in text.runes) {
      if (rune <= 0x20 || rune == 0x7f || rune == 0xa0) continue;
      // 글자 모양을 고르는 표시(이모지 변형 선택자, 결합용 ZWJ)는 그려지는 글자가 아니다.
      if (rune == 0x200d || (rune >= 0xfe00 && rune <= 0xfe0f)) continue;
      if (!seen.add(rune)) continue;
      if (!has(rune)) out.add(String.fromCharCode(rune));
    }
    return out;
  }

  /// 읽을 수 없는 파일(빈 파일, 모르는 형식)이면 null.
  static FontCoverage? tryParse(Uint8List bytes) {
    try {
      return _parse(ByteData.sublistView(bytes));
    } on RangeError {
      return null;
    }
  }

  static FontCoverage? _parse(ByteData d) {
    if (d.lengthInBytes < 12) return null;
    final numTables = d.getUint16(4);
    int? cmap;
    for (var i = 0; i < numTables; i++) {
      final rec = 12 + i * 16;
      if (d.getUint32(rec) == 0x636d6170) cmap = d.getUint32(rec + 8); // 'cmap'
    }
    if (cmap == null) return null;

    // 유니코드 전체(형식 12)를 먼저, 없으면 기본 다국어 평면(형식 4).
    int? format12, format4;
    final numSub = d.getUint16(cmap + 2);
    for (var i = 0; i < numSub; i++) {
      final sub = cmap + d.getUint32(cmap + 4 + i * 8 + 4);
      final format = d.getUint16(sub);
      if (format == 12) format12 ??= sub;
      if (format == 4) format4 ??= sub;
    }
    final ranges = format12 != null
        ? _readFormat12(d, format12)
        : format4 != null
            ? _readFormat4(d, format4)
            : null;
    if (ranges == null) return null;
    // 글리프 번호는 물어볼 때 읽는다. 파일이 잘려 있으면 그때 가서 터지므로, 범위마다
    // 양 끝 글자를 지금 한 번씩 읽어 본다(읽는 위치는 글자 번호를 따라 커진다).
    for (final r in ranges) {
      r.glyphFor(r.start);
      r.glyphFor(r.end);
    }
    return FontCoverage._(ranges);
  }

  static List<_Range> _readFormat12(ByteData d, int at) {
    final groups = d.getUint32(at + 12);
    return [
      for (var i = 0; i < groups; i++)
        _Range(
          d.getUint32(at + 16 + i * 12),
          d.getUint32(at + 16 + i * 12 + 4),
          (rune, start) => d.getUint32(at + 16 + i * 12 + 8) + (rune - start),
        ),
    ];
  }

  static List<_Range> _readFormat4(ByteData d, int at) {
    final segCount = d.getUint16(at + 6) ~/ 2;
    final ends = at + 14;
    final starts = ends + segCount * 2 + 2;
    final deltas = starts + segCount * 2;
    final offsets = deltas + segCount * 2;
    return [
      for (var i = 0; i < segCount; i++)
        _Range(d.getUint16(starts + i * 2), d.getUint16(ends + i * 2),
            (rune, start) {
          final delta = d.getUint16(deltas + i * 2);
          final offsetAt = offsets + i * 2;
          final offset = d.getUint16(offsetAt);
          if (offset == 0) return (rune + delta) & 0xffff;
          final glyph = d.getUint16(offsetAt + offset + (rune - start) * 2);
          return glyph == 0 ? 0 : (glyph + delta) & 0xffff;
        }),
    ];
  }
}

class _Range {
  final int start, end;
  final int Function(int rune, int start) _glyph;
  const _Range(this.start, this.end, this._glyph);
  int glyphFor(int rune) => _glyph(rune, start);
}
