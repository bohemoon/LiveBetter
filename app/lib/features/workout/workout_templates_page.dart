import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/date_utils.dart';
import '../../data/db/database.dart';
import '../../data/providers.dart';
import '../../data/repositories/workout_repository.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/toast.dart';
import 'workout_providers.dart';

/// 训练计划列表：使用、重命名、删除。
class WorkoutTemplatesPage extends ConsumerWidget {
  const WorkoutTemplatesPage({super.key, required this.habitId});

  final String habitId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final templatesAsync = ref.watch(workoutTemplatesProvider);

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: const Text('训练计划'),
        actions: [
          IconButton(
            tooltip: '新建计划',
            icon: const Icon(Icons.add),
            onPressed: () =>
                context.push('/today/habit/$habitId/workout/plans/edit'),
          ),
        ],
      ),
      body: templatesAsync.when(
        loading: () =>
            const Center(child: CircularProgressIndicator(strokeWidth: 2)),
        error: (error, _) =>
            Center(child: Text('计划读取失败', style: theme.textTheme.bodySmall)),
        data: (templates) {
          return ListView.separated(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
            itemCount: templates.length + 1,
            separatorBuilder: (_, _) => const SizedBox(height: 12),
            itemBuilder: (context, index) {
              if (index == 0) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    AppCard(
                      child: ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.calendar_month_outlined),
                        title: const Text('训练日安排'),
                        subtitle: const Text('自由训练、每周训练日与休息日'),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => context.push(
                          '/today/habit/$habitId/workout/schedule',
                        ),
                      ),
                    ),
                    const SizedBox(height: 20),
                    Text('我的训练计划', style: theme.textTheme.titleMedium),
                    const SizedBox(height: 8),
                    Text(
                      '为每次训练组合运动项目，设定目标组数、次数与重量。',
                      style: theme.textTheme.bodySmall,
                    ),
                    if (templates.isEmpty) ...[
                      const SizedBox(height: 16),
                      FilledButton.icon(
                        onPressed: () => context.push(
                          '/today/habit/$habitId/workout/plans/edit',
                        ),
                        icon: const Icon(Icons.add),
                        label: const Text('定制第一个计划'),
                      ),
                    ],
                  ],
                );
              }
              final template = templates[index - 1];
              return AppCard(
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    template.name,
                    style: theme.textTheme.titleMedium,
                  ),
                  subtitle: Text('点击使用计划', style: theme.textTheme.bodySmall),
                  trailing: PopupMenuButton<String>(
                    onSelected: (value) =>
                        _handle(context, ref, value, template),
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: 'use', child: Text('使用')),
                      PopupMenuItem(value: 'edit', child: Text('编辑动作和组')),
                      PopupMenuItem(value: 'rename', child: Text('重命名')),
                      PopupMenuItem(value: 'delete', child: Text('删除')),
                    ],
                  ),
                  onTap: () => _use(context, ref, template),
                ),
              );
            },
          );
        },
      ),
    );
  }

  Future<void> _handle(
    BuildContext context,
    WidgetRef ref,
    String action,
    WorkoutTemplateRow template,
  ) async {
    if (action == 'edit') {
      context.push(
        '/today/habit/$habitId/workout/plans/edit?template=${template.id}',
      );
    } else if (action == 'rename') {
      await _rename(context, ref, template);
    } else if (action == 'delete') {
      await _delete(context, ref, template);
    } else {
      await _use(context, ref, template);
    }
  }

  Future<void> _use(
    BuildContext context,
    WidgetRef ref,
    WorkoutTemplateRow template,
  ) async {
    final id = await ref
        .read(workoutRepositoryProvider)
        .createDraftFromTemplate(
          habitId: habitId,
          date: todayYmd(),
          templateId: template.id,
        );
    if (!context.mounted) return;
    context.push('/today/habit/$habitId/workout/edit?session=$id');
  }

  Future<void> _rename(
    BuildContext context,
    WidgetRef ref,
    WorkoutTemplateRow template,
  ) async {
    final controller = TextEditingController(text: template.name);
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('重命名计划'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 20,
          decoration: const InputDecoration(labelText: '计划名称'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(controller.text.trim()),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (name == null || name.isEmpty) return;
    final draft = await ref
        .read(workoutRepositoryProvider)
        .loadTemplateDraft(template.id);
    if (draft == null) return;
    await ref
        .read(workoutRepositoryProvider)
        .saveTemplate(
          WorkoutTemplateDraft(
            id: draft.id,
            name: name,
            exercises: draft.exercises,
          ),
        );
    if (context.mounted) Toast.show(context, '计划已重命名');
  }

  Future<void> _delete(
    BuildContext context,
    WidgetRef ref,
    WorkoutTemplateRow template,
  ) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('删除计划「${template.name}」？'),
        content: const Text('只删除计划，不影响已经保存的训练记录。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    await ref.read(workoutRepositoryProvider).deleteTemplate(template.id);
    if (context.mounted) Toast.show(context, '计划已删除');
  }
}
