/// 粒子动画的收尾与开关。
///
/// 优化之后粒子不再每帧 `new` 画笔和对象（见 `lib/ui/particle_burst.dart`），
/// 这里钉住两件用户看得见的事：动画会自己收尾、不留在 Overlay 里；关掉动画
/// 就一个粒子都不放。
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:remindsync/data/preferences.dart';
import 'package:remindsync/ui/particle_burst.dart';

void main() {
  Widget host({ParticleStyle style = ParticleStyle.burst}) {
    return MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: ElevatedButton(
              onPressed: () => showParticleBurst(
                context,
                const Rect.fromLTWH(40, 120, 240, 72),
                style: style,
                count: 14,
              ),
              child: const Text('放'),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('粒子动画自己收尾，不把 Overlay 条目留在屏幕上', (tester) async {
    await tester.pumpWidget(host());
    await tester.tap(find.text('放'));
    await tester.pump();

    expect(find.byKey(const ValueKey('particle_burst_layer')), findsOneWidget);

    // 逐帧走一遍中段：每一档进度都要画得出来（批量的 drawRawPoints 不会
    // 在中间某一帧炸掉），最后再让它收尾。
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    // 620ms 的动画 + 一帧收尾。
    await tester.pump(const Duration(milliseconds: 640));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('particle_burst_layer')), findsNothing);
  });

  testWidgets('三种形态都能画完并撤掉', (tester) async {
    for (final style in ParticleStyle.values) {
      await tester.pumpWidget(host(style: style));
      await tester.tap(find.text('放'));
      await tester.pump();
      expect(
        find.byKey(const ValueKey('particle_burst_layer')),
        findsOneWidget,
        reason: '${style.name} 应该出现在 Overlay 里',
      );
      await tester.pump(const Duration(milliseconds: 640));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('particle_burst_layer')),
        findsNothing,
        reason: '${style.name} 结束后应该自己撤掉',
      );
    }
  });

  testWidgets('关掉动画效果就不放粒子', (tester) async {
    AppPrefs.motionEnabled = false;
    addTearDown(() => AppPrefs.motionEnabled = AppPrefs.defaultMotionEnabled);

    await tester.pumpWidget(host());
    await tester.tap(find.text('放'));
    await tester.pump();

    expect(find.byKey(const ValueKey('particle_burst_layer')), findsNothing);
  });
}
