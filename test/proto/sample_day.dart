// 시안용 예시 하루 — 타겟 A(회사 + 퇴근 후 자기계발)의 평일.
// 창업자 기록의 실제 비율을 따랐다: 근무 9~10시간, 퇴근 후 2시간 남짓, 하루 이름 3개 안팎
// (docs/research/2026-12-12_founder_data.md). 이름은 지어낸 것이다.

import 'package:noting/models/time_record.dart';
import 'package:noting/models/todo.dart';

final sampleDate = DateTime(2026, 12, 11); // 금요일

Todo _t(int id, String text, {bool done = true}) => Todo(
      id: id,
      text: text,
      date: '2026-12-11',
      done: done,
      createdAt: DateTime(2026, 12, 11, 8),
      orderIndex: id,
    );

final sampleTodos = <Todo>[
  _t(1, '회사 근무'),
  _t(2, '헬스'),
  _t(3, '사이드 프로젝트'),
  _t(4, '독서 20분'),
  _t(5, '영어 회화', done: false),
];

final sampleRecords = <int, List<TimeRecord>>{
  1: const [
    TimeRecord(id: 1, todoId: 1, startTime: '09:00', endTime: '12:10'),
    TimeRecord(id: 2, todoId: 1, startTime: '13:10', endTime: '18:50'),
  ],
  2: const [TimeRecord(id: 3, todoId: 2, startTime: '19:40', endTime: '20:50')],
  3: const [TimeRecord(id: 4, todoId: 3, startTime: '21:20', endTime: '22:40')],
  4: const [TimeRecord(id: 5, todoId: 4, startTime: '23:00', endTime: '23:20')],
};

/// 범주 합계(분). 시안 B의 요약 띠에 쓴다.
int minutesOf(int todoId) => (sampleRecords[todoId] ?? const [])
    .map((r) => (r.endMinutes ?? r.startMinutes) - r.startMinutes)
    .fold(0, (a, b) => a + b);
