import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/dates.dart';
import '../../core/task_tree.dart';
import '../../core/theme.dart';
import '../../core/ui.dart';
import '../../data/db/database.dart';
import '../../l10n/app_localizations.dart';
import '../../providers.dart';
import '../capture/capture_sheet.dart';
import '../home/shell_actions.dart';
import '../notes/note_editor_screen.dart';

const _listPalette = ['#4F5BD5', '#3B82F6', '#10B981', '#F59E0B', '#EF4444', '#8B5CF6', '#EC4899', '#6B7280'];

/// Tasks grouped by list; each list shows its tasks as an indented tree.
class TasksScreen extends ConsumerStatefulWidget {
  const TasksScreen({super.key});

  @override
  ConsumerState<TasksScreen> createState() => TasksScreenState();
}

class TasksScreenState extends ConsumerState<TasksScreen> {
  bool _showDone = false;

  Future<void> createTask() => showTaskSheet(context, ref);

  @override
  Widget build(BuildContext context) {
    final l = L10n.of(context);
    final t = context.tokens;
    final tasks = ref.watch(tasksProvider).value ?? const <Task>[];
    final lists = ref.watch(taskListsProvider).value ?? const <TaskList>[];
    final now = DateTime.now();
    final today = Dates.startOfDay(now);
    final tomorrow = today.add(const Duration(days: 1));

    // progress of what is on today's plate
    final dueByToday = tasks.where((x) => x.dueAt != null && x.dueAt!.toLocal().isBefore(tomorrow)).toList();
    final doneToday = dueByToday.where((x) => x.done && Dates.sameDay(x.updatedAt, now)).length;
    final remaining = dueByToday.where((x) => !x.done).length;
    final overdue = dueByToday.where((x) => !x.done && x.dueAt!.toLocal().isBefore(today)).length;
    final planned = remaining + doneToday;
    final progressTitle = planned == 0
        ? l.tasksNoneToday
        : remaining == 0
            ? l.tasksAllDone
            : doneToday == 0
                ? l.tasksStart
                : l.tasksGoingWell;
    final progressSub = [if (remaining > 0) l.tasksRemaining(remaining), if (overdue > 0) l.overdueCount(overdue)].join(' · ');

    final listIds = lists.map((x) => x.id).toSet();
    final sections = <(TaskList?, List<Task>)>[
      for (final list in lists) (list, tasks.where((x) => x.listId == list.id).toList()),
      (null, tasks.where((x) => x.listId == null || !listIds.contains(x.listId)).toList()),
    ];
    final hiddenDone = tasks.where((x) => x.done && x.parentId == null).length;

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      PageHeader(
        title: l.tabTasks,
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          IconButton(
            tooltip: l.newList,
            icon: Icon(Icons.playlist_add_rounded, color: t.secondary),
            onPressed: () => showTaskListDialog(context, ref),
          ),
          const ShellActions(compact: true),
        ]),
      ),
      Expanded(
        child: tasks.isEmpty && lists.isEmpty
            ? EmptyState(
                icon: Icons.check_circle_outline_rounded,
                title: l.emptyTasksTitle,
                message: l.emptyTasksBody,
                examples: [l.exampleTask1, l.exampleTask2],
                onExample: (e) => showCaptureSheet(context, initialText: e, target: CaptureTarget.task),
              )
            : ListView(padding: const EdgeInsets.fromLTRB(Space.lg, 0, Space.lg, Space.lg), children: [
                if (tasks.isNotEmpty) ...[
                  AppCard(
                    child: Row(children: [
                      ProgressRing(value: planned == 0 ? 1 : doneToday / planned, label: '$doneToday/$planned'),
                      const SizedBox(width: Space.lg),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(progressTitle, style: context.text.titleLarge),
                          if (progressSub.isNotEmpty) Text(progressSub, style: context.text.bodySmall),
                        ]),
                      ),
                    ]),
                  ),
                  const SizedBox(height: Space.xl),
                ],
                for (final (list, items) in sections)
                  if (list != null || items.isNotEmpty)
                    _ListSection(
                      list: list,
                      tasks: items,
                      showDone: _showDone,
                      now: now,
                    ),
                if (hiddenDone > 0)
                  InkWell(
                    borderRadius: BorderRadius.circular(Radii.md),
                    onTap: () => setState(() => _showDone = !_showDone),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: Space.sm),
                      child: Row(children: [
                        Icon(_showDone ? Icons.visibility_off_outlined : Icons.visibility_outlined, size: 20, color: t.secondary),
                        const SizedBox(width: Space.sm),
                        Text('${_showDone ? l.hideDone : l.showDone} · $hiddenDone', style: context.text.bodySmall),
                      ]),
                    ),
                  ),
              ]),
      ),
    ]);
  }
}

