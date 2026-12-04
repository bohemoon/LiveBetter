import 'package:drift/drift.dart';

import '../../../core/date_utils.dart';
import '../../../domain/workout/workout_rules.dart';
import '../../db/database.dart';
import '../../models/models.dart';
import '../workout_repository.dart';

/// 本地健身记录仓库。
class LocalWorkoutRepository implements WorkoutRepository {
  LocalWorkoutRepository(this._db);

  final AppDatabase _db;
  int _seq = 0;

  String _id(String prefix) =>
      '${prefix}_${DateTime.now().microsecondsSinceEpoch}_${_seq++}';

  @override
  Stream<List<WorkoutProjectRow>> watchProjects() =>
      (_db.select(_db.workoutProjects)..orderBy([
            (row) => OrderingTerm.asc(row.sortOrder),
            (row) => OrderingTerm.asc(row.id),
          ]))
          .watch();

  @override
  Future<String> saveProject({
    String? id,
    required String name,
    required WorkoutExerciseMode mode,
    String? unit,
  }) => _db.transaction(() async {
    final trimmed = name.trim();
    if (trimmed.isEmpty || trimmed.length > 30) {
      throw ArgumentError('请填写 1–30 字的项目名称');
    }
    final normalizedUnit = mode == WorkoutExerciseMode.weight
        ? (unit ?? 'kg')
        : null;
    if (normalizedUnit != null &&
        !{'kg', 'kg/只', 'kg/合计'}.contains(normalizedUnit)) {
      throw ArgumentError('不支持的重量口径');
    }
    final existing = await _db.select(_db.workoutProjects).get();
    if (existing.any(
      (row) =>
          row.id != id &&
          row.name == trimmed &&
          row.mode == mode.value &&
          row.unit == normalizedUnit,
    )) {
      throw ArgumentError('已有相同名称与记录方式的运动项目');
    }
    if (id != null && !existing.any((row) => row.id == id)) {
      throw StateError('项目已不存在');
    }
    final key = id ?? _id('project');
    final order = id == null
        ? existing.fold<int>(
                -1,
                (value, row) => row.sortOrder > value ? row.sortOrder : value,
              ) +
              1
        : existing.firstWhere((row) => row.id == id).sortOrder;
    await _db
        .into(_db.workoutProjects)
        .insertOnConflictUpdate(
          WorkoutProjectsCompanion.insert(
            id: key,
            name: trimmed,
            mode: mode.value,
            unit: Value(normalizedUnit),
            sortOrder: Value(order),
          ),
        );
    return key;
  });

  @override
  Future<void> deleteProject(String id) async {
    await (_db.delete(
      _db.workoutProjects,
    )..where((row) => row.id.equals(id))).go();
  }

  @override
  Stream<List<WorkoutSessionRow>> watchAllSessions() =>
      (_db.select(_db.workoutSessions)..orderBy([
            (row) => OrderingTerm.desc(row.date),
            (row) => OrderingTerm.desc(row.createdAt),
          ]))
          .watch();

  @override
  Future<String> incrementProjectCompletion({
    required String habitId,
    required String date,
    required String projectId,
  }) => _db.transaction(() async {
    if (!isValidYmd(date)) throw ArgumentError('日期不正确');
    if ((await binding())?.habitId != habitId) throw StateError('请先启用此项目的训练记录');
    final project = await (_db.select(
      _db.workoutProjects,
    )..where((row) => row.id.equals(projectId))).getSingleOrNull();
    if (project == null) throw StateError('运动项目已不存在');
    final key = workoutExerciseKey(
      project.name,
      WorkoutExerciseMode.parse(project.mode),
      project.unit,
    );
    final existing = await _db
        .customSelect(
          '''
      SELECT c.session_id, c.amount FROM workout_project_checks c
      JOIN workout_sessions w ON w.id = c.session_id
      WHERE w.habit_id = ? AND w.date = ? AND w.status = 'done' AND w.mode = 'quick'
        AND c.name = ? AND c.mode = ?
        AND CASE WHEN c.mode = 'weight' THEN COALESCE(c.unit, 'kg') ELSE COALESCE(c.unit, '') END = ?
      ORDER BY w.created_at DESC LIMIT 1
    ''',
          variables: [
            Variable(habitId),
            Variable(date),
            Variable(key.name),
            Variable(key.mode.value),
            Variable(key.unit ?? ''),
          ],
        )
        .getSingleOrNull();
    if (existing != null) {
      final id = existing.read<String>('session_id');
      final amount = existing.read<int>('amount') + 1;
      await (_db.update(_db.workoutProjectChecks)
            ..where((row) => row.sessionId.equals(id)))
          .write(WorkoutProjectChecksCompanion(amount: Value(amount)));
      await _updateCounterNote(id, amount);
      await _syncDay(habitId, date);
      return id;
    }
    final id = await saveSession(
      WorkoutSessionDraft(
        habitId: habitId,
        date: date,
        name: project.name,
        mode: 'quick',
        status: 'done',
        note: '快捷完成1次',
      ),
      complete: true,
    );
    await _db
        .into(_db.workoutProjectChecks)
        .insert(
          WorkoutProjectChecksCompanion.insert(
            sessionId: id,
            name: project.name,
            mode: project.mode,
            unit: Value(project.unit),
            amount: 1,
          ),
        );
    return id;
  });

