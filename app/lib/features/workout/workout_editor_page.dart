import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/date_utils.dart';
import '../../data/providers.dart';
import '../../data/repositories/workout_repository.dart';
import '../../domain/workout/workout_rules.dart';
import '../../shared/widgets/app_bottom_sheet.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/toast.dart';

/// 训练编辑：会话模式记录一次训练，模板模式维护可复用配置。
class WorkoutEditorPage extends ConsumerStatefulWidget {
  const WorkoutEditorPage({
    super.key,
    required this.habitId,
    this.sessionId,
    this.templateId,
    this.newTemplate = false,
  });

  final String habitId;
  final String? sessionId;
  final String? templateId;
  final bool newTemplate;

  @override
  ConsumerState<WorkoutEditorPage> createState() => _WorkoutEditorPageState();
}

class _ExerciseEdit {
  _ExerciseEdit({
    required this.uid,
    required this.name,
    required this.mode,
    this.unit,
    List<_SetEdit>? sets,
  }) : sets = sets ?? [];

  final String uid;
  String name;
  WorkoutExerciseMode mode;
  String? unit;
  final List<_SetEdit> sets;
}

class _SetEdit {
  _SetEdit({
    this.weight,
    this.reps,
    this.durationSeconds,
    this.distanceMeters,
    this.completed = false,
  });

  final Object uid = Object();

  double? weight;
  int? reps;
  int? durationSeconds;
  int? distanceMeters;
  bool completed;
}

class _WorkoutEditorPageState extends ConsumerState<WorkoutEditorPage> {
  final _name = TextEditingController();
  final _note = TextEditingController();
  final _duration = TextEditingController();

  late final WorkoutRepository _repository = ref.read(
    workoutRepositoryProvider,
  );

  final List<_ExerciseEdit> _exercises = [];
  Map<WorkoutExerciseKey, String> _lastPerformance = const {};
  Timer? _autosave;
  late final AppLifecycleListener _lifecycle;
  Future<void> _saveQueue = Future.value();
  String? _sessionId;
  String? _saveError;
  bool _allowPop = false;
  bool _finishing = false;

  DateTime _date = DateTime.now();
  String _mode = 'detail';
  String _initialStatus = 'draft';
  String? _startedAt;
  String? _endedAt;
  int? _storedDurationSeconds;
  String? _storedDurationSource;

  bool _loading = true;
  bool _saving = false;
  bool _finished = false;
  int _uidSeq = 0;

  bool get _isTemplate => widget.templateId != null || widget.newTemplate;

  @override
  void initState() {
    super.initState();
    _sessionId = widget.sessionId;
    _name.addListener(_changed);
    _note.addListener(_changed);
    _duration.addListener(_changed);
    _lifecycle = AppLifecycleListener(onInactive: _flushDraft);
    _load();
  }

  @override
  void dispose() {
    _autosave?.cancel();
    _lifecycle.dispose();
    _name.dispose();
    _note.dispose();
    _duration.dispose();
    super.dispose();
  }

  void _changed() {
    if (_loading ||
        _isTemplate ||
        _finished ||
        _finishing ||
        _initialStatus == 'done') {
      return;
    }
    _autosave?.cancel();
    _autosave = Timer(const Duration(milliseconds: 400), _flushDraft);
  }

  void _flushDraft() {
    _autosave?.cancel();
    if (_loading ||
        _isTemplate ||
        _finished ||
        _finishing ||
        _initialStatus == 'done') {
      return;
    }
    unawaited(_persist(complete: false));
  }

  void _edit(VoidCallback change) {
    setState(change);
    _changed();
  }

