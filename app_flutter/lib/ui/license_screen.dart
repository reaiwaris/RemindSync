import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../data/license.dart';
import '../data/media_bridge.dart';
import '../data/platform_caps.dart';
import '../l10n/app_locale.dart';
import 'haptics.dart';
import 'license_card.dart';
import 'theme.dart';
import 'toast_overlay.dart';
import 'settings_page_header.dart';

/// 许可证卡片：像银行卡一样放在页面最上方。
///
/// 未激活是紫色那张，已激活是白色那张——颜色本身就是状态，用户不用读字。
///
/// 卡片本身是**用代码画出来的**（见 [LicenseCardView]），不是一张照片：
/// 深浅色各有一套底色（#E3E3E3 / #191919），二维码和兔子也跟着换。

/// 这一页的垂直节奏：**只有一个间距**。
///
/// 以前这一页的留白散着 10 / 14 / 18 / 22 / 24 好几个数，哪一段挨着哪一段
/// 全看当时写的是哪一个——看着忽宽忽窄。现在所有上下相邻的元素之间都用
/// 这一个数，跟「权限」页是同一套。
const double _gap = 12;

/// 「许可证」独立页。
///
/// 以前这些内容是设置页里一张可展开的卡片，藏在页面最下面——用户想找「怎么
/// 买」「我的许可证是哪一串」时，要么滚到底，要么根本不知道有这一张卡。
///
/// 现在它是**一页**：设置里点「许可证」直接推过来，首页那颗悬浮按钮也推过来。
/// 页面按「我现在是什么状态 → 我能得到什么 → 我该怎么做」三段排：
///
///  1. **许可证卡片**：最上方那张银行卡样式的图，一眼看清自己处在哪一档；
///  2. **状态条**：试用期还剩几天 / 已激活的许可证信息 / 试用结束停用了什么；
///  3. **功能对比**：普通版和激活后差在哪；
///  4. **购买 / 激活**：扫码买，或者把已有的激活码粘进来。
class LicenseScreen extends StatelessWidget {
  const LicenseScreen({super.key});

