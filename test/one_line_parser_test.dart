// 한 줄 입력 파서(#65) — 네트워크 없이 도는 테스트.
//
// 첫 묶음의 문장과 기대값은 지어낸 것이 아니다. 문장은 이슈 #65 제목과, 창업자가 외부
// 비서에게 말로 불러 준 표현(비서의 날짜별 메모에 적힌 것 — 2026-12-08·13·15·17)에서
// 가져왔고, 기대값은 그 말이 실제로 저장된 시간 기록(2026-12-13 ~ 12-16)이다.
// 레포가 공개라 회사 이름만 '근무'로 바꿨다.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:noting/utils/one_line_parser.dart';
import 'package:noting/utils/one_line_plan.dart';

/// "이름 → 확정된 구간들"로 줄여 본다. 확정 안 된 구간은 그 이유로 적는다.
Map<String, List<String>> _read(String input) => {
      for (final item in parseOneLine(input))
        item.name: [
          for (final r in item.ranges) r.resolved?.toString() ?? r.issue.name
        ],
    };

/// 겹침 정리까지 한 뒤 실제로 저장될 블록.
Map<String, List<String>> _blocks(String input) {
  final drafts = draftsFromParsed(parseOneLine(input));
  final layouts = layoutDrafts(drafts);
  return {
    for (int i = 0; i < drafts.length; i++)
      drafts[i].name: [for (final b in layouts[i].blocks) '$b'],
  };
}

ParsedRange _only(String input) => parseOneLine(input).single.ranges.single;

