import 'dart:convert';

import 'preferences.dart';
import '../sync/sync_settings.dart';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';


/// 全功能试用天数。到期之后：本地待办照常，同步和外观自定义需要激活。
const int kTrialDays = 3;

/// 会员状态。
enum Entitlement {
  /// 试用期内：全功能。
  trial,

  /// 试用到期且未激活：本地可用，同步 / 外观自定义不可用。
  free,

  /// 已激活：永久全功能。
  licensed,
}

/// 同步是否需要激活。
///
/// **开卖前把它改成 true**（这是唯一需要改的地方）：
///   · false：所有人都能同步（现在的状态，你自己和家人朋友用不受影响）
///   · true ：未激活 → 不同步网盘；本地待办、提醒、日历照常可用
///
/// 改完两端各发一版，未激活的用户会在同步状态里看到「未激活 · 去激活」。
/// 当前为 true：试用到期且未激活 → 外观回默认、强提醒降级为普通通知、
/// 同步入口不出现；本地待办、提醒、日历、搜索、备份照常可用。
const bool kRequireLicenseForSync = true;

/// 一次授权判定：把「当前是什么状态」和「这道闸门开不开」分开。
///
/// [enforced] 对应 [kRequireLicenseForSync]：现在是 true（收费门槛生效）。
/// 判定本身是纯的——测试可以直接构造一个 [Entitlement.free] 的策略来验证
/// 行为，不必去改那个编译期常量。
class LicensePolicy {
  const LicensePolicy({
    required this.entitlement,
    this.loaded = true,
    this.enforced = kRequireLicenseForSync,
  });

  final Entitlement entitlement;

  /// 授权状态是否已经从本地读出来了。
  final bool loaded;

  /// 收费闸门开不开。
  final bool enforced;

  /// 全功能（同步、外观自定义、强提醒）能不能用：试用期或已激活。
  bool get fullAccess => entitlement != Entitlement.free;

  /// 同步能不能真的跑。
  bool get syncAllowed => !enforced || fullAccess;

  /// 同步相关的**界面**是否该出现（顶栏云图标、设置里的「同步」卡片）。
  ///
  ///   · 试用到期且没激活时，同步相关的东西**根本不出现**——不是灰掉，也不是
  ///     点了再弹一句「去激活」；
  ///   · 授权还没从本地读出来时也先不出现：否则过期用户会先看到一眼、再消失。
  bool get syncUiVisible => !enforced || (loaded && fullAccess);

  /// 顶栏那朵云（同步入口）要不要出现：同步 UI 可见，并且保存过一份填全的
  /// 网盘设置。
  bool syncEntryVisible(SyncSettings settings) =>
      syncUiVisible && settings.isComplete;

  /// 强提醒（到点全屏）能不能用。
  bool get strongReminderAllowed => !enforced || fullAccess;

  /// 外观自定义（主题颜色、底部栏样式、圆角、密度、字号、背景）能不能用。
  bool get appearanceAllowed => !enforced || fullAccess;
}

/// 当前授权策略。
///
/// 所有「按授权决定能不能用 / 出不出现」的地方都读这里，别各写一套条件。
LicensePolicy get licensePolicy => LicenseStore.instance.policy;

/// 同步能不能用：没开闸门，或者已经激活。
bool get syncAllowed => licensePolicy.syncAllowed;

/// 同步相关的**界面**是否该出现（顶栏云图标、设置里的「同步」卡片）。
bool get syncUiVisible => licensePolicy.syncUiVisible;

/// 顶栏那朵云（同步入口）要不要出现。
///
/// 除了 [syncUiVisible]，还要求「保存过一份填全的网盘设置」：
///   · [SyncSettings.isComplete]：地址 / 账号 / 应用密码都填了；
///   · 传进来的 [settings] 永远是 `SyncSettingsStore` 里**存下来的那一份**，
///     表单里刚打的字没点「保存」之前不会跑到这里——所以「填了但没保存」时
///     图标不出现，保存成功之后才出现。
///
/// 设置里的「同步」卡片不受这一条限制：那是用户第一次填网盘信息的地方，
/// 藏起来就再也没地方配了。
bool syncEntryVisible(SyncSettings settings) =>
    licensePolicy.syncEntryVisible(settings);

