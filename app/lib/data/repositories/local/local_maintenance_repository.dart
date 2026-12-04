import 'package:drift/drift.dart';

import '../../backup/backup_codec.dart';
import '../../db/database.dart';
import '../../models/models.dart';
import '../maintenance_repository.dart';

/// 本地数据维护：清除、JSON 导入导出。
class LocalMaintenanceRepository implements MaintenanceRepository {
  LocalMaintenanceRepository(this._db);

  final AppDatabase _db;

  @override
  Future<void> clearAllData() async {
    await _db.transaction(() async {
      await _deleteWorkoutData();
      await _db.delete(_db.dailyRecords).go();
      await _db.delete(_db.habits).go();
      await _db.delete(_db.appSettings).go();
      await _db.seedDefaults();
    });
  }

  @override
  Future<String> exportJson() async {
    final habitRows = await _db.habitDao.getAll();
    final recordRows = await _db.recordDao.all();
    final settingsRow = await _db.settingsDao.find();
    return encodeBackup(
      habits: habitRows.map(Habit.fromRow).toList(growable: false),
      records: recordRows.map(DailyRecord.fromRow).toList(growable: false),
      settings: settingsRow == null
          ? null
          : AppSettingsData.fromRow(settingsRow),
      workout: await _exportWorkout(),
    );
  }

  @override
  Future<ImportSummary> importJson(String source) async {
    final payload = decodeBackup(source);
    await _db.transaction(() async {
      await _deleteWorkoutData();
      await _db.delete(_db.dailyRecords).go();
      await _db.delete(_db.habits).go();
      await _db.delete(_db.appSettings).go();
      for (final habit in payload.habits) {
        await _db.into(_db.habits).insert(habit.toCompanion());
      }
      for (final record in payload.records) {
        await _db.into(_db.dailyRecords).insert(record.toCompanion());
      }
      final settings = payload.settings;
      if (settings == null) {
        await _db.into(_db.appSettings).insert(AppSettingsCompanion.insert());
      } else {
        await _db.settingsDao.save(settings);
      }
      await _insertWorkout(payload.workout);
    });
    return ImportSummary(
      habits: payload.habits.length,
      records: payload.records.length,
      skippedHabits: payload.skippedHabits,
      skippedRecords: payload.skippedRecords,
    );
  }

