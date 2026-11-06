import 'dart:async';

import '../../l10n/app_locale.dart';
import 'package:flutter/material.dart';

import '../data/preferences.dart';
import '../data/reminder_service.dart';
import '../data/task_store.dart';
import 'theme.dart';

/// 打开应用时的第一屏。
///
/// 这一屏存在的理由很实在：以前启动代码把要等的事情（打开数据库、初始化通知
/// 插件）都放在 `runApp` 之前做，等于系统的启动图（那个放大的应用图标）一直
/// 挂着，直到有一步不回来为止。用户看到的就是「应用打不开」——既不知道卡在
/// 哪一步，也没有重试的机会。
///
/// 现在改成：界面先出来，每一步都写在屏幕上，卡住了也看得见，还能重试。
class BootScreen extends StatefulWidget {
  const BootScreen({super.key, required this.onReady, required this.onRetry});

  /// 准备完毕：把任务数据库交给它。
  final void Function(TaskStore store) onReady;

  /// 上一步失败了，用户点了重试。
  final VoidCallback onRetry;

  @override
  State<BootScreen> createState() => _BootScreenState();
}

class _BootScreenState extends State<BootScreen> {
  /// 正在做的那一步，写给人看。
  String _step = tr('正在启动…');

  /// 出错时的说明。
  String? _error;

  /// 这一步已经花了多久。超过这个数就说明它多半是卡住了。
  Duration _elapsed = Duration.zero;

  Timer? _watchdog;

  @override
  void initState() {
    super.initState();
    _watchdog = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (!mounted) return;
      setState(() => _elapsed += const Duration(milliseconds: 500));
    });
    _boot();
  }

  @override
  void dispose() {
    _watchdog?.cancel();
    super.dispose();
  }

  /// 一步步把应用准备起来。
  ///
  /// 每一步都有上限：插件的通道、系统的对话框都可能不回来，没有上限的话，
  /// 这一屏就会一直停在这里——和卡在系统启动图上没有区别。
  Future<void> _boot() async {
    setState(() {
      _step = tr('正在读取偏好…');
      _error = null;
      _elapsed = Duration.zero;
    });

    // 偏好：动画、每周起始日、信息密度。读不到就用默认值，不影响启动。
    await _guard(tr('正在读取偏好…'), () => AppPrefs.load());

    // 数据库：文件库打不开就退到内存库，空着也比开不了机强。
    final store = await _guard<TaskStore>(tr('正在打开数据库…'), () async {
      try {
        return await TaskStore.open().timeout(const Duration(seconds: 15));
      } catch (error) {
        debugPrint(tr('数据库打不开，先用内存库: $error'));
        return TaskStore.openInMemory();
      }
    });

    // 首次安装的引导：一个「上手」清单 + 一条两小时后到期的任务。
    // 只在第一次创建，标记写在数据库的 app_meta 里，删掉也不会重建。
    if (store != null) {
      await _guard(tr('正在准备第一份清单…'), () => store.ensureFirstRunGuide());
    }

    // 通知插件：它起不来也不该挡住界面，放到后台去。
    unawaited(
      ReminderService.initialize().timeout(
        const Duration(seconds: 10),
        onTimeout: () {},
      ),
    );

    if (!mounted || store == null) return;
    widget.onReady(store);
  }

  /// 跑一步，出错就停在屏幕上并说明白。
  ///
  /// 返回这一步的结果；出错时返回 null，错误记在 [_error] 里。
  Future<T?> _guard<T>(String label, Future<T> Function() step) async {
    setState(() => _step = label);
    try {
      return await step();
    } catch (error) {
      if (!mounted) return null;
      setState(() => _error = '$error');
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: buildTheme(Brightness.light),
      darkTheme: buildTheme(Brightness.dark),
      home: Scaffold(
        backgroundColor: AppColors.page,
        body: Center(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'RemindSync',
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w600,
                    color: AppColors.ink,
                  ),
                ),
                const SizedBox(height: 18),
                if (_error == null)
                  SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: AppColors.ink,
                    ),
                  )
                else
                  Icon(Icons.error_outline, color: AppColors.ink, size: 30),
                const SizedBox(height: 18),
                Text(
                  _error == null ? _step : tr('这一步没能完成'),
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 15, color: AppColors.ink),
                ),
                const SizedBox(height: 8),
                Text(
                  _error ?? _detail(),
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13, color: AppColors.inkSecondary),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 24),
                  OutlinedButton(
                    onPressed: widget.onRetry,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.ink,
                      side: BorderSide(color: AppColors.surfaceBorder),
                    ),
                    child: Text(tr('重试')),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 卡了多久，就说什么：让人一眼看出是「慢」还是「不动了」。
  String _detail() {
    if (_elapsed.inSeconds < 8) {
      return tr('这一步花了几秒而已');
    }
    return tr('已经等了 {seconds} 秒，屏幕上没反应',
        args: {'seconds': '${_elapsed.inSeconds}'});
  }
}