  Future<void> _updateCounterNote(String id, int amount) async {
    await (_db.update(
      _db.workoutSessions,
    )..where((row) => row.id.equals(id))).write(
      WorkoutSessionsCompanion(
        note: Value('快捷完成$amount次'),
        updatedAt: Value(nowIso()),
      ),
    );
  }

  @override
  Future<void> undoProjectCompletion(String sessionId) =>
      _db.transaction(() async {
        final row = await (_db.select(
          _db.workoutProjectChecks,
        )..where((row) => row.sessionId.equals(sessionId))).getSingleOrNull();
        if (row == null) return;
        if (row.amount == 1) {
          await deleteSession(sessionId);
        } else {
          await (_db.update(
            _db.workoutProjectChecks,
          )..where((row) => row.sessionId.equals(sessionId))).write(
            WorkoutProjectChecksCompanion(amount: Value(row.amount - 1)),
          );
          await _updateCounterNote(sessionId, row.amount - 1);
        }
      });

  @override
  Stream<Map<WorkoutExerciseKey, WorkoutProjectProgress>> watchProjectProgress(
    String habitId,
    String date,
  ) => _db
      .customSelect(
        '''
      SELECT name, mode, unit_key,
        SUM(planned_sets) AS planned_sets, SUM(completed_sets) AS completed_sets,
        SUM(planned_reps) AS planned_reps, SUM(completed_reps) AS completed_reps
      FROM (
        SELECT e.name AS name, e.mode AS mode,
          CASE WHEN e.mode = 'weight' THEN COALESCE(e.unit, 'kg') ELSE COALESCE(e.unit, '') END AS unit_key,
          COUNT(s.id) AS planned_sets,
          SUM(CASE WHEN s.completed = 1 THEN 1 ELSE 0 END) AS completed_sets,
          SUM(COALESCE(s.reps, 0)) AS planned_reps,
          SUM(CASE WHEN s.completed = 1 THEN COALESCE(s.reps, 0) ELSE 0 END) AS completed_reps
        FROM workout_sessions w
        JOIN workout_exercises e ON e.session_id = w.id
        JOIN workout_sets s ON s.exercise_id = e.id
        WHERE w.habit_id = ? AND w.date = ? AND w.mode = 'detail' AND w.status IN ('draft', 'done')
        GROUP BY e.name, e.mode, unit_key
        UNION ALL
        SELECT c.name, c.mode,
          CASE WHEN c.mode = 'weight' THEN COALESCE(c.unit, 'kg') ELSE COALESCE(c.unit, '') END,
          0, CASE WHEN c.mode IN ('weight', 'reps') THEN 0 ELSE c.amount END,
          0, CASE WHEN c.mode IN ('weight', 'reps') THEN c.amount ELSE 0 END
        FROM workout_project_checks c JOIN workout_sessions w ON w.id = c.session_id
        WHERE w.habit_id = ? AND w.date = ? AND w.status = 'done'
      ) GROUP BY name, mode, unit_key
    ''',
        variables: [
          Variable(habitId),
          Variable(date),
          Variable(habitId),
          Variable(date),
        ],
        readsFrom: {
          _db.workoutSessions,
          _db.workoutExercises,
          _db.workoutSets,
          _db.workoutProjectChecks,
        },
      )
      .watch()
      .map(
        (rows) => {
          for (final row in rows)
            workoutExerciseKey(
              row.read<String>('name'),
              WorkoutExerciseMode.parse(row.read<String>('mode')),
              row.read<String>('unit_key').isEmpty
                  ? null
                  : row.read<String>('unit_key'),
            ): WorkoutProjectProgress(
              plannedSets: row.read<int>('planned_sets'),
              completedSets: row.read<int>('completed_sets'),
              plannedRepetitions: row.read<int>('planned_reps'),
              completedRepetitions: row.read<int>('completed_reps'),
            ),
        },
      );