  @override
  Widget build(BuildContext context) {
    // 明暗变了整棵子树重建一次。
    //
    // 这一页是**被推出来的**：不像首页那样跟着 HomeShell 的 key 一起重建，
    // 那些读 AppColors 静态值的组件（页面底色、卡片底色、文字色）不会自
    // 己知道主题变了，得靠这个 key 换掉整棵子树。
    final brightness = Theme.of(context).brightness;
    return KeyedSubtree(
      key: ValueKey<String>('license-${brightness.name}'),
      child: Scaffold(
        backgroundColor: AppColors.canvas,
        body: SafeArea(
          top: false,
          bottom: false,
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: Column(
                children: [
                  Expanded(
                    child: SettingsPageContent(
                      header: _header(context),
                      bottomPadding: bottomInset(context) + 28,
                      children: [
                        // 许可证卡片 + 它下面的展开区：点卡片才展开「已激活信息」。
                        const _LicenseHeroSection(),
                        // 状态条自带上边距：已激活时它整个不出现（见 _StatusStrip）。
                        const _StatusStrip(),
                        const SizedBox(height: _gap),
                        _sectionLabel(tr('功能对比')),
                        const SizedBox(height: _gap),
                        const LicenseCompareTable(),
                        // 已购买的人才会看到用户群卡片：功能和「已激活」保持一致，
                        // 不把购买入口继续挂给已经买过的人。
                        const _WhenLicensed(child: _QqGroupCard()),
                        // 下面这三块只在**还没激活**时出现。
                        //
                        // 已经买过的人再看到「输入激活码」和「购买说明」，实际体验是
                        // 「我是不是没买成功」——这两块对他是噪音，不是信息。授权
                        // 状态一变（真实购买 / 恢复激活）它们就整段消失，页面自然变短。
                        const _WhenUnlicensed(child: _ActivateButton()),
                        const _WhenUnlicensed(child: SizedBox(height: _gap)),
                        const _WhenUnlicensed(child: _PurchaseNotes()),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _header(BuildContext context) {
    return SettingsPageHeader(
      title: tr('许可证'),
      subtitle: tr('一次付费，永久使用；不联网也能用'),
    );
  }
}

/// 段落小标题。
Widget _sectionLabel(String text) => Padding(
      padding: const EdgeInsets.only(left: 2),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.2,
          color: AppColors.inkTertiary,
        ),
      ),
    );

/// 只在**还没激活**时出现的一块。
///
/// 已经买过的人不需要再看到「输入激活码」和「购买说明」：那两块的用途是
/// 告诉他怎么买。买完之后还摆在那里，读起来像「我是不是没买成功」。
/// 授权状态一变（真实购买 / 恢复激活）就整段消失，页面自然变短。
class _WhenUnlicensed extends StatelessWidget {
  const _WhenUnlicensed({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: LicenseStore.instance,
      builder: (context, _) {
        final licensed =
            LicenseStore.instance.entitlement == Entitlement.licensed;
        if (licensed) return const SizedBox.shrink();
        return child;
      },
    );
  }
}

/// 只在**已经买过**时出现的一块。
///
/// 跟 [_WhenUnlicensed] 是同一套授权状态判断，但反过来：用户群只给已激活的
/// 用户看。试用期、试用结束都不显示，避免把只在购买后才有的入口提前露出来。
class _WhenLicensed extends StatelessWidget {
  const _WhenLicensed({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: LicenseStore.instance,
      builder: (context, _) {
        final licensed =
            LicenseStore.instance.entitlement == Entitlement.licensed;
        if (!licensed) return const SizedBox.shrink();
        // 上边距挂在自己身上：没激活时整块消失，也不会留下空档。
        return Padding(
          padding: const EdgeInsets.only(top: _gap),
          child: child,
        );
      },
    );
  }
}

/// 已购买用户群卡片：扫码进群 / 用群号查找。
///
/// 卡片图片由作者提供，内容已经在图里说明清楚，这里只负责：
///  * 只渲染已激活用户看得到的版本；
///  * 手机窄屏也能完整显示，不裁掉二维码；
///  * 贴图失败时仍留一个群号兜底。
class _QqGroupCard extends StatelessWidget {
  const _QqGroupCard();

  static const String _asset = 'assets/images/qq-group.png';
  static const String _groupNumber = '1138620784';

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: AppColors.surfaceBorder),
          ),
          clipBehavior: Clip.antiAlias,
          child: AspectRatio(
            aspectRatio: 3 / 2,
            child: Image.asset(
              _asset,
              key: const ValueKey('license_qq_group_card'),
              fit: BoxFit.contain,
              semanticLabel: 'RemindSync user group, QQ group $_groupNumber',
              errorBuilder: (context, error, stackTrace) => Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 22),
                color: Colors.white,
                alignment: Alignment.center,
                child: const Text(
                  'QQ 1138620784',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: Colors.black,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 「购买说明」段落：小标题 + 那三条注意事项。
class _PurchaseNotes extends StatelessWidget {
  const _PurchaseNotes();

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _sectionLabel(tr('购买说明')),
        const SizedBox(height: _gap),
        const _LicenseNotes(),
      ],
    );
  }
}

/// 最上方那张银行卡样式的许可证 —— 连同它下面那块可展开的内容。
///
/// 这张卡是一个 disclosure（可展开控件），**点击行为随授权状态而变**：
///
///  * 已激活：点一下，在下面展开「已激活」和许可证的细节（ID / 签发日期 /
///    设备数），再点一下收回去；
///  * 没激活：点一下，全屏看大图 + 下载——卡面上带着购买二维码，用户要能
///    看清、还要能存下来。
///
/// 卡片上**不再挂任何提示图标**：以前已激活时有一颗展开 / 收起的箭头，
/// 未激活时有一颗全屏放大的徽标，两颗都撤了——卡面上本来就写着「已激活」
/// 「一次买断」，再说一遍是重复；装饰多了反而把状态字挤到边上。
///
/// 两种状态共用卡片下面那一个槽位，内容跟着授权状态走。
class _LicenseHeroSection extends StatefulWidget {
  const _LicenseHeroSection();

  @override
  State<_LicenseHeroSection> createState() => _LicenseHeroSectionState();
}

class _LicenseHeroSectionState extends State<_LicenseHeroSection> {
  /// 展开状态。null = 跟着授权状态走（已激活收起、没激活摊开）；用户点过之后
  /// 记下 true / false，尊重用户自己的选择。
  bool? _expanded;

  /// 上一次渲染时的授权状态。状态变了就把展开状态交还给默认：刚激活的时
  /// 面板该是收着的，不该还留着试用期的二维码。
  Entitlement? _lastEntitlement;

  /// 展开 / 收起。
  void _toggle() {
    Haptics.select();
    setState(() {
      final licensed =
          LicenseStore.instance.entitlement == Entitlement.licensed;
      _expanded = !(_expanded ?? !licensed);
    });
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: LicenseStore.instance,
      builder: (context, _) {
        final store = LicenseStore.instance;
        final licensed = store.entitlement == Entitlement.licensed;
        if (_lastEntitlement != store.entitlement) {
          _lastEntitlement = store.entitlement;
          _expanded = null;
        }
        final expanded = _expanded ?? !licensed;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _card(licensed, expanded),
            AnimatedSize(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: expanded
                  ? Padding(
                      padding: const EdgeInsets.only(top: _gap),
                      child: licensed
                          ? _LicenseDetailPanel(info: store.info)
                          : const _BuyBlock(),
                    )
                  : const SizedBox(width: double.infinity),
            ),
          ],
        );
      },
    );
  }

  /// 卡片本体：颜色即状态。
  ///
  /// 点一下的行为随授权状态而变：
  ///  * 已激活：展开 / 收起下面的「已激活信息」；
  ///  * 没激活：全屏看大图 + 下载。
  Widget _card(bool licensed, bool expanded) {
    return Semantics(
      container: true,
      button: true,
      expanded: licensed ? expanded : null,
      label: licensed ? tr('已激活的许可证') : tr('未激活的许可证'),
      child: GestureDetector(
        key: const ValueKey('license_hero_card'),
        behavior: HitTestBehavior.opaque,
        onTap: () =>
            licensed ? _toggle() : showLicenseCardViewer(context, licensed),
        child: LicenseCardView(licensed: licensed),
      ),
    );
  }
}

/// 展开区里那一块「已激活信息」。
///
/// 「已激活」这三个字、那句「永久全功能可用」，以及许可证 ID / 签发日期 /
/// 设备数，全都在这里——**平时一个字都不露**。
///
/// 卡面上已经写着「已激活」了，页面上再摆一条「已激活 · RSYNC1-T」是重复：
/// 用户扫一眼卡片就知道自己在哪一档，想看细节时点一下卡片才展开。
class _LicenseDetailPanel extends StatelessWidget {
  const _LicenseDetailPanel({required this.info});

  final LicenseInfo? info;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.surfaceBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: AppColors.priorityLow.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(
                  Icons.check_rounded,
                  size: 17,
                  color: AppColors.priorityLow,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  tr('已激活'),
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: AppColors.ink,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            tr('永久全功能可用：同步、强提醒、外观自定义都已解锁。'),
            style: TextStyle(
              fontSize: 12.5,
              height: 1.55,
              color: AppColors.inkSecondary,
            ),
          ),
          const SizedBox(height: 12),
          _detailRow(tr('许可证 ID'), info?.shortId ?? '—'),
          const SizedBox(height: 8),
          _detailRow(tr('签发日期'), info?.issuedDay ?? '—'),
          const SizedBox(height: 8),
          _detailRow(tr('最多设备数'), info == null ? '—' : '${info!.maxDevices}'),
        ],
      ),
    );
  }
}

