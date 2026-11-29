/// 子页页头：大标题 + accent 短横（设置子页/详情/分类等共用）。
/// 无返回钮（WP 式：返回一律走系统手势/返回键）。
library;

import 'package:flutter/material.dart';

import '../../app/theme/design_tokens.dart';

class SubHeader extends StatelessWidget {
  const SubHeader({required this.title, super.key});

  final String title;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Text(
              title,
              style: TextStyle(
                fontSize: IaType.page,
                fontWeight: IaType.light,
                letterSpacing: IaType.titleTracking,
                color: IaColors.textHi,
              ),
            ),
          ],
        ),
        const SizedBox(height: IaSpacing.s),
        Container(
          width: 26,
          height: 2,
          color: Theme.of(context).extension<IaPalette>()!.accent,
        ),
      ],
    );
  }
}