  @override
  Future<String?> findProjectSession(
    String habitId,
    String date,
    WorkoutExerciseKey project,
  ) async {
    final row = await _db
        .customSelect(
          '''
      SELECT w.id FROM workout_sessions w
      LEFT JOIN workout_exercises e ON e.session_id = w.id
      LEFT JOIN workout_project_checks c ON c.session_id = w.id
      WHERE w.habit_id = ? AND w.date = ? AND w.status IN ('draft', 'done')
        AND ((w.mode = 'detail' AND e.name = ? AND e.mode = ?
          AND CASE WHEN e.mode = 'weight' THEN COALESCE(e.unit, 'kg') ELSE COALESCE(e.unit, '') END = ?)
        OR (w.mode = 'quick' AND c.name = ? AND c.mode = ?
          AND CASE WHEN c.mode = 'weight' THEN COALESCE(c.unit, 'kg') ELSE COALESCE(c.unit, '') END = ?))
      ORDER BY CASE WHEN w.status = 'draft' THEN 0 ELSE 1 END,
        CASE WHEN w.mode = 'detail' THEN 0 ELSE 1 END, w.created_at DESC LIMIT 1
    ''',
          variables: [
            Variable(habitId),
            Variable(date),
            Variable(project.name),
            Variable(project.mode.value),
            Variable(project.unit ?? ''),
            Variable(project.name),
            Variable(project.mode.value),
            Variable(project.unit ?? ''),
          ],
        )
        .getSingleOrNull();
    return row?.read<String>('id');
  }

  @override
  Stream<List<WorkoutResult>> watchResults() => _db
      .customSelect(
        '''
    SELECT w.id AS session_id, w.habit_id, w.date, e.name, e.mode, e.unit,
      s.weight, s.reps, s.duration_seconds, s.distance_meters
    FROM workout_sessions w
    JOIN workout_exercises e ON e.session_id = w.id
    JOIN workout_sets s ON s.exercise_id = e.id
    WHERE w.status = 'done' AND s.completed = 1
    ORDER BY w.date DESC, w.created_at DESC, e.sort_order, s.sort_order
  ''',
        readsFrom: {_db.workoutSessions, _db.workoutExercises, _db.workoutSets},
      )
      .watch()
      .map(
        (rows) => rows
            .map(
              (row) => WorkoutResult(
                sessionId: row.read<String>('session_id'),
                habitId: row.read<String>('habit_id'),
                date: row.read<String>('date'),
                name: row.read<String>('name'),
                mode: WorkoutExerciseMode.parse(row.read<String>('mode')),
                unit: row.readNullable<String>('unit'),
                weight: row.readNullable<double>('weight'),
                reps: row.readNullable<int>('reps'),
                durationSeconds: row.readNullable<int>('duration_seconds'),
                distanceMeters: row.readNullable<int>('distance_meters'),
              ),
            )
            .toList(),
      );

  @override
  Stream<WorkoutBindingRow?> watchBinding() {
    return (_db.select(_db.workoutBindings)..limit(1)).watchSingleOrNull();
  }

  @override
  Future<WorkoutBindingRow?> binding() {
    return (_db.select(_db.workoutBindings)..limit(1)).getSingleOrNull();
  }

  @override
  Future<void> bindHabit(String habitId, String date) async {
    await _db.transaction(() async {
      final habit = await (_db.select(
        _db.habits,
      )..where((h) => h.id.equals(habitId))).getSingleOrNull();
      if (habit == null || !canBindWorkout(Habit.fromRow(habit))) {
        throw ArgumentError('请选择不带时间目标的可选主动项目，早睡不能绑定健身记录');
      }
      final rows = await _db.select(_db.workoutBindings).get();
      if (rows.isNotEmpty && rows.first.habitId == habitId) return;

      if (rows.isNotEmpty) {
        await _ensureStart(rows.first);
        await _closeBinding(rows.first.habitId, date);
      }

      await _db.delete(_db.workoutBindings).go();
      await _db
          .into(_db.workoutBindings)
          .insert(
            WorkoutBindingsCompanion.insert(habitId: habitId, enabledAt: date),
          );

      await saveSchedule(
        habitId: habitId,
        mode: WorkoutScheduleMode.free,
        weekdays: {},
        effectiveFrom: date,
      );

      // 旧打卡转为“原打卡，无训练明细”的简要历史训练，可重复执行。
      final records =
          await (_db.select(_db.dailyRecords)..where(
                (row) =>
                    row.habitId.equals(habitId) &
                    row.status.equals(RecordStatus.success.value),
              ))
              .get();
      final existing = await (_db.select(
        _db.workoutSessions,
      )..where((row) => row.habitId.equals(habitId))).get();
      final dates = existing
          .where((row) => row.status == 'done')
          .map((row) => row.date)
          .toSet();
      for (final record in records) {
        if (!dates.add(record.date)) continue;
        await _db
            .into(_db.workoutSessions)
            .insert(
              WorkoutSessionsCompanion.insert(
                id: _id('ws'),
                habitId: habitId,
                date: record.date,
                name: '原打卡记录',
                mode: 'legacy',
                status: 'done',
                createdAt: record.recordedAt,
                updatedAt: record.recordedAt,
              ),
            );
      }
    });
  }