  Future<void> _leave() async {
    if (_finishing) return;
    _autosave?.cancel();
    if (!_isTemplate &&
        !_finished &&
        !await _persist(complete: _initialStatus == 'done')) {
      return;
    }
    if (!mounted) return;
    setState(() => _allowPop = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.of(context).pop();
    });
  }

  Future<void> _load() async {
    final repository = ref.read(workoutRepositoryProvider);
    if (_isTemplate) {
      if (widget.templateId != null) {
        final draft = await repository.loadTemplateDraft(widget.templateId!);
        if (draft != null) {
          _name.text = draft.name;
          _fillExercises(draft.exercises);
        }
      }
    } else if (widget.sessionId != null) {
      final draft = await repository.loadSessionDraft(widget.sessionId!);
      if (draft != null) {
        _name.text = draft.name;
        _note.text = draft.note ?? '';
        _mode = draft.mode;
        _initialStatus = draft.status;
        _date = DateTime.parse(draft.date);
        _startedAt = draft.startedAt;
        _endedAt = draft.endedAt;
        _storedDurationSeconds = draft.durationSeconds;
        _storedDurationSource = draft.durationSource;
        if (draft.durationSeconds != null) {
          _duration.text = '${(draft.durationSeconds! / 60).ceil()}';
        }
        _fillExercises(draft.exercises);
      }
      _lastPerformance = await repository.lastPerformance(widget.habitId);
    }
    if (!mounted) return;
    setState(() => _loading = false);
  }

  void _fillExercises(List<WorkoutExerciseDraft> drafts) {
    _exercises.clear();
    for (final draft in drafts) {
      _exercises.add(
        _ExerciseEdit(
          uid: _nextUid(),
          name: draft.name,
          mode: draft.mode,
          unit: draft.unit,
          sets: draft.sets
              .map(
                (set) => _SetEdit(
                  weight: set.weight,
                  reps: set.reps,
                  durationSeconds: set.durationSeconds,
                  distanceMeters: set.distanceMeters,
                  completed: set.completed,
                ),
              )
              .toList(),
        ),
      );
    }
  }

  String _nextUid() => 'e${_uidSeq++}';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (_loading) {
      return Scaffold(
        appBar: AppBar(
          titleSpacing: 0,
          title: Text(_isTemplate ? '训练模板' : '编辑训练'),
        ),
        body: const Center(child: CircularProgressIndicator(strokeWidth: 2)),
      );
    }

    return PopScope(
      canPop: _allowPop || _finished || _isTemplate,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_leave());
      },
      child: Scaffold(
        appBar: AppBar(
          titleSpacing: 0,
          title: Text(
            _isTemplate ? (widget.newTemplate ? '新建模板' : '编辑模板') : '编辑训练',
          ),
          actions: [
            if (!_isTemplate && widget.sessionId != null)
              IconButton(
                tooltip: '删除这次训练',
                icon: const Icon(Icons.delete_outline),
                onPressed: _deleteSession,
              ),
          ],
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
          children: [
            if (!_isTemplate) ...[
              InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: _pickDate,
                child: InputDecorator(
                  decoration: const InputDecoration(labelText: '训练日期'),
                  child: Text(formatYmd(_date)),
                ),
              ),
              const SizedBox(height: 12),
            ],
            TextField(
              controller: _name,
              maxLength: 20,
              decoration: const InputDecoration(
                labelText: '名称',
                hintText: '如：上肢训练、晚间跑步',
              ),
            ),
            if (!_isTemplate) ...[
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _duration,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: '总时长（分钟，可选）',
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _note,
                maxLines: 2,
                decoration: const InputDecoration(labelText: '备注（可选）'),
              ),
            ],
            const SizedBox(height: 20),
            Row(
              children: [
                Text('动作', style: theme.textTheme.bodySmall),
                const Spacer(),
                TextButton.icon(
                  onPressed: _addExercise,
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('添加动作'),
                ),
              ],
            ),
            if (_exercises.isEmpty)
              AppCard(
                child: Text(
                  _isTemplate
                      ? '还没有动作。添加动作和拟定组，之后可以一键带入训练。'
                      : '还没有动作。可以只保存一次简要记录，也可以逐个添加动作和组。',
                  style: theme.textTheme.bodySmall,
                ),
              )
            else
              for (var i = 0; i < _exercises.length; i++) ...[
                if (i > 0) const SizedBox(height: 12),
                _ExerciseCard(
                  key: ValueKey(_exercises[i].uid),
                  exercise: _exercises[i],
                  lastPerformance:
                      _lastPerformance[workoutExerciseKey(
                        _exercises[i].name,
                        _exercises[i].mode,
                        _exercises[i].unit,
                      )],
                  isTemplate: _isTemplate,
                  onAddSet: () => _addSet(i),
                  onRemoveExercise: () => _removeExercise(i),
                  onToggleSet: (setIndex, value) => _edit(
                    () => _exercises[i].sets[setIndex].completed = value,
                  ),
                  onRemoveSet: (setIndex) =>
                      _edit(() => _exercises[i].sets.removeAt(setIndex)),
                  onUpdateSet: (setIndex, update) =>
                      _edit(() => update(_exercises[i].sets[setIndex])),
                  onMoveUp: i == 0 ? null : () => _moveExercise(i, -1),
                  onMoveDown: i == _exercises.length - 1
                      ? null
                      : () => _moveExercise(i, 1),
                ),
              ],
            const SizedBox(height: 24),
            if (_saveError != null)
              Text(
                _saveError!,
                style: TextStyle(color: theme.colorScheme.error),
              ),
            if (!_isTemplate && _initialStatus == 'draft')
              Text('编辑后自动保存草稿；结束后才计入训练。', style: theme.textTheme.bodySmall),
            if (_isTemplate)
              FilledButton(onPressed: _saveTemplate, child: const Text('保存模板'))
            else ...[
              FilledButton(
                onPressed: _finishing ? null : () => _finish(context),
                child: const Text('结束并保存'),
              ),
              const SizedBox(height: 8),
              OutlinedButton(
                onPressed: _saving ? null : () => _saveDraft(context),
                child: Text(_initialStatus == 'done' ? '保存修改' : '保存草稿'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(now.year - 5),
      lastDate: now,
    );
    if (picked == null) return;
    _edit(() => _date = picked);
  }

  Future<void> _addExercise() async {
    final draft = await AppBottomSheet.show<_ExerciseDraftResult>(
      context: context,
      title: '添加动作',
      builder: (ctx) => const _AddExerciseSheet(),
    );
    if (draft == null) return;
    _edit(() {
      _exercises.add(
        _ExerciseEdit(
          uid: _nextUid(),
          name: draft.name,
          mode: draft.mode,
          unit: draft.unit,
          sets: List.generate(
            draft.mode == WorkoutExerciseMode.cardio ? 1 : 3,
            (_) => _SetEdit(),
          ),
        ),
      );
    });
  }

  void _addSet(int index) {
    _edit(() {
      final sets = _exercises[index].sets;
      final previous = sets.isEmpty ? null : sets.last;
      if (previous == null) {
        _exercises[index].sets.add(_SetEdit());
        return;
      }
      _exercises[index].sets.add(
        _SetEdit(
          weight: previous.weight,
          reps: previous.reps,
          durationSeconds: previous.durationSeconds,
          distanceMeters: previous.distanceMeters,
        ),
      );
    });
  }

  Future<void> _removeExercise(int index) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('删除「${_exercises[index].name}」？'),
        content: const Text('本次训练里这个动作和它的组会被移除。'),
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
    _edit(() => _exercises.removeAt(index));
  }

  void _moveExercise(int index, int offset) {
    _edit(() {
      final exercise = _exercises.removeAt(index);
      _exercises.insert(index + offset, exercise);
    });
  }

  WorkoutSessionDraft _buildSessionDraft() {
    final minutes = int.tryParse(_duration.text.trim());
    int? seconds;
    String? source;
    if (_storedDurationSeconds != null &&
        _duration.text == '${(_storedDurationSeconds! / 60).ceil()}') {
      seconds = _storedDurationSeconds;
      source = _storedDurationSource;
    } else if (minutes != null && minutes > 0) {
      seconds = minutes * 60;
      source = 'manual';
    } else if (_duration.text.trim().isNotEmpty &&
        _storedDurationSeconds != null) {
      seconds = _storedDurationSeconds;
      source = _storedDurationSource;
    }

    final exercises = _exercises
        .map(
          (exercise) => WorkoutExerciseDraft(
            name: exercise.name,
            mode: exercise.mode,
            unit: exercise.unit,
            sets: exercise.sets
                .map(
                  (set) => WorkoutSetDraft(
                    weight: set.weight,
                    reps: set.reps,
                    durationSeconds: set.durationSeconds,
                    distanceMeters: set.distanceMeters,
                    completed: set.completed,
                  ),
                )
                .toList(growable: false),
          ),
        )
        .toList(growable: false);

    return WorkoutSessionDraft(
      id: _sessionId,
      habitId: widget.habitId,
      date: formatYmd(_date),
      name: _name.text,
      mode: exercises.isEmpty && _mode == 'quick'
          ? 'quick'
          : (exercises.isEmpty && _mode == 'legacy' ? 'legacy' : 'detail'),
      status: _initialStatus,
      startedAt: _startedAt,
      endedAt: _endedAt,
      durationSeconds: seconds,
      durationSource: source,
      note: _note.text.trim().isEmpty ? null : _note.text.trim(),
      exercises: exercises,
    );
  }

  Future<bool> _persist({
    required bool complete,
    bool saveAsTemplate = false,
  }) async {
    if (_finished) return true;
    _autosave?.cancel();
    final snapshot = _buildSessionDraft();
    final name = _name.text;
    try {
      final operation = _saveQueue.then((_) async {
        _saving = true;
        final draft = WorkoutSessionDraft(
          id: _sessionId,
          habitId: snapshot.habitId,
          date: snapshot.date,
          name: snapshot.name,
          mode: snapshot.mode,
          status: snapshot.status,
          startedAt: snapshot.startedAt,
          endedAt: snapshot.endedAt,
          durationSeconds: snapshot.durationSeconds,
          durationSource: snapshot.durationSource,
          note: snapshot.note,
          exercises: snapshot.exercises,
        );
        _sessionId = await _repository.saveSession(draft, complete: complete);
        if (saveAsTemplate && snapshot.exercises.isNotEmpty) {
          await _repository.saveTemplate(
            WorkoutTemplateDraft(name: name, exercises: snapshot.exercises),
          );
        }
      });
      _saveQueue = operation.then<void>(
        (_) {},
        onError: (Object _, StackTrace _) {},
      );
      await operation;
      if (mounted) setState(() => _saveError = null);
      return true;
    } catch (_) {
      if (mounted) {
        setState(() => _saveError = '保存未成功，请检查数值后重试；当前编辑仍保留在页面中。');
      }
      return false;
    } finally {
      _saving = false;
    }
  }

  Future<void> _saveDraft(BuildContext context) async {
    final ok = await _persist(complete: _initialStatus == 'done');
    if (!context.mounted || !ok) return;
    Toast.show(context, _initialStatus == 'done' ? '修改已保存' : '草稿已保存');
  }

  Future<void> _finish(BuildContext context) async {
    if (_finishing) return;
    setState(() => _finishing = true);
    _autosave?.cancel();
    try {
      await _finishConfirmed(context);
    } finally {
      if (mounted) {
        setState(() => _finishing = false);
        if (!_finished) _changed();
      }
    }
  }

  Future<void> _finishConfirmed(BuildContext context) async {
    final hasCompleted = _exercises.any(
      (exercise) => exercise.sets.any((set) => set.completed),
    );
    if (!hasCompleted && _mode == 'detail') {
      final choice = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('还没有勾选完成内容'),
          content: const Text('可以保存为草稿、明确记录今天练过了，或继续编辑。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop('draft'),
              child: const Text('保存草稿'),
            ),
            TextButton(
              onPressed: () => Navigator.of(ctx).pop('quick'),
              child: const Text('改为简要记录'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop('cancel'),
              child: const Text('继续编辑'),
            ),
          ],
        ),
      );
      if (choice == 'draft') {
        if (!context.mounted) return;
        if (await _persist(complete: false) && context.mounted) {
          _finished = true;
          context.pop();
        }
        return;
      }
      if (choice == 'quick') {
        _exercises.clear();
        _mode = 'quick';
        _endedAt = DateTime.now().toIso8601String();
        if (!await _persist(complete: true)) return;
        _finished = true;
        if (!context.mounted) return;
        Toast.show(context, '已保存为简要记录');
        context.pop();
        return;
      }
      return;
    }

    if (!context.mounted) return;
    final saveTemplate = await showDialog<bool>(
      context: context,
      builder: (ctx) => const _FinishDialog(),
    );
    if (saveTemplate == null || !context.mounted) return;

    _endedAt ??= DateTime.now().toIso8601String();
    if (_duration.text.trim().isEmpty && _startedAt != null) {
      final start = DateTime.tryParse(_startedAt!);
      if (start != null) {
        final seconds = DateTime.now().difference(start).inSeconds;
        if (seconds > 0) {
          _storedDurationSeconds = seconds;
          _storedDurationSource = 'timer';
          _duration.text = '${(seconds / 60).ceil()}';
        }
      }
    }
    if (!await _persist(complete: true, saveAsTemplate: saveTemplate)) return;
    _finished = true;
    if (!context.mounted) return;
    Toast.show(context, '训练已保存');
    context.pop();
  }

  Future<void> _deleteSession() async {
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
    if (confirm != true || widget.sessionId == null) return;
    _autosave?.cancel();
    _finished = true;
    await _saveQueue;
    await ref.read(workoutRepositoryProvider).deleteSession(widget.sessionId!);
    if (!mounted) return;
    Toast.show(context, '已删除训练');
    context.pop();
  }

  Future<void> _saveTemplate() async {
    if (_name.text.trim().isEmpty) {
      Toast.show(context, '先给模板起个名字');
      return;
    }
    await ref
        .read(workoutRepositoryProvider)
        .saveTemplate(
          WorkoutTemplateDraft(
            id: widget.templateId,
            name: _name.text,
            exercises: _buildSessionDraft().exercises,
          ),
        );
    if (!mounted) return;
    Toast.show(context, '模板已保存');
    context.pop();
  }
}

