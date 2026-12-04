import 'package:drift/drift.dart';

/// 条目上的快捷完成计数，与简要训练场次关联，保留项目快照。
@DataClassName('WorkoutProjectCheckRow')
class WorkoutProjectChecks extends Table {
  TextColumn get sessionId =>
      text().references(WorkoutSessions, #id, onDelete: KeyAction.cascade)();
  TextColumn get name => text()();
  TextColumn get mode => text()();
  TextColumn get unit => text().nullable()();
  IntColumn get amount => integer()();
  @override
  Set<Column> get primaryKey => {sessionId};
  @override
  List<String> get customConstraints => ['CHECK (amount > 0)'];
}

/// 个人运动项目库；训练和计划保存独立快照，修改项目不改写历史。
@DataClassName('WorkoutProjectRow')
class WorkoutProjects extends Table {
  TextColumn get id => text()();
  TextColumn get name => text()();
  TextColumn get mode => text()();
  TextColumn get unit => text().nullable()();
  IntColumn get sortOrder => integer().withDefault(const Constant(0))();
  @override
  Set<Column> get primaryKey => {id};
}

/// 打卡项表。
@DataClassName('HabitRow')
class Habits extends Table {
  TextColumn get id => text()();

  TextColumn get name => text().withLength(min: 1, max: 8)();

  /// 敏感项的对外显示名。
  TextColumn get alias => text().nullable()();

  /// `active` / `passive` / `meter` / `periodic`。
  TextColumn get type => text()();

  /// 必选项（早睡），不可关闭。
  IntColumn get isRequired =>
      integer().named('required').withDefault(const Constant(0))();

  IntColumn get enabled => integer().withDefault(const Constant(1))();

  /// 早睡目标时间 `HH:mm`。
  TextColumn get targetTime => text().nullable()();

  /// 计量项每日目标。
  IntColumn get goal => integer().nullable()();

  /// 计量单位。
  TextColumn get unit => text().nullable()();

  /// 计量项每次累加值。
  IntColumn get step => integer().nullable()();

  /// 周期项间隔天数。
  IntColumn get intervalDays => integer().nullable()();

  TextColumn get bgPath => text().nullable()();

  IntColumn get sensitive => integer().withDefault(const Constant(0))();

  IntColumn get sortOrder => integer().withDefault(const Constant(0))();

  /// 统计起点，早于该日期不参与统计。
  TextColumn get createdAt => text()();

  TextColumn get updatedAt => text()();

  @override
  Set<Column> get primaryKey => {id};
}

/// 每日记录表。
@DataClassName('DailyRecordRow')
class DailyRecords extends Table {
  @override
  String get tableName => 'records';

  IntColumn get id => integer().autoIncrement()();

  TextColumn get habitId => text().references(Habits, #id)();

  /// 本地自然日 `YYYY-MM-DD`。
  TextColumn get date => text()();

  /// `success` / `fail` / `slip`，计量项为空。
  TextColumn get status => text().nullable()();

  /// 计量项当日累计。
  IntColumn get amount => integer().nullable()();

  TextColumn get recordedAt => text()();

  @override
  List<Set<Column>> get uniqueKeys => [
    {habitId, date},
  ];
}

/// 应用设置表，单行，`id` 固定为 1。
@DataClassName('AppSettingsRow')
class AppSettings extends Table {
  IntColumn get id => integer().withDefault(const Constant(1))();

  BoolColumn get strictMode => boolean().withDefault(const Constant(false))();

  BoolColumn get reminderEnabled =>
      boolean().withDefault(const Constant(true))();

  TextColumn get reminderTime => text().withDefault(const Constant('22:45'))();

  BoolColumn get hideSensitiveNames =>
      boolean().withDefault(const Constant(true))();

  BoolColumn get appLockEnabled =>
      boolean().withDefault(const Constant(false))();

  /// 加盐哈希，不存明文。
  TextColumn get pinHash => text().nullable()();

  TextColumn get gender => text().withDefault(const Constant('female'))();

  /// `green` / `blue` / `pink`。
  TextColumn get theme => text().withDefault(const Constant('green'))();

  BoolColumn get periodEnabled =>
      boolean().withDefault(const Constant(false))();

  TextColumn get periodStart => text().nullable()();

  IntColumn get periodLength => integer().withDefault(const Constant(5))();

  IntColumn get cycleLength => integer().withDefault(const Constant(28))();

  /// 周期项到期当天的一次性提醒开关。
  BoolColumn get periodicReminderEnabled =>
      boolean().withDefault(const Constant(true))();

  @override
  Set<Column> get primaryKey => {id};
}

/// 健身模块绑定：一个用户最多绑定一个打卡项。
@DataClassName('WorkoutBindingRow')
class WorkoutBindings extends Table {
  @override
  String get tableName => 'workout_bindings';

  TextColumn get habitId => text().references(Habits, #id)();

  /// 启用日期，早于该日期的记录沿用原打卡规则。
  TextColumn get enabledAt => text()();

  @override
  Set<Column> get primaryKey => {habitId};
}

/// 训练安排版本：自由记录或按星期，按生效日期解释历史。
@DataClassName('WorkoutScheduleRow')
class WorkoutSchedules extends Table {
  @override
  String get tableName => 'workout_schedules';