/// One list: coloured title row + card with the indented task tree.
class _ListSection extends ConsumerWidget {
  const _ListSection({required this.list, required this.tasks, required this.showDone, required this.now});
  final TaskList? list;
  final List<Task> tasks;
  final bool showDone;
  final DateTime now;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = L10n.of(context);
    final t = context.tokens;
    final nodes = buildTaskTree(tasks, includeRoot: (r) => showDone || !r.done);
    final open = tasks.where((x) => !x.done).length;
    final color = list == null ? t.secondary : colorFromHex(list!.color);
    return Padding(
      padding: const EdgeInsets.only(bottom: Space.xl),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: const EdgeInsets.only(bottom: Space.md),
          child: Row(children: [
            Dot(color, size: 12),
            const SizedBox(width: Space.md),
            Expanded(child: Text(list?.name ?? l.noList, style: context.text.titleLarge)),
            Text('$open', style: context.text.bodySmall?.copyWith(fontFeatures: tabularFigures)),
            IconButton(
              tooltip: l.newTask,
              icon: Icon(Icons.add_rounded, color: t.secondary),
              onPressed: () => showTaskSheet(context, ref, listId: list?.id),
            ),
            if (list != null)
              PopupMenuButton<String>(
                icon: Icon(Icons.more_horiz_rounded, color: t.secondary),
                onSelected: (v) async {
                  if (v == 'edit') await showTaskListDialog(context, ref, list: list);
                  if (v == 'delete' && context.mounted) {
                    final ok = await showDialog<bool>(
                      context: context,
                      builder: (ctx) => AlertDialog(
                        title: Text(l.deleteListConfirm(list!.name)),
                        actions: [
                          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(l.cancel)),
                          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(l.delete)),
                        ],
                      ),
                    );
                    if (ok == true) await ref.read(taskListRepositoryProvider).remove(list!.id);
                  }
                },
                itemBuilder: (_) => [
                  PopupMenuItem(value: 'edit', child: Text(l.editList)),
                  PopupMenuItem(value: 'delete', child: Text(l.delete)),
                ],
              ),
          ]),
        ),
        if (nodes.isEmpty)
          Padding(
            padding: const EdgeInsets.only(left: Space.xl),
            child: Text(l.noTasks, style: context.text.bodySmall),
          )
        else
          AppCard(
            padding: const EdgeInsets.symmetric(horizontal: Space.xs, vertical: Space.xs),
            radius: Radii.lg,
            child: Column(children: [
              for (var i = 0; i < nodes.length; i++) ...[
                if (i > 0) Divider(indent: 48.0 + nodes[i].depth * _indent),
                _TaskRow(node: nodes[i], now: now, all: tasks),
              ],
            ]),
          ),
      ]),
    );
  }
}

/// Indentation per level; capped so deep trees stay readable on phones.
const double _indent = 28;
double _indentFor(int depth) => (depth > 6 ? 6 : depth) * _indent;

class _TaskRow extends ConsumerWidget {
  const _TaskRow({required this.node, required this.now, required this.all});
  final TaskNode node;
  final DateTime now;
  final List<Task> all;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = L10n.of(context);
    final t = context.tokens;
    final task = node.task;
    final repo = ref.read(taskRepositoryProvider);
    final due = task.dueAt == null ? null : relativeDue(task.dueAt!, now);
    final dueColor = switch (due?.$2) {
      DueTone.overdue => t.danger,
      DueTone.today => const Color(0xFFEA8A1A),
      DueTone.tomorrow || DueTone.later => t.accent,
      null => t.secondary,
    };
    final linkedNote = task.noteId == null ? null : ref.watch(notesProvider).value?.where((n) => n.id == task.noteId).firstOrNull;

