/// 强提醒页的「自动关闭」和「响应速度」。
///
/// 用户反馈了两件事：
///
///  1. 「强提醒页面弹出后应该持续 5 分钟后自动关闭，不然一直耗电」——
///     这一页本来就是打扰：亮屏、震动、占满屏幕。但打扰必须有上限。
///     这里钉住：默认 5 分钟、到点自己收回去、**只关页面**（不标完成、
///     不排下一次提醒）。
///
///  2. 「强提醒页面当前有的时候没有及时响应」——
///     以前「标记完成」是**先落库、后关页面**，而落库要撤 8 条普通提醒 +
///     10 个强提醒 key（19 次平台通道往返），数据库再慢一点，用户划完就
///     看到页面还杵在原地。这里钉住：页面立刻退场，落库在后面自己跑。
///
/// 另外还钉住原生侧的兜底看门狗：Dart 万一没起来，锁屏上那一页也一定会
/// 被收掉，屏幕不会一直亮着。
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:remindsync/data/license.dart';
import 'package:remindsync/data/preferences.dart';
import 'package:remindsync/l10n/app_locale.dart';
import 'package:remindsync/model/task.dart';
import 'package:remindsync/ui/strong_reminder_screen.dart';

const MethodChannel _reminderChannel = MethodChannel('app.remindsync/reminder');

/// 原生那边收到的方法调用，按名字记下来。
class _NativeCalls {
  final List<String> methods = <String>[];

  int countOf(String method) => methods.where((m) => m == method).length;
}

