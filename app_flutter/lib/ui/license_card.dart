import 'package:flutter/material.dart';

import '../l10n/app_locale.dart';
import 'app_icons.dart';
import 'theme.dart';

/// 购买二维码：浅色一套（黑码浅底）、深色一套（白码深底）。
///
/// 两张图的底色正好等于卡面自己的底色（#E3E3E3 / #191919），所以二维码贴在
/// 卡面上是「化」进去的，不会像一块浮着的方贴纸。
const String kLicenseQrLight = 'assets/images/license-qr-light.png';
const String kLicenseQrNight = 'assets/images/license-qr-night.png';

/// 爱发电的小兔子：浅色一套（黑）、深色一套（白）。
///
/// 两只都是透明底，只有线条有颜色，贴在任何底色上都干净。
const String kAfdianLogoLight = 'assets/images/afdian-logo-light.png';
const String kAfdianLogoNight = 'assets/images/afdian-logo-night.png';

/// 当前模式下该用哪一张二维码 / 哪一个兔子。
///
/// 明暗由调用方给：卡面住在**被推出来的**独立页上，那一页不跟着
/// [AppColors] 的全局值一起重画（全局值自己不会通知），只有依赖 Theme
/// 的组件才会在切换深浅色时重画。
String licenseQrAssetFor(Brightness brightness) =>
    brightness == Brightness.dark ? kLicenseQrNight : kLicenseQrLight;

String afdianLogoAssetFor(Brightness brightness) =>
    brightness == Brightness.dark ? kAfdianLogoNight : kAfdianLogoLight;

/// 按全局明暗取的那一张（给能跟着全局重画的地方用）。
String get licenseQrAsset => licenseQrAssetFor(AppColors.brightness);

String get afdianLogoAsset => afdianLogoAssetFor(AppColors.brightness);

/// 许可证卡片：一张银行卡样式的证。
///
/// 以前这是一张**照片**（一整张深色的图），深浅色只能二选一：切到浅色模式时
/// 它还是深色的，整页看着像贴了一张别人家的图过来。现在这张卡是用代码画出来
/// 的，底色、文字、二维码、图标全部跟着明暗走：
///
///  * 底色：浅色 #E3E3E3，深色 #191919；
///  * 点缀色 #9373D5：品牌标志、状态字、二维码边框都靠它点一下；
///  * 图标与文字全是矢量，切到任意密度都不会糊。
///
/// 卡片本身仍然是**一个可以点的按钮**：已激活时点一下展开许可证信息，没激活时
/// 点一下全屏看大图。
///
/// 两种状态**一样大**（都是 16:9）：卡片是页面最上面那块内容，已激活时把它
/// 压扁一档，整页的重心就会往上飘。内容少的那部分靠中间那句「全部功能已解锁」
/// 填上，不是靠缩卡片。
class LicenseCardView extends StatelessWidget {
  const LicenseCardView({super.key, required this.licensed});

  /// 已激活（白卡）／没激活（紫卡）。
  final bool licensed;

