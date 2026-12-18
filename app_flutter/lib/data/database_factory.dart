/// 数据库工厂的平台切换。
///
/// 手机 / 桌面走 `sqflite` 自带的工厂（原生 SQLite）；Web 上没有原生 SQLite，
/// 改用 `sqflite_common_ffi_web`：SQLite 编译成 WebAssembly 跑在共享 Worker 里，
/// 数据库文件落在浏览器的 IndexedDB 中。两边用的是同一套 `TaskStore` 代码和同一份
/// schema / 迁移逻辑。
///
/// 这里用条件导入把 Web 专用依赖隔开：`sqflite_common_ffi_web` 只能在 Web 上
/// 加载，VM 上的单元测试不能 import 它。
library;

import 'database_factory_io.dart'
    if (dart.library.js_interop) 'database_factory_web.dart' as impl;

/// 在打开任何数据库之前调用一次；重复调用是安全的。
///
/// 非 Web 平台什么都不做（沿用 sqflite 的默认工厂）。
Future<void> configureDatabaseFactory() => impl.configureDatabaseFactory();
