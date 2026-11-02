/// What the sync layer needs from the task database.
///
/// The app stores its tasks in SQLite ([TaskStore]); a test stores them in
/// memory. The sync layer only ever asks for "give me the tasks" and "write
/// this one back", plus the two things that belong to the sync layer itself:
/// the document of a task (its fields and their timestamps) and a small
/// key–value state.
library;

import '../crdt/hlc.dart';
import '../model/task.dart';

/// A task as the sync layer sees it: the fields, and the timestamp of each.
class SyncDocument {
  SyncDocument({
    Map<String, Object?>? values,
    Map<String, Hlc>? clocks,
  })  : values = values ?? <String, Object?>{},
        clocks = clocks ?? <String, Hlc>{};

  /// The fields of the document.
  final Map<String, Object?> values;

  /// When each field was last written.
  final Map<String, Hlc> clocks;
}

/// The storage the sync engine works against.
abstract class SyncStore {
  /// Every task, in the order the screens show them.
  Future<List<TaskItem>> loadAll();

  /// Write a task back.
  Future<void> upsert(TaskItem task);

  /// Remove a task.
  Future<void> delete(String id);

  /// The document of a task, or `null` when it has never been synced.
  Future<SyncDocument?> loadDocument(String docId);

  /// The ids of every document this device knows about.
  ///
  /// A document without a task is a task that was deleted here: the engine
  /// turns that into a `deleted` patch, so the other devices delete it too.
  Future<List<String>> loadDocumentIds();

  /// Write a document back.
  Future<void> saveDocument(String docId, SyncDocument document);

  /// Forget a document.
  Future<void> deleteDocument(String docId);

  /// A piece of the sync layer's own state.
  Future<String?> readState(String key);

  /// Write a piece of the sync layer's own state.
  Future<void> writeState(String key, String value);

  /// 清单的名字，按本地表的顺序。
  Future<List<String>> loadLists();

  /// 补一个清单（已经存在就什么都不做）。
  Future<bool> addList(String name);

  /// 删掉一个清单。
  Future<void> deleteList(String name);

  /// Forget everything the sync layer believes it has already exchanged.
  ///
  /// Tasks themselves are untouched — only the local "I already pushed this and
  /// already applied that" bookkeeping goes, so the next pass republishes the
  /// whole local history. Used when the device starts talking to a *different*
  /// folder on the drive: what it pushed before went somewhere else, and both
  /// sides would otherwise sit on "已同步" while sharing nothing.
  Future<void> resetSyncState();
}
