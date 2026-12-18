import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

/// 语言偏好的 key。主应用和锁屏强提醒（另一个引擎）共用这一个。
const String _localePrefKey = 'locale';

/// 往 `shared_preferences` 里补一份镜像。
///
/// 为什么需要：主应用在数据库打开后会把 [PrefsBackend] 换成 SQLite，
/// 于是语言只写在 **meta 表**里；可锁屏强提醒是**另一个 Flutter 引擎**，
/// 它不打开任务数据库，只能读 `shared_preferences`。结果就是那一页永远
/// 拿到 null → 回退到「跟随系统」→ 系统是中文就显示中文。
///
/// 主题早就这么处理了（[ThemePreference.save] 两边各写一份），语言漏了。
Future<void> _mirrorLocaleToPrefs(String raw) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_localePrefKey, raw);
  } catch (_) {
    // 某些 ROM 上这个插件会抛：主应用还有数据库兜着，锁屏那页只能跟随系统。
  }
}

/// 在 `main()` 里调用：读设置并把 notifier 设好。
///
/// 先读 `shared_preferences`（锁屏引擎也写这里），读不到再读数据库——
/// 和 [ThemePreference.load] 同一个顺序，两边看到的永远是同一档。
Future<void> loadLocale() async {
  String? raw;
  try {
    final prefs = await SharedPreferences.getInstance();
    raw = prefs.getString(_localePrefKey);
  } catch (_) {
    // 插件不可用就走数据库。
  }
  if (raw == null) {
    raw = await PrefsBackend.read(_localePrefKey);
    // 从数据库读到的（老用户）：顺手补一份镜像，下次锁屏引擎就能直接读到，
    // 不必让用户再切一次语言。
    if (raw != null) await _mirrorLocaleToPrefs(raw);
  }
  appLocale.value = localeFromPrefs(raw);
}

/// 保存语言选择：`shared_preferences` 与数据库各写一份。
///
/// 不是「另存一份状态」——同一个 key、同一个值，两边都写只是为了让**没有
/// 数据库的锁屏引擎**也能读到。
Future<void> setLocale(AppLocale value) async {
  appLocale.value = value;
  final raw = prefsValueForLocale(value);
  await _mirrorLocaleToPrefs(raw);
  await PrefsBackend.write(_localePrefKey, raw);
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
  '浏览器跨域限制：该网盘不允许网页直接访问，换一个允许跨域的网盘，或在手机端 / 桌面端同步':
      '浏览器跨域限制：该网盘不允许网页直接访问，换一个允许跨域的网盘，或在手机端 / 桌面端同步',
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
