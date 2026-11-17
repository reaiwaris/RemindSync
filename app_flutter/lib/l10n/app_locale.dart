import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../data/preferences.dart';
import 'ai_i18n.dart';
import 'languages.dart';
import 'settings_en.dart';
import 'sync_en.dart';
import 'ui_en.dart';

/// 手机端的国际化。
///
/// 词条表刻意写成两个 Dart Map 而不是 ARB/代码生成：这个仓库要把手机端打包成
/// APK，少一步 codegen 就少一个「忘了跑生成脚本」的坑。缺词条时回退到中文，
/// 再回退到 key 本身——界面上永远不会出现空白。
///
/// 迁移是渐进的：先接通基础设施和设置页，再按页面把硬编码中文换进来。

/// 支持的语言。`system` 表示跟随系统。
enum AppLocale { zhHans, zhHant, ja, es, fr, de, en, system }

/// 当前语言：只有 `zhHans` / `en` 两种实际取值，`system` 在设置时解析掉。
final ValueNotifier<AppLocale> appLocale = ValueNotifier<AppLocale>(
  AppLocale.zhHans,
);

/// 把设置里的字符串解析成枚举。
AppLocale localeFromPrefs(String? raw) {
  switch (raw) {
    case 'zh-Hans':
    case 'zh':
      return AppLocale.zhHans;
    case 'zh-Hant':
    case 'zh-TW':
      return AppLocale.zhHant;
    case 'ja':
      return AppLocale.ja;
    case 'es':
      return AppLocale.es;
    case 'fr':
      return AppLocale.fr;
    case 'de':
      return AppLocale.de;
    case 'en':
      return AppLocale.en;
    case 'system':
      return AppLocale.system;
    default:
      return AppLocale.system;
  }
}

/// 存进设置里的字符串。
String prefsValueForLocale(AppLocale value) {
  switch (value) {
    case AppLocale.zhHans:
      return 'zh-Hans';
    case AppLocale.zhHant:
      return 'zh-Hant';
    case AppLocale.ja:
      return 'ja';
    case AppLocale.es:
      return 'es';
    case AppLocale.fr:
      return 'fr';
    case AppLocale.de:
      return 'de';
    case AppLocale.en:
      return 'en';
    case AppLocale.system:
      return 'system';
  }
}

/// 「跟随系统」时到底算哪种语言。
AppLocale resolveLocale(AppLocale value) {
  if (value != AppLocale.system) return value;
  final system = PlatformDispatcher.instance.locale;
  final code = system.languageCode.toLowerCase();
  switch (code) {
    case 'zh':
      // 繁体地区（台湾/香港/澳门）用繁体表。
      final script = system.scriptCode ?? '';
      final region = system.countryCode ?? '';
      return (script == 'Hant' || region == 'TW' || region == 'HK' || region == 'MO')
          ? AppLocale.zhHant
          : AppLocale.zhHans;
    case 'ja':
      return AppLocale.ja;
    case 'es':
      return AppLocale.es;
    case 'fr':
      return AppLocale.fr;
    case 'de':
      return AppLocale.de;
    default:
      return AppLocale.en;
  }
}

/// 词条查询。`args` 用 `{name}` 占位。
String tr(String key, {Map<String, String> args = const {}}) {
  final locale = resolveLocale(appLocale.value);
  // 英文词条分成几块维护，按文件拆开，翻译时不用在一个巨表里翻。
  // 回退链：所选语言 → 英文 → 中文原文。
  // 语言表只覆盖「最显眼的一层」，其余落到英文；英文再缺就显示中文原文。
  final english = <String, String>{
    ...settingsEn,
    ...uiEn,
    ...syncEn,
    ...aiEn,
  };
  final overrides = switch (locale) {
    AppLocale.zhHant => zhHant,
    AppLocale.ja => <String, String>{...ja, ...aiJa},
    AppLocale.es => <String, String>{...es, ...aiEs},
    AppLocale.fr => <String, String>{...fr, ...aiFr},
    AppLocale.de => <String, String>{...de, ...aiDe},
    _ => const <String, String>{},
  };
  final table = locale == AppLocale.zhHans
      ? _zh
      : <String, String>{...english, ...overrides};

  // 简体原文 → 繁体：逐条手写 496 条不现实，用「用字表 + 词汇表」转换，
  // 覆盖率 100%，以后新增文案自动跟着走。
  if (locale == AppLocale.zhHant) {
    final source = _zh[key] ?? key;
    var hant = toHant(source);
    for (final entry in args.entries) {
      hant = hant.replaceAll('{${entry.key}}', entry.value);
    }
    return hant;
  }

  var text = table[key] ?? _zh[key] ?? key;
  for (final entry in args.entries) {
    text = text.replaceAll('{${entry.key}}', entry.value);
  }
  return text;
}

/// 在 `main()` 里调用：读设置并把 notifier 设好。
Future<void> loadLocale() async {
  final raw = await PrefsBackend.read('locale');
  appLocale.value = localeFromPrefs(raw);
}

/// 保存语言选择。
Future<void> setLocale(AppLocale value) async {
  appLocale.value = value;
  await PrefsBackend.write('locale', prefsValueForLocale(value));
}

/// 语言在设置里显示的名字（始终用该语言自己的写法，用户才找得到）。
String localeLabel(AppLocale value) {
  switch (value) {
    case AppLocale.zhHans:
      return '简体中文';
    case AppLocale.zhHant:
      return '繁體中文';
    case AppLocale.ja:
      return '日本語';
    case AppLocale.es:
      return 'Español';
    case AppLocale.fr:
      return 'Français';
    case AppLocale.de:
      return 'Deutsch';
    case AppLocale.en:
      return 'English';
    case AppLocale.system:
      return tr('settings.language.system');
  }
}

const Map<String, String> _zh = {
  'app.name': '提醒同步',
  'tab.today': '今日',
  'tab.lists': '清单',
  'tab.calendar': '日历',
  'tab.add': '添加',
  'settings.title': '设置',
  'settings.language': '语言',
  'settings.language.system': '跟随系统',
  'settings.theme': '主题',
  'settings.appearance': '外观',
  'settings.notifications': '通知',
  'settings.sync': '同步',
  'settings.backup': '备份与恢复',
  'settings.about': '关于',
  'settings.selfcheck': '同步自检',
};

/// 简体中文原文表（只读）。
///
/// 覆盖率测试拿它当「key 的全集」；运行时只按 key 查，不遍历它。
Map<String, String> get zhSource => Map<String, String>.unmodifiable(_zh);


/// 让界面在切换语言时重建。
class LocaleScope extends StatelessWidget {
  const LocaleScope({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<AppLocale>(
      valueListenable: appLocale,
      builder: (context, value, _) {
        // 用 key 强制重建整棵树：文案散在各处，逐层通知反而更慢。
        return KeyedSubtree(key: ValueKey<String>(value.name), child: child);
      },
    );
  }
}
