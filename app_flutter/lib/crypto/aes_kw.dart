import 'dart:typed_data';

import '../l10n/app_locale.dart';
import 'package:pointycastle/api.dart' show KeyParameter;
import 'package:pointycastle/block/aes.dart';

/// RFC 3394 AES Key Wrap — unwrap only.
///
/// The desktop client wraps the 32-byte master key with WebCrypto's `AES-KW`, so the
/// phone has to undo exactly that. PointyCastle ships AES but no key wrap, and the
/// algorithm is small enough to state plainly: six passes over the data blocks, each
/// one AES-decrypting `(A ^ t) || R[i]` with the counter `t = n * j + i`, then checking
/// the recovered IV against `A6A6A6A6A6A6A6A6`.
class AesKeyWrap {
  AesKeyWrap._();

  static const List<int> _defaultIv = [0xa6, 0xa6, 0xa6, 0xa6, 0xa6, 0xa6, 0xa6, 0xa6];

  /// Recovers the plaintext key material from [wrapped] using [kek].
  ///
  /// Throws [FormatException] when the length is wrong or the integrity check fails —
  /// which is what a wrong recovery code looks like.
  static Uint8List unwrap({required Uint8List kek, required Uint8List wrapped}) {
    if (kek.length != 16 && kek.length != 24 && kek.length != 32) {
      throw ArgumentError.value(kek.length, 'kek', 'must be 16, 24 or 32 bytes');
    }
    if (wrapped.length < 24 || wrapped.length % 8 != 0) {
      throw FormatException(tr('AES-KW 密文长度不合法'));
    }

    final blocks = (wrapped.length ~/ 8) - 1;
    var a = Uint8List.fromList(wrapped.sublist(0, 8));
    final r = <Uint8List>[
      for (var i = 0; i < blocks; i++)
        Uint8List.fromList(wrapped.sublist(8 + i * 8, 16 + i * 8)),
    ];

    final cipher = AESEngine()..init(false, KeyParameter(kek));
    final input = Uint8List(16);
    final output = Uint8List(16);

    for (var j = 5; j >= 0; j--) {
      for (var i = blocks; i >= 1; i--) {
        final counter = blocks * j + i;
        for (var k = 0; k < 8; k++) {
          input[k] = a[k] ^ ((counter >> (8 * (7 - k))) & 0xff);
        }
        input.setRange(8, 16, r[i - 1]);
        cipher.processBlock(input, 0, output, 0);
        a = Uint8List.fromList(output.sublist(0, 8));
        r[i - 1] = Uint8List.fromList(output.sublist(8, 16));
      }
    }

    for (var k = 0; k < 8; k++) {
      if (a[k] != _defaultIv[k]) {
        throw const FormatException('同步密钥不正确，或数据已损坏');
      }
    }

    final plain = Uint8List(blocks * 8);
    for (var i = 0; i < blocks; i++) {
      plain.setRange(i * 8, i * 8 + 8, r[i]);
    }
    return plain;
  }

  /// Wraps [plain] with [kek] — the direction the desktop's WebCrypto uses.
  ///
  /// The phone needed this the moment it could generate a sync key of its own:
  /// a new recovery code means a new wrap of the master key, and the wrap has to
  /// be one the desktop can open.
  static Uint8List wrap({required Uint8List kek, required Uint8List plain}) {
    if (kek.length != 16 && kek.length != 24 && kek.length != 32) {
      throw ArgumentError.value(kek.length, 'kek', 'must be 16, 24 or 32 bytes');
    }
    if (plain.length < 16 || plain.length % 8 != 0) {
      throw const FormatException('AES-KW 明文长度不合法');
    }

    final blocks = plain.length ~/ 8;
    var a = Uint8List.fromList(_defaultIv);
    final r = <Uint8List>[
      for (var i = 0; i < blocks; i++)
        Uint8List.fromList(plain.sublist(i * 8, i * 8 + 8)),
    ];

    final cipher = AESEngine()..init(true, KeyParameter(kek));
    final input = Uint8List(16);
    final output = Uint8List(16);

    for (var j = 0; j <= 5; j++) {
      for (var i = 1; i <= blocks; i++) {
        final counter = blocks * j + i;
        // B = AES-encrypt(A | R[i])，然后 A = MSB(B) ^ t、R[i] = LSB(B)。
        // 计数器是异或到**加密结果**上的，不是加密前——先异或再加密解不回来。
        input.setRange(0, 8, a);
        input.setRange(8, 16, r[i - 1]);
        cipher.processBlock(input, 0, output, 0);

        final nextA = Uint8List(8);
        for (var k = 0; k < 8; k++) {
          nextA[k] = output[k] ^ ((counter >> (8 * (7 - k))) & 0xff);
        }
        a = nextA;
        r[i - 1] = Uint8List.fromList(output.sublist(8, 16));
      }
    }

    final wrapped = Uint8List((blocks + 1) * 8);
    wrapped.setRange(0, 8, a);
    for (var i = 0; i < blocks; i++) {
      wrapped.setRange(8 + i * 8, 16 + i * 8, r[i]);
    }
    return wrapped;
  }
}