/// 全屏看许可证卡：未激活时点卡片进来。
///
/// 卡面上带着购买二维码，缩在页面上看不清，也存不下来。这里放大 + 一个
/// 「下载图片」按钮——用户能看清，也能把图存到手机上。
Future<void> showLicenseCardViewer(BuildContext context, bool licensed) async {
  Haptics.select();
  await showDialog<void>(
    context: context,
    builder: (dialogContext) => _LicenseCardViewer(licensed: licensed),
  );
}

/// 全屏看大图 + 下载。
class _LicenseCardViewer extends StatefulWidget {
  const _LicenseCardViewer({required this.licensed});

  final bool licensed;

  @override
  State<_LicenseCardViewer> createState() => _LicenseCardViewerState();
}

class _LicenseCardViewerState extends State<_LicenseCardViewer> {
  bool _saving = false;

  /// 卡片这一块的边界：存图时把它拍成 PNG。
  final GlobalKey _cardKey = GlobalKey();

  /// 把这张卡存到手机上。
  ///
  /// 卡面是用代码画出来的，没有现成的图片文件可存——所以这里把这一块渲染成
  /// 位图再交给原生。写相册是原生的活（Dart 没有写公共目录的权限）：
  /// Android 10 以后直接进系统相册，更早的版本存到应用目录并拉起系统的看图
  /// 程序。
  Future<void> _download() async {
    setState(() => _saving = true);
    final bytes = await _capture();
    final result = bytes == null
        ? 'failed'
        : await const MediaBridge().saveImageBytes(
            bytes,
            displayName: 'RemindSync-license.png',
          );
    if (!mounted) return;
    setState(() => _saving = false);
    showToast(
      context,
      switch (result) {
        'saved' => tr('已保存到相册'),
        'opened' => tr('已保存，请在看图程序里另存'),
        'unavailable' => tr('这台设备上暂时存不了'),
        _ => tr('保存失败，请稍后再试'),
      },
    );
  }

