import 'dart:async';

import '../l10n/app_locale.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'haptics.dart';

import '../sync/sync_engine.dart';
import '../sync/sync_scheduler.dart';
import 'adaptive.dart';
import 'app_icons.dart';
import 'background.dart';
import 'panel_dialog.dart';
import 'theme.dart';

/// The sync's state at this instant.
///
/// The sheet reads this over and over while it is open, so what it shows is
/// what the app knows *now* — a sync that starts while the sheet is open
/// shows up on its own, and a failure that happens a second later is on screen
/// a second later.
class SyncStatus {
  const SyncStatus({
    required this.label,
    this.detail,
    this.syncing = false,
    this.lastSyncAt,
    this.pulled = 0,
    this.pushed = 0,
    this.problems = const [],
    this.server = '',
    this.folder = '',
    this.keyState = '',
    this.remoteOps = '',
    this.listDocs = '',
    this.cooldownMinutes,
    this.lastCheckAt,
    this.lastCheckResult,
    this.checkInterval = SyncScheduler.defaultCheckInterval,
  });

  /// One line saying where the sync stands.
  final String label;

  /// A second line, when there is something worth adding.
  final String? detail;

  /// Whether a pass is running right now.
  final bool syncing;

  /// When the last pass finished.
  final DateTime? lastSyncAt;

  /// How many tasks the last pass pulled down.
  final int pulled;

  /// How many operations the last pass pushed up.
  final int pushed;

  /// The problems the sync ran into, newest first.
  final List<String> problems;

  /// The WebDAV host, without the scheme: `dav.jianguoyun.com`.
  final String server;

  /// The folder inside that host the two devices share.
  final String folder;

  /// Whether this device holds the 同步密钥, and its fingerprint when it does.
  final String keyState;

  /// 网盘索引里的操作条数，以及其中本机写的条数（写成一行给人看）。
  final String remoteOps;

  /// 清单文档：本机几个、网盘几个。
  final String listDocs;

  /// 撞上限流时还要冷却几分钟；不在冷却中为 null。
  final int? cooldownMinutes;

  /// 上一次「轻量检查」是什么时候跑的；从没跑过为 null。
  ///
  /// 这一行是「8 分钟检查到底跑没跑」唯一的证据：用户说「另一台改了，这台
  /// 半小时没动」，先看这里——是「没查」（还是半小时前）还是「查了没变化」
  /// （网盘索引真的没动，问题在写入那一端）。
  final DateTime? lastCheckAt;

  /// 上一次检查的结果（无变化 / 有变化，已同步 / 检查失败…）。
  final SyncCheckResult? lastCheckResult;

  /// 检查间隔。以前写死成「每 8 分钟」，现在从调度器带过来，界面和实际节奏
  /// 不会各说各的。
  final Duration checkInterval;
}

/// 「上次检查：3 分钟前（无变化）」；从没查过就是「上次检查：尚未检查」。
///
/// 设置页的同步卡片和这个面板共用它：两处说法不一致，用户就不知道该信哪个。
String syncCheckLine(DateTime? at, SyncCheckResult? result) {
  if (at == null) return tr('上次检查：尚未检查');
  if (result == null) {
    return tr('上次检查：{when}', args: {'when': whenSeen(at)});
  }
  return tr('上次检查：{when}（{result}）', args: {
    'when': whenSeen(at),
    'result': _checkResultLabel(result),
  });
}

/// 检查结果的一句话，嵌在 [syncCheckLine] 的括号里。
String _checkResultLabel(SyncCheckResult result) {
  switch (result) {
    case SyncCheckResult.unchanged:
      return tr('无变化');
    case SyncCheckResult.changed:
      return tr('有变化，已同步');
    case SyncCheckResult.changedFailed:
      return tr('有变化，但同步没成功');
    case SyncCheckResult.error:
      return tr('检查失败');
    case SyncCheckResult.noData:
      return tr('网盘上还没有索引');
  }
}

/// Reads the sync's state.
///
/// The sheet polls this instead of taking a snapshot, which is what makes the
/// numbers on screen live rather than a photograph of the moment it opened.
typedef SyncStatusReader = SyncStatus Function();

