/// Field-level last-write-wins merge, ported from `src/core/crdt.ts` and
/// `Crdt.kt`.
///
/// Edits are patches, not whole-document writes: one device may change a title
/// while another changes a due date, and both must survive. Each field carries
/// its own [Hlc]; a patch is applied only when its timestamp is strictly newer
/// than the timestamp already on the field. A tie is discarded, which makes
/// applying the same operation twice a no-op and makes delivery order
/// irrelevant.
///
/// Deletion is a patch whose `deleted` field becomes `"true"`; rows and their
/// stamps are never removed, so a tombstone can still beat a later-arriving
/// older edit.
library;

import 'hlc.dart';

/// One field write: the value plus the timestamp that orders it.
class FieldPatch {
  const FieldPatch({
    required this.key,
    required this.value,
    required this.hlc,
  });

  /// Field name, for example `title` or `deleted`.
  final String key;

  /// New value. `null` removes the key from [DocRecord.values] (the stamp is
  /// retained).
  ///
  /// The value is whatever JSON can carry: a string, a number, a boolean, an
  /// object (a due date is `{at, isAllDay, tz}`) or an array (the reminders).
  /// The other clients put the same shapes on the wire, so nothing is
  /// stringified on the way out.
  final Object? value;

  /// Timestamp of this write.
  final Hlc hlc;
}

/// Kind of operation on the wire.
enum OpKind { create, update, delete, restore, patch }

/// A change set for one document.
class Op {
  const Op({
    required this.id,
    required this.docId,
    required this.deviceId,
    required this.kind,
    required this.patches,
    this.hlc,
    this.ts = 0,
  });

  /// Operation id, used for outbox de-duplication.
  final String id;

  /// Document this operation applies to, for example `t:abc-123`.
  final String docId;

  /// Device that produced the operation.
  final String deviceId;

  /// Kind of operation. Merge rules are driven by [patches], not by this tag.
  final OpKind kind;

  /// Field patches carried by the operation.
  final List<FieldPatch> patches;

  /// The operation's own timestamp. Every patch shares it, but the wire format
  /// carries it at the top level too — the other clients read it from there.
  final Hlc? hlc;

  /// Wall-clock milliseconds when the operation was produced (diagnostics).
  final int ts;
}

/// A document as a field map plus the timestamp of each field's current value.
///
/// Both maps are mutable and are updated in place by [applyOp].
class DocRecord {
  DocRecord({
    required this.id,
    Map<String, Object?>? values,
    Map<String, Hlc>? stamps,
  })  : values = values ?? <String, Object?>{},
        stamps = stamps ?? <String, Hlc>{};

  /// Document id, for example `t:abc-123`.
  final String id;

  /// Current field values; a deleted field is either absent or `null`.
  final Map<String, Object?> values;

  /// Per-field timestamps; a field can have a stamp without a value (tombstone).
  final Map<String, Hlc> stamps;
}

/// Applies [op] to [doc] and returns the names of the fields that changed.
///
/// A patch loses when the field already carries a timestamp that is greater
/// than or equal to the patch's. Ties go to the incumbent, so the operation is
/// idempotent.
List<String> applyOp(DocRecord doc, Op op) {
  final changed = <String>[];
  for (final patch in op.patches) {
    final current = doc.stamps[patch.key];
    if (current != null && compareHlc(patch.hlc, current) <= 0) continue;
    doc.stamps[patch.key] = patch.hlc;
    if (patch.value == null) {
      doc.values.remove(patch.key);
    } else {
      doc.values[patch.key] = patch.value;
    }
    changed.add(patch.key);
  }
  return changed;
}

/// Document id for a task, in the format the other clients use.
///
/// An already-prefixed id is returned unchanged.
String taskDocId(String taskId) =>
    taskId.startsWith('t:') ? taskId : 't:$taskId';