  @override
  Future<void> unbind() async {
    await _db.transaction(() async {
      final current = await binding();
      if (current != null) {
        await _ensureStart(current);
        await _closeBinding(current.habitId, todayYmd());
      }
      await _db.delete(_db.workoutBindings).go();
    });
  }

  Future<void> _ensureStart(WorkoutBindingRow row) async {
    final versions =
        await (_db.select(_db.workoutSchedules)..where(
              (s) =>
                  s.habitId.equals(row.habitId) &
                  s.effectiveFrom.isSmallerOrEqualValue(row.enabledAt),
            ))
            .get();
    if (versions.isEmpty) {
      await saveSchedule(
        habitId: row.habitId,
        mode: WorkoutScheduleMode.free,
        weekdays: {},
        effectiveFrom: row.enabledAt,
      );
    }
  }

  Future<void> _closeBinding(String habitId, String date) async {
    // 排队的未来安排不应在停用后重新启用模块。
    await (_db.delete(_db.workoutSchedules)..where(
          (s) =>
              s.habitId.equals(habitId) &
              s.effectiveFrom.isBiggerOrEqualValue(date),
        ))
        .go();
    await saveSchedule(
      habitId: habitId,
      mode: WorkoutScheduleMode.standard,
      weekdays: {},
      effectiveFrom: date,
    );
  }

  @override
  Stream<List<WorkoutScheduleRow>> watchAllSchedules() =>
      (_db.select(_db.workoutSchedules)..orderBy([
            (s) => OrderingTerm.asc(s.effectiveFrom),
            (s) => OrderingTerm.asc(s.id),
          ]))
          .watch();

  @override
  Stream<List<WorkoutRestDayRow>> watchAllRestDays() =>
      _db.select(_db.workoutRestDays).watch();

  @override
  Stream<List<WorkoutSessionRow>> watchSessions(String habitId) {
    return (_db.select(_db.workoutSessions)
          ..where((row) => row.habitId.equals(habitId))
          ..orderBy([
            (row) => OrderingTerm.desc(row.date),
            (row) => OrderingTerm.desc(row.createdAt),
          ]))
        .watch();
  }

  @override
  Stream<Map<String, WorkoutSessionSummary>> watchSessionSummaries(
    String habitId,
  ) {
    return _db
        .customSelect(
          '''
      SELECT e.session_id, COUNT(DISTINCT e.id) AS exercises, COUNT(s.id) AS sets
      FROM workout_exercises e
      JOIN workout_sessions w ON w.id = e.session_id
      JOIN workout_sets s ON s.exercise_id = e.id AND s.completed = 1
      WHERE w.habit_id = ? AND w.status = 'done'
      GROUP BY e.session_id
    ''',
          variables: [Variable(habitId)],
          readsFrom: {
            _db.workoutSessions,
            _db.workoutExercises,
            _db.workoutSets,
          },
        )
        .watch()
        .map(
          (rows) => {
            for (final row in rows)
              row.read<String>('session_id'): (
                exercises: row.read<int>('exercises'),
                sets: row.read<int>('sets'),
              ),
          },
        );
  }

  @override
  Stream<List<WorkoutSessionRow>> watchSessionsByDate(
    String habitId,
    String date,
  ) {
    return (_db.select(_db.workoutSessions)
          ..where((row) => row.habitId.equals(habitId) & row.date.equals(date))
          ..orderBy([(row) => OrderingTerm.asc(row.createdAt)]))
        .watch();
  }

  @override
  Future<WorkoutSessionRow?> findSession(String id) {
    return (_db.select(
      _db.workoutSessions,
    )..where((row) => row.id.equals(id))).getSingleOrNull();
  }

  Future<List<WorkoutExerciseRow>> _exercisesOf(String sessionId) {
    return (_db.select(_db.workoutExercises)
          ..where((row) => row.sessionId.equals(sessionId))
          ..orderBy([(row) => OrderingTerm.asc(row.sortOrder)]))
        .get();
  }

  Future<List<WorkoutSetRow>> _setsOfExercise(String exerciseId) {
    return (_db.select(_db.workoutSets)
          ..where((row) => row.exerciseId.equals(exerciseId))
          ..orderBy([(row) => OrderingTerm.asc(row.sortOrder)]))
        .get();
  }