/// 「云同步」面板：同步到了哪一步，遇到了什么问题，网盘上还有谁。
///
/// 用的是和「任务详情」一样的底部面板——同一个应用里两处信息长得不一样，
/// 用起来就像两个应用。以前这里是 `AlertDialog`，方方正正地浮在中间，和
/// 这个应用其它地方都不同源。
Future<void> showSyncStatusDialog(
  BuildContext context, {
  required String deviceName,
  required SyncStatusReader readStatus,
  required Future<List<SyncDevice>> Function() loadDevices,
  VoidCallback? onOpenSettings,
  VoidCallback? onSyncNow,
  Future<void> Function(SyncDevice device)? onRemoveDevice,
}) {
  Haptics.select();
  // 平板：这一页信息很多（状态、基本信息、问题、设备列表），从整块屏底边
  // 升起会拉到接近整屏高、还横跨 1280 宽，读起来像一张被拉长的纸。
  // 收成居中卡片：宽 520、最高 600，内容超出时中间那段自己滚。
  if (useCenterDialog(context)) {
    return showPanelDialog<void>(
      context,
      maxWidth: 520,
      maxHeight: 600,
      child: _SyncStatusSheet(
        deviceName: deviceName,
        readStatus: readStatus,
        loadDevices: loadDevices,
        onOpenSettings: onOpenSettings,
        onSyncNow: onSyncNow,
        onRemoveDevice: onRemoveDevice,
        asDialog: true,
      ),
    );
  }
  // 手机：底部面板。`useSafeArea` 让面板的上边界停在状态栏/刘海下面——
  // 以前它可以从屏幕最顶端长出来，把状态栏整个盖住。面板最高只能到
  // 「屏幕高 - 顶部安全区」，再高就在面板内部滚动。
  final topInset = MediaQuery.paddingOf(context).top;
  final screenHeight = MediaQuery.sizeOf(context).height;
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    useSafeArea: true,
    constraints: BoxConstraints(maxHeight: screenHeight - topInset),
    builder: (context) => _SyncStatusSheet(
      deviceName: deviceName,
      readStatus: readStatus,
      loadDevices: loadDevices,
      onOpenSettings: onOpenSettings,
      onSyncNow: onSyncNow,
      onRemoveDevice: onRemoveDevice,
    ),
  );
}

class _SyncStatusSheet extends StatefulWidget {
  const _SyncStatusSheet({
    required this.deviceName,
    required this.readStatus,
    required this.loadDevices,
    this.onOpenSettings,
    this.onSyncNow,
    this.onRemoveDevice,
    this.asDialog = false,
  });

  final String deviceName;
  final SyncStatusReader readStatus;
  final Future<List<SyncDevice>> Function() loadDevices;

  /// 平板上的居中弹窗：四角都要圆，顶上也不再留「贴住屏边」的那道边。
  final bool asDialog;

  /// 去设置里填网盘信息——没有它的时候，同步根本无从谈起。
  final VoidCallback? onOpenSettings;

  /// 立刻同步一次。
  final VoidCallback? onSyncNow;

  /// 把某台设备从列表里去掉。
  final Future<void> Function(SyncDevice device)? onRemoveDevice;

  @override
  State<_SyncStatusSheet> createState() => _SyncStatusSheetState();
}

class _SyncStatusSheetState extends State<_SyncStatusSheet> {
  /// How often the sheet looks at the app's state.
  ///
  /// Short enough that a running sync is visible while it happens, long enough
  /// that the sheet does not redraw its cards sixty times a second.
  static const Duration _tick = Duration(milliseconds: 700);

  late SyncStatus _status = widget.readStatus();
  Timer? _timer;
  Future<List<SyncDevice>>? _devices;

