import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/db/database.dart';
import '../../data/providers.dart';
import '../../domain/workout/workout_rules.dart';
import '../../shared/widgets/app_bottom_sheet.dart';
import '../../shared/widgets/toast.dart';
import 'workout_providers.dart';

Future<String?> editWorkoutProject(
  BuildContext context, {
  WorkoutProjectRow? project,
}) => AppBottomSheet.show<String>(
  context: context,
  title: project == null ? '添加运动项目' : '编辑运动项目',
  builder: (_) => _ProjectForm(project: project),
);

Future<WorkoutProjectRow?> pickWorkoutProject(BuildContext context) =>
    AppBottomSheet.show<WorkoutProjectRow>(
      context: context,
      title: '选择运动项目',
      builder: (_) => const _ProjectPicker(),
    );

Future<void> manageWorkoutProjects(BuildContext context) async {
  await AppBottomSheet.show<void>(
    context: context,
    title: '管理运动项目',
    builder: (_) => const _ProjectManager(),
  );
}

class _ProjectManager extends ConsumerWidget {
  const _ProjectManager();

  @override
  Widget build(BuildContext context, WidgetRef ref) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 420),
        child: ref
            .watch(workoutProjectsProvider)
            .when(
              loading: () => const SizedBox(
                height: 80,
                child: Center(child: CircularProgressIndicator()),
              ),
              error: (_, _) => const Text('运动项目读取失败，请稍后重试'),
              data: (projects) => projects.isEmpty
                  ? const Text('还没有运动项目，可在下方添加。')
                  : ListView.separated(
                      shrinkWrap: true,
                      itemCount: projects.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (context, index) {
                        final project = projects[index];
                        return ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(project.name),
                          subtitle: Text(
                            '${WorkoutExerciseMode.parse(project.mode).label}${project.unit == null ? '' : ' · ${project.unit}'}',
                          ),
                          onTap: () =>
                              editWorkoutProject(context, project: project),
                          trailing: IconButton(
                            tooltip: '删除${project.name}',
                            icon: const Icon(Icons.delete_outline),
                            onPressed: () => _delete(context, ref, project),
                          ),
                        );
                      },
                    ),
            ),
      ),
      const SizedBox(height: 8),
      TextButton.icon(
        onPressed: () => editWorkoutProject(context),
        icon: const Icon(Icons.add),
        label: const Text('添加运动项目'),
      ),
    ],
  );

  Future<void> _delete(
    BuildContext context,
    WidgetRef ref,
    WorkoutProjectRow project,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('删除“${project.name}”？'),
        content: const Text('只从项目列表移除，已有训练记录和计划不会改变。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    try {
      await ref.read(workoutRepositoryProvider).deleteProject(project.id);
    } catch (_) {
      if (context.mounted) Toast.show(context, '删除未成功，请重试');
    }
  }
}

class _ProjectPicker extends ConsumerWidget {
  const _ProjectPicker();
  @override
  Widget build(BuildContext context, WidgetRef ref) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 320),
        child: ref
            .watch(workoutProjectsProvider)
            .when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (_, _) => const Text('运动项目读取失败'),
              data: (rows) => rows.isEmpty
                  ? const Text('添加一个自己的运动项目。')
                  : ListView(
                      shrinkWrap: true,
                      children: [
                        for (final row in rows)
                          ListTile(
                            title: Text(row.name),
                            subtitle: Text(
                              '${WorkoutExerciseMode.parse(row.mode).label}${row.unit == null ? '' : ' · ${row.unit}'}',
                            ),
                            trailing: const Icon(Icons.add, size: 18),
                            onTap: () => Navigator.pop(context, row),
                          ),
                      ],
                    ),
            ),
      ),
      const SizedBox(height: 8),
      TextButton.icon(
        icon: const Icon(Icons.add),
        label: const Text('自定义运动项目'),
        onPressed: () async {
          final id = await editWorkoutProject(context);
          if (id == null || !context.mounted) return;
          final rows = await ref
              .read(workoutRepositoryProvider)
              .watchProjects()
              .first;
          if (context.mounted) {
            Navigator.pop(context, rows.firstWhere((row) => row.id == id));
          }
        },
      ),
    ],
  );
}

class _ProjectForm extends ConsumerStatefulWidget {
  const _ProjectForm({this.project});
  final WorkoutProjectRow? project;
  @override
  ConsumerState<_ProjectForm> createState() => _ProjectFormState();
}

class _ProjectFormState extends ConsumerState<_ProjectForm> {
  late final _name = TextEditingController(text: widget.project?.name ?? '');
  late WorkoutExerciseMode _mode = WorkoutExerciseMode.parse(
    widget.project?.mode,
  );
  late String _unit = widget.project?.unit ?? 'kg';
  bool _saving = false;
  String? _error;
  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      TextField(
        controller: _name,
        maxLength: 30,
        decoration: const InputDecoration(
          labelText: '运动项目名称',
          hintText: '如：哑铃卧推、跑步、羽毛球',
        ),
      ),
      const SizedBox(height: 12),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final mode in WorkoutExerciseMode.values)
            ChoiceChip(
              label: Text(mode.label),
              selected: _mode == mode,
              onSelected: _saving ? null : (_) => setState(() => _mode = mode),
            ),
        ],
      ),
      if (_mode == WorkoutExerciseMode.weight) ...[
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(
          initialValue: _unit,
          decoration: const InputDecoration(labelText: '重量口径'),
          items: const [
            DropdownMenuItem(value: 'kg', child: Text('kg（未区分）')),
            DropdownMenuItem(value: 'kg/只', child: Text('kg/只（单只哑铃）')),
            DropdownMenuItem(value: 'kg/合计', child: Text('kg/合计（总重）')),
          ],
          onChanged: _saving ? null : (value) => setState(() => _unit = value!),
        ),
      ],
      if (_error != null) ...[
        const SizedBox(height: 12),
        Text(
          _error!,
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
      ],
      const SizedBox(height: 20),
      FilledButton(
        onPressed: _saving ? null : _save,
        child: Text(_saving ? '保存中…' : '保存运动项目'),
      ),
    ],
  );

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final id = await ref
          .read(workoutRepositoryProvider)
          .saveProject(
            id: widget.project?.id,
            name: _name.text,
            mode: _mode,
            unit: _unit,
          );
      if (mounted) Navigator.pop(context, id);
    } catch (error) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = error is ArgumentError ? '${error.message}' : '保存未成功，请重试';
        });
      }
    }
  }
}