  /// 把卡片这一块拍成 PNG。
  Future<Uint8List?> _capture() async {
    final boundary = _cardKey.currentContext?.findRenderObject();
    if (boundary is! RenderRepaintBoundary) return null;
    final image = await boundary.toImage(pixelRatio: 3.0);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    return data?.buffer.asUint8List();
  }

  @override
  Widget build(BuildContext context) {
    // 明暗变了整块重建一次：弹窗也是被推出来的路由，不会自己跟着主题走。
    final brightness = Theme.of(context).brightness;
    return KeyedSubtree(
      key: ValueKey<String>('license-viewer-${brightness.name}'),
      child: Dialog(
        backgroundColor: Colors.transparent,
        // 整屏：卡片是 16:9 的，横着摆也只有这么宽——能占多少是多少。
        insetPadding: EdgeInsets.zero,
        child: Material(
          color: const Color(0xF2101012),
          borderRadius: BorderRadius.zero,
          child: SafeArea(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // 比页面上那张大一圈：页面上 350dp 宽，这里放到 520。
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 520),
                      child: RepaintBoundary(
                        key: _cardKey,
                        child: LicenseCardView(licensed: widget.licensed),
                      ),
                    ),
                    const SizedBox(height: 20),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            onPressed: () => Navigator.of(context).pop(),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: const Color(0xFFFFFFFF),
                              side: const BorderSide(color: Color(0x33FFFFFF)),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8),
                              ),
                            ),
                            child: Text(tr('关闭')),
                          ),
                        ),
                        // 存相册走的是原生通道；网页版没有这个能力，按钮隐藏。
                        if (PlatformCaps.supportsMediaSave) ...[
                          const SizedBox(width: 12),
                          Expanded(
                            child: FilledButton(
                              onPressed: _saving ? null : _download,
                              style: FilledButton.styleFrom(
                                backgroundColor: AppColors.onInk,
                                foregroundColor: AppColors.ink,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8),
                                ),
                              ),
                              child: Text(_saving ? tr('保存中…') : tr('下载图片')),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 状态条：试用期还剩几天 / 试用结束停用了什么。
///
/// **已激活时这一条整个不出现**：卡面上已经写着「已激活」，页面上再摆一遍
/// 是重复；许可证的细节收在卡片下面的展开区里，想看时点一下卡片。
class _StatusStrip extends StatelessWidget {
  const _StatusStrip();

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: LicenseStore.instance,
      builder: (context, _) {
        final store = LicenseStore.instance;
        switch (store.entitlement) {
          case Entitlement.trial:
            return _strip(
              icon: Icons.hourglass_top_rounded,
              iconColor: AppColors.ink,
              title:
                  tr('试用中 · 还剩 {n} 天', args: {'n': '${store.trialDaysLeft}'}),
              subtitle: tr(
                '试用期内全功能可用。到期后外观自定义、强提醒、多设备同步会停用，本地待办与提醒照常。',
              ),
              progress: _TrialProgress(left: store.trialDaysLeft),
            );
          case Entitlement.licensed:
            return const SizedBox.shrink();
          case Entitlement.free:
            return _strip(
              icon: Icons.lock_outline_rounded,
              iconColor: AppColors.inkSecondary,
              title: tr('未激活 · 试用已结束'),
              subtitle: tr('本地待办照常，其余暂时收起'),
              detail: Column(
                children: [
                  _detailLine(
                    tr('已停用：外观自定义（颜色 / 圆角 / 底部栏 / 背景）、强提醒、多设备同步。'),
                    muted: true,
                  ),
                  const SizedBox(height: 6),
                  _detailLine(tr('仍可用：本地待办、提醒、日历、搜索、备份。')),
                  const SizedBox(height: 6),
                  _detailLine(
                    tr('输入激活码即可恢复；原来的外观与强提醒设置会自动回来，数据没有丢。'),
                    muted: true,
                  ),
                ],
              ),
            );
        }
      },
    );
  }

  /// 试用 / 试用结束两种状态共用的外壳。
  Widget _strip({
    required IconData icon,
    required Color iconColor,
    required String title,
    required String subtitle,
    Widget? detail,
    Widget? progress,
  }) {
    return Padding(
      // 上边距挂在这一条自己身上：已激活时整条不出现，间距也跟着一起
      // 消失，不会在页面上留一段没有东西的空档。
      padding: const EdgeInsets.only(top: _gap),
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: AppColors.surfaceBorder),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    color: iconColor.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(icon, size: 17, color: iconColor),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    title,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: AppColors.ink,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              subtitle,
              style: TextStyle(
                fontSize: 12.5,
                height: 1.55,
                color: AppColors.inkSecondary,
              ),
            ),
            if (progress != null) ...[
              const SizedBox(height: 12),
              progress,
            ],
            if (detail != null) ...[
              const SizedBox(height: 10),
              detail,
            ],
          ],
        ),
      ),
    );
  }
}

