import '../../data/db/database.dart';
import '../../data/repositories/workout_repository.dart';
import 'workout_rules.dart';

/// 维持健康只统计普通打卡日期；训练阶段和实际完成训练日另行回顾。
class HealthWorkoutParticipation extends WorkoutParticipation {
  HealthWorkoutParticipation({
    required super.habitId,
    required super.enabledAt,
    required super.versions,
    required this.trainingDates,
  }) : super(restDates: const {});
  final Set<String> trainingDates;

  @override
  bool participatesOn(String date) =>
      !trainingDates.contains(date) &&
      (versionFor(date)?.mode ?? WorkoutScheduleMode.standard) ==
          WorkoutScheduleMode.standard;
}

/// 训练回顾只使用已结束训练中的完成组，按名称、模式和单位分别比较。
class WorkoutReview {
  WorkoutReview({
    required List<WorkoutSessionRow> sessions,
    required List<WorkoutResult> results,
    required int year,
    required int month,
    required String today,
  }) {
    final prefix = '$year-${month.toString().padLeft(2, '0')}';
    final finished =
        sessions
            .where(
              (s) =>
                  s.status == 'done' &&
                  s.date.startsWith(prefix) &&
                  s.date.compareTo(today) <= 0,
            )
            .toList()
          ..sort(
            (a, b) => b.date.compareTo(a.date) != 0
                ? b.date.compareTo(a.date)
                : b.createdAt.compareTo(a.createdAt),
          );
    legacyDays = finished
        .where((s) => s.mode == 'legacy')
        .map((s) => s.date)
        .toSet()
        .length;
    training = finished.where((s) => s.mode != 'legacy').toList();
    trainingDays = training.map((s) => s.date).toSet().length;
    final ids = training.map((s) => s.id).toSet();
    final sessionOrder = {
      for (var i = 0; i < training.length; i++) training[i].id: i,
    };
    final resultOrder = {
      for (var i = 0; i < results.length; i++) results[i]: i,
    };
    completed = results.where((r) => ids.contains(r.sessionId)).toList()
      ..sort((a, b) {
        final order = sessionOrder[a.sessionId]!.compareTo(
          sessionOrder[b.sessionId]!,
        );
        return order != 0 ? order : resultOrder[a]!.compareTo(resultOrder[b]!);
      });
    durationSeconds = training.fold<int>(
      0,
      (sum, s) =>
          sum +
          (s.durationSeconds ??
              completed
                  .where((r) => r.sessionId == s.id)
                  .fold<int>(0, (n, r) => n + (r.durationSeconds ?? 0))),
    );
    distanceMeters = completed
        .where((r) => r.mode == WorkoutExerciseMode.cardio)
        .fold<int>(0, (n, r) => n + (r.distanceMeters ?? 0));
    for (final row in completed) {
      byExercise.putIfAbsent(row.key, () => []).add(row);
    }
  }
  late final List<WorkoutSessionRow> training;
  late final List<WorkoutResult> completed;
  late final int trainingDays, legacyDays, durationSeconds, distanceMeters;
  final Map<WorkoutExerciseKey, List<WorkoutResult>> byExercise = {};
}

double workoutResultScore(WorkoutResult row) => switch (row.mode) {
  WorkoutExerciseMode.weight => row.weight ?? 0,
  WorkoutExerciseMode.reps => (row.reps ?? 0).toDouble(),
  WorkoutExerciseMode.time => (row.durationSeconds ?? 0).toDouble(),
  WorkoutExerciseMode.cardio => (row.distanceMeters ?? 0).toDouble(),
};

WorkoutResult bestWorkoutResult(List<WorkoutResult> rows) =>
    rows.reduce((a, b) {
      final delta = workoutResultScore(b).compareTo(workoutResultScore(a));
      if (delta > 0 || (delta == 0 && (b.reps ?? 0) > (a.reps ?? 0))) return b;
      return a;
    });

String workoutResultLabel(WorkoutResult row) {
  final parts = <String>[];
  if (row.mode == WorkoutExerciseMode.weight && row.weight != null) {
    parts.add(
      '${row.weight!.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '')} ${row.unit ?? 'kg'}',
    );
  }
  if (row.reps != null) parts.add('${row.reps} 次');
  if (row.durationSeconds != null) {
    parts.add(formatWorkoutDuration(row.durationSeconds!));
  }
  if (row.distanceMeters != null) parts.add('${row.distanceMeters} 米');
  return parts.join(' · ');
}
