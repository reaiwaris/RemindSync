import 'package:flutter/material.dart';

import '../data/onboarding.dart';
import '../data/platform_caps.dart';
import '../l10n/app_locale.dart';
import 'adaptive.dart';
import 'app_icons.dart';
import 'onboarding_permissions.dart';
import 'theme.dart';

/// 新手引导里的一页。
///
/// 每页四样东西：一枚大图标、主标题、2–3 行「怎么用」的说明。标题和正文在
/// [onboardingPages] 里已经过 `tr()`，切语言会跟着变。
///
/// [extra] 是可选的额外内容：最后一页用它挂上「权限配置」面板——那一页不再
/// 只是讲道理，而是让用户当场就能把权限放开。
class OnboardingGuidePage {
  const OnboardingGuidePage({
    required this.icon,
    required this.title,
    required this.lines,
    this.extra,
  });

  /// 图标 SVG（与全应用同一套 [AppIcons] 线性图标）。
  final String icon;

  /// 主标题（一句话说清这一页讲什么）。
  final String title;

  /// 2–3 行具体说明：讲这个功能在哪里、怎么用，不写空话。
  final List<String> lines;

  /// 说完之后还要给用户做点什么的一页，就在这里挂东西（最后一页的权限面板）。
  final WidgetBuilder? extra;
}

/// 引导的六页内容。
///
/// 顺序对应新用户第一次打开应用时最该知道的六件事：
/// 数据在哪 → 怎么加任务 → 没做完会怎样 → 复制怎么用 → 怎么多端同步 →
/// 哪些权限要开。每一步都留了「实际动作」，不是宣传语。
List<OnboardingGuidePage> onboardingPages() => [
      OnboardingGuidePage(
        icon: AppIcons.listCheck,
        title: tr('离线优先的待办，数据在你自己手里'),
        lines: [
          tr('所有任务先存在这台设备上：没有网络也能新建、勾选和查看。'),
          tr('不需要登录或注册，应用不会把你的清单传到任何服务器。'),
          if (PlatformCaps.supportsLockCard)
            tr('桌面小组件和锁屏强提醒都读这份本地数据，只有这一份。'),
        ],
      ),
      OnboardingGuidePage(
        icon: AppIcons.plus,
        title: tr('一句话就能加任务'),
        lines: [
          tr('点底部「+」，直接写「明天下午三点提醒我交方案」。'),
          tr('时间和标题会被自动拆开，到点前按你设的提前量提醒。'),
          tr('写完按回车就进清单，不用再逐项填时间。'),
        ],
      ),
      OnboardingGuidePage(
        icon: AppIcons.calendar,
        title: tr('今天没做完的，会一直留在「逾期」'),
        lines: [
          tr('「今日」只放今天到期的任务，做完会自动划掉。'),
          tr('过了截止时间还没完成，任务会进「逾期」，不会自己消失。'),
          tr('逾期任务一直排在最前面，直到你完成它或改一个时间。'),
        ],
      ),
      // 剪贴板识别依赖前台读剪贴板 / 无障碍服务；网页版不启用这一套，
      // 这一页也不出现（免得教用户一个在浏览器里点不到的功能）。
      if (PlatformCaps.supportsClipboardQuickAdd)
        OnboardingGuidePage(
          icon: AppIcons.edit,
          title: tr('复制一段文字，切回来就能变成任务'),
          lines: [
            tr('在微信、浏览器里复制一段带时间的文字，然后切回应用。'),
            tr('应用会弹一张识别卡，确认后直接加入清单；识别错了可以先改。'),
            tr('需要开启无障碍权限：设置 → 权限 → 无障碍服务。'),
          ],
        ),
      OnboardingGuidePage(
        icon: AppIcons.cloudCheck,
        title: tr('同步到你自己的网盘，本地加密后才上传'),
        lines: [
          tr('在「设置 → 同步」里填 WebDAV 地址、账号和应用密码。'),
          tr('数据先在本机加密，网盘上只有一份看不懂的密文。'),
          tr('换手机时用 12 词恢复码接回同一份数据；同一 Wi-Fi 下优先直连。'),
        ],
      ),
      // 权限页是 Android 原生能力：网页版 / iOS 没有「逐项权限」这回事，
      // 最后一页整页不出现（也不会去调权限通道）。
      if (PlatformCaps.supportsPermissionsPage)
        OnboardingGuidePage(
          icon: AppIcons.bell,
          title: tr('把权限开齐，提醒才不会被系统掐掉'),
          lines: [
            tr('下面每一项点一下，就跳到系统设置里对应的那一档。'),
            tr('开得越全，提醒越准，也越不容易被系统悄悄拦下。'),
          ],
          // 最后一页不只讲道理：把除无障碍外的全部权限列出来，当场就能放开。
          extra: (context) => const OnboardingPermissionsPanel(),
        ),
    ];

