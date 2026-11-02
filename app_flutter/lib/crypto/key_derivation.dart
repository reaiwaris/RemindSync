/// Key derivation for the RemindSync wire format.
///
/// The master key is `Argon2id13(passphrase, salt, opsLimit, memLimit) -> 32
/// bytes`, matching libsodium's `crypto_pwhash`. Three purpose-specific
/// subkeys are derived from it with libsodium's `crypto_kdf_derive_from_key`.
///
/// Deviations / implementation notes (the wire format itself is unchanged):
///  * `package:cryptography` has no libsodium `crypto_kdf` equivalent, so it is
///    reproduced with PointyCastle's keyed BLAKE2b using the *salt* and
///    *personalization* fields — see [_deriveSubkey] for the exact layout, which was
///    verified against libsodium rather than recalled.
///  * `crypto_auth` is HMAC-SHA-512 with the output truncated to its first 32 bytes
///    (not SHA-512/256, which is a different algorithm with its own IV). That is what
///    libsodium's `crypto_auth` computes; see [fileNameFor].
///  * The passphrase is encoded as raw UTF-8 with no Unicode normalisation, as
///    the protocol specifies. The TypeScript client additionally applies NFKC;
///    that only matters for non-ASCII passphrases and is recorded in the report.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart' show Argon2id, SecretKey;
import 'package:pointycastle/api.dart' show KeyParameter;
import 'package:pointycastle/digests/blake2b.dart';
import 'package:pointycastle/digests/sha512.dart';
import 'package:pointycastle/macs/hmac.dart';

/// The three independent subkeys derived from one master key.
class Subkeys {
  const Subkeys({
    required this.content,
    required this.name,
    required this.device,
  });

  /// Key used to seal file contents (id 1, context `rs-conte`).
  final Uint8List content;

  /// Key used for deterministic file names (id 2, context `rs-fname`).
  final Uint8List name;

  /// Key used for device-scoped material (id 3, context `rs-devic`).
  final Uint8List device;
}

/// Argon2id and libsodium-compatible subkey/file-name derivation.
class KeyDerivation {
  KeyDerivation._();

  static const int masterKeyLength = 32;
  static const int saltLength = 16;
  static const int subkeyLength = 32;

  static const String _contentInfo = 'rs-conte';
  static const String _nameInfo = 'rs-fname';
  static const String _deviceInfo = 'rs-devic';

  static const String _base32Alphabet = 'abcdefghijklmnopqrstuvwxyz234567';

  /// Derives the 32-byte master key.
  ///
  /// [opsLimit] is Argon2's time cost and [memLimit] its memory limit in bytes,
  /// exactly like libsodium's `crypto_pwhash` arguments.
  static Future<Uint8List> deriveMasterKey({
    required String passphrase,
    required Uint8List salt,
    required int opsLimit,
    required int memLimit,
  }) async {
    if (salt.length != saltLength) {
      throw ArgumentError.value(salt.length, 'salt', 'must be 16 bytes');
    }
    if (opsLimit < 1) {
      throw ArgumentError.value(opsLimit, 'opsLimit', 'must be at least 1');
    }
    if (memLimit < 1024) {
      throw ArgumentError.value(memLimit, 'memLimit', 'must be at least 1024');
    }

    // libsodium runs Argon2id with one lane and one thread; memlimit is bytes,
    // while Argon2's `m` parameter is 1 KiB blocks.
    final algorithm = Argon2id(
      parallelism: 1,
      memory: memLimit ~/ 1024,
      iterations: opsLimit,
      hashLength: masterKeyLength,
    );
    final derived = await algorithm.deriveKey(
      secretKey: SecretKey(utf8.encode(passphrase)),
      nonce: salt,
    );
    final bytes = await derived.extractBytes();
    return Uint8List.fromList(bytes);
  }

  /// Splits [masterKey] into the content, file-name and device subkeys.
  static Future<Subkeys> subkeys(Uint8List masterKey) async {
    if (masterKey.length != masterKeyLength) {
      throw ArgumentError.value(
          masterKey.length, 'masterKey', 'must be 32 bytes');
    }
    return Subkeys(
      content: _deriveSubkey(masterKey, 1, _contentInfo),
      name: _deriveSubkey(masterKey, 2, _nameInfo),
      device: _deriveSubkey(masterKey, 3, _deviceInfo),
    );
  }