/// 试用期的进度条：按天分段，剩几天就亮几格。
///
/// 分段而不是一根连续的条：三天试用期一眼能数出「还剩几格」，比一个百分比
/// 好懂。
class _TrialProgress extends StatelessWidget {
  const _TrialProgress({required this.left});

  final int left;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        for (var i = 0; i < kTrialDays; i++) ...[
          if (i > 0) const SizedBox(width: 6),
          Expanded(
            child: Container(
              height: 6,
              decoration: BoxDecoration(
                color: i < left ? AppColors.ink : AppColors.surfaceBorder,
                borderRadius: BorderRadius.circular(3),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// 展开区里的一行「标签：值」。
Widget _detailRow(String label, String value) => Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: TextStyle(fontSize: 12.5, color: AppColors.inkTertiary),
          ),
        ),
        Text(
          value,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: AppColors.ink,
          ),
        ),
      ],
    );

/// 状态条里的一段说明。
Widget _detailLine(String text, {bool muted = false}) => Text(
      text,
      style: TextStyle(
        fontSize: 12.5,
        height: 1.5,
        color: muted ? AppColors.inkTertiary : AppColors.inkSecondary,
      ),
    );

/// 购买入口：二维码 + 一句「买完把码粘上去」。
///
/// 只在**没激活**时出现。已激活时整块换成许可证信息。
class _BuyBlock extends StatelessWidget {
  const _BuyBlock();

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: LicenseStore.instance,
      builder: (context, _) {
        final store = LicenseStore.instance;
        // 判断是「没激活」而不是「没全功能」：试用期内用户确实还没买，
        // 把他挡在二维码外面没有道理。已激活时整块不出现。
        //
        // 看 [LicenseStore.entitlement] 而不是 [LicenseStore.activated]：两者
        // 在生产环境里等价，但 entitlement 是**授权状态**本身，测试用
        // debugSetAccess 锚定时也准；activated 只看有没有解出许可证信息。
        if (store.entitlement == Entitlement.licensed) {
          return const SizedBox.shrink();
        }
        // 明暗从 Theme 读：这一页是被推出来的独立页，依赖 Theme 才会跟着
        // 深浅色一起重画（二维码也得换成另一张）。
        final brightness = Theme.of(context).brightness;
        return Container(
          key: const ValueKey('license_buy_qr'),
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 18),
          decoration: BoxDecoration(
            color: AppColors.insetCard,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                tr('还没有激活码？'),
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: AppColors.ink,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                tr('扫码购买激活码 · 购买后把激活码粘贴到下面的「输入激活码」里'),
                style: TextStyle(
                    fontSize: 12.5, height: 1.5, color: AppColors.inkTertiary),
              ),
              const SizedBox(height: 14),
              // 二维码不能点开放大，所以限宽给到 150dp：够大才扫得稳。
              Center(
                child: ClipRRect(
                  // 圆角和卡片本身一致：图贴在卡片里，不该出现第二种圆角。
                  borderRadius: BorderRadius.circular(8),
                  // 先按正方形占好位置——图片是异步解码的，不占位的话卡片
                  // 会先塌一下、再被撑开。
                  child: SizedBox(
                    width: 150,
                    height: 150,
                    child: Image.asset(
                      // 深浅两套：浅色模式用黑码浅底，深色模式用白码深底，
                      // 两张的底色都等于卡面自己的底色，二维码是「化」进去的。
                      licenseQrAssetFor(brightness),
                      fit: BoxFit.contain,
                      // 图挂了（打包漏了资产 / 文件坏了）也不能把整张卡片
                      // 带崩：换成一段说明，用户照样知道去哪儿买。
                      errorBuilder: (context, error, stackTrace) =>
                          _buyLicenseQrFallback(),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// 二维码加载失败时的兜底说明。
Widget _buyLicenseQrFallback() {
  return Container(
    width: 150,
    height: 120,
    padding: const EdgeInsets.all(12),
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: AppColors.surface,
      borderRadius: BorderRadius.circular(8),
      border: Border.all(color: AppColors.surfaceBorder),
    ),
    child: Text(
      tr('购买二维码没能加载出来。可以到爱发电搜索「RemindSync」购买激活码。'),
      textAlign: TextAlign.center,
      style: TextStyle(fontSize: 12, height: 1.5, color: AppColors.inkTertiary),
    ),
  );
}

/// 输入激活码的对话框。验签通过才落盘，失败时给一句人话。
Future<void> showLicenseCodeDialog(BuildContext context) async {
  final controller = TextEditingController();
  var busy = false;
  String? inlineError;

  Future<void> submit(Element dialogContext) async {
    final code = controller.text.trim();
    if (code.isEmpty) return;
    busy = true;
    inlineError = null;
    dialogContext.markNeedsBuild();
    try {
      await LicenseStore.instance.activate(code);
      if (!dialogContext.mounted) return;
      Navigator.of(dialogContext).pop();
      if (!context.mounted) return;
      showToast(context, tr('激活成功，强提醒与同步已解锁'));
    } on LicenseError catch (error) {
      inlineError = tr(error.messageKey);
      busy = false;
      if (dialogContext.mounted) dialogContext.markNeedsBuild();
    } on Object catch (error) {
      // 只给用户一句人话。技术细节进日志，绝不把它铺在对话框里。
      debugPrint('license activate failed: $error');
      inlineError = tr('激活失败，请稍后再试；多次失败请把激活码发给客服核对。');
      busy = false;
      if (dialogContext.mounted) dialogContext.markNeedsBuild();
    }
  }

  await showDialog<void>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (dialogContext, setDialogState) {
        // StatefulBuilder 的 setState 才是这里的正主；上面用 markNeedsBuild
        // 只是为了让 submit() 不依赖闭包捕获。
        return AlertDialog(
          backgroundColor: AppColors.settingsSurfaceRaised,
          title: Text(tr('输入激活码')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: controller,
                autofocus: true,
                enabled: !busy,
                minLines: 2,
                maxLines: 5,
                style: TextStyle(fontSize: 13, color: AppColors.ink),
                decoration: InputDecoration(hintText: tr('粘贴激活码（RSYNC1.…）')),
              ),
              if (inlineError != null) ...[
                const SizedBox(height: 8),
                Text(
                  inlineError!,
                  style:
                      const TextStyle(fontSize: 12, color: Color(0xFFE5484D)),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: busy ? null : () => Navigator.of(dialogContext).pop(),
              child: Text(tr('取消')),
            ),
            TextButton(
              onPressed: busy ? null : () => submit(dialogContext as Element),
              child: Text(busy ? tr('激活中…') : tr('激活')),
            ),
          ],
        );
      },
    ),
  );
  controller.dispose();
}

/// 主按钮：输入激活码。
class _ActivateButton extends StatelessWidget {
  const _ActivateButton();

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 50,
      width: double.infinity,
      child: FilledButton(
        key: const ValueKey('license_activate_button'),
        onPressed: () => showLicenseCodeDialog(context),
        style: FilledButton.styleFrom(
          backgroundColor: AppColors.ink,
          foregroundColor: AppColors.onInk,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
          ),
          textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
        ),
        child: Text(tr('输入激活码')),
      ),
    );
  }
}

