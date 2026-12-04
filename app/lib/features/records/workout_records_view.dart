import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/providers.dart';
import '../../domain/workout/workout_review.dart';
import '../../domain/workout/workout_rules.dart';
import '../../shared/widgets/app_card.dart';
import '../workout/workout_providers.dart';
import 'records_providers.dart';

class WorkoutRecordsView extends ConsumerWidget {
  const WorkoutRecordsView({super.key});
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sessions = ref.watch(allWorkoutSessionsProvider);
    final results = ref.watch(workoutResultsProvider);
    final month = ref.watch(recordsMonthProvider);
    final theme = Theme.of(context);
    if (sessions.hasError || results.hasError) {
      return AppCard(
        child: Column(
          children: [
            const Text('训练记录读取失败'),
            TextButton(
              onPressed: () {
                ref.invalidate(allWorkoutSessionsProvider);
                ref.invalidate(workoutResultsProvider);
              },
              child: const Text('重试'),
            ),
          ],
        ),
      );
    }
    if (sessions.isLoading || results.isLoading) {
      return const Center(child: CircularProgressIndicator());
    }
    final review = WorkoutReview(
      sessions: sessions.requireValue,
      results: results.requireValue,
      year: month.year,
      month: month.month,
      today: ref.watch(todayDateProvider),
    );
    final now = DateTime.now();
    final bound = ref.watch(boundWorkoutHabitIdProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppCard(
          child: Row(
            children: [
              IconButton(
                tooltip: '上个月',
                icon: const Icon(Icons.chevron_left),
                onPressed: () => ref.read(recordsMonthProvider.notifier).state =
                    DateTime(month.year, month.month - 1),
              ),
              Expanded(
                child: Text(
                  DateFormat('yyyy年M月').format(month),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleMedium,
                ),
              ),
              IconButton(
                tooltip: '下个月',
                icon: const Icon(Icons.chevron_right),
                onPressed: month.isBefore(DateTime(now.year, now.month))
                    ? () => ref.read(recordsMonthProvider.notifier).state =
                          DateTime(month.year, month.month + 1)
                    : null,
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('训练积累', style: theme.textTheme.titleMedium),
              const SizedBox(height: 16),
              Wrap(
                spacing: 12,
                runSpacing: 20,
                children: [
                  _Metric(label: '训练天数', value: '${review.trainingDays} 天'),
                  _Metric(label: '训练场次', value: '${review.training.length} 次'),
                  _Metric(label: '完成组数', value: '${review.completed.length} 组'),
                  _Metric(
                    label: '记录时长',
                    value: review.durationSeconds == 0
                        ? '—'
                        : formatWorkoutDuration(review.durationSeconds),
                  ),
                  _Metric(
                    label: '有氧距离',
                    value: review.distanceMeters == 0
                        ? '—'
                        : '${(review.distanceMeters / 1000).toStringAsFixed(2)} km',
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Text(
                '同一天多次训练只计一个训练日；草稿与未勾选的组不计入结果。',
                style: theme.textTheme.bodySmall,
              ),
              if (review.legacyDays > 0) ...[
                const SizedBox(height: 8),
                Text(
                  '另保留 ${review.legacyDays} 天原打卡记录，未补推训练明细。',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 16),
        if (review.training.isEmpty)
          AppCard(
            child: Column(
              children: [
                const Icon(Icons.fitness_center, size: 32),
                const SizedBox(height: 12),
                const Text('这个月还没有完成的训练记录'),
                const SizedBox(height: 8),
                Text(
                  '从首页的健身卡片选择运动项目，或按自己的训练计划开始。',
                  style: theme.textTheme.bodySmall,
                ),
                if (bound != null)
                  TextButton(
                    onPressed: () =>
                        context.push('/today/habit/$bound/workout'),
                    child: const Text('去记录训练'),
                  ),
              ],
            ),
          ),
        if (review.byExercise.isNotEmpty) ...[
          Text('单项表现', style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          Text('按相同项目、记录方式和重量口径回顾本月完成组。', style: theme.textTheme.bodySmall),
          const SizedBox(height: 8),
          AppCard(
            child: Column(
              children: [
                for (final entry in review.byExercise.entries)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    isThreeLine: true,
                    title: Text(
                      '${entry.key.name}${entry.key.unit == null ? '' : ' · ${entry.key.unit}'}',
                    ),
                    subtitle: Text(
                      '最近 ${entry.value.first.date.substring(5)}：${workoutResultLabel(entry.value.first)}\n'
                      '本月最好：${workoutResultLabel(bestWorkoutResult(entry.value))}',
                    ),
                  ),
              ],
            ),
          ),
        ],
        if (review.training.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text('训练记录', style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          AppCard(
            child: Column(
              children: [
                for (final session in review.training)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(session.name),
                    subtitle: Text(
                      '${session.date} · ${session.mode == 'quick' ? (session.note?.startsWith('快捷完成') == true ? session.note! : '简要记录') : '${review.completed.where((row) => row.sessionId == session.id).length} 个完成组'}',
                    ),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => context.push(
                      '/today/habit/${session.habitId}/workout/edit?session=${session.id}',
                    ),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _Metric extends StatelessWidget {
  const _Metric({required this.label, required this.value});
  final String label, value;
  @override
  Widget build(BuildContext context) => SizedBox(
    width: 120,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(value, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 4),
        Text(label, style: Theme.of(context).textTheme.bodySmall),
      ],
    ),
  );
}