class _ExerciseCard extends StatefulWidget {
  const _ExerciseCard({
    super.key,
    required this.exercise,
    required this.lastPerformance,
    required this.isTemplate,
    required this.onAddSet,
    required this.onRemoveExercise,
    required this.onToggleSet,
    required this.onRemoveSet,
    required this.onUpdateSet,
    this.onMoveUp,
    this.onMoveDown,
  });

  final _ExerciseEdit exercise;
  final String? lastPerformance;
  final bool isTemplate;
  final VoidCallback onAddSet;
  final VoidCallback onRemoveExercise;
  final VoidCallback? onMoveUp;
  final VoidCallback? onMoveDown;
  final void Function(int setIndex, bool value) onToggleSet;
  final void Function(int setIndex) onRemoveSet;
  final void Function(int setIndex, void Function(_SetEdit set) update)
  onUpdateSet;

  @override
  State<_ExerciseCard> createState() => _ExerciseCardState();
}

class _ExerciseCardState extends State<_ExerciseCard> {
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final exercise = widget.exercise;
    return AppCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(exercise.name, style: theme.textTheme.titleMedium),
                    const SizedBox(height: 2),
                    Text(
                      '${exercise.mode.label}${exercise.unit == null ? '' : ' · ${exercise.unit}'}',
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: '上移动作',
                onPressed: widget.onMoveUp,
                icon: const Icon(Icons.arrow_upward, size: 18),
              ),
              IconButton(
                tooltip: '下移动作',
                onPressed: widget.onMoveDown,
                icon: const Icon(Icons.arrow_downward, size: 18),
              ),
              IconButton(
                tooltip: '删除动作',
                icon: const Icon(Icons.close, size: 18),
                onPressed: widget.onRemoveExercise,
              ),
            ],
          ),
          if (widget.lastPerformance != null) ...[
            const SizedBox(height: 2),
            Text(
              '上次：${widget.lastPerformance}',
              style: theme.textTheme.bodySmall,
            ),
          ],
          const SizedBox(height: 8),
          for (var i = 0; i < exercise.sets.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: _SetRow(
                key: ObjectKey(exercise.sets[i].uid),
                mode: exercise.mode,
                set: exercise.sets[i],
                onChanged: (update) => widget.onUpdateSet(i, update),
                onToggle: (value) => widget.onToggleSet(i, value),
                onRemove: () => widget.onRemoveSet(i),
              ),
            ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: widget.onAddSet,
              icon: const Icon(Icons.add, size: 16),
              label: const Text('添加一组'),
            ),
          ),
        ],
      ),
    );
  }
}