/// 现在该不该自动弹引导：只在「新用户第一次启动」时弹。
///
/// 两个条件缺一不可：
///   · [OnboardingGuide.loaded]：本地状态已经读过。没读过就弹，会在真正读出
///     「已经看过」之后再弹一次（老用户每次冷启动都被挡一下）。
///   · [OnboardingGuide.seen] 为 false：跳过或走完过的人不再看。
bool get shouldShowOnboarding =>
    OnboardingGuide.loaded && !OnboardingGuide.seen;

/// 播一遍新手引导；走完、跳过或按返回键离开都算「看过了」。
///
/// 落盘放在路由关掉之后统一做：这样不管用户从哪条路离开，都不会下次冷启动
/// 又被同一套引导挡一次。
Future<void> runOnboarding(
  BuildContext context, {
  VoidCallback? onFinished,
}) async {
  await showOnboardingGuide(context);
  await OnboardingGuide.markSeen();
  onFinished?.call();
}

/// 把引导弹到路由层。
///
/// 用 [showGeneralDialog] 而不是在首页里垫一层 Stack：首页的底部栏是
/// `Scaffold.bottomNavigationBar`，画在 body 之上，挂在 body 里的遮罩盖不住它。
/// 弹到路由层就什么都盖得住，而且它本来就是一整页，不想让用户点到后面的东西。
Future<void> showOnboardingGuide(BuildContext context) {
  return showGeneralDialog<void>(
    context: context,
    // 点遮罩不关：手滑一下就把引导关了，用户就再也见不到它了。
    barrierDismissible: false,
    barrierLabel: tr('新手引导'),
    barrierColor: AppColors.page,
    transitionDuration: const Duration(milliseconds: 240),
    pageBuilder: (context, animation, secondaryAnimation) =>
        const OnboardingGuideScreen(),
    transitionBuilder: (context, animation, secondaryAnimation, child) {
      final curved = CurvedAnimation(parent: animation, curve: Curves.easeOut);
      return FadeTransition(
        opacity: curved,
        child: SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0, 0.04),
            end: Offset.zero,
          ).animate(curved),
          child: child,
        ),
      );
    },
  );
}

/// 全屏新手引导：一页一枚大图标 + 标题 + 2–3 行说明，可以左右滑，也可以按
/// 「下一步」；最后一页的主按钮变成「开始使用」。
class OnboardingGuideScreen extends StatefulWidget {
  const OnboardingGuideScreen({super.key});

  @override
  State<OnboardingGuideScreen> createState() => _OnboardingGuideScreenState();
}

class _OnboardingGuideScreenState extends State<OnboardingGuideScreen> {
  final PageController _controller = PageController();
  int _page = 0;
  bool _closing = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _next() {
    final pages = onboardingPages();
    if (_page >= pages.length - 1) {
      _finish();
      return;
    }
    _controller.nextPage(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
    );
  }

  void _skip() => _finish();

