import 'dart:convert';
import '../l10n/app_locale.dart';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart'
    show Mac, SecretBox, SecretKey, Xchacha20;

import '../crypto/aes_kw.dart';
import '../crypto/key_derivation.dart';
import '../crypto/recovery_words.dart';

/// The KDF parameters stored inside a vault wrap (base64 salt, Argon2id cost).
class VaultKdf {
  const VaultKdf({
    required this.alg,
    required this.salt,
    required this.opslimit,
    required this.memlimit,
  });

  final String alg;
  final Uint8List salt;
  final int opslimit;
  final int memlimit;

  factory VaultKdf.fromJson(Map<String, Object?> json) => VaultKdf(
        alg: json['alg'] as String? ?? 'argon2id13',
        salt: decodeSodiumBase64(json['salt'] as String? ?? ''),
        opslimit: (json['opslimit'] as num?)?.toInt() ?? 3,
        memlimit: (json['memlimit'] as num?)?.toInt() ?? 64 * 1024 * 1024,
      );
}

/// Decode the base64 that libsodium writes.
///
/// `sodium.to_base64` defaults to the **URL-safe alphabet without padding**, so
/// `base64.decode` rejects it (or, worse, reads it as something else). Accept both
/// forms and restore the padding rather than assuming one.
Uint8List decodeSodiumBase64(String value) {
  var text = value.trim().replaceAll('-', '+').replaceAll('_', '/');
  final remainder = text.length % 4;
  if (remainder != 0) text = text.padRight(text.length + (4 - remainder), '=');
  return base64.decode(text);
}

/// One entry of `vault.wraps`: how the master key is protected.
class VaultWrap {
  const VaultWrap({
    required this.type,
    required this.nonce,
    required this.ciphertext,
    this.kdf,
  });

  /// `recovery` (12-word code) or `passphrase` (a typed password).
  final String type;
  final Uint8List nonce;
  final Uint8List ciphertext;
  final VaultKdf? kdf;

  factory VaultWrap.fromJson(Map<String, Object?> json) => VaultWrap(
        type: json['type'] as String? ?? '',
        nonce: decodeSodiumBase64(json['nonce'] as String? ?? ''),
        ciphertext: decodeSodiumBase64(json['ciphertext'] as String? ?? ''),
        kdf: json['kdf'] is Map
            ? VaultKdf.fromJson(Map<String, Object?>.from(json['kdf'] as Map))
            : null,
      );
}

/// `vault.bin` — the only plaintext file the protocol stores remotely.
///
/// It holds the master key wrapped one or more ways, so any of the user's
/// credentials (recovery code, passphrase) can unlock the same vault. The file is not
/// secret in itself: without the recovery code it yields nothing.
class VaultFile {
  const VaultFile({required this.version, required this.wrapAlg, required this.wraps});

  final int version;

  /// `AES-KW` on platforms with WebCrypto, `XCHACHA20-POLY1305` otherwise.
  final String wrapAlg;
  final List<VaultWrap> wraps;

  static const path = 'vault.bin';

  /// 桌面端 `KDF_DEFAULT` 的同一组代价：Argon2id13、3 轮、64 MiB。
  ///
  /// 手机新建 vault 时也用它，两个客户端造出来的文件才一样昂贵——参数是写在
  /// 文件里的，读的一方照着算，所以这里只是「新建时的默认值」。
  static const int defaultOpsLimit = 3;
  static const int defaultMemLimit = 64 * 1024 * 1024;

  factory VaultFile.parse(String source) {
    final Object? decoded;
    try {
      decoded = jsonDecode(source);
    } on FormatException {
      throw FormatException(tr('vault.bin 不是有效的 JSON'));
    }
    if (decoded is! Map) {
      throw FormatException(tr('vault.bin 顶层不是对象'));
    }
    final wraps = decoded['wraps'];
    if (wraps is! List || wraps.isEmpty) {
      throw FormatException(tr('vault.bin 里没有可用的密钥包装'));
    }
    return VaultFile(
      version: (decoded['version'] as num?)?.toInt() ?? 1,
      wrapAlg: decoded['wrapAlg'] as String? ?? 'AES-KW',
      wraps: [
        for (final wrap in wraps)
          if (wrap is Map) VaultWrap.fromJson(Map<String, Object?>.from(wrap)),
      ],
    );
  }


