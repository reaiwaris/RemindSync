import 'dart:convert';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../crdt/hlc.dart';
import '../model/folders.dart';
import '../model/task.dart';
import '../model/trash.dart';
import '../sync/sync_store.dart';
import 'database_factory.dart';
import 'first_run.dart';

/// 任务的本地持久化（SQLite）。
///
/// 表结构和 [TaskItem] 一一对应，字段含义与 `lib/model/task.dart` 保持一致，
/// 这样以后接 WebDAV 同步时可以直接把一行映射回模型，不需要再翻译一次：
///
/// | 列 | 含义 |
/// | --- | --- |
/// | `id` | 任务 id，主键 |
/// | `title` | 标题 |
/// | `list_name` | 清单名，可空 |
/// | `due_at` | 截止时间，毫秒时间戳，可空 |
/// | `all_day` | 是否全天，0/1 |
/// | `due_end` | 结束时间，毫秒时间戳，可空 |
/// | `priority` | 0..3，对应 [Priority.none] 到 [Priority.high] |
/// | `done` | 是否完成，0/1 |
/// | `reminder_count` | 提醒次数 |
/// | `tags` | 标签，JSON 数组字符串 |
/// | `repeat` | 重复规则，0..4，对应 [RepeatRule] |
///
/// 另有 `lists` 表（`name` 主键 + `position`）：清单是独立的数据，任务只用名字引用它。
///
/// 单例风格：整个应用只开一个数据库连接，[open] 可以安全地并发调用。
/// 第一次建库时会写入 [demoTasks]，之后即使用户把任务删空也不会再次灌入。
class TaskStore implements SyncStore, FirstRunSeedStore {
  TaskStore._(this._db);

  /// 数据库文件名。
  static const String databaseName = 'remindsync.db';

  /// 表名。
  static const String tableName = 'tasks';

  /// 清单表：只有名字和排序。任务通过 `list_name` 引用它，所以改名要连带改任务，
  /// 删除只把任务移出清单而不是删任务。
  static const String listsTable = 'lists';

  /// 同步层里的文档表：任务在网盘上的样子。
  ///
  /// 任务表存的是「界面看到的样子」，这张表存的是「同步用的原样」：每个字段的值，
  /// 以及写下这个值的时间戳。两台设备合并时靠时间戳决定谁赢，所以它必须留着，
  /// 不能每次都从任务行重新推一遍——那样会把别的设备写的字段抹掉。
  static const String syncDocsTable = 'sync_docs';

  /// 同步层的小状态：一堆「键 → 值」，放已经用过的操作 id 之类的东西。
  static const String syncStateTable = 'sync_state';

  /// 应用本地偏好。放数据库而不是 shared_preferences，是因为后者的原生插件
  /// 在这个 ROM 上会抛 NoSuchMethodError（见「关于 → 本地偏好」那行），
  /// 而数据库一直是好的。
  static const String appMetaTable = 'app_meta';

  /// 当前 schema 版本。
  ///
  /// 2：任务增加 `repeat` 列，并引入 `lists` 表。升级在 [onUpgrade] 里做增量，
  /// 不重建库，用户已有的任务数据不受影响。
  ///
  /// 3：任务增加 `notes`（备注）与 `reminder_offsets`（提醒提前的分钟数，JSON
  /// 数组）。这两项以前只能在界面上填，存下去就丢了。
  ///
  /// 4：任务增加 `strong_reminder`（强提醒：到点弹全屏）与 `completed_at`（完成
  /// 时间）。「近期」那一栏按完成时间筛最近三天的任务。
  ///
  /// 5：新增 `sync_docs` 表：任务在同步层里的原样文档（字段值 + 时间戳）。
  ///
  /// 9：任务删除改成软删除（`deleted_at`），进「最近删除」。
  ///
  /// 10：清单也支持软删除（`lists.deleted_at`），进「最近删除」。
  ///
  /// 11：清单（界面上的「文件夹」）增加 `icon` 列。只存**用户手动挑过**的
  /// 图标 id；空表示按文件夹名自动识别。同步格式不动（任务文档里的
  /// `listName`、清单文档里的 `name` 原样不变），所以升级不会影响同步。
  static const int schemaVersion = 11;