  /// Deterministic file name: HMAC-SHA-512/256(nameKey, logicalPath), base32
  /// encoded with the RFC 4648 lowercase alphabet and truncated to 26 chars,
  /// plus `.bin`.
  static Future<String> fileNameFor({
    required Uint8List nameKey,
    required String logicalPath,
  }) async {
    /**
     * `crypto_auth` is **HMAC-SHA-512 truncated to 256 bits**, not SHA-512/256.
     *
     * The two are not interchangeable: SHA-512/256 is a distinct algorithm with its
     * own initialisation vector, while libsodium computes plain HMAC-SHA-512 and
     * keeps the first 32 bytes. Using the wrong one derives a different file name
     * for every path, so the phone and the desktop would never agree on what a file
     * is called.
     */
    final mac = HMac(SHA512Digest(), 128)..init(KeyParameter(nameKey));
    final input = utf8.encode(logicalPath);
    mac.update(input, 0, input.length);
    final full = Uint8List(64);
    mac.doFinal(full, 0);
    return _base32Name(Uint8List.sublistView(full, 0, subkeyLength));
  }

  /// Short human-checkable fingerprint of the vault key: the first 5 bytes of
  /// unkeyed BLAKE2b, uppercase hex, grouped every five characters with `-`.
  ///
  /// Example: `FF054-4C84`.
  static String fingerprint(Uint8List masterKey) {
    if (masterKey.length != masterKeyLength) {
      throw ArgumentError.value(
          masterKey.length, 'masterKey', 'must be 32 bytes');
    }
    final digest = Blake2bDigest(digestSize: 5)
      ..update(masterKey, 0, masterKey.length);
    final out = Uint8List(5);
    digest.doFinal(out, 0);

    final hex =
        out.map((b) => b.toRadixString(16).padLeft(2, '0').toUpperCase()).join();
    final groups = <String>[];
    for (var i = 0; i < hex.length; i += 5) {
      groups.add(hex.substring(i, i + 5 > hex.length ? hex.length : i + 5));
    }
    return groups.join('-');
  }

  /// libsodium `crypto_kdf_derive_from_key`.
  ///
  /// The construction is *not* "hash a 16-byte message". libsodium's blake2b KDF
  /// puts the subkey id into BLAKE2b's **salt** field and the context into its
  /// **personalization** field, then hashes an empty message with the master key as
  /// the BLAKE2b key:
  ///
  /// ```text
  /// salt         = id (uint64 LE) || 0*8      (16 bytes)
  /// personal     = ctx[8] || 0*8              (16 bytes)
  /// message      = (empty)
  /// key          = master
  /// ```
  ///
  /// Both fields are 16 bytes because that is the width of BLAKE2b's parameter block
  /// — the 8-byte context is zero-padded, and the id's 8 bytes are padded too. This
  /// was confirmed against libsodium 1.0.x via `tool/libsodium-kdf-probe5.cjs`, which
  /// enumerates the alternatives; feeding the same 16 bytes as a *message* (what an
  /// earlier version of this file did) yields a valid-looking but entirely different
  /// key, which is why the phone and the desktop never agreed on a file name.
  static Uint8List _deriveSubkey(
    Uint8List masterKey,
    int id,
    String context,
  ) {
    final salt = Uint8List(16);
    ByteData.sublistView(salt).setUint64(0, id, Endian.little);

    final personal = Uint8List(16);
    final contextBytes = utf8.encode(context);
    final contextLength =
        contextBytes.length < 8 ? contextBytes.length : 8;
    personal.setRange(0, contextLength, contextBytes);

    final digest = Blake2bDigest(
      digestSize: subkeyLength,
      key: masterKey,
      salt: salt,
      personalization: personal,
    );
    final out = Uint8List(subkeyLength);
    digest.doFinal(out, 0);
    return out;
  }

  /// 26 characters of base32 over the first 130 bits of [mac].
  static String _base32Name(Uint8List mac) {
    final out = StringBuffer();
    var bits = 0;
    var value = 0;
    for (final byte in mac) {
      value = ((value << 8) | byte) & 0xffff;
      bits += 8;
      while (bits >= 5) {
        out.write(_base32Alphabet[(value >> (bits - 5)) & 31]);
        bits -= 5;
        if (out.length == 26) {
          return '$out.bin';
        }
      }
    }
    while (out.length < 26) {
      out.write(_base32Alphabet[0]);
    }
    return '$out.bin';
  }
}
