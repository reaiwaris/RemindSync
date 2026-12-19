/// 文件夹系统：默认文件夹、图标自动识别、图标选择器、展开查看任务、
/// 智能推荐、动画组件。
library;

import 'package:flutter/material.dart';
import 'package:flutter_mingcute/flutter_mingcute.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:remindsync/data/app_theme_style.dart';
import 'package:remindsync/data/appearance_access.dart';
import 'package:remindsync/data/license.dart';
import 'package:remindsync/data/preferences.dart';
import 'package:remindsync/l10n/app_locale.dart';
import 'package:remindsync/model/folders.dart';
import 'package:remindsync/model/task.dart';
import 'package:remindsync/ui/folder_screen.dart';
import 'package:remindsync/ui/task_card.dart';
import 'package:remindsync/ui/theme.dart';

TaskItem _task(
  String id,
  String title, {
  String? list,
  DateTime? due,
  bool done = false,
}) =>
    TaskItem(id: id, title: title, listName: list, dueAt: due, done: done);

/// 一台最小的宿主：文件夹页 + 内存里的文件夹表。
class _Host extends StatefulWidget {
  const _Host({
    required this.initialFolders,
    this.initialIcons = const <String, String>{},
    required this.tasks,
  });

  final List<String> initialFolders;
  final Map<String, String> initialIcons;
  final List<TaskItem> tasks;

  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  late List<String> folders = [...widget.initialFolders];
  late Map<String, String> icons = {...widget.initialIcons};