  @override
  Future<WorkoutSessionDraft?> loadSessionDraft(String id) async {
    final session = await findSession(id);
    if (session == null) return null;
    final exercises = <WorkoutExerciseDraft>[];
    for (final exercise in await _exercisesOf(id)) {
      final sets = await _setsOfExercise(exercise.id);
      exercises.add(
        WorkoutExerciseDraft(
          name: exercise.name,
          mode: WorkoutExerciseMode.parse(exercise.mode),
          unit: exercise.unit,
          sets: sets
              .map(
                (set) => WorkoutSetDraft(
                  weight: set.weight,
                  reps: set.reps,
                  durationSeconds: set.durationSeconds,
                  distanceMeters: set.distanceMeters,
                  completed: set.completed != 0,
                ),
              )
              .toList(growable: false),
        ),
      );
    }
    return WorkoutSessionDraft(
      id: session.id,
      habitId: session.habitId,
      date: session.date,
      name: session.name,
      mode: session.mode,
      status: session.status,
      startedAt: session.startedAt,
      endedAt: session.endedAt,
      durationSeconds: session.durationSeconds,
      durationSource: session.durationSource,
      note: session.note,
      exercises: exercises,
    );
  }

  @override
  Future<String> saveSession(
    WorkoutSessionDraft draft, {
    required bool complete,
  }) async {
    if (complete &&
        draft.mode == 'detail' &&
        !draft.exercises.any((e) => e.sets.any((s) => s.completed))) {
      throw ArgumentError('详细训练至少需要一组实际完成内容，或改为简要记录');
    }
    for (final exercise in draft.exercises) {
      for (final set in exercise.sets) {
        if ((set.weight != null &&
                (!set.weight!.isFinite || set.weight! < 0)) ||
            (set.reps != null && set.reps! <= 0) ||
            (set.durationSeconds != null && set.durationSeconds! <= 0) ||
            (set.distanceMeters != null && set.distanceMeters! <= 0)) {
          throw ArgumentError('重量不能为负，次数、时长和距离需大于零');
        }
        if (complete && set.completed) {
          final valid = switch (exercise.mode) {
            WorkoutExerciseMode.weight ||
            WorkoutExerciseMode.reps => (set.reps ?? 0) > 0,
            WorkoutExerciseMode.time ||
            WorkoutExerciseMode.cardio => (set.durationSeconds ?? 0) > 0,
          };
          if (!valid) throw ArgumentError('已完成组请填写实际次数或时长');
        }
      }
    }
    late String sessionId;
    await _db.transaction(() async {
      final now = nowIso();
      final existing = draft.id == null ? null : await findSession(draft.id!);
      final oldDate = existing?.date;
      final oldDone = existing?.status == 'done';
      sessionId = existing?.id ?? draft.id ?? _id('ws');
      final status = complete ? 'done' : 'draft';

      if (existing == null) {
        await _db
            .into(_db.workoutSessions)
            .insert(
              WorkoutSessionsCompanion.insert(
                id: sessionId,
                habitId: draft.habitId,
                date: draft.date,
                name: draft.name.trim().isEmpty ? '训练' : draft.name.trim(),
                mode: draft.mode,
                status: status,
                startedAt: Value(draft.startedAt),
                endedAt: Value(draft.endedAt),
                durationSeconds: Value(draft.durationSeconds),
                durationSource: Value(draft.durationSource),
                note: Value(draft.note),
                createdAt: now,
                updatedAt: now,
              ),
            );
      } else {
        await (_db.update(
          _db.workoutSessions,
        )..where((row) => row.id.equals(sessionId))).write(
          WorkoutSessionsCompanion(
            date: Value(draft.date),
            name: Value(draft.name.trim().isEmpty ? '训练' : draft.name.trim()),
            mode: Value(draft.mode),
            status: Value(status),
            startedAt: Value(draft.startedAt),
            endedAt: Value(draft.endedAt),
            durationSeconds: Value(draft.durationSeconds),
            durationSource: Value(draft.durationSource),
            note: Value(draft.note),
            updatedAt: Value(now),
          ),
        );
        for (final exercise in await _exercisesOf(sessionId)) {
          await (_db.delete(
            _db.workoutSets,
          )..where((row) => row.exerciseId.equals(exercise.id))).go();
        }
        await (_db.delete(
          _db.workoutExercises,
        )..where((row) => row.sessionId.equals(sessionId))).go();
      }

      await _insertExercises(sessionId, draft.exercises);

      if (complete || oldDone) {
        await _syncDay(draft.habitId, draft.date);
      }
      if (oldDone && oldDate != null && oldDate != draft.date) {
        await _syncDay(draft.habitId, oldDate);
      }
    });
    return sessionId;
  }

