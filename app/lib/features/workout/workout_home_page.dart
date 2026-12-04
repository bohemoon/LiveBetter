import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/date_utils.dart';
import '../../core/providers.dart';
import '../../data/db/database.dart';
import '../../data/providers.dart';
import '../../data/repositories/workout_repository.dart';
import '../../domain/workout/workout_rules.dart';
import '../../shared/widgets/app_bottom_sheet.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/toast.dart';
import '../today/today_providers.dart';
import '../today/habit_settings_page.dart';
import 'workout_project_sheet.dart';
import 'workout_providers.dart';

/// 健身详情：今日概况、场次列表与二级入口。
class WorkoutHomePage extends ConsumerWidget {
  const WorkoutHomePage({super.key, required this.habitId});

  final String habitId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final habit = ref.watch(habitByIdProvider(habitId));
    final binding = ref.watch(workoutBindingOfProvider(habitId));

    if (habit == null) {
      return Scaffold(
        appBar: AppBar(titleSpacing: 0),
        body: Center(
          child: Text('未找到该打卡项', style: Theme.of(context).textTheme.bodySmall),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: Text(habit.name),
        actions: [HabitSettingsButton(habitId: habitId)],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
        children: [
          if (binding == null && !canBindWorkout(habit))
            const Text('请选择“运动”“薄肌打造”等可选主动项目。早睡等时间目标不能绑定健身记录。')
          else if (binding == null)
            _BindIntro(habitId: habitId, habitName: habit.name)
          else
            _WorkoutDashboard(habitId: habitId),
          if (binding == null && canBindWorkout(habit))
            TextButton(
              onPressed: () =>
                  context.push('/today/habit/$habitId/workout/history'),
              child: const Text('查看保留的训练历史'),
            ),
        ],
      ),
    );
  }
}

class _BindIntro extends ConsumerWidget {
  const _BindIntro({required this.habitId, required this.habitName});

  final String habitId;
  final String habitName;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final otherBinding = ref.watch(workoutBindingRowProvider).valueOrNull;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('把健身展开成详细记录', style: theme.textTheme.titleLarge),
        const SizedBox(height: 8),
        Text(
          '「$habitName」会继续作为首页的一个打卡项。绑定后，可以记录每次训练的动作、组数、重量与时长，'
          '卧推、深蹲这些动作不需要再单独建打卡项。',
          style: theme.textTheme.bodyMedium?.copyWith(height: 1.6),
        ),
        const SizedBox(height: 16),
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('绑定后', style: theme.textTheme.titleMedium),
              const SizedBox(height: 8),
              Text(
                '· 首页仍只保留一张健身卡片\n'
                '· 完成一次训练或快捷记录，即算当天打卡\n'
                '· 原有成功打卡会保留为「原打卡记录」，不补动作和重量\n'
                '· 数据仍然只保存在本机',
                style: theme.textTheme.bodySmall?.copyWith(height: 1.7),
              ),
            ],
          ),
        ),
        if (otherBinding != null) ...[
          const SizedBox(height: 12),
          Text(
            '当前已绑定其他打卡项，继续会切换为「$habitName」，历史训练不会丢失。',
            style: theme.textTheme.bodySmall,
          ),
        ],
        const SizedBox(height: 20),
        FilledButton(
          onPressed: () => _bind(context, ref),
          child: const Text('启用健身记录'),
        ),
      ],
    );
  }

  Future<void> _bind(BuildContext context, WidgetRef ref) async {
    try {
      await ref.read(workoutRepositoryProvider).bindHabit(habitId, todayYmd());
      if (context.mounted) Toast.show(context, '健身记录已启用');
    } catch (_) {
      if (context.mounted) Toast.show(context, '无法绑定，请选择可选的主动打卡项');
    }
  }
}

class _WorkoutDashboard extends ConsumerWidget {
  const _WorkoutDashboard({required this.habitId});

