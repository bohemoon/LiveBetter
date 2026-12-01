import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/date_utils.dart';
import '../../data/db/database.dart';
import '../../data/providers.dart';
import '../../domain/workout/workout_rules.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/toast.dart';
import 'workout_providers.dart';

/// 历史训练：按日期查看、按动作搜索、复制或删除。
class WorkoutHistoryPage extends ConsumerStatefulWidget {
  const WorkoutHistoryPage({super.key, required this.habitId});

  final String habitId;

  @override
  ConsumerState<WorkoutHistoryPage> createState() => _WorkoutHistoryPageState();
}

class _WorkoutHistoryPageState extends ConsumerState<WorkoutHistoryPage> {
  final _search = TextEditingController();
  late Future<Map<String, List<String>>> _exerciseNames;

  @override
  void initState() {
    super.initState();
    _exerciseNames = _loadNames();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<Map<String, List<String>>> _loadNames() {
    return ref
        .read(workoutRepositoryProvider)
        .exerciseNamesBySession(widget.habitId);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final sessions = ref.watch(workoutSessionsProvider(widget.habitId));
    final query = _search.text.trim().toLowerCase();

    return Scaffold(
      appBar: AppBar(titleSpacing: 0, title: const Text('历史记录')),
      body: sessions.when(
        loading: () =>
            const Center(child: CircularProgressIndicator(strokeWidth: 2)),
        error: (error, _) =>
            Center(child: Text('历史读取失败', style: theme.textTheme.bodySmall)),
        data: (rows) {
          final done = rows.where((row) => row.status == 'done').toList();
          return FutureBuilder<Map<String, List<String>>>(
            future: _exerciseNames,
            builder: (context, snapshot) {
              final names = snapshot.data ?? const <String, List<String>>{};
              final filtered = query.isEmpty
                  ? done
                  : done.where((row) {
                      if (row.name.toLowerCase().contains(query)) return true;
                      final exercises = names[row.id] ?? const <String>[];
                      return exercises.any(
                        (name) => name.toLowerCase().contains(query),
                      );
                    }).toList();
              return Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
                    child: TextField(
                      controller: _search,
                      onChanged: (_) => setState(() {}),
                      decoration: const InputDecoration(
                        hintText: '搜索训练名称或动作',
                        prefixIcon: Icon(Icons.search, size: 20),
                        isDense: true,
                      ),
                    ),
                  ),
                  Expanded(
                    child: filtered.isEmpty
                        ? Center(
                            child: Text(
                              done.isEmpty ? '还没有完成的训练' : '没有匹配的记录',
                              style: theme.textTheme.bodySmall,
                            ),
                          )
                        : ListView.separated(
                            padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
                            itemCount: filtered.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(height: 12),
                            itemBuilder: (context, index) {
                              final session = filtered[index];
                              return AppCard(
                                child: ListTile(
                                  contentPadding: EdgeInsets.zero,
                                  title: Text(
                                    session.name,
                                    style: theme.textTheme.titleMedium,
                                  ),
                                  subtitle: Text(
                                    _subtitle(session),
                                    style: theme.textTheme.bodySmall,
                                  ),
                                  trailing: PopupMenuButton<String>(
                                    onSelected: (value) =>
                                        _handle(value, session),
                                    itemBuilder: (_) => const [
                                      PopupMenuItem(
                                        value: 'copy',
                                        child: Text('复制为今天的草稿'),
                                      ),
                                      PopupMenuItem(
                                        value: 'delete',
                                        child: Text('删除'),
                                      ),
                                    ],
                                  ),
                                  onTap: () async {
                                    await context.push(
                                      '/today/habit/${widget.habitId}/workout/edit?session=${session.id}',
                                    );
                                    if (mounted) {
                                      setState(
                                        () => _exerciseNames = _loadNames(),
                                      );
                                    }
                                  },
                                ),
                              );
                            },
                          ),
                  ),
                ],
              );
            },
          );
        },
      ),
    );
  }

  String _subtitle(WorkoutSessionRow session) {
    final parts = <String>[session.date];
    if (session.mode == 'quick') {
      parts.add('简要记录');
    } else if (session.mode == 'legacy') {
      parts.add('原打卡记录');
    } else {
      parts.add('详细记录');
    }
    if (session.durationSeconds != null) {
      parts.add(formatWorkoutDuration(session.durationSeconds!));
    }
    return parts.join(' · ');
  }

  Future<void> _handle(String action, WorkoutSessionRow session) async {
    if (action == 'copy') {
      final id = await ref
          .read(workoutRepositoryProvider)
          .createDraftFromSession(
            habitId: widget.habitId,
            date: todayYmd(),
            sourceSessionId: session.id,
          );
      if (!mounted) return;
      context.push('/today/habit/${widget.habitId}/workout/edit?session=$id');
      return;
    }

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除这次训练？'),
        content: const Text('删除后不可恢复；如果删除当天最后一次训练，当天打卡也会一并撤销。'),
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
    await ref.read(workoutRepositoryProvider).deleteSession(session.id);
    if (!mounted) return;
    Toast.show(context, '已删除训练');
    setState(() {
      _exerciseNames = _loadNames();
    });
  }
}