  /// 造一份 KDF 参数：盐每次随机；代价优先沿用 [template]（已有文件里写着的那份），
  /// 没有模板就用调用方给的、或者桌面端的默认值。
  static Map<String, Object?> _kdfParams({
    required Random rng,
    Map<String, Object?>? template,
    int? opsLimit,
    int? memLimit,
  }) {
    final salt = Uint8List.fromList(
        List<int>.generate(saltLength, (_) => rng.nextInt(256)));
    return <String, Object?>{
      'alg': template?['alg'] ?? 'argon2id13',
      'salt': base64Encode(salt),
      'opslimit': template?['opslimit'] ?? opsLimit ?? defaultOpsLimit,
      'memlimit': template?['memlimit'] ?? memLimit ?? defaultMemLimit,
    };
  }

  /// 用一道 KEK 把 [masterKey] 包起来，返回 `vault.wraps` 里的一项。
  ///
  /// 三个调用方（新建、设主口令、换 12 词）只差「用什么派生 KEK」，包法必须
  /// 一模一样：AES-KW 是桌面端 WebCrypto 那一条，别的算法这里做不出来。
  static Future<Map<String, Object?>> _wrapMasterKey({
    required String type,
    required String kekInput,
    required Uint8List masterKey,
    required Map<String, Object?> kdf,
    required String wrapAlg,
    required String unsupported,
  }) async {
    if (wrapAlg != 'AES-KW') {
      throw FormatException(unsupported);
    }
    final kek = await KeyDerivation.deriveMasterKey(
      passphrase: kekInput,
      salt: decodeSodiumBase64(kdf['salt'] as String),
      opsLimit: (kdf['opslimit'] as num).toInt(),
      memLimit: (kdf['memlimit'] as num).toInt(),
    );
    final wrapped = AesKeyWrap.wrap(kek: kek, plain: masterKey);
    return <String, Object?>{
      'type': type,
      'kdf': kdf,
      'nonce': '',
      'ciphertext': base64Encode(wrapped),
    };
  }

  /// 用一个新的主口令重新包住主密钥，返回新的 `vault.bin` JSON。
  ///
  /// 主密钥不变，所以网盘上的任务文件一个字节都不用重传——变的只是「打开它的
  /// 那把锁」。12 词那一份保持不动，两把钥匙同时有效。
  ///
  /// 参数（Argon2id 的代价、内存）沿用原来那份 wrap 的，和重新生成恢复码一致。
  static Future<String> setPassphrase({
    required Map<String, Object?> raw,
    required Uint8List masterKey,
    required String passphrase,
    Random? random,
  }) async {
    if (passphrase.trim().length < 8) {
      throw FormatException(tr('主口令至少 8 个字符'));
    }
    final rng = random ?? Random.secure();
    final wraps = (raw['wraps'] as List?) ?? const <Object?>[];

    Map<String, Object?>? template;
    for (final wrap in wraps) {
      if (wrap is Map && wrap['kdf'] is Map) {
        template = Map<String, Object?>.from(wrap['kdf'] as Map);
        break;
      }
    }

    final nextWrap = await _wrapMasterKey(
      type: 'passphrase',
      kekInput: passphrase.trim(),
      masterKey: masterKey,
      kdf: _kdfParams(rng: rng, template: template),
      wrapAlg: raw['wrapAlg'] as String? ?? 'AES-KW',
      unsupported: tr('这台设备不支持 XCHACHA20-POLY1305 包装，请在另一台设备上设置主口令'),
    );

    return jsonEncode(<String, Object?>{
      ...raw,
      'wraps': <Object?>[
        for (final wrap in wraps)
          if (!(wrap is Map && wrap['type'] == 'passphrase')) wrap,
        nextWrap,
      ],
    });
  }

  /// The wrap unlocked by the recovery code, if the vault has one.
  VaultWrap? get recoveryWrap {
    for (final wrap in wraps) {
      if (wrap.type == 'recovery') return wrap;
    }
    return null;
  }