class _SetRow extends StatelessWidget {
  const _SetRow({
    super.key,
    required this.mode,
    required this.set,
    required this.onChanged,
    required this.onToggle,
    required this.onRemove,
  });

  final WorkoutExerciseMode mode;
  final _SetEdit set;
  final void Function(void Function(_SetEdit set) update) onChanged;
  final void Function(bool value) onToggle;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final fields = <Widget>[];
    if (mode == WorkoutExerciseMode.weight) {
      fields.add(
        _numberField(
          label: '重量',
          value: set.weight,
          onChanged: (value) => onChanged((row) => row.weight = value),
          decimal: true,
        ),
      );
      fields.add(
        _numberField(
          label: '次数',
          value: set.reps?.toDouble(),
          onChanged: (value) => onChanged((row) => row.reps = value?.toInt()),
        ),
      );
    } else if (mode == WorkoutExerciseMode.reps) {
      fields.add(
        _numberField(
          label: '次数',
          value: set.reps?.toDouble(),
          onChanged: (value) => onChanged((row) => row.reps = value?.toInt()),
        ),
      );
    } else if (mode == WorkoutExerciseMode.time) {
      fields.add(
        _numberField(
          label: '时长(秒)',
          value: set.durationSeconds?.toDouble(),
          onChanged: (value) =>
              onChanged((row) => row.durationSeconds = value?.toInt()),
        ),
      );
    } else {
      fields.add(
        _numberField(
          label: '时长(秒)',
          value: set.durationSeconds?.toDouble(),
          onChanged: (value) =>
              onChanged((row) => row.durationSeconds = value?.toInt()),
        ),
      );
      fields.add(
        _numberField(
          label: '距离(米,可选)',
          value: set.distanceMeters?.toDouble(),
          onChanged: (value) =>
              onChanged((row) => row.distanceMeters = value?.toInt()),
        ),
      );
    }

