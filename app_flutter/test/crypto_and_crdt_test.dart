import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:remindsync/crdt/hlc.dart';
import 'package:remindsync/crdt/merge.dart';
import 'package:remindsync/crypto/envelope.dart';
import 'package:remindsync/crypto/key_derivation.dart';
import 'package:remindsync/crypto/recovery_words.dart';

/// The properties that keep three clients able to read each other's files.
///
/// These are not "does it run" checks. A crypto mismatch does not throw: it
/// produces a file the other device cannot decrypt, or a merge that silently keeps
/// the wrong value. So the assertions are about byte layout, total ordering,
/// commutativity and idempotence.
void main() {
  group('envelope', () {
    final key = Uint8List.fromList(List.generate(32, (i) => i + 1));

    test('round-trips plaintext', () async {
      final plaintext = Uint8List.fromList(utf8.encode('{"hello":"世界"}'));
      final sealed = await Envelope.seal(key: key, plaintext: plaintext, pad: false);
      final opened = await Envelope.open(key: key, envelope: sealed);
      expect(utf8.decode(opened), '{"hello":"世界"}');
    });

    test('layout is version, flags, nonce, then ciphertext', () async {
      final plaintext = Uint8List.fromList(utf8.encode('abc'));
      final sealed = await Envelope.seal(key: key, plaintext: plaintext, pad: false);
      expect(sealed[0], 1, reason: 'envelope version must be 1');
      expect(sealed[1], 0, reason: 'no gzip flag when storing uncompressed');
      // 2 header + 24 nonce + 4 length + 3 payload + 16 tag
      expect(sealed.length, 2 + 24 + 4 + 3 + 16);
    });

    test('padding rounds up to a 4 KiB multiple', () async {
      final sealed = await Envelope.seal(key: key, plaintext: Uint8List(100));
      expect(sealed.length % Envelope.padBlock, 0);
    });

    test('a tampered byte fails authentication', () async {
      final sealed = await Envelope.seal(key: key, plaintext: Uint8List(16));
      sealed[sealed.length - 1] ^= 1;
      expect(() => Envelope.open(key: key, envelope: sealed), throwsA(anything));
    });

    test('a wrong key cannot open it', () async {
      final sealed = await Envelope.seal(key: key, plaintext: Uint8List(16));
      final wrong = Uint8List.fromList(List.generate(32, (i) => 200 - i));
      expect(() => Envelope.open(key: wrong, envelope: sealed), throwsA(anything));
    });
  });

  group('key derivation', () {
    final masterKey = Uint8List.fromList(List.generate(32, (i) => i + 1));

    test('produces three distinct 32-byte subkeys', () async {
      final keys = await KeyDerivation.subkeys(masterKey);
      expect(keys.content.length, 32);
      expect(keys.name.length, 32);
      expect(keys.device.length, 32);
      expect(keys.content, isNot(equals(keys.name)));
      expect(keys.name, isNot(equals(keys.device)));
    });

    test('file names are deterministic and match the wire shape', () async {
      final keys = await KeyDerivation.subkeys(masterKey);
      final first = await KeyDerivation.fileNameFor(nameKey: keys.name, logicalPath: 'oplog/abc-123');
      final second = await KeyDerivation.fileNameFor(nameKey: keys.name, logicalPath: 'oplog/abc-123');
      expect(first, second);
      expect(RegExp(r'^[a-z2-7]{26}\.bin$').hasMatch(first), isTrue, reason: 'got "$first"');
    });

    test('different paths give different names', () async {
      final keys = await KeyDerivation.subkeys(masterKey);
      final a = await KeyDerivation.fileNameFor(nameKey: keys.name, logicalPath: 'oplog/a');
      final b = await KeyDerivation.fileNameFor(nameKey: keys.name, logicalPath: 'oplog/b');
      expect(a, isNot(b));
    });
  });

  group('recovery words', () {
    test('the list is the shared 256-word one', () {
      expect(RecoveryWords.list.length, 256);
      expect(RecoveryWords.list.toSet().length, 256, reason: 'no duplicates');
    });

    test('generated words carry a checksum that catches a typo', () {
      final words = RecoveryWords.generate(Random(42));
      expect(words.length, 12);
      expect(RecoveryWords.isWellFormed(words), isTrue);

      final tampered = List<String>.of(words);
      final index = RecoveryWords.list.indexOf(tampered[3]);
      tampered[3] = RecoveryWords.list[(index + 1) % 256];
      expect(RecoveryWords.isWellFormed(tampered), isFalse);
    });

    test('the KDF input has the exact prefix the other clients use', () {
      final words = RecoveryWords.generate(Random(7));
      expect(
        RecoveryWords.kekInput(words),
        'remindsync:recovery:v1:${words.join('-')}',
      );
    });

    test('normalisation survives separators and casing', () {
      final words = RecoveryWords.generate(Random(9));
      final messy = words.join(', ').toUpperCase();
      expect(RecoveryWords.normalize(messy), words);
    });
  });

  group('HLC', () {
    test('orders by wall clock, then counter, then device', () {
      expect(compareHlc(Hlc(100, 0, 'aaa'), Hlc(101, 0, 'aaa')), lessThan(0));
      expect(compareHlc(Hlc(100, 1, 'aaa'), Hlc(100, 0, 'aaa')), greaterThan(0));
      expect(compareHlc(Hlc(100, 0, 'aaa'), Hlc(100, 0, 'bbb')), lessThan(0));
      expect(compareHlc(Hlc(100, 0, 'aaa'), Hlc(100, 0, 'aaa')), 0);
    });

    test('ticks are monotonic even when the wall clock stalls', () {
      var now = 1000;
      final clock = HlcClock('dev-a', physicalNow: () => now);
      final first = clock.tick();
      final second = clock.tick();
      expect(compareHlc(second, first), greaterThan(0));
      now = 2000;
      expect(compareHlc(clock.tick(), second), greaterThan(0));
    });

    test('observing a remote stamp keeps causality', () {
      final clock = HlcClock('dev-a', physicalNow: () => 1000);
      clock.tick();
      final remote = Hlc(5000, 3, 'dev-b');
      expect(compareHlc(clock.observe(remote), remote), greaterThan(0));
      expect(compareHlc(clock.tick(), remote), greaterThan(0));
    });

    test('strings round-trip', () {
      const hlc = Hlc(1760000000000, 42, 'device-with-dashes');
      expect(parseHlc(hlcToString(hlc)), hlc);
    });
  });

  group('merge', () {
    Op op(String id, String device, List<FieldPatch> patches) => Op(
          id: id,
          docId: taskDocId('1'),
          deviceId: device,
          kind: OpKind.update,
          patches: patches,
        );

    FieldPatch patch(String key, Object? value, int wall) => FieldPatch(
          key: key,
          value: value,
          hlc: Hlc(wall, 0, 'device-a'),
        );

    test('the newer patch wins per field', () {
      final doc = DocRecord(id: taskDocId('1'), values: {}, stamps: {});
      applyOp(doc, op('op1', 'a', [patch('title', 'old', 100)]));
      applyOp(doc, op('op2', 'a', [patch('title', 'new', 200)]));
      expect(doc.values['title'], 'new');
    });

    test('a stale patch is discarded and reports no change', () {
      final doc = DocRecord(id: taskDocId('1'), values: {}, stamps: {});
      applyOp(doc, op('op1', 'a', [patch('title', 'new', 200)]));
      final changed = applyOp(doc, op('op2', 'b', [patch('title', 'old', 100)]));
      expect(doc.values['title'], 'new');
      expect(changed, isEmpty);
    });

    test('different fields of one task both survive', () {
      final doc = DocRecord(id: taskDocId('1'), values: {}, stamps: {});
      applyOp(doc, op('op1', 'a', [patch('title', 'buy milk', 100)]));
      applyOp(doc, op('op2', 'b', [patch('dueAt', '1760000000000', 101)]));
      expect(doc.values['title'], 'buy milk');
      expect(doc.values['dueAt'], '1760000000000');
    });

    test('order of arrival does not matter', () {
      // The title patches must differ in at least one ordering dimension, otherwise
      // they are genuinely concurrent writes at the same instant from the same
      // device — and the rule deliberately keeps the incumbent in that case.
      final ops = [
        op('op1', 'a', [patch('title', 'A', 100), patch('priority', '0', 100)]),
        op('op2', 'b', [patch('title', 'B', 120), patch('tags', 'work', 150)]),
        op('op3', 'c', [patch('priority', '2', 200)]),
      ];
      final forward = DocRecord(id: taskDocId('1'), values: {}, stamps: {});
      for (final each in ops) {
        applyOp(forward, each);
      }
      final backward = DocRecord(id: taskDocId('1'), values: {}, stamps: {});
      for (final each in ops.reversed) {
        applyOp(backward, each);
      }
      expect(forward.values, backward.values);
      expect(forward.stamps.length, backward.stamps.length);
    });

    test('applying the same operation twice changes nothing the second time', () {
      final doc = DocRecord(id: taskDocId('1'), values: {}, stamps: {});
      final once = op('op1', 'a', [patch('title', 'task', 100)]);
      expect(applyOp(doc, once), isNotEmpty);
      final snapshot = Map<String, String?>.from(doc.values);
      expect(applyOp(doc, once), isEmpty);
      expect(doc.values, snapshot);
    });
  });
}
