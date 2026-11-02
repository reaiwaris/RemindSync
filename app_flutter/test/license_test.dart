import 'package:flutter_test/flutter_test.dart';
import 'package:cryptography/cryptography.dart';
import 'dart:convert';
import 'package:remindsync/data/license.dart';

/// 测试里自己生成一对 Ed25519 密钥来签码，避免依赖真实私钥。
Future<({String code, String pubB64})> _issue(
  Map<String, Object?> payload,
  KeyPair keyPair,
) async {
  final json = jsonEncode(payload);
  final bytes = utf8.encode(json);
  final signature = await Ed25519().sign(bytes, keyPair: keyPair);
  final b64url = (List<int> data) =>
      base64Url.encode(data).replaceAll('=', '');
  final code = 'RSYNC1.${b64url(bytes)}.${b64url(signature.bytes)}';
  final publicKey = await keyPair.extractPublicKey();
  final bytesList = (publicKey as SimplePublicKey).bytes;
  return (code: code, pubB64: base64.encode(bytesList));
}

void main() {
  test('段数不对 / 前缀不对 → 格式与版本错误', () async {
    await expectLater(
      verifyLicense(''),
      throwsA(isA<LicenseError>().having((e) => e.code, 'code', LicenseErrorCode.format)),
    );
    await expectLater(
      verifyLicense('RSYNC2.a.b'),
      throwsA(isA<LicenseError>().having((e) => e.code, 'code', LicenseErrorCode.version)),
    );
  });

  test('产品不对 → E_PRODUCT', () async {
    final keyPair = await Ed25519().newKeyPair();
    final issued = await _issue(
      {
        'v': 1,
        'product': 'OtherApp',
        'license_id': '550e8400-e29b-41d4-a716-446655440000',
        'max_devices': 10,
        'issued_at': '2026-10-28T00:00:00Z',
      },
      keyPair,
    );
    await expectLater(
      verifyLicense(issued.code, publicKeyB64: issued.pubB64),
      throwsA(isA<LicenseError>().having((e) => e.code, 'code', LicenseErrorCode.product)),
    );
  });

  test('签名正确时能拿到许可信息', () async {
    final keyPair = await Ed25519().newKeyPair();
    final issued = await _issue(
      {
        'v': 1,
        'product': 'RemindSync',
        'license_id': '550e8400-e29b-41d4-a716-446655440000',
        'max_devices': 10,
        'issued_at': '2026-10-28T00:00:00Z',
        'email': 'a@b.com',
      },
      keyPair,
    );
    final info = await verifyLicense(
      issued.code,
      publicKeyB64: issued.pubB64,
    );
    expect(info.licenseId, '550e8400-e29b-41d4-a716-446655440000');
    expect(info.maxDevices, 10);
    expect(info.email, 'a@b.com');
    expect(info.shortId, '550e8400');
  });

  test('payload 被改过 → 签名对不上', () async {
    final keyPair = await Ed25519().newKeyPair();
    final issued = await _issue(
      {
        'v': 1,
        'product': 'RemindSync',
        'license_id': '550e8400-e29b-41d4-a716-446655440000',
        'max_devices': 10,
        'issued_at': '2026-10-28T00:00:00Z',
      },
      keyPair,
    );
    final parts = issued.code.split('.');
    final payload = jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))))
        as Map<String, Object?>;
    payload['license_id'] = '650e8400-e29b-41d4-a716-446655440000';
    final tampered = base64Url.encode(utf8.encode(jsonEncode(payload))).replaceAll('=', '');
    final code = '${parts[0]}.$tampered.${parts[2]}';

    await expectLater(
      verifyLicense(code, publicKeyB64: issued.pubB64),
      throwsA(isA<LicenseError>().having((e) => e.code, 'code', LicenseErrorCode.signature)),
    );
  });

  test('带订单号的码：订单号对不上就拒绝', () async {
    final keyPair = await Ed25519().newKeyPair();
    final issued = await _issue(
      {
        'v': 1,
        'product': 'RemindSync',
        'license_id': '550e8400-e29b-41d4-a716-446655440000',
        'max_devices': 10,
        'issued_at': '2026-10-28T00:00:00Z',
        'order_tail': 'ABC123',
      },
      keyPair,
    );

    await expectLater(
      verifyLicense(issued.code, publicKeyB64: issued.pubB64, orderTail: 'XXXXXX'),
      throwsA(isA<LicenseError>().having((e) => e.code, 'code', LicenseErrorCode.order)),
    );

    final ok = await verifyLicense(
      issued.code,
      publicKeyB64: issued.pubB64,
      orderTail: 'abc123',
    );
    expect(ok.licenseId, '550e8400-e29b-41d4-a716-446655440000');
  });
}
