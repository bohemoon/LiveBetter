import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:livebetter/data/db/database.dart';
import 'package:livebetter/data/providers.dart';
import 'package:livebetter/data/repositories/local/local_workout_repository.dart';
import 'package:livebetter/data/repositories/workout_repository.dart';
import 'package:livebetter/domain/workout/workout_rules.dart';
import 'package:livebetter/features/workout/workout_editor_page.dart';

void main() {
  late AppDatabase db;
  late LocalWorkoutRepository repo;
  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    repo = LocalWorkoutRepository(db);
    await db.habitDao.getAll();
  });
  tearDown(() => db.close());

  Future<String> seed({bool checked = false, bool empty = false}) =>
      repo.saveSession(
        WorkoutSessionDraft(
          habitId: 'lean_body',
          date: '2026-12-01',
          name: '上肢',
          mode: 'detail',
          status: 'draft',
          exercises: empty
              ? []
              : [
                  WorkoutExerciseDraft(
                    name: '卧推',
                    mode: WorkoutExerciseMode.weight,
                    unit: 'kg/只',
                    sets: [
                      WorkoutSetDraft(
                        weight: 12.25,
                        reps: 8,
                        completed: checked,
                      ),
                    ],
                  ),
                ],
        ),
        complete: false,
      );

  Future<void> settleIo(WidgetTester tester) async {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pumpAndSettle();
  }

  Future<void> open(
    WidgetTester tester,
    String id, {
    WorkoutRepository? repository,
  }) async {
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) => Scaffold(
            body: TextButton(
              onPressed: () => context.push('/edit'),
              child: const Text('打开训练'),
            ),
          ),
        ),
        GoRoute(
          path: '/edit',
          builder: (context, state) =>
              WorkoutEditorPage(habitId: 'lean_body', sessionId: id),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          workoutRepositoryProvider.overrideWithValue(repository ?? repo),
        ],
        child: MaterialApp.router(routerConfig: router),
      ),
    );
    await tester.tap(find.text('打开训练'));
    await settleIo(tester);
  }

  Future<void> tapFinish(WidgetTester tester) async {
    await tester.scrollUntilVisible(
      find.text('结束并保存'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('结束并保存'));
    await tester.pumpAndSettle();
  }

  testWidgets('编辑后自动保存，后台切换立即保存，重开保留组勾选和小数', (tester) async {
    final id = await seed(checked: true);
    await open(tester, id);
    expect(tester.widget<Checkbox>(find.byType(Checkbox).first).value, true);
    expect(find.text('12.25'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, '名称'), '修改后的训练');
    await tester.pump(const Duration(milliseconds: 500));
    await settleIo(tester);
    expect(
      (await tester.runAsync(() => repo.loadSessionDraft(id)))!.name,
      '修改后的训练',
    );
    await tester.enterText(find.widgetWithText(TextField, '名称'), '切后台前');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await settleIo(tester);
    final saved = (await tester.runAsync(() => repo.loadSessionDraft(id)))!;
    expect(saved.name, '切后台前');
    expect(saved.exercises.single.sets.single.completed, true);
    expect(saved.exercises.single.sets.single.weight, 12.25);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(const SizedBox.shrink());
    await open(tester, id);
    expect(find.text('切后台前'), findsOneWidget);
    expect(tester.widget<Checkbox>(find.byType(Checkbox).first).value, true);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('未完成时继续编辑不再进入结束确认，也不生成打卡', (tester) async {
    final id = await seed();
    await open(tester, id);
    await tapFinish(tester);
    expect(find.text('还没有勾选完成内容'), findsOneWidget);
    await tester.tap(find.text('继续编辑'));
    await tester.pumpAndSettle();
    expect(find.text('结束这次训练'), findsNothing);
    await tester.pump(const Duration(milliseconds: 500));
    await settleIo(tester);
    expect(await tester.runAsync(() => db.recordDao.all()), isEmpty);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('空训练须明确选择简要记录，保存后只计一场', (tester) async {
    final id = await seed(empty: true);
    await open(tester, id);
    await tapFinish(tester);
    expect(find.text('还没有勾选完成内容'), findsOneWidget);
    await tester.tap(find.text('改为简要记录'));
    await settleIo(tester);
    final saved = (await tester.runAsync(() => repo.findSession(id)))!;
    expect(saved.status, 'done');
    expect(saved.mode, 'quick');
    expect(
      (await tester.runAsync(() => repo.watchSessions('lean_body').first))!
          .length,
      1,
    );
    expect(find.text('打开训练'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('保存失败显示错误且不退出或误报成功', (tester) async {
    final id = await seed();
    final failing = _FailingRepository(db);
    await open(tester, id, repository: failing);
    await tester.enterText(find.widgetWithText(TextField, '名称'), '未成功的修改');
    await tester.pump(const Duration(milliseconds: 500));
    await settleIo(tester);
    await tester.scrollUntilVisible(
      find.textContaining('保存未成功'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.textContaining('保存未成功'), findsOneWidget);
    expect(find.text('草稿已保存'), findsNothing);
    expect((await tester.runAsync(() => repo.findSession(id)))!.name, '上肢');
    await tester.tap(find.byType(BackButton));
    await settleIo(tester);
    expect(find.text('编辑训练'), findsOneWidget);
    expect(find.text('打开训练'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}

class _FailingRepository extends LocalWorkoutRepository {
  _FailingRepository(super.db);
  @override
  Future<String> saveSession(
    WorkoutSessionDraft draft, {
    required bool complete,
  }) async => throw StateError('disk full');
}