/// 强提醒（到点全屏）是不是会员功能。
bool get strongReminderAllowed => licensePolicy.strongReminderAllowed;

/// 外观自定义（主题颜色、底部栏样式、圆角、密度、字号、背景）是不是会员功能。
bool get appearanceAllowed => licensePolicy.appearanceAllowed;

/// 内置公钥（raw 32 字节，Base64）。由 `tools/gen-license-keys.mjs` 生成。
///
/// 它和电脑端 `src/core/license.ts` 里的那一条必须是**同一个**，
/// 否则一边能激活、另一边不行。
const String licensePublicKeyB64 = 'MAZUfyo61bQD73vMm1IxyFZ16XTs/9ZWbEXGdOZDcnw=';

/// 激活失败的原因。界面按这个码选文案，不显示技术细节。
enum LicenseErrorCode {
  format,
  version,
  product,
  payload,
  signature,

  /// 订单号后 6 位对不上：多半是拿了别人的码。
  order,
}

class LicenseError implements Exception {
  const LicenseError(this.code, this.detail);

  final LicenseErrorCode code;
  final String detail;

  /// 给界面用的错误键（与桌面端 `license.err.*` 对齐）。
  String get messageKey {
    switch (code) {
      case LicenseErrorCode.format:
        return '激活码格式不正确，请检查后重试';
      case LicenseErrorCode.version:
        return '该激活码版本不受支持，请升级软件或联系客服';
      case LicenseErrorCode.product:
        return '该激活码不适用于本软件';
      case LicenseErrorCode.payload:
        return '激活码内容损坏，请联系客服';
      case LicenseErrorCode.signature:
        return '激活码无效或已被篡改';
      case LicenseErrorCode.order:
        return '订单号对不上：请填购买时的爱发电订单号后 6 位';
    }
  }

  @override
  String toString() => 'LicenseError(${code.name})';
}

/// 验签通过后的许可信息。
class LicenseInfo {
  const LicenseInfo({
    required this.licenseId,
    required this.maxDevices,
    required this.issuedAt,
    this.email,
    this.note,
  });

  final String licenseId;
  final int maxDevices;
  final String issuedAt;
  final String? email;
  final String? note;

  /// 只显示前 8 位：够核对，又不容易被截图复用。
  String get shortId => licenseId.length <= 8 ? licenseId : licenseId.substring(0, 8);
  String get issuedDay => issuedAt.length >= 10 ? issuedAt.substring(0, 10) : issuedAt;
}

/// 离线激活码（爱发电买断码）。
///
/// 格式与电脑端完全一致：`RSYNC1.<base64url(payload)>.<base64url(签名)>`。
/// 验签只用内置公钥在本地算，不联网、不查设备数。
class LicenseStore extends ChangeNotifier {
  LicenseStore._();

  static final LicenseStore instance = LicenseStore._();

  static const String _codeKey = 'license_code';
  static const String _atKey = 'license_activated_at';
  static const String _trialKey = 'license_trial_started_at';

  LicenseInfo? _info;
  bool _loaded = false;
  DateTime? _trialStartedAt;

  /// 测试用：直接锚定的授权状态与闸门，不读本地、不看真实日期。
  ///
  /// 生产代码永远不写这两个字段（见 [debugSetAccess]）。测试需要构造
  /// 「过期 / 已激活」时用它，把「授权状态」和 [kRequireLicenseForSync]
  /// 这个交付期常量解耦。
  Entitlement? _debugEntitlement;
  bool? _debugEnforced;

  LicenseInfo? get info => _info;
  bool get activated => _info != null;
  bool get loaded => _loaded;