    Future<void> delete() async {
      final count = descendantIds(task.id, all).length;
      if (count > 0) {
        final ok = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(l.deleteTaskWithSubtasks(count)),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(l.cancel)),
              FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(l.delete)),
            ],
          ),
        );
        if (ok != true) return;
      }
      await repo.remove(task.id);
    }

    return InkWell(
      borderRadius: BorderRadius.circular(Radii.md),
      onTap: () => showTaskSheet(context, ref, task: task),
      child: Padding(
        padding: EdgeInsets.only(left: _indentFor(node.depth)),
        child: Row(children: [
          PopCheck(value: task.done, danger: due?.$2 == DueTone.overdue && !task.done, onChanged: (v) => repo.setDone(task.id, v)),
          const SizedBox(width: Space.xs),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: Space.md),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(
                  task.title,
                  style: task.done
                      ? context.text.bodyLarge?.copyWith(color: t.faint, decoration: TextDecoration.lineThrough)
                      : (node.depth == 0 && node.childCount > 0 ? context.text.titleSmall : context.text.bodyLarge?.copyWith(color: t.ink)),
                ),
                if (node.childCount > 0 || linkedNote != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Row(children: [
                      if (node.childCount > 0) ...[
                        Icon(Icons.subdirectory_arrow_right_rounded, size: 14, color: t.faint),
                        const SizedBox(width: Space.xs),
                        Text(l.subtaskCount(node.childCount - node.openChildCount, node.childCount),
                            style: context.text.bodySmall?.copyWith(fontFeatures: tabularFigures)),
                        const SizedBox(width: Space.md),
                      ],
                      if (linkedNote != null)
                        Flexible(
                          child: GestureDetector(
                            onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => NoteEditorScreen(noteId: linkedNote.id))),
                            child: Text(linkedNote.title.isEmpty ? l.untitled : linkedNote.title,
                                maxLines: 1, overflow: TextOverflow.ellipsis, style: context.text.labelMedium?.copyWith(color: t.accent)),
                          ),
                        ),
                    ]),
                  ),
              ]),
            ),
          ),
          if (due != null)
            Padding(
              padding: const EdgeInsets.only(left: Space.sm),
              child: Text(due.$1, style: context.text.bodySmall?.copyWith(color: task.done ? t.faint : dueColor, fontFeatures: tabularFigures)),
            ),
          PopupMenuButton<String>(
            icon: Icon(Icons.more_horiz_rounded, color: t.faint, size: 20),
            onSelected: (v) {
              switch (v) {
                case 'sub':
                  showTaskSheet(context, ref, parentId: task.id, listId: task.listId);
                case 'edit':
                  showTaskSheet(context, ref, task: task);
                case 'root':
                  repo.save(task.copyWith(parentId: const Value(null)));
                case 'delete':
                  delete();
              }
            },
            itemBuilder: (_) => [
              PopupMenuItem(value: 'sub', child: Text(l.addSubtask)),
              PopupMenuItem(value: 'edit', child: Text(l.edit)),
              if (task.parentId != null) PopupMenuItem(value: 'root', child: Text(l.moveToRoot)),
              PopupMenuItem(value: 'delete', child: Text(l.delete)),
            ],
          ),
        ]),
      ),
    );
  }
}

