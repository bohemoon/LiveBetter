import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:livebetter/core/date_utils.dart';
import 'package:livebetter/data/db/database.dart';
import 'package:livebetter/data/models/models.dart';
import 'package:livebetter/data/providers.dart';
import 'package:livebetter/data/repositories/local/local_maintenance_repository.dart';
import 'package:livebetter/data/repositories/local/local_workout_repository.dart';
import 'package:livebetter/data/repositories/workout_repository.dart';
import 'package:livebetter/domain/stats/records_stats.dart';
import 'package:livebetter/domain/workout/workout_rules.dart';
import 'package:livebetter/features/workout/workout_providers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase db;
  late LocalWorkoutRepository repo;
  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    repo = LocalWorkoutRepository(db);
    await db.habitDao.getAll();
  });
  tearDown(() => db.close());

  WorkoutSessionDraft draft({
    String? id,
    String date = '2026-12-01',
    String unit = 'kg',
    WorkoutExerciseMode mode = WorkoutExerciseMode.weight,
  }) => WorkoutSessionDraft(
    id: id,
    habitId: 'lean_body',
    date: date,
    name: '训练',
    mode: 'detail',
    status: 'draft',
    exercises: [
      WorkoutExerciseDraft(
        name: '卧推',
        mode: mode,
        unit: unit,
        sets: const [
          WorkoutSetDraft(weight: 12.25, reps: 8, completed: true),
          WorkoutSetDraft(weight: 15, reps: 8),
        ],
      ),
    ],
  );

  test('草稿保留完成组，模板和复制历史清除实际勾选', () async {
    final id = await repo.saveSession(draft(), complete: false);
    expect(
      (await repo.loadSessionDraft(id))!.exercises.single.sets.first.completed,
      true,
    );
    expect(await db.recordDao.all(), isEmpty);
    await repo.saveSession(draft(id: id), complete: true);
    final copied = await repo.createDraftFromSession(
      habitId: 'lean_body',
      date: '2026-12-02',
      sourceSessionId: id,
    );
    expect(
      (await repo.loadSessionDraft(copied))!.exercises.single.sets
          .every((s) => !s.completed),
      true,
    );
    final template = await repo.saveTemplate(
      WorkoutTemplateDraft(name: '模板', exercises: draft().exercises),
    );
    final fromTemplate = await repo.createDraftFromTemplate(
      habitId: 'lean_body',
      date: '2026-12-02',
      templateId: template,
    );
    expect(
      (await repo.loadSessionDraft(fromTemplate))!.exercises.single.sets
          .every((s) => !s.completed),
      true,
    );
  });

  test('同日多场、改日期、退回草稿和删除同步日级记录', () async {
    final a = await repo.saveSession(draft(), complete: true);
    final b = await repo.saveSession(draft(), complete: true);
    expect((await db.recordDao.all()).length, 1);
    await repo.deleteSession(a);
    expect((await db.recordDao.all()).length, 1);
    await repo.saveSession(draft(id: b, date: '2026-11-30'), complete: true);
    expect(await db.recordDao.byDate('2026-12-01'), isEmpty);
    expect((await db.recordDao.byDate('2026-11-30')).length, 1);
    await repo.saveSession(draft(id: b, date: '2026-11-30'), complete: false);
    expect(await db.recordDao.all(), isEmpty);
  });

  test('拒绝空详细训练以及负数输入，不破坏已有记录', () async {
    final empty = WorkoutSessionDraft(
      habitId: 'lean_body',
      date: '2026-12-01',
      name: '空',
      mode: 'detail',
      status: 'draft',
    );
    await expectLater(
      repo.saveSession(empty, complete: true),
      throwsArgumentError,
    );
    final negative = empty.copyWith(
      exercises: const [
        WorkoutExerciseDraft(
          name: '卧推',
          mode: WorkoutExerciseMode.weight,
          sets: [WorkoutSetDraft(weight: -1, reps: 8, completed: true)],
        ),
      ],
    );
    await expectLater(
      repo.saveSession(negative, complete: true),
      throwsArgumentError,
    );
    expect(await db.recordDao.all(), isEmpty);
  });

  test('早睡和计量项不能绑定；重复绑定不复制旧记录', () async {
    await expectLater(
      repo.bindHabit('sleep_early', '2026-12-01'),
      throwsArgumentError,
    );
    await expectLater(
      repo.bindHabit('water', '2026-12-01'),
      throwsArgumentError,
    );
    await db.recordDao.upsert(
      const DailyRecord(
        habitId: 'lean_body',
        date: '2026-11-30',
        recordedAt: '2026-11-30T10:00:00',
        status: RecordStatus.success,
      ),
    );
    await repo.bindHabit('lean_body', '2026-12-01');
    await repo.bindHabit('lean_body', '2026-12-01');
    expect((await repo.watchSessions('lean_body').first).length, 1);
  });

  test('切换和停用保留旧安排，启用前仍按普通打卡统计', () async {
    final original = Habit.fromRow(
      (await db.habitDao.getAll()).firstWhere((h) => h.id == 'lean_body'),
    );
    final other = Habit(
      id: 'fitness2',
      name: '运动',
      type: HabitType.active,
      isRequired: false,
      enabled: true,
      sensitive: false,
      sortOrder: 9,
      createdAt: '2026-11-01',
      updatedAt: '2026-11-01',
    );
    await db.habitDao.save(other);
    await repo.bindHabit('lean_body', '2026-11-20');
    await repo.saveSchedule(
      habitId: 'lean_body',
      mode: WorkoutScheduleMode.weekdays,
      weekdays: {1, 3, 5},
      effectiveFrom: '2026-11-20',
    );
    await repo.setRestDay(habitId: 'lean_body', date: '2026-11-23');
    await repo.bindHabit('fitness2', '2026-12-01');
    final rows = await repo.watchScheduleRows('lean_body').first;
    final rule = WorkoutParticipation(
      habitId: 'lean_body',
      enabledAt: rows.first.effectiveFrom,
      versions: rows.map(WorkoutScheduleVersion.fromRow).toList(),
      restDates: {'2026-11-23'},
    );
    expect(rule.participatesOn('2026-11-19'), true);
    expect(rule.participatesOn('2026-11-23'), false);
    expect(rule.participatesOn('2026-11-25'), true);
    expect(rule.versionFor('2026-12-01')!.mode, WorkoutScheduleMode.standard);
    final history = computeWeekStability(
      habits: [original.copyWith(enabled: true, createdAt: '2026-11-01')],
      records: [],
      today: '2026-11-19',
      length: 1,
      workouts: {'lean_body': rule},
    );
    expect(history.total, 1);
    await repo.unbind();
    expect(await repo.binding(), isNull);
    expect(
      (await repo.watchScheduleRows('fitness2').first).last.mode,
      'standard',
    );
  });

  test('最近表现按模式和重量口径区分，保留小数精度', () async {
    await repo.saveSession(
      draft(date: '2026-11-28', unit: 'kg/只'),
      complete: true,
    );
    await repo.saveSession(
      draft(date: '2026-11-29', unit: 'kg/合计'),
      complete: true,
    );
    await repo.saveSession(
      draft(mode: WorkoutExerciseMode.reps, unit: 'kg'),
      complete: true,
    );
    final values = await repo.lastPerformance('lean_body');
    expect(values.length, 3);
    expect(
      values[workoutExerciseKey('卧推', WorkoutExerciseMode.weight, 'kg/只')],
      contains('12.25kg/只'),
    );
    expect(
      values[workoutExerciseKey('卧推', WorkoutExerciseMode.weight, 'kg/合计')],
      isNotNull,
    );
  });

  test('训练摘要只计实际完成的动作和组', () async {
    final id = await repo.saveSession(draft(), complete: true);
    final summary = (await repo.watchSessionSummaries('lean_body').first)[id]!;
    expect(summary.exercises, 1);
    expect(summary.sets, 1);
  });

  test('真实 SQLite 导出恢复保留训练、模板、休息和停用历史', () async {
    await repo.bindHabit('lean_body', '2026-11-20');
    await repo.setRestDay(habitId: 'lean_body', date: '2026-11-23');
    final id = await repo.saveSession(draft(), complete: true);
    final template = await repo.saveTemplate(
      WorkoutTemplateDraft(name: '模板', exercises: draft().exercises),
    );
    await repo.unbind();
    final maintenance = LocalMaintenanceRepository(db);
    final json = await maintenance.exportJson();
    await maintenance.clearAllData();
    await maintenance.importJson(json);
    expect(
      (await repo.loadSessionDraft(id))!.exercises.single.sets.first.completed,
      true,
    );
    expect(
      (await repo.loadTemplateDraft(template))!
          .exercises
          .single
          .sets
          .first
          .weight,
      12.25,
    );
    expect(
      (await repo.watchRestDays('lean_body').first).single.date,
      '2026-11-23',
    );
    expect(
      (await repo.watchScheduleRows('lean_body').first).last.mode,
      'standard',
    );
    expect(await repo.binding(), isNull);
  });

  test('同一生效日期重复修改安排以最后一次为准', () async {
    await repo.saveSchedule(
      habitId: 'lean_body',
      mode: WorkoutScheduleMode.weekdays,
      weekdays: {1},
      effectiveFrom: todayYmd(),
    );
    await repo.saveSchedule(
      habitId: 'lean_body',
      mode: WorkoutScheduleMode.weekdays,
      weekdays: {2},
      effectiveFrom: todayYmd(),
    );
    final versions = await repo.watchScheduleRows('lean_body').first;
    expect(versions.length, 1);
    expect(weekdaySet(versions.single.weekdays), {2});
  });

  test('Provider 同时保留当前项目和已停用项目的历史规则', () async {
    await repo.bindHabit('lean_body', '2026-11-20');
    await repo.saveSchedule(
      habitId: 'lean_body',
      mode: WorkoutScheduleMode.weekdays,
      weekdays: {1, 3, 5},
      effectiveFrom: '2026-11-20',
    );
    await repo.setRestDay(habitId: 'lean_body', date: '2026-11-23');
    await repo.unbind();
    final container = ProviderContainer(
      overrides: [workoutRepositoryProvider.overrideWithValue(repo)],
    );
    addTearDown(container.dispose);
    await container.read(allWorkoutSchedulesProvider.future);
    await container.read(allWorkoutRestDaysProvider.future);
    await container.read(workoutBindingRowProvider.future);
    final rules = container.read(workoutParticipationsProvider);
    expect(rules['lean_body']!.participatesOn('2026-11-23'), false);
    expect(rules['lean_body']!.participatesOn('2026-11-19'), true);
    expect(
      rules['lean_body']!.versionFor(todayYmd())!.mode,
      WorkoutScheduleMode.standard,
    );
  });
}
