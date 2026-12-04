import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/providers.dart';
import '../../core/date_utils.dart';
import '../../data/models/models.dart';
import '../../domain/stats/records_stats.dart';
import '../../domain/workout/workout_review.dart';
import '../../domain/workout/workout_rules.dart';
import '../today/today_providers.dart';
import '../workout/workout_providers.dart';

enum RecordsSection { health, strength }

final recordsSectionProvider = StateProvider<RecordsSection>(
  (ref) => RecordsSection.health,
);

final healthWorkoutPoliciesProvider =
    Provider<Map<String, WorkoutParticipation>>((ref) {
      final policies = ref.watch(workoutParticipationsProvider);
      final sessions = ref.watch(allWorkoutSessionsProvider).valueOrNull ?? [];
      final ids = {...policies.keys, for (final row in sessions) row.habitId};
      return {
        for (final id in ids)
          id: HealthWorkoutParticipation(
            habitId: id,
            enabledAt: policies[id]?.enabledAt ?? '0000-01-01',
            versions: policies[id]?.versions ?? [],
            trainingDates: sessions
                .where(
                  (row) =>
                      row.habitId == id &&
                      row.status == 'done' &&
                      row.mode != 'legacy',
                )
                .map((row) => row.date)
                .toSet(),
          ),
      };
    });

/// 浏览月份内至少有一个普通记录日的项目；停用后恢复健康回顾。
final healthHabitsProvider = Provider<List<Habit>>((ref) {
  final policies = ref.watch(healthWorkoutPoliciesProvider);
  final month = ref.watch(recordsMonthProvider);
  final today = ref.watch(todayDateProvider);
  final last = DateTime(month.year, month.month + 1, 0).day;
  return (ref.watch(habitsProvider).valueOrNull ?? const <Habit>[]).where((
    habit,
  ) {
    for (var day = 1; day <= last; day++) {
      final date = formatYmd(DateTime(month.year, month.month, day));
      if (date.compareTo(today) > 0) {
        break;
      }
      if (habit.createdAt.compareTo(date) <= 0 &&
          policies[habit.id]?.participatesOn(date) != false) {
        return true;
      }
    }
    return false;
  }).toList();
});

/// 记录页当前浏览的月份，统一为当月 1 日。
final recordsMonthProvider = StateProvider<DateTime>((ref) {
  final now = DateTime.now();
  return DateTime(now.year, now.month);
});

/// 近 7 天稳定度。
final weekStabilityProvider = Provider<WeekStability>((ref) {
  final habits = ref.watch(habitsProvider).valueOrNull ?? const <Habit>[];
  final records =
      ref.watch(allRecordsProvider).valueOrNull ?? const <DailyRecord>[];
  return computeWeekStability(
    habits: habits,
    records: records,
    today: ref.watch(todayDateProvider),
    workouts: ref.watch(healthWorkoutPoliciesProvider),
  );
});

/// 当前浏览月份的月度小结。
final monthSummaryProvider = Provider<MonthSummary>((ref) {
  final habits = ref.watch(healthHabitsProvider);
  final records =
      ref.watch(allRecordsProvider).valueOrNull ?? const <DailyRecord>[];
  final month = ref.watch(recordsMonthProvider);
  return computeMonthSummary(
    habits: habits,
    records: records,
    today: ref.watch(todayDateProvider),
    year: month.year,
    month: month.month,
    workouts: ref.watch(healthWorkoutPoliciesProvider),
  );
});
