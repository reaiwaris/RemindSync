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
/// 点一下全屏看大图。右下角那颗小徽标说明「这张卡能点」。
class LicenseCardView extends StatelessWidget {
  const LicenseCardView({super.key, required this.licensed, this.trailing});

  /// 已激活（白卡）／没激活（紫卡）。
  final bool licensed;

  /// 顶上一行中间的那颗小徽标（提示「这张卡能点」）。
  ///
  /// 放在这里而不是叠在卡面上，是因为叠上去的位置随卡片宽度变（平板上卡片更
  /// 宽，按比例算会飘到别的行里）；交给卡片自己排，永远在两枚圆点和状态字
  /// 正中间。
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    const accent = AppColors.licenseAccent;
    // 明暗从 Theme 读：这一页是被推出来的独立页，依赖 Theme 才会跟着
    // 深浅色一起重画（AppColors 是静态值，自己不会通知任何人）。
    final brightness = Theme.of(context).brightness;
    final ink = AppColors.licenseCardInkFor(brightness);
    final ink2 = AppColors.licenseCardInkSecondaryFor(brightness);
    return AspectRatio(
      aspectRatio: 16 / 9,
      child: Container(
        decoration: BoxDecoration(
          color: AppColors.licenseCardFor(brightness),
          borderRadius: AppRadius.card,
        ),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 15, 18, 15),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _topRow(accent: accent, ink: ink, ink2: ink2),
              const Spacer(),
              _brandRow(accent: accent, ink: ink, ink2: ink2),
              const Spacer(),
              _bottomRow(
                accent: accent,
                ink2: ink2,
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
        if (trailing != null) ...[
          trailing!,
          const Spacer(),
        ],
        if (licensed)
          Text(
            tr('已激活'),
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w800,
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
                    fontWeight: FontWeight.w800,
                    color: accent,
                  ),
                ),
                const TextSpan(text: ' '),
                TextSpan(
                  text: tr('永久使用'),
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: ink,
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  /// 卡片左上角那两枚交叠的圆点（银行卡芯片的影子）。
  Widget _chip({required Color accent, required Color ink}) {
    return SizedBox(
      width: 34,
      height: 20,
      child: Stack(
        children: [
          Positioned(
            left: 0,
            top: 0,
            child: Container(
              width: 19,
              height: 19,
              decoration: BoxDecoration(color: ink, shape: BoxShape.circle),
            ),
          ),
          Positioned(
            left: 14,
            top: 2,
            child: Container(
              width: 16,
              height: 16,
              decoration: BoxDecoration(color: accent, shape: BoxShape.circle),
            ),
          ),
        ],
      ),
    );
  }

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
            fontWeight: FontWeight.w800,
            letterSpacing: -0.2,
            color: ink,
          ),
        ),
        const Spacer(),
        Text(
          tr('许可证'),
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: ink2,
          ),
        ),
      ],
    );
  }

  /// 底下一行：爱发电的小兔子 + 购买二维码。
  Widget _bottomRow({
    required Color accent,
    required Color ink2,
    required Brightness brightness,
  }) {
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
                      fontWeight: FontWeight.w700,
                      color: accent,
                    ),
                  ),
                  TextSpan(
                    text: tr('·扫码支持'),
                    style: TextStyle(fontSize: 11, color: ink2),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        if (licensed)
          // 已经买过了，右下角不再摆购买码，换成证件本身：一张带勾的证书。
          Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              color: accent.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(14),
            ),
            alignment: Alignment.center,
            child: AppIcon(AppIcons.license, size: 26, color: accent),
          )
        else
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
        borderRadius: AppRadius.card,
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