/// Create or edit a task list (name + colour).
Future<void> showTaskListDialog(BuildContext context, WidgetRef ref, {TaskList? list}) async {
  final l = L10n.of(context);
  final name = TextEditingController(text: list?.name ?? '');
  var color = list?.color ?? _listPalette.first;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setState) => AlertDialog(
        title: Text(list == null ? l.newList : l.editList),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: name, autofocus: true, decoration: InputDecoration(hintText: l.listName), onSubmitted: (_) => Navigator.pop(ctx, true)),
          const SizedBox(height: Space.lg),
          Wrap(spacing: Space.sm, runSpacing: Space.sm, children: [
            for (final c in _listPalette)
              GestureDetector(
                onTap: () => setState(() => color = c),
                child: CircleAvatar(
                  radius: 16,
                  backgroundColor: colorFromHex(c),
                  child: color == c ? const Icon(Icons.check_rounded, color: Colors.white, size: 16) : null,
                ),
              ),
          ]),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(l.cancel)),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(l.save)),
        ],
      ),
    ),
  );
  if (ok != true || name.text.trim().isEmpty) return;
  final repo = ref.read(taskListRepositoryProvider);
  if (list == null) {
    await repo.create(name: name.text, color: color);
  } else {
    await repo.save(list.copyWith(name: name.text, color: color));
  }
}

/// Create/edit sheet: title, due date, list, parent task, linked note.
Future<void> showTaskSheet(BuildContext context, WidgetRef ref,
    {Task? task, String? initialTitle, DateTime? initialDue, String? noteId, String? parentId, String? listId}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _TaskSheet(task: task, initialTitle: initialTitle, initialDue: initialDue, noteId: noteId, parentId: parentId, listId: listId),
  );
}

class _TaskSheet extends ConsumerStatefulWidget {
  const _TaskSheet({this.task, this.initialTitle, this.initialDue, this.noteId, this.parentId, this.listId});
  final Task? task;
  final String? initialTitle;
  final DateTime? initialDue;
  final String? noteId;
  final String? parentId;
  final String? listId;

  @override
  ConsumerState<_TaskSheet> createState() => _TaskSheetState();
}

class _TaskSheetState extends ConsumerState<_TaskSheet> {
  late final TextEditingController _title;
  DateTime? _due;
  String? _noteId;
  String? _parentId;
  String? _listId;
  String? _error;

