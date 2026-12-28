import 'package:flutter/material.dart';

import 'theme.dart';

/// 有圖示的提示列。預設黃色；紅色只給傷病和急件。
class NoticeBar extends StatelessWidget {
  const NoticeBar({
    super.key,
    required this.icon,
    required this.text,
    this.color = PawColors.lemon,
    this.textColor = PawColors.ink,
    this.action,
  });
  final IconData icon;
  final String text;
  final Color color;
  final Color textColor;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
    decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(18)),
    child: Row(
      children: [
        Icon(icon, color: textColor, size: 24),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            text,
            style: TextStyle(fontSize: 17, height: 1.35, fontWeight: FontWeight.w700, color: textColor),
          ),
        ),
        if (action != null) ...[const SizedBox(width: 12), action!],
      ],
    ),
  );
}