  /// 用一个新的 12 词恢复码重新包住主密钥，返回新的词和新的 `vault.bin` JSON。
  ///
  /// 手机自己也能做这件事：恢复码只在创建时显示过一次，之后谁也取不回来；手机
  /// 换了、或者这把钥匙根本打不开网盘上的文件时，「重新生成一份」是唯一出路。
  /// 主密钥不变，所以已经同步过的数据不用重传——变的只是打开它的那把钥匙。
  ///
  /// 参数（Argon2id 的代价、内存）沿用原来那份 wrap 的：不同设备的默认值可能
  /// 不一样，照抄原来的最省事，也最容易在另一台机器上算出来。
  static Future<({List<String> words, String vaultJson})> regenerateRecovery({
    required Map<String, Object?> raw,
    required Uint8List masterKey,
    Random? random,
  }) async {
    final rng = random ?? Random.secure();
    final words = RecoveryWords.generate(rng);
    final wraps = (raw['wraps'] as List?) ?? const <Object?>[];

    Map<String, Object?>? template;
    for (final wrap in wraps) {
      if (wrap is Map && wrap['kdf'] is Map) {
        template = Map<String, Object?>.from(wrap['kdf'] as Map);
        break;
      }
    }

    final nextWrap = await _wrapMasterKey(
      type: 'recovery',
      kekInput: RecoveryWords.kekInput(words),
      masterKey: masterKey,
      kdf: _kdfParams(rng: rng, template: template),
      wrapAlg: raw['wrapAlg'] as String? ?? 'AES-KW',
      unsupported: tr('这台设备不支持 XCHACHA20-POLY1305 包装，请在另一台设备上生成'),
    );

    return (
      words: words,
      vaultJson: jsonEncode(<String, Object?>{
        ...raw,
        'wraps': <Object?>[
          for (final wrap in wraps)
            if (!(wrap is Map && wrap['type'] == 'recovery')) wrap,
          nextWrap,
        ],
      }),
    );
  }

  /// 凭空创建第一份 `vault.bin`：同一把主密钥用口令和 12 词各包一份。
  ///
  /// 桌面端的 `createVault(passphrase)` 就是这个做法：**随机**生成 32 字节主密钥，
  /// 而不是从口令推导。口令和 12 词只是两把「开锁的钥匙」，所以以后换口令、
  /// 重新生成 12 词，网盘上已经同步的数据一个字节都不用动。
  ///
  /// 网盘还空着的时候由手机来做这一步，手机就能当第一台设备。写出来的文件格式
  /// 和桌面端那份一模一样（`version` / `createdAt` / `wrapAlg` / `wraps`），
  /// 两份 wrap 都是 AES-KW，WebCrypto 和 PointyCastle 都认得。
  ///
  /// [opsLimit] / [memLimit] 只在新建时决定，存进文件；别人读的是文件里的值。
  static Future<({List<String> words, String vaultJson})> create({
    required String passphrase,
    required Uint8List masterKey,
    String label = '',
    Random? random,
    int opsLimit = defaultOpsLimit,
    int memLimit = defaultMemLimit,
  }) async {
    if (passphrase.trim().length < 8) {
      throw FormatException(tr('主口令至少 8 个字符'));
    }
    if (masterKey.length != KeyDerivation.masterKeyLength) {
      throw ArgumentError.value(
          masterKey.length, 'masterKey', 'must be 32 bytes');
    }
    final rng = random ?? Random.secure();
    final words = RecoveryWords.generate(rng);
    const wrapAlg = 'AES-KW';

    // 新文件没有模板可抄：代价用调用方给的（默认就是桌面端那组）。
    final passphraseWrap = await _wrapMasterKey(
      type: 'passphrase',
      kekInput: passphrase.trim(),
      masterKey: masterKey,
      kdf: _kdfParams(rng: rng, opsLimit: opsLimit, memLimit: memLimit),
      wrapAlg: wrapAlg,
      unsupported: tr('这台设备不支持 XCHACHA20-POLY1305 包装，请在另一台设备上创建'),
    );
    final recoveryWrap = await _wrapMasterKey(
      type: 'recovery',
      kekInput: RecoveryWords.kekInput(words),
      masterKey: masterKey,
      kdf: _kdfParams(rng: rng, opsLimit: opsLimit, memLimit: memLimit),
      wrapAlg: wrapAlg,
      unsupported: tr('这台设备不支持 XCHACHA20-POLY1305 包装，请在另一台设备上创建'),
    );

    return (
      words: words,
      vaultJson: jsonEncode(<String, Object?>{
        'version': 1,
        'createdAt': DateTime.now().millisecondsSinceEpoch,
        'wrapAlg': wrapAlg,
        'label': label,
        'wraps': <Object?>[passphraseWrap, recoveryWrap],
      }),
    );
  }

  /// Argon2id 的盐长度，和桌面端一致。
  static const int saltLength = 16;

  /// The wrap unlocked by the passphrase the user typed when creating the vault.
  ///
  /// The desktop writes **both** wraps into the same `vault.bin`, so a vault created
  /// there can be opened either way. Accepting only the recovery code would lock the
  /// phone out of a vault whose owner never wrote the words down.
  VaultWrap? get passphraseWrap {
    for (final wrap in wraps) {
      if (wrap.type == 'passphrase') return wrap;
    }
    return null;
  }