  @override
  void initState() {
    super.initState();
    _title = TextEditingController(text: widget.task?.title ?? widget.initialTitle ?? '');
    _due = widget.task?.dueAt?.toLocal() ?? widget.initialDue;
    _noteId = widget.task?.noteId ?? widget.noteId;
    _parentId = widget.task?.parentId ?? widget.parentId;
    _listId = widget.task?.listId ?? widget.listId;
  }

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  Future<void> _pickDue() async {
    final d = await showDatePicker(context: context, initialDate: _due ?? DateTime.now(), firstDate: DateTime(2000), lastDate: DateTime(2100));
    if (d == null || !mounted) return;
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_due ?? DateTime(d.year, d.month, d.day, 9)),
      builder: (ctx, child) => MediaQuery(data: MediaQuery.of(ctx).copyWith(alwaysUse24HourFormat: true), child: child!),
    );
    if (!mounted) return;
    // no time picked → a date-only task (midnight shows as "Yarın" without a time)
    setState(() => _due = DateTime(d.year, d.month, d.day, t?.hour ?? 0, t?.minute ?? 0));
  }

  Future<void> _save() async {
    if (_title.text.trim().isEmpty) return;
    final repo = ref.read(taskRepositoryProvider);
    try {
      if (widget.task == null) {
        await repo.create(title: _title.text, dueAt: _due, noteId: _noteId, parentId: _parentId, listId: _listId);
      } else {
        await repo.save(widget.task!.copyWith(
          title: _title.text,
          dueAt: Value(_due?.toUtc()),
          noteId: Value(_noteId),
          parentId: Value(_parentId),
          listId: Value(_listId),
        ));
      }
      if (mounted) Navigator.of(context).pop();
    } on ArgumentError {
      if (mounted) setState(() => _error = L10n.of(context).cannotMoveUnderItself);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = L10n.of(context);
    final t = context.tokens;
    final notes = ref.watch(notesProvider).value ?? const <Note>[];
    final lists = ref.watch(taskListsProvider).value ?? const <TaskList>[];
    final tasks = ref.watch(tasksProvider).value ?? const <Task>[];
    final parent = tasks.where((x) => x.id == _parentId).firstOrNull;
    // candidates for the parent: same list, not the task itself or one of its descendants
    final blocked = widget.task == null ? <String>{} : {widget.task!.id, ...descendantIds(widget.task!.id, tasks)};
    final parentCandidates = tasks.where((x) => !x.done && !blocked.contains(x.id) && x.listId == _listId).toList();
    return Padding(
      padding: EdgeInsets.fromLTRB(Space.xl, 0, Space.xl, Space.xl + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(widget.task == null ? (parent == null ? l.newTask : l.addSubtask) : l.edit, style: context.text.titleLarge),
          if (parent != null) ...[
            const SizedBox(height: Space.xs),
            Row(children: [
              Icon(Icons.subdirectory_arrow_right_rounded, size: 16, color: t.secondary),
              const SizedBox(width: Space.xs),
              Expanded(child: Text(parent.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: context.text.bodySmall)),
            ]),
          ],
          const SizedBox(height: Space.lg),
          TextField(controller: _title, autofocus: true, decoration: InputDecoration(hintText: l.taskTitleHint), onSubmitted: (_) => _save()),
          const SizedBox(height: Space.md),
          Wrap(spacing: Space.sm, runSpacing: Space.sm, children: [
            Pill(
              neutral: _due == null,
              icon: Icons.event_outlined,
              label: _due == null ? l.noDueDate : relativeDue(_due!, DateTime.now()).$1,
              onTap: _pickDue,
            ),
            if (_due != null) Pill(neutral: true, icon: Icons.close_rounded, label: l.noDueDate, onTap: () => setState(() => _due = null)),
          ]),
          const SizedBox(height: Space.md),
          if (lists.isNotEmpty)
            DropdownButtonFormField<String?>(
              initialValue: lists.any((x) => x.id == _listId) ? _listId : null,
              decoration: InputDecoration(labelText: l.list, prefixIcon: const Icon(Icons.list_rounded)),
              items: [
                DropdownMenuItem<String?>(value: null, child: Text(l.noList)),
                for (final x in lists)
                  DropdownMenuItem(
                    value: x.id,
                    child: Row(children: [Dot(colorFromHex(x.color)), const SizedBox(width: Space.sm), Text(x.name)]),
                  ),
              ],
              // a subtask lives in its parent's list: changing the list detaches it
              onChanged: (v) => setState(() {
                _listId = v;
                if (parent != null && parent.listId != v) _parentId = null;
              }),
            ),
          const SizedBox(height: Space.md),
          DropdownButtonFormField<String?>(
            initialValue: parentCandidates.any((x) => x.id == _parentId) ? _parentId : null,
            isExpanded: true,
            decoration: InputDecoration(labelText: l.parentTask, prefixIcon: const Icon(Icons.subdirectory_arrow_right_rounded)),
            items: [
              DropdownMenuItem<String?>(value: null, child: Text(l.none)),
              for (final x in parentCandidates.take(100))
                DropdownMenuItem(value: x.id, child: Text(x.title, overflow: TextOverflow.ellipsis)),
            ],
            onChanged: (v) => setState(() => _parentId = v),
          ),
          if (notes.isNotEmpty) ...[
            const SizedBox(height: Space.md),
            DropdownButtonFormField<String?>(
              initialValue: notes.any((n) => n.id == _noteId) ? _noteId : null,
              isExpanded: true,
              decoration: InputDecoration(labelText: l.linkedNote, prefixIcon: const Icon(Icons.sticky_note_2_outlined)),
              items: [
                DropdownMenuItem<String?>(value: null, child: Text(l.none)),
                for (final n in notes.take(50)) DropdownMenuItem(value: n.id, child: Text(n.title.isEmpty ? l.untitled : n.title, overflow: TextOverflow.ellipsis)),
              ],
              onChanged: (v) => setState(() => _noteId = v),
            ),
          ],
          if (_error != null) ...[
            const SizedBox(height: Space.md),
            Text(_error!, style: context.text.bodySmall?.copyWith(color: t.danger)),
          ],
          const SizedBox(height: Space.xl),
          FilledButton(onPressed: _save, child: Text(l.save)),
        ],
      ),
    );
  }
}
