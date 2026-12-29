import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:paw_core/paw_core.dart';

/// 級別：顏色一定配文字，不能只靠顏色分辨。
class LevelBadge extends StatelessWidget {
  const LevelBadge(this.level, {super.key, this.size = 44});
  final CaseLevel level;
  final double size;

  static (Color, Color) colors(CaseLevel level) => switch (level) {
    CaseLevel.red => (PawColors.danger, Colors.white),
    CaseLevel.orange => (const Color(0xFFB84A00), Colors.white),
    CaseLevel.yellow => (PawColors.lemon, PawColors.ink),
    CaseLevel.green => (PawColors.mint, PawColors.ink),
  };

  @override
  Widget build(BuildContext context) {
    final (color, ink) = colors(level);
    return Semantics(
      label: '${level.label}級',
      excludeSemantics: true,
      child: Container(
        width: size,
        height: size,
        padding: EdgeInsets.all(size * .2),
        decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(size * .3)),
        child: FittedBox(
          child: Text(
            level.label,
            style: TextStyle(fontWeight: FontWeight.w800, color: ink),
          ),
        ),
      ),
    );
  }
}

/// 狀況的小標籤。
class CaseChips extends StatelessWidget {
  const CaseChips(this.c, {super.key});
  final CareCase c;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 8,
    runSpacing: 6,
    children: [
      if (c.alertedAt case final at?)
        PawChip('志工 $at 按急件', color: PawColors.canvas, textColor: PawColors.danger, icon: CupertinoIcons.exclamationmark_octagon_fill),
      PawChip(
        c.urgency,
        color: c.overdue ? PawColors.dangerTint : LevelBadge.colors(c.level).$1.withValues(alpha: .16),
        textColor: c.overdue ? PawColors.danger : PawColors.ink,
        icon: c.overdue
            ? CupertinoIcons.alarm_fill
            : c.seeWithin == null
            ? CupertinoIcons.calendar
            : CupertinoIcons.clock,
      ),
      if (c.status != CaseStatus.waiting) PawChip(c.status.label),
      if (c.infectious) const PawChip('疑似傳染', color: PawColors.lilac, textColor: PawColors.ink, icon: CupertinoIcons.bandage_fill),
      for (final s in c.symptoms) PawChip(s, color: PawColors.canvas, textColor: PawColors.ink),
      if (c.woundPhotos > 0)
        PawChip('傷口照片 ${c.woundPhotos}', color: PawColors.canvas, textColor: PawColors.ink, icon: CupertinoIcons.camera_fill),
    ],
  );
}
