import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:livebetter/data/db/database.dart';
import 'package:livebetter/core/providers.dart';
import 'package:livebetter/data/providers.dart';
import 'package:livebetter/data/repositories/local/local_habit_repository.dart';
import 'package:livebetter/data/repositories/local/local_maintenance_repository.dart';
import 'package:livebetter/data/repositories/local/local_workout_repository.dart';
import 'package:livebetter/data/repositories/workout_repository.dart';
import 'package:livebetter/domain/workout/workout_review.dart';
import 'package:livebetter/domain/workout/workout_rules.dart';
import 'package:livebetter/features/records/records_providers.dart';
import 'package:livebetter/features/today/today_providers.dart';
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

  test('快捷完成每点加一，连续点击不丢失，计划与已勾选明细保持原值', () async {
    await repo.bindHabit('lean_body', '2026-12-01');
    final detail = await repo.saveSession(
      const WorkoutSessionDraft(
        habitId: 'lean_body',
        date: '2026-12-03',
        name: '计划',
        mode: 'detail',
        status: 'draft',
        exercises: [
          WorkoutExerciseDraft(
            name: '卧推',
            mode: WorkoutExerciseMode.weight,
            unit: 'kg/合计',
            sets: [
              WorkoutSetDraft(reps: 8, completed: true),
              WorkoutSetDraft(reps: 8, completed: true),
              WorkoutSetDraft(reps: 8),
            ],
          ),
        ],
      ),
      complete: false,
    );
    final ids = await Future.wait(
      List.generate(
        3,
        (_) => repo.incrementProjectCompletion(
          habitId: 'lean_body',
          date: '2026-12-03',
          projectId: 'bench_press',
        ),
      ),
    );
    expect(ids.toSet().length, 1);
    final key = workoutExerciseKey('卧推', WorkoutExerciseMode.weight, 'kg/合计');
    final value = (await repo
        .watchProjectProgress('lean_body', '2026-12-03')
        .first)[key]!;
    expect(value.plannedRepetitions, 24);
    expect(value.completedRepetitions, 19);
    expect(value.completedSets, 2);
    expect((await repo.watchSessions('lean_body').first).length, 2);
    expect((await db.recordDao.byDate('2026-12-03')).length, 1);
    expect(
      (await repo.loadSessionDraft(detail))!
          .exercises
          .single
          .sets
          .last
          .completed,
      false,
    );
    final quick = (await repo.findSession(ids.first))!;
    expect(quick.mode, 'quick');
    expect(quick.note, '快捷完成3次');
    expect(quick.durationSeconds, isNull);
    expect(await repo.watchResults().first, isEmpty);
    await repo.undoProjectCompletion(ids.first);
    expect(
      (await repo.watchProjectProgress('lean_body', '2026-12-03').first)[key]!
          .completedRepetitions,
      18,
    );
    await repo.undoProjectCompletion(ids.first);
    await repo.undoProjectCompletion(ids.first);
    expect(
      (await repo.watchProjectProgress('lean_body', '2026-12-03').first)[key]!
          .completedRepetitions,
      16,
    );
    expect(await repo.findSession(ids.first), isNull);
    expect(await db.recordDao.byDate('2026-12-03'), isEmpty);
    expect(
      await repo.watchProjectProgress('lean_body', '2026-12-04').first,
      isEmpty,
    );
  });

  test('计时与有氧可直接加一，不生成未知时长距离，删除后回滚', () async {
    await repo.bindHabit('lean_body', '2026-12-01');
    final running = await repo.incrementProjectCompletion(
      habitId: 'lean_body',
      date: '2026-12-03',
      projectId: 'running',
    );
    await repo.incrementProjectCompletion(
      habitId: 'lean_body',
      date: '2026-12-03',
      projectId: 'plank',
    );
    final key = workoutExerciseKey('跑步', WorkoutExerciseMode.cardio, null);
    expect(
      await repo.findProjectSession('lean_body', '2026-12-03', key),
      running,
    );
    final progress = (await repo
        .watchProjectProgress('lean_body', '2026-12-03')
        .first)[key]!;
    expect(progress.labels(WorkoutExerciseMode.cardio), (
      planned: '计划未设',
      completed: '完成1次',
    ));
    expect((await repo.findSession(running))!.durationSeconds, isNull);
    expect((await repo.loadSessionDraft(running))!.exercises, isEmpty);
    await repo.deleteSession(running);
    expect(
      (await repo.watchProjectProgress('lean_body', '2026-12-03').first)
          .containsKey(key),
      false,
    );
    expect((await db.recordDao.byDate('2026-12-03')).length, 1);
  });

  test('快捷计数随备份恢复，修改日期和删除项目不丢历史，撤销定位原记录', () async {
    await repo.bindHabit('lean_body', '2026-12-01');
    final id = await repo.incrementProjectCompletion(
      habitId: 'lean_body',
      date: '2026-12-03',
      projectId: 'push_up',
    );
    await repo.incrementProjectCompletion(
      habitId: 'lean_body',
      date: '2026-12-03',
      projectId: 'push_up',
    );
    final maintenance = LocalMaintenanceRepository(db);
    final backup = await maintenance.exportJson();
    await maintenance.clearAllData();
    await maintenance.importJson(backup);
    final key = workoutExerciseKey('俯卧撑', WorkoutExerciseMode.reps, null);
    expect(
      (await repo.watchProjectProgress('lean_body', '2026-12-03').first)[key]!
          .completedRepetitions,
      2,
    );
    final session = (await repo.loadSessionDraft(id))!;
    await repo.saveSession(
      session.copyWith(date: '2026-12-02'),
      complete: true,
    );
    expect(
      await repo.watchProjectProgress('lean_body', '2026-12-03').first,
      isEmpty,
    );
    expect(
      (await repo.watchProjectProgress('lean_body', '2026-12-02').first)[key]!
          .completedRepetitions,
      2,
    );
    await repo.deleteProject('push_up');
    await repo.undoProjectCompletion(id);
    expect(
      (await repo.watchProjectProgress('lean_body', '2026-12-02').first)[key]!
          .completedRepetitions,
      1,
    );
    await repo.undoProjectCompletion(id);
    expect(
      await repo.watchProjectProgress('lean_body', '2026-12-02').first,
      isEmpty,
    );
    expect(await db.select(db.workoutProjectChecks).get(), isEmpty);
  });

  test('v4 数据库升级增加快捷计数表且保留个人项目与原训练', () async {
    await db.close();
    final directory = await Directory.systemTemp.createTemp(
      'livebetter_quick_counter_',
    );
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/v4.sqlite');
    db = AppDatabase(NativeDatabase(file));
    repo = LocalWorkoutRepository(db);
    await db.habitDao.getAll();
    final project = await repo.saveProject(
      name: '游泳',
      mode: WorkoutExerciseMode.cardio,
    );
    final session = await repo.saveSession(
      WorkoutSessionDraft(
        habitId: 'lean_body',
        date: '2026-12-03',
        name: '旧训练',
        mode: 'quick',
        status: 'done',
      ),
      complete: true,
    );
    await db.customStatement('DROP TABLE workout_project_checks');
    await db.customStatement('PRAGMA user_version = 4');
    await db.close();
    db = AppDatabase(NativeDatabase(file));
    repo = LocalWorkoutRepository(db);
    expect(
      (await repo.watchProjects().first).map((row) => row.id),
      contains(project),
    );
    expect((await repo.findSession(session))!.name, '旧训练');
    expect(await db.select(db.workoutProjectChecks).get(), isEmpty);
    await db.close();
  });

  test('今日项目进度累计计划与勾选次数，按日期、模式、重量口径隔离并可续记草稿', () async {
    WorkoutSessionDraft session(String date, String? unit) =>
        WorkoutSessionDraft(
          habitId: 'lean_body',
          date: date,
          name: '今日计划',
          mode: 'detail',
          status: 'draft',
          exercises: [
            WorkoutExerciseDraft(
              name: '卧推',
              mode: WorkoutExerciseMode.weight,
              unit: unit,
              sets: const [
                WorkoutSetDraft(reps: 8, completed: true),
                WorkoutSetDraft(reps: 8),
                WorkoutSetDraft(reps: 8),
              ],
            ),
          ],
        );
    final id = await repo.saveSession(
      session('2026-12-03', null),
      complete: false,
    );
    await repo.saveSession(session('2026-12-02', null), complete: true);
    final completedId = await repo.saveSession(
      session('2026-12-03', 'kg/只'),
      complete: true,
    );
    final key = workoutExerciseKey('卧推', WorkoutExerciseMode.weight, 'kg');
    var progress = (await repo
        .watchProjectProgress('lean_body', '2026-12-03')
        .first)[key]!;
    expect(progress.plannedSets, 3);
    expect(progress.completedSets, 1);
    expect(progress.plannedRepetitions, 24);
    expect(progress.completedRepetitions, 8);
    expect(await repo.findProjectSession('lean_body', '2026-12-03', key), id);
    expect(
      await repo.findProjectSession('lean_body', '2026-12-04', key),
      isNull,
    );
    expect(
      await repo.findProjectSession(
        'lean_body',
        '2026-12-03',
        workoutExerciseKey('卧推', WorkoutExerciseMode.weight, 'kg/只'),
      ),
      completedId,
    );
    await repo.saveSession(
      (await repo.loadSessionDraft(id))!.copyWith(
        exercises: [
          WorkoutExerciseDraft(
            name: '卧推',
            mode: WorkoutExerciseMode.weight,
            sets: const [
              WorkoutSetDraft(reps: 8, completed: true),
              WorkoutSetDraft(reps: 8, completed: true),
              WorkoutSetDraft(reps: 8),
            ],
          ),
        ],
      ),
      complete: false,
    );
    progress = (await repo
        .watchProjectProgress('lean_body', '2026-12-03')
        .first)[key]!;
    expect(progress.completedRepetitions, 16);
    await repo.deleteSession(id);
    expect(
      (await repo.watchProjectProgress('lean_body', '2026-12-03').first)
          .containsKey(key),
      false,
    );
  });

  WorkoutSessionDraft draft({
    String date = '2026-12-01',
    String unit = 'kg/只',
    bool checked = true,
    WorkoutExerciseMode mode = WorkoutExerciseMode.weight,
  }) => WorkoutSessionDraft(
    habitId: 'lean_body',
    date: date,
    name: '上肢训练',
    mode: 'detail',
    status: 'draft',
    exercises: [
      WorkoutExerciseDraft(
        name: '卧推',
        mode: mode,
        unit: unit,
        sets: [
          WorkoutSetDraft(
            weight: 12.5,
            reps: 8,
            completed: checked,
            durationSeconds: mode == WorkoutExerciseMode.cardio ? 60 : null,
            distanceMeters: mode == WorkoutExerciseMode.cardio ? 1500 : null,
          ),
          const WorkoutSetDraft(weight: 100, reps: 8),
        ],
      ),
    ],
  );

  test('个人项目库持久保存，按名称模式单位去重，编辑删除不改写记录与计划', () async {
    final defaults = await repo.watchProjects().first;
    expect(defaults.map((r) => r.name), containsAll(['卧推', '深蹲', '跑步', '骑行']));
    final id = await repo.saveProject(
      name: '  哑铃卧推  ',
      mode: WorkoutExerciseMode.weight,
      unit: 'kg/只',
    );
    await expectLater(
      repo.saveProject(
        name: '哑铃卧推',
        mode: WorkoutExerciseMode.weight,
        unit: 'kg/只',
      ),
      throwsArgumentError,
    );
    await expectLater(
      repo.saveProject(name: '', mode: WorkoutExerciseMode.time),
      throwsArgumentError,
    );
    final session = await repo.saveSession(draft(), complete: true);
    final plan = await repo.saveTemplate(
      WorkoutTemplateDraft(name: '上肢计划', exercises: draft().exercises),
    );
    await repo.saveProject(
      id: id,
      name: '哑铃推举',
      mode: WorkoutExerciseMode.weight,
      unit: 'kg/合计',
    );
    expect(
      (await LocalWorkoutRepository(
        db,
      ).watchProjects().first).singleWhere((r) => r.id == id).name,
      '哑铃推举',
    );
    await repo.deleteProject(id);
    expect((await repo.loadSessionDraft(session))!.exercises.single.name, '卧推');
    expect((await repo.loadTemplateDraft(plan))!.exercises.single.unit, 'kg/只');
  });

  test('项目库随备份恢复，主动清空的列表不会重新生成默认项', () async {
    final maintenance = LocalMaintenanceRepository(db);
    final custom = await repo.saveProject(
      name: '游泳',
      mode: WorkoutExerciseMode.cardio,
    );
    final backup = await maintenance.exportJson();
    expect(jsonDecode(backup)['version'], 5);
    await maintenance.clearAllData();
    await maintenance.importJson(backup);
    expect(
      (await repo.watchProjects().first).map((p) => p.id),
      contains(custom),
    );
    for (final project in await repo.watchProjects().first) {
      await repo.deleteProject(project.id);
    }
    final emptyBackup = await maintenance.exportJson();
    await maintenance.clearAllData();
    await maintenance.importJson(emptyBackup);
    expect(await repo.watchProjects().first, isEmpty);
  });

  test('旧版备份没有项目库时补默认项目，保留原有训练计划与记录', () async {
    final maintenance = LocalMaintenanceRepository(db);
    final session = await repo.saveSession(draft(), complete: true);
    final plan = await repo.saveTemplate(
      WorkoutTemplateDraft(name: '原计划', exercises: draft().exercises),
    );
    final old =
        jsonDecode(await maintenance.exportJson()) as Map<String, dynamic>;
    old['version'] = 3;
    (old['workout'] as Map).remove('projects');
    await maintenance.importJson(jsonEncode(old));
    expect((await repo.watchProjects().first).length, 6);
    expect(await repo.findSession(session), isNotNull);
    expect((await repo.loadTemplateDraft(plan))!.name, '原计划');
  });

  test('结果只读已结束训练的完成组，月度去重天数并分开重量口径', () async {
    await repo.saveSession(draft(), complete: true);
    await repo.saveSession(draft(unit: 'kg/合计'), complete: true);
    await repo.saveSession(draft(checked: true), complete: false);
    await repo.saveSession(draft(date: '2026-11-30'), complete: true);
    await repo.quickRecord(
      habitId: 'lean_body',
      date: '2026-12-01',
      durationMinutes: 2,
    );
    final review = WorkoutReview(
      sessions: await repo.watchAllSessions().first,
      results: await repo.watchResults().first,
      year: 2026,
      month: 12,
      today: '2026-12-03',
    );
    expect(review.trainingDays, 1);
    expect(review.training.length, 3);
    expect(review.completed.length, 2);
    expect(review.durationSeconds, 120);
    expect(review.byExercise.length, 2);
    expect(review.byExercise.keys.map((k) => k.unit).toSet(), {
      'kg/只',
      'kg/合计',
    });
    expect(workoutResultLabel(review.completed.first), contains('12.5'));
    expect(
      workoutResultLabel(bestWorkoutResult(review.completed)),
      isNot(contains('100')),
    );
  });

  test('有氧距离与时长取完成组，删除和退回草稿会更新结果', () async {
    final id = await repo.saveSession(
      draft(mode: WorkoutExerciseMode.cardio),
      complete: true,
    );
    var results = await repo.watchResults().first;
    final review = WorkoutReview(
      sessions: await repo.watchAllSessions().first,
      results: results,
      year: 2026,
      month: 12,
      today: '2026-12-03',
    );
    expect(review.distanceMeters, 1500);
    expect(review.durationSeconds, 60);
    await repo.saveSession((await repo.loadSessionDraft(id))!, complete: false);
    results = await repo.watchResults().first;
    expect(results, isEmpty);
  });

  test('健康回顾按日期排除训练，停用后恢复普通打卡且不重算历史', () async {
    await db.customStatement("UPDATE habits SET created_at = '2026-11-01'");
    await repo.bindHabit('lean_body', '2026-11-01');
    await repo.saveSession(draft(), complete: true);
    final container = ProviderContainer(
      overrides: [
        habitRepositoryProvider.overrideWithValue(
          LocalHabitRepository(db.habitDao),
        ),
        workoutRepositoryProvider.overrideWithValue(repo),
        todayDateProvider.overrideWith((ref) => '2026-12-03'),
        recordsMonthProvider.overrideWith((ref) => DateTime(2026, 12)),
      ],
    );
    addTearDown(container.dispose);
    await container.read(habitsProvider.future);
    await container.read(allWorkoutSessionsProvider.future);
    await container.read(workoutBindingRowProvider.future);
    await container.read(allWorkoutSchedulesProvider.future);
    await container.read(allWorkoutRestDaysProvider.future);
    expect(
      container.read(healthHabitsProvider).map((h) => h.id),
      isNot(contains('lean_body')),
    );
    expect(
      container.read(healthHabitsProvider).map((h) => h.id),
      contains('sleep_early'),
    );
    await repo.unbind();
    await repo.saveSchedule(
      habitId: 'lean_body',
      mode: WorkoutScheduleMode.standard,
      weekdays: {},
      effectiveFrom: '2026-12-03',
    );
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(
      container.read(healthHabitsProvider).map((h) => h.id),
      contains('lean_body'),
    );
    final policy = container.read(healthWorkoutPoliciesProvider)['lean_body']!;
    expect(policy.participatesOn('2026-12-01'), false);
    expect(policy.participatesOn('2026-12-03'), true);
    expect((await repo.watchAllSessions().first).single.status, 'done');
  });

  test('v3 数据库升级只增加项目库，原训练、计划和记录不丢失', () async {
    await db.close();
    final directory = await Directory.systemTemp.createTemp(
      'livebetter_projects_',
    );
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/v3.sqlite');
    db = AppDatabase(NativeDatabase(file));
    repo = LocalWorkoutRepository(db);
    await db.habitDao.getAll();
    final session = await repo.saveSession(draft(), complete: true);
    final plan = await repo.saveTemplate(
      WorkoutTemplateDraft(name: '保留计划', exercises: draft().exercises),
    );
    await db.customStatement('DROP TABLE workout_project_checks');
    await db.customStatement('DROP TABLE workout_projects');
    await db.customStatement('PRAGMA user_version = 3');
    await db.close();
    db = AppDatabase(NativeDatabase(file));
    repo = LocalWorkoutRepository(db);
    expect((await repo.watchProjects().first).length, 6);
    expect((await repo.findSession(session))!.status, 'done');
    expect((await repo.loadTemplateDraft(plan))!.name, '保留计划');
    expect((await db.recordDao.all()).length, 1);
    await db.close();
    // tearDown 再次关闭已经完成的连接是幂等的。
  });
}
