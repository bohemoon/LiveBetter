import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:livebetter/data/backup/backup_codec.dart';
import 'package:livebetter/data/db/database.dart';
import 'package:livebetter/data/models/models.dart';
import 'package:livebetter/domain/workout/workout_rules.dart';

void main() {
  group('训练安排规则', () {
    test('周掩码与星期集合互转', () {
      expect(weekdayMask({1, 3, 5}), 1 + 4 + 16);
      expect(weekdaySet(1 + 4 + 16), {1, 3, 5});
      expect(weekdaySet(0), isEmpty);
      expect(weekdayMask({0, 8}), 0);
    });

    test('自由记录不参与全局每日完成率', () {
      const participation = WorkoutParticipation(
        habitId: 'fitness',
        enabledAt: '2026-11-01',
        versions: [
          WorkoutScheduleVersion(
            mode: WorkoutScheduleMode.free,
            weekdays: {},
            effectiveFrom: '2026-11-01',
          ),
        ],
        restDates: {},
      );
      expect(participation.participatesOn('2026-11-26'), false);
      expect(participation.isFreeMode, true);
      expect(
        planStateOn(participation, '2026-11-26'),
        WorkoutPlanState.none,
      );
    });

    test('按星期只在计划日参与，休息日与启用日前不参与', () {
      final participation = WorkoutParticipation(
        habitId: 'fitness',
        enabledAt: '2026-11-02',
        versions: [
          WorkoutScheduleVersion(
            mode: WorkoutScheduleMode.weekdays,
            weekdays: {1, 3, 5},
            effectiveFrom: '2026-11-02',
          ),
        ],
        restDates: {'2026-11-04'},
      );
      // 2026-11-02 周一、04 周三（临时休息）、06 周五。
      expect(participation.participatesOn('2026-11-02'), true);
      expect(participation.participatesOn('2026-11-04'), false);
      expect(participation.participatesOn('2026-11-03'), false);
      expect(participation.participatesOn('2026-11-06'), true);
      expect(participation.participatesOn('2026-10-30'), false);
      expect(
        planStateOn(participation, '2026-11-04'),
        WorkoutPlanState.rest,
      );
    });

    test('新安排从生效日期开始解释历史', () {
      final participation = WorkoutParticipation(
        habitId: 'fitness',
        enabledAt: '2026-11-01',
        versions: [
          WorkoutScheduleVersion(
            mode: WorkoutScheduleMode.free,
            weekdays: {},
            effectiveFrom: '2026-11-01',
          ),
          WorkoutScheduleVersion(
            mode: WorkoutScheduleMode.weekdays,
            weekdays: {2},
            effectiveFrom: '2026-11-24',
          ),
        ],
        restDates: {},
      );
      expect(participation.participatesOn('2026-11-23'), false);
      // 2026-11-24 周二。
      expect(participation.participatesOn('2026-11-24'), true);
      expect(participation.participatesOn('2026-11-25'), false);
    });

    test('本周训练天数按周一起算且只算已完成', () {
      final sessions = [
        _session(id: 'a', date: '2026-11-23', status: 'done'),
        _session(id: 'b', date: '2026-11-23', status: 'done'),
        _session(id: 'c', date: '2026-11-25', status: 'done'),
        _session(id: 'd', date: '2026-11-26', status: 'draft'),
      ];
      expect(trainingDaysInWeek(sessions, '2026-11-26'), 2);
    });

    test('组文案不补 0，并按记录方式组合', () {
      final weight = _exercise(mode: 'weight');
      expect(
        workoutSetLabel(
          weight,
          _set(weight: 60, reps: 8, completed: 1),
        ),
        '60kg · 8 次',
      );
      expect(
        workoutSetLabel(
          weight,
          _set(weight: 60, reps: 8, completed: 0),
          onlyCompleted: true,
        ),
        '',
      );
      final cardio = _exercise(mode: 'cardio');
      expect(
        workoutSetLabel(
          cardio,
          _set(durationSeconds: 1800, distanceMeters: 5000, completed: 1),
        ),
        '30:00 · 5 km',
      );
      expect(formatWorkoutDuration(3720), '1小时2分');
    });
  });

  group('健身数据备份', () {
    test('完整保留绑定、场次与模板', () {
      final habit = _habit(id: 'fitness', name: '薄肌打造');
      final workout = WorkoutBackup(
        binding: {'habitId': 'fitness', 'enabledAt': '2026-11-20'},
        schedules: [
          {
            'habitId': 'fitness',
            'mode': 'weekdays',
            'weekdays': 5,
            'effectiveFrom': '2026-11-20',
            'createdAt': '2026-11-20T10:00:00',
          },
        ],
        restDays: [
          {
            'habitId': 'fitness',
            'date': '2026-11-22',
            'note': '临时休息',
            'createdAt': '2026-11-22T08:00:00',
          },
        ],
        sessions: [
          {
            'id': 's1',
            'habitId': 'fitness',
            'date': '2026-11-21',
            'name': '上肢训练',
            'mode': 'detail',
            'status': 'done',
            'startedAt': null,
            'endedAt': null,
            'durationSeconds': 1800,
            'durationSource': 'manual',
            'note': '状态不错',
            'createdAt': '2026-11-21T20:00:00',
            'updatedAt': '2026-11-21T20:30:00',
          },
        ],
        exercises: [
          {
            'id': 'e1',
            'sessionId': 's1',
            'name': '卧推',
            'mode': 'weight',
            'unit': 'kg',
            'sortOrder': 0,
          },
        ],
        sets: [
          {
            'id': 'set1',
            'exerciseId': 'e1',
            'weight': 60.0,
            'reps': 8,
            'durationSeconds': null,
            'distanceMeters': null,
            'completed': 1,
            'sortOrder': 0,
          },
        ],
        templates: [
          {
            'id': 't1',
            'name': '上肢日',
            'createdAt': '2026-11-21T20:30:00',
            'updatedAt': '2026-11-21T20:30:00',
          },
        ],
        templateExercises: [
          {
            'id': 'te1',
            'templateId': 't1',
            'name': '卧推',
            'mode': 'weight',
            'unit': 'kg',
            'sortOrder': 0,
          },
        ],
        templateSets: [
          {
            'id': 'ts1',
            'templateExerciseId': 'te1',
            'weight': 60.0,
            'reps': 8,
            'durationSeconds': null,
            'distanceMeters': null,
            'sortOrder': 0,
          },
        ],
      );

      final json = encodeBackup(
        habits: [habit],
        records: const [],
        workout: workout,
        now: DateTime(2026, 11, 26),
      );
      final payload = decodeBackup(json);

      expect(payload.workout.binding?['habitId'], 'fitness');
      expect(payload.workout.schedules.length, 1);
      expect(payload.workout.restDays.length, 1);
      expect(payload.workout.sessions.length, 1);
      expect(payload.workout.exercises.length, 1);
      expect(payload.workout.sets.single['weight'], 60.0);
      expect(payload.workout.templates.length, 1);
      expect(payload.workout.templateExercises.length, 1);
      expect(payload.workout.templateSets.length, 1);
    });

    test('引用缺失的健身行会被丢弃，旧版备份仍可导入', () {
      final source = jsonEncode({
        'format': 'livebetter',
        'version': 1,
        'habits': [
          {'id': 'fitness', 'name': '薄肌打造', 'type': 'active'},
        ],
        'records': [],
      });
      final oldPayload = decodeBackup(source);
      expect(oldPayload.workout.isEmpty, true);

      final broken = jsonEncode({
        'format': 'livebetter',
        'version': 2,
        'habits': [
          {'id': 'fitness', 'name': '薄肌打造', 'type': 'active'},
        ],
        'records': [],
        'workout': {
          'binding': {'habitId': 'missing', 'enabledAt': '2026-11-20'},
          'sessions': [
            {
              'id': 's1',
              'habitId': 'missing',
              'date': '2026-11-21',
              'name': '训练',
              'mode': 'quick',
              'status': 'done',
              'createdAt': '2026-11-21T20:00:00',
              'updatedAt': '2026-11-21T20:00:00',
            },
          ],
          'exercises': [
            {
              'id': 'e1',
              'sessionId': 'missing',
              'name': '卧推',
              'mode': 'weight',
            },
          ],
          'sets': [
            {'id': 'set1', 'exerciseId': 'e1', 'reps': 8, 'completed': 1},
          ],
          'templates': [
            {'id': 't1', 'name': '模板'},
          ],
          'templateExercises': [
            {
              'id': 'te1',
              'templateId': 't1',
              'name': '卧推',
              'mode': 'weight',
            },
          ],
          'templateSets': [
            {'id': 'ts1', 'templateExerciseId': 'te1', 'reps': 8},
          ],
        },
      });
      final payload = decodeBackup(broken);
      expect(payload.workout.binding, isNull);
      expect(payload.workout.sessions, isEmpty);
      expect(payload.workout.exercises, isEmpty);
      expect(payload.workout.sets, isEmpty);
      expect(payload.workout.templates.length, 1);
      expect(payload.workout.templateExercises.length, 1);
      expect(payload.workout.templateSets.length, 1);
    });
  });
}

