/// 把图片存到手机上的原生桥：参数怎么传、失败时怎么收口。
library;

import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:remindsync/data/media_bridge.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('app.remindsync/media');
  final calls = <MethodCall>[];

  setUp(() {
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return 'saved';
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test('存图：把资产路径和文件名交给原生', () async {
    final result = await const MediaBridge().saveAssetImage(
      'assets/images/license-qr-light.png',
      displayName: 'RemindSync-license.png',
    );
    expect(result, 'saved');
    expect(calls, hasLength(1));
    expect(calls.single.method, 'saveImage');
    final args = calls.single.arguments as Map;
    expect(args['assetPath'], 'assets/images/license-qr-light.png');
    expect(args['displayName'], 'RemindSync-license.png');
  });

  test('存渲染出来的位图：把字节直接交给原生', () async {
    // 许可证卡片现在是用代码画的，没有现成的图片文件：这条通道收的是
    // 页面上现渲染出来的 PNG 字节。
    final bytes = Uint8List.fromList([1, 2, 3, 4]);
    final result = await const MediaBridge().saveImageBytes(
      bytes,
      displayName: 'RemindSync-license.png',
    );
    expect(result, 'saved');
    expect(calls, hasLength(1));
    expect(calls.single.method, 'saveBytes');
    final args = calls.single.arguments as Map;
    expect(args['bytes'], bytes);
    expect(args['displayName'], 'RemindSync-license.png');
  });

  test('原生说没存成：如实报 failed，不假装成功', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async => 'failed');
    expect(
      await const MediaBridge().saveAssetImage('assets/images/license-qr.png'),
      'failed',
    );
  });

  test('这条通道不存在（桌面 / 测试）：报 unavailable，不是崩溃', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    expect(
      await const MediaBridge().saveAssetImage('assets/images/license-qr.png'),
      'unavailable',
    );
  });

  test('原生抛异常：收口成 failed', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      throw PlatformException(code: 'boom');
    });
    expect(
      await const MediaBridge().saveAssetImage('assets/images/license-qr.png'),
      'failed',
    );
  });
}