  static const String _createTableSql = '''
CREATE TABLE $tableName (
  id TEXT PRIMARY KEY,
  title TEXT NOT NULL,
  list_name TEXT,
  due_at INTEGER,
  all_day INTEGER NOT NULL DEFAULT 0,
  due_end INTEGER,
  priority INTEGER NOT NULL DEFAULT 0,
  done INTEGER NOT NULL DEFAULT 0,
  reminder_count INTEGER NOT NULL DEFAULT 0,
  reminder_offsets TEXT NOT NULL DEFAULT '[]',
  skipped_days TEXT NOT NULL DEFAULT '[]',
  completed_days TEXT NOT NULL DEFAULT '[]',
  tags TEXT NOT NULL DEFAULT '[]',
  repeat INTEGER NOT NULL DEFAULT 0,
  notes TEXT,
  strong_reminder INTEGER NOT NULL DEFAULT 0,
  completed_at INTEGER,
  created_at INTEGER,
  deleted_at INTEGER
)
''';

  static const String _createListsSql = '''
CREATE TABLE $listsTable (
  name TEXT PRIMARY KEY,
  position INTEGER NOT NULL DEFAULT 0,
  deleted_at INTEGER,
  icon TEXT
)
''';

  static const String _createSyncDocsSql = '''
CREATE TABLE $syncDocsTable (
  doc_id TEXT PRIMARY KEY,
  doc_values TEXT NOT NULL,
  clocks TEXT NOT NULL
)
''';

  static const String _createSyncStateSql = '''
CREATE TABLE $syncStateTable (
  key TEXT PRIMARY KEY,
  value TEXT NOT NULL
)
''';

  static const String _createAppMetaSql = '''
CREATE TABLE $appMetaTable (
  key TEXT PRIMARY KEY,
  value TEXT NOT NULL
)
''';

  /// 新库预置的四个清单，和设计稿一致。
  static const List<String> defaultLists = ['收件箱', '工作', '个人', '订阅'];

  static TaskStore? _instance;
  static Future<TaskStore>? _opening;

  final Database _db;

  /// 打开（第一次调用时创建）数据库并返回单例。
  ///
  /// 多个页面同时调用时只会真正打开一次；如果打开失败，下一次调用会重试。
  static Future<TaskStore> open() async {
    final cached = _instance;
    if (cached != null) {
      return cached;
    }

    final opening = _opening;
    if (opening != null) {
      return opening;
    }

    final future = _open();
    _opening = future;
    try {
      final store = await future;
      _instance = store;
      return store;
    } finally {
      _opening = null;
    }
  }