  /// 关掉引导。落盘由 [runOnboarding] 在路由关掉之后统一做。
  ///
  /// 用 [Navigator.pop] 而不是 `maybePop`：这一页外面有 [PopScope]（系统返回键
  /// 要当作「跳过」处理），`maybePop` 会被它拦下来、由 `canPop: false` 判定为
  /// 不弹，于是按钮点了没反应。`pop` 是主动出栈，不经过那道判断。
  void _finish() {
    if (_closing) return;
    _closing = true;
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final pages = onboardingPages();
    final tablet = AppLayout.of(context).isTablet;
    final titleSize = tablet ? 24.0 : 22.0;
    final lastPage = _page == pages.length - 1;

    return PopScope(
      // 引导是一整页，没有「返回上一页」的语义；按系统返回键等于跳过，
      // 但同样要算「看过了」，否则下次冷启动又被挡一次。
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _finish();
      },
      child: Material(
        color: AppColors.page,
        child: SafeArea(
          child: Center(
            child: ConstrainedBox(
              // 平板上不把一行拉到 1000 多 dp：正文读起来会累。
              constraints: const BoxConstraints(maxWidth: 560),
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 8, 8, 0),
                    child: Row(
                      children: [
                        Text(
                          tr('第 {n} 页，共 {total} 页', args: {
                            'n': '${_page + 1}',
                            'total': '${pages.length}',
                          }),
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: AppColors.inkTertiary,
                          ),
                        ),
                        const Spacer(),
                        TextButton(
                          key: const ValueKey('guide_skip'),
                          onPressed: _skip,
                          style: TextButton.styleFrom(
                            foregroundColor: AppColors.inkSecondary,
                            minimumSize: const Size(0, 44),
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                          ),
                          child: Text(tr('跳过')),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: PageView.builder(
                      key: const ValueKey('guide_pages'),
                      controller: _controller,
                      itemCount: pages.length,
                      onPageChanged: (index) => setState(() => _page = index),
                      itemBuilder: (context, index) => _GuidePageBody(
                        page: pages[index],
                        titleSize: titleSize,
                      ),
                    ),
                  ),
                  _Dots(count: pages.length, index: _page),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      20,
                      AppGap.gapLg,
                      20,
                      AppGap.gapLg,
                    ),
                    child: SizedBox(
                      height: 48,
                      width: double.infinity,
                      child: FilledButton(
                        key: const ValueKey('guide_next'),
                        onPressed: _next,
                        style: FilledButton.styleFrom(
                          backgroundColor: AppColors.ink,
                          foregroundColor: AppColors.onInk,
                          shape: RoundedRectangleBorder(
                            borderRadius: AppRadius.control,
                          ),
                          textStyle: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        child: Text(lastPage ? tr('开始使用') : tr('下一步')),
                      ),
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
}

/// 一页的内容：大图标、标题、2–3 行说明。
///
/// 整块放在 [SingleChildScrollView] 里：小屏幕（或系统字体调大）时文字可以滚，
/// 不会溢出；大屏上内容仍然居中偏上，跟卡片式布局一致。
class _GuidePageBody extends StatelessWidget {
  const _GuidePageBody({required this.page, required this.titleSize});

  final OnboardingGuidePage page;
  final double titleSize;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, AppGap.gapLg, 20, AppGap.gapLg),
        child: ConstrainedBox(
          // 内容本来就短：大屏上垂直居中，小屏（或字体放大）时超出高度就滚动。
          constraints: BoxConstraints(
            minHeight: constraints.maxHeight.isFinite
                ? (constraints.maxHeight - AppGap.gapLg * 2)
                : 0,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              // 大图标放在一块卡片底上：圆角跟全应用其它卡片同一个 AppRadius.card。
              Container(
                width: 112,
                height: 112,
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: AppRadius.card,
                ),
                alignment: Alignment.center,
                child: AppIcon(page.icon, size: 56, color: AppColors.ink),
              ),
              const SizedBox(height: AppGap.gapLg),
              Text(
                page.title,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: titleSize,
                  fontWeight: FontWeight.w700,
                  height: 1.3,
                  letterSpacing: -0.2,
                  color: AppColors.ink,
                ),
              ),
              const SizedBox(height: AppGap.gapLg),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final line in page.lines)
                    Padding(
                      padding: const EdgeInsets.only(bottom: AppGap.gapMd),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // 小圆点：说明是并列的几条操作，不是一段话。
                          Container(
                            width: 5,
                            height: 5,
                            margin: const EdgeInsets.only(top: 8),
                            decoration: BoxDecoration(
                              color: AppColors.inkTertiary,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: AppGap.gapMd),
                          Expanded(
                            child: Text(
                              line,
                              style: TextStyle(
                                fontSize: 14,
                                height: 1.55,
                                color: AppColors.inkSecondary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  // 最后一页的权限面板：说明下面就是「现在就能做的事」。
                  if (page.extra != null) ...[
                    const SizedBox(height: AppGap.gapSm),
                    page.extra!(context),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 底部指示点：当前页是一枚短横条，其余是圆点。
class _Dots extends StatelessWidget {
  const _Dots({required this.count, required this.index});

  final int count;
  final int index;

  @override
  Widget build(BuildContext context) {
    return Row(
      key: const ValueKey('guide_dots'),
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        for (var i = 0; i < count; i++)
          AnimatedContainer(
            key: ValueKey('guide_dot_$i'),
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOut,
            margin: const EdgeInsets.symmetric(horizontal: 3),
            width: i == index ? 20 : 8,
            height: 8,
            decoration: BoxDecoration(
              color: i == index ? AppColors.ink : AppColors.surfaceBorder,
              borderRadius: BorderRadius.circular(4),
            ),
          ),
      ],
    );
  }
}
