import 'dart:convert';
import 'dart:io' show gzip;
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:remindsync/crdt/hlc.dart';
import 'package:remindsync/crdt/merge.dart';
import 'package:remindsync/crypto/envelope.dart';
import 'package:remindsync/crypto/key_derivation.dart';
import 'package:remindsync/crypto/recovery_words.dart';

/// Cross-implementation vectors.
///
/// These were produced with libsodium 0.7.16 (the library both shipping clients
/// use) and are the strongest check available without running the other two
/// clients: if any offset, KDF parameter, HMAC construction or context string
/// drifted, these assertions fail.
const String _masterKeyHex =
    '000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f';
const String _argon2KeyHex =
    '9aeef75313e585f492c33c5e12d82e9ad253b7dd78632d537e899cd4eddd789c';
const String _contentKeyHex =
    'ca4430188b847c8dcb2420a4e554fe65dcf8a684f5fc94983da45c2adb36d79c';
const String _nameKeyHex =
    'fa9edf4826bc68114e4e8720b3ea81b0465e672674b2fdd5ad0528af37d659e5';
const String _deviceKeyHex =
    '35f9ab3bedc67f193f2746aaf6f52a8dc9cd0ea244a3e65260c54469e2093886';
const String _fileNameVector = 'pbmi5ftqjj6sabjv2sho5jaxzv.bin';
// `crypto_generichash(5, master)` is ff054e4c84, which the device-pairing UI groups
// as FF054-E4C84. The value recorded here previously (FF054-4C84) was nine hex
// digits — not a possible 5-byte digest — so this assertion could never pass; the
// Dart fingerprint was correct all along. Regenerated with
// `node tool/libsodium-vectors.cjs`.
const String _fingerprintVector = 'FF054-E4C84';
const String _sealedVector =
    '0100000102030405060708090a0b0c0d0e0f1011121314151617d6a86508a624ee92'
    '4323604bf8ba32800f1ed110846bb9371d3d27078221bfcc';

Uint8List _bytes(List<int> values) => Uint8List.fromList(values);

Uint8List _hexToBytes(String hex) {
  final out = Uint8List(hex.length ~/ 2);
  for (var i = 0; i < out.length; i++) {
    out[i] = int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16);
  }
  return out;
}

String _bytesToHex(List<int> bytes) =>
    bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