Habit _habit({required String id, required String name}) {
  return Habit(
    id: id,
    name: name,
    type: HabitType.active,
    isRequired: true,
    enabled: true,
    sensitive: false,
    sortOrder: 0,
    createdAt: '2026-11-01',
    updatedAt: '2026-11-01T10:00:00',
  );
}

WorkoutSessionRow _session({
  required String id,
  required String date,
  required String status,
}) {
  return WorkoutSessionRow(
    id: id,
    habitId: 'fitness',
    date: date,
    name: '训练',
    mode: 'detail',
    status: status,
    startedAt: null,
    endedAt: null,
    durationSeconds: null,
    durationSource: null,
    note: null,
    createdAt: '${date}T10:00:00',
    updatedAt: '${date}T10:00:00',
  );
}

WorkoutExerciseRow _exercise({required String mode}) {
  return WorkoutExerciseRow(
    id: 'e1',
    sessionId: 's1',
    name: '卧推',
    mode: mode,
    unit: mode == 'weight' ? 'kg' : null,
    sortOrder: 0,
  );
}

WorkoutSetRow _set({
  double? weight,
  int? reps,
  int? durationSeconds,
  int? distanceMeters,
  int completed = 0,
}) {
  return WorkoutSetRow(
    id: 'set1',
    exerciseId: 'e1',
    weight: weight,
    reps: reps,
    durationSeconds: durationSeconds,
    distanceMeters: distanceMeters,
    completed: completed,
    sortOrder: 0,
  );
}
