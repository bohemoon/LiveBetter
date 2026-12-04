import '../db/database.dart';
import '../../domain/workout/workout_rules.dart';

typedef WorkoutSessionSummary = ({int exercises, int sets});

/// 今日明细中的计划量与已勾选完成量；不等同于已结束的训练场次数。
class WorkoutProjectProgress {
  const WorkoutProjectProgress({
    this.plannedSets = 0,
    this.completedSets = 0,
    this.plannedRepetitions = 0,
    this.completedRepetitions = 0,
  });
  final int plannedSets,
      completedSets,
      plannedRepetitions,
      completedRepetitions;

  ({String planned, String completed}) labels(WorkoutExerciseMode mode) {
    final unit = mode == WorkoutExerciseMode.cardio ? '次' : '组';
    if (plannedSets == 0) {
      return (
        planned: '计划未设',
        completed:
            '完成${completedRepetitions > 0 ? completedRepetitions : completedSets}次',
      );
    }
    if ((mode == WorkoutExerciseMode.weight ||
            mode == WorkoutExerciseMode.reps) &&
        plannedRepetitions > 0) {
      return (
        planned: '计划$plannedRepetitions次',
        completed: '完成$completedRepetitions次',
      );
    }
    return (
      planned: '计划$plannedSets$unit',
      completed: completedRepetitions > 0
          ? '完成$completedRepetitions次'
          : '完成$completedSets$unit',
    );
  }
}

/// 已结束训练中实际完成的一组，供训练回顾和单项表现展示。
class WorkoutResult {
  const WorkoutResult({
    required this.sessionId,
    required this.habitId,
    required this.date,
    required this.name,
    required this.mode,
    this.unit,
    this.weight,
    this.reps,
    this.durationSeconds,
    this.distanceMeters,
  });
  final String sessionId, habitId, date, name;
  final WorkoutExerciseMode mode;
  final String? unit;
  final double? weight;
  final int? reps, durationSeconds, distanceMeters;
  WorkoutExerciseKey get key => workoutExerciseKey(name, mode, unit);
}

/// 训练组草稿。
class WorkoutSetDraft {
  const WorkoutSetDraft({
    this.weight,
    this.reps,
    this.durationSeconds,
    this.distanceMeters,
    this.completed = false,
  });

  final double? weight;
  final int? reps;
  final int? durationSeconds;
  final int? distanceMeters;
  final bool completed;

  WorkoutSetDraft copyWith({
    double? weight,
    bool clearWeight = false,
    int? reps,
    bool clearReps = false,
    int? durationSeconds,
    bool clearDuration = false,
    int? distanceMeters,
    bool clearDistance = false,
    bool? completed,
  }) {
    return WorkoutSetDraft(
      weight: clearWeight ? null : (weight ?? this.weight),
      reps: clearReps ? null : (reps ?? this.reps),
      durationSeconds: clearDuration
          ? null
          : (durationSeconds ?? this.durationSeconds),
      distanceMeters: clearDistance
          ? null
          : (distanceMeters ?? this.distanceMeters),
      completed: completed ?? this.completed,
    );
  }
}

/// 动作草稿。
class WorkoutExerciseDraft {
  const WorkoutExerciseDraft({
    required this.name,
    required this.mode,
    this.unit,
    this.sets = const [],
  });

  final String name;
  final WorkoutExerciseMode mode;
  final String? unit;
  final List<WorkoutSetDraft> sets;

  WorkoutExerciseDraft copyWith({
    String? name,
    WorkoutExerciseMode? mode,
    String? unit,
    List<WorkoutSetDraft>? sets,
  }) {
    return WorkoutExerciseDraft(
      name: name ?? this.name,
      mode: mode ?? this.mode,
      unit: unit ?? this.unit,
      sets: sets ?? this.sets,
    );
  }
}

/// 一次训练草稿。
class WorkoutSessionDraft {
  const WorkoutSessionDraft({
    this.id,
    required this.habitId,
    required this.date,
    required this.name,
    required this.mode,
    required this.status,
    this.startedAt,
    this.endedAt,
    this.durationSeconds,
    this.durationSource,
    this.note,
    this.exercises = const [],
  });

  final String? id;
  final String habitId;
  final String date;
  final String name;

  /// `quick` / `detail` / `legacy`。
  final String mode;

  /// `draft` / `done`。
  final String status;
  final String? startedAt;
  final String? endedAt;
  final int? durationSeconds;
  final String? durationSource;
  final String? note;
  final List<WorkoutExerciseDraft> exercises;

