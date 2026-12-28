import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:remindsync/data/license.dart';
import 'package:remindsync/data/preferences.dart';
import 'package:remindsync/data/reminder_service.dart';
import 'package:remindsync/data/task_store.dart';
import 'package:remindsync/model/task.dart';
import 'package:remindsync/ui/smart_composer.dart';
import 'package:remindsync/ui/task_editor.dart';

/// 备注和提醒以前是"只能填、存不住"的两个字段：界面上有输入框，模型里却没有
/// 地方放，保存以后重新进入就消失了。这一组用例盯住这条链路。
void main() {
  group('the store keeps the notes and the reminder offsets', () {
    test('a task round-trips through the database row', () {
      final task = TaskItem(
        id: 't1',
        title: '交房租',
        listName: '个人',
        dueAt: DateTime(2026, 10, 20, 9),
        reminderCount: 2,
        reminderOffsets: const [0, 30],
        notes: '找房东要收据',
      );

      final row = TaskStore.toMap(task);
      expect(row['notes'], '交房租'.isEmpty ? isNull : '找房东要收据');
      expect(row['reminder_offsets'], '[0,30]');

      final back = TaskStore.fromMap(row);
      expect(back.notes, '找房东要收据');
      expect(back.reminderOffsets, const [0, 30]);
      expect(back.reminderCount, 2);
    });

    test('a row without the new columns still reads', () {
      // A task saved by an older version: no notes, no offsets.
      final back = TaskStore.fromMap(<String, Object?>{
        'id': 'old',
        'title': '老任务',
        'list_name': '收件箱',
        'due_at': 1790000000000,
        'all_day': 0,
        'due_end': null,
        'priority': 0,
        'done': 0,
        'reminder_count': 1,
        'tags': '[]',
        'repeat': 0,
      });

      expect(back.notes, isNull);
      expect(back.reminderOffsets, isEmpty);
    });

    test('broken offset text does not blow up the reader', () {
      final back = TaskStore.fromMap(<String, Object?>{
        'id': 'x',
        'title': '脏数据',
        'reminder_offsets': '5, 30',
        'reminder_count': 2,
      });
      expect(back.reminderOffsets, const [5, 30]);
    });
  });

  group('the reminders of a task', () {
    test('a task with no reminder count wants no notification', () {
      const task = TaskItem(id: 'a', title: 'x', reminderCount: 0);
      expect(ReminderService.reminderOffsetsFor(task), isEmpty);
    });

    test('an old task falls back to five minutes', () {
      const task = TaskItem(id: 'b', title: 'x', reminderCount: 1);
      expect(ReminderService.reminderOffsetsFor(task), const [5]);
    });

    test('a task keeps the offsets it was given', () {
      const task = TaskItem(
        id: 'c',
        title: 'x',
        reminderCount: 3,
        reminderOffsets: [0, 10, 1440],
      );
      expect(ReminderService.reminderOffsetsFor(task), const [0, 10, 1440]);
    });
  });

  group('the editor', () {
    testWidgets('saves the notes and the chosen reminders', (tester) async {
      // The editor is taller than the default test window.
      tester.view.physicalSize = const Size(1200, 2800);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.reset);

      TaskItem? saved;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: TaskEditorSheet(
            task: const TaskItem(id: 'e1', title: '买牛奶'),
            onSave: (task) => saved = task,
          ),
        ),
      ));
      await tester.pumpAndSettle();

      // 备注是在标题里按一次换行之后写的那半句。
      await tester.enterText(
        find.byKey(const Key('composer_title')),
        '买牛奶\n要低脂的',
      );
      await tester.pumpAndSettle();

      // 提醒面板从工具栏那颗铃铛打开，默认是提前五分钟。
      await tester.tap(find.byKey(const Key('composer_reminder')));
      await tester.pumpAndSettle();
      // Tick one more reminder, so the task ends up with two.
      await tester.tap(find.text('30 分钟前').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();

      // 保存是右下角那颗对勾。
      await tester.tap(find.byKey(const Key('composer_save')));
      await tester.pumpAndSettle();

      expect(saved, isNotNull);
      expect(saved!.notes, '要低脂的');
      expect(saved!.reminderOffsets, containsAll(<int>[5, 30]));
      expect(saved!.reminderCount, saved!.reminderOffsets.length);
    });

    testWidgets('the editor saves a custom reminder offset from the list',
        (tester) async {
      tester.view.physicalSize = const Size(1200, 2800);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.reset);
      AppPrefs.reminderPresets = <int>[
        ...AppPrefs.defaultReminderPresetMinutes,
        45,
      ];
      addTearDown(() {
        AppPrefs.reminderPresets = <int>[
          ...AppPrefs.defaultReminderPresetMinutes,
        ];
      });

      TaskItem? saved;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: TaskEditorSheet(
            task: const TaskItem(id: 'e3', title: '买牛奶'),
            onSave: (task) => saved = task,
          ),
        ),
      ));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('composer_reminder')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('reminder_custom_minutes')), findsNothing);

      // 45 分钟前已经设定成提醒种类，直接在弹窗列表里勾选即可。
      await tester.tap(find.text('45 分钟前'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('完成'));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('composer_save')));
      await tester.pumpAndSettle();

      expect(saved, isNotNull);
      expect(saved!.reminderOffsets, contains(45));
      expect(saved!.reminderCount, saved!.reminderOffsets.length);
    });

    testWidgets('closing the reminder popup by its handle keeps the choice',
        (tester) async {
      tester.view.physicalSize = const Size(1200, 2800);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.reset);
      TaskItem? saved;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: TaskEditorSheet(
            task: const TaskItem(id: 'e5', title: '交材料'),
            onSave: (task) => saved = task,
          ),
        ),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('composer_reminder')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('10 分钟前'));
      await tester.pumpAndSettle();
      expect(find.byType(SheetHandle), findsWidgets);
      await tester.tap(find.byType(SheetHandle).last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('composer_save')));
      await tester.pumpAndSettle();
      expect(saved, isNotNull);
      expect(saved!.reminderOffsets, contains(10));
    });

    testWidgets('long-pressing the reminder icon toggles strong reminder',
        (tester) async {
      tester.view.physicalSize = const Size(1200, 2800);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.reset);
      LicenseStore.instance.debugSetAccess(
        entitlement: Entitlement.licensed,
        enforced: true,
      );
      addTearDown(LicenseStore.instance.debugClearAccess);

      TaskItem? saved;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: TaskEditorSheet(
            task: const TaskItem(id: 'e6', title: '叫醒我'),
            onSave: (task) => saved = task,
          ),
        ),
      ));
      await tester.pumpAndSettle();
      await tester.longPress(find.byKey(const Key('composer_reminder')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('composer_save')));
      await tester.pumpAndSettle();
      expect(saved, isNotNull);
      expect(saved!.strongReminder, isTrue);
    });

    testWidgets('the editor saves the tags the user adds', (tester) async {
      tester.view.physicalSize = const Size(1200, 2800);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.reset);

      TaskItem? saved;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: TaskEditorSheet(
            task: const TaskItem(id: 'e2', title: '写周报', tags: ['已有']),
            onSave: (task) => saved = task,
          ),
        ),
      ));
      await tester.pumpAndSettle();

      // 点标签按钮：标题里冒出一个井号，接着打的就是标签名。
      await tester.tap(find.byKey(const Key('composer_tag')));
      await tester.pumpAndSettle();
      await tester.enterText(
          find.byKey(const Key('composer_title')), '写周报 #工作');
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('composer_save')));
      await tester.pumpAndSettle();

      expect(saved, isNotNull);
      expect(saved!.tags, containsAll(<String>['已有', '工作']));
      // 标签不算进标题。
      expect(saved!.title, '写周报');
    });
  });
  testWidgets('编辑页默认截止时间是开始时间后一小时', (tester) async {
    tester.view.physicalSize = const Size(1200, 2800);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    TaskItem? saved;
    final due = DateTime(2026, 1, 2, 9);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: TaskEditorSheet(
          task: TaskItem(id: 'e-end', title: '开会', dueAt: due),
          onSave: (task) => saved = task,
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('composer_start_time')), findsOneWidget);
    expect(find.byKey(const ValueKey('composer_end_time')), findsOneWidget);
    await tester.tap(find.byKey(const Key('composer_save')));
    await tester.pumpAndSettle();
    expect(saved!.dueEnd, due.add(const Duration(hours: 1)));
  });
}
