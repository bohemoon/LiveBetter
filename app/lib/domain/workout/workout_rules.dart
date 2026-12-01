import '../../core/date_utils.dart';
import '../../data/db/database.dart';
import '../../data/models/models.dart';

bool canBindWorkout(Habit habit) =>
    habit.type == HabitType.active &&
    !habit.isRequired &&
    habit.targetTime == null;

typedef WorkoutExerciseKey = ({
  String name,
  WorkoutExerciseMode mode,
  String? unit,
});

WorkoutExerciseKey workoutExerciseKey(
  String name,
  WorkoutExerciseMode mode,
  String? unit,
) => (
  name: name.trim(),
  mode: mode,
  unit: mode == WorkoutExerciseMode.weight ? (unit ?? 'kg') : unit,
);

/// 单个打卡项的训练安排参与规则。
///
/// 自由记录不参与全局每日完成率；按星期安排只在计划训练日参与，
/// 临时休息日不参与，也不生成训练完成。
class WorkoutParticipation {
  const WorkoutParticipation({
    required this.habitId,
    required this.enabledAt,
    required this.versions,
    required this.restDates,
  });

  final String habitId;

  /// 模块启用日期；更早的日期沿用原打卡规则。
  final String enabledAt;

  /// 按生效日期升序排列的安排版本。
  final List<WorkoutScheduleVersion> versions;

  final Set<String> restDates;

  bool get isFreeMode {
    final current = versionFor(todayYmd());
    return current == null || current.mode == WorkoutScheduleMode.free;
  }

  WorkoutScheduleVersion? versionFor(String date) {
    WorkoutScheduleVersion? matched;
    for (final version in versions) {
      if (version.effectiveFrom.compareTo(date) <= 0) {
        matched = version;
      } else {
        break;
      }
    }
    return matched;
  }

  /// 指定日期是否把健身项计入全局每日完成率。
  bool participatesOn(String date) {
    if (date.compareTo(enabledAt) < 0) return true;
    final version = versionFor(date);
    if (version?.mode == WorkoutScheduleMode.standard) return true;
    if (restDates.contains(date)) return false;
    if (version == null) return false;
    return version.mode == WorkoutScheduleMode.weekdays &&
        version.weekdays.contains(_weekdayOf(date));
  }
}

enum WorkoutScheduleMode {
  standard('standard', '普通打卡'),
  free('free', '自由记录'),
  weekdays('weekdays', '按星期安排');

  const WorkoutScheduleMode(this.value, this.label);

  final String value;
  final String label;

  static WorkoutScheduleMode parse(String? value) {
    return WorkoutScheduleMode.values.firstWhere(
      (mode) => mode.value == value,
      orElse: () => WorkoutScheduleMode.free,
    );
  }
}

/// 周一位 1、周二 2 …… 周日 64。
int _weekdayBit(int weekday) => 1 << (weekday - 1);

int _weekdayOf(String date) => DateTime.parse(date).weekday;

/// 安排版本快照。
class WorkoutScheduleVersion {
  const WorkoutScheduleVersion({
    required this.mode,
    required this.weekdays,
    required this.effectiveFrom,
  });

  final WorkoutScheduleMode mode;
  final Set<int> weekdays;
  final String effectiveFrom;

  static WorkoutScheduleVersion fromRow(WorkoutScheduleRow row) {
    return WorkoutScheduleVersion(
      mode: WorkoutScheduleMode.parse(row.mode),
      weekdays: weekdaySet(row.weekdays),
      effectiveFrom: row.effectiveFrom,
    );
  }
}

/// 周掩码转自然周集合（1 = 周一）。
Set<int> weekdaySet(int mask) {
  return {
    for (var day = 1; day <= 7; day++)
      if (mask & _weekdayBit(day) != 0) day,
  };
}

/// 自然周集合转周掩码。
int weekdayMask(Set<int> days) {
  var mask = 0;
  for (final day in days) {
    if (day >= 1 && day <= 7) mask |= _weekdayBit(day);
  }
  return mask;
}

/// 动作记录模式。
enum WorkoutExerciseMode {
  weight('weight', '重量与次数'),
  reps('reps', '自重次数'),
  time('time', '计时'),
  cardio('cardio', '有氧');

  const WorkoutExerciseMode(this.value, this.label);

  final String value;
  final String label;

  static WorkoutExerciseMode parse(String? value) {
    return WorkoutExerciseMode.values.firstWhere(
      (mode) => mode.value == value,
      orElse: () => WorkoutExerciseMode.weight,
    );
  }
}

