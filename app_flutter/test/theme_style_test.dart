/// 四套整体主题：取色、圆角、深浅色、持久化和同步。
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:remindsync/data/app_theme_style.dart';
import 'package:remindsync/data/appearance_access.dart';
import 'package:remindsync/data/appearance_sync.dart';
import 'package:remindsync/data/license.dart';
import 'package:remindsync/data/preferences.dart';
import 'package:remindsync/ui/theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Map<String, String> memory;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    memory = <String, String>{};
    PrefsBackend.useDatabase(
      read: (key) async => memory[key],
      write: (key, value) async => memory[key] = value,
    );
    AppThemeStylePreference.selected = AppThemeStyle.classic;
    AppColors.applyThemeStyle(AppThemeStyle.classic);
    AppColors.applyBrightness(Brightness.light);
    AppPrefs.tapToComplete = AppPrefs.defaultTapToComplete;
    AppPrefs.radius = AppPrefs.defaultRadius;
    AppRadius.base = AppPrefs.defaultRadius;
    LicenseStore.instance.debugSetAccess(
      entitlement: Entitlement.licensed,
      enforced: true,
    );
    AppearanceAccess.apply();
  });

  tearDown(() {
    LicenseStore.instance.debugClearAccess();
    AppThemeStylePreference.selected = AppThemeStyle.classic;
    AppColors.applyThemeStyle(AppThemeStyle.classic);
    AppColors.applyBrightness(Brightness.light);
    AppPrefs.tapToComplete = AppPrefs.defaultTapToComplete;
    AppPrefs.radius = AppPrefs.defaultRadius;
    AppRadius.base = AppPrefs.defaultRadius;
  });

  test('四套风格各自有明确的页面 / 卡片 / 文字 / 描边颜色（浅色）', () {
    final expected = <AppThemeStyle, List<Color>>{
      AppThemeStyle.classic: [
        const Color(0xFFFFFFFF), // page
        const Color(0xFFF7F7F5), // surface
        const Color(0xFF0A0A0A), // ink
        const Color(0xFFEDEDEA), // border
      ],
      AppThemeStyle.retro: [
        const Color(0xFFF2E7D4),
        const Color(0xFFFCF4E4),
        const Color(0xFF33261A),
        const Color(0xFFAC9472),
      ],
      AppThemeStyle.paper: [
        const Color(0xFFF8F4EA),
        const Color(0xFFFFFDF8),
        const Color(0xFF24211C),
        const Color(0xFFE3DDD0),
      ],
      AppThemeStyle.pixel: [
        const Color(0xFFF2F2E9),
        const Color(0xFFF4F4EB),
        const Color(0xFF121212),
        const Color(0xFFC9C9BB),
      ],
    };
    for (final entry in expected.entries) {
      AppColors.applyThemeStyle(entry.key);
      expect(AppColors.page, entry.value[0], reason: '${entry.key.name} 页面底色');
      expect(AppColors.surface, entry.value[1],
          reason: '${entry.key.name} 卡片底色');
      expect(AppColors.ink, entry.value[2], reason: '${entry.key.name} 文字色');
      expect(AppColors.surfaceBorder, entry.value[3],
          reason: '${entry.key.name} 卡片描边');
    }
  });

  test('默认主题深色保持暖中性黑，不回到蓝黑', () {
    AppColors.applyThemeStyle(AppThemeStyle.classic);
    AppColors.applyBrightness(Brightness.dark);
    expect(AppColors.page, const Color(0xFF0A0A0A));
    expect(AppColors.surface, const Color(0xFF17171A));
    expect(AppColors.ink, const Color(0xFFF2F2F2));
    expect(AppColors.surfaceBorder, const Color(0xFF2A2A2E));
  });

  test('优先级默认颜色：高红、中橘、低蓝、无灰', () {
    expect(PriorityColors.defaults['high'], 'E5484D');
    expect(PriorityColors.defaults['medium'], 'F0A020');
    expect(PriorityColors.defaults['low'], '6B9BE5');
    expect(PriorityColors.defaults['none'], 'C9C9C9');
    // 渲染层在没有任何覆盖时也必须给出同一套默认色。
    AppColors.priorityHighOverride = null;
    AppColors.priorityMediumOverride = null;
    AppColors.priorityLowOverride = null;
    AppColors.priorityNoneOverride = null;
    AppColors.applyBrightness(Brightness.light);
    expect(AppColors.priorityHigh, const Color(0xFFE5484D));
    expect(AppColors.priorityMedium, const Color(0xFFF0A020));
    expect(AppColors.priorityLow, const Color(0xFF6B9BE5));
    expect(AppColors.priorityNone, const Color(0xFFC9C9C9));
    PriorityColors.apply();
  });

  test('切换风格会推 notifier，主应用据此重建整棵树', () {
    var notified = 0;
    void listener() => notified += 1;
    appThemeStyle.addListener(listener);
    addTearDown(() => appThemeStyle.removeListener(listener));

    AppThemeStylePreference.selected = AppThemeStyle.retro;
    AppearanceAccess.apply();
    expect(notified, 1);
    expect(appThemeStyle.value, AppThemeStyle.retro);
    expect(AppColors.themeStyle, AppThemeStyle.retro);

    // 同一套再推一次不会重复通知（不白白重建）。
    AppearanceAccess.apply();
    expect(notified, 1);
  });

  test('复古 / 纸张 / 简洁在深色下也有合理的回退，不是白底', () {
    AppColors.applyBrightness(Brightness.dark);
    AppColors.applyThemeStyle(AppThemeStyle.retro);
    expect(AppColors.page, const Color(0xFF1E1711));
    expect(AppColors.ink, const Color(0xFFF0E2CC));
    expect(AppColors.surface, const Color(0xFF2B2016));

    AppColors.applyThemeStyle(AppThemeStyle.paper);
    expect(AppColors.page, const Color(0xFF171410));
    expect(AppColors.ink, const Color(0xFFF2EEE6));

    AppColors.applyThemeStyle(AppThemeStyle.pixel);
    expect(AppColors.page, const Color(0xFF0C0C0B));
    expect(AppColors.ink, const Color(0xFFF5F5ED));
  });

  test('圆角跟随风格：默认跟设置，复古 4、纸张 14、像素 0', () {
    AppRadius.base = 18;
    AppColors.applyThemeStyle(AppThemeStyle.classic);
    expect(AppRadius.radius, 18, reason: '默认主题跟随用户在设置里调的圆角');
    AppColors.applyThemeStyle(AppThemeStyle.retro);
    expect(AppRadius.radius, 4);
    expect(AppRadius.card, BorderRadius.circular(4));
    AppColors.applyThemeStyle(AppThemeStyle.paper);
    expect(AppRadius.radius, 14);
    AppColors.applyThemeStyle(AppThemeStyle.pixel);
    expect(AppRadius.radius, 0);
  });

  test('复古和纸张标题是衬线；像素正文小一号并使用等宽字', () {
    AppColors.applyThemeStyle(AppThemeStyle.retro);
    expect(AppText.pageTitle.fontFamily, 'serif');
    expect(AppText.cardTitle.fontFamily, 'serif');
    AppColors.applyThemeStyle(AppThemeStyle.paper);
    expect(AppText.pageTitle.fontWeight, FontWeight.w500);
    expect(AppText.pageTitle.fontFamily, 'serif');
    AppColors.applyThemeStyle(AppThemeStyle.pixel);
    expect(AppText.cardMeta.fontSize, 12);
    expect(AppText.body.fontSize, 13);
    expect(AppText.pageTitle.fontFamily, 'monospace');
    expect(AppText.body.fontFamily, 'monospace');
    AppColors.applyThemeStyle(AppThemeStyle.classic);
    expect(AppText.cardMeta.fontSize, 13);
    expect(AppText.body.fontSize, 14);
  });

  test('风格存的是英文 id，读回能还原；坏值回默认', () async {
    expect(AppThemeStylePreference.fromId('retro'), AppThemeStyle.retro);
    expect(AppThemeStylePreference.fromId('paper'), AppThemeStyle.paper);
    expect(AppThemeStylePreference.fromId('minimal'), AppThemeStyle.pixel);
    expect(AppThemeStylePreference.fromId('pixel'), AppThemeStyle.pixel);
    expect(AppThemeStylePreference.fromId(null), AppThemeStyle.classic);
    expect(AppThemeStylePreference.fromId('乱码'), AppThemeStyle.classic);

    await AppThemeStylePreference.save(AppThemeStyle.paper);
    expect(memory[AppThemeStylePreference.key], 'paper');
    // 模拟重启：内存值清掉，再走启动时的读取。
    AppThemeStylePreference.selected = AppThemeStyle.classic;
    await AppThemeStylePreference.load();
    expect(AppThemeStylePreference.selected, AppThemeStyle.paper);
  });

  test('外观同步：风格与「点击卡片完成」都会随快照往返', () async {
    AppThemeStylePreference.selected = AppThemeStyle.retro;
    AppPrefs.tapToComplete = true;
    final snapshot = AppearanceSync.snapshot();
    expect(snapshot['themeStyle'], 'retro');
    expect(snapshot['tapToComplete'], true);

    AppThemeStylePreference.selected = AppThemeStyle.classic;
    AppPrefs.tapToComplete = false;
    final changed = await AppearanceSync.applyJson(jsonEncode({
      'themeStyle': 'minimal',
      'tapToComplete': true,
    }));
    expect(changed, isTrue);
    expect(AppThemeStylePreference.selected, AppThemeStyle.pixel);
    expect(AppPrefs.tapToComplete, isTrue);
    expect(memory[AppThemeStylePreference.key], 'pixel');
    expect(memory['tap_to_complete'], '1');
    // 同步完立刻生效（激活状态下）：取色口径和通知器都换到新风格。
    expect(AppColors.themeStyle, AppThemeStyle.pixel);
    expect(appThemeStyle.value, AppThemeStyle.pixel);
  });

  test('整体风格在没激活时降级回「默认」，激活后自动恢复', () {
    AppThemeStylePreference.selected = AppThemeStyle.retro;
    LicenseStore.instance.debugSetAccess(
      entitlement: Entitlement.free,
      enforced: true,
    );
    AppearanceAccess.apply();
    expect(AppearanceAccess.themeStyle, AppThemeStyle.classic);
    expect(AppColors.themeStyle, AppThemeStyle.classic);

    LicenseStore.instance.debugSetAccess(
      entitlement: Entitlement.licensed,
      enforced: true,
    );
    AppearanceAccess.apply();
    expect(AppearanceAccess.themeStyle, AppThemeStyle.retro);
    expect(AppColors.themeStyle, AppThemeStyle.retro);
    // 存储值一直没丢。
    expect(AppThemeStylePreference.selected, AppThemeStyle.retro);
  });
}
