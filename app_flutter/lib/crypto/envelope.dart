/// The RemindSync file envelope.
///
/// This is a byte-for-byte port of the format used by the web client
/// (`src/core/crypto.ts`) and the native Android client (`Crypto.kt`):
///
///     [0]      version = 1
///     [1]      flags (bit 0 = gzip; this implementation never sets it)
///     [2..26]  XChaCha20-Poly1305 nonce (24 random bytes)
///     [26..]   ciphertext || Poly1305 tag (16 bytes)
///
/// The associated data is the first 26 bytes (version, flags and nonce). The
/// plaintext frame is `uint32 length || payload || zero padding`; when padding
/// is enabled the *whole envelope* is padded to a multiple of 4096 bytes, so
/// the stored size does not reveal the payload length.
///
/// **The length prefix is big-endian**, because that is what the desktop writes
/// and the desktop is the client both other clients have to talk to. The phone
/// used to write it little-endian, which meant the two could not read each
/// other's files at all. Reading accepts both orders, so files written by the
/// older phone build — and by the Android client, which also writes
/// little-endian — still open.
///
/// Deviations / implementation notes:
///  * No compression is performed (`flags` is always 0), as required for this
///    client. Incoming files with the gzip bit are still decrypted and
///    gunzipped — with `dart:io`'s codec on phones / desktop and
///    `package:archive` on the web (see `gzip_codec.dart`).
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import 'gzip_codec.dart';

/// Seals and opens RemindSync envelopes.
///
/// The class is a namespace: it is never instantiated.
class Envelope {
  Envelope._();

  /// Envelope format version written by this implementation.
  static const int version = 1;

  /// Flag bit meaning "the frame payload is gzip-compressed".
  static const int flagGzip = 0x01;

  static const int nonceLength = 24;
  static const int tagLength = 16;

  /// Version + flags + nonce.
  static const int headerLength = 2 + nonceLength;

  /// Every padded envelope is a multiple of this many bytes.
  static const int padBlock = 4096;

  static final Cipher _cipher = Xchacha20.poly1305Aead();

  /// Seals [plaintext] under [key].
  ///
  /// [key] must be 32 bytes. With [pad] enabled (the default) the returned
  /// envelope length is a multiple of [padBlock]; with it disabled the envelope
  /// is the unpadded wire form, which is useful for test vectors.
  static Future<Uint8List> seal({
    required Uint8List key,
    required Uint8List plaintext,
    bool pad = true,
  }) async {
    _checkKey(key);

    // Compression is deliberately not implemented: flags stays 0.
    final payload = plaintext;
    var frameLength = 4 + payload.length;
    if (pad) {
      final total = headerLength + frameLength + tagLength;
      final target =
          math.max(padBlock, ((total + padBlock - 1) ~/ padBlock) * padBlock);
      frameLength = target - headerLength - tagLength;
    }
    if (frameLength < 4 + payload.length) {
      throw StateError('invalid envelope size: $frameLength');
    }

    final frame = Uint8List(frameLength);
    ByteData.sublistView(frame).setUint32(0, payload.length, Endian.big);
    frame.setRange(4, 4 + payload.length, payload);

    final nonce = _cipher.newNonce();
    final header = Uint8List(headerLength);
    header[0] = version;
    header[1] = 0;
    header.setRange(2, headerLength, nonce);

    final box = await _cipher.encrypt(
      frame,
      secretKey: SecretKey(key),
      nonce: nonce,
      aad: header,
    );

    final mac = box.mac.bytes;
    final out = Uint8List(headerLength + box.cipherText.length + mac.length);
    out.setRange(0, headerLength, header);
    out.setRange(headerLength, headerLength + box.cipherText.length,
        box.cipherText);
    out.setRange(headerLength + box.cipherText.length, out.length, mac);
    return out;
  }

  /// Opens [envelope] with [key] and returns the original plaintext.
  ///
  /// Throws [FormatException] when the envelope is structurally invalid,
  /// [ArgumentError] for a wrong-length key, and
  /// [SecretBoxAuthenticationError] when the tag does not verify (a tampered
  /// envelope or the wrong key).
  static Future<Uint8List> open({
    required Uint8List key,
    required Uint8List envelope,
  }) async {
    _checkKey(key);
    if (envelope.length < headerLength + tagLength) {
      throw const FormatException('envelope too short');
    }
    if (envelope[0] != version) {
      throw FormatException('unknown envelope version ${envelope[0]}');
    }

    final flags = envelope[1];
    final nonce = Uint8List.sublistView(envelope, 2, headerLength);
    final cipherTextEnd = envelope.length - tagLength;
    final cipherText =
        Uint8List.sublistView(envelope, headerLength, cipherTextEnd);
    final mac = Uint8List.sublistView(envelope, cipherTextEnd);
    final header = Uint8List.sublistView(envelope, 0, headerLength);

    final frame = await _cipher.decrypt(
      SecretBox(cipherText, nonce: nonce, mac: Mac(mac)),
      secretKey: SecretKey(key),
      aad: header,
    );

    final frameBytes =
        frame is Uint8List ? frame : Uint8List.fromList(frame);
    if (frameBytes.length < 4) {
      throw const FormatException('frame too short');
    }
    final payloadLength = _payloadLength(frameBytes);
    final payload = Uint8List.sublistView(
      frameBytes,
      4,
      4 + payloadLength,
    );

    if ((flags & flagGzip) == 0) {
      return payload;
    }
    try {
      return gunzipBytes(payload);
    } on FormatException catch (error) {
      throw FormatException('gunzip failed: ${error.message}');
    } on Object catch (error) {
      throw FormatException('gunzip failed: $error');
    }
  }

  static void _checkKey(Uint8List key) {
    if (key.length != 32) {
      throw ArgumentError.value(key.length, 'key', 'must be 32 bytes');
    }
  }

  /// The length of the payload inside a decrypted frame.
  ///
  /// The prefix is written big-endian by the desktop and was written
  /// little-endian by the older phone build and the Android client. Both are
  /// accepted here: the order that produces a length the frame can hold is the
  /// right one, and the other order is almost always far too large to fit.
  static int _payloadLength(Uint8List frame) {
    final view = ByteData.sublistView(frame);
    final big = view.getUint32(0, Endian.big);
    if (big <= frame.length - 4) return big;
    final little = view.getUint32(0, Endian.little);
    if (little <= frame.length - 4) return little;
    throw FormatException('bad frame length $big');
  }
}