  WorkoutSessionDraft copyWith({
    String? date,
    String? name,
    String? mode,
    String? status,
    String? startedAt,
    String? endedAt,
    int? durationSeconds,
    String? durationSource,
    String? note,
    List<WorkoutExerciseDraft>? exercises,
  }) {
    return WorkoutSessionDraft(
      id: id,
      habitId: habitId,
      date: date ?? this.date,
      name: name ?? this.name,
      mode: mode ?? this.mode,
      status: status ?? this.status,
      startedAt: startedAt ?? this.startedAt,
      endedAt: endedAt ?? this.endedAt,
      durationSeconds: durationSeconds ?? this.durationSeconds,
      durationSource: durationSource ?? this.durationSource,
      note: note ?? this.note,
      exercises: exercises ?? this.exercises,
    );
  }
}

/// 模板草稿。
class WorkoutTemplateDraft {
  const WorkoutTemplateDraft({
    this.id,
    required this.name,
    this.exercises = const [],
  });

  final String? id;
  final String name;
  final List<WorkoutExerciseDraft> exercises;
}

/// 健身记录仓库：训练场次、模板、安排与模块绑定。
abstract class WorkoutRepository {
  /// 快捷完成一次，返回可用于撤销的简要记录 ID。
  Future<String> incrementProjectCompletion({
    required String habitId,
    required String date,
    required String projectId,
  });
  Future<void> undoProjectCompletion(String sessionId);
  Stream<Map<WorkoutExerciseKey, WorkoutProjectProgress>> watchProjectProgress(
    String habitId,
    String date,
  );
  Future<String?> findProjectSession(
    String habitId,
    String date,
    WorkoutExerciseKey project,
  );
  Stream<List<WorkoutProjectRow>> watchProjects();
  Future<String> saveProject({
    String? id,
    required String name,
    required WorkoutExerciseMode mode,
    String? unit,
  });
  Future<void> deleteProject(String id);
  Stream<List<WorkoutSessionRow>> watchAllSessions();
  Stream<List<WorkoutResult>> watchResults();
  Stream<WorkoutBindingRow?> watchBinding();

  Future<WorkoutBindingRow?> binding();

  /// 绑定主项目，并把已有 successful 打卡转成简要历史训练（幂等）。
  Future<void> bindHabit(String habitId, String date);

  Future<void> unbind();

  /// 保留所有项目的历史安排，切换绑定也不改变旧日期的统计。
  Stream<List<WorkoutScheduleRow>> watchAllSchedules();
  Stream<List<WorkoutRestDayRow>> watchAllRestDays();

  Stream<List<WorkoutSessionRow>> watchSessions(String habitId);

  Stream<Map<String, WorkoutSessionSummary>> watchSessionSummaries(
    String habitId,
  );

  Stream<List<WorkoutSessionRow>> watchSessionsByDate(
    String habitId,
    String date,
  );

  Future<WorkoutSessionRow?> findSession(String id);

  Future<WorkoutSessionDraft?> loadSessionDraft(String id);

  /// 保存场次；[complete] 为真时同时写入当日打卡。
  Future<String> saveSession(
    WorkoutSessionDraft draft, {
    required bool complete,
  });

  /// 快捷记录“今天练过了”。
  Future<void> quickRecord({
    required String habitId,
    required String date,
    String? name,
    int? durationMinutes,
    String? note,
  });

  Future<void> deleteSession(String id);

  Stream<List<WorkoutScheduleRow>> watchScheduleRows(String habitId);

  Future<void> saveSchedule({
    required String habitId,
    required WorkoutScheduleMode mode,
    required Set<int> weekdays,
    required String effectiveFrom,
  });

  Stream<List<WorkoutRestDayRow>> watchRestDays(String habitId);

  Future<void> setRestDay({
    required String habitId,
    required String date,
    String? note,
  });

  Future<void> clearRestDay(String habitId, String date);

  Stream<List<WorkoutTemplateRow>> watchTemplates();

  Future<WorkoutTemplateDraft?> loadTemplateDraft(String id);

  Future<String> saveTemplate(WorkoutTemplateDraft draft);

  Future<void> deleteTemplate(String id);

  Future<String> createDraftFromTemplate({
    required String habitId,
    required String date,
    required String templateId,
    String? name,
  });

  Future<String> createDraftFromSession({
    required String habitId,
    required String date,
    required String sourceSessionId,
    String? name,
  });

  /// 名称、记录模式和单位口径均一致的最近实际完成组。
  Future<Map<WorkoutExerciseKey, String>> lastPerformance(String habitId);

  /// 按场次列出包含的动作名称，用于历史搜索。
  Future<Map<String, List<String>>> exerciseNamesBySession(String habitId);

  /// 清理某个打卡项的全部健身数据（删除项目时调用）。
  Future<void> deleteHabitData(String habitId);
}