  Future<void> _insertExercises(
    String sessionId,
    List<WorkoutExerciseDraft> exercises, {
    bool? completed,
  }) async {
    for (var i = 0; i < exercises.length; i++) {
      final exercise = exercises[i];
      final exerciseId = _id('we');
      await _db
          .into(_db.workoutExercises)
          .insert(
            WorkoutExercisesCompanion.insert(
              id: exerciseId,
              sessionId: sessionId,
              name: exercise.name,
              mode: exercise.mode.value,
              unit: Value(exercise.unit),
              sortOrder: Value(i),
            ),
          );
      for (var j = 0; j < exercise.sets.length; j++) {
        final set = exercise.sets[j];
        await _db
            .into(_db.workoutSets)
            .insert(
              WorkoutSetsCompanion.insert(
                id: _id('wset'),
                exerciseId: exerciseId,
                weight: Value(set.weight),
                reps: Value(set.reps),
                durationSeconds: Value(set.durationSeconds),
                distanceMeters: Value(set.distanceMeters),
                completed: Value((completed ?? set.completed) ? 1 : 0),
                sortOrder: Value(j),
              ),
            );
      }
    }
  }

  /// 让日级打卡与训练场次保持一致。
  Future<void> _syncDay(String habitId, String date) async {
    final done =
        await (_db.select(_db.workoutSessions)..where(
              (row) =>
                  row.habitId.equals(habitId) &
                  row.date.equals(date) &
                  row.status.equals('done'),
            ))
            .get();
    final existing =
        await (_db.select(_db.dailyRecords)..where(
              (row) => row.habitId.equals(habitId) & row.date.equals(date),
            ))
            .getSingleOrNull();
    if (done.isNotEmpty) {
      if (existing?.status != RecordStatus.success.value) {
        await _db
            .into(_db.dailyRecords)
            .insertOnConflictUpdate(
              DailyRecordsCompanion.insert(
                habitId: habitId,
                date: date,
                status: const Value('success'),
                recordedAt: nowIso(),
              ),
            );
      }
    } else if (existing != null) {
      await (_db.delete(_db.dailyRecords)..where(
            (row) => row.habitId.equals(habitId) & row.date.equals(date),
          ))
          .go();
    }
  }

  @override
  Future<void> quickRecord({
    required String habitId,
    required String date,
    String? name,
    int? durationMinutes,
    String? note,
  }) async {
    await _db.transaction(() async {
      final now = nowIso();
      await _db
          .into(_db.workoutSessions)
          .insert(
            WorkoutSessionsCompanion.insert(
              id: _id('ws'),
              habitId: habitId,
              date: date,
              name: (name == null || name.trim().isEmpty) ? '训练' : name.trim(),
              mode: 'quick',
              status: 'done',
              durationSeconds: Value(
                durationMinutes == null ? null : durationMinutes * 60,
              ),
              durationSource: Value(durationMinutes == null ? null : 'manual'),
              note: Value(note),
              createdAt: now,
              updatedAt: now,
            ),
          );
      await _syncDay(habitId, date);
    });
  }

  @override
  Future<void> deleteSession(String id) async {
    await _db.transaction(() async {
      final session = await findSession(id);
      if (session == null) return;
      for (final exercise in await _exercisesOf(id)) {
        await (_db.delete(
          _db.workoutSets,
        )..where((row) => row.exerciseId.equals(exercise.id))).go();
      }
      await (_db.delete(
        _db.workoutExercises,
      )..where((row) => row.sessionId.equals(id))).go();
      await (_db.delete(
        _db.workoutSessions,
      )..where((row) => row.id.equals(id))).go();
      if (session.status == 'done') {
        await _syncDay(session.habitId, session.date);
      }
    });
  }

  @override
  Stream<List<WorkoutScheduleRow>> watchScheduleRows(String habitId) {
    return (_db.select(_db.workoutSchedules)
          ..where((row) => row.habitId.equals(habitId))
          ..orderBy([
            (row) => OrderingTerm.asc(row.effectiveFrom),
            (row) => OrderingTerm.asc(row.id),
          ]))
        .watch();
  }

  @override
  Future<void> saveSchedule({
    required String habitId,
    required WorkoutScheduleMode mode,
    required Set<int> weekdays,
    required String effectiveFrom,
  }) async {
    await _db.transaction(() async {
      await (_db.delete(_db.workoutSchedules)..where(
            (row) =>
                row.habitId.equals(habitId) &
                row.effectiveFrom.equals(effectiveFrom),
          ))
          .go();
      await _db
          .into(_db.workoutSchedules)
          .insert(
            WorkoutSchedulesCompanion.insert(
              habitId: habitId,
              mode: mode.value,
              weekdays: Value(weekdayMask(weekdays)),
              effectiveFrom: effectiveFrom,
              createdAt: nowIso(),
            ),
          );
    });
  }

  @override
  Stream<List<WorkoutRestDayRow>> watchRestDays(String habitId) {
    return (_db.select(_db.workoutRestDays)
          ..where((row) => row.habitId.equals(habitId))
          ..orderBy([(row) => OrderingTerm.desc(row.date)]))
        .watch();
  }

