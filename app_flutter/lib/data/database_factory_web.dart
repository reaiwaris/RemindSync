import 'package:sqflite/sqflite.dart' as sqflite;
import 'package:sqflite_common_ffi_web/sqflite_ffi_web.dart';

/// Web：把全局工厂换成「SQLite WASM + IndexedDB」这一套。
///
/// 需要 `web/sqlite3.wasm` 和 `web/sqflite_sw.js`（由
/// `dart run sqflite_common_ffi_web:setup` 生成，已随仓库提交）。
Future<void> configureDatabaseFactory() async {
  sqflite.databaseFactory = databaseFactoryFfiWeb;
}
