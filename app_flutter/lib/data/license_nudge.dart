import 'license.dart';

/// 首页那颗「买许可证」悬浮按钮的可见性。
///
/// 只有一条规则：**还在试用期就提示，试用期一过就自己消失**。
///
/// * 试用期 = 首次安装之后的那几天（[kTrialDays]）。这三天是「新用户还在试用」
///   的窗口期，在窗口期里提醒一次买授权，是引导，不是长期挂在屏幕上的广告。
/// * 试用结束（[Entitlement.free]）按钮自己没了，不用用户去关。
/// * 已经买过（[Entitlement.licensed]）当然也不显示。
///
/// 这里**没有「关掉就不再出现」**：按钮上那颗叉已经去掉了，用户没法关它，
/// 它只跟着授权状态走。留着一条关不掉的开关，反而是给用户白添一个动作。
///
/// 判定写成纯函数（[shouldShow]），测试可以直接构造各种状态去验，不用真的把
/// 日期拨到三天之后。
class LicenseNudge {
  LicenseNudge._();

  /// 现在该不该画那颗按钮。
  ///
  /// [entitlement] 是当前授权状态；[loaded] 默认取授权状态有没有读出来。
  /// 还没读出来时先不画：用户刚打开应用就看到一颗不知道该不该出现的按钮，
  /// 比晚半秒出现更糟。
  static bool shouldShow(Entitlement entitlement, {bool? loaded}) {
    final isLoaded = loaded ?? LicenseStore.instance.loaded;
    if (!isLoaded) return false;
    return entitlement == Entitlement.trial;
  }
}