  /// 试用开始的本地时间（首次运行时写入）。
  DateTime? get trialStartedAt => _trialStartedAt;

  /// 试用还剩几天：3 → 0。已激活时没有意义，返回 0。
  int get trialDaysLeft {
    if (activated) return 0;
    final start = _trialStartedAt;
    if (start == null) return kTrialDays;
    final passed = DateTime.now().difference(start).inHours;
    final left = kTrialDays - (passed / 24).floor();
    return left < 0 ? 0 : left;
  }

  /// 当前能用到什么。
  Entitlement get entitlement => _debugEntitlement ?? _computedEntitlement;

  Entitlement get _computedEntitlement {
    if (activated) return Entitlement.licensed;
    return trialDaysLeft > 0 ? Entitlement.trial : Entitlement.free;
  }

  /// 收费闸门现在开不开。
  bool get enforcementEnabled => _debugEnforced ?? kRequireLicenseForSync;

  /// 当前授权策略：同步 / 强提醒 / 外观都读它。
  LicensePolicy get policy => LicensePolicy(
        entitlement: entitlement,
        loaded: _loaded,
        enforced: enforcementEnabled,
      );

  /// 全功能（同步、外观自定义）能不能用：试用期或已激活。
  bool get fullAccess => policy.fullAccess;

  /// 测试用：直接指定授权状态与闸门。
  ///
  /// 只给测试调用；生产代码不要用（真实状态来自 [load] / [activate]）。
  @visibleForTesting
  void debugSetAccess({
    required Entitlement entitlement,
    bool loaded = true,
    bool? enforced,
  }) {
    _debugEntitlement = entitlement;
    _debugEnforced = enforced;
    _loaded = loaded;
    notifyListeners();
  }

  /// 测试用：清掉 [debugSetAccess] 锚定的状态。
  @visibleForTesting
  void debugClearAccess() {
    _debugEntitlement = null;
    _debugEnforced = null;
    _info = null;
    notifyListeners();
  }

  /// 测试用：直接给一份许可信息（配合 [debugSetAccess] 用）。
  ///
  /// 生产代码只有 [activate] 验签通过才会拿到 [LicenseInfo]；测试只想验
  /// 「已激活的页面长什么样」，不必真的造一份签过名的激活码。
  @visibleForTesting
  void debugSetInfo(LicenseInfo? info) {
    _info = info;
    notifyListeners();
  }

  /// 启动时读一次：只存原文，每次重新验签，手改文件伪造不出已激活。
  Future<void> load() async {
    try {
      final code = await PrefsBackend.read(_codeKey);
      if (code == null || code.trim().isEmpty) {
        _info = null;
      } else {
        _info = await verifyLicense(code);
      }
    } on Object catch (error) {
      // 码坏了 / 存储读不出来：当作未激活，绝不把异常抛给界面。
      debugPrint('license load failed: $error');
      _info = null;
    }
    await _ensureTrialStarted();
    _loaded = true;
    notifyListeners();
  }

  /// 第一次运行就写下试用起点：之后无论如何都按这个时间算。
  Future<void> _ensureTrialStarted() async {
    final raw = await PrefsBackend.read(_trialKey);
    if (raw != null) {
      _trialStartedAt = DateTime.tryParse(raw);
      if (_trialStartedAt != null) return;
    }
    final now = DateTime.now();
    await PrefsBackend.write(_trialKey, now.toIso8601String());
    _trialStartedAt = now;
  }

  /// 输入激活码：验签通过才落盘。
  Future<LicenseInfo> activate(String code, {String? orderTail}) async {
    final info = await verifyLicense(code, orderTail: orderTail);
    final stored = code.trim();
    await PrefsBackend.write(_codeKey, stored);
    await PrefsBackend.write(_atKey, DateTime.now().toUtc().toIso8601String());
    // 写完立刻读回来确认：存不住的话，用户「激活成功、重启又变未激活」，
    // 那种失败比当场报错难受得多。
    final check = await PrefsBackend.read(_codeKey);
    if (check == null || check.trim() != stored) {
      throw const LicenseError(
        LicenseErrorCode.payload,
        'license code did not persist',
      );
    }
    _info = info;
    _loaded = true;
    notifyListeners();
    return info;
  }