  /// Rebuild the exact string the desktop feeds to Argon2id.
  ///
  /// The 12 words are ASCII and joined by `-`, so the NFKC normalisation the
  /// TypeScript client applies is a no-op here; a non-ASCII recovery code is not
  /// possible because the word list is fixed.
  static String recoveryPassphrase(List<String> words) =>
      'remindsync:recovery:v1:${words.join('-')}';

  /// Unwrap the master key with the recovery code.
  ///
  /// Throws [FormatException] with a readable reason when the code is wrong or the
  /// vault uses a wrap this client cannot open.
  static Future<Uint8List> unlockWithRecovery({
    required VaultFile vault,
    required String recoveryCode,
  }) async {
    final words = RecoveryWords.normalize(recoveryCode);
    if (!RecoveryWords.isWellFormed(words)) {
      throw FormatException(tr('同步密钥不是 12 个有效单词'));
    }
    final wrap = vault.recoveryWrap;
    if (wrap == null) {
      throw FormatException(tr('这份数据没有 12 词密钥，只能用创建时设的密码打开'));
    }
    final kdf = _kdfOf(wrap);
    final kek = await KeyDerivation.deriveMasterKey(
      passphrase: recoveryPassphrase(words),
      salt: kdf.salt,
      opsLimit: kdf.opslimit,
      memLimit: kdf.memlimit,
    );
    return _open(vault: vault, kek: kek, wrap: wrap);
  }

  /// Unwrap the master key with the passphrase typed when the vault was created.
  ///
  /// The TypeScript client normalises the passphrase with NFKC before feeding Argon2id.
  /// Dart's core library has no NFKC, so this passes the text through unchanged — which
  /// is correct for ASCII and for every passphrase a keyboard produces without unusual
  /// Unicode composition, and is called out here rather than silently assumed.
  static Future<Uint8List> unlockWithPassphrase({
    required VaultFile vault,
    required String passphrase,
  }) async {
    final wrap = vault.passphraseWrap;
    if (wrap == null) {
      throw FormatException(tr('这份数据没有密码锁，请用 12 词同步密钥打开'));
    }
    final kdf = _kdfOf(wrap);
    final kek = await KeyDerivation.deriveMasterKey(
      passphrase: passphrase,
      salt: kdf.salt,
      opsLimit: kdf.opslimit,
      memLimit: kdf.memlimit,
    );
    return _open(vault: vault, kek: kek, wrap: wrap);
  }

  /// Pick the path from what the user typed.
  ///
  /// A vault created by the desktop carries both wraps, so the same field can accept
  /// either. A well-formed 12-word code is unambiguous: the word list is fixed and the
  /// checksum makes a false positive implausible, while a passphrase that happens to be
  /// twelve valid list words is a passphrase that also equals a recovery code.
  static Future<Uint8List> unlockWithCredential({
    required VaultFile vault,
    required String credential,
  }) {
    final words = RecoveryWords.normalize(credential);
    if (RecoveryWords.isWellFormed(words)) {
      return unlockWithRecovery(vault: vault, recoveryCode: credential);
    }
    return unlockWithPassphrase(vault: vault, passphrase: credential);
  }

  static VaultKdf _kdfOf(VaultWrap wrap) {
    final kdf = wrap.kdf;
    if (kdf == null) {
      throw FormatException(tr('同步密钥缺少密钥派生参数'));
    }
    return kdf;
  }

  static Future<Uint8List> _open({
    required VaultFile vault,
    required Uint8List kek,
    required VaultWrap wrap,
  }) async {
    if (vault.wrapAlg == 'AES-KW') {
      return AesKeyWrap.unwrap(kek: kek, wrapped: wrap.ciphertext);
    }
    if (vault.wrapAlg == 'XCHACHA20-POLY1305') {
      // libsodium's AEAD output is ciphertext||tag; `cryptography` wants them split.
      final box = wrap.ciphertext;
      if (box.length <= 16) {
        throw FormatException(tr('同步密钥密文太短'));
      }
      final algorithm = Xchacha20.poly1305Aead();
      final plain = await algorithm.decrypt(
        SecretBox(
          box.sublist(0, box.length - 16),
          nonce: wrap.nonce,
          mac: Mac(box.sublist(box.length - 16)),
        ),
        secretKey: SecretKey(kek),
      );
      return Uint8List.fromList(plain);
    }
    throw FormatException(tr('不支持的包装算法：{alg}',
        args: {'alg': '${vault.wrapAlg}'}));
  }
}