  static Future<TaskStore> _open() async {
    // Web 上要先换成 SQLite WASM + IndexedDB 的工厂，再取路径、开库。
    await configureDatabaseFactory();
    final path = p.join(await getDatabasesPath(), databaseName);
    final db = await openDatabase(
      path,
      version: schemaVersion,
      onCreate: (db, version) async {
        await db.execute(_createTableSql);
        await db.execute(_createListsSql);
        await db.execute(_createSyncDocsSql);
        await db.execute(_createSyncStateSql);
        await db.execute(_createAppMetaSql);
        // 交付版本不预置任何东西：没有示例任务，也没有默认清单。
        // 用户第一次打开就是一张白纸，不会被别人的「收件箱 / 工作 / 个人 / 订阅」占位。
      },
      onUpgrade: (db, from, to) async {
        if (from < 6) {
          // 5 -> 6：新增应用偏好表（主题、圆角）。
          await db.execute(_createAppMetaSql);
        }
        if (from < 8) {
          // 7 -> 8：重复任务「这一天完成了」需要按天记录，不能整条标记完成。
          await db.execute(
            'ALTER TABLE $tableName ADD COLUMN completed_days TEXT NOT NULL DEFAULT \'[]\'',
          );
        }
        if (from < 7) {
          // 6 -> 7：重复任务「只删这一天」需要记录被跳过的日期。
          await db.execute(
            'ALTER TABLE $tableName ADD COLUMN skipped_days TEXT NOT NULL DEFAULT \'[]\'',
          );
        }
        if (from < 2) {
          // 1 -> 2：补 repeat 列和清单表。已有任务默认「不重复」，清单则从任务里
          // 出现过的名字补齐，这样升级后原来的分组不会丢。
          await db.execute(
            'ALTER TABLE $tableName ADD COLUMN repeat INTEGER NOT NULL DEFAULT 0',
          );
          await db.execute(_createListsSql);
          await _seedLists(db);
          final rows = await db.query(tableName, columns: ['list_name'], distinct: true);
          for (final row in rows) {
            final name = row['list_name'] as String?;
            if (name != null && name.trim().isNotEmpty) {
              await db.insert(
                listsTable,
                {'name': name, 'position': 100},
                conflictAlgorithm: ConflictAlgorithm.ignore,
              );
            }
          }
        }
        if (from < 3) {
          // 2 -> 3：补备注与提醒提前量。旧任务没有提醒设置，按「准点」处理。
          await db.execute(
            'ALTER TABLE $tableName ADD COLUMN reminder_offsets TEXT NOT NULL DEFAULT \'[]\'',
          );
          await db.execute('ALTER TABLE $tableName ADD COLUMN notes TEXT');
        }
        if (from < 4) {
          // 3 -> 4：补强提醒、完成时间与创建时间。旧任务没有完成时间，「近期」里
          // 就不出现；创建时间按截止时间补一个近似值，统计里至少有东西可画。
          await db.execute(
            'ALTER TABLE $tableName ADD COLUMN strong_reminder INTEGER NOT NULL DEFAULT 0',
          );
          await db.execute('ALTER TABLE $tableName ADD COLUMN completed_at INTEGER');
          await db.execute('ALTER TABLE $tableName ADD COLUMN created_at INTEGER');
          await db.execute(
            'UPDATE $tableName SET created_at = due_at WHERE due_at IS NOT NULL',
          );
        }
        if (from < 5) {
          // 4 -> 5：加同步文档表。老任务还没有文档，第一次同步时按任务行生成一份。
          await db.execute(_createSyncDocsSql);
          await db.execute(_createSyncStateSql);
        }
        if (from < 9) {
          // 8 -> 9：删除改成软删除（进「最近删除」）。老库补一列。
          await db.execute('ALTER TABLE $tableName ADD COLUMN deleted_at INTEGER');
        }
        if (from >= 2 && from < 10) {
          // 9 -> 10：清单也进「最近删除」。更老的库在 <2 那一步已经用新表结构
          // 建过 lists 表（带 deleted_at），不能重复 ADD COLUMN。
          await db.execute('ALTER TABLE $listsTable ADD COLUMN deleted_at INTEGER');
        }
        if (from < 11) {
          // 10 -> 11：文件夹图标（只存用户手动挑的那一个；空 = 按名字识别）。
          // 更老的库在 <2 那一步已经用带 icon 的新表结构建过 lists 表，
          // 这里也要跳过，否则 ADD COLUMN 会报重复列。
          // 注意：from < 2 时上面刚刚用新结构建过表并把 from 当作旧版本处理，
          // 所以只有 from >= 2 才需要补列。
          if (from >= 2) {
            await db.execute('ALTER TABLE $listsTable ADD COLUMN icon TEXT');
          }
        }
      },
    );
    return TaskStore._(db);
  }

  /// 打开一个只存在于内存里的库。
  ///
  /// 文件库打不开时的退路：文件可能损坏，也可能没有权限打开。这时候空着也
  /// 比整个应用开不了机强——内存库里的数据这次会话结束就没了，但网盘上的数据
  /// 还能拉回来。
  ///
  /// 用的是内存库这件事要告诉用户：界面上的空清单不是用户自己清掉的。
  static Future<TaskStore> openInMemory() async {
    // 退路也要用同一套工厂：Web 上没有原生 SQLite，不先换工厂连内存库都打不开。
    await configureDatabaseFactory();
    final db = await openDatabase(
      inMemoryDatabasePath,
      version: schemaVersion,
      onCreate: (db, version) async {
        await db.execute(_createTableSql);
        await db.execute(_createListsSql);
        await db.execute(_createSyncDocsSql);
        await db.execute(_createSyncStateSql);
        await db.execute(_createAppMetaSql);
      },
    );
    _ephemeral = true;
    return TaskStore._(db);
  }