  @override
  void initState() {
    super.initState();
    _devices = widget.loadDevices();
    _timer = Timer.periodic(_tick, (_) {
      if (!mounted) return;
      final next = widget.readStatus();
      if (next.syncing == _status.syncing &&
          next.label == _status.label &&
          next.detail == _status.detail &&
          next.pulled == _status.pulled &&
          next.pushed == _status.pushed &&
          next.lastSyncAt == _status.lastSyncAt &&
          next.problems.length == _status.problems.length &&
          next.server == _status.server &&
          next.folder == _status.folder &&
          next.keyState == _status.keyState &&
          next.remoteOps == _status.remoteOps &&
          next.listDocs == _status.listDocs &&
          next.cooldownMinutes == _status.cooldownMinutes &&
          next.lastCheckAt == _status.lastCheckAt &&
          next.lastCheckResult == _status.lastCheckResult &&
          next.checkInterval == _status.checkInterval) {
        return;
      }
      setState(() => _status = next);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }


  void _openSettings() {
    Navigator.of(context).maybePop();
    widget.onOpenSettings?.call();
  }

  @override
  Widget build(BuildContext context) {
    final status = _status;
    final media = MediaQuery.of(context);
    // 底部面板的硬上限：屏幕高 - 顶部安全区。`showModalBottomSheet` 的
    // `useSafeArea` 已经让出状态栏，这里再兜一层：面板自身（不只是内容）
    // 不会长到状态栏里去。内容超出时由中间的 SingleChildScrollView 滚动。
    final maxHeight = media.size.height - media.padding.top;
    // 和底部栏/编辑弹窗同一套：大卡片底色 + 磨砂，跟着「大卡片不透明度」走。
    final sheet = GlassSurface(
      radius: AppRadius.sheetRadius,
      color: AppColors.sheetCard,
      // 弹窗是浮在页面中间的一张卡：四角都要圆。底部面板才只圆上面两角
      // ——它的下面两角在屏幕外面。
      topOnly: !widget.asDialog,
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // 顶部只留标题：把手和「关闭」都去掉，下滑 / 点遮罩关闭。
            _header(status),
            Divider(height: 1, thickness: 1, color: AppColors.divider),
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _statusCard(status),
                    const SizedBox(height: 18),
                    _SectionLabel(tr('基本信息')),
                    const SizedBox(height: 8),
                    _infoCard(status),
                    const SizedBox(height: 18),
                    _SectionLabel(tr('最近的问题')),
                    const SizedBox(height: 8),
                    _problems(status.problems),
                    const SizedBox(height: 18),
                    _SectionLabel(tr('参与同步的设备')),
                    const SizedBox(height: 8),
                    _DeviceCard(
                      name: widget.deviceName,
                      platform: tr('这台设备'),
                      lastSeenAt: status.lastSyncAt,
                      isCurrent: true,
                    ),
                    const SizedBox(height: 8),
                    _otherDevices(),
                    const SizedBox(height: 8),
                  ],
                ),
              ),
            ),
            if (widget.onOpenSettings != null) _settingsBar(),
          ],
        ),
      ),
    );
    if (widget.asDialog) return sheet;
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: sheet,
    );
  }


  Widget _header(SyncStatus status) {
    // 只留一行标题：关掉靠下滑或点遮罩，顶部不摆按钮。
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 10),
      child: Text(
        tr('云同步'),
        style: AppText.cardTitle.copyWith(fontSize: 17),
      ),
    );
  }

  /// 最上面那张卡：现在是什么状态。
  Widget _statusCard(SyncStatus status) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      decoration: BoxDecoration(
        color: AppColors.insetCard,
        borderRadius: AppRadius.card,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              if (status.syncing)
                SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                      strokeWidth: 2, color: AppColors.inkTertiary),
                )
              else
                AppIcon(
                  syncIconFor(
                    configured: status.server.isNotEmpty,
                    syncing: false,
                    failed: status.problems.isNotEmpty,
                    everSynced: status.lastSyncAt != null,
                  ),
                  size: 18,
                  color: AppColors.inkSecondary,
                ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  status.label,
                  style: TextStyle(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w600,
                    color: AppColors.ink,
                  ),
                ),
              ),
              // 没有定时轮询之后，「现在就去拿一次」得有个能点的地方：
              // 这是用户唯一能立刻把另一台设备的改动拉下来的入口。
              if (widget.onSyncNow != null)
                TextButton(
                  onPressed: status.syncing ? null : widget.onSyncNow,
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    minimumSize: const Size(0, 32),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    foregroundColor: AppColors.ink,
                  ),
                  child: Text(tr('立即同步'),
                      style: const TextStyle(fontSize: 13)),
                ),
            ],
          ),
          if (status.detail != null && status.detail!.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(status.detail!, style: AppText.cardMeta),
          ],
          // 诊断三行：检查节奏固定 8 分钟（用户关不掉），下面是「上一次真的
          // 查了没有、查出什么」。这三行就是「同步怎么不动」的排查入口。
          const SizedBox(height: 6),
          Text(
            tr('本轮检查间隔：{n} 分钟',
                args: {'n': '${status.checkInterval.inMinutes}'}),
            style: AppText.cardMeta,
          ),
          const SizedBox(height: 4),
          Text(
            syncCheckLine(status.lastCheckAt, status.lastCheckResult),
            style: AppText.cardMeta,
          ),
          const SizedBox(height: 4),
          Text(
            _lastSyncLine(status),
            style: AppText.cardMeta,
          ),
          if (status.cooldownMinutes != null) ...[
            const SizedBox(height: 6),
            Text(
              tr('限流中，约 {n} 分钟后再试',
                  args: {'n': '${status.cooldownMinutes}'}),
              style: AppText.cardMeta.copyWith(
                color: AppColors.priorityHigh,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// 「上次成功同步：3 分钟前 · 拉取 1 · 推送 2」。
  ///
  /// 只写已经发生的事。上面那两行说的是「多久检查一次」「上次检查查出了什么」；
  /// 这里不报「下一次几点」，因为检查到没变化时那一轮根本不会开始同步。
  String _lastSyncLine(SyncStatus status) {
    if (status.lastSyncAt == null) return tr('上次成功同步：还没有同步过');
    return tr('上次成功同步：{when}', args: {'when': whenSeen(status.lastSyncAt)}) +
        (status.pulled > 0
            ? tr(' · 拉取 {n}', args: {'n': '${status.pulled}'})
            : '') +
        (status.pushed > 0
            ? tr(' · 推送 {n}', args: {'n': '${status.pushed}'})
            : '');
  }

  /// 基本信息：这一轮同步到底在和谁说话、用哪把钥匙。
  Widget _infoCard(SyncStatus status) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
      decoration: BoxDecoration(
        color: AppColors.insetCard,
        borderRadius: AppRadius.card,
      ),
      child: Column(
        children: [
          _infoRow(tr('网盘'), status.server.isEmpty ? tr('还没填') : status.server),
          _infoRow(tr('同步目录'), status.folder.isEmpty ? tr('（根目录）') : status.folder),
          _infoRow(tr('同步密钥'), status.keyState.isEmpty ? tr('还没填') : status.keyState),
          // 排查「两边都显示已同步却互相看不见」用的两个数字：
          // 网盘上一共几条操作、其中几条是本机写的。
          _infoRow(tr('网盘上的操作'), status.remoteOps),
          // 清单文档：本机 vs 网盘。手机建的清单电脑看不到时，看这两个数字。
          _infoRow(tr('清单文档'), status.listDocs, last: true),
        ],
      ),
    );
  }

  Widget _infoRow(String label, String value, {bool last = false}) {
    return Padding(
      padding: EdgeInsets.only(top: 10, bottom: last ? 10 : 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            // 68 是手机上量好的宽度，不动。平板那张居中弹窗宽 520，68 放不下
            // 「网盘上的操作」这种 6 个字的标签，会折成两行、和右边的值错位，
            // 所以平板上给到 88（翻译更长时最多两行）。
            width: AppLayout.of(context).isTablet ? 88 : 68,
            child: Text(label, style: AppText.cardMeta),
          ),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: TextStyle(
                fontSize: 13.5,
                height: 1.4,
                fontWeight: FontWeight.w500,
                color: AppColors.ink,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// The problems the sync ran into, newest first.
  ///
  /// 只展开最新的一条：这一条就是「现在为什么不工作」的答案。更早的重复报错
  /// （同一个 503 每轮记一次）堆在下面只会把面板撑高、把最新那条挤到看不见。
  Widget _problems(List<String> problems) {
    if (problems.isEmpty) {
      return _Note(text: tr('没有遇到问题。'));
    }
    final latest = problems.first;
    final older = problems.length - 1;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: AppColors.insetCard,
        borderRadius: AppRadius.card,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 5, right: 8),
                child: Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    color: AppColors.ink,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
              Expanded(
                child: Text(latest,
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.45,
                      color: AppColors.ink,
                    )),
              ),
            ],
          ),
          if (older > 0) ...[
            const SizedBox(height: 6),
            Text(
              tr('另有 {n} 条历史问题', args: {'n': '$older'}),
              style: AppText.cardMeta,
            ),
          ],
        ],
      ),
    );
  }

  /// The other devices, read from the drive.
  Widget _otherDevices() {
    return FutureBuilder<List<SyncDevice>>(
      future: _devices,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 18),
            child: Center(
              child: SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(
                    strokeWidth: 2, color: AppColors.inkTertiary),
              ),
            ),
          );
        }
        if (snapshot.hasError) {
          return _Note(
              text: tr('读不到其他设备：{error}',
                  args: {'error': '${snapshot.error}'}));
        }
        final devices = (snapshot.data ?? const <SyncDevice>[])
            .where((device) => !device.isCurrent)
            .toList();
        if (devices.isEmpty) {
          return _Note(text: tr('网盘上还没有别的设备说过话。'));
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final device in devices) ...[
              _DeviceCard(
                name: device.name,
                platform: platformLabel(device.platform),
                lastSeenAt: device.lastSeenAt,
                onRemove: widget.onRemoveDevice == null
                    ? null
                    : () => _confirmRemove(device),
              ),
              const SizedBox(height: 8),
            ],
          ],
        );
      },
    );
  }

  /// 「删掉这台设备」：只删它在网盘上的在场记录，说清楚这不是吊销。
  Future<void> _confirmRemove(SyncDevice device) async {
    final remove = widget.onRemoveDevice;
    if (remove == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: AppColors.canvas,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: AppRadius.sheet),
        title: Text(tr('删除「{name}」？', args: {'name': device.name})),
        content: Text(
          tr('它不会再出现在这个列表里。\n注意：这台设备手里还留着一份同步密钥，只要它还开着应用，任务照样会同步。真要让它同步不了，只能用「生成 12 词同步密钥」换掉钥匙——那样所有设备都得重新填一次。'),
          style: TextStyle(fontSize: 14, height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(tr('取消')),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(tr('删除')),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await remove(device);
      if (!mounted) return;
      setState(() => _devices = widget.loadDevices());
    } on Object catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content:
                Text(tr('删除失败：{error}', args: {'error': '$error'}))),
      );
    }
  }

  Widget _settingsBar() {
    return Container(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: AppColors.divider)),
      ),
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
      child: SizedBox(
        width: double.infinity,
        height: 48,
        child: FilledButton(
          onPressed: _openSettings,
          style: FilledButton.styleFrom(
            backgroundColor: AppColors.ink,
            foregroundColor: AppColors.page,
            shape: RoundedRectangleBorder(
              borderRadius: AppRadius.card,
            ),
          ),
          child: Text(
            tr('去设置里填网盘'),
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
          ),
        ),
      ),
    );
  }
}