    return Row(
      children: [
        Checkbox(
          value: set.completed,
          visualDensity: VisualDensity.compact,
          onChanged: (value) => onToggle(value ?? false),
        ),
        for (var i = 0; i < fields.length; i++) ...[
          if (i > 0) const SizedBox(width: 8),
          Expanded(child: fields[i]),
        ],
        IconButton(
          tooltip: '删除这一组',
          visualDensity: VisualDensity.compact,
          icon: Icon(
            Icons.remove_circle_outline,
            size: 18,
            color: theme.colorScheme.onSurfaceVariant,
          ),
          onPressed: onRemove,
        ),
      ],
    );
  }

  Widget _numberField({
    required String label,
    required double? value,
    required void Function(double? value) onChanged,
    bool decimal = false,
  }) {
    return TextFormField(
      initialValue: value == null
          ? ''
          : value.toString().replaceFirst(RegExp(r'\.0$'), ''),
      keyboardType: TextInputType.numberWithOptions(decimal: decimal),
      inputFormatters: [
        TextInputFormatter.withFunction(
          (oldValue, newValue) =>
              (decimal ? RegExp(r'^\d*(\.\d{0,2})?$') : RegExp(r'^\d*$'))
                  .hasMatch(newValue.text)
              ? newValue
              : oldValue,
        ),
      ],
      decoration: InputDecoration(labelText: label, isDense: true),
      onChanged: (text) {
        final trimmed = text.trim();
        if (trimmed.isEmpty) {
          onChanged(null);
          return;
        }
        onChanged(double.tryParse(trimmed));
      },
    );
  }
}