  /// 这次的库是不是只在内存里。
  ///
  /// 是的话说明文件库没能打开，界面上的空清单不是用户自己清的。
  static bool get isEphemeral => _ephemeral;
  static bool _ephemeral = false;

  static Future<void> _seedLists(DatabaseExecutor db) async {
    for (var index = 0; index < defaultLists.length; index++) {
      await db.insert(
        listsTable,
        {'name': defaultLists[index], 'position': index},
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
    }
  }

  /// 首次安装的引导：一个「上手」清单 + 一条两小时后到期的任务。
  ///
  /// 具体规则（只建一次、删了不重建、跨天 +2 小时）在
  /// `lib/data/first_run.dart` 里；这里只负责把它落到库里。
  Future<void> ensureFirstRunGuide({DateTime? now}) async {
    try {
      await seedFirstRunGuide(this, now: now);
    } catch (error) {
      // 引导建不出来不该挡住启动：本地待办本身仍然可用。
      debugPrint('first-run guide failed: $error');
    }
  }

  /// 全部清单，按用户排序返回。
  @override
  Future<List<String>> loadLists() async {
    final rows = await _db.query(
      listsTable,
      where: 'deleted_at IS NULL',
      orderBy: 'position ASC, name ASC',
    );
    return rows
        .map((row) => row['name'] as String? ?? '')
        .where((name) => name.isNotEmpty)
        .toList(growable: false);
  }

  /// 确保「默认文件夹」存在。
  ///
  /// 启动时和第一次打开文件夹页时各调一次：全新安装的库一开始是空的，
  /// 没有这一行的话界面上虽然仍能靠展示规则兜住（见
  /// [FolderIcons.folderForTask]），但用户新建的任务就没地方落。
  ///
  /// 返回 true 表示这次真的补了/恢复了这一行（调用方需要重新读一次清单）。
  /// 如果它被人删进了「最近删除」，这里把它恢复回来——默认文件夹不允许被删。
  Future<bool> ensureDefaultFolder() async {
    final rows = await _db.query(
      listsTable,
      columns: ['name', 'deleted_at'],
      where: 'name = ?',
      whereArgs: <Object?>[kDefaultFolderName],
      limit: 1,
    );
    if (rows.isNotEmpty) {
      final deleted = rows.first['deleted_at'];
      if (deleted == null) return false;
      await _db.update(
        listsTable,
        {'deleted_at': null},
        where: 'name = ?',
        whereArgs: <Object?>[kDefaultFolderName],
      );
      return true;
    }
    // 排在最前面：position 取当前最小值再减一，用户自己的排序不受影响。
    final minRows = await _db.rawQuery('SELECT MIN(position) AS p FROM $listsTable');
    final min = minRows.first['p'] as int?;
    await _db.insert(
      listsTable,
      {'name': kDefaultFolderName, 'position': (min ?? 1) - 1},
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
    return true;
  }

  /// 文件夹（清单）手动挑过的图标：名字 → 图标 id。
  ///
  /// 只返回 `icon` 非空的行（空 = 按名字自动识别，不需要存储）。图标只存在
  /// 本机，不参与同步——同步格式保持「清单只有名字」。
  Future<Map<String, String>> loadListIcons() async {
    final rows = await _db.query(
      listsTable,
      columns: ['name', 'icon'],
      where: 'deleted_at IS NULL',
    );
    return {
      for (final row in rows)
        if ((row['icon'] as String? ?? '').trim().isNotEmpty &&
            (row['name'] as String? ?? '').isNotEmpty)
          row['name'] as String: (row['icon'] as String).trim(),
    };
  }

  /// 设置文件夹图标。传 null / 空串表示清掉手选图标、回到按名字自动识别。
  Future<void> setListIcon(String name, String? iconId) async {
    final trimmed = (iconId ?? '').trim();
    await _db.update(
      listsTable,
      {'icon': trimmed.isEmpty ? null : trimmed},
      where: 'name = ?',
      whereArgs: <Object?>[name],
    );
  }

  /// 新建清单。名字重复或为空时不做任何事（并返回 false，方便界面提示）。
  @override
  Future<bool> addList(String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return false;
    final existing = await _db.query(
      listsTable,
      where: 'name = ?',
      whereArgs: <Object?>[trimmed],
      limit: 1,
    );
    if (existing.isNotEmpty) return false;
    final rows = await _db.rawQuery('SELECT MAX(position) AS p FROM $listsTable');
    final next = (rows.first['p'] as int? ?? -1) + 1;
    await _db.insert(listsTable, {'name': trimmed, 'position': next});
    return true;
  }

  /// 改名，并把引用它的任务一起搬过去，否则任务会掉进「无清单」。
  ///
  /// 默认文件夹不给改名：任务上没有 `listName` 的老数据都靠这个名字兜底，
  /// 改了名它们就没有去处了。界面里默认文件夹也不给改名入口。
  Future<void> renameList(String from, String to) async {
    final trimmed = to.trim();
    if (trimmed.isEmpty || trimmed == from) return;
    if (from == kDefaultFolderName) return;
    await _db.transaction((txn) async {
      await txn.update(
        listsTable,
        {'name': trimmed},
        where: 'name = ?',
        whereArgs: <Object?>[from],
      );
      await txn.update(
        tableName,
        {'list_name': trimmed},
        where: 'list_name = ?',
        whereArgs: <Object?>[from],
      );
    });
  }

  /// 删除清单（软删除，进「最近删除」）。
  ///
  /// 只按**名字**标记 `lists` 表里这一行——表的主键就是名字，不会波及别的清单。
  /// 任务不会被删，也不会被改名：保留 `list_name` 引用，恢复清单之后原来的
  /// 归属自动回来。一天后由 [purgeTrash] 真正清掉，那时才把任务的引用摘掉。
  @override
  Future<void> deleteList(String name) async {
    // 默认文件夹永远留着：没有清单名的任务都显示在它下面。
    if (name == kDefaultFolderName) return;
    await _db.update(
      listsTable,
      {'deleted_at': DateTime.now().millisecondsSinceEpoch},
      where: 'name = ?',
      whereArgs: <Object?>[name],
    );
  }

  /// 「最近删除」里还没过期的清单，最近删的在前。
  Future<List<TrashList>> loadTrashLists(
      {Duration keep = const Duration(days: 1)}) async {
    final cutoff = DateTime.now().subtract(keep).millisecondsSinceEpoch;
    final rows = await _db.query(
      listsTable,
      where: 'deleted_at IS NOT NULL AND deleted_at >= ?',
      whereArgs: <Object?>[cutoff],
      orderBy: 'deleted_at DESC',
    );
    return [
      for (final row in rows)
        if ((row['name'] as String? ?? '').isNotEmpty)
          TrashList(
            name: row['name'] as String,
            deletedAt: DateTime.fromMillisecondsSinceEpoch(
              (row['deleted_at'] as num?)?.toInt() ?? 0,
            ),
          ),
    ];
  }

  /// 从「最近删除」恢复一张清单。任务上保留的 `list_name` 会让归属自动回来。
  Future<void> restoreList(String name) async {
    await _db.update(
      listsTable,
      {'deleted_at': null},
      where: 'name = ?',
      whereArgs: <Object?>[name],
    );
  }

  /// 读取全部任务，按「未完成在前、有截止时间的在前」排序。
  @override
  Future<List<TaskItem>> loadAll({bool includeDeleted = false}) async {
    final rows = await _db.query(
      tableName,
      where: includeDeleted ? null : 'deleted_at IS NULL',
      orderBy: 'done ASC, due_at IS NULL ASC, due_at ASC, title ASC',
    );
    return rows.map(fromMap).toList(growable: false);
  }

  /// 「最近删除」里还没过期的那几条，最近删的在前。
  Future<List<TaskItem>> loadTrash({Duration keep = const Duration(days: 1)}) async {
    final cutoff = DateTime.now().subtract(keep).millisecondsSinceEpoch;
    final rows = await _db.query(
      tableName,
      where: 'deleted_at IS NOT NULL AND deleted_at >= ?',
      whereArgs: <Object?>[cutoff],
      orderBy: 'deleted_at DESC',
    );
    return rows.map(fromMap).toList(growable: false);
  }

  /// 真正删掉「最近删除」里过期的那些。
  Future<int> purgeTrash({Duration keep = const Duration(days: 1)}) async {
    final cutoff = DateTime.now().subtract(keep).millisecondsSinceEpoch;
    final gone = await _db.delete(
      tableName,
      where: 'deleted_at IS NOT NULL AND deleted_at < ?',
      whereArgs: <Object?>[cutoff],
    );
    // 同步层的文档也一起清掉，否则下次同步会把它们再拉回来。
    await _db.delete(
      syncDocsTable,
      where: 'doc_id IN (SELECT id FROM $tableName WHERE deleted_at IS NOT NULL)',
    );
    // 过期的清单：先把任务上的引用摘掉（清单都没了，别再留一个幽灵名字），
    // 再删清单行。一天之内恢复的清单走 [restoreList]，引用一直保留着。
    await _db.rawUpdate(
      'UPDATE $tableName SET list_name = NULL '
      'WHERE list_name IN (SELECT name FROM $listsTable '
      'WHERE deleted_at IS NOT NULL AND deleted_at < ?)',
      <Object?>[cutoff],
    );
    final goneLists = await _db.delete(
      listsTable,
      where: 'deleted_at IS NOT NULL AND deleted_at < ?',
      whereArgs: <Object?>[cutoff],
    );
    return gone + goneLists;
  }

  /// 插入或整行更新一条任务（按主键 `id` 覆盖）。
  @override
  Future<void> upsert(TaskItem task) async {
    await _db.insert(
      tableName,
      toMap(task),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// 按 id 删除任务。
  @override
  Future<void> delete(String id) async {
    await _db.delete(
      tableName,
      where: 'id = ?',
      whereArgs: <Object?>[id],
    );
  }

  /// 把一条任务移进「最近删除」：**只按主键 id** 更新这一行。
  ///
  /// 不用 `upsert(task)`：那样会把整行覆盖回去，如果任务恰好在这期间被同步
  /// 改过，旧值会把新值盖掉；而且调用方只要传错一条副本，就可能写到别的行。
  /// 删除必须只认 id，这是数据安全的底线。
  Future<void> moveToTrash(String id, {DateTime? at}) async {
    await _db.update(
      tableName,
      {'deleted_at': (at ?? DateTime.now()).millisecondsSinceEpoch},
      where: 'id = ?',
      whereArgs: <Object?>[id],
    );
  }

  /// 从「最近删除」恢复一条任务（按 id 清掉删除时间）。
  Future<void> restoreTask(String id) async {
    await _db.update(
      tableName,
      {'deleted_at': null},
      where: 'id = ?',
      whereArgs: <Object?>[id],
    );
  }

  /// 读一条同步文档：字段值和每个字段的时间戳。
  ///
  /// 没有这条文档，说明这个任务还没参与过同步。
  ///
  /// 字段值那一列叫 `doc_values` 而不是 `values`：`values` 是 SQLite 的关键字
  /// （`INSERT ... VALUES` 那个），拿来当列名的话建表就会报语法错误——整个
  /// 库都开不了，应用会卡在启动页上。
  @override
  Future<SyncDocument?> loadDocument(String docId) async {
    final rows = await _db.query(
      syncDocsTable,
      where: 'doc_id = ?',
      whereArgs: <Object?>[docId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    Object? values;
    Object? clocks;
    try {
      values = jsonDecode(rows.first['doc_values'] as String? ?? '{}');
      clocks = jsonDecode(rows.first['clocks'] as String? ?? '{}');
    } on FormatException {
      return null;
    }
    return SyncDocument(
      values: values is Map
          ? Map<String, Object?>.from(values)
          : <String, Object?>{},
      clocks: <String, Hlc>{
        if (clocks is Map)
          for (final entry in clocks.entries)
            if (hlcFromJson(entry.value) != null)
              entry.key: hlcFromJson(entry.value)!,
      },
    );
  }

  /// 写下一条同步文档。
  @override
  Future<void> saveDocument(String docId, SyncDocument document) async {   await _db.insert(
      syncDocsTable,
      {
        'doc_id': docId,
        'doc_values': jsonEncode(document.values),
        'clocks': jsonEncode({
          for (final entry in document.clocks.entries)
            entry.key: hlcToJson(entry.value),
        }),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// 忘掉一条同步文档（任务被删掉的时候）。
  @override
  Future<void> deleteDocument(String docId) async {
    await _db.delete(
      syncDocsTable,
      where: 'doc_id = ?',
      whereArgs: <Object?>[docId],
    );
  }

  /// 本机知道的全部文档 id。
  @override
  Future<List<String>> loadDocumentIds() async {
    final rows = await _db.query(syncDocsTable, columns: ['doc_id']);
    return rows
        .map((row) => row['doc_id'] as String? ?? '')
        .where((id) => id.isNotEmpty)
        .toList(growable: false);
  }

  /// 忘掉「这些字段已经同步过了」这件事，任务本身一条都不动。
  ///
  /// 换了同步目录（例如手机终于找到了电脑端那个 `/dav/...` 目录）之后，本机
  /// 记着的「已推送」「已应用」都不再成立：那些操作推到了别的目录里，新目录
  /// 里一条都没有，可两边都显示「已同步」。清掉之后下一轮会把本地任务整份
  /// 重新发一遍，远端按字段时间戳合并——是合并，不是覆盖。
  /// 读一条本地偏好（主题、圆角这类）。
  @override
  Future<String?> getMetaString(String key) async {
    final rows = await _db.query(
      appMetaTable,
      where: 'key = ?',
      whereArgs: [key],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return rows.first['value'] as String?;
  }

  /// 写一条本地偏好。
  @override
  Future<void> setMetaString(String key, String value) async {
    await _db.insert(
      appMetaTable,
      {'key': key, 'value': value},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  @override
  Future<void> resetSyncState() async {
    await _db.delete(syncDocsTable);
    await _db.delete(syncStateTable);
  }

  /// 同步层的小状态：已经用过哪些操作、清单长什么样。
  @override
  Future<String?> readState(String key) async {
    final rows = await _db.query(
      syncStateTable,
      where: 'key = ?',
      whereArgs: <Object?>[key],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return rows.first['value'] as String?;
  }

  /// 写下一条同步状态。
  @override
  Future<void> writeState(String key, String value) async {
    await _db.insert(
      syncStateTable,
      {'key': key, 'value': value},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// 用给定列表整体替换库里的任务，在一个事务里完成。
  Future<void> replaceAll(List<TaskItem> tasks) async {
    await _db.transaction((txn) async {
      await txn.delete(tableName);
      await _insertAll(txn, tasks);
    });
  }

  static Future<void> _insertAll(
    DatabaseExecutor db,
    List<TaskItem> tasks,
  ) async {
    if (tasks.isEmpty) {
      return;
    }
    final batch = db.batch();
    for (final task in tasks) {
      batch.insert(
        tableName,
        toMap(task),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await batch.commit(noResult: true);
  }

  /// [TaskItem] -> SQLite 行。
  static Map<String, Object?> toMap(TaskItem task) {
    return <String, Object?>{
      'id': task.id,
      'title': task.title,
      'list_name': task.listName,
      'due_at': task.dueAt?.millisecondsSinceEpoch,
      'all_day': task.isAllDay ? 1 : 0,
      'due_end': task.dueEnd?.millisecondsSinceEpoch,
      'priority': task.priority.index,
      'done': task.done ? 1 : 0,
      'reminder_count': task.reminderCount,
      'reminder_offsets': jsonEncode(task.reminderOffsets),
      'skipped_days': jsonEncode(task.skippedDays),
      'completed_days': jsonEncode(task.completedDays),
      'tags': jsonEncode(task.tags),
      'repeat': task.repeat.index,
      'notes': task.notes,
      'strong_reminder': task.strongReminder ? 1 : 0,
      'completed_at': task.completedAt?.millisecondsSinceEpoch,
      'created_at': task.createdAt?.millisecondsSinceEpoch,
      'deleted_at': task.deletedAt?.millisecondsSinceEpoch,
    };
  }

  /// SQLite 行 -> [TaskItem]。
  ///
  /// 对脏数据尽量宽松：缺失的列用模型默认值，未知的 priority / tags 不会抛异常。
  static TaskItem fromMap(Map<String, Object?> row) {
    return TaskItem(
      id: row['id'] as String? ?? '',
      title: row['title'] as String? ?? '',
      listName: row['list_name'] as String?,
      dueAt: _readDate(row['due_at']),
      isAllDay: _readBool(row['all_day']),
      dueEnd: _readDate(row['due_end']),
      priority: _readPriority(row['priority']),
      done: _readBool(row['done']),
      reminderCount: _readInt(row['reminder_count']),
      reminderOffsets: _readOffsets(row['reminder_offsets']),
      // 重复任务「只删这一天」的记录。
      skippedDays: _readSkipped(row['skipped_days']),
      completedDays: _readSkipped(row['completed_days']),
      tags: _readTags(row['tags']),
      repeat: _readRepeat(row['repeat']),
      notes: row['notes'] as String?,
      strongReminder: _readBool(row['strong_reminder']),
      completedAt: _readDate(row['completed_at']),
      createdAt: _readDate(row['created_at']),
      deletedAt: _readDate(row['deleted_at']),
    );
  }

  static DateTime? _readDate(Object? value) {
    if (value is num) {
      return DateTime.fromMillisecondsSinceEpoch(value.toInt());
    }
    return null;
  }

  static bool _readBool(Object? value) => value is int && value != 0;

  static int _readInt(Object? value) => value is int ? value : 0;

  static Priority _readPriority(Object? value) {
    final index = _readInt(value);
    if (index <= 0) {
      return Priority.none;
    }
    if (index >= Priority.values.length) {
      return Priority.high;
    }
    return Priority.values[index];
  }

  static RepeatRule _readRepeat(Object? value) {
    final index = _readInt(value);
    if (index <= 0 || index >= RepeatRule.values.length) {
      return RepeatRule.none;
    }
    return RepeatRule.values[index];
  }

  /// 提醒的提前量（分钟）。存成 JSON 数组，脏数据按「准点」处理。

  /// 读取「被跳过的日期」列表。
  static List<String> _readSkipped(Object? raw) {
    if (raw is! String || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return [for (final item in decoded) if (item is String) item];
      }
    } catch (_) {
      // 坏数据当作没跳过。
    }
    return const [];
  }

  static List<int> _readOffsets(Object? value) {
    if (value is! String || value.isEmpty) {
      return const <int>[];
    }
    try {
      final decoded = jsonDecode(value);
      if (decoded is List) {
        return decoded.whereType<num>().map((n) => n.toInt()).toList(growable: false);
      }
    } on FormatException {
      // 兼容旧版本可能写入的逗号分隔文本。
    }
    return value
        .split(',')
        .map((part) => int.tryParse(part.trim()))
        .whereType<int>()
        .toList(growable: false);
  }

  static List<String> _readTags(Object? value) {    if (value is! String || value.isEmpty) {
      return const <String>[];
    }
    try {
      final decoded = jsonDecode(value);
      if (decoded is List) {
        return decoded.whereType<String>().toList(growable: false);
      }
    } on FormatException {
      // 兼容旧版本可能写入的逗号分隔文本。
    }
    return value
        .split(',')
        .map((tag) => tag.trim())
        .where((tag) => tag.isNotEmpty)
        .toList(growable: false);
  }
}
