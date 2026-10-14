import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:personal_calendar/core/theme.dart';
import 'package:personal_calendar/data/api/token_store.dart';
import 'package:personal_calendar/data/db/database.dart';
import 'package:personal_calendar/data/sync/sync_service.dart';
import 'package:personal_calendar/features/tasks/tasks_screen.dart';
import 'package:personal_calendar/l10n/app_localizations.dart';
import 'package:personal_calendar/providers.dart';

import 'fake_sync_api.dart';

Task _task(String id, String title, {String? parent, String? list, DateTime? due}) => Task(
      id: id,
      title: title,
      dueAt: due,
      done: false,
      parentId: parent,
      listId: list,
      createdAt: DateTime.utc(2026, 1, 1),
      updatedAt: DateTime.utc(2026, 1, 1),
      version: 1,
      serverSeq: 1,
    );

void main() {
  testWidgets('subtasks are indented under their parent inside their list', (tester) async {
    tester.view.physicalSize = const Size(430, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final now = DateTime.now();
    final day = DateTime(now.year, now.month, now.day);
    final list = TaskList(
        id: 'L', name: 'Yeni Nesil Eğitim Kurumları', color: '#3B82F6', createdAt: day, updatedAt: day, version: 1, serverSeq: 1);
    final tasks = [
      _task('r', 'Veli Toplantısı', list: 'L', due: day.add(const Duration(days: 1))),
      _task('c', 'Analiz baskıları', parent: 'r', list: 'L', due: day.subtract(const Duration(days: 1))),
      _task('g', 'Ciltleme', parent: 'c', list: 'L', due: day),
      _task('x', 'Listesiz görev'),
    ];

    final db = AppDatabase(NativeDatabase.memory());
    final sync = SyncService(db, FakeSyncApi(), debounce: const Duration(days: 1));
    await tester.pumpWidget(ProviderScope(
      overrides: [
        databaseProvider.overrideWithValue(db),
        syncServiceProvider.overrideWithValue(sync),
        tokenStoreProvider.overrideWithValue(MemoryTokenStore()),
        syncStatusProvider.overrideWith((ref) => Stream.value(const SyncStatus())),
        tasksProvider.overrideWith((ref) => Stream.value(tasks)),
        taskListsProvider.overrideWith((ref) => Stream.value([list])),
        notesProvider.overrideWith((ref) => Stream.value(const <Note>[])),
      ],
      child: MaterialApp(
        theme: lightTheme(),
        locale: const Locale('tr'),
        supportedLocales: L10n.supportedLocales,
        localizationsDelegates: const [L10n.delegate, ...GlobalMaterialLocalizations.delegates],
        home: const Scaffold(body: TasksScreen()),
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700)); // progress ring animation

    expect(find.text('Yeni Nesil Eğitim Kurumları'), findsOneWidget);
    expect(find.text('Listesiz'), findsOneWidget);
    final rootX = tester.getTopLeft(find.text('Veli Toplantısı')).dx;
    final childX = tester.getTopLeft(find.text('Analiz baskıları')).dx;
    final grandX = tester.getTopLeft(find.text('Ciltleme')).dx;
    expect(childX - rootX, closeTo(28, 1), reason: 'one level of indentation');
    expect(grandX - childX, closeTo(28, 1), reason: 'every level indents again');
    expect(tester.getTopLeft(find.text('Veli Toplantısı')).dy < tester.getTopLeft(find.text('Analiz baskıları')).dy, isTrue);
    expect(tester.getTopLeft(find.text('Analiz baskıları')).dy < tester.getTopLeft(find.text('Ciltleme')).dy, isTrue);
    expect(find.text('Yarın'), findsOneWidget);
    expect(find.text('Dün'), findsOneWidget);
    expect(find.text('Bugün'), findsOneWidget);
    expect(find.text('0/1'), findsNWidgets(2)); // root and child each have one open subtask

    await tester.pumpWidget(const SizedBox());
    // drift stream teardown needs real time
    await tester.runAsync(() async {
      await sync.dispose();
      await db.close();
    });
  });
}
