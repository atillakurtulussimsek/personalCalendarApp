import '../data/db/database.dart';

/// One row of a flattened task tree.
class TaskNode {
  TaskNode(this.task, this.depth, {this.childCount = 0, this.openChildCount = 0});
  final Task task;
  final int depth;
  final int childCount;
  final int openChildCount;
}

/// Sort order inside one level: open before done, then by due date
/// (undated last), then by creation time.
int compareTasks(Task a, Task b) {
  if (a.done != b.done) return a.done ? 1 : -1;
  final ad = a.dueAt, bd = b.dueAt;
  if (ad != null && bd != null && ad != bd) return ad.compareTo(bd);
  if (ad == null && bd != null) return 1;
  if (ad != null && bd == null) return -1;
  return a.createdAt.compareTo(b.createdAt);
}

/// Flattens [tasks] (live rows of one list) into depth-first order.
///
/// Tasks whose parent is missing (deleted, or in another list) become roots,
/// so nothing ever disappears from the screen. Cycles cannot come from the
/// server, but a visited-set guards against them anyway.
List<TaskNode> buildTaskTree(Iterable<Task> tasks, {bool Function(Task root)? includeRoot}) {
  final byId = {for (final t in tasks) t.id: t};
  final children = <String, List<Task>>{};
  final roots = <Task>[];
  for (final t in byId.values) {
    final p = t.parentId;
    if (p != null && p != t.id && byId.containsKey(p)) {
      children.putIfAbsent(p, () => []).add(t);
    } else {
      roots.add(t);
    }
  }
  roots.sort(compareTasks);
  for (final l in children.values) {
    l.sort(compareTasks);
  }
  final out = <TaskNode>[];
  final seen = <String>{};
  void visit(Task t, int depth) {
    if (!seen.add(t.id)) return;
    final kids = children[t.id] ?? const <Task>[];
    out.add(TaskNode(t, depth, childCount: kids.length, openChildCount: kids.where((k) => !k.done).length));
    for (final k in kids) {
      visit(k, depth + 1);
    }
  }

  for (final r in roots) {
    if (includeRoot == null || includeRoot(r)) visit(r, 0);
  }
  return out;
}

/// Ids of every descendant of [rootId] in [tasks].
Set<String> descendantIds(String rootId, Iterable<Task> tasks) {
  final children = <String, List<String>>{};
  for (final t in tasks) {
    if (t.parentId != null) children.putIfAbsent(t.parentId!, () => []).add(t.id);
  }
  final out = <String>{};
  final stack = [...?children[rootId]];
  while (stack.isNotEmpty) {
    final id = stack.removeLast();
    if (out.add(id)) stack.addAll(children[id] ?? const []);
  }
  return out;
}

enum DueTone { overdue, today, tomorrow, later }

/// "Dün" / "Bugün" / "Yarın" / dd.MM.yyyy with a tone for colouring.
/// Times other than midnight are appended ("Bugün 19:00").
(String, DueTone) relativeDue(DateTime due, DateTime now) {
  final d = due.toLocal();
  final today = DateTime(now.year, now.month, now.day);
  final day = DateTime(d.year, d.month, d.day);
  final diff = day.difference(today).inDays;
  final time = (d.hour == 0 && d.minute == 0) ? '' : ' ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
  String date() => '${d.day.toString().padLeft(2, '0')}.${d.month.toString().padLeft(2, '0')}.${d.year}';
  return switch (diff) {
    -1 => ('Dün$time', DueTone.overdue),
    0 => ('Bugün$time', d.isBefore(now) && time.isNotEmpty ? DueTone.overdue : DueTone.today),
    1 => ('Yarın$time', DueTone.tomorrow),
    < -1 => ('${date()}$time', DueTone.overdue),
    _ => ('${date()}$time', DueTone.later),
  };
}