  final String habitId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final date = ref.watch(todayDateProvider);
    final sessions =
        ref.watch(workoutSessionsProvider(habitId)).valueOrNull ??
        const <WorkoutSessionRow>[];
    final today = ref.watch(todayWorkoutSessionsProvider(habitId));
    final weekDays = ref.watch(weekTrainingDaysProvider(habitId));
    final restToday = ref.watch(workoutRestTodayProvider(habitId));
    final participation = ref.watch(workoutParticipationProvider);
    final planState = planStateOn(participation, date);
    final doneToday = today.where((row) => row.status == 'done').toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '本周训练 $weekDays 天',
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                  Text(
                    restToday
                        ? '今天休息'
                        : switch (planState) {
                            WorkoutPlanState.training => '计划训练日',
                            WorkoutPlanState.rest => '休息日',
                            WorkoutPlanState.none => '自由记录',
                          },
                    style: theme.textTheme.bodySmall,
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                doneToday.isEmpty
                    ? '今天还没有训练记录'
                    : '今天 ${doneToday.length} 次，${_detailText(doneToday)}',
                style: theme.textTheme.bodySmall,
              ),
              if (participation != null && !participation.isFreeMode) ...[
                const SizedBox(height: 6),
                Text(
                  workoutWeekReview(participation, sessions, date),
                  style: theme.textTheme.bodySmall,
                ),
              ],
              if (participation != null && participation.isFreeMode) ...[
                const SizedBox(height: 6),
                Text('按自己的节奏训练，在记录页回顾每一次积累。', style: theme.textTheme.bodySmall),
              ],
            ],
          ),
        ),
        const SizedBox(height: 16),
        AppCard(
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.calendar_month_outlined),
            title: const Text('训练计划'),
            subtitle: const Text('定制动作、目标组数与训练日安排'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => context.push('/today/habit/$habitId/workout/plans'),
          ),
        ),
        const SizedBox(height: 16),
        _ProjectList(habitId: habitId),
        const SizedBox(height: 16),
        OutlinedButton.icon(
          onPressed: () => _quickRecord(context, ref),
          icon: const Icon(Icons.check, size: 18),
          label: const Text('今天练过了'),
        ),
        if (planState == WorkoutPlanState.training || restToday) ...[
          const SizedBox(height: 8),
          TextButton(
            onPressed: () => _toggleRest(context, ref, restToday),
            child: Text(restToday ? '取消今天的临时休息' : '今天调整为休息'),
          ),
        ],
        if (doneToday.isNotEmpty) ...[
          const SizedBox(height: 20),
          Text('今天的记录', style: theme.textTheme.bodySmall),
          const SizedBox(height: 8),
          _SessionList(habitId: habitId, sessions: doneToday),
        ],
        if (sessions.where((row) => row.status == 'draft').isNotEmpty) ...[
          const SizedBox(height: 20),
          Text('未完成的草稿', style: theme.textTheme.bodySmall),
          const SizedBox(height: 8),
          _SessionList(
            habitId: habitId,
            sessions: sessions.where((row) => row.status == 'draft').toList(),
          ),
        ],
        const SizedBox(height: 20),
        AppCard(
          child: Column(
            children: [
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.history, size: 20),
                title: const Text('历史记录'),
                trailing: const Icon(Icons.chevron_right, size: 20),
                onTap: () =>
                    context.push('/today/habit/$habitId/workout/history'),
              ),
            ],
          ),
        ),
      ],
    );
  }

  String _detailText(List<WorkoutSessionRow> sessions) {
    final quick = sessions.where((row) => row.mode == 'quick').length;
    final detail = sessions.length - quick;
    final parts = <String>[];
    if (detail > 0) parts.add('$detail 次详细记录');
    if (quick > 0) parts.add('$quick 次简要记录');
    return parts.join(' · ');
  }

  Future<void> _quickRecord(BuildContext context, WidgetRef ref) async {
    final result = await AppBottomSheet.show<_QuickRecordResult>(
      context: context,
      title: '今天练过了',
      builder: (ctx) => const _QuickRecordSheet(),
    );
    if (result == null) return;
    await ref
        .read(workoutRepositoryProvider)
        .quickRecord(
          habitId: habitId,
          date: todayYmd(),
          name: result.name,
          durationMinutes: result.durationMinutes,
          note: result.note,
        );
    if (context.mounted) Toast.show(context, '已记录今天的训练');
  }

  Future<void> _toggleRest(
    BuildContext context,
    WidgetRef ref,
    bool restToday,
  ) async {
    final repository = ref.read(workoutRepositoryProvider);
    final date = todayYmd();
    if (restToday) {
      await repository.clearRestDay(habitId, date);
      if (context.mounted) Toast.show(context, '已恢复为计划训练日');
      return;
    }
    await repository.setRestDay(habitId: habitId, date: date, note: '临时休息');
    if (context.mounted) Toast.show(context, '今天已调整为休息，不生成训练完成');
  }
}

class _ProjectList extends ConsumerStatefulWidget {
  const _ProjectList({required this.habitId});
  final String habitId;

  @override
  ConsumerState<_ProjectList> createState() => _ProjectListState();
}