  IntColumn get id => integer().autoIncrement()();

  TextColumn get habitId => text().references(Habits, #id)();

  /// `free` / `weekdays`。
  TextColumn get mode => text()();

  /// 周一位 1、周二 2 …… 周日 64。
  IntColumn get weekdays => integer().withDefault(const Constant(0))();

  TextColumn get effectiveFrom => text()();

  TextColumn get createdAt => text()();
}

/// 临时休息日：计划训练日调整为休息，不生成训练完成。
@DataClassName('WorkoutRestDayRow')
class WorkoutRestDays extends Table {
  @override
  String get tableName => 'workout_rest_days';

  TextColumn get habitId => text().references(Habits, #id)();

  TextColumn get date => text()();

  TextColumn get note => text().nullable()();

  TextColumn get createdAt => text()();

  @override
  Set<Column> get primaryKey => {habitId, date};
}

/// 一次训练场次（草稿或已完成）。
@DataClassName('WorkoutSessionRow')
class WorkoutSessions extends Table {
  @override
  String get tableName => 'workout_sessions';

  TextColumn get id => text()();

  TextColumn get habitId => text().references(Habits, #id)();

  /// 训练日期 `YYYY-MM-DD`，跨午夜归开始日。
  TextColumn get date => text()();

  TextColumn get name => text()();

  /// `quick` / `detail` / `legacy`。
  TextColumn get mode => text()();

  /// `draft` / `done`。
  TextColumn get status => text()();

  TextColumn get startedAt => text().nullable()();

  TextColumn get endedAt => text().nullable()();

  IntColumn get durationSeconds => integer().nullable()();

  /// `timer` / `manual`。
  TextColumn get durationSource => text().nullable()();

  TextColumn get note => text().nullable()();

  TextColumn get createdAt => text()();

  TextColumn get updatedAt => text()();

  @override
  Set<Column> get primaryKey => {id};
}

/// 场次内的动作。
@DataClassName('WorkoutExerciseRow')
class WorkoutExercises extends Table {
  @override
  String get tableName => 'workout_exercises';

  TextColumn get id => text()();

  TextColumn get sessionId =>
      text().references(WorkoutSessions, #id, onDelete: KeyAction.cascade)();

  TextColumn get name => text()();

  /// `weight` / `reps` / `time` / `cardio`。
  TextColumn get mode => text()();

  /// 重量单位，如 `kg`。
  TextColumn get unit => text().nullable()();

  IntColumn get sortOrder => integer().withDefault(const Constant(0))();

  @override
  Set<Column> get primaryKey => {id};
}

/// 动作下的每一组。
@DataClassName('WorkoutSetRow')
class WorkoutSets extends Table {
  @override
  String get tableName => 'workout_sets';

  TextColumn get id => text()();

  TextColumn get exerciseId =>
      text().references(WorkoutExercises, #id, onDelete: KeyAction.cascade)();

  RealColumn get weight => real().nullable()();

  IntColumn get reps => integer().nullable()();

  IntColumn get durationSeconds => integer().nullable()();

  IntColumn get distanceMeters => integer().nullable()();

  IntColumn get completed => integer().withDefault(const Constant(0))();

  IntColumn get sortOrder => integer().withDefault(const Constant(0))();

  @override
  Set<Column> get primaryKey => {id};
}

/// 训练模板。
@DataClassName('WorkoutTemplateRow')
class WorkoutTemplates extends Table {
  @override
  String get tableName => 'workout_templates';

  TextColumn get id => text()();

  TextColumn get name => text()();

  TextColumn get createdAt => text()();

  TextColumn get updatedAt => text()();

  @override
  Set<Column> get primaryKey => {id};
}

/// 模板内的动作。
@DataClassName('WorkoutTemplateExerciseRow')
class WorkoutTemplateExercises extends Table {
  @override
  String get tableName => 'workout_template_exercises';

  TextColumn get id => text()();

  TextColumn get templateId =>
      text().references(WorkoutTemplates, #id, onDelete: KeyAction.cascade)();

  TextColumn get name => text()();

  TextColumn get mode => text()();

  TextColumn get unit => text().nullable()();

  IntColumn get sortOrder => integer().withDefault(const Constant(0))();

  @override
  Set<Column> get primaryKey => {id};
}

/// 模板内每个动作的拟定组。
@DataClassName('WorkoutTemplateSetRow')
class WorkoutTemplateSets extends Table {
  @override
  String get tableName => 'workout_template_sets';

  TextColumn get id => text()();

  TextColumn get templateExerciseId => text().references(
    WorkoutTemplateExercises,
    #id,
    onDelete: KeyAction.cascade,
  )();

  RealColumn get weight => real().nullable()();

  IntColumn get reps => integer().nullable()();

  IntColumn get durationSeconds => integer().nullable()();

  IntColumn get distanceMeters => integer().nullable()();

  IntColumn get sortOrder => integer().withDefault(const Constant(0))();

  @override
  Set<Column> get primaryKey => {id};
}
