import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:personal_calendar/core/task_tree.dart';
import 'package:personal_calendar/data/db/database.dart';
import 'package:personal_calendar/data/repositories/repositories.dart';
import 'package:personal_calendar/data/sync/sync_service.dart';

import 'fake_sync_api.dart';

Task task(String id, {String? parent, String? list, DateTime? due, bool done = false, int created = 0}) => Task(
      id: id,
      title: id,
      dueAt: due,
      done: done,
      parentId: parent,
      listId: list,
      createdAt: DateTime.utc(2026, 1, 1, 0, created),
      updatedAt: DateTime.utc(2026, 1, 1),
      version: 1,
      serverSeq: 1,
    );

void main() {
  group('buildTaskTree', () {
    test('depth-first order with unlimited depth; open before done; due order', () {
      final tasks = [
        task('b', due: DateTime.utc(2026, 3, 2)),
        task('a', due: DateTime.utc(2026, 3, 1)),
        task('a2', parent: 'a', created: 2),
        task('a1', parent: 'a', created: 1),
        task('a1x', parent: 'a1'),
        task('a1xy', parent: 'a1x'),
        task('done', done: true),
        task('undated'),
      ];
      final nodes = buildTaskTree(tasks);
      expect(nodes.map((n) => '${n.task.id}:${n.depth}'), ['a:0', 'a1:1', 'a1x:2', 'a1xy:3', 'a2:1', 'b:0', 'undated:0', 'done:0']);
      expect(nodes.first.childCount, 2);
    });

    test('orphans become roots, self-parent does not loop, done roots can be hidden', () {
      final nodes = buildTaskTree([task('x', parent: 'gone'), task('s', parent: 's'), task('d', done: true), task('dchild', parent: 'd')],
          includeRoot: (r) => !r.done);
      expect(nodes.map((n) => n.task.id).toSet(), {'x', 's'});
    });

    test('descendantIds walks every level', () {
      final tasks = [task('r'), task('c', parent: 'r'), task('g', parent: 'c'), task('other')];
      expect(descendantIds('r', tasks), {'c', 'g'});
      expect(descendantIds('g', tasks), isEmpty);
    });
  });

  test('relativeDue labels and tones', () {
    final now = DateTime(2026, 10, 14, 12);
    expect(relativeDue(DateTime(2026, 10, 13), now), ('Dün', DueTone.overdue));
    expect(relativeDue(DateTime(2026, 10, 14), now), ('Bugün', DueTone.today));
    expect(relativeDue(DateTime(2026, 10, 14, 19), now), ('Bugün 19:00', DueTone.today));
    expect(relativeDue(DateTime(2026, 10, 14, 9), now).$2, DueTone.overdue); // earlier today, time passed
    expect(relativeDue(DateTime(2026, 10, 15), now), ('Yarın', DueTone.tomorrow));
    expect(relativeDue(DateTime(2026, 10, 17), now), ('17.10.2026', DueTone.later));
    expect(relativeDue(DateTime(2026, 10, 1), now), ('01.10.2026', DueTone.overdue));
  });

  group('TaskRepository hierarchy', () {
    late AppDatabase db;
    late FakeSyncApi api;
    late SyncService sync;
    late TaskRepository tasks;
    late TaskListRepository lists;

    setUp(() {
      db = AppDatabase(NativeDatabase.memory());
      api = FakeSyncApi();
      sync = SyncService(db, api, debounce: const Duration(days: 1));
      tasks = TaskRepository(db, sync);
      lists = TaskListRepository(db, sync);
    });

    tearDown(() async {
      await sync.dispose();
      await db.close();
    });

    Future<Task> get(String id) async => (await tasks.get(id))!;

    test('subtasks inherit the list; completing a parent completes the subtree', () async {
      final list = await lists.create(name: 'Yeni Nesil Eğitim Kurumları', color: '#3B82F6');
      final root = await tasks.create(title: 'Veli toplantısı', listId: list.id);
      final child = await tasks.create(title: 'Analiz', parentId: root.id, listId: null);
      final grand = await tasks.create(title: 'Ciltleme', parentId: child.id);
      expect(child.listId, list.id);
      expect(grand.listId, list.id);

      await tasks.setDone(root.id, true);
      expect((await get(child.id)).done, isTrue);
      expect((await get(grand.id)).done, isTrue);
      // reopening the parent does not reopen children
      await tasks.setDone(root.id, false);
      expect((await get(root.id)).done, isFalse);
      expect((await get(child.id)).done, isTrue);
    });

    test('moving to another list carries the subtree; cycles are refused', () async {
      final a = await lists.create(name: 'A');
      final b = await lists.create(name: 'B');
      final root = await tasks.create(title: 'r', listId: a.id);
      final child = await tasks.create(title: 'c', parentId: root.id);
      final grand = await tasks.create(title: 'g', parentId: child.id);
      await tasks.save((await get(root.id)).copyWith(listId: Value(b.id)));
      expect((await get(grand.id)).listId, b.id);
      final moved = (await get(root.id)).copyWith(parentId: Value(grand.id));
      expect(() => tasks.save(moved), throwsArgumentError);
    });

    test('deleting a task or a list deletes everything below; all of it syncs', () async {
      final list = await lists.create(name: 'Okul');
      final root = await tasks.create(title: 'r', listId: list.id);
      final child = await tasks.create(title: 'c', parentId: root.id);
      final other = await tasks.create(title: 'o', listId: list.id);
      await sync.sync();
      expect(api.get('task_list', list.id)!['name'], 'Okul');
      expect(api.get('task', child.id)!['parent_id'], root.id);

      await tasks.remove(root.id);
      expect((await get(child.id)).deletedAt, isNotNull);
      await lists.remove(list.id);
      expect((await get(other.id)).deletedAt, isNotNull);
      await sync.sync();
      expect(api.get('task', child.id)!['deleted_at'], isNotNull);
      expect(api.get('task_list', list.id)!['deleted_at'], isNotNull);
    });
  });
}