  Future<void> deactivate() async {
    await PrefsBackend.write(_codeKey, '');
    await PrefsBackend.write(_atKey, '');
    _info = null;
    notifyListeners();
  }
}

/// base64url 解码（补回 padding）。
Uint8List _fromB64Url(String text) {
  final normalized = text.replaceAll('-', '+').replaceAll('_', '/');
  final pad = (4 - normalized.length % 4) % 4;
  return base64Decode(normalized + '=' * pad);
}

/// 离线验签：段数 → 前缀 → 解码 → JSON → 字段 → 签名。
///
/// [publicKeyB64] 只在测试里替换，产品代码用内置公钥。
Future<LicenseInfo> verifyLicense(
  String code, {
  String? publicKeyB64,
  String? orderTail,
}) async {
  final trimmed = code.trim();
  if (trimmed.isEmpty) throw const LicenseError(LicenseErrorCode.format, 'empty');

  final parts = trimmed.split('.');
  if (parts.length != 3) throw const LicenseError(LicenseErrorCode.format, 'segments');
  if (parts[0] != 'RSYNC1') throw const LicenseError(LicenseErrorCode.version, 'prefix');

  final Uint8List payloadBytes;
  final Uint8List signatureBytes;
  try {
    payloadBytes = _fromB64Url(parts[1]);
    signatureBytes = _fromB64Url(parts[2]);
  } on Object {
    throw const LicenseError(LicenseErrorCode.format, 'base64');
  }

  final Map<String, Object?> payload;
  try {
    final decoded = jsonDecode(utf8.decode(payloadBytes));
    if (decoded is! Map) throw const FormatException('not an object');
    payload = Map<String, Object?>.from(decoded);
  } on Object {
    throw const LicenseError(LicenseErrorCode.payload, 'json');
  }

  if (payload['v'] != 1) throw const LicenseError(LicenseErrorCode.version, 'payload version');
  if (payload['product'] != 'RemindSync') {
    throw const LicenseError(LicenseErrorCode.product, 'product');
  }

  final licenseId = payload['license_id'];
  final maxDevices = payload['max_devices'];
  final issuedAt = payload['issued_at'];
  if (licenseId is! String ||
      licenseId.length < 8 ||
      maxDevices is! num ||
      issuedAt is! String) {
    throw const LicenseError(LicenseErrorCode.payload, 'required fields');
  }

  final algorithm = Ed25519();
  final publicKey = SimplePublicKey(
    _fromB64Url(publicKeyB64 ?? licensePublicKeyB64),
    type: KeyPairType.ed25519,
  );
  final ok = await algorithm.verify(
    payloadBytes,
    signature: Signature(signatureBytes, publicKey: publicKey),
  );
  if (!ok) throw const LicenseError(LicenseErrorCode.signature, 'verify failed');

  // 订单号校验只对「码里写了订单号」的批次生效（线下熟客单用）。
  // 默认生成的码不带订单号——软件不联网，要求买家报订单号并不现实。
  final expectedTail = payload['order_tail'];
  if (expectedTail is String && expectedTail.isNotEmpty) {
    final given = (orderTail ?? '').trim().toUpperCase();
    if (given.isNotEmpty && given != expectedTail.toUpperCase()) {
      throw const LicenseError(LicenseErrorCode.order, 'order tail mismatch');
    }
  }

  return LicenseInfo(
    licenseId: licenseId,
    maxDevices: maxDevices.toInt(),
    issuedAt: issuedAt,
    email: payload['email'] is String ? payload['email'] as String : null,
    note: payload['note'] is String ? payload['note'] as String : null,
  );
}