  final List<String> addedNames = <String>[];
  final List<String?> addedIcons = <String?>[];
  final List<String> renamedFrom = <String>[];
  final List<String> renamedTo = <String>[];
  final List<String?> setIcons = <String?>[];
  final List<String> deleted = <String>[];
  final List<String> addedTaskTo = <String>[];
  final List<String> completed = <String>[];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: FolderScreen(
        tasks: widget.tasks,
        folders: folders,
        icons: icons,
        onAddFolder: (name, iconId) async {
          if (folders.contains(name) || name.trim().isEmpty) return false;
          addedNames.add(name);
          addedIcons.add(iconId);
          setState(() {
            folders = [...folders, name];
            if (iconId != null) icons = {...icons, name: iconId};
          });
          return true;
        },
        onRenameFolder: (from, to) async {
          renamedFrom.add(from);
          renamedTo.add(to);
          setState(() {
            folders = [for (final name in folders) name == from ? to : name];
            final moved = icons[from];
            final next = {...icons}..remove(from);
            if (moved != null) next[to] = moved;
            icons = next;
          });
        },
        onSetFolderIcon: (name, iconId) async {
          setIcons.add(iconId);
          setState(() {
            final next = {...icons};
            if (iconId == null) {
              next.remove(name);
            } else {
              next[name] = iconId;
            }
            icons = next;
          });
        },
        onDeleteFolder: (name) async {
          deleted.add(name);
          setState(() {
            folders = folders.where((item) => item != name).toList();
          });
        },
        onAddTask: addedTaskTo.add,
        onComplete: (task, done) {
          if (done) completed.add(task.id);
        },
        onDeleteTask: (_) {},
        onEditTask: (_) {},
      ),
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final memory = <String, String>{};
    PrefsBackend.useDatabase(
      read: (key) async => memory[key],
      write: (key, value) async => memory[key] = value,
    );
    appLocale.value = AppLocale.zhHans;
    AppPrefs.tapToComplete = AppPrefs.defaultTapToComplete;
    AppRadius.base = AppPrefs.defaultRadius;
    AppColors.applyThemeStyle(defaultAppThemeStyle);
    LicenseStore.instance.debugSetAccess(
      entitlement: Entitlement.licensed,
      enforced: true,
    );
    AppearanceAccess.apply();
  });

  tearDown(() {
    LicenseStore.instance.debugClearAccess();
    AppPrefs.tapToComplete = AppPrefs.defaultTapToComplete;
    AppearanceAccess.apply();
  });

  void usePhoneViewport(WidgetTester tester) {
    tester.view.physicalSize = const Size(1200, 2600);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
  }

  Widget folderHost({
    List<String> folders = const ['工作', '购物'],
    Map<String, String> icons = const <String, String>{},
    List<TaskItem> tasks = const <TaskItem>[],
  }) {
    return MaterialApp(
      theme: buildTheme(Brightness.light),
      home: _Host(
        initialFolders: folders,
        initialIcons: icons,
        tasks: tasks,
      ),
    );
  }

  /* ------------------------------------------------------------------ */
  /* ① 默认文件夹与归组                                                   */
  /* ------------------------------------------------------------------ */

  group('① 默认文件夹', () {
    test('没有 listName 的旧任务归到默认文件夹（只展示，不改数据）', () {
      const folders = ['工作', '购物'];
      expect(FolderIcons.folderForTask(null, folders), kDefaultFolderName);
      expect(FolderIcons.folderForTask('', folders), kDefaultFolderName);
      expect(FolderIcons.folderForTask('   ', folders), kDefaultFolderName);
      // 指向一个已经被删掉的文件夹：也回默认文件夹，任务不会凭空消失。
      expect(FolderIcons.folderForTask('已删文件夹', folders), kDefaultFolderName);
      expect(FolderIcons.folderForTask('工作', folders), '工作');
    });

    test('默认文件夹按名字识别出默认图标', () {
      expect(FolderIcons.recognize(kDefaultFolderName), FolderIcons.defaultId);
      expect(FolderIcons.categoryOfFolderName(kDefaultFolderName),
          FolderIcons.defaultId);
    });

    testWidgets('文件夹页里一定有默认文件夹；没 listName 的老任务显示在它下面',
        (tester) async {
      usePhoneViewport(tester);
      await tester.pumpWidget(folderHost(
        folders: const ['工作', '购物'],
        tasks: [
          _task('old', '写周报'), // listName == null
          _task('blank', '发邮件', list: ''),
          _task('gone', '旧清单里的任务', list: '已删文件夹'),
          _task('work', '开会', list: '工作'),
        ],
      ));
      await tester.pumpAndSettle();

      expect(find.text(kDefaultFolderName), findsOneWidget);
      // 默认文件夹有三个任务（null / 空 / 指向已经不存在的文件夹）。
      expect(find.text('3 项'), findsOneWidget);
      expect(find.text('1 项'), findsOneWidget);

      await tester.tap(find.byKey(const Key('folder_header_$kDefaultFolderName')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('folder_body_$kDefaultFolderName')),
          findsOneWidget);
      expect(find.text('写周报'), findsOneWidget);
      expect(find.text('发邮件'), findsOneWidget);
      expect(find.text('旧清单里的任务'), findsOneWidget);
      // 「工作」那个文件夹还收着：它的任务不在默认文件夹里。
      expect(find.text('开会'), findsNothing);
    });
  });

  /* ------------------------------------------------------------------ */
  /* ② 图标识别                                                           */
  /* ------------------------------------------------------------------ */

  group('② 图标自动识别', () {
    test('图标表覆盖生活常见类目（≥20 个，id 唯一，默认图标排最前）', () {
      expect(FolderIcons.all.length, greaterThanOrEqualTo(20));
      expect(FolderIcons.all.first.id, FolderIcons.defaultId);
      expect(
        FolderIcons.all.map((spec) => spec.id).toSet().length,
        FolderIcons.all.length,
      );
    });

    test('中文关键词：需求里列的那些都能命中', () {
      const expected = <String, String>{
        '工作': 'work',
        '公司': 'work',
        '开会': 'work',
        '学习': 'study',
        '学校': 'study',
        '购物': 'shopping',
        '超市': 'shopping',
        '运动': 'sport',
        '健身': 'sport',
        '旅行': 'travel',
        '健康': 'health',
        '医院': 'medical',
        '钱': 'finance',
        '理财': 'finance',
        '家': 'family',
        '孩子': 'family',
        '朋友': 'social',
        '电影': 'fun',
        '音乐': 'fun',
        '吃饭': 'food',
        '电脑': 'digital',
        '打扫': 'chores',
        '读书': 'reading',
        '睡觉': 'sleep',
        '宠物': 'pet',
        '礼物': 'gift',
        '车': 'transport',
        '快递': 'transport',
      };
      expected.forEach((name, id) {
        expect(FolderIcons.recognize(name), id, reason: '「$name」应该识别成 $id');
      });
    });

    test('英文关键词按整词匹配，不会误伤别的单词', () {
      expect(FolderIcons.recognize('Gym'), 'sport');
      expect(FolderIcons.recognize('weekly report'), 'work');
      expect(FolderIcons.recognize('Supermarket'), 'shopping');
      expect(FolderIcons.recognize('buy milk'), 'shopping');
      expect(FolderIcons.recognize('already done'), FolderIcons.defaultId,
          reason: 'already 里不能命中 read');
      expect(FolderIcons.recognize('scarf'), FolderIcons.defaultId,
          reason: 'scarf 里不能命中 car');
      expect(FolderIcons.recognize('shopping list'), 'shopping');
    });

    test('长关键词优先：买药是医疗，买菜是购物', () {
      expect(FolderIcons.recognize('买药'), 'medical');
      expect(FolderIcons.recognize('买菜'), 'shopping');
      expect(FolderIcons.recognize('买礼物'), 'gift');
    });

    test('认不出来就用默认文件夹图标', () {
      expect(FolderIcons.recognize(''), FolderIcons.defaultId);
      expect(FolderIcons.recognize('qwertyuiop'), FolderIcons.defaultId);
      expect(FolderIcons.recognize('随便写的名字'), FolderIcons.defaultId);
      expect(FolderIcons.resolveIcon('随便', null), FolderIcons.defaultId);
      // 手选过的图标优先，不再按名字识别。
      expect(FolderIcons.resolveIcon('超市', 'gift'), 'gift');
      // 未知 id（老数据/手改坏了）不会崩，退回默认图标。
      expect(FolderIcons.iconFor('no_such_icon'), MingCuteIcons.folderLine);
    });

    testWidgets('新建文件夹：输入「超市」实时识别出购物类图标，重选后保存并持久化',
        (tester) async {
      usePhoneViewport(tester);
      await tester.pumpWidget(folderHost(folders: const ['工作']));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('folder_new_button')));
      await tester.pumpAndSettle();
      expect(find.text('新建文件夹'), findsWidgets);

      final field = find.byKey(const Key('folder_name_field'));
      await tester.enterText(field, '超市');
      await tester.pumpAndSettle();
      // 实时识别：购物类图标（shopping）。
      expect(find.byKey(const Key('folder_icon_preview_shopping')),
          findsOneWidget);
      expect(find.byKey(const Key('folder_icon_preview_${FolderIcons.defaultId}')),
          findsNothing);

      // 用户点「换一个」重新选：选礼物类图标。
      await tester.tap(find.byKey(const Key('folder_change_icon')));
      await tester.pumpAndSettle();
      expect(find.text('选择图标'), findsOneWidget);
      await tester.tap(find.byKey(const Key('folder_icon_option_gift')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('folder_icon_preview_gift')), findsOneWidget);

      await tester.tap(find.byKey(const Key('folder_save')));
      await tester.pumpAndSettle();

      final host = tester.state<_HostState>(find.byType(_Host));
      expect(host.addedNames, ['超市']);
      expect(host.addedIcons, ['gift'], reason: '手选的图标要被持久化');
      expect(find.byKey(const Key('folder_header_超市')), findsOneWidget);
      // 文件夹卡片上画的就是手选的图标，不是自动识别出来的购物车。
      final icon = tester.widget<Icon>(find.descendant(
        of: find.byKey(const Key('folder_icon_超市')),
        matching: find.byType(Icon),
      ));
      expect(icon.icon, MingCuteIcons.giftLine);
    });

    testWidgets('图标选择器里当前生效的图标高亮', (tester) async {
      usePhoneViewport(tester);
      await tester.pumpWidget(folderHost(
        folders: const ['购物'],
        icons: const <String, String>{},
      ));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('folder_icon_购物')));
      await tester.pumpAndSettle();
      expect(find.text('选择图标'), findsOneWidget);

      // 「购物」自动识别成 shopping：那一格是高亮（描边是 ink）。
      final tile = tester.widget<Container>(find
          .descendant(
            of: find.byKey(const Key('folder_icon_option_shopping')),
            matching: find.byType(Container),
          )
          .first);
      final border = (tile.decoration! as BoxDecoration).border! as Border;
      expect(border.top.color, AppColors.ink);

      await tester.tap(find.byKey(const Key('folder_icon_option_pet')));
      await tester.pumpAndSettle();
      final host = tester.state<_HostState>(find.byType(_Host));
      expect(host.setIcons, ['pet']);
      expect(host.icons['购物'], 'pet');
    });

    testWidgets('重命名时没手改过图标：按新名字重新识别', (tester) async {
      usePhoneViewport(tester);
      await tester.pumpWidget(folderHost(
        folders: const ['购物'],
        icons: const <String, String>{},
      ));
      await tester.pumpAndSettle();

      // 打开「购物」的菜单 → 重命名。
      await tester.tap(find.byKey(const Key('folder_menu_购物')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('重命名'));
      await tester.pumpAndSettle();

      // 还没手改过图标：把名字改成「健身」，预览按新名字重新识别。
      await tester.enterText(find.byKey(const Key('folder_name_field')), '健身');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('folder_icon_preview_sport')),
          findsOneWidget);
      expect(find.byKey(const Key('folder_icon_preview_shopping')),
          findsNothing);

      await tester.tap(find.byKey(const Key('folder_save')));
      await tester.pumpAndSettle();

      final host = tester.state<_HostState>(find.byType(_Host));
      expect(host.renamedFrom, ['购物']);
      expect(host.renamedTo, ['健身']);
      expect(host.setIcons, isEmpty, reason: '没手改图标，不写手选图标');
      expect(host.icons, isEmpty, reason: '图标仍然是「按名字自动识别」');
      // 文件夹卡片上的图标也已经跟着新名字变成运动类。
      final icon = tester.widget<Icon>(find.descendant(
        of: find.byKey(const Key('folder_icon_健身')),
        matching: find.byType(Icon),
      ));
      expect(icon.icon, MingCuteIcons.fitnessLine);
    });

    testWidgets('手选过图标的文件夹改名：图标保持原样，不跟着新名字变',
        (tester) async {
      usePhoneViewport(tester);
      await tester.pumpWidget(folderHost(
        folders: const ['购物'],
        icons: const <String, String>{'购物': 'pet'},
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('folder_menu_购物')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('重命名'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('folder_name_field')), '健身');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('folder_icon_preview_pet')), findsOneWidget);
      expect(find.byKey(const Key('folder_icon_preview_sport')), findsNothing);
      await tester.tap(find.byKey(const Key('folder_save')));
      await tester.pumpAndSettle();
      final host = tester.state<_HostState>(find.byType(_Host));
      expect(host.icons['健身'], 'pet');
      expect(host.setIcons, isEmpty, reason: '没动图标就不重写');
    });

    testWidgets('同名文件夹不能建第二个，编辑器里当场提示', (tester) async {
      usePhoneViewport(tester);
      await tester.pumpWidget(folderHost(folders: const ['工作']));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('folder_new_button')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('folder_name_field')), '工作');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('folder_save')));
      await tester.pumpAndSettle();
      expect(find.text('已经有同名文件夹'), findsOneWidget);
      final host = tester.state<_HostState>(find.byType(_Host));
      expect(host.addedNames, isEmpty);
      // 弹层还开着，能改个名字再存。
      expect(find.byKey(const Key('folder_name_field')), findsOneWidget);
    });
  });

  /* ------------------------------------------------------------------ */
  /* ③ 智能推荐                                                           */
  /* ------------------------------------------------------------------ */

  group('③ 按标题推荐文件夹', () {
    test('标题含「开会」→ 推荐「工作」；含「买」→ 推荐「购物」', () {
      const folders = ['默认文件夹', '工作', '购物', '健身'];
      expect(FolderIcons.suggestFolder('下午开会', folders), '工作');
      expect(FolderIcons.suggestFolder('写周报', folders), '工作');
      expect(FolderIcons.suggestFolder('买牛奶', folders), '购物');
      expect(FolderIcons.suggestFolder('去超市', folders), '购物');
      expect(FolderIcons.suggestFolder('去健身', folders), '健身');
    });

    test('识别不出 / 没有同类文件夹：不推荐（不预选）', () {
      const folders = ['默认文件夹', '工作', '购物'];
      expect(FolderIcons.suggestFolder('随便一件事', folders), isNull);
      expect(FolderIcons.suggestFolder('', folders), isNull);
      expect(FolderIcons.suggestFolder(null, folders), isNull);
      expect(FolderIcons.suggestFolder('去健身', folders), isNull,
          reason: '有健身这个类目但用户没建「健身」文件夹，就不替他选');
      expect(FolderIcons.suggestFolder('默认', folders), isNull,
          reason: '默认文件夹本身不参与推荐');
    });
  });

  /* ------------------------------------------------------------------ */
  /* ④ 展开 / 勾选 / 动画                                                 */
  /* ------------------------------------------------------------------ */

  group('④ 展开、勾选与动画', () {
    testWidgets('点文件夹原地展开；有 AnimatedSize + 箭头旋转；里面是 TaskCard',
        (tester) async {
      usePhoneViewport(tester);
      await tester.pumpWidget(folderHost(
        folders: const ['工作'],
        tasks: [_task('t1', '开会', list: '工作')],
      ));
      await tester.pumpAndSettle();

      // 收起状态：任务卡还没建出来。
      expect(find.byType(TaskCard), findsNothing);
      expect(find.byType(AnimatedSize), findsWidgets);
      expect(find.byType(AnimatedRotation), findsWidgets);

      await tester.tap(find.byKey(const Key('folder_header_工作')));
      await tester.pump();
      // 展开动画进行中（220ms 里 100ms）：body 已经在了，但高度还在长。
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byKey(const Key('folder_body_工作')), findsOneWidget);
      final arrow = tester.widget<AnimatedRotation>(
        find.byKey(const Key('folder_arrow_工作')),
      );
      expect(arrow.turns, 0.25);

      await tester.pumpAndSettle();
      expect(find.byType(TaskCard), findsOneWidget);
      expect(find.text('开会'), findsOneWidget);

      // 再点一下收起。
      await tester.tap(find.byKey(const Key('folder_header_工作')));
      await tester.pumpAndSettle();
      expect(find.byType(TaskCard), findsNothing);
    });

    testWidgets('展开后可以勾选任务：复用 TaskCard 的 onComplete', (tester) async {
      usePhoneViewport(tester);
      AppPrefs.tapToComplete = true;
      AppearanceAccess.apply();
      await tester.pumpWidget(folderHost(
        folders: const ['工作'],
        tasks: [_task('t1', '开会', list: '工作')],
      ));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('folder_header_工作')));
      await tester.pumpAndSettle();
      expect(find.byType(TaskCard), findsOneWidget);

      await tester.tap(find.byType(TaskCard));
      await tester.pumpAndSettle();

      final host = tester.state<_HostState>(find.byType(_Host));
      expect(host.completed, ['t1'], reason: '勾选走的是文件夹页传进来的 onComplete');
    });

    testWidgets('文件夹里点「添加」会带上这个文件夹', (tester) async {
      usePhoneViewport(tester);
      await tester.pumpWidget(folderHost(
        folders: const ['工作'],
        tasks: [_task('t1', '开会', list: '工作')],
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('folder_header_工作')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('folder_add_task_工作')));
      await tester.pumpAndSettle();
      final host = tester.state<_HostState>(find.byType(_Host));
      expect(host.addedTaskTo, ['工作']);
    });

    testWidgets('删除文件夹：先问一句，确认后收起动画播完才真的删', (tester) async {
      usePhoneViewport(tester);
      await tester.pumpWidget(folderHost(
        folders: const ['工作', '购物'],
        tasks: [_task('t1', '开会', list: '工作')],
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('folder_header_工作')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('folder_menu_工作')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除文件夹'));
      await tester.pumpAndSettle();
      expect(find.textContaining('里面的任务会显示在默认文件夹'), findsOneWidget);

      await tester.tap(find.text('删除'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      // 动画还没播完：还没真删。
      var host = tester.state<_HostState>(find.byType(_Host));
      expect(host.deleted, isEmpty);

      await tester.pumpAndSettle(const Duration(milliseconds: 300));
      host = tester.state<_HostState>(find.byType(_Host));
      expect(host.deleted, ['工作']);
      expect(find.byKey(const Key('folder_header_工作')), findsNothing);
    });

    testWidgets('默认文件夹不给删也不给改名（没有菜单）；图标可以换', (tester) async {
      usePhoneViewport(tester);
      await tester.pumpWidget(folderHost(folders: const ['工作']));
      await tester.pumpAndSettle();
      expect(
          find.byKey(const Key('folder_menu_$kDefaultFolderName')), findsNothing);
      expect(find.byKey(const Key('folder_menu_工作')), findsOneWidget);
      // 默认文件夹的图标仍可点开选择器。
      expect(find.byKey(const Key('folder_icon_$kDefaultFolderName')),
          findsOneWidget);
    });
  });
}
