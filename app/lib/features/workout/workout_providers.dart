import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers.dart';
import '../../data/db/database.dart';
import '../../data/providers.dart';
import '../../domain/workout/workout_rules.dart';

/// 当前健身模块绑定。
final workoutBindingRowProvider = StreamProvider<WorkoutBindingRow?>(
  (ref) => ref.watch(workoutRepositoryProvider).watchBinding(),
);

/// 已绑定的健身主项目 ID。
final boundWorkoutHabitIdProvider = Provider<String?>(
  (ref) => ref.watch(workoutBindingRowProvider).valueOrNull?.habitId,
);

/// 某个打卡项的健身模块绑定（仅当它是当前主项目）。
final workoutBindingOfProvider =
    Provider.family<WorkoutBindingRow?, String>((ref, habitId) {
  final binding = ref.watch(workoutBindingRowProvider).valueOrNull;
  return binding?.habitId == habitId ? binding : null;
});

final workoutSessionsProvider =
    StreamProvider.family<List<WorkoutSessionRow>, String>(
  (ref, habitId) => ref.watch(workoutRepositoryProvider).watchSessions(habitId),
);

typedef WorkoutDateKey = ({String habitId, String date});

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
  (ref, habitId) => ref.watch(workoutRepositoryProvider).watchRestDays(habitId),
);

/// 全部训练模板。
final workoutTemplatesProvider = StreamProvider<List<WorkoutTemplateRow>>(
  (ref) => ref.watch(workoutRepositoryProvider).watchTemplates(),
);

/// 健身项参与全局统计的规则快照；未绑定时为空。
final workoutParticipationProvider = Provider<WorkoutParticipation?>((ref) {
  final binding = ref.watch(workoutBindingRowProvider).valueOrNull;
  if (binding == null) return null;
  final schedules =
      ref.watch(workoutSchedulesProvider(binding.habitId)).valueOrNull ??
          const <WorkoutScheduleRow>[];
  final rests = ref.watch(workoutRestDaysProvider(binding.habitId)).valueOrNull ??
      const <WorkoutRestDayRow>[];
  return WorkoutParticipation(
    habitId: binding.habitId,
    enabledAt: binding.enabledAt,
    versions: schedules.map(WorkoutScheduleVersion.fromRow).toList(),
    restDates: rests.map((row) => row.date).toSet(),
  );
});

/// 今日（或当前日期）的训练场次。
final todayWorkoutSessionsProvider =
    Provider.family<List<WorkoutSessionRow>, String>((ref, habitId) {
  final date = ref.watch(todayDateProvider);
  return ref
          .watch(workoutSessionsByDateProvider((habitId: habitId, date: date)))
          .valueOrNull ??
      const <WorkoutSessionRow>[];
});

/// 本周实际训练天数。
final weekTrainingDaysProvider = Provider.family<int, String>((ref, habitId) {
  final sessions = ref.watch(workoutSessionsProvider(habitId)).valueOrNull ??
      const <WorkoutSessionRow>[];
  return trainingDaysInWeek(sessions, ref.watch(todayDateProvider));
});

/// 今天是否被标记为临时休息。
final workoutRestTodayProvider = Provider.family<bool, String>((ref, habitId) {
  final date = ref.watch(todayDateProvider);
  final rests = ref.watch(workoutRestDaysProvider(habitId)).valueOrNull ??
      const <WorkoutRestDayRow>[];
  return rests.any((row) => row.date == date);
});
