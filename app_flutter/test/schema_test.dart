import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// SQLite 里不能直接拿来当列名的关键字。
///
/// 名单是逐个试出来的：把这些词直接写进 `CREATE TABLE t (词 INTEGER)`，SQLite
/// 会报语法错误；加引号写成 `"词"` 倒是可以，但那样每次查询都得记得加引号，
/// 漏一处就报错。
///
/// `values` 就在这个名单里——它是 `INSERT ... VALUES` 那个 VALUES。拿它当列名
/// 的话，`sync_docs` 这张表根本建不出来，整个库都开不了，应用会卡在启动页
/// 上、报一句 `near "values": syntax error`。这个坑踩过一次，所以钉一个测试
/// 在这里：以后新加的列撞上名单，当场就红。
const List<String> reservedColumnNames = [
  'add', 'all', 'alter', 'and', 'as', 'autoincrement', 'between', 'case',
  'check', 'collate', 'commit', 'constraint', 'create', 'default', 'deferrable',
  'delete', 'distinct', 'drop', 'else', 'escape', 'except', 'exists', 'foreign',
  'from', 'group', 'having', 'in', 'index', 'insert', 'intersect', 'into', 'is',
  'isnull', 'join', 'limit', 'not', 'nothing', 'notnull', 'null', 'on', 'or',
  'order', 'primary', 'references', 'returning', 'select', 'set', 'table',
  'then', 'to', 'transaction', 'union', 'unique', 'update', 'using', 'values',
  'when', 'where',
];

void main() {
  String readStore() => File('lib/data/task_store.dart').readAsStringSync();

  /// 建表语句和升级语句里用到的每一个列名。
  List<String> columnNamesIn(String source) {
    final names = <String>[];

    // CREATE TABLE 的列定义，每行一个。
    // 表名在源码里是 `$tableName` 这样的占位符，所以名字部分要允许 `$`；
    // 列定义里没有括号，所以到第一个 `)` 为止就是整张表。
    final creates = RegExp(r'CREATE TABLE [$\w]+ \(([^)]*)\)')
        .allMatches(source)
        .map((match) => match.group(1)!);
    for (final body in creates) {
      for (final line in body.split('\n')) {
        final cleaned = line.trim().replaceAll(',', '').trim();
        if (cleaned.isEmpty) continue;
        final name = cleaned.split(RegExp(r'\s')).first;
        if (name.isNotEmpty) names.add(name);
      }
    }

    // 升级时补的列。
    for (final match in RegExp(r'ADD COLUMN (\w+)').allMatches(source)) {
      names.add(match.group(1)!);
    }

    return names;
  }

  test('no column is named after a SQLite keyword', () {
    final names = columnNamesIn(readStore());
    expect(names, isNotEmpty, reason: '表结构应该还在');
    for (final name in names) {
      expect(
        reservedColumnNames.contains(name.toLowerCase()),
        isFalse,
        reason: '列名 "$name" 是 SQLite 的关键字，不能直接用：'
            '建表会报语法错误，整个库都开不了',
      );
    }
  });

  test('the sync document table keeps its fields under safe names', () {
    final source = readStore();
    // 这张表装的是同步用的字段值和时间戳。
    expect(source.contains('doc_values'), isTrue,
        reason: '字段值那一列要叫 doc_values：values 是 SQLite 的关键字');
    expect(source.contains('clocks'), isTrue);
    expect(source.contains('doc_id'), isTrue);
  });
}
