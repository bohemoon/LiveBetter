import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers.dart';
import '../../data/db/database.dart';
import '../../data/providers.dart';
import '../../data/repositories/workout_repository.dart';
import '../../domain/workout/workout_rules.dart';

final workoutProjectsProvider = StreamProvider<List<WorkoutProjectRow>>(
  (ref) => ref.watch(workoutRepositoryProvider).watchProjects(),
);
final allWorkoutSessionsProvider = StreamProvider<List<WorkoutSessionRow>>(
  (ref) => ref.watch(workoutRepositoryProvider).watchAllSessions(),
);
final workoutResultsProvider = StreamProvider<List<WorkoutResult>>(
  (ref) => ref.watch(workoutRepositoryProvider).watchResults(),
);

final workoutProjectProgressProvider =
    StreamProvider.family<
      Map<WorkoutExerciseKey, WorkoutProjectProgress>,
      WorkoutDateKey
    >(
      (ref, key) => ref
          .watch(workoutRepositoryProvider)
          .watchProjectProgress(key.habitId, key.date),
    );

/// 当前健身模块绑定。
final workoutBindingRowProvider = StreamProvider<WorkoutBindingRow?>(
  (ref) => ref.watch(workoutRepositoryProvider).watchBinding(),
);

/// 已绑定的健身主项目 ID。
final boundWorkoutHabitIdProvider = Provider<String?>(
  (ref) => ref.watch(workoutBindingRowProvider).valueOrNull?.habitId,
);

/// 某个打卡项的健身模块绑定（仅当它是当前主项目）。
final workoutBindingOfProvider = Provider.family<WorkoutBindingRow?, String>((
  ref,
  habitId,
) {
  final binding = ref.watch(workoutBindingRowProvider).valueOrNull;
  return binding?.habitId == habitId ? binding : null;
});

final workoutSessionsProvider =
    StreamProvider.family<List<WorkoutSessionRow>, String>(
      (ref, habitId) =>
          ref.watch(workoutRepositoryProvider).watchSessions(habitId),
    );

typedef WorkoutDateKey = ({String habitId, String date});

final workoutSummariesProvider =
    StreamProvider.family<Map<String, WorkoutSessionSummary>, String>(
      (ref, id) =>
          ref.watch(workoutRepositoryProvider).watchSessionSummaries(id),
    );

final workoutSessionsByDateProvider =
    StreamProvider.family<List<WorkoutSessionRow>, WorkoutDateKey>(
      (ref, key) => ref
          .watch(workoutRepositoryProvider)
          .watchSessionsByDate(key.habitId, key.date),
    );

final workoutSchedulesProvider =
    StreamProvider.family<List<WorkoutScheduleRow>, String>(
      (ref, habitId) =>
          ref.watch(workoutRepositoryProvider).watchScheduleRows(habitId),
    );

final workoutRestDaysProvider =
    StreamProvider.family<List<WorkoutRestDayRow>, String>(
      (ref, habitId) =>
          ref.watch(workoutRepositoryProvider).watchRestDays(habitId),
    );

/// 全部训练模板。
final workoutTemplatesProvider = StreamProvider<List<WorkoutTemplateRow>>(
  (ref) => ref.watch(workoutRepositoryProvider).watchTemplates(),
);

/// 健身项参与全局统计的规则快照；未绑定时为空。
final workoutParticipationProvider = Provider<WorkoutParticipation?>((ref) {
  final binding = ref.watch(workoutBindingRowProvider).valueOrNull;
  if (binding == null) return null;
  return ref.watch(workoutParticipationsProvider)[binding.habitId];
});

final allWorkoutSchedulesProvider = StreamProvider<List<WorkoutScheduleRow>>(
  (ref) => ref.watch(workoutRepositoryProvider).watchAllSchedules(),
);
final allWorkoutRestDaysProvider = StreamProvider<List<WorkoutRestDayRow>>(
  (ref) => ref.watch(workoutRepositoryProvider).watchAllRestDays(),
);

/// 历史安排独立于当前绑定读取，停用或切换项目也保留旧统计。
final workoutParticipationsProvider =
    Provider<Map<String, WorkoutParticipation>>((ref) {
      final rows = ref.watch(allWorkoutSchedulesProvider).valueOrNull ?? [];
      final rests = ref.watch(allWorkoutRestDaysProvider).valueOrNull ?? [];
      final binding = ref.watch(workoutBindingRowProvider).valueOrNull;
      final ids = {
        for (final row in rows) row.habitId,
        if (binding != null) binding.habitId,
      };
      return {
        for (final id in ids)
          id: (() {
            final versions = rows
                .where((s) => s.habitId == id)
                .map(WorkoutScheduleVersion.fromRow)
                .toList();
            // 兼容旧版仅绑定、尚未保存安排的情况。
            final start = binding?.habitId == id
                ? binding!.enabledAt
                : versions.first.effectiveFrom;
            if (binding?.habitId == id &&
                (versions.isEmpty ||
                    versions.first.effectiveFrom.compareTo(start) > 0)) {
              versions.insert(
                0,
                WorkoutScheduleVersion(
                  mode: WorkoutScheduleMode.free,
                  weekdays: {},
                  effectiveFrom: start,
                ),
              );
            }
            return WorkoutParticipation(
              habitId: id,
              enabledAt: versions.isEmpty
                  ? start
                  : versions.first.effectiveFrom,
              versions: versions,
              restDates: rests
                  .where((r) => r.habitId == id)
                  .map((r) => r.date)
                  .toSet(),
            );
          })(),
      };
    });

/// 今日（或当前日期）的训练场次。
final todayWorkoutSessionsProvider =
    Provider.family<List<WorkoutSessionRow>, String>((ref, habitId) {
      final date = ref.watch(todayDateProvider);
      return ref
              .watch(
                workoutSessionsByDateProvider((habitId: habitId, date: date)),
              )
              .valueOrNull ??
          const <WorkoutSessionRow>[];
    });

/// 本周实际训练天数。
final weekTrainingDaysProvider = Provider.family<int, String>((ref, habitId) {
  final sessions =
      ref.watch(workoutSessionsProvider(habitId)).valueOrNull ??
      const <WorkoutSessionRow>[];
  return trainingDaysInWeek(sessions, ref.watch(todayDateProvider));
});

/// 今天是否被标记为临时休息。
final workoutRestTodayProvider = Provider.family<bool, String>((ref, habitId) {
  final date = ref.watch(todayDateProvider);
  final rests =
      ref.watch(workoutRestDaysProvider(habitId)).valueOrNull ??
      const <WorkoutRestDayRow>[];
  return rests.any((row) => row.date == date);
});