/// 每个分区上方的小标题，和任务详情里的字段标题同一个样式。
class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: TextStyle(
        fontSize: 15,
        fontWeight: FontWeight.w600,
        color: AppColors.ink,
      ),
    );
  }
}

/// One device, one card.
class _DeviceCard extends StatelessWidget {
  const _DeviceCard({
    required this.name,
    required this.platform,
    required this.lastSeenAt,
    this.isCurrent = false,
    this.onRemove,
  });

  final String name;
  final String platform;
  final DateTime? lastSeenAt;
  final bool isCurrent;

  /// 把这台设备从列表里去掉；为 null 时不显示删除。
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: AppColors.insetCard,
        borderRadius: AppRadius.card,
      ),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: isCurrent ? AppColors.ink : AppColors.surfaceRaised,
              shape: BoxShape.circle,
            ),
            alignment: Alignment.center,
            child: Icon(
              isCurrent ? Icons.smartphone_rounded : Icons.devices_rounded,
              size: 18,
              color: isCurrent ? AppColors.page : AppColors.inkSecondary,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: AppColors.ink,
                  ),
                ),
                const SizedBox(height: 2),
                Text('$platform · ${whenSeen(lastSeenAt)}',
                    style: AppText.cardMeta),
              ],
            ),
          ),
          if (isCurrent) Text(tr('本机'), style: AppText.cardMeta),
          if (onRemove != null)
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onRemove,
              // 平板上这颗删除图标单独一个 44dp 的触摸目标——原来只有图标
              // 本身那么大（18dp），点偏一点就没反应。
              child: SizedBox(
                width: AppLayout.of(context).isTablet ? 44 : 30,
                height: AppLayout.of(context).isTablet ? 44 : 30,
                child: Center(
                  child: Icon(Icons.delete_outline_rounded,
                      size: 18, color: AppColors.inkTertiary),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// A quiet line of explanation, in the same card style.
class _Note extends StatelessWidget {
  const _Note({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: AppColors.insetCard,
        borderRadius: AppRadius.card,
      ),
      child: Text(text, style: AppText.cardMeta),
    );
  }
}

/// The coarse platform label, in the app's own words.
String platformLabel(String platform) {
  switch (platform) {
    case 'android':
      return tr('安卓');
    case 'ios':
      return 'iPhone';
    case 'windows':
      return 'Windows';
    case 'macos':
      return 'Mac';
    case 'linux':
      return 'Linux';
    case 'web':
      return tr('网页版');
    default:
      return platform.isEmpty ? tr('未知设备') : platform;
  }
}

/// When a device was last seen, in words.
String whenSeen(DateTime? at) {
  if (at == null) return tr('还没同步过');
  final now = DateTime.now();
  final gap = now.difference(at);
  if (gap.inMinutes < 1) return tr('刚刚');
  if (gap.inMinutes < 60) return tr('{n} 分钟前', args: {'n': '${gap.inMinutes}'});
  if (gap.inHours < 24) return tr('{n} 小时前', args: {'n': '${gap.inHours}'});
  if (gap.inDays < 30) return tr('{n} 天前', args: {'n': '${gap.inDays}'});
  return tr('{month}月{day}日', args: {'month': '${at.month}', 'day': '${at.day}'});
}

/// 「上次同步」那一行的**值**：`3 分钟前 · 14:32`。
///
/// 只给相对时间（「3 分钟前」）不够准确：用户对着电脑看时间时没有参照，说不清
/// 是三点前还是三点半前；只给绝对时间又看不出「刚才那一下到底是不是同步了」。
/// 两个一起给，且精确到分钟。
/// 只格式化**已知**的时刻；空值由调用方用自己的那句话处理，避免这里塞一个
/// 中文默认参数（默认参数不在 `tr()` 里，i18n 覆盖率测试会直接报出来）。
String syncMomentValue(DateTime at) {
  final hh = at.hour.toString().padLeft(2, '0');
  final mm = at.minute.toString().padLeft(2, '0');
  return '${whenSeen(at)} · $hh:$mm';
}

/// 「上次检查」那一行的**值**：`3 分钟前 · 14:32（无变化）`。
String syncCheckValue(DateTime? at, SyncCheckResult? result) {
  if (at == null) return tr('还没检查过');
  final base = syncMomentValue(at);
  if (result == null) return base;
  return '$base（${_checkResultLabel(result)}）';
}
/// The badge in the header: which cloud the sync state is drawn with.
String syncIconFor({
  required bool configured,
  required bool syncing,
  required bool failed,
  required bool everSynced,
}) {
  if (!configured) return AppIcons.cloudAlert;
  if (syncing) return AppIcons.cloudUpload;
  if (failed) return AppIcons.cloudAlert;
  if (!everSynced) return AppIcons.cloudSync;
  return AppIcons.cloudCheck;
}
