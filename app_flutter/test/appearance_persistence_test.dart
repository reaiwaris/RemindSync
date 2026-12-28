/// 外观设置必须真的存住：底部栏圆角、玻璃模糊这些「调完就回默认」最让人烦。
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:remindsync/data/preferences.dart';

void main() {
  test('悬浮栏圆角写完能读回（模拟重启）', () async {
    final memory = <String, String>{};
    PrefsBackend.useDatabase(
      read: (key) async => memory[key],
      write: (key, value) async => memory[key] = value,
    );

    await AppPrefs.setFloatingBarRadius(26);
    expect(memory['floating_bar_radius'], '26');

    // 模拟重启：清掉内存值，再从存储读。
    AppPrefs.floatingBarRadius = 24;
    await AppPrefs.load();
    expect(AppPrefs.floatingBarRadius, 26);
  });

  test('越界的圆角会被夹到 16–28', () async {
    final memory = <String, String>{};
    PrefsBackend.useDatabase(
      read: (key) async => memory[key],
      write: (key, value) async => memory[key] = value,
    );

    await AppPrefs.setFloatingBarRadius(99);
    expect(AppPrefs.floatingBarRadius, 28);
    // 下限是 16：再小就不像「胶囊」了（见 AppPrefs.minFloatingBarRadius）。
    await AppPrefs.setFloatingBarRadius(1);
    expect(AppPrefs.floatingBarRadius, AppPrefs.minFloatingBarRadius);
  });

  test('卡片圆角的滑杆范围是 8–32', () async {
    final memory = <String, String>{};
    PrefsBackend.useDatabase(
      read: (key) async => memory[key],
      write: (key, value) async => memory[key] = value,
    );

    await AppPrefs.setRadius(99);
    expect(AppPrefs.radius, AppPrefs.maxRadius);
    await AppPrefs.setRadius(0);
    expect(AppPrefs.radius, AppPrefs.minRadius);
  });

  test('启动时读回悬浮栏圆角（不是只读开关）', () async {
    final memory = <String, String>{};
    PrefsBackend.useDatabase(
      read: (key) async => memory[key],
      write: (key, value) async => memory[key] = value,
    );

    await AppPrefs.setFloatingBarRadius(26);
    expect(memory['floating_bar_radius'], '26');

    // 模拟重启：内存值回到默认，走 main 同样的启动读取路径。
    AppPrefs.floatingBarRadius = AppPrefs.defaultFloatingBarRadius;
    await AppPrefs.loadFloatingBarRadius();
    expect(AppPrefs.floatingBarRadius, 26, reason: '重启后不能回到 24：用户调过的圆角要留下');
  });
  test('首页时间轴功能与激活状态都能跨重启读回', () async {
    final memory = <String, String>{};
    PrefsBackend.useDatabase(
      read: (key) async => memory[key],
      write: (key, value) async => memory[key] = value,
    );

    await AppPrefs.setCalendarTimelineEnabled(true);
    await AppPrefs.setHomeTimelineActive(true);
    AppPrefs.calendarTimelineEnabled = false;
    AppPrefs.homeTimelineActive = false;
    await AppPrefs.loadTimelineMode();
    expect(AppPrefs.calendarTimelineEnabled, isTrue);
    expect(AppPrefs.homeTimelineActive, isTrue);
  });
  test('逾期提醒的已读记录能跨重启读回', () async {
    final memory = <String, String>{};
    PrefsBackend.useDatabase(
      read: (key) async => memory[key],
      write: (key, value) async => memory[key] = value,
    );

    await AppPrefs.acknowledgeOverdue('task1|123');
    AppPrefs.overdueAcknowledged = <String>{};
    await AppPrefs.loadOverdueAcknowledged();
    expect(AppPrefs.isOverdueAcknowledged('task1|123'), isTrue);
  });
  test('没写过时间轴设置时默认开启，显式关闭后仍关闭', () async {
    final memory = <String, String>{};
    PrefsBackend.useDatabase(
      read: (key) async => memory[key],
      write: (key, value) async => memory[key] = value,
    );
    AppPrefs.calendarTimelineEnabled = false;
    AppPrefs.homeTimelineActive = false;
    await AppPrefs.loadTimelineMode();
    expect(AppPrefs.calendarTimelineEnabled, isTrue);
    expect(AppPrefs.homeTimelineActive, isTrue);

    memory['calendar_timeline_enabled'] = '0';
    memory['home_timeline_active'] = '0';
    await AppPrefs.loadTimelineMode();
    expect(AppPrefs.calendarTimelineEnabled, isFalse);
    expect(AppPrefs.homeTimelineActive, isFalse);
  });
}
