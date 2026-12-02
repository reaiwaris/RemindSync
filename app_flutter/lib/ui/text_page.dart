import 'package:flutter/material.dart';

import 'theme.dart';

/// 纯文字页面：使用手册、隐私说明。
///
/// 内容是长文，塞在设置页的折叠框里读起来很难受——要滚两层、展开还会顶掉
/// 上下文。这里给它们各自一个页面：顶部一条返回栏，下面就是一篇文章。
class TextPage extends StatelessWidget {
  const TextPage({
    super.key,
    required this.title,
    required this.body,
    this.lead,
  });

  final String title;
  final String body;

  /// 正文前面单独一段。
  ///
  /// 隐私页用它放「数据存在哪儿」：这是整页最该先看到的一句，和后面那份
  /// 长文档分开排版，不用去文档里找。
  final String? lead;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.canvas,
      body: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 10, 20, 6),
              child: Row(
                children: [
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => Navigator.of(context).maybePop(),
                    child: Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: AppColors.surface,
                        borderRadius: AppRadius.control,
                      ),
                      child: Icon(Icons.arrow_back_ios_new_rounded,
                          size: 17, color: AppColors.ink),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Text(title, style: AppText.pageTitle),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
                children: [
                  if (lead != null) ...[
                    Text(
                      lead!,
                      style: TextStyle(
                        fontSize: 14,
                        height: 1.75,
                        fontWeight: FontWeight.w600,
                        color: AppColors.ink,
                      ),
                    ),
                    const SizedBox(height: AppGap.gapLg),
                  ],
                  Text(
                    body,
                    style: TextStyle(
                      fontSize: 14,
                      height: 1.75,
                      color: AppColors.inkSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
