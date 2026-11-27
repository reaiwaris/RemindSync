import 'package:flutter/material.dart';

import '../data/license.dart';
import '../data/media_bridge.dart';
import '../l10n/app_locale.dart';
import 'adaptive.dart';
import 'haptics.dart';
import 'theme.dart';
import 'toast_overlay.dart';

/// 许可证卡片：像银行卡一样放在页面最上方。
///
/// 未激活是紫色那张，已激活是白色那张——颜色本身就是状态，用户不用读字。
const String _cardTrialAsset = 'assets/images/license-card-trial.png';
const String _cardActiveAsset = 'assets/images/license-card-active.png';

/// 功能对比图（普通 / 激活后）。
const String _compareAsset = 'assets/images/license-compare.png';

/// 购买二维码：从卡片原图上单独裁下来的高分辨率版本。
///
/// 卡片上的那个码在整张卡里只占很小一块，缩到屏幕宽度之后扫不稳；这张是原
/// 图分辨率裁出来的，同一个链接，扫得动。
const String _buyQrAsset = 'assets/images/license-qr.png';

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
    return Scaffold(
      backgroundColor: AppColors.canvas,
      body: SafeArea(
        top: false,
        bottom: false,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: ListView(
              padding: EdgeInsets.fromLTRB(
                  20, topInset(context) + 6, 20, bottomInset(context) + 28),
              children: [
                _header(context),
                const SizedBox(height: _gap),
                // 许可证卡片 + 它下面的展开区：点卡片才展开「已激活信息」。
                const _LicenseHeroSection(),
                // 状态条自带上边距：已激活时它整个不出现（见 _StatusStrip）。
                const _StatusStrip(),
                const SizedBox(height: _gap),
                _sectionLabel(tr('功能对比')),
                const SizedBox(height: _gap),
                const _CompareImage(),
                const SizedBox(height: _gap),
                const _ActivateButton(),
                const SizedBox(height: _gap),
                _sectionLabel(tr('购买说明')),
                const SizedBox(height: _gap),
                const _LicenseNotes(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _header(BuildContext context) {
    final backSide = AppLayout.of(context).isTablet ? 44.0 : 42.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          button: true,
          label: tr('返回'),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => Navigator.of(context).maybePop(),
            child: Container(
              width: backSide,
              height: backSide,
              decoration: BoxDecoration(
                color: AppColors.surface,
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.arrow_back_ios_new_rounded,
                size: 17,
                color: AppColors.ink,
              ),
            ),
          ),
        ),
        const SizedBox(height: 16),
        Text(tr('许可证'), style: AppText.pageTitle),
        const SizedBox(height: 3),
        Text(
          tr('一次付费，永久使用；不联网也能用'),
          style: AppText.pageSubtitle,
        ),
      ],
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

/// 最上方那张银行卡样式的许可证 —— 连同它下面那块可展开的内容。
///
/// 这张卡是一个 disclosure（可展开控件），**点击行为随授权状态而变**：
///
///  * 已激活：点一下，在下面展开「已激活」和许可证的细节（ID / 签发日期 /
///    设备数），再点一下收回去；
///  * 没激活：点一下，全屏看大图 + 下载——卡面上带着购买二维码，用户要能
///    看清、还要能存下来。
///
/// 卡片上那颗图标提示，说明「这张卡能点」：已激活时是展开/收起的箭头，
/// 没激活时是「看大图」。**不再有一行文字提示**——卡片上本来就写着
/// 「已激活」「未激活」，再说一遍是重复。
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
      final licensed = LicenseStore.instance.entitlement == Entitlement.licensed;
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
    final asset = licensed ? _cardActiveAsset : _cardTrialAsset;
    return Semantics(
      container: true,
      button: true,
      expanded: licensed ? expanded : null,
      label: licensed ? tr('已激活的许可证') : tr('未激活的许可证'),
      child: GestureDetector(
        key: const ValueKey('license_hero_card'),
        behavior: HitTestBehavior.opaque,
        onTap: () => licensed
            ? _toggle()
            : showLicenseCardViewer(context, asset),
        child: ClipRRect(
          // 圆角和这一页其它元素一致（卡片 / 面板 / 二维码 / 对比图都是
          // AppRadius.card）：只有卡面是直角，看着就像另一件东西。
          borderRadius: AppRadius.card,
          child: Stack(
            children: [
              AspectRatio(
                // 卡片原图是 6400×3600（16:9）。
                aspectRatio: 16 / 9,
                child: Image.asset(
                  asset,
                  width: double.infinity,
                  fit: BoxFit.cover,
                  // 图挂了（打包漏了资产 / 文件坏了）也不能把整页带崩。
                  errorBuilder: (context, error, stackTrace) =>
                      _heroFallback(licensed),
                ),
              ),
              // 徽标放在卡片正上方那条空白带上。
              //
              // 位置是量出来的：卡面四个角都被占了——左上两个圆、右上是标题、
              // 右下是二维码、左下是兔子/盾牌。压在任何一样上面都不好看，压在
              // 二维码上还扫不出来。两张卡唯一都空的地方，是标题和品牌名之间
              // 那条横带。
              Positioned.fill(
                child: Align(
                  alignment: const Alignment(0, -0.62),
                  child: _cardBadge(licensed, expanded),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 卡片上那颗提示：告诉用户「这张卡能点」，顺便说明点了会发生什么。
  Widget _cardBadge(bool licensed, bool expanded) {
    return Container(
      width: 26,
      height: 26,
      decoration: BoxDecoration(
        // 卡片本身是深色的：这里用一层薄薄的白，像卡面上镶的一粒玻璃珠——
        // 实心白圆太抢眼，会把注意力从二维码和标题上拽走。
        color: Colors.white.withValues(alpha: 0.16),
        shape: BoxShape.circle,
        border: Border.all(color: Colors.white.withValues(alpha: 0.28)),
      ),
      alignment: Alignment.center,
      child: Icon(
        licensed
            ? (expanded
                ? Icons.keyboard_arrow_up_rounded
                : Icons.keyboard_arrow_down_rounded)
            : Icons.fullscreen_rounded,
        size: 16,
        color: Colors.white.withValues(alpha: 0.92),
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
        borderRadius: AppRadius.card,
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
                  borderRadius: BorderRadius.circular(9),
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
Future<void> showLicenseCardViewer(BuildContext context, String asset) async {
  Haptics.select();
  await showDialog<void>(
    context: context,
    builder: (dialogContext) => _LicenseCardViewer(asset: asset),
  );
}

/// 全屏看大图 + 下载。
class _LicenseCardViewer extends StatefulWidget {
  const _LicenseCardViewer({required this.asset});

  final String asset;

  @override
  State<_LicenseCardViewer> createState() => _LicenseCardViewerState();
}

class _LicenseCardViewerState extends State<_LicenseCardViewer> {
  bool _saving = false;

  /// 把这张图存到手机上。
  ///
  /// 写相册是原生的活（Dart 没有写公共目录的权限）：Android 10 以后直接进
  /// 系统相册，更早的版本存到应用目录并拉起系统的看图程序。
  Future<void> _download() async {
    setState(() => _saving = true);
    final result = await const MediaBridge().saveAssetImage(
      widget.asset,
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

  @override
  Widget build(BuildContext context) {
    return Dialog(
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
                  ClipRRect(
                    borderRadius: AppRadius.card,
                    child: AspectRatio(
                      // 卡面原图就是 16:9，按这个比例摆，别的比例会拉伸。
                      aspectRatio: 16 / 9,
                      child: Image.asset(
                        widget.asset,
                        fit: BoxFit.cover,
                        errorBuilder: (context, error, stackTrace) => Container(
                          padding: const EdgeInsets.all(24),
                          color: AppColors.surface,
                          child: Text(
                            tr('许可证卡片没能加载出来。'),
                            textAlign: TextAlign.center,
                            style: TextStyle(
                                fontSize: 13, color: AppColors.inkSecondary),
                          ),
                        ),
                      ),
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
                              borderRadius:
                                  BorderRadius.circular(AppRadius.base),
                            ),
                          ),
                          child: Text(tr('关闭')),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: FilledButton(
                          onPressed: _saving ? null : _download,
                          style: FilledButton.styleFrom(
                            backgroundColor: AppColors.onInk,
                            foregroundColor: AppColors.ink,
                            shape: RoundedRectangleBorder(
                              borderRadius:
                                  BorderRadius.circular(AppRadius.base),
                            ),
                          ),
                          child:
                              Text(_saving ? tr('保存中…') : tr('下载图片')),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 图片没加载出来时的占位：一张同尺寸的深色卡，形状对得上，页面不会塌。
Widget _heroFallback(bool licensed) {
  return Container(
    decoration: BoxDecoration(
      color: licensed ? const Color(0xFF2A2A2C) : const Color(0xFF232326),
      borderRadius: AppRadius.card,
    ),
    alignment: Alignment.center,
    child: const Icon(
      Icons.vpn_key_rounded,
      size: 34,
      color: Color(0xFFB39CFF),
    ),
  );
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
              title: tr('试用中 · 还剩 {n} 天',
                  args: {'n': '${store.trialDaysLeft}'}),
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
          borderRadius: AppRadius.card,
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
                  borderRadius: BorderRadius.circular(9),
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

/// 功能对比图。
///
/// 这张图把「普通 / 激活后」的差别一次说清楚。**不能点开放大**——整页的照片
/// 一律按原样摆着，点哪儿都不会弹出一张大图。
class _CompareImage extends StatelessWidget {
  const _CompareImage();

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: AppRadius.card,
      child: Image.asset(
        _compareAsset,
        width: double.infinity,
        // 原图 6400×5192，比例照原样来，不拉伸。
        fit: BoxFit.contain,
        errorBuilder: (context, error, stackTrace) => Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(AppRadius.base),
          ),
          child: Text(
            tr('功能对比图没能加载出来。'),
            style: TextStyle(fontSize: 12.5, color: AppColors.inkTertiary),
          ),
        ),
      ),
    );
  }
}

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
        return Container(
          key: const ValueKey('license_buy_qr'),
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 18),
          decoration: BoxDecoration(
            color: AppColors.insetCard,
            borderRadius: AppRadius.card,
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
              // 二维码不能点开放大，所以限宽给到 180dp：够大才扫得稳。
              Center(
                child: ClipRRect(
                  // 圆角和卡片本身一致：图贴在卡片里，不该出现第二种圆角。
                  borderRadius: AppRadius.card,
                  // 先按正方形占好位置——图片是异步解码的，不占位的话卡片
                  // 会先塌一下、再被撑开。
                  child: SizedBox(
                    width: 180,
                    height: 180,
                    child: Image.asset(
                      _buyQrAsset,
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
    width: 180,
    height: 120,
    padding: const EdgeInsets.all(12),
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: AppColors.surface,
      borderRadius: AppRadius.card,
      border: Border.all(color: AppColors.surfaceBorder),
    ),
    child: Text(
      tr('购买二维码没能加载出来。可以到爱发电搜索「RemindSync」购买激活码。'),
      textAlign: TextAlign.center,
      style:
          TextStyle(fontSize: 12, height: 1.5, color: AppColors.inkTertiary),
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
              onPressed:
                  busy ? null : () => Navigator.of(dialogContext).pop(),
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
            borderRadius: BorderRadius.circular(AppRadius.base),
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
      (icon: Icons.lock_outline_rounded, text: tr('离线验签：激活码在本机验签，不联网、不上传任何信息。')),
      (icon: Icons.folder_rounded, text: tr('数据归你：任务存在本机，同步走你自己的网盘。')),
    ];
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: AppRadius.card,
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