  Future<WorkoutBackup> _exportWorkout() async {
    final checks = await _db.select(_db.workoutProjectChecks).get();
    final projects = await _db.select(_db.workoutProjects).get();
    final binding = await _db.select(_db.workoutBindings).getSingleOrNull();
    final schedules = await _db.select(_db.workoutSchedules).get();
    final restDays = await _db.select(_db.workoutRestDays).get();
    final sessions = await _db.select(_db.workoutSessions).get();
    final exercises = await _db.select(_db.workoutExercises).get();
    final sets = await _db.select(_db.workoutSets).get();
    final templates = await _db.select(_db.workoutTemplates).get();
    final templateExercises = await _db
        .select(_db.workoutTemplateExercises)
        .get();
    final templateSets = await _db.select(_db.workoutTemplateSets).get();

    return WorkoutBackup(
      projectChecks: checks
          .map(
            (row) => <String, dynamic>{
              'sessionId': row.sessionId,
              'name': row.name,
              'mode': row.mode,
              'unit': row.unit,
              'amount': row.amount,
            },
          )
          .toList(),
      projects: projects
          .map(
            (row) => <String, dynamic>{
              'id': row.id,
              'name': row.name,
              'mode': row.mode,
              'unit': row.unit,
              'sortOrder': row.sortOrder,
            },
          )
          .toList(),
      binding: binding == null
          ? null
          : <String, dynamic>{
              'habitId': binding.habitId,
              'enabledAt': binding.enabledAt,
            },
      schedules: schedules
          .map(
            (row) => <String, dynamic>{
              'habitId': row.habitId,
              'mode': row.mode,
              'weekdays': row.weekdays,
              'effectiveFrom': row.effectiveFrom,
              'createdAt': row.createdAt,
            },
          )
          .toList(growable: false),
      restDays: restDays
          .map(
            (row) => <String, dynamic>{
              'habitId': row.habitId,
              'date': row.date,
              'note': row.note,
              'createdAt': row.createdAt,
            },
          )
          .toList(growable: false),
      sessions: sessions
          .map(
            (row) => <String, dynamic>{
              'id': row.id,
              'habitId': row.habitId,
              'date': row.date,
              'name': row.name,
              'mode': row.mode,
              'status': row.status,
              'startedAt': row.startedAt,
              'endedAt': row.endedAt,
              'durationSeconds': row.durationSeconds,
              'durationSource': row.durationSource,
              'note': row.note,
              'createdAt': row.createdAt,
              'updatedAt': row.updatedAt,
            },
          )
          .toList(growable: false),
      exercises: exercises
          .map(
            (row) => <String, dynamic>{
              'id': row.id,
              'sessionId': row.sessionId,
              'name': row.name,
              'mode': row.mode,
              'unit': row.unit,
              'sortOrder': row.sortOrder,
            },
          )
          .toList(growable: false),
      sets: sets
          .map(
            (row) => <String, dynamic>{
              'id': row.id,
              'exerciseId': row.exerciseId,
              'weight': row.weight,
              'reps': row.reps,
              'durationSeconds': row.durationSeconds,
              'distanceMeters': row.distanceMeters,
              'completed': row.completed,
              'sortOrder': row.sortOrder,
            },
          )
          .toList(growable: false),
      templates: templates
          .map(
            (row) => <String, dynamic>{
              'id': row.id,
              'name': row.name,
              'createdAt': row.createdAt,
              'updatedAt': row.updatedAt,
            },
          )
          .toList(growable: false),
      templateExercises: templateExercises
          .map(
            (row) => <String, dynamic>{
              'id': row.id,
              'templateId': row.templateId,
              'name': row.name,
              'mode': row.mode,
              'unit': row.unit,
              'sortOrder': row.sortOrder,
            },
          )
          .toList(growable: false),
      templateSets: templateSets
          .map(
            (row) => <String, dynamic>{
              'id': row.id,
              'templateExerciseId': row.templateExerciseId,
              'weight': row.weight,
              'reps': row.reps,
              'durationSeconds': row.durationSeconds,
              'distanceMeters': row.distanceMeters,
              'sortOrder': row.sortOrder,
            },
          )
          .toList(growable: false),
    );
  }

