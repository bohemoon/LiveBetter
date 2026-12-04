import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import 'package:drift/native.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:livebetter/app/router.dart';
import 'package:livebetter/app/theme.dart';
import 'package:livebetter/core/providers.dart';
import 'package:livebetter/data/db/database.dart';
import 'package:livebetter/data/providers.dart';
import 'package:livebetter/data/repositories/local/local_habit_repository.dart';
import 'package:livebetter/data/repositories/local/local_record_repository.dart';
import 'package:livebetter/data/repositories/local/local_settings_repository.dart';
import 'package:livebetter/data/repositories/local/local_workout_repository.dart';
import 'package:livebetter/data/repositories/workout_repository.dart';
import 'package:livebetter/domain/workout/workout_rules.dart';
import 'package:livebetter/features/records/records_providers.dart';
import 'package:livebetter/services/background_image_service.dart';
import 'package:livebetter/shared/widgets/habit_background_card.dart';

void main() {
  const preview = bool.fromEnvironment('CAPTURE_PREVIEW');
  final previewKey = GlobalKey();
  late AppDatabase db;
  late LocalWorkoutRepository repo;
  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    repo = LocalWorkoutRepository(db);
    await db.habitDao.getAll();
  });
  tearDown(() => db.close());

  Future<void> settle(WidgetTester tester) async {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 120)),
    );
    await tester.pumpAndSettle();
  }

  Future<void> open(WidgetTester tester, String location) async {
    tester.view.physicalSize = const Size(430, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final router = GoRouter(
      initialLocation: location,
      routes: appRouter.configuration.routes,
    );
    addTearDown(router.dispose);
    var theme = buildTheme(AppTheme.green);
    if (preview) {
      await tester.runAsync(() async {
        final font = FontLoader('PreviewCJK')
          ..addFont(
            File(r'C:\Windows\Fonts\msyh.ttc')
                .readAsBytes()
                .then((bytes) => ByteData.sublistView(bytes)),
          );
        await font.load();
        await (FontLoader(
          'MaterialIcons',
        )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
      });
      theme = theme.copyWith(
        textTheme: theme.textTheme.apply(fontFamily: 'PreviewCJK'),
      );
    }
    await tester.pumpWidget(
      RepaintBoundary(
        key: previewKey,
        child: ProviderScope(
          overrides: [
            habitRepositoryProvider.overrideWithValue(
              LocalHabitRepository(db.habitDao),
            ),
            recordRepositoryProvider.overrideWithValue(
              LocalRecordRepository(db.recordDao),
            ),
            settingsRepositoryProvider.overrideWithValue(
              LocalSettingsRepository(db.settingsDao),
            ),
            workoutRepositoryProvider.overrideWithValue(repo),
            backgroundImageServiceProvider.overrideWithValue(
              _BackgroundService(),
            ),
            todayDateProvider.overrideWith((ref) => '2026-12-03'),
            recordsMonthProvider.overrideWith((ref) => DateTime(2026, 12)),
          ],
          child: MaterialApp.router(
            routerConfig: router,
            theme: theme,
            debugShowCheckedModeBanner: false,
          ),
        ),
      ),
    );
    await settle(tester);
  }

  Future<void> capture(WidgetTester tester, String name) async {
    if (!preview) return;
    ScaffoldMessenger.of(tester.element(find.byType(Scaffold).last))
        .removeCurrentSnackBar();
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      final boundary =
          previewKey.currentContext!.findRenderObject()!
              as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 2);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      final folder = Directory(
        '${Directory.current.parent.path}/dist/ui-preview',
      )..createSync(recursive: true);
      await File('${folder.path}/$name.png')
          .writeAsBytes(data!.buffer.asUint8List());
      image.dispose();
    });
  }

  testWidgets('详情右上角进入卡片设置，换背景持久保存，详情不再显示背景表单', (tester) async {
    await open(tester, '/today/habit/sleep_early');
    expect(find.byType(HabitBackgroundCard), findsNothing);
    await tester.tap(find.byTooltip('卡片设置'));
    await settle(tester);
    expect(find.byType(HabitBackgroundCard), findsOneWidget);
    await capture(tester, 'card-settings');
    await tester.tap(find.text('选择图片'));
    await settle(tester);
    expect(
      (await tester.runAsync(() => db.habitDao.getAll()))!
          .singleWhere((h) => h.id == 'sleep_early')
          .bgPath,
      'wallpaper.jpg',
    );
    expect(find.text('项目信息'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('绑定卡片直接进入运动列表，自定义项目可开始独立训练', (tester) async {
    await repo.bindHabit('lean_body', '2026-12-01');
    await open(tester, '/today/habit/lean_body');
    expect(find.text('运动项目'), findsOneWidget);
    expect(find.text('训练计划'), findsOneWidget);
    expect(find.text('开始训练'), findsNothing);
    await capture(tester, 'workout-projects');
    expect(find.byType(HabitBackgroundCard), findsNothing);
    await tester.tap(find.text('添加项目'));
    await settle(tester);
    await tester.enterText(find.widgetWithText(TextField, '运动项目名称'), '游泳');
    await tester.tap(find.widgetWithText(ChoiceChip, '有氧'));
    await tester.tap(find.text('保存运动项目'));
    await settle(tester);
    expect(
      (await tester.runAsync(() => repo.watchProjects().first))!
          .map((r) => r.name),
      contains('游泳'),
    );
    await tester.scrollUntilVisible(
      find.text('游泳'),
      180,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('游泳'));
    await settle(tester);
    expect(find.text('编辑训练'), findsOneWidget);
    final draft = (await tester.runAsync(
      () => repo.watchSessions('lean_body').first,
    ))!.single;
    expect(draft.status, 'draft');
    expect(
      (await tester.runAsync(() => repo.loadSessionDraft(draft.id)))!
          .exercises
          .single
          .mode,
      WorkoutExerciseMode.cardio,
    );
    expect(await tester.runAsync(() => db.recordDao.all()), isEmpty);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('运动条目显示今日计划与完成次数，点击续记且删除后进度清零', (tester) async {
    await repo.bindHabit('lean_body', '2026-12-01');
    final plan = await repo.saveTemplate(
      const WorkoutTemplateDraft(
        name: '今日上肢',
        exercises: [
          WorkoutExerciseDraft(
            name: '卧推',
            mode: WorkoutExerciseMode.weight,
            unit: 'kg/合计',
            sets: [
              WorkoutSetDraft(reps: 8),
              WorkoutSetDraft(reps: 8),
              WorkoutSetDraft(reps: 8),
            ],
          ),
        ],
      ),
    );
    final id = await repo.createDraftFromTemplate(
      habitId: 'lean_body',
      date: '2026-12-03',
      templateId: plan,
    );
    var draft = (await repo.loadSessionDraft(id))!;
    await repo.saveSession(
      draft.copyWith(
        exercises: [
          draft.exercises.single.copyWith(
            sets: [
              draft.exercises.single.sets[0].copyWith(completed: true),
              draft.exercises.single.sets[1],
              draft.exercises.single.sets[2],
            ],
          ),
        ],
      ),
      complete: false,
    );
    await open(tester, '/today/habit/lean_body');
    expect(find.text('开始训练'), findsNothing);
    expect(find.text('计划24次'), findsOneWidget);
    expect(find.text('完成8次'), findsOneWidget);
    await capture(tester, 'workout-projects');
    await tester.tap(find.text('卧推'));
    await settle(tester);
    expect(find.text('编辑训练'), findsOneWidget);
    expect(
      (await tester.runAsync(() => repo.watchSessions('lean_body').first))!
          .length,
      1,
    );
    await tester.tap(find.byType(BackButton));
    await settle(tester);
    draft = (await tester.runAsync<WorkoutSessionDraft?>(
      () => repo.loadSessionDraft(id),
    ))!;
    await tester.runAsync(
      () => repo.saveSession(
        draft.copyWith(
          exercises: [
            draft.exercises.single.copyWith(
              sets: [
                draft.exercises.single.sets[0],
                draft.exercises.single.sets[1].copyWith(completed: true),
                draft.exercises.single.sets[2],
              ],
            ),
          ],
        ),
        complete: false,
      ),
    );
    await settle(tester);
    expect(find.text('计划24次'), findsOneWidget);
    expect(find.text('完成16次'), findsOneWidget);
    await capture(tester, 'workout-projects');
    final completedDraft = (await tester.runAsync(
      () => repo.loadSessionDraft(id),
    ))!;
    await tester.runAsync(
      () => repo.saveSession(completedDraft, complete: true),
    );
    await settle(tester);
    await tester.tap(find.text('卧推'));
    await settle(tester);
    expect(
      (await tester.runAsync(() => repo.watchSessions('lean_body').first))!
          .length,
      1,
    );
    await tester.tap(find.byType(BackButton));
    await settle(tester);
    expect(find.text('计划24次'), findsOneWidget);
    expect(find.text('完成16次'), findsOneWidget);
    await tester.runAsync(() => repo.deleteSession(id));
    await settle(tester);
    expect(find.text('计划24次'), findsNothing);
    expect(find.text('完成16次'), findsNothing);
    expect(find.text('计划未设'), findsNWidgets(6));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('卡片完成加一不跳页、不增加计划，可撤销且历史展示快捷次数', (tester) async {
    await repo.bindHabit('lean_body', '2026-12-01');
    await repo.saveSession(
      const WorkoutSessionDraft(
        habitId: 'lean_body',
        date: '2026-12-03',
        name: '今日上肢',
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
    await open(tester, '/today/habit/lean_body');
    expect(find.text('计划24次'), findsOneWidget);
    expect(find.text('完成16次'), findsOneWidget);
    await tester.tap(find.byTooltip('完成一次卧推'));
    await tester.tap(find.byTooltip('完成一次卧推'));
    await settle(tester);
    expect(find.text('编辑训练'), findsNothing);
    expect(find.text('计划24次'), findsOneWidget);
    expect(find.text('完成18次'), findsOneWidget);
    final sessions = (await tester.runAsync(
      () => repo.watchSessions('lean_body').first,
    ))!;
    expect(sessions.length, 2);
    expect(sessions.where((row) => row.mode == 'quick').single.note, '快捷完成2次');
    expect((await tester.runAsync(() => db.recordDao.all()))!.length, 1);
    await tester.tap(find.text('撤销'));
    await settle(tester);
    expect(find.text('计划24次'), findsOneWidget);
    expect(find.text('完成17次'), findsOneWidget);
    await capture(tester, 'workout-projects');
    tester.view.physicalSize = const Size(360, 1000);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('记录').last);
    await settle(tester);
    await tester.tap(find.text('变得更强'));
    await settle(tester);
    await tester.scrollUntilVisible(
      find.textContaining('快捷完成1次'),
      180,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.textContaining('快捷完成1次'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('条目没有更多菜单，右上角设置仍可编辑和删除项目并保留记录', (tester) async {
    await repo.bindHabit('lean_body', '2026-12-01');
    final record = await repo.incrementProjectCompletion(
      habitId: 'lean_body',
      date: '2026-12-03',
      projectId: 'bench_press',
    );
    await open(tester, '/today/habit/lean_body');
    expect(find.byType(PopupMenuButton<String>), findsNothing);
    expect(find.byTooltip('完成一次卧推'), findsOneWidget);
    await tester.tap(find.byTooltip('卡片设置'));
    await settle(tester);
    await tester.tap(find.text('管理运动项目'));
    await settle(tester);
    await tester.tap(find.text('卧推'));
    await settle(tester);
    await tester.enterText(find.widgetWithText(TextField, '运动项目名称'), '杠铃卧推');
    await tester.tap(find.text('保存运动项目'));
    await settle(tester);
    expect(
      (await tester.runAsync(() => repo.watchProjects().first))!
          .singleWhere((row) => row.id == 'bench_press')
          .name,
      '杠铃卧推',
    );
    await tester.tap(find.byTooltip('删除杠铃卧推'));
    await settle(tester);
    await tester.tap(find.text('删除'));
    await settle(tester);
    expect(
      (await tester.runAsync(() => repo.watchProjects().first))!
          .any((row) => row.id == 'bench_press'),
      false,
    );
    expect((await tester.runAsync(() => repo.findSession(record)))!.name, '卧推');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('训练计划有独立入口，新计划从运动项目库组合动作', (tester) async {
    await repo.bindHabit('lean_body', '2026-12-01');
    await open(tester, '/today/habit/lean_body/workout/plans');
    expect(find.text('训练日安排'), findsOneWidget);
    await tester.tap(find.byTooltip('新建计划'));
    await settle(tester);
    await tester.enterText(find.widgetWithText(TextField, '名称'), '上肢计划');
    await tester.tap(find.text('添加动作'));
    await settle(tester);
    await tester.tap(find.text('卧推'));
    await settle(tester);
    await tester.scrollUntilVisible(
      find.text('保存计划'),
      180,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('保存计划'));
    await settle(tester);
    final plan = (await tester.runAsync(() => repo.watchTemplates().first))!
        .single;
    expect(plan.name, '上肢计划');
    await capture(tester, 'training-plans');
    expect(
      (await tester.runAsync(() => repo.loadTemplateDraft(plan.id)))!
          .exercises
          .single
          .name,
      '卧推',
    );
    expect(
      await tester.runAsync(() => repo.watchSessions('lean_body').first),
      isEmpty,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });

  testWidgets('记录页可切换健康与训练回顾，并从训练结果返回编辑', (tester) async {
    await repo.bindHabit('lean_body', '2026-12-01');
    await repo.saveSession(
      const WorkoutSessionDraft(
        habitId: 'lean_body',
        date: '2026-12-03',
        name: '今日上肢',
        mode: 'detail',
        status: 'draft',
        exercises: [
          WorkoutExerciseDraft(
            name: '卧推',
            mode: WorkoutExerciseMode.weight,
            unit: 'kg/只',
            sets: [WorkoutSetDraft(weight: 12.5, reps: 8, completed: true)],
          ),
        ],
      ),
      complete: true,
    );
    await open(tester, '/records');
    expect(find.text('维持健康'), findsOneWidget);
    expect(find.text('本周稳定度'), findsOneWidget);
    await tester.tap(find.text('变得更强'));
    await settle(tester);
    expect(find.text('训练积累'), findsOneWidget);
    expect(find.text('本周稳定度'), findsNothing);
    expect(find.text('1 天'), findsOneWidget);
    expect(find.text('1 组'), findsOneWidget);
    await capture(tester, 'strength-records');
    await tester.scrollUntilVisible(
      find.text('今日上肢'),
      160,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('今日上肢'));
    await settle(tester);
    expect(find.text('编辑训练'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });
}

class _BackgroundService implements BackgroundImageService {
  @override
  bool get supported => true;
  @override
  ImageProvider? providerFor(String? relativePath) => null;
  @override
  Future<String?> pick(String habitId) async => 'wallpaper.jpg';
  @override
  Future<void> remove(String habitId) async {}
}
