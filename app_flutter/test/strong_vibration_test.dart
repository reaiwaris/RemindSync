/// 强提醒的「震动节奏」：四档节奏、持久化、以及两端口径一致。
///
/// 这一批用例守着三件事：
///
///  1. **节奏本身是对的**——波形符合 Android `createWaveform` 的约定
///     （起震前延时 0、震/停交替、力度 0–255），四档各有各的意图；
///  2. **存得住**——用户在「外观」里选了哪一档，重启后还是那一档；
///  3. **两边不会走偏**——Dart 侧（`lib/data/strong_vibration.dart`）和原生侧
///     （`StrongVibration.kt` / `StrongAlarm.kt`）的兜底常量必须逐项一致，
///     否则「没选过」和「选了默认档」会震出两种声音。
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:remindsync/data/preferences.dart';
import 'package:remindsync/data/strong_vibration.dart';

const String _vibrationKotlin =
    'android/app/src/main/kotlin/app/remindsync/remindsync/StrongVibration.kt';
const String _alarmKotlin =
    'android/app/src/main/kotlin/app/remindsync/remindsync/StrongAlarm.kt';

/// 从 Kotlin 源码里把 `longArrayOf(...)` / `intArrayOf(...)` 抠出来。
List<List<int>> _kotlinArrays(String source, String name) {
  final pattern = RegExp('$name\\(([^)]*)\\)');
  return pattern
      .allMatches(source)
      .map((match) => match
          .group(1)!
          .split(',')
          .map((part) => int.parse(part.trim()))
          .toList())
      .toList();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final Map<String, String> memory = <String, String>{};

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    memory.clear();
    PrefsBackend.useDatabase(
      read: (key) async => memory[key],
      write: (key, value) async => memory[key] = value,
    );
    StrongVibrationPreference.selected = StrongVibrationPatterns.fallback;
  });

  group('A · 节奏目录', () {
    test('四档，id 不重复，默认是「渐强」', () {
      expect(StrongVibrationPatterns.all.length, 4);
      final ids = StrongVibrationPatterns.all.map((p) => p.id).toSet();
      expect(ids.length, 4, reason: 'id 重复了，存偏好时会互相覆盖');
      expect(StrongVibrationPatterns.fallback.id, 'escalating');
      expect(StrongVibrationPatterns.byId(null).id, 'escalating');
      expect(StrongVibrationPatterns.byId('不存在的档').id, 'escalating');
      expect(StrongVibrationPatterns.byId('heartbeat').id, 'heartbeat');
    });

    test('每一档都符合 Android createWaveform 的约定', () {
      for (final pattern in StrongVibrationPatterns.all) {
        expect(pattern.steps, isNotEmpty, reason: '${pattern.id} 没有段落');
        for (final step in pattern.steps) {
          expect(step.timings.length, step.amplitudes.length,
              reason: '${pattern.id}：两个数组必须一样长，否则原生会抛');
          // timings[0] 是起震前的延时，固定 0。
          expect(step.timings.first, 0);
          // 偶数位是停顿（力度 0），奇数位是震动（力度 1–255）。
          for (var i = 1; i < step.timings.length; i++) {
            if (i.isEven) {
              expect(step.amplitudes[i], 0,
                  reason: '${pattern.id}：第 $i 位是停顿，力度得是 0');
            } else {
              expect(step.amplitudes[i], inInclusiveRange(1, 255),
                  reason: '${pattern.id}：第 $i 位是震动，力度得在 1–255');
            }
            expect(step.timings[i], greaterThan(0));
          }
          expect(step.gapMillis, greaterThan(0));
        }
      }
    });

    test('「渐强」：力度确实一级比一级强', () {
      final steps = StrongVibrationPatterns.escalating.steps;
      expect(steps.length, 3);
      // 第一段最弱，第三段满幅。
      expect(steps[0].amplitudes.reduce((a, b) => a > b ? a : b), lessThan(255));
      expect(steps.last.amplitudes.reduce((a, b) => a > b ? a : b), 255);
      // 三段的力度不重叠：第一段的上限低于第二段的下限。
      final first = steps[0].amplitudes.reduce((a, b) => a > b ? a : b);
      final second = steps[1].amplitudes.reduce((a, b) => a > b ? a : b);
      expect(first, lessThan(second));
    });

    test('「心跳」：一轮正好 1000 毫秒（60 次/分）', () {
      const pattern = StrongVibrationPatterns.heartbeat;
      final cycle = pattern.steps.fold<int>(
            0,
            (sum, step) => sum + step.totalMillis + step.gapMillis,
          );
      expect(cycle, 1000,
          reason: '心跳就是按安静心率排的：60 次/分 = 1000ms 一轮');
    });

    test('「闹钟」：沿用 AOSP 默认通知震动那套「两下一组」的结构', () {
      const pattern = StrongVibrationPatterns.alarm;
      // AOSP：NotificationManagerService.DEFAULT_VIBRATE_PATTERN = {0,250,250,250}
      expect(pattern.steps.first.timings, <int>[0, 250, 250, 250]);
      // 两组，一组比一组响。
      expect(pattern.steps.length, 2);
      expect(
        pattern.steps[1].amplitudes.reduce((a, b) => a > b ? a : b),
        greaterThan(pattern.steps[0].amplitudes.reduce((a, b) => a > b ? a : b)),
      );
    });

    test('「急促」：脉冲密、力度温和', () {
      final step = StrongVibrationPatterns.rapid.steps.single;
      final vibrations = step.pulses.where((p) => p.isVibration).length;
      expect(vibrations, greaterThanOrEqualTo(4));
      expect(
        step.amplitudes.reduce((a, b) => a > b ? a : b),
        lessThan(255),
        reason: '急促靠「密」而不是「猛」',
      );
    });

    test('通知渠道的扁平节奏：段与段之间用停顿占位', () {
      // 「渐强」这一档的扁平节奏就是原生以前写死的那一串。
      expect(
        StrongVibrationPatterns.escalating.channelPattern,
        <int>[0, 70, 80, 70, 80, 70, 260, 220, 120, 120, 240, 520, 420],
      );
      // 「心跳」只有一段：起震延时 + 三下 + 段末停顿。
      expect(
        StrongVibrationPatterns.heartbeat.channelPattern,
        <int>[0, 140, 110, 90, 660],
      );
      // 「闹钟」两段：第二段前面那个起震延时不要了。
      expect(
        StrongVibrationPatterns.alarm.channelPattern,
        <int>[0, 250, 250, 250, 340, 250, 250, 250, 640],
      );
    });
  });

  group('B · 持久化', () {
    test('存下来读得回来：shared_preferences 与数据库各一份', () async {
      await StrongVibrationPreference.save(StrongVibrationPatterns.heartbeat);

      expect(StrongVibrationPreference.selected.id, 'heartbeat');

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(StrongVibrationPreference.key), 'heartbeat');
      expect(
        prefs.getString(StrongVibrationPreference.channelKey),
        '0,140,110,90,660',
        reason: '原生侧建通知渠道时要读这一串',
      );
      // 数据库也写了一份（主应用自己的兜底）。
      expect(memory[StrongVibrationPreference.key], 'heartbeat');

      // 重新读回来还是那一档。
      StrongVibrationPreference.selected = StrongVibrationPatterns.fallback;
      final loaded = await StrongVibrationPreference.load();
      expect(loaded.id, 'heartbeat');
      expect(StrongVibrationPreference.selected.id, 'heartbeat');
    });

    test('读不到就用默认那一档', () async {
      final loaded = await StrongVibrationPreference.load();
      expect(loaded.id, 'escalating');
    });

    test('换一档之后，渠道用的扁平节奏也跟着换', () async {
      await StrongVibrationPreference.save(StrongVibrationPatterns.alarm);
      final prefs = await SharedPreferences.getInstance();
      expect(
        prefs.getString(StrongVibrationPreference.channelKey),
        '0,250,250,250,340,250,250,250,640',
      );
      await StrongVibrationPreference.save(StrongVibrationPatterns.escalating);
      expect(
        prefs.getString(StrongVibrationPreference.channelKey),
        '0,70,80,70,80,70,260,220,120,120,240,520,420',
      );
    });
  });

  group('C · 两端口径一致', () {
    test('原生兜底节奏和 Dart 的默认档逐项一致', () {
      final kotlin = File(_vibrationKotlin).readAsStringSync();
      const pattern = StrongVibrationPatterns.escalating;

      expect(
        _kotlinArrays(kotlin, 'longArrayOf'),
        pattern.steps.map((step) => step.timings).toList(),
        reason: 'Dart 默认档和原生兜底常量必须一模一样，否则用户没选过'
            '和选了「渐强」会震出两种声音',
      );
      expect(
        _kotlinArrays(kotlin, 'intArrayOf'),
        pattern.steps.map((step) => step.amplitudes).toList(),
        reason: '力度也必须一样',
      );
    });

    test('通知渠道的兜底图案和 Dart 默认档的扁平节奏一致', () {
      final kotlin = File(_alarmKotlin).readAsStringSync();
      expect(
        StrongVibrationPatterns.escalating.channelPattern.join(', '),
        '0, 70, 80, 70, 80, 70, 260, 220, 120, 120, 240, 520, 420',
      );
      expect(
        kotlin.contains('0, 70, 80, 70, 80, 70, 260, 220, 120, 120, 240, 520, 420'),
        isTrue,
        reason: '原生那条兜底图案得和 Dart 的默认档一样',
      );
    });

    test('原生从 shared_preferences 读渠道图案，键名和 Dart 写的一致', () {
      final kotlin = File(_alarmKotlin).readAsStringSync();
      expect(kotlin.contains(StrongVibrationPreference.channelKey), isTrue,
          reason: '两边必须用同一个 key，不然原生读到的永远是兜底值');
      expect(kotlin.contains('FlutterSharedPreferences'), isTrue,
          reason: 'shared_preferences 插件在 Android 上用的就是这个文件');
    });

    test('原生那两份通道都能解析 Dart 传来的节奏', () {
      for (final file in [
        'android/app/src/main/kotlin/app/remindsync/remindsync/MainActivity.kt',
        'android/app/src/main/kotlin/app/remindsync/remindsync/StrongReminderFlutterActivity.kt',
      ]) {
        final kotlin = File(file).readAsStringSync();
        expect(kotlin.contains('StrongVibration.stepsFrom'), isTrue,
            reason: '$file 要把 Dart 传来的节奏交给原生');
        expect(kotlin.contains('previewVibration'), isTrue,
            reason: '$file 要能试听');
      }
    });
  });
}
