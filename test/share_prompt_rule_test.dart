// 하루 끝 "오늘 한 장" 카드(#99) — 띄울지 정하는 규칙의 경계값.
//
// 규칙은 lib/utils/share_prompt.dart의 순수 함수다. 화면도 서버도 없이, 조건 다섯을 하나씩
// 경계 바로 안쪽 · 바로 바깥쪽에서 짚어 본다:
//   ① 기기 로컬 21시 이후          ② 그날 기록 합계 120분 이상
//   ③ 그날 플래너 공유 성공 없음   ④ 그날 카드를 닫은 적 없음
//   ⑤ 그날 기록이 직전 7개 기록일 중앙값의 절반 미만이면 안 띄운다
//
// ⚠️ 기대값(21 · 120 · 7 · 28 · 절반)은 lib/의 상수를 가져다 쓰지 않고 여기에 따로 적는다.
//    가져다 쓰면 상수를 틀리게 바꿔도 테스트가 같이 따라가서 아무것도 잡지 못한다.
//    (숫자는 전부 처음 값이다 — 일부러 바꿀 때는 이슈 #99의 조건과 이 파일을 같이 고친다.)
//
// 값을 모으는 쪽(기기 저장소 · 서버 · 계측)과 화면은 share_prompt_test.dart가 본다.

import 'package:flutter_test/flutter_test.dart';
import 'package:noting/models/time_record.dart';
import 'package:noting/utils/share_prompt.dart';

/// 조건을 전부 지나는 밤 — 22:10, 기록 3시간, 공유 · 닫기 없음, 평소도 3시간.
/// 테스트마다 한 값만 바꿔서 그 조건만 본다.
SharePromptVerdict verdict({
  DateTime? now,
  int minutes = 180,
  List<int> previous = const [180, 180, 180, 180, 180, 180, 180],
  bool shared = false,
  bool closed = false,
}) =>
    sharePromptVerdict(
      now: now ?? DateTime(2026, 12, 26, 22, 10),
      recordedMinutesToday: minutes,
      previousRecordDayMinutes: previous,
      sharedToday: shared,
      closedToday: closed,
    );

DateTime at(int hour, int minute) => DateTime(2026, 12, 26, hour, minute);

TimeRecord rec(String start, String? end, {int todoId = 1}) =>
    TimeRecord(todoId: todoId, startTime: start, endTime: end);

