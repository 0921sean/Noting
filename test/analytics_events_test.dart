// 계측 메우기(#60)의 화면 밖 부분 — 무엇이 어떤 이름·속성으로 나가는지.
//
// 채점표(docs/PRODUCT_DIRECTION.md 6.1절)가 PostHog라, 이벤트 이름이나 속성 이름이 조용히
// 바뀌면 그날부터 숫자가 끊긴다. 여기 적힌 문자열이 PostHog에서 보는 이름 그대로다.
//
// todo_screen.dart가 이 함수들을 "언제" 부르는지는 여기서 못 본다 — TodoScreen은 Supabase
// 없이는 뜨지 않는다. 플래너 쪽 연결은 planner_share_tracking_test.dart가 본다.

import 'package:flutter_test/flutter_test.dart';
import 'package:noting/services/analytics_service.dart';
import 'package:noting/utils/recorded_minutes.dart';
import 'package:share_plus/share_plus.dart';

void main() {
  group('recordedMinutes — 시간 기록 한 건의 길이', () {
    test('같은 날 안에서는 끝 - 시작', () {
      expect(recordedMinutes('09:00', '10:30'), 90);
      expect(recordedMinutes('00:00', '23:59'), 1439);
      expect(recordedMinutes('13:10', '13:11'), 1);
    });

    test('같은 분에 시작하고 멈추면 0 — 음수나 24시간이 아니다', () {
      expect(recordedMinutes('09:00', '09:00'), 0);
      expect(recordedMinutes('00:00', '00:00'), 0);
    });

    test('끝이 시작보다 이르면 자정을 넘긴 길이', () {
      // 타이머 23:00 시작 → 01:30 정지. DB에는 23:00~23:59 / 00:00~01:30 두 줄로 나뉘지만
      // 이벤트의 분은 실제로 흐른 150분이다.
      expect(recordedMinutes('23:00', '01:30'), 150);
      expect(recordedMinutes('23:59', '00:01'), 2);
      expect(recordedMinutes('12:00', '11:59'), 1439);
    });

    test('자정에 멈춰 23:59로 닫힌 기록은 저장된 길이 그대로', () {
      expect(recordedMinutes('23:10', '23:59'), 49);
    });

    test('읽을 수 없는 시각이면 null — 0으로 뭉개지 않는다', () {
      // _stopTimer는 화면 목록에서 기록을 못 찾으면 시작 시각을 ''로 넘긴다.
      expect(recordedMinutes('', '10:00'), isNull);
      expect(recordedMinutes(null, '10:00'), isNull);
      expect(recordedMinutes('09:00', null), isNull);
      expect(recordedMinutes('9', '10:00'), isNull);
      expect(recordedMinutes('ab:cd', '10:00'), isNull);
      expect(recordedMinutes('09:00', '24:00'), isNull);
      expect(recordedMinutes('09:60', '10:00'), isNull);
      expect(recordedMinutes('-1:00', '10:00'), isNull);
      expect(recordedMinutes('09:00:00', '10:00'), isNull);
    });
  });

  group('AnalyticsService — 나가는 이벤트', () {
    // [이벤트 이름, 속성] 쌍. (레코드로 두면 Map이 동일성 비교라 expect가 값을 못 견준다.)
    final sent = <List<Object>>[];

    setUp(() {
      sent.clear();
      AnalyticsService.debugSink = (event, props) => sent.add([event, props]);
    });
    tearDown(() => AnalyticsService.debugSink = null);

    test('time_recorded — 타이머 정지', () async {
      await AnalyticsService.timeRecorded(
          source: TimeRecordSource.timer, minutes: 90);
      expect(sent, [
        ['time_recorded', {'source': 'timer', 'minutes': 90}],
      ]);
    });

    test('time_recorded — 직접 입력', () async {
      await AnalyticsService.timeRecorded(
          source: TimeRecordSource.manual, minutes: 25);
      expect(sent, [
        ['time_recorded', {'source': 'manual', 'minutes': 25}],
      ]);
    });

    test('time_recorded — 0분도 0으로 나간다(빠지지 않는다)', () async {
      await AnalyticsService.timeRecorded(
          source: TimeRecordSource.timer, minutes: 0);
      expect(sent.single, [
        'time_recorded',
        {'source': 'timer', 'minutes': 0},
      ]);
    });

    test('time_recorded — 길이를 모르면 minutes 없이 보낸다(기록한 날은 세야 하므로)',
        () async {
      await AnalyticsService.timeRecorded(source: TimeRecordSource.timer);
      expect(sent, [
        ['time_recorded', {'source': 'timer'}],
      ]);
    });

    test('source 값은 timer / manual 둘뿐이다', () {
      // PostHog에서 이 문자열로 거른다. enum 이름을 바꾸면 여기서 걸린다.
      expect(TimeRecordSource.values.map((s) => s.name), ['timer', 'manual']);
    });

    test('공유 결과 → 이벤트 이름: 성공일 때만 planner_shared', () {
      expect(AnalyticsService.plannerShareEvent(ShareResultStatus.success),
          'planner_shared');
      expect(AnalyticsService.plannerShareEvent(ShareResultStatus.dismissed),
          'planner_share_dismissed');
      expect(AnalyticsService.plannerShareEvent(ShareResultStatus.unavailable),
          'planner_share_unknown');
      // share_plus가 결과 종류를 늘려도 성공 아닌 것이 planner_shared로 새지 않는지.
      for (final status in ShareResultStatus.values) {
        if (status == ShareResultStatus.success) continue;
        expect(AnalyticsService.plannerShareEvent(status),
            isNot('planner_shared'),
            reason: '$status');
      }
    });

    test('plannerShareResult는 결과마다 이벤트 하나를 format · entry 두 속성만 달아 보낸다 (#95 · #99)',
        () async {
      const button = PlannerShareEntry.plannerButton;
      for (final format in PlannerShareFormat.values) {
        await AnalyticsService.plannerShareResult(ShareResultStatus.success,
            format: format, entry: button);
        await AnalyticsService.plannerShareResult(ShareResultStatus.dismissed,
            format: format, entry: button);
        await AnalyticsService.plannerShareResult(
            ShareResultStatus.unavailable,
            format: format, entry: button);
      }
      expect(sent, [
        ['planner_shared', {'format': 'original', 'entry': 'planner_button'}],
        ['planner_share_dismissed', {'format': 'original', 'entry': 'planner_button'}],
        ['planner_share_unknown', {'format': 'original', 'entry': 'planner_button'}],
        ['planner_shared', {'format': 'story', 'entry': 'planner_button'}],
        ['planner_share_dismissed', {'format': 'story', 'entry': 'planner_button'}],
        ['planner_share_unknown', {'format': 'story', 'entry': 'planner_button'}],
      ]);
    });

    test('format 값은 original / story 둘뿐이다', () {
      // PostHog에서 이 문자열로 거른다. 값을 바꾸거나 늘리면 여기서 걸린다.
      expect(PlannerShareFormat.values.map((f) => f.wire), ['original', 'story']);
    });

    test('entry는 넘겨준 값이 그대로 실린다 — 카드에서 온 공유는 end_of_day_card (#99)', () async {
      await AnalyticsService.plannerShareResult(ShareResultStatus.success,
          format: PlannerShareFormat.story,
          entry: PlannerShareEntry.endOfDayCard);
      await AnalyticsService.plannerShareResult(ShareResultStatus.dismissed,
          format: PlannerShareFormat.original,
          entry: PlannerShareEntry.endOfDayCard);
      expect(sent, [
        ['planner_shared', {'format': 'story', 'entry': 'end_of_day_card'}],
        ['planner_share_dismissed', {'format': 'original', 'entry': 'end_of_day_card'}],
      ]);
    });

    test('entry 값은 planner_button / end_of_day_card 둘뿐이다 (#99)', () {
      expect(PlannerShareEntry.values.map((e) => e.wire),
          ['planner_button', 'end_of_day_card']);
    });

    test('하루 끝 카드 3종 — 이름은 share_prompt_*, 속성은 trigger · local_hour · recorded_minutes 셋 (#99)',
        () async {
      for (final action in SharePromptAction.values) {
        await AnalyticsService.sharePrompt(action,
            trigger: SharePromptTrigger.timerStop,
            localHour: 21,
            recordedMinutes: 120);
      }
      await AnalyticsService.sharePrompt(SharePromptAction.shown,
          trigger: SharePromptTrigger.eveningOpen,
          localHour: 23,
          recordedMinutes: 615);
      const first = {
        'trigger': 'timer_stop',
        'local_hour': 21,
        'recorded_minutes': 120,
      };
      expect(sent, [
        ['share_prompt_shown', first],
        ['share_prompt_tapped', first],
        ['share_prompt_dismissed', first],
        [
          'share_prompt_shown',
          {'trigger': 'evening_open', 'local_hour': 23, 'recorded_minutes': 615},
        ],
      ]);
    });

    test('trigger 값은 timer_stop / evening_open 둘뿐이다 (#99)', () {
      expect(SharePromptTrigger.values.map((t) => t.wire),
          ['timer_stop', 'evening_open']);
    });

    test('가로채는 구멍을 비우면 아무것도 받지 않는다', () async {
      AnalyticsService.debugSink = null;
      // PostHog 키가 없으면(CI) 전송도 꺼져 있어 조용히 끝난다. 키가 있는 로컬에서도
      // initialize()를 부르지 않았으니 보낼 대상(distinct_id)이 없어 나가지 않는다.
      await AnalyticsService.timeRecorded(
          source: TimeRecordSource.timer, minutes: 1);
      expect(sent, isEmpty);
    });
  });
}