class _ExerciseDraftResult {
  const _ExerciseDraftResult({
    required this.name,
    required this.mode,
    this.unit,
  });

  final String name;
  final WorkoutExerciseMode mode;
  final String? unit;
}

class _AddExerciseSheet extends StatefulWidget {
  const _AddExerciseSheet();

  @override
  State<_AddExerciseSheet> createState() => _AddExerciseSheetState();
}

class _AddExerciseSheetState extends State<_AddExerciseSheet> {
  static const _common = ['卧推', '深蹲', '硬拉', '引体向上', '俯卧撑', '跑步', '拉伸'];

  final _name = TextEditingController();
  WorkoutExerciseMode _mode = WorkoutExerciseMode.weight;
  String _unit = 'kg';

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _name,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: '动作名称',
            hintText: '如：卧推、跑步',
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final name in _common)
              ActionChip(
                label: Text(name),
                onPressed: () => setState(() => _name.text = name),
              ),
          ],
        ),
        const SizedBox(height: 12),
        Text('记录方式', style: theme.textTheme.bodySmall),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final mode in WorkoutExerciseMode.values)
              ChoiceChip(
                label: Text(mode.label),
                selected: _mode == mode,
                onSelected: (_) => setState(() => _mode = mode),
              ),
          ],
        ),
        if (_mode == WorkoutExerciseMode.weight) ...[
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            isExpanded: true,
            initialValue: _unit,
            decoration: const InputDecoration(labelText: '重量口径'),
            items: const [
              DropdownMenuItem(value: 'kg', child: Text('kg（未区分单只或合计）')),
              DropdownMenuItem(value: 'kg/只', child: Text('kg/只（单只哑铃）')),
              DropdownMenuItem(value: 'kg/合计', child: Text('kg/合计（器械或双侧总重）')),
            ],
            onChanged: (value) => setState(() => _unit = value ?? 'kg'),
          ),
        ],
        const SizedBox(height: 16),
        FilledButton(
          onPressed: () {
            final name = _name.text.trim();
            if (name.isEmpty) {
              Toast.show(context, '先填一个动作名称');
              return;
            }
            Navigator.of(context).pop(
              _ExerciseDraftResult(
                name: name,
                mode: _mode,
                unit: _mode == WorkoutExerciseMode.weight ? _unit : null,
              ),
            );
          },
          child: const Text('添加'),
        ),
      ],
    );
  }
}

class _FinishDialog extends StatefulWidget {
  const _FinishDialog();

  @override
  State<_FinishDialog> createState() => _FinishDialogState();
}

class _FinishDialogState extends State<_FinishDialog> {
  bool _saveTemplate = false;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('结束这次训练'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('只保存你勾选完成的内容；未勾选的组不会算作完成。'),
          const SizedBox(height: 8),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('同时保存为模板'),
            subtitle: const Text('方便下次直接带入动作和组数'),
            value: _saveTemplate,
            onChanged: (value) => setState(() => _saveTemplate = value),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(null),
          child: const Text('继续编辑'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_saveTemplate),
          child: const Text('保存'),
        ),
      ],
    );
  }
}
