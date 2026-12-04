import 'package:drift/drift.dart';

import '../../core/constants.dart';
import '../../core/date_utils.dart';
import 'connection.dart';
import 'daos/habit_dao.dart';
import 'daos/record_dao.dart';
import 'daos/settings_dao.dart';
import 'migration_backup.dart';
import 'tables.dart';

part 'database.g.dart';

@DriftDatabase(
  tables: [
    Habits,
    DailyRecords,
    AppSettings,
    WorkoutBindings,
    WorkoutSchedules,
    WorkoutRestDays,
    WorkoutSessions,
    WorkoutExercises,
    WorkoutSets,
    WorkoutTemplates,
    WorkoutTemplateExercises,
    WorkoutTemplateSets,
    WorkoutProjects,
    WorkoutProjectChecks,
  ],
  daos: [HabitDao, RecordDao, SettingsDao],
)
class AppDatabase extends _$AppDatabase {
  AppDatabase(super.e);

  /// 打开应用私有目录下的 SQLite 文件。
  AppDatabase.open() : super(openAppConnection());

  @override
  int get schemaVersion => 5;

  @override
  MigrationStrategy get migration {
    return MigrationStrategy(
      onCreate: (m) async {
        await m.createAll();
        await seedDefaults();
      },
      onUpgrade: (m, from, to) async {
        await _backupBeforeMigration(from);
        if (from < 3) {
          if (from < 2) {
            await m.addColumn(appSettings, appSettings.periodicReminderEnabled);
          }
          await m.createTable(workoutBindings);
          await m.createTable(workoutSchedules);
          await m.createTable(workoutRestDays);
          await m.createTable(workoutSessions);
          await m.createTable(workoutExercises);
          await m.createTable(workoutSets);
          await m.createTable(workoutTemplates);
          await m.createTable(workoutTemplateExercises);
          await m.createTable(workoutTemplateSets);
        }
        if (from < 4) {
          await m.createTable(workoutProjects);
          await seedWorkoutProjects();
        }
        if (from < 5) {
          await m.createTable(workoutProjectChecks);
        }
      },
      beforeOpen: (details) async {
        await customStatement('PRAGMA foreign_keys = ON');
      },
    );
  }

  /// 迁移前导出旧数据为 JSON 备份（仅移动端落盘）。
  Future<void> _backupBeforeMigration(int fromVersion) async {
    try {
      final habitRows = await customSelect('SELECT * FROM habits').get();
      final recordRows = await customSelect('SELECT * FROM records').get();
      final settingRows = await customSelect('SELECT * FROM app_settings')
          .get();
      final workout = <String, dynamic>{};
      if (fromVersion >= 3) {
        for (final entry in {
          'schedules': 'workout_schedules',
          'restDays': 'workout_rest_days',
          'sessions': 'workout_sessions',
          'exercises': 'workout_exercises',
          'sets': 'workout_sets',
          'templates': 'workout_templates',
          'templateExercises': 'workout_template_exercises',
          'templateSets': 'workout_template_sets',
          if (fromVersion >= 4) 'projects': 'workout_projects',
          if (fromVersion >= 5) 'projectChecks': 'workout_project_checks',
        }.entries) {
          workout[entry.key] = (await customSelect(
            'SELECT * FROM ${entry.value}',
          ).get()).map((row) => Map<String, dynamic>.from(row.data)).toList();
        }
        final bindings = await customSelect('SELECT * FROM workout_bindings')
            .get();
        if (bindings.isNotEmpty) workout['binding'] = bindings.first.data;
      }
      await writePreMigrationBackup(
        fromVersion: fromVersion,
        data: <String, dynamic>{
          'format': 'livebetter',
          'version': fromVersion >= 5
              ? 5
              : fromVersion >= 4
              ? 4
              : fromVersion >= 3
              ? 3
              : 1,
          if (workout.isNotEmpty) 'workout': workout,
          'exportedAt': DateTime.now().toUtc().toIso8601String(),
          'habits': habitRows
              .map((row) => Map<String, dynamic>.from(row.data))
              .toList(growable: false),
          'records': recordRows
              .map((row) => Map<String, dynamic>.from(row.data))
              .toList(growable: false),
          'settings': settingRows.isEmpty
              ? null
              : Map<String, dynamic>.from(settingRows.first.data),
        },
      );
    } catch (_) {
      // 备份失败不阻塞迁移。
    }
  }

  /// 首次启动写入默认 5 项与默认设置；清除数据后同样复用。
  Future<void> seedDefaults() async {
    final today = todayYmd();
    final now = nowIso();

    await batch((batch) {
      batch.insertAll(habits, [
        HabitsCompanion.insert(
          id: HabitIds.sleepEarly,
          name: '早睡',
          type: 'active',
          createdAt: today,
          updatedAt: now,
          isRequired: const Value(1),
          targetTime: const Value(kDefaultSleepTarget),
          sortOrder: const Value(1),
        ),
        HabitsCompanion.insert(
          id: HabitIds.noFap,
          name: '禁飞',
          type: 'passive',
          createdAt: today,
          updatedAt: now,
          alias: const Value('自律项'),
          sensitive: const Value(1),
          sortOrder: const Value(2),
        ),
        HabitsCompanion.insert(
          id: HabitIds.noBuffet,
          name: '不吃自助',
          type: 'passive',
          createdAt: today,
          updatedAt: now,
          sortOrder: const Value(3),
        ),
        HabitsCompanion.insert(
          id: HabitIds.leanBody,
          name: '薄肌打造',
          type: 'active',
          createdAt: today,
          updatedAt: now,
          enabled: const Value(0),
          sortOrder: const Value(4),
        ),
        HabitsCompanion.insert(
          id: HabitIds.water,
          name: '喝水',
          type: 'meter',
          createdAt: today,
          updatedAt: now,
          goal: const Value(8),
          unit: const Value('杯'),
          step: const Value(1),
          sortOrder: const Value(5),
        ),
      ]);
      batch.insert(appSettings, AppSettingsCompanion.insert());
    });
    await seedWorkoutProjects();
  }

  Future<void> seedWorkoutProjects() async {
    const presets = [
      ('bench_press', '卧推', 'weight', 'kg/合计'),
      ('squat', '深蹲', 'weight', 'kg/合计'),
      ('push_up', '俯卧撑', 'reps', null),
      ('plank', '平板支撑', 'time', null),
      ('running', '跑步', 'cardio', null),
      ('cycling', '骑行', 'cardio', null),
    ];
    for (var i = 0; i < presets.length; i++) {
      final row = presets[i];
      await into(workoutProjects).insert(
        WorkoutProjectsCompanion.insert(
          id: row.$1,
          name: row.$2,
          mode: row.$3,
          unit: Value(row.$4),
          sortOrder: Value(i),
        ),
      );
    }
  }
}
