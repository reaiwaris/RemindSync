import 'package:flutter/material.dart';

import '../data/license.dart';
import '../data/platform_caps.dart';
import '../l10n/app_locale.dart';
import 'adaptive.dart';
import 'haptics.dart';
import 'theme.dart';
import 'toast_overlay.dart';

/// 爱发电商品页的截图（限宽 180dp，点一下能放大）。
const String _buyLicenseAsset = 'assets/images/buy-license.jpg';

/// 「许可证」独立页。
///
/// 以前这些内容是设置页里一张可展开的卡片，藏在页面最下面——用户想找「怎么
/// 买」「我的许可证是哪一串」时，要么滚到底，要么根本不知道有这一张卡。
///
/// 现在它是**一页**：设置里点「许可证」直接推过来，首页那颗悬浮按钮也推过来。
/// 页面按「我现在是什么状态 → 我能得到什么 → 我该怎么做」三段排：
///
///  1. 状态卡：试用中 / 已激活 / 试用结束，各有各的写法；
///  2. 功能对比：普通版和激活后差在哪，一眼看完；
///  3. 输入激活码 + 扫码购买。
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
                const SizedBox(height: 16),
                const _StatusHero(),
                const SizedBox(height: 22),
                _sectionLabel(tr('功能对比')),
                const SizedBox(height: 8),
                const LicenseCompare(),
                const SizedBox(height: 18),
                const _ActivateButton(),
                const SizedBox(height: 14),
                const _BuyCard(),
                const SizedBox(height: 18),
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

/// 顶部那张状态卡：试用中 / 已激活 / 试用结束，各有各的写法。
class _StatusHero extends StatelessWidget {
  const _StatusHero();

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: LicenseStore.instance,
      builder: (context, _) {
        final store = LicenseStore.instance;
        switch (store.entitlement) {
          case Entitlement.trial:
            return _heroCard(
              icon: Icons.vpn_key_rounded,
              badge: tr('试用中'),
              headline: tr('还剩 {n} 天', args: {'n': '${store.trialDaysLeft}'}),
              subtitle: tr(
                '试用期内全功能可用。到期后外观自定义、强提醒、多设备同步会停用，本地待办与提醒照常。',
              ),
              progress: _TrialProgress(left: store.trialDaysLeft),
            );
          case Entitlement.licensed:
            final info = store.info;
            return _heroCard(
              icon: Icons.check_rounded,
              badge: tr('已激活'),
              headline: tr('已激活 · {id}', args: {'id': info?.shortId ?? '—'}),
              subtitle: tr('永久全功能可用：同步、强提醒、外观自定义都已解锁。'),
              detail: info == null
                  ? null
                  : Column(
                      children: [
                        _detailRow(tr('许可证 ID'), info.shortId),
                        _detailRow(tr('签发日期'), info.issuedDay),
                        _detailRow(tr('最多设备数'), '${info.maxDevices}'),
                      ],
                    ),
            );
          case Entitlement.free:
            return _heroCard(
              icon: Icons.lock_outline_rounded,
              badge: tr('未激活 · 试用已结束'),
              headline: tr('本地待办照常，其余暂时收起'),
              subtitle: tr(
                '输入激活码即可恢复；原来的外观与强提醒设置会自动回来，数据没有丢。',
              ),
              detail: Column(
                children: [
                  _detailLine(
                    tr('已停用：外观自定义（颜色 / 圆角 / 底部栏 / 背景）、强提醒、多设备同步。'),
                    muted: true,
                  ),
                  const SizedBox(height: 6),
                  _detailLine(tr('仍可用：本地待办、提醒、日历、搜索、备份。')),
                ],
              ),
            );
        }
      },
    );
  }

  /// 状态卡的外壳。三种状态共用，省得三份长得不一样。
  Widget _heroCard({
    required IconData icon,
    required String badge,
    required String headline,
    required String subtitle,
    Widget? detail,
    Widget? progress,
  }) {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 18),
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
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: AppColors.ink,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, size: 21, color: AppColors.onInk),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  badge,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: AppColors.inkSecondary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            headline,
            style: TextStyle(
              fontSize: 24,
              fontWeight: FontWeight.w700,
              height: 1.2,
              letterSpacing: -0.4,
              color: AppColors.ink,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            subtitle,
            style: TextStyle(
              fontSize: 13,
              height: 1.55,
              color: AppColors.inkSecondary,
            ),
          ),
          if (progress != null) ...[
            const SizedBox(height: 14),
            progress,
          ],
          if (detail != null) ...[
            const SizedBox(height: 14),
            detail,
          ],
        ],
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

/// 状态卡里的一行「标签：值」。
Widget _detailRow(String label, String value) => Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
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
      ),
    );

/// 状态卡里的一段说明。
Widget _detailLine(String text, {bool muted = false}) => Text(
      text,
      style: TextStyle(
        fontSize: 12.5,
        height: 1.5,
        color: muted ? AppColors.inkTertiary : AppColors.inkSecondary,
      ),
    );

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