  @override
  Future<void> setRestDay({
    required String habitId,
    required String date,
    String? note,
  }) async {
    await _db
        .into(_db.workoutRestDays)
        .insertOnConflictUpdate(
          WorkoutRestDaysCompanion.insert(
            habitId: habitId,
            date: date,
            note: Value(note),
            createdAt: nowIso(),
          ),
        );
  }

  @override
  Future<void> clearRestDay(String habitId, String date) async {
    await (_db.delete(_db.workoutRestDays)
          ..where((row) => row.habitId.equals(habitId) & row.date.equals(date)))
        .go();
  }

  @override
  Stream<List<WorkoutTemplateRow>> watchTemplates() {
    return (_db.select(
      _db.workoutTemplates,
    )..orderBy([(row) => OrderingTerm.asc(row.createdAt)])).watch();
  }

  Future<List<WorkoutTemplateExerciseRow>> _templateExercisesOf(
    String templateId,
  ) {
    return (_db.select(_db.workoutTemplateExercises)
          ..where((row) => row.templateId.equals(templateId))
          ..orderBy([(row) => OrderingTerm.asc(row.sortOrder)]))
        .get();
  }

  Future<List<WorkoutTemplateSetRow>> _templateSetsOf(String exerciseId) {
    return (_db.select(_db.workoutTemplateSets)
          ..where((row) => row.templateExerciseId.equals(exerciseId))
          ..orderBy([(row) => OrderingTerm.asc(row.sortOrder)]))
        .get();
  }

  @override
  Future<WorkoutTemplateDraft?> loadTemplateDraft(String id) async {
    final template = await (_db.select(
      _db.workoutTemplates,
    )..where((row) => row.id.equals(id))).getSingleOrNull();
    if (template == null) return null;
    final exercises = <WorkoutExerciseDraft>[];
    for (final exercise in await _templateExercisesOf(id)) {
      final sets = await _templateSetsOf(exercise.id);
      exercises.add(
        WorkoutExerciseDraft(
          name: exercise.name,
          mode: WorkoutExerciseMode.parse(exercise.mode),
          unit: exercise.unit,
          sets: sets
              .map(
                (set) => WorkoutSetDraft(
                  weight: set.weight,
                  reps: set.reps,
                  durationSeconds: set.durationSeconds,
                  distanceMeters: set.distanceMeters,
                ),
              )
              .toList(growable: false),
        ),
      );
    }
    return WorkoutTemplateDraft(
      id: template.id,
      name: template.name,
      exercises: exercises,
    );
  }

  @override
  Future<String> saveTemplate(WorkoutTemplateDraft draft) async {
    late String templateId;
    await _db.transaction(() async {
      final now = nowIso();
      templateId = draft.id ?? _id('wt');
      final name = draft.name.trim().isEmpty ? '训练模板' : draft.name.trim();
      final existing = draft.id == null
          ? null
          : await (_db.select(
              _db.workoutTemplates,
            )..where((row) => row.id.equals(templateId))).getSingleOrNull();
      if (existing == null) {
        await _db
            .into(_db.workoutTemplates)
            .insert(
              WorkoutTemplatesCompanion.insert(
                id: templateId,
                name: name,
                createdAt: now,
                updatedAt: now,
              ),
            );
      } else {
        await (_db.update(
          _db.workoutTemplates,
        )..where((row) => row.id.equals(templateId))).write(
          WorkoutTemplatesCompanion(name: Value(name), updatedAt: Value(now)),
        );
        for (final exercise in await _templateExercisesOf(templateId)) {
          await (_db.delete(
            _db.workoutTemplateSets,
          )..where((row) => row.templateExerciseId.equals(exercise.id))).go();
        }
        await (_db.delete(
          _db.workoutTemplateExercises,
        )..where((row) => row.templateId.equals(templateId))).go();
      }

      for (var i = 0; i < draft.exercises.length; i++) {
        final exercise = draft.exercises[i];
        final exerciseId = _id('wte');
        await _db
            .into(_db.workoutTemplateExercises)
            .insert(
              WorkoutTemplateExercisesCompanion.insert(
                id: exerciseId,
                templateId: templateId,
                name: exercise.name,
                mode: exercise.mode.value,
                unit: Value(exercise.unit),
                sortOrder: Value(i),
              ),
            );
        for (var j = 0; j < exercise.sets.length; j++) {
          final set = exercise.sets[j];
          await _db
              .into(_db.workoutTemplateSets)
              .insert(
                WorkoutTemplateSetsCompanion.insert(
                  id: _id('wts'),
                  templateExerciseId: exerciseId,
                  weight: Value(set.weight),
                  reps: Value(set.reps),
                  durationSeconds: Value(set.durationSeconds),
                  distanceMeters: Value(set.distanceMeters),
                  sortOrder: Value(j),
                ),
              );
        }
      }
    });
    return templateId;
  }

