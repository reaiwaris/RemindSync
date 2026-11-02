/// Hybrid Logical Clock, ported from `src/core/hlc.ts` and `Crdt.kt`.
///
/// Wall time alone is unsafe for last-write-wins: a device whose clock is fast
/// would overwrite values written later by a correct clock. The HLC keeps
/// causality while staying close to physical time:
///
///     Hlc = (wallMs, counter, deviceId)
///
/// The total order compares `wallMs`, then `counter`, then `deviceId`
/// lexicographically. The device id tie-break is what gives every replica the
/// same answer for the same pair of writes.
library;

/// A hybrid-logical-clock timestamp.
class Hlc {
  const Hlc(this.wallMs, this.counter, this.deviceId);

  /// Physical milliseconds since the Unix epoch.
  final int wallMs;

  /// Logical counter for events at the same `wallMs`.
  final int counter;

  /// Device that produced the timestamp; the final tie-break.
  final String deviceId;

  @override
  bool operator ==(Object other) =>
      other is Hlc &&
      other.wallMs == wallMs &&
      other.counter == counter &&
      other.deviceId == deviceId;

  @override
  int get hashCode => Object.hash(wallMs, counter, deviceId);

  @override
  String toString() => hlcToString(this);
}

/// Total order over timestamps. Returns a negative number if [a] precedes [b],
/// zero if they are identical, and a positive number otherwise.
int compareHlc(Hlc a, Hlc b) {
  if (a.wallMs != b.wallMs) return a.wallMs < b.wallMs ? -1 : 1;
  if (a.counter != b.counter) return a.counter < b.counter ? -1 : 1;
  if (a.deviceId == b.deviceId) return 0;
  return a.deviceId.compareTo(b.deviceId) < 0 ? -1 : 1;
}

/// Wire form: base36 wall clock padded to 9 characters, a base36 counter, and
/// the device id. The device id may itself contain dashes.
String hlcToString(Hlc hlc) =>
    '${hlc.wallMs.toRadixString(36).padLeft(9, '0')}-'
    '${hlc.counter.toRadixString(36)}-${hlc.deviceId}';

/// Parses [hlcToString] output; returns `null` on malformed input.
///
/// Everything after the second dash is the device id, which permits device ids
/// containing dashes.
Hlc? parseHlc(String value) {
  final parts = value.split('-');
  if (parts.length < 3) return null;
  final wallMs = int.tryParse(parts[0], radix: 36);
  final counter = int.tryParse(parts[1], radix: 36);
  if (wallMs == null || counter == null) return null;
  return Hlc(wallMs, counter, parts.sublist(2).join('-'));
}

/// The wire form of a timestamp: an object, not a string.
///
/// The other clients put the three parts in the JSON directly
/// (`{"wallMs":…,"counter":…,"deviceId":…}`), and a timestamp is compared
/// field by field when two devices merge, so it has to arrive as an object.
/// The older string form is still accepted when reading, in case an old file
/// is lying around.
Map<String, Object?> hlcToJson(Hlc hlc) => {
      'wallMs': hlc.wallMs,
      'counter': hlc.counter,
      'deviceId': hlc.deviceId,
    };

/// Reads a timestamp in either form: the object the clients write, or the
/// base36 string an older build wrote.
Hlc? hlcFromJson(Object? value) {
  if (value is Map) {
    final wallMs = (value['wallMs'] as num?)?.toInt();
    final counter = (value['counter'] as num?)?.toInt() ?? 0;
    final deviceId = value['deviceId'] as String? ?? '';
    if (wallMs == null || deviceId.isEmpty) return null;
    return Hlc(wallMs, counter, deviceId);
  }
  if (value is String) return parseHlc(value);
  return null;
}

/// A device's clock.
///
/// [physicalNow] is injectable for tests; it defaults to
/// [DateTime.now] in milliseconds.
class HlcClock {
  HlcClock(this.deviceId, {int Function()? physicalNow})
      : _physicalNow = physicalNow ??
            (() => DateTime.now().millisecondsSinceEpoch);

  /// This replica's device id.
  final String deviceId;

  final int Function() _physicalNow;

  int _wallMs = 0;
  int _counter = 0;

  /// The current timestamp without advancing the clock.
  Hlc peek() => Hlc(_wallMs, _counter, deviceId);

  /// Timestamp for a locally generated event.
  ///
  /// If physical time has advanced, it is adopted with `counter = 0`; otherwise
  /// the counter is incremented so the result is strictly greater than the
  /// previous local timestamp.
  Hlc tick() {
    final now = _physicalNow();
    if (now > _wallMs) {
      _wallMs = now;
      _counter = 0;
    } else {
      _counter += 1;
    }
    return peek();
  }

  /// Folds a timestamp received from another replica into the clock.
  ///
  /// This is the same rule as the Kotlin client (and `src/core/hlc.ts`):
  /// adopt far-future physical time, otherwise move past the remote timestamp
  /// while preserving causality. The returned value is strictly greater than
  /// [remote].
  Hlc observe(Hlc remote) {
    final now = _physicalNow();
    if (now > _wallMs && now > remote.wallMs) {
      _wallMs = now;
      _counter = 0;
    } else if (remote.wallMs > _wallMs) {
      _wallMs = remote.wallMs;
      _counter = remote.counter + 1;
    } else if (_wallMs > remote.wallMs) {
      _counter += 1;
    } else {
      _counter = (_counter > remote.counter ? _counter : remote.counter) + 1;
    }
    return peek();
  }

  /// Restores persisted state after a restart.
  ///
  /// Wall time and counter are restored independently, exactly like the other
  /// clients, so a restart cannot hand out an already-used timestamp.
  void restore(Hlc? saved) {
    if (saved == null) return;
    if (saved.wallMs > _wallMs) _wallMs = saved.wallMs;
    if (saved.counter > _counter) _counter = saved.counter;
  }
}