/// 购买入口：二维码 + 一句「买完把码粘上去」。
///
/// 只在**没激活**时出现。图片是爱发电的商品页截图，限宽 180dp；点一下能放大
/// ——手机上缩到 180 宽二维码勉强能扫，但多数人更愿意放大再扫。
class _BuyCard extends StatelessWidget {
  const _BuyCard();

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
                tr('扫码购买激活码 · 购买后把激活码粘贴到上面的输入框'),
                style: TextStyle(
                    fontSize: 12.5, height: 1.5, color: AppColors.inkTertiary),
              ),
              const SizedBox(height: 14),
              Center(
                child: Semantics(
                  button: true,
                  label: tr('查看购买二维码大图'),
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => openBuyLicenseImage(context),
                    child: ClipRRect(
                      // 圆角和卡片本身一致：图贴在卡片里，不该出现第二种圆角。
                      borderRadius: AppRadius.card,
                      // 限宽 180dp；先按原图比例（750×1328）占好位置——图片是异步
                      // 解码的，不占位的话卡片会先塌一下、再被撑开。
                      child: SizedBox(
                        width: 180,
                        child: AspectRatio(
                          aspectRatio: 750 / 1328,
                          child: Image.asset(
                            _buyLicenseAsset,
                            fit: BoxFit.cover,
                            // 图挂了（打包漏了资产 / 文件坏了）也不能把整张卡片
                            // 带崩：换成一段说明，用户照样知道去哪儿买。
                            errorBuilder: (context, error, stackTrace) =>
                                _buyLicenseQrFallback(),
                          ),
                        ),
                      ),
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

/// 点二维码：放大看。再点一下关掉。
Future<void> openBuyLicenseImage(BuildContext context) async {
  Haptics.select();
  final maxHeight = MediaQuery.sizeOf(context).height * 0.72;
  await showDialog<void>(
    context: context,
    builder: (dialogContext) => Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(20),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => Navigator.of(dialogContext).pop(),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: ClipRRect(
            borderRadius: AppRadius.card,
            child: InteractiveViewer(
              maxScale: 4,
              child: Image.asset(
                _buyLicenseAsset,
                fit: BoxFit.contain,
                errorBuilder: (context, error, stackTrace) =>
                    _buyLicenseQrFallback(),
              ),
            ),
          ),
        ),
      ),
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

/// 页面最下面那三条说明：买断制、离线验签、数据归谁。
///
/// 「买断」这件事和「数据在你自己手里」是这个产品最该说清楚的两件事，放在
/// 购买入口正下方，用户扫完码顺手就看到了。
class _LicenseNotes extends StatelessWidget {
  const _LicenseNotes();

  @override
  Widget build(BuildContext context) {
    final notes = <({IconData icon, String text})>[
      (icon: Icons.credit_card_rounded, text: tr('一次付费，永久使用，没有订阅、没有续费。')),
      (icon: Icons.lock_outline_rounded, text: tr('离线验签：激活码在本机验签，不联网、不上传任何信息。')),
      (icon: Icons.folder_rounded, text: tr('数据归你：任务存在本机，同步走你自己的网盘。')),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final note in notes)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(note.icon, size: 16, color: AppColors.inkTertiary),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    note.text,
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.5,
                      color: AppColors.inkTertiary,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// 普通版和激活后的功能对比。
///
/// 这张表以前放在设置页的卡片里，现在跟状态卡放在一起：用户先知道自己缺什么，
/// 再看差在哪，最后才知道该做什么。
class LicenseCompare extends StatelessWidget {
  const LicenseCompare({super.key});

  @override
  Widget build(BuildContext context) {
    const allRows = <({String label, String free, String paid})>[
      (label: '本地待办 · 提醒 · 日历 · 小部件', free: '有', paid: '有'),
      (label: '导出 JSON / ICS', free: '有', paid: '有'),
      (label: '多设备同步（WebDAV 加密）', free: '—', paid: '有'),
      (label: '强提醒（到点全屏）', free: '—', paid: '有'),
      (label: '外观自定义（颜色 · 底部栏样式）', free: '—', paid: '有'),
    ];
    // iOS 没有全屏强提醒（见 `platform_caps.dart`），这一行就不该出现：
    // 摆着一项激活也拿不到的功能，比不摆更糟。
    final rows = PlatformCaps.supportsStrongReminder
        ? allRows
        : allRows.where((r) => r.label != '强提醒（到点全屏）').toList();

    return Container(
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppRadius.base),
        border: Border.all(color: AppColors.surfaceBorder),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Expanded(flex: 5, child: SizedBox()),
              Expanded(
                flex: 2,
                child: Text(
                  tr('普通'),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: AppColors.inkTertiary),
                ),
              ),
              Expanded(
                flex: 2,
                child: Text(
                  tr('激活后'),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w700,
                      color: AppColors.ink),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          for (final row in rows) ...[
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(
                children: [
                  Expanded(
                    flex: 5,
                    child: Text(
                      tr(row.label),
                      style: TextStyle(fontSize: 12.5, color: AppColors.ink),
                    ),
                  ),
                  Expanded(
                    flex: 2,
                    child: Text(
                      tr(row.free),
                      textAlign: TextAlign.center,
                      style: TextStyle(
                          fontSize: 12.5, color: AppColors.inkTertiary),
                    ),
                  ),
                  Expanded(
                    flex: 2,
                    child: Text(
                      tr(row.paid),
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                          fontSize: 12.5, fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            ),
            Divider(height: 1, thickness: 1, color: AppColors.divider),
          ],
        ],
      ),
    );
  }
}