void main() {
  group('창업자의 실제 문장 → 실제로 저장된 기록', () {
    test('이슈 제목 문장 "8시~7시반 근무, 12~1시 헬스" — 추측 없이 확정된다', () {
      expect(_read('8시~7시반 근무, 12~1시 헬스'), {
        '근무': ['08:00~19:30'],
        '헬스': ['12:00~13:00'],
      });
    });

    test('12-14 기록: 헬스가 근무를 잘라 근무가 두 블록이 된다', () {
      expect(_blocks('8시~7시반 근무, 12~1시 헬스'), {
        '근무': ['08:00~12:00', '13:00~19:30'],
        '헬스': ['12:00~13:00'],
      });
    });

    test('12-15 기록: 근무 8~17, 헬스 12~13, 편집 21~22시', () {
      expect(_blocks('근무 8~17, 12~13 헬스, 21~22시 편집'), {
        '근무': ['08:00~12:00', '13:00~17:00'],
        '헬스': ['12:00~13:00'],
        '편집': ['21:00~22:00'],
      });
    });

    test('12-15에 실제로 한 말 "12~13 헬스, 17시 퇴근" — 출근 시각을 지어내지 않는다', () {
      // 비서는 이 말을 "출근 08:00로 가정"해서 근무 8~17로 기록했다. 규칙 파서는
      // 가정하지 않는다: 퇴근은 시각이 하나뿐인 항목으로 남고, 저장 계획이 만들어지지 않는다.
      final items = parseOneLine('12~13 헬스, 17시 퇴근');
      expect(items.map((i) => i.name), ['헬스', '퇴근']);
      expect(items[0].ranges.single.resolved.toString(), '12:00~13:00');
      expect(items[1].ranges.single.issue, OneLineRangeIssue.incomplete);
      expect(items[1].ranges.single.loneTime, 17 * 60);

      final drafts = draftsFromParsed(items);
      expect(buildSavePlan(drafts, layoutDrafts(drafts)), isNull);
    });

    test('12-16 기록: "근무 8~17, 회식 18~21:30" (이름이 앞에 오는 말투)', () {
      expect(_blocks('근무 8~17, 회식 18~21:30'), {
        '근무': ['08:00~17:00'],
        '회식': ['18:00~21:30'],
      });
    });

    test('12-14 새벽 기록: 분 단위 24시간 표기', () {
      expect(_read('02:50~05:55 Noting 플레이스토어 출시 준비'), {
        'Noting 플레이스토어 출시 준비': ['02:50~05:55'],
      });
    });

    test('12-13 기록: 붙임표 구간, 가운뎃점이 든 이름은 쪼개지 않는다', () {
      expect(_read('12:15-17:00 리만가설 공부·촬영·글쓰기'), {
        '리만가설 공부·촬영·글쓰기': ['12:15~17:00'],
      });
    });

    test('12-08 기록: "17:29~18:13 하체"', () {
      expect(_read('17:29~18:13 하체'), {
        '하체': ['17:29~18:13'],
      });
    });

    test('창업자의 줄임 표기 "7반"·"9반"(퇴근 19:30 / 21:30)', () {
      expect(_read('근무 8~7반'), {
        '근무': ['08:00~19:30'],
      });
      // "8~9반"은 사람 눈에는 21:30이지만 08:00~09:30도 말이 된다 — 고르지 않는다.
      final late = _only('근무 8~9반');
      expect(late.issue, OneLineRangeIssue.ambiguous);
      expect(late.candidates.map((c) => '$c'),
          ['08:00~09:30', '20:00~21:30', '08:00~21:30']);
    });

    test('"21~22시 릴스 제작"', () {
      expect(_read('21~22시 릴스 제작'), {
        '릴스 제작': ['21:00~22:00'],
      });
    });

    test('앞에 날짜를 붙여 말해도("12-16 근무 8~17") 날짜를 시각으로 읽지 않는다', () {
      final item = parseOneLine('12-16 근무 8~17').single;
      expect(item.ranges.single.resolved.toString(), '08:00~17:00');
      expect(item.name, '12-16 근무');
    });
  });

  group('오전/오후가 애매하면 고르지 않는다', () {
    test('"7~9 독서" — 아침·저녁·하루 종일 세 해석을 그대로 돌려준다', () {
      final range = _only('7~9 독서');
      expect(range.issue, OneLineRangeIssue.ambiguous);
      expect(range.resolved, isNull);
      expect(range.candidates.map((c) => '$c'),
          ['07:00~09:00', '19:00~21:00', '07:00~21:00']);
    });

    test('창업자가 실제로는 21~22시에 한 "9~10시 편집"도 숫자만으로는 애매하다', () {
      final range = _only('9~10시 편집');
      expect(range.issue, OneLineRangeIssue.ambiguous);
      expect(range.candidates.map((c) => '$c'), contains('21:00~22:00'));
    });

    test('애매한 구간이 하나라도 있으면 저장 계획이 만들어지지 않는다', () {
      final drafts =
          draftsFromParsed(parseOneLine('8시~7시반 근무, 12~1시 헬스, 7~9 독서'));
      expect(buildSavePlan(drafts, layoutDrafts(drafts)), isNull);

      // 사용자가 고른 뒤에야 계획이 생긴다.
      final reading = drafts[2].ranges.single;
      reading.chosen = reading.candidates[1];
      final plan = buildSavePlan(drafts, layoutDrafts(drafts))!;
      expect(plan.todos.map((t) => t.name), ['근무', '헬스', '독서']);
    });

    test('"3시~5시", "8:00~9:00"처럼 12시간 표기 두 개는 애매하다', () {
      expect(_only('3시~5시 회의').issue, OneLineRangeIssue.ambiguous);
      expect(_only('8:00~9:00 조깅').issue, OneLineRangeIssue.ambiguous);
    });

    test('한쪽이 정해 주면 애매하지 않다 — 같은 날 안에서 끝이 늦은 해석이 하나뿐', () {
      expect(_read('9~6 근무'), {
        '근무': ['09:00~18:00'],
      });
      expect(_read('10~2 미팅'), {
        '미팅': ['10:00~14:00'],
      });
      expect(_read('8~12 오전 근무'), {
        '오전 근무': ['08:00~12:00'],
      });
      expect(_read('9시~오후 6시 근무'), {
        '근무': ['09:00~18:00'],
      });
    });

    test('0을 채운 "08:00"은 24시간 표기로 읽는다', () {
      expect(_read('08:00~09:00 조깅'), {
        '조깅': ['08:00~09:00'],
      });
    });

    test('표시어(오전·오후·저녁·밤·새벽·am·pm)가 붙으면 그대로 따른다', () {
      expect(_read('오후 7~9시 독서'), {
        '독서': ['19:00~21:00'],
      });
      expect(_read('오전 9~11시 회의'), {
        '회의': ['09:00~11:00'],
      });
      expect(_read('저녁 7시~9시 독서'), {
        '독서': ['19:00~21:00'],
      });
      expect(_read('새벽 2시~5시 야간 근무'), {
        '야간 근무': ['02:00~05:00'],
      });
      expect(_read('3pm~5pm 회의'), {
        '회의': ['15:00~17:00'],
      });
      expect(_read('오전 9시 30분~오후 1시 수업'), {
        '수업': ['09:30~13:00'],
      });
    });

    test('앞의 표시어를 물려받으면 끝이 더 이른 경우에는 물려받지 않는다', () {
      expect(_read('오전 9~1시 근무'), {
        '근무': ['09:00~13:00'],
      });
    });

    test('표시어 없는 12시는 낮 12시, 자정은 그날의 끝(23:59)으로 닫는다', () {
      expect(_read('12~1시 점심'), {
        '점심': ['12:00~13:00'],
      });
      expect(_read('밤 10시~12시 게임'), {
        '게임': ['22:00~23:59'],
      });
      expect(_read('오후 11~12시 정리'), {
        '정리': ['23:00~23:59'],
      });
      expect(_read('22시~자정 영화'), {
        '영화': ['22:00~23:59'],
      });
      expect(_read('00:30~01:10 야식'), {
        '야식': ['00:30~01:10'],
      });
    });
  });

  group('저장할 수 없는 구간', () {
    test('자정을 넘기는 구간은 같은 날 해석이 없다', () {
      expect(_only('23~1시 게임').issue, OneLineRangeIssue.backwards);
      expect(_only('밤 11시~새벽 1시 게임').issue, OneLineRangeIssue.backwards);
      expect(_only('18:00~09:00 당직').issue, OneLineRangeIssue.backwards);
    });

    test('시각이 하나뿐이면 끝을 지어내지 않는다', () {
      final range = _only('오후 3시 미팅');
      expect(range.issue, OneLineRangeIssue.incomplete);
      expect(range.loneTime, 15 * 60);
      expect(range.candidates, isEmpty);
    });
  });

  group('이름과 구간 짝짓기', () {
    test('이름은 구간의 앞이든 뒤든 된다', () {
      expect(_read('근무 8~17'), _read('8~17 근무'));
    });

    test('쉼표 없이 이어 적어도 구간마다 항목이 된다', () {
      const expected = {
        '근무': ['08:00~17:00'],
        '헬스': ['12:00~13:00'],
      };
      expect(_read('8~17 근무 12~13 헬스'), expected);
      expect(_read('근무 8~17 헬스 12~13'), expected);
    });

    test('줄바꿈·세미콜론으로도 나뉜다', () {
      expect(_read('8~17 근무\n12~13 헬스; 21~22시 편집').keys, ['근무', '헬스', '편집']);
    });

    test('이름 없는 구간은 앞 항목에 붙는다', () {
      expect(_read('근무 8~12, 13~19:30'), {
        '근무': ['08:00~12:00', '13:00~19:30'],
      });
    });

    test('이름이 뒤에 올 때는 앞에서 기다리던 구간을 가져간다', () {
      expect(_read('8~12, 13~17 근무'), {
        '근무': ['08:00~12:00', '13:00~17:00'],
      });
    });

    test('같은 이름이 두 번 나오면 한 항목으로 합친다(처음 나온 자리)', () {
      expect(_read('근무 8~12, 헬스 12~13, 근무 13~17'), {
        '근무': ['08:00~12:00', '13:00~17:00'],
        '헬스': ['12:00~13:00'],
      });
    });

    test('"부터 ~ 까지"로 적어도 조사는 이름에 남지 않는다', () {
      expect(_read('8시부터 7시반까지 근무'), {
        '근무': ['08:00~19:30'],
      });
      expect(_read('12~1시에 헬스'), {
        '헬스': ['12:00~13:00'],
      });
    });

    test('끼니를 뜻하는 표시어만 있으면 그 말이 이름이 된다', () {
      expect(_read('점심 12~1시'), {
        '점심': ['12:00~13:00'],
      });
      expect(_read('점심 헬스 12~1시'), {
        '점심 헬스': ['12:00~13:00'],
      });
    });

    test('시각 없이 이름만 적은 항목은 시각 없는 할 일이다', () {
      expect(_read('8~17 근무, 장보기'), {
        '근무': ['08:00~17:00'],
        '장보기': <String>[],
      });
    });

    test('이름을 못 찾은 구간은 빈 이름으로 남는다(저장 계획이 안 만들어진다)', () {
      final drafts = draftsFromParsed(parseOneLine('8~17'));
      expect(drafts.single.name, '');
      expect(buildSavePlan(drafts, layoutDrafts(drafts)), isNull);
    });

    test('빈 문장은 빈 목록', () {
      expect(parseOneLine(''), isEmpty);
      expect(parseOneLine('  ,  \n '), isEmpty);
    });
  });

  group('시각이 아닌 숫자는 시각으로 읽지 않는다', () {
    for (final input in const [
      '2시간 공부',
      '수학 1~3단원',
      '스트레칭 10~20분',
      '1:1 미팅',
      '1,000원 송금',
      '3-4월 정산',
      '12-14·15 기록 8건',
      '코드리뷰 PR12~14',
      '버전 1.2~1.3 올리기',
      '25~30 세트',
    ]) {
      test('"$input"', () {
        final item = parseOneLine(input).single;
        expect(item.ranges, isEmpty, reason: '시각으로 읽혔다');
        expect(item.name, input);
      });
    }

    test('"7시 반복 학습"의 "반"은 30분이 아니다', () {
      final item = parseOneLine('7시 반복 학습').single;
      expect(item.name, '반복 학습');
      expect(item.ranges.single.loneTime, 7 * 60);
    });
  });

  group('기기 밖으로 나가지 않는다', () {
    // 문장을 푸는 코드가 네트워크·플러그인에 손을 뻗으면 여기서 걸린다.
    List<String> importsOf(String path) => File(path)
        .readAsLinesSync()
        .where((l) => l.startsWith('import ') || l.startsWith('export '))
        .toList();

    test('파서는 아무것도 import하지 않는다 (dart:core뿐)', () {
      expect(importsOf('lib/utils/one_line_parser.dart'), isEmpty);
    });

    test('겹침 정리·저장 계획은 파서만 import한다', () {
      expect(importsOf('lib/utils/one_line_plan.dart'),
          ["import 'one_line_parser.dart';"]);
    });
  });
}