  Future<void> _insertWorkout(WorkoutBackup workout) async {
    if (workout.projects == null) {
      await _db.seedWorkoutProjects();
    } else {
      for (final row in workout.projects!) {
        await _db
            .into(_db.workoutProjects)
            .insert(
              WorkoutProjectsCompanion.insert(
                id: row['id'] as String,
                name: row['name'] as String,
                mode: row['mode'] as String,
                unit: Value(row['unit'] as String?),
                sortOrder: Value(row['sortOrder'] as int),
              ),
            );
      }
    }
    for (final row in workout.templates) {
      await _db
          .into(_db.workoutTemplates)
          .insert(
            WorkoutTemplatesCompanion.insert(
              id: row['id'] as String,
              name: row['name'] as String,
              createdAt: row['createdAt'] as String,
              updatedAt: row['updatedAt'] as String,
            ),
          );
    }
    for (final row in workout.templateExercises) {
      await _db
          .into(_db.workoutTemplateExercises)
          .insert(
            WorkoutTemplateExercisesCompanion.insert(
              id: row['id'] as String,
              templateId: row['templateId'] as String,
              name: row['name'] as String,
              mode: row['mode'] as String,
              unit: Value(row['unit'] as String?),
              sortOrder: Value(row['sortOrder'] as int? ?? 0),
            ),
          );
    }
    for (final row in workout.templateSets) {
      await _db
          .into(_db.workoutTemplateSets)
          .insert(
            WorkoutTemplateSetsCompanion.insert(
              id: row['id'] as String,
              templateExerciseId: row['templateExerciseId'] as String,
              weight: Value(row['weight'] as double?),
              reps: Value(row['reps'] as int?),
              durationSeconds: Value(row['durationSeconds'] as int?),
              distanceMeters: Value(row['distanceMeters'] as int?),
              sortOrder: Value(row['sortOrder'] as int? ?? 0),
            ),
          );
    }
    final binding = workout.binding;
    if (binding != null) {
      await _db
          .into(_db.workoutBindings)
          .insert(
            WorkoutBindingsCompanion.insert(
              habitId: binding['habitId'] as String,
              enabledAt: binding['enabledAt'] as String,
            ),
          );
    }
    for (final row in workout.schedules) {
      await _db
          .into(_db.workoutSchedules)
          .insert(
            WorkoutSchedulesCompanion.insert(
              habitId: row['habitId'] as String,
              mode: row['mode'] as String,
              weekdays: Value(row['weekdays'] as int? ?? 0),
              effectiveFrom: row['effectiveFrom'] as String,
              createdAt: row['createdAt'] as String,
            ),
          );
    }
    for (final row in workout.restDays) {
      await _db
          .into(_db.workoutRestDays)
          .insert(
            WorkoutRestDaysCompanion.insert(
              habitId: row['habitId'] as String,
              date: row['date'] as String,
              note: Value(row['note'] as String?),
              createdAt: row['createdAt'] as String,
            ),
          );
    }
    for (final row in workout.sessions) {
      await _db
          .into(_db.workoutSessions)
          .insert(
            WorkoutSessionsCompanion.insert(
              id: row['id'] as String,
              habitId: row['habitId'] as String,
              date: row['date'] as String,
              name: row['name'] as String,
              mode: row['mode'] as String,
              status: row['status'] as String,
              startedAt: Value(row['startedAt'] as String?),
              endedAt: Value(row['endedAt'] as String?),
              durationSeconds: Value(row['durationSeconds'] as int?),
              durationSource: Value(row['durationSource'] as String?),
              note: Value(row['note'] as String?),
              createdAt: row['createdAt'] as String,
              updatedAt: row['updatedAt'] as String,
            ),
          );
    }
    for (final row in workout.exercises) {
      await _db
          .into(_db.workoutExercises)
          .insert(
            WorkoutExercisesCompanion.insert(
              id: row['id'] as String,
              sessionId: row['sessionId'] as String,
              name: row['name'] as String,
              mode: row['mode'] as String,
              unit: Value(row['unit'] as String?),
              sortOrder: Value(row['sortOrder'] as int? ?? 0),
            ),
          );
    }
    for (final row in workout.sets) {
      await _db
          .into(_db.workoutSets)
          .insert(
            WorkoutSetsCompanion.insert(
              id: row['id'] as String,
              exerciseId: row['exerciseId'] as String,
              weight: Value(row['weight'] as double?),
              reps: Value(row['reps'] as int?),
              durationSeconds: Value(row['durationSeconds'] as int?),
              distanceMeters: Value(row['distanceMeters'] as int?),
              completed: Value(row['completed'] as int? ?? 0),
              sortOrder: Value(row['sortOrder'] as int? ?? 0),
            ),
          );
    }
    for (final row in workout.projectChecks) {
      await _db
          .into(_db.workoutProjectChecks)
          .insert(
            WorkoutProjectChecksCompanion.insert(
              sessionId: row['sessionId'] as String,
              name: row['name'] as String,
              mode: row['mode'] as String,
              unit: Value(row['unit'] as String?),
              amount: row['amount'] as int,
            ),
          );
    }
  }

  Future<void> _deleteWorkoutData() async {
    await _db.delete(_db.workoutProjectChecks).go();
    await _db.delete(_db.workoutProjects).go();
    await _db.delete(_db.workoutSets).go();
    await _db.delete(_db.workoutExercises).go();
    await _db.delete(_db.workoutSessions).go();
    await _db.delete(_db.workoutBindings).go();
    await _db.delete(_db.workoutSchedules).go();
    await _db.delete(_db.workoutRestDays).go();
    await _db.delete(_db.workoutTemplateSets).go();
    await _db.delete(_db.workoutTemplateExercises).go();
    await _db.delete(_db.workoutTemplates).go();
  }
}