TaskItem _task() => TaskItem(
      id: 't1',
      title: '整理数据',
      dueAt: DateTime(2026, 11, 6, 17, 9),
      priority: Priority.high,
      strongReminder: true,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _NativeCalls native;

  setUp(() {
    appLocale.value = AppLocale.zhHans;
    AppPrefs.compact = false;
    AppPrefs.motionEnabled = true;
    native = _NativeCalls();
    LicenseStore.instance.debugSetAccess(
      entitlement: Entitlement.licensed,
      enforced: true,
    );
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_reminderChannel, (call) async {
      native.methods.add(call.method);
      return null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(_reminderChannel, null);
      LicenseStore.instance.debugClearAccess();
      AppPrefs.motionEnabled = true;
    });
  });

  /// 把提醒页推到一个路由上（这样 `maybePop` 才有东西可退）。
  ///
  /// 不用 `pumpAndSettle`：这一页有一个每秒跳一次的倒计时，永远静不下来，
  /// `pumpAndSettle` 会一直转到超时。这里按固定时长推进。
  Future<void> pushScreen(
    WidgetTester tester, {
    required Future<void> Function() onComplete,
    required Future<bool> Function(int minutes) onSnooze,
    Duration autoCloseAfter = StrongReminderScreen.defaultAutoCloseAfter,
  }) async {
    await tester.pumpWidget(
      const MaterialApp(home: SizedBox.shrink()),
    );
    final nav = tester.state<NavigatorState>(find.byType(Navigator));
    nav.push(
      MaterialPageRoute<void>(
        builder: (_) => StrongReminderScreen(
          task: _task(),
          onComplete: onComplete,
          onSnooze: onSnooze,
          autoCloseAfter: autoCloseAfter,
        ),
      ),
    );
    await tester.pump();
    // 路由转场（约 300ms）。
    await tester.pump(const Duration(milliseconds: 400));
  }

  /// 等路由的退场动画走完。
  ///
  /// Material 3 的缩放转场约 600ms。不用 `pumpAndSettle`：这一页有一个每秒
  /// 跳一次的倒计时，`pumpAndSettle` 会一直转到超时。
  Future<void> settleExit(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  group('A · 自动关闭', () {
    test('默认上限是 5 分钟', () {
      expect(
        StrongReminderScreen.defaultAutoCloseAfter,
        const Duration(minutes: 5),
        reason: '用户明确要求「持续 5 分钟后自动关闭」',
      );
    });

    testWidgets('① 到点自动关页：只关页面，任务不动', (tester) async {
      var completed = 0;
      var snoozed = 0;
      await pushScreen(
        tester,
        onComplete: () async => completed++,
        onSnooze: (minutes) async {
          snoozed++;
          return true;
        },
        autoCloseAfter: const Duration(seconds: 3),
      );
      expect(find.byType(StrongReminderScreen), findsOneWidget);

      // 还没到点：页面还在。
      await tester.pump(const Duration(seconds: 2));
      expect(find.byType(StrongReminderScreen), findsOneWidget);

      // 到点了：页面自己退场。
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      await settleExit(tester);
      expect(find.byType(StrongReminderScreen), findsNothing);

      expect(completed, 0, reason: '自动关闭不是「标记完成」');
      expect(snoozed, 0, reason: '自动关闭不是「稍后提醒」');
      expect(native.countOf('stopVibration'), greaterThan(0),
          reason: '震动必须停下来，不然还在耗电');
    });

    testWidgets('② 倒计时写在页面上，用户知道它不会赖着不走', (tester) async {
      await pushScreen(
        tester,
        onComplete: () async {},
        onSnooze: (minutes) async => true,
        autoCloseAfter: const Duration(minutes: 5),
      );
      expect(find.text('这一页将在 5:00 后自动关闭'), findsOneWidget);

      await tester.pump(const Duration(seconds: 1));
      expect(find.text('这一页将在 4:59 后自动关闭'), findsOneWidget);

      await tester.pump(const Duration(seconds: 1));
      expect(find.text('这一页将在 4:58 后自动关闭'), findsOneWidget);
    });

    testWidgets('③ 关掉「动画效果」时倒计时不走秒（界面纯静态）', (tester) async {
      AppPrefs.motionEnabled = false;
      await pushScreen(
        tester,
        onComplete: () async {},
        onSnooze: (minutes) async => true,
        autoCloseAfter: const Duration(minutes: 5),
      );
      expect(find.text('这一页将在 5:00 后自动关闭'), findsOneWidget);

      await tester.pump(const Duration(seconds: 3));
      expect(find.text('这一页将在 5:00 后自动关闭'), findsOneWidget,
          reason: '动画关掉后不该有跳动的数字');
    });

    testWidgets('④ 不自动关时（autoCloseAfter 为 0）不显示倒计时', (tester) async {
      await pushScreen(
        tester,
        onComplete: () async {},
        onSnooze: (minutes) async => true,
        autoCloseAfter: Duration.zero,
      );
      expect(find.byType(StrongReminderScreen), findsOneWidget);
      expect(find.byKey(const ValueKey('strong-reminder-autoclose')),
          findsNothing);
    });

    testWidgets('⑤ 倒计时在页面底部：滑动完成轨道上方、左右居中', (tester) async {
      await pushScreen(
        tester,
        onComplete: () async {},
        onSnooze: (minutes) async => true,
        autoCloseAfter: const Duration(minutes: 5),
      );

      final countdown = find.byKey(const ValueKey('strong-reminder-autoclose'));
      final track = find.text('滑动标记已完成');
      final swipeUp = find.text('上滑关闭页面');
      expect(countdown, findsOneWidget);
      expect(track, findsOneWidget);
      expect(swipeUp, findsOneWidget);

      // 倒计时是「这一页的说明」，不是「任务的内容」：它得待在底部那一堆
      // 操作提示里，不能再挂在标题下面跟时间和标题抢注意力。
      expect(
        tester.getTopLeft(countdown).dy,
        greaterThan(tester.getTopLeft(swipeUp).dy),
        reason: '倒计时应该在「上滑关闭页面」下面',
      );
      expect(
        tester.getTopLeft(countdown).dy,
        lessThan(tester.getTopLeft(track).dy),
        reason: '倒计时应该在「滑动完成」轨道上面',
      );

      // 左右居中：它横在屏幕正中间，不偏不倚。
      final screen = tester.getSize(find.byType(StrongReminderScreen));
      expect(
        tester.getRect(countdown).center.dx,
        closeTo(screen.width / 2, 1.0),
        reason: '倒计时要左右居中',
      );
    });
  });

  group('B · 响应速度', () {
    testWidgets('⑤ 点完成：落库卡住也**不挡**页面关掉', (tester) async {
      final slow = Completer<void>();
      var completed = 0;
      await pushScreen(
        tester,
        onComplete: () async {
          completed++;
          await slow.future;
        },
        onSnooze: (minutes) async => true,
      );

      // 点「滑动标记已完成」那条轨道。
      await tester.tap(find.text('滑动标记已完成'));
      await tester.pump();
      expect(completed, 1, reason: '动作确实发起了');

      // 落库还挂着（slow 没完成），但页面已经退场——这才是「有响应」。
      await tester.pump(const Duration(milliseconds: 300));
      await settleExit(tester);
      expect(find.byType(StrongReminderScreen), findsNothing,
          reason: '用户按下去就该看到页面关掉，不能等数据库');

      slow.complete();
      await tester.pump();
      await settleExit(tester);
    });

    testWidgets('⑥ 上滑关闭：平台通道的通知不等往返', (tester) async {
      await pushScreen(
        tester,
        onComplete: () async {},
        onSnooze: (minutes) async => true,
      );
      // 点那个上箭头（出口之一）。
      await tester.tap(find.byType(SvgPicture).first);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await settleExit(tester);
      expect(find.byType(StrongReminderScreen), findsNothing);
      expect(native.countOf('leaveApp'), greaterThan(0),
          reason: '要把用户送回他刚才在用的东西');
    });
  });

  group('C · 原生侧兜底', () {
    test('锁屏那一页有看门狗：Dart 挂了也会被收掉', () {
      final kotlin = File(
        'android/app/src/main/kotlin/app/remindsync/remindsync/StrongReminderFlutterActivity.kt',
      ).readAsStringSync();
      expect(kotlin.contains('AUTO_CLOSE_MILLIS'), isTrue,
          reason: '原生侧必须有自动关闭的上限');
      expect(kotlin.contains('scheduleAutoClose()'), isTrue,
          reason: 'onCreate 里必须挂上看门狗');
      expect(kotlin.contains('autoCloseHandler.removeCallbacks(autoCloseTask)'),
          isTrue,
          reason: 'Activity 销毁时要把定时器撤掉');
      expect(kotlin.contains('stopVibration()'), isTrue,
          reason: '关页之前必须先停震动');
    });

    test('原生看门狗比 Dart 侧多给 30 秒余量', () {
      final kotlin = File(
        'android/app/src/main/kotlin/app/remindsync/remindsync/StrongReminderFlutterActivity.kt',
      ).readAsStringSync();
      expect(kotlin.contains('5 * 60 * 1000L + 30 * 1000L'), isTrue,
          reason: '正常路径是 Dart 先关（带倒计时），看门狗只是兜底');
    });
  });
}