  @override
  Future<void> deleteTemplate(String id) async {
    await _db.transaction(() async {
      for (final exercise in await _templateExercisesOf(id)) {
        await (_db.delete(
          _db.workoutTemplateSets,
        )..where((row) => row.templateExerciseId.equals(exercise.id))).go();
      }
      await (_db.delete(
        _db.workoutTemplateExercises,
      )..where((row) => row.templateId.equals(id))).go();
      await (_db.delete(
        _db.workoutTemplates,
      )..where((row) => row.id.equals(id))).go();
    });
  }

  @override
  Future<String> createDraftFromTemplate({
    required String habitId,
    required String date,
    required String templateId,
    String? name,
  }) async {
    final template = await loadTemplateDraft(templateId);
    if (template == null) {
      throw StateError('模板不存在');
    }
    return _insertCopiedDraft(
      habitId: habitId,
      date: date,
      name: name ?? template.name,
      exercises: template.exercises,
      note: null,
    );
  }

  @override
  Future<String> createDraftFromSession({
    required String habitId,
    required String date,
    required String sourceSessionId,
    String? name,
  }) async {
    final source = await loadSessionDraft(sourceSessionId);
    if (source == null) {
      throw StateError('训练不存在');
    }
    return _insertCopiedDraft(
      habitId: habitId,
      date: date,
      name: name ?? source.name,
      exercises: source.exercises,
      note: null,
    );
  }

  Future<String> _insertCopiedDraft({
    required String habitId,
    required String date,
    required String name,
    required List<WorkoutExerciseDraft> exercises,
    String? note,
  }) async {
    final sessionId = _id('ws');
    final now = nowIso();
    await _db.transaction(() async {
      await _db
          .into(_db.workoutSessions)
          .insert(
            WorkoutSessionsCompanion.insert(
              id: sessionId,
              habitId: habitId,
              date: date,
              name: name.trim().isEmpty ? '训练' : name.trim(),
              mode: 'detail',
              status: 'draft',
              note: Value(note),
              createdAt: now,
              updatedAt: now,
            ),
          );
      await _insertExercises(sessionId, exercises, completed: false);
    });
    return sessionId;
  }

  @override
  Future<Map<WorkoutExerciseKey, String>> lastPerformance(
    String habitId,
  ) async {
    final sessions =
        await (_db.select(_db.workoutSessions)
              ..where(
                (row) =>
                    row.habitId.equals(habitId) & row.status.equals('done'),
              )
              ..orderBy([
                (row) => OrderingTerm.desc(row.date),
                (row) => OrderingTerm.desc(row.createdAt),
              ]))
            .get();
    final result = <WorkoutExerciseKey, String>{};
    for (final session in sessions) {
      final exercises = await _exercisesOf(session.id);
      for (final exercise in exercises) {
        final key = workoutExerciseKey(
          exercise.name,
          WorkoutExerciseMode.parse(exercise.mode),
          exercise.unit,
        );
        if (result.containsKey(key)) continue;
        final sets = await _setsOfExercise(exercise.id);
        final labels = sets
            .where((set) => set.completed != 0)
            .map((set) => workoutSetLabel(exercise, set))
            .where((label) => label.isNotEmpty)
            .toList(growable: false);
        if (labels.isNotEmpty) {
          result[key] = labels.join(' / ');
        }
      }
    }
    return result;
  }

  @override
  Future<Map<String, List<String>>> exerciseNamesBySession(
    String habitId,
  ) async {
    final sessions = await (_db.select(
      _db.workoutSessions,
    )..where((row) => row.habitId.equals(habitId))).get();
    final result = <String, List<String>>{};
    for (final session in sessions) {
      final exercises = await _exercisesOf(session.id);
      result[session.id] = exercises.map((item) => item.name).toList();
    }
    return result;
  }

  @override
  Future<void> deleteHabitData(String habitId) async {
    await _db.transaction(() async {
      final sessions = await (_db.select(
        _db.workoutSessions,
      )..where((row) => row.habitId.equals(habitId))).get();
      for (final session in sessions) {
        for (final exercise in await _exercisesOf(session.id)) {
          await (_db.delete(
            _db.workoutSets,
          )..where((row) => row.exerciseId.equals(exercise.id))).go();
        }
        await (_db.delete(
          _db.workoutExercises,
        )..where((row) => row.sessionId.equals(session.id))).go();
      }
      await (_db.delete(
        _db.workoutSessions,
      )..where((row) => row.habitId.equals(habitId))).go();
      await (_db.delete(
        _db.workoutBindings,
      )..where((row) => row.habitId.equals(habitId))).go();
      await (_db.delete(
        _db.workoutSchedules,
      )..where((row) => row.habitId.equals(habitId))).go();
      await (_db.delete(
        _db.workoutRestDays,
      )..where((row) => row.habitId.equals(habitId))).go();
    });
  }
}