void main() {
  test('다섯 조건을 다 지나면 띄운다', () {
    expect(verdict(), SharePromptVerdict.show);
  });

  group('① 기기 로컬 21시 이후', () {
    test('20:59는 아직이고 21:00부터 띄운다', () {
      expect(verdict(now: at(20, 59)), SharePromptVerdict.tooEarly);
      expect(verdict(now: at(21, 0)), SharePromptVerdict.show);
      expect(verdict(now: at(21, 1)), SharePromptVerdict.show);
    });

    test('자정 직전까지 띄우고, 자정이 지나면 새 날이라 띄우지 않는다', () {
      expect(verdict(now: at(23, 59)), SharePromptVerdict.show);
      expect(verdict(now: DateTime(2026, 12, 27, 0, 0)),
          SharePromptVerdict.tooEarly);
      expect(verdict(now: DateTime(2026, 12, 27, 0, 30)),
          SharePromptVerdict.tooEarly);
    });

    test('낮 · 아침 · 새벽에는 띄우지 않는다', () {
      for (final hour in [1, 5, 8, 12, 15, 18, 20]) {
        expect(verdict(now: at(hour, 30)), SharePromptVerdict.tooEarly,
            reason: '$hour시');
      }
      for (final hour in [21, 22, 23]) {
        expect(verdict(now: at(hour, 30)), SharePromptVerdict.show,
            reason: '$hour시');
      }
    });
  });

  group('② 그날 기록 합계 120분 이상', () {
    // 평소가 없는 사람으로 본다 — ⑤가 끼어들지 않게.
    SharePromptVerdict fresh(int minutes) =>
        verdict(minutes: minutes, previous: const []);

    test('119분은 모자라고 120분부터 띄운다', () {
      expect(fresh(119), SharePromptVerdict.tooLittle);
      expect(fresh(120), SharePromptVerdict.show);
      expect(fresh(121), SharePromptVerdict.show);
    });

    test('기록이 없는 날 · 조금뿐인 날에는 띄우지 않는다', () {
      expect(fresh(0), SharePromptVerdict.tooLittle);
      expect(fresh(1), SharePromptVerdict.tooLittle);
      expect(fresh(60), SharePromptVerdict.tooLittle);
    });
  });

  group('③ ④ 그날 이미 공유했거나 닫았으면', () {
    test('공유한 날에는 띄우지 않는다', () {
      expect(verdict(shared: true), SharePromptVerdict.alreadyShared);
    });

    test('닫은 날에는 띄우지 않는다', () {
      expect(verdict(closed: true), SharePromptVerdict.closedToday);
    });
  });

  group('⑤ 그날 기록이 직전 기록일 중앙값의 절반 미만이면', () {
    test('중앙값 400분 — 199분은 안 띄우고, 꼭 절반인 200분부터 띄운다', () {
      const usual = [400, 400, 400, 400, 400, 400, 400];
      expect(verdict(minutes: 199, previous: usual),
          SharePromptVerdict.belowUsual);
      expect(verdict(minutes: 200, previous: usual), SharePromptVerdict.show);
      expect(verdict(minutes: 201, previous: usual), SharePromptVerdict.show);
    });

    test('평균이 아니라 중앙값이다 — 유난히 긴 하루 하나가 기준을 끌어올리지 않는다', () {
      // 중앙값 300(절반 150), 평균은 약 514(절반 257).
      const usual = [300, 300, 300, 300, 300, 300, 1800];
      expect(verdict(minutes: 150, previous: usual), SharePromptVerdict.show);
      expect(verdict(minutes: 149, previous: usual),
          SharePromptVerdict.belowUsual);
    });

    test('적은 순서로 놓여 있지 않아도 가운데 값을 찾는다', () {
      // 정렬하면 100 200 300 [400] 500 600 700.
      const usual = [700, 100, 400, 600, 200, 500, 300];
      expect(verdict(minutes: 199, previous: usual),
          SharePromptVerdict.belowUsual);
      expect(verdict(minutes: 200, previous: usual), SharePromptVerdict.show);
    });

    test('짝수 개면 가운데 둘의 평균이 중앙값이다', () {
      // 300 · 500 → 400, 절반은 200.
      expect(isBelowHalfOfMedian(199, const [300, 500]), isTrue);
      expect(isBelowHalfOfMedian(200, const [300, 500]), isFalse);
      // 가운데가 300 · 500인 여섯 날.
      expect(isBelowHalfOfMedian(199, const [900, 300, 120, 500, 150, 800]),
          isTrue);
      expect(isBelowHalfOfMedian(200, const [900, 300, 120, 500, 150, 800]),
          isFalse);
    });

    test('중앙값이 .5로 끝나도 경계가 반올림되지 않는다', () {
      // 301 · 500 → 400.5, 절반은 200.25 — 200은 미만, 201은 아니다.
      expect(isBelowHalfOfMedian(200, const [301, 500]), isTrue);
      expect(isBelowHalfOfMedian(201, const [301, 500]), isFalse);
      // 홀수 값 하나 — 중앙값 401, 절반은 200.5.
      expect(isBelowHalfOfMedian(200, const [401]), isTrue);
      expect(isBelowHalfOfMedian(201, const [401]), isFalse);
    });

    test('직전 기록일이 하나뿐이어도 그 하루와 견준다', () {
      expect(verdict(minutes: 299, previous: const [600]),
          SharePromptVerdict.belowUsual);
      expect(verdict(minutes: 300, previous: const [600]),
          SharePromptVerdict.show);
    });

    test('견줄 직전 기록일이 없으면(처음 쓰는 사람) 이 조건에 걸리지 않는다', () {
      expect(isBelowHalfOfMedian(0, const []), isFalse);
      expect(verdict(minutes: 120, previous: const []), SharePromptVerdict.show);
    });

    test('120분을 넘겨도 평소의 절반이 안 되면 띄우지 않는다 — ②와 따로 건다', () {
      const usual = [600, 600, 600, 600, 600, 600, 600];
      expect(verdict(minutes: 120, previous: usual),
          SharePromptVerdict.belowUsual);
      expect(verdict(minutes: 299, previous: usual),
          SharePromptVerdict.belowUsual);
      expect(verdict(minutes: 300, previous: usual), SharePromptVerdict.show);
    });

    test('평소가 짧은 사람도 120분은 넘어야 한다 — ⑤를 지났다고 ②가 풀리지 않는다', () {
      const usual = [60, 60, 60, 60, 60, 60, 60];
      expect(verdict(minutes: 119, previous: usual),
          SharePromptVerdict.tooLittle);
      expect(verdict(minutes: 120, previous: usual), SharePromptVerdict.show);
    });
  });

  group('조건 하나만 어긋나도 띄우지 않는다', () {
    test('나머지 넷을 다 지나도 하나에 걸리면 show가 아니다', () {
      final blocked = [
        verdict(now: at(20, 59)),
        verdict(minutes: 119, previous: const []),
        verdict(shared: true),
        verdict(closed: true),
        verdict(minutes: 180, previous: const [400, 400, 400]),
      ];
      expect(blocked, [
        SharePromptVerdict.tooEarly,
        SharePromptVerdict.tooLittle,
        SharePromptVerdict.alreadyShared,
        SharePromptVerdict.closedToday,
        SharePromptVerdict.belowUsual,
      ]);
    });

    test('아는 값이 늘면 막히는 쪽으로만 바뀐다 — 싼 값만으로 먼저 걸러도 놓치는 카드가 없다', () {
      // share_prompt_service는 시각 · 기록만으로 먼저 묻고, show가 아니면 기기 저장소와 서버를
      // 읽지 않는다. 그 지름길이 맞으려면: 다 알고 물어 show인 경우는 덜 알고 물어도 show여야 한다.
      var shows = 0;
      for (final hour in [20, 21, 23]) {
        for (final minutes in [0, 119, 120, 180, 400]) {
          for (final previous in [
            const <int>[],
            const [100],
            const [400, 400, 400],
            const [900, 900, 900, 900, 900, 900, 900],
          ]) {
            for (final shared in [false, true]) {
              for (final closed in [false, true]) {
                final full = verdict(
                    now: at(hour, 0),
                    minutes: minutes,
                    previous: previous,
                    shared: shared,
                    closed: closed);
                if (full != SharePromptVerdict.show) continue;
                shows++;
                final reason = '$hour시 $minutes분 $previous';
                expect(
                    verdict(
                        now: at(hour, 0), minutes: minutes, previous: const []),
                    SharePromptVerdict.show,
                    reason: '시각 · 기록만으로: $reason');
                expect(
                    verdict(
                        now: at(hour, 0),
                        minutes: minutes,
                        previous: const [],
                        shared: shared,
                        closed: closed),
                    SharePromptVerdict.show,
                    reason: '기기에 적은 것까지: $reason');
              }
            }
          }
        }
      }
      expect(shows, greaterThan(0), reason: '띄우는 경우가 하나도 없으면 위 대조가 헛돈다');
    });
  });

  group('그날 기록 합계 — recordedMinutesOfDay', () {
    test('끝난 기록의 길이를 더한다', () {
      expect(
        recordedMinutesOfDay([
          rec('09:00', '12:10'), // 190
          rec('13:10', '18:50'), // 340
          rec('19:40', '20:50', todoId: 2), // 70
        ]),
        600,
      );
      expect(recordedMinutesOfDay(const []), 0);
    });

    test('돌고 있는 타이머(끝 시각 없음)는 세지 않는다', () {
      expect(recordedMinutesOfDay([rec('09:00', '11:00'), rec('20:00', null)]),
          120);
      expect(recordedMinutesOfDay([rec('09:00', null)]), 0);
    });

    test('끝이 시작보다 늦지 않은 기록은 세지 않는다 — 플래너가 그리지 않는 기록이다', () {
      expect(recordedMinutesOfDay([rec('10:00', '10:00')]), 0);
      expect(recordedMinutesOfDay([rec('23:00', '01:30')]), 0,
          reason: '자정을 넘긴 기록은 저장할 때 잘려 있어야 한다 — 24시간을 더해 세지 않는다');
      expect(recordedMinutesOfDay([rec('09:00', '10:00'), rec('12:00', '11:00')]),
          60);
    });

    test('자정에서 잘린 기록은 23:59까지로 센다', () {
      expect(recordedMinutesOfDay([rec('23:00', '23:59')]), 59);
      expect(recordedMinutesOfDay([rec('00:00', '01:30')]), 90);
    });

    test('겹치는 기록은 각자 센다', () {
      expect(
          recordedMinutesOfDay(
              [rec('09:00', '11:00'), rec('10:00', '11:00', todoId: 2)]),
          180);
    });

    test('읽을 수 없는 시각은 건너뛴다 — 던지지 않는다', () {
      expect(
        recordedMinutesOfDay([
          rec('', '10:00'),
          rec('09:00', ''),
          rec('9시', '10:00'),
          rec('25:00', '26:00'),
          rec('09:00', '09:61'),
          rec('09:00', '10:30'), // 읽히는 것은 이것뿐
        ]),
        90,
      );
    });

    test('날짜별로 더한다', () {
      expect(
        dailyRecordedMinutes({
          '2026-12-24': [rec('09:00', '10:00'), rec('13:00', '15:30')],
          '2026-12-25': [rec('20:00', null)],
        }),
        {'2026-12-24': 210, '2026-12-25': 0},
      );
    });
  });

  group('직전 기록일 — recentRecordDayMinutes', () {
    test('오늘 전의 기록일 가운데 가까운 7개만, 가까운 날부터', () {
      final byDay = {
        '2026-12-15': 990, // 9번째로 가까운 날 — 안 쓴다
        '2026-12-16': 980, // 8번째 — 안 쓴다
        '2026-12-17': 170,
        '2026-12-18': 180,
        '2026-12-19': 190,
        '2026-12-21': 210,
        '2026-12-22': 220,
        '2026-12-24': 240,
        '2026-12-25': 250,
      };
      expect(recentRecordDayMinutes(byDay, beforeDay: '2026-12-26'),
          [250, 240, 220, 210, 190, 180, 170]);
    });

    test('오늘과 그 뒤의 날은 넣지 않는다', () {
      final byDay = {
        '2026-12-25': 250,
        '2026-12-26': 999, // 오늘
        '2026-12-27': 888, // 내일(미리 넣은 기록)
      };
      expect(recentRecordDayMinutes(byDay, beforeDay: '2026-12-26'), [250]);
    });

    test('기록이 0분인 날은 기록일이 아니다 — 건너뛰고 더 앞의 날을 쓴다', () {
      final byDay = {
        '2026-12-22': 220,
        '2026-12-23': 0,
        '2026-12-24': 0,
        '2026-12-25': 250,
      };
      expect(recentRecordDayMinutes(byDay, beforeDay: '2026-12-26'), [250, 220]);
    });

    test('기록일이 7개가 안 되면 있는 만큼, 하나도 없으면 빈 목록', () {
      expect(
          recentRecordDayMinutes({'2026-12-20': 200, '2026-12-25': 250},
              beforeDay: '2026-12-26'),
          [250, 200]);
      expect(recentRecordDayMinutes(const {}, beforeDay: '2026-12-26'), isEmpty);
    });

    test('달 · 해가 바뀌는 자리에서도 날짜 순서가 맞다', () {
      final byDay = {
        '2026-11-30': 30,
        '2026-12-01': 1,
        '2026-12-31': 31,
        '2027-01-01': 101,
      };
      expect(recentRecordDayMinutes(byDay, beforeDay: '2027-01-02'),
          [101, 31, 1, 30]);
    });
  });

  group('날짜', () {
    test("날짜 키는 할 일의 date와 같은 'YYYY-MM-DD'", () {
      expect(dayKeyOf(DateTime(2026, 12, 26, 22, 10)), '2026-12-26');
      expect(dayKeyOf(DateTime(2027, 1, 5)), '2027-01-05');
    });

    test('직전 기록일은 오늘의 28일 전부터 읽는다', () {
      expect(lookbackStartKey(DateTime(2026, 12, 26, 22, 10)), '2026-11-28');
      expect(lookbackStartKey(DateTime(2027, 1, 10)), '2026-12-13');
      expect(lookbackStartKey(DateTime(2027, 3, 1, 23, 59)), '2027-02-01');
    });
  });
}