/// 一组数据的展示文案，未填写返回空字符串（不补 0）。
String workoutSetLabel(
  WorkoutExerciseRow exercise,
  WorkoutSetRow set, {
  bool onlyCompleted = false,
}) {
  if (onlyCompleted && set.completed == 0) return '';
  final mode = WorkoutExerciseMode.parse(exercise.mode);
  final parts = <String>[];
  switch (mode) {
    case WorkoutExerciseMode.weight:
      if (set.weight != null) {
        parts.add('${_trimDouble(set.weight!)}${exercise.unit ?? 'kg'}');
      }
      if (set.reps != null) parts.add('${set.reps} 次');
    case WorkoutExerciseMode.reps:
      if (set.reps != null) parts.add('${set.reps} 次');
      if (set.weight != null) {
        parts.add('负重 ${_trimDouble(set.weight!)}${exercise.unit ?? 'kg'}');
      }
    case WorkoutExerciseMode.time:
      if (set.durationSeconds != null) {
        parts.add(formatWorkoutDuration(set.durationSeconds!));
      }
    case WorkoutExerciseMode.cardio:
      if (set.durationSeconds != null) {
        parts.add(formatWorkoutDuration(set.durationSeconds!));
      }
      if (set.distanceMeters != null) {
        parts.add('${_trimDouble(set.distanceMeters! / 1000)} km');
      }
  }
  return parts.join(' · ');
}

String formatWorkoutDuration(int seconds) {
  final total = seconds < 0 ? 0 : seconds;
  final minutes = total ~/ 60;
  final rest = total % 60;
  if (minutes >= 60) {
    final hours = minutes ~/ 60;
    final remain = minutes % 60;
    return '$hours小时$remain分';
  }
  return '$minutes:${rest.toString().padLeft(2, '0')}';
}

String _trimDouble(double value) {
  return value.toString().replaceFirst(RegExp(r'\.0$'), '');
}

/// 本周（周一起算）实际训练天数。
int trainingDaysInWeek(List<WorkoutSessionRow> sessions, String today) {
  final day = DateTime.parse(today);
  final monday = day.subtract(Duration(days: day.weekday - 1));
  final start = formatYmd(DateTime(monday.year, monday.month, monday.day));
  final dates = <String>{};
  for (final session in sessions) {
    if (session.status != 'done') continue;
    if (session.date.compareTo(start) >= 0 &&
        session.date.compareTo(today) <= 0) {
      dates.add(session.date);
    }
  }
  return dates.length;
}

/// 已完成场次里明确完成的总组数；简要记录返回 null 表示未记录。
int? completedSetCountOf(
  WorkoutSessionRow session,
  List<WorkoutExerciseRow> exercises,
  List<WorkoutSetRow> sets,
) {
  if (exercises.isEmpty) return null;
  final exerciseIds = exercises.map((item) => item.id).toSet();
  return sets
      .where(
        (set) => exerciseIds.contains(set.exerciseId) && set.completed != 0,
      )
      .length;
}

/// 计划训练日状态：用于首页与周回顾的中性文案。
enum WorkoutPlanState { training, rest, none }

/// 本周截至今天的原计划、实际训练与临时休息分别统计。
String workoutWeekReview(
  WorkoutParticipation participation,
  List<WorkoutSessionRow> sessions,
  String today,
) {
  final end = DateTime.parse(today);
  final monday = end.subtract(Duration(days: end.weekday - 1));
  final trained = sessions
      .where((s) => s.status == 'done')
      .map((s) => s.date)
      .toSet();
  var planned = 0;
  var completed = 0;
  var adjusted = 0;
  for (
    var day = monday;
    !day.isAfter(end);
    day = day.add(const Duration(days: 1))
  ) {
    final date = formatYmd(day);
    if (date.compareTo(participation.enabledAt) < 0) continue;
    final version = participation.versionFor(date);
    if (version?.mode != WorkoutScheduleMode.weekdays ||
        !version!.weekdays.contains(day.weekday)) {
      continue;
    }
    planned++;
    if (participation.restDates.contains(date)) {
      adjusted++;
    } else if (trained.contains(date)) {
      completed++;
    }
  }
  return '本周截至今天原计划 $planned 天，完成 $completed 天，临时休息 $adjusted 天';
}

WorkoutPlanState planStateOn(WorkoutParticipation? participation, String date) {
  if (participation == null) return WorkoutPlanState.none;
  if (date.compareTo(participation.enabledAt) < 0) return WorkoutPlanState.none;
  final version = participation.versionFor(date);
  if (version?.mode == WorkoutScheduleMode.standard) {
    return WorkoutPlanState.none;
  }
  if (participation.restDates.contains(date)) return WorkoutPlanState.rest;
  if (version == null || version.mode != WorkoutScheduleMode.weekdays) {
    return WorkoutPlanState.none;
  }
  return version.weekdays.contains(_weekdayOf(date))
      ? WorkoutPlanState.training
      : WorkoutPlanState.rest;
}