void main() {
  final key = _bytes(List<int>.generate(32, (i) => (i * 7 + 3) & 0xff));
  final plaintext = _bytes(utf8.encode('RemindSync 端到端加密测试'));

  group('Envelope', () {
    test('seal then open returns the original plaintext', () async {
      final envelope = await Envelope.seal(key: key, plaintext: plaintext);
      final opened = await Envelope.open(key: key, envelope: envelope);
      expect(opened, plaintext);
    });

    test('a tampered ciphertext fails authentication', () async {
      final envelope = await Envelope.seal(key: key, plaintext: plaintext);
      final tampered = Uint8List.fromList(envelope);
      // The final 16 bytes are the tag; flip a bit in the ciphertext before it.
      tampered[tampered.length - 17] ^= 0x01;
      await expectLater(
        Envelope.open(key: key, envelope: tampered),
        throwsA(anything),
      );
    });

    test('the wrong key fails authentication', () async {
      final envelope = await Envelope.seal(key: key, plaintext: plaintext);
      final wrongKey = Uint8List.fromList(key)..[0] ^= 0x01;
      await expectLater(
        Envelope.open(key: wrongKey, envelope: envelope),
        throwsA(anything),
      );
    });

    test('padded envelopes are a multiple of 4096 bytes', () async {
      for (final length in <int>[0, 1, 100, 5000]) {
        final envelope = await Envelope.seal(
          key: key,
          plaintext: Uint8List(length),
        );
        expect(envelope.length % Envelope.padBlock, 0,
            reason: 'length $length produced ${envelope.length} bytes');
        expect(envelope.length, greaterThanOrEqualTo(Envelope.padBlock));
        expect(await Envelope.open(key: key, envelope: envelope),
            hasLength(length));
      }
    });

    test('pad: false produces the unpadded wire length', () async {
      final envelope = await Envelope.seal(
        key: key,
        plaintext: plaintext,
        pad: false,
      );
      expect(
        envelope.length,
        Envelope.headerLength + 4 + plaintext.length + Envelope.tagLength,
      );
      expect(await Envelope.open(key: key, envelope: envelope), plaintext);
    });

    test('open accepts gzip-flagged frames', () async {
      final payload =
          _bytes(gzip.encode(utf8.encode('compressed payload')));
      final frame = Uint8List(4 + payload.length);
      ByteData.sublistView(frame).setUint32(0, payload.length, Endian.little);
      frame.setRange(4, frame.length, payload);

      final cipher = Xchacha20.poly1305Aead();
      final nonce = _bytes(List<int>.generate(24, (i) => i));
      final header = Uint8List(Envelope.headerLength);
      header[0] = Envelope.version;
      header[1] = Envelope.flagGzip;
      header.setRange(2, header.length, nonce);
      final box = await cipher.encrypt(
        frame,
        secretKey: SecretKey(key),
        nonce: nonce,
        aad: header,
      );
      final envelope = Uint8List(
          Envelope.headerLength + box.cipherText.length + box.mac.bytes.length);
      envelope.setRange(0, header.length, header);
      envelope.setRange(header.length,
          header.length + box.cipherText.length, box.cipherText);
      envelope.setRange(
          header.length + box.cipherText.length, envelope.length, box.mac.bytes);

      expect(
        await Envelope.open(key: key, envelope: envelope),
        utf8.encode('compressed payload'),
      );
    });

    test('opens a libsodium-sealed envelope (little-endian frame)', () async {
      final opened = await Envelope.open(
        key: _hexToBytes(_contentKeyHex),
        envelope: _hexToBytes(_sealedVector),
      );
      expect(utf8.decode(opened), 'hello 世界');
    });
  });

  group('KeyDerivation', () {
    test('Argon2id matches libsodium crypto_pwhash', () async {
      final derived = await KeyDerivation.deriveMasterKey(
        passphrase: 'correct horse battery staple',
        salt: _bytes(List<int>.generate(16, (i) => i)),
        opsLimit: 1,
        memLimit: 8 * 1024 * 1024,
      );
      expect(_bytesToHex(derived), _argon2KeyHex);
    });

    test('subkeys match libsodium crypto_kdf_derive_from_key', () async {
      final subkeys = await KeyDerivation.subkeys(_hexToBytes(_masterKeyHex));
      expect(_bytesToHex(subkeys.content), _contentKeyHex);
      expect(_bytesToHex(subkeys.name), _nameKeyHex);
      expect(_bytesToHex(subkeys.device), _deviceKeyHex);
    });

    test('fileNameFor is deterministic and matches libsodium crypto_auth',
        () async {
      final subkeys = await KeyDerivation.subkeys(_hexToBytes(_masterKeyHex));
      final first = await KeyDerivation.fileNameFor(
        nameKey: subkeys.name,
        logicalPath: 'oplog/abc-123',
      );
      final second = await KeyDerivation.fileNameFor(
        nameKey: subkeys.name,
        logicalPath: 'oplog/abc-123',
      );

      expect(first, second);
      expect(first, _fileNameVector);
      expect(RegExp(r'^[a-z2-7]{26}\.bin$').hasMatch(first), isTrue,
          reason: 'got $first');
      expect(
        await KeyDerivation.fileNameFor(
          nameKey: subkeys.name,
          logicalPath: 'oplog/abc-124',
        ),
        isNot(first),
      );
    });

    test('fingerprint matches libsodium crypto_generichash(5)', () async {
      expect(
        KeyDerivation.fingerprint(_hexToBytes(_masterKeyHex)),
        _fingerprintVector,
      );
    });
  });

  group('RecoveryWords', () {
    test('the shared list has 256 unique words in the TS order', () {
      expect(RecoveryWords.list, hasLength(256));
      expect(RecoveryWords.list.toSet(), hasLength(256));
      expect(RecoveryWords.list.first, 'river');
      expect(RecoveryWords.list[27], 'zebra');
      expect(RecoveryWords.list.last, 'ibis');
    });

    test('generate makes a well-formed 12-word code', () {
      final words = RecoveryWords.generate(Random(42));
      expect(words, hasLength(12));
      expect(words, everyElement(isIn(RecoveryWords.list)));
      expect(RecoveryWords.isWellFormed(words), isTrue);
      expect(
        RecoveryWords.kekInput(words),
        'remindsync:recovery:v1:${words.join('-')}',
      );
    });

    test('changing one word invalidates the checksum', () {
      final words = RecoveryWords.generate(Random(7));
      final broken = List<String>.from(words)
        ..[11] = words[11] == 'river' ? 'stone' : 'river';
      expect(RecoveryWords.isWellFormed(broken), isFalse);
    });

    test('normalize accepts whitespace, commas and mixed case', () {
      expect(
        RecoveryWords.normalize('  River, STONE; apple\nnight  '),
        <String>['river', 'stone', 'apple', 'night'],
      );
      expect(
        RecoveryWords.kekInput(<String>['River', 'STONE']),
        'remindsync:recovery:v1:river-stone',
      );
    });

    test('isWellFormed rejects wrong lengths and unknown words', () {
      final words = RecoveryWords.generate(Random(3));
      expect(RecoveryWords.isWellFormed(words.sublist(0, 11)), isFalse);
      expect(
        RecoveryWords.isWellFormed(<String>['not-a-word', ...words.sublist(1)]),
        isFalse,
      );
    });
  });

  group('HLC', () {
    test('orders by wall clock, then counter, then device id', () {
      expect(compareHlc(const Hlc(1, 99, 'z'), const Hlc(2, 0, 'a')),
          lessThan(0));
      expect(compareHlc(const Hlc(5, 1, 'z'), const Hlc(5, 2, 'a')),
          lessThan(0));
      expect(compareHlc(const Hlc(5, 1, 'a'), const Hlc(5, 1, 'b')),
          lessThan(0));
      expect(compareHlc(const Hlc(5, 1, 'b'), const Hlc(5, 1, 'a')),
          greaterThan(0));
      expect(compareHlc(const Hlc(5, 1, 'a'), const Hlc(5, 1, 'a')), 0);
    });

    test('tick is strictly monotonic', () {
      var now = 1000;
      final clock = HlcClock('dev-a', physicalNow: () => now);
      final first = clock.tick();
      final second = clock.tick();
      final third = clock.tick();

      expect(first, const Hlc(1000, 0, 'dev-a'));
      expect(compareHlc(first, second), lessThan(0));
      expect(compareHlc(second, third), lessThan(0));

      now = 1001;
      final fourth = clock.tick();
      expect(fourth, const Hlc(1001, 0, 'dev-a'));
      expect(compareHlc(third, fourth), lessThan(0));
    });

    test('observe moves local time past a remote timestamp', () {
      var now = 500;
      final clock = HlcClock('dev-a', physicalNow: () => now);
      clock.tick();

      const remote = Hlc(900, 3, 'dev-b');
      final observed = clock.observe(remote);
      expect(compareHlc(observed, remote), greaterThan(0));
      expect(observed.wallMs, 900);
      expect(observed.counter, 4);

      final next = clock.tick();
      expect(compareHlc(next, observed), greaterThan(0));

      // A later physical clock wins outright and resets the counter.
      now = 10000;
      final afterSkew = clock.observe(remote);
      expect(afterSkew, const Hlc(10000, 0, 'dev-a'));
    });

    test('restore never moves the clock backwards', () {
      final clock = HlcClock('dev-a', physicalNow: () => 1000);
      clock.tick();
      clock.restore(const Hlc(2000, 5, 'dev-b'));
      expect(clock.peek(), const Hlc(2000, 5, 'dev-a'));
      clock.restore(const Hlc(1500, 9, 'dev-b'));
      expect(clock.peek(), const Hlc(2000, 9, 'dev-a'));
    });

    test('wire form round-trips and tolerates dashes in the device id', () {
      const hlc = Hlc(123456789, 7, 'dev-1-2');
      expect(parseHlc(hlcToString(hlc)), hlc);
      expect(parseHlc('nonsense'), isNull);
    });
  });

  group('merge', () {
    const a = Hlc(100, 0, 'a');
    const b = Hlc(101, 0, 'b');
    const c = Hlc(102, 0, 'c');

    Op op(String id, List<FieldPatch> patches, {OpKind kind = OpKind.update}) =>
        Op(
          id: id,
          docId: 't:x',
          deviceId: patches.isEmpty ? 'a' : patches.first.hlc.deviceId,
          kind: kind,
          patches: patches,
        );

    test('a newer value wins', () {
      final doc = DocRecord(id: 't:x');
      final changed = applyOp(
        doc,
        op('1', <FieldPatch>[
          const FieldPatch(key: 'title', value: 'new', hlc: a),
        ]),
      );
      expect(changed, <String>['title']);
      expect(doc.values, <String, String?>{'title': 'new'});
      expect(doc.stamps, <String, Hlc>{'title': a});
    });

    test('a stale patch is discarded', () {
      final doc = DocRecord(id: 't:x');
      applyOp(
        doc,
        op('1', <FieldPatch>[
          const FieldPatch(key: 'title', value: 'new', hlc: b),
        ]),
      );
      final changed = applyOp(
        doc,
        op('2', <FieldPatch>[
          const FieldPatch(key: 'title', value: 'old', hlc: a),
        ]),
      );
      expect(changed, isEmpty);
      expect(doc.values['title'], 'new');
      expect(doc.stamps['title'], b);
    });

    test('different fields do not interfere', () {
      final doc = DocRecord(id: 't:x');
      final changed = applyOp(
        doc,
        op('1', <FieldPatch>[
          const FieldPatch(key: 'title', value: 'T', hlc: a),
          const FieldPatch(key: 'dueAt', value: '123', hlc: b),
        ]),
      );
      expect(changed, <String>['title', 'dueAt']);
      expect(doc.values, <String, String?>{'title': 'T', 'dueAt': '123'});

      applyOp(
        doc,
        op('2', <FieldPatch>[
          const FieldPatch(key: 'title', value: 'stale', hlc: a),
        ]),
      );
      expect(doc.values['title'], 'T');
      expect(doc.values['dueAt'], '123');
    });

    test('three patches converge regardless of arrival order', () {
      final opA = op('a', <FieldPatch>[
        const FieldPatch(key: 'title', value: 'A', hlc: Hlc(100, 0, 'a')),
        const FieldPatch(key: 'notes', value: 'nA', hlc: Hlc(100, 0, 'a')),
      ]);
      final opB = op('b', <FieldPatch>[
        const FieldPatch(key: 'title', value: 'B', hlc: Hlc(101, 0, 'b')),
        const FieldPatch(key: 'dueAt', value: '99', hlc: Hlc(99, 0, 'b')),
      ]);
      final opC = op('c', <FieldPatch>[
        const FieldPatch(key: 'title', value: 'C', hlc: Hlc(100, 1, 'c')),
        const FieldPatch(key: 'notes', value: null, hlc: c),
      ], kind: OpKind.delete);

      final forward = DocRecord(id: 't:x');
      for (final patch in <Op>[opA, opB, opC]) {
        applyOp(forward, patch);
      }

      final reverse = DocRecord(id: 't:x');
      for (final patch in <Op>[opC, opB, opA]) {
        applyOp(reverse, patch);
      }

      expect(forward.values, reverse.values);
      expect(forward.stamps, reverse.stamps);
      expect(forward.values['title'], 'B');
      expect(forward.values.containsKey('notes'), isFalse);
      expect(forward.stamps['notes'], c);
      expect(forward.values['dueAt'], '99');
    });

    test('applying the same op twice is a no-op', () {
      final doc = DocRecord(id: 't:x');
      final patch = op('1', <FieldPatch>[
        const FieldPatch(key: 'title', value: 'new', hlc: a),
      ]);
      expect(applyOp(doc, patch), <String>['title']);
      expect(applyOp(doc, patch), isEmpty);
      expect(doc.values['title'], 'new');
    });

    test('taskDocId prefixes exactly once', () {
      expect(taskDocId('abc-123'), 't:abc-123');
      expect(taskDocId('t:abc-123'), 't:abc-123');
    });
  });
}
