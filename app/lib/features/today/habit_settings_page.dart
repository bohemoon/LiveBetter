import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../data/providers.dart';
import '../../domain/workout/workout_rules.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/habit_background_card.dart';
import '../../shared/widgets/toast.dart';
import '../workout/workout_providers.dart';
import '../workout/workout_project_sheet.dart';
import 'today_providers.dart';

class HabitSettingsButton extends StatelessWidget {
  const HabitSettingsButton({super.key, required this.habitId});
  final String habitId;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: '卡片设置',
    icon: const Icon(Icons.settings_outlined),
    onPressed: () => context.push('/today/habit/$habitId/settings'),
  );
}

/// 外观、项目信息和记录方式集中在详情右上角的设置中。
class HabitSettingsPage extends ConsumerWidget {
  const HabitSettingsPage({super.key, required this.habitId});
  final String habitId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final habit = ref.watch(habitByIdProvider(habitId));
    final bound = ref.watch(workoutBindingOfProvider(habitId)) != null;
    return Scaffold(
      appBar: AppBar(title: const Text('卡片设置')),
      body: habit == null
          ? const Center(child: Text('未找到该打卡项'))
          : ListView(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
              children: [
                Text(habit.name, style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 16),
                HabitBackgroundCard(habit: habit),
                const SizedBox(height: 12),
                AppCard(
                  child: ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.edit_outlined),
                    title: const Text('项目信息'),
                    subtitle: const Text('修改名称、别名和项目设置'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () =>
                        context.push('/today/habit/$habitId/settings/edit'),
                  ),
                ),
                if (bound) ...[
                  const SizedBox(height: 12),
                  AppCard(
                    child: ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.fitness_center),
                      title: const Text('管理运动项目'),
                      subtitle: const Text('编辑名称、记录方式或删除项目'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => manageWorkoutProjects(context),
                    ),
                  ),
                ],
                if (bound || canBindWorkout(habit)) ...[
                  const SizedBox(height: 12),
                  AppCard(
                    child: ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.fitness_center),
                      title: Text(bound ? '停用详细训练记录' : '启用详细训练记录'),
                      subtitle: Text(bound ? '保留历史，恢复普通打卡' : '展开运动项目与训练计划'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () async {
                        if (!bound) {
                          context.push('/today/habit/$habitId/workout');
                          return;
                        }
                        final confirm = await showDialog<bool>(
                          context: context,
                          builder: (ctx) => AlertDialog(
                            title: const Text('停用详细训练记录？'),
                            content: const Text('今天起恢复普通打卡，历史训练和以前的安排仍会保留。'),
                            actions: [
                              TextButton(
                                onPressed: () => Navigator.pop(ctx, false),
                                child: const Text('取消'),
                              ),
                              FilledButton(
                                onPressed: () => Navigator.pop(ctx, true),
                                child: const Text('停用'),
                              ),
                            ],
                          ),
                        );
                        if (confirm != true) return;
                        try {
                          await ref.read(workoutRepositoryProvider).unbind();
                          if (context.mounted) Toast.show(context, '已恢复普通打卡');
                        } catch (_) {
                          if (context.mounted) Toast.show(context, '暂未停用，请重试');
                        }
                      },
                    ),
                  ),
                ],
              ],
            ),
    );
  }
}