/// 页面最下面那三条说明：买断制、离线验签、数据归谁。
///
/// 「买断」这件事和「数据在你自己手里」是这个产品最该说清楚的两件事，放在
/// 购买入口正下方，用户扫完码顺手就看到了。
///
/// 三条装进**一张卡片**：以前是三行裸文字浮在页面底色上，跟上面那些带描边
/// 的面板不是一伙，看着像还没做完。现在和详情面板、状态条是同一套——同一个
/// 圆角、同一种描边、同一块图标底。
class _LicenseNotes extends StatelessWidget {
  const _LicenseNotes();

  @override
  Widget build(BuildContext context) {
    final notes = <({IconData icon, String text})>[
      (icon: Icons.credit_card_rounded, text: tr('一次付费，永久使用，没有订阅、没有续费。')),
      (
        icon: Icons.lock_outline_rounded,
        text: tr('离线验签：激活码在本机验签，不联网、不上传任何信息。')
      ),
      (icon: Icons.folder_rounded, text: tr('数据归你：任务存在本机，同步走你自己的网盘。')),
    ];
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.surfaceBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < notes.length; i++) ...[
            // 行与行之间也是那一个间距。
            if (i > 0) const SizedBox(height: _gap),
            _noteRow(notes[i].icon, notes[i].text),
          ],
        ],
      ),
    );
  }

  /// 一条说明：左边一块图标底，右边一句话。
  Widget _noteRow(IconData icon, String text) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 26,
          height: 26,
          decoration: BoxDecoration(
            color: AppColors.ink.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(icon, size: 15, color: AppColors.inkSecondary),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              fontSize: 12.5,
              height: 1.55,
              color: AppColors.inkSecondary,
            ),
          ),
        ),
      ],
    );
  }
}