  @override
  Widget build(BuildContext context) {
    const accent = AppColors.licenseAccent;
    // 明暗从 Theme 读：这一页是被推出来的独立页，依赖 Theme 才会跟着
    // 深浅色一起重画（AppColors 是静态值，自己不会通知任何人）。
    final brightness = Theme.of(context).brightness;
    final ink = AppColors.licenseCardInkFor(brightness);
    final ink2 = AppColors.licenseCardInkSecondaryFor(brightness);
    return AspectRatio(
      // 两种状态一样大：以前已激活压到 2.2，结果整页的重心往上飘，
      // 卡片和下面那张对比表不在一个重量上。
      aspectRatio: 16 / 9,
      child: Container(
        decoration: BoxDecoration(
          color: AppColors.licenseCardFor(brightness),
          borderRadius: BorderRadius.circular(8),
        ),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 15, 18, 15),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _topRow(accent: accent, ink: ink, ink2: ink2),
              // 中间那一段上下留一样的空白：卡面内容不多不少，正好居中，
              // 和页面上的其它元素平衡。
              const Spacer(flex: 3),
              // 未激活：中间是品牌（下面还跟着二维码，中间需要一点呼吸）。
              // 已激活：中间写「全部功能已解锁」——空着那一片反而像漏了东西。
              if (licensed)
                _unlockedNote(accent: accent, ink2: ink2)
              else
                _brandRow(accent: accent, ink: ink, ink2: ink2),
              const Spacer(flex: 3),
              _bottomRow(
                accent: accent,
                ink: ink,
                ink2: ink2,
                licensed: licensed,
                brightness: brightness,
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 顶上一行：左边是卡片的「芯片」图案，右边是状态。
  Widget _topRow({
    required Color accent,
    required Color ink,
    required Color ink2,
  }) {
    return Row(
      children: [
        _chip(accent: accent, ink: ink),
        const Spacer(),
        if (licensed)
          Text(
            tr('已激活'),
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w900,
              letterSpacing: 0.2,
              color: accent,
            ),
          )
        else
          // 「一次买断」用点缀色，「永久使用」用正文色：一眼就分得清哪句是承诺。
          Text.rich(
            TextSpan(
              children: [
                TextSpan(
                  text: tr('一次买断'),
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w900,
                    color: accent,
                  ),
                ),
                const TextSpan(text: ' '),
                TextSpan(
                  text: tr('永久使用'),
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w900,
                    color: ink,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  /// 卡片左上角那两枚圆点（银行卡芯片的影子）。
  ///
  /// **两枚一样大、同一条水平中线上**。以前是 19 和 16、一个 top:0 一个
  /// top:2，视觉上一大一小还歪着——用户一眼就看出来「不对齐」。
  ///
  /// 现在两枚同直径（[_chipDot]），垂直居中、水平重叠三分之一，读起来是
  /// 一个对称的芯片图案。
  Widget _chip({required Color accent, required Color ink}) {
    const dot = _chipDot;
    return SizedBox(
      width: dot * 2 - _chipOverlap,
      height: dot,
      child: Stack(
        children: [
          Positioned(
            left: 0,
            top: 0,
            child: Container(
              width: dot,
              height: dot,
              decoration: BoxDecoration(color: ink, shape: BoxShape.circle),
            ),
          ),
          Positioned(
            // 第二枚压在右半边：两个圆心仍然在同一条水平线上。
            left: dot - _chipOverlap,
            top: 0,
            child: Container(
              width: dot,
              height: dot,
              decoration: BoxDecoration(
                color: accent,
                shape: BoxShape.circle,
                // 一枚浅色圆压在深色圆上时，边界靠一圈细环分开，不然糊成一块。
                border: Border.all(color: ink.withValues(alpha: 0.18)),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 芯片圆的直径。
  static const double _chipDot = 18;

  /// 两枚圆重叠多少。
  static const double _chipOverlap = 6;

  /// 中间一行：品牌标志 + 「许可证」。
  Widget _brandRow({
    required Color accent,
    required Color ink,
    required Color ink2,
  }) {
    return Row(
      children: [
        AppIcon(AppIcons.license, size: 19, color: accent),
        const SizedBox(width: 8),
        Text(
          'RemindSync',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w900,
            letterSpacing: -0.2,
            color: ink,
          ),
        ),
        const Spacer(),
        Text(
          tr('许可证'),
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w800,
            color: ink2,
          ),
        ),
      ],
    );
  }

  /// 已激活时中间那一段：一句「全部功能已解锁」加一行副标题。
  ///
  /// 这段以前是**空的**（品牌收到底部之后中间留了一大片白），看着像卡片少画了
  /// 东西。现在把它填上：用户最想听的一句话——买完了，什么都能用。
  Widget _unlockedNote({required Color accent, required Color ink2}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          tr('全部功能已解锁'),
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w900,
            letterSpacing: -0.2,
            color: accent,
          ),
        ),
        const SizedBox(height: 5),
        Text(
          tr('同步 · 强提醒 · 外观自定义'),
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            color: ink2,
          ),
        ),
      ],
    );
  }

  /// 底下一行。
  ///
  ///  **没激活**：爱发电小兔子 + 「爱发电·扫码支持」+ 购买二维码。
  ///  **已激活**：就是品牌那一行（应用名 +「许可证」）。**不再出现爱发电、扫码，
  ///  也不再摆右下角那张证书方块**——用户已经买过了，再摆一次「扫码支持」既没用
  ///  也显得没完没了；那张 44×44 的盾牌是卡面上唯一的装饰，撤掉之后中间那段
  ///  「全部功能已解锁」正好补上它的位置。
  Widget _bottomRow({
    required Color accent,
    required Color ink,
    required Color ink2,
    required bool licensed,
    required Brightness brightness,
  }) {
    if (licensed) {
      return _brandRow(accent: accent, ink: ink, ink2: ink2);
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Image.asset(
          afdianLogoAssetFor(brightness),
          width: 26,
          height: 20,
          fit: BoxFit.contain,
        ),
        const SizedBox(width: 7),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(bottom: 2),
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: tr('爱发电'),
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: accent,
                    ),
                  ),
                  TextSpan(
                    text: tr('·扫码支持'),
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: ink2,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Image.asset(
          licenseQrAssetFor(brightness),
          width: 56,
          height: 56,
          fit: BoxFit.contain,
        ),
      ],
    );
  }
}

/// 功能对比表：普通版和激活后差在哪。
///
/// 以前这也是一张深色的照片，切到浅色模式时它不变——整页两张「贴上去的图」。
/// 现在用代码画：底色跟着明暗走（浅色 #E3E3E3 / 深色 #191919），对勾用矢量
/// 图标放大到任何密度都不糊。
class LicenseCompareTable extends StatelessWidget {
  const LicenseCompareTable({super.key});

  /// 表格的每一行：功能名 + 普通版有没有 + 激活后有没有。
  ///
  /// 每次调用都重新生成：[tr()] 是在调用时读当前语言的，缓存成常量会导致切换
  /// 语言后这一页还是旧文案。
  List<({String label, bool free, bool paid})> _rows() =>
      <({String label, bool free, bool paid})>[
        (
          label: tr('待办·提醒·日历·小部件'),
          free: true,
          paid: true,
        ),
        (
          label: tr('多设备同步（自填WebDAV）'),
          free: false,
          paid: true,
        ),
        (
          label: tr('强提醒（全屏）'),
          free: false,
          paid: true,
        ),
        (
          label: tr('外观自定义（后续持续更新）'),
          free: false,
          paid: true,
        ),
        (
          label: tr('后续更新的功能'),
          free: false,
          paid: true,
        ),
      ];

  @override
  Widget build(BuildContext context) {
    const accent = AppColors.licenseAccent;
    // 明暗从 Theme 读：这一页是被推出来的独立页，依赖 Theme 才会跟着
    // 深浅色一起重画。
    final brightness = Theme.of(context).brightness;
    final ink = AppColors.licenseCardInkFor(brightness);
    final ink2 = AppColors.licenseCardInkSecondaryFor(brightness);
    final divider = AppColors.licenseCardDividerFor(brightness);
    final rows = _rows();
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(
        color: AppColors.licenseCardFor(brightness),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  tr('普通\\激活'),
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: ink,
                  ),
                ),
              ),
              SizedBox(
                width: _column,
                child: Text(
                  tr('普通'),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: ink2,
                  ),
                ),
              ),
              SizedBox(
                width: _column,
                child: Text(
                  tr('激活后'),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: ink,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Divider(height: 1, thickness: 1, color: divider),
          for (final row in rows) ...[
            const SizedBox(height: 11),
            Row(
              children: [
                Expanded(
                  child: Text(
                    row.label,
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.35,
                      fontWeight: FontWeight.w600,
                      color: ink,
                    ),
                  ),
                ),
                SizedBox(
                  width: _column,
                  child: _mark(row.free, accent: accent, ink2: ink2),
                ),
                SizedBox(
                  width: _column,
                  child: _mark(row.paid, accent: accent, ink2: ink2),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  /// 「有」画一个对勾，「没有」画一横。
  ///
  /// 普通版那一列的对勾是灰的：它只是说明「这一项本来就有」，不是升级的理由；
  /// 激活后那一列是点缀色，一眼就看出差在哪。
  Widget _mark(bool on, {required Color accent, required Color ink2}) {
    if (on) {
      return AppIcon(AppIcons.check, size: 17, color: accent);
    }
    return Container(
      alignment: Alignment.center,
      child: Container(
        width: 10,
        height: 2,
        decoration: BoxDecoration(
          color: ink2.withValues(alpha: 0.55),
          borderRadius: BorderRadius.circular(1),
        ),
      ),
    );
  }

  /// 两列的宽度：表头和内容对得上，勾才不会东倒西歪。
  static const double _column = 56;
}