class _ProjectListState extends ConsumerState<_ProjectList> {
  String get habitId => widget.habitId;
  bool _opening = false;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        children: [
          Expanded(
            child: Text('运动项目', style: Theme.of(context).textTheme.titleMedium),
          ),
          TextButton.icon(
            onPressed: () => editWorkoutProject(context),
            icon: const Icon(Icons.add, size: 18),
            label: const Text('添加项目'),
          ),
        ],
      ),
      Text(
        '点击项目记录今天的运动，也可以按训练计划进行。',
        style: Theme.of(context).textTheme.bodySmall,
      ),
      const SizedBox(height: 8),
      ref
          .watch(workoutProjectsProvider)
          .when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (_, _) => const Text('运动项目读取失败，请稍后重试'),
            data: (projects) => projects.isEmpty
                ? const AppCard(child: Text('还没有运动项目，点击“添加项目”创建自己的列表。'))
                : AppCard(
                    child: Column(
                      children: [
                        for (var i = 0; i < projects.length; i++) ...[
                          if (i > 0) const Divider(height: 1),
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            minLeadingWidth: 24,
                            horizontalTitleGap: 8,
                            leading: Icon(switch (WorkoutExerciseMode.parse(
                              projects[i].mode,
                            )) {
                              WorkoutExerciseMode.cardio =>
                                Icons.directions_run,
                              WorkoutExerciseMode.time => Icons.timer_outlined,
                              _ => Icons.fitness_center,
                            }),
                            title: Text(
                              projects[i].name,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text(
                              '${WorkoutExerciseMode.parse(projects[i].mode).label}'
                              '${projects[i].unit == null ? '' : ' · ${projects[i].unit}'}',
                            ),
                            onTap: _opening
                                ? null
                                : () => _start(context, ref, projects[i]),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                _ProjectProgressLabel(
                                  habitId: habitId,
                                  project: projects[i],
                                ),
                                const SizedBox(width: 8),
                                SizedBox(
                                  width: 76,
                                  height: 40,
                                  child: Tooltip(
                                    message: '完成一次${projects[i].name}',
                                    child: FilledButton.tonal(
                                      onPressed: () => _increment(projects[i]),
                                      style: FilledButton.styleFrom(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                        ),
                                        shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(
                                            10,
                                          ),
                                        ),
                                        textStyle: Theme.of(context)
                                            .textTheme
                                            .labelMedium
                                            ?.copyWith(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w600,
                                            ),
                                      ),
                                      child: const Text('完成一次'),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
          ),
    ],
  );

  Future<void> _increment(WorkoutProjectRow project) async {
    final repository = ref.read(workoutRepositoryProvider);
    final date = ref.read(todayDateProvider);
    try {
      final id = await repository.incrementProjectCompletion(
        habitId: habitId,
        date: date,
        projectId: project.id,
      );
      if (!mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      messenger.removeCurrentSnackBar();
      messenger.showSnackBar(
        SnackBar(
          content: Text('已记录一次${project.name}'),
          duration: const Duration(seconds: 3),
          action: SnackBarAction(
            label: '撤销',
            onPressed: () async {
              try {
                await repository.undoProjectCompletion(id);
              } catch (_) {
                if (mounted) Toast.show(context, '撤销未成功，请在训练记录中调整');
              }
            },
          ),
        ),
      );
    } catch (_) {
      if (mounted) Toast.show(context, '完成记录未保存，请重试');
    }
  }

  Future<void> _start(
    BuildContext context,
    WidgetRef ref,
    WorkoutProjectRow project,
  ) async {
    if (_opening) return;
    setState(() => _opening = true);
    try {
      final mode = WorkoutExerciseMode.parse(project.mode);
      final repository = ref.read(workoutRepositoryProvider);
      final date = ref.read(todayDateProvider);
      final existing = await repository.findProjectSession(
        habitId,
        date,
        workoutExerciseKey(project.name, mode, project.unit),
      );
      if (!context.mounted) return;
      if (existing != null) {
        context.push('/today/habit/$habitId/workout/edit?session=$existing');
        return;
      }
      final id = await ref
          .read(workoutRepositoryProvider)
          .saveSession(
            WorkoutSessionDraft(
              habitId: habitId,
              date: date,
              name: project.name,
              mode: 'detail',
              status: 'draft',
              startedAt: DateTime.now().toIso8601String(),
              exercises: [
                WorkoutExerciseDraft(
                  name: project.name,
                  mode: mode,
                  unit: project.unit,
                  sets: List.generate(
                    mode == WorkoutExerciseMode.cardio ? 1 : 3,
                    (_) => const WorkoutSetDraft(),
                  ),
                ),
              ],
            ),
            complete: false,
          );
      if (context.mounted) {
        context.push('/today/habit/$habitId/workout/edit?session=$id');
      }
    } catch (_) {
      if (context.mounted) Toast.show(context, '暂时无法打开运动记录，请重试');
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }
}

class _ProjectProgressLabel extends ConsumerWidget {
  const _ProjectProgressLabel({required this.habitId, required this.project});
  final String habitId;
  final WorkoutProjectRow project;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final progress = ref.watch(
      workoutProjectProgressProvider((
        habitId: habitId,
        date: ref.watch(todayDateProvider),
      )),
    );
    final key = workoutExerciseKey(
      project.name,
      WorkoutExerciseMode.parse(project.mode),
      project.unit,
    );
    final labels =
        (progress.valueOrNull?[key] ?? const WorkoutProjectProgress()).labels(
          key.mode,
        );
    final style = Theme.of(context).textTheme.bodySmall;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Text(
          progress.hasError
              ? '计划暂不可用'
              : progress.isLoading
              ? '计划 —'
              : labels.planned,
          style: style,
        ),
        const SizedBox(height: 2),
        Text(
          progress.hasError
              ? '完成暂不可用'
              : progress.isLoading
              ? '完成 —'
              : labels.completed,
          style: style?.copyWith(
            color: Theme.of(context).colorScheme.primary,
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}

class _SessionList extends ConsumerWidget {
  const _SessionList({required this.habitId, required this.sessions});

  final String habitId;
  final List<WorkoutSessionRow> sessions;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final summaries =
        ref.watch(workoutSummariesProvider(habitId)).valueOrNull ?? {};
    final theme = Theme.of(context);
    return AppCard(
      child: Column(
        children: [
          for (var i = 0; i < sessions.length; i++) ...[
            if (i > 0) const Divider(height: 16),
            InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () => context.push(
                '/today/habit/$habitId/workout/edit?session=${sessions[i].id}',
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            sessions[i].name,
                            style: theme.textTheme.titleMedium,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '${_subtitle(sessions[i])}${summaries[sessions[i].id] == null ? '' : ' · ${summaries[sessions[i].id]!.exercises} 个动作 · ${summaries[sessions[i].id]!.sets} 组'}',
                            style: theme.textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                    const Icon(Icons.chevron_right, size: 20),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  String _subtitle(WorkoutSessionRow session) {
    if (session.status == 'draft') return '草稿 · 点击继续记录';
    final parts = <String>[
      switch (session.mode) {
        'quick' => '简要记录 · 未填写明细',
        'legacy' => '原打卡记录 · 无训练明细',
        _ => '详细记录',
      },
    ];
    if (session.durationSeconds != null) {
      parts.add(formatWorkoutDuration(session.durationSeconds!));
    }
    if (session.note != null && session.note!.trim().isNotEmpty) {
      parts.add(session.note!.trim());
    }
    return parts.join(' · ');
  }
}

class _QuickRecordResult {
  const _QuickRecordResult({this.name, this.durationMinutes, this.note});

  final String? name;
  final int? durationMinutes;
  final String? note;
}

class _QuickRecordSheet extends StatefulWidget {
  const _QuickRecordSheet();

  @override
  State<_QuickRecordSheet> createState() => _QuickRecordSheetState();
}

class _QuickRecordSheetState extends State<_QuickRecordSheet> {
  final _name = TextEditingController();
  final _duration = TextEditingController();
  final _note = TextEditingController();

  @override
  void dispose() {
    _name.dispose();
    _duration.dispose();
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('只保留今天练过了；之后可以在同一条记录里补充动作明细。', style: theme.textTheme.bodySmall),
        const SizedBox(height: 12),
        TextField(
          controller: _name,
          maxLength: 20,
          decoration: const InputDecoration(
            labelText: '训练名称（可选）',
            hintText: '如：上肢训练、晚间跑步',
          ),
        ),
        TextField(
          controller: _duration,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(labelText: '时长（分钟，可选）'),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _note,
          decoration: const InputDecoration(labelText: '备注（可选）'),
        ),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: () {
            final minutes = int.tryParse(_duration.text.trim());
            Navigator.of(context).pop(
              _QuickRecordResult(
                name: _name.text.trim().isEmpty ? null : _name.text.trim(),
                durationMinutes: minutes == null || minutes <= 0
                    ? null
                    : minutes,
                note: _note.text.trim().isEmpty ? null : _note.text.trim(),
              ),
            );
          },
          child: const Text('保存'),
        ),
      ],
    );
  }
}
