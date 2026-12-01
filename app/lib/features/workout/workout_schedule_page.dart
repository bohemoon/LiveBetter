import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/date_utils.dart';
import '../../data/db/database.dart';
import '../../data/providers.dart';
import '../../domain/workout/workout_rules.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/segmented_control.dart';
import '../../shared/widgets/toast.dart';
import 'workout_providers.dart';

/// 训练安排：自由记录或按星期，休息日不计入全局完成率。
class WorkoutSchedulePage extends ConsumerStatefulWidget {
  const WorkoutSchedulePage({super.key, required this.habitId});

  final String habitId;

  @override
  ConsumerState<WorkoutSchedulePage> createState() =>
      _WorkoutSchedulePageState();
}

class _WorkoutSchedulePageState extends ConsumerState<WorkoutSchedulePage> {
  WorkoutScheduleMode _mode = WorkoutScheduleMode.free;
  final Set<int> _weekdays = {1, 3, 5};

  List<WorkoutScheduleRow> _versions = const [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final repository = ref.read(workoutRepositoryProvider);
    final rows = await repository.watchScheduleRows(widget.habitId).first;
    if (!mounted) return;
    setState(() {
      _versions = rows;
      if (rows.isNotEmpty) {
        final latest = rows.last;
        final parsed = WorkoutScheduleMode.parse(latest.mode);
        _mode = parsed == WorkoutScheduleMode.standard
            ? WorkoutScheduleMode.free
            : parsed;
        _weekdays
          ..clear()
          ..addAll(weekdaySet(latest.weekdays));
      }
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final restDays =
        ref.watch(workoutRestDaysProvider(widget.habitId)).valueOrNull ??
        const <WorkoutRestDayRow>[];

    if (_loading) {
      return Scaffold(
        appBar: AppBar(titleSpacing: 0, title: const Text('训练安排')),
        body: const Center(child: CircularProgressIndicator(strokeWidth: 2)),
      );
    }

    return Scaffold(
      appBar: AppBar(titleSpacing: 0, title: const Text('训练安排')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
        children: [
          Text(
            '安排只影响全局完成率与提醒，不会改变已经保存的训练记录。',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 16),
          AppCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SegmentedControl<WorkoutScheduleMode>(
                  value: _mode,
                  options: const [
                    SegmentedOption(
                      value: WorkoutScheduleMode.free,
                      label: '自由记录',
                    ),
                    SegmentedOption(
                      value: WorkoutScheduleMode.weekdays,
                      label: '按星期',
                    ),
                  ],
                  onChanged: (value) => setState(() => _mode = value),
                ),
                const SizedBox(height: 12),
                if (_mode == WorkoutScheduleMode.free)
                  Text(
                    '想练的时候记录，不做每日连续要求；健身项不参与全局每日完成率，详情展示实际训练天数。',
                    style: theme.textTheme.bodySmall?.copyWith(height: 1.6),
                  )
                else ...[
                  Text('选择计划训练的星期', style: theme.textTheme.bodySmall),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (var day = 1; day <= 7; day++)
                        FilterChip(
                          label: Text(_weekdayLabel(day)),
                          selected: _weekdays.contains(day),
                          onSelected: (selected) => setState(() {
                            if (selected) {
                              _weekdays.add(day);
                            } else {
                              _weekdays.remove(day);
                            }
                          }),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text(
                    '仅计划训练日计入全局每日完成率；休息日不生成训练完成，也不会拉低稳定度。',
                    style: theme.textTheme.bodySmall?.copyWith(height: 1.6),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 20),
          Text(
            _versions.isEmpty ? '保存后从今天生效' : '新的安排从明天生效，补记旧日期仍按当时的安排解释',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
          FilledButton(
            onPressed:
                _mode == WorkoutScheduleMode.weekdays && _weekdays.isEmpty
                ? null
                : _save,
            child: const Text('保存安排'),
          ),
          if (restDays.isNotEmpty) ...[
            const SizedBox(height: 28),
            Text('临时休息日', style: theme.textTheme.bodySmall),
            const SizedBox(height: 8),
            AppCard(
              child: Column(
                children: [
                  for (var i = 0; i < restDays.length; i++) ...[
                    if (i > 0) const Divider(height: 12),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(restDays[i].date),
                      subtitle: Text(
                        restDays[i].note == null || restDays[i].note!.isEmpty
                            ? '临时休息'
                            : restDays[i].note!,
                        style: theme.textTheme.bodySmall,
                      ),
                      trailing: IconButton(
                        tooltip: '取消休息',
                        icon: const Icon(Icons.undo, size: 18),
                        onPressed: () => _clearRest(restDays[i].date),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  String _weekdayLabel(int day) {
    const labels = ['一', '二', '三', '四', '五', '六', '日'];
    return labels[day - 1];
  }

  Future<void> _save() async {
    final tomorrow = formatYmd(DateTime.now().add(const Duration(days: 1)));
    await ref
        .read(workoutRepositoryProvider)
        .saveSchedule(
          habitId: widget.habitId,
          mode: _mode,
          weekdays: _mode == WorkoutScheduleMode.weekdays ? _weekdays : {},
          effectiveFrom: _versions.isEmpty ? todayYmd() : tomorrow,
        );
    if (!mounted) return;
    Toast.show(context, '训练安排已保存');
    await _load();
  }

  Future<void> _clearRest(String date) async {
    await ref
        .read(workoutRepositoryProvider)
        .clearRestDay(widget.habitId, date);
    if (mounted) Toast.show(context, '已恢复计划安排');
  }
}
