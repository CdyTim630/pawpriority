import 'package:flutter/material.dart';
import 'package:paw_core/paw_core.dart';

import 'case_parts.dart';
import 'section.dart';

/// 分級表。只能看，不能在這裡改。
class TriagePage extends StatelessWidget {
  const TriagePage({super.key, required this.api, required this.user});
  final PawApi api;
  final PawUser user;

  @override
  Widget build(BuildContext context) => Loader(
    load: () => api.triage(user.id),
    builder: (_, t) => LayoutBuilder(
      builder: (_, box) => ListView(
        padding: EdgeInsets.all(box.maxWidth >= 720 ? 28 : 16),
        children: [
          const Text('分級表', style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          const Text('案件的級別是程式查這張表，不是 AI 決定', style: TextStyle(fontSize: 16, color: PawColors.muted)),
          const SizedBox(height: 16),
          if (!t.approved) const NoticeBar(icon: Icons.edit_note_rounded, text: '草案，未經獸醫核定'),
          for (final l in t.levels)
            Padding(
              padding: const EdgeInsets.only(top: 14),
              child: Section(
                title: '${l.level.label}級',
                hint: l.minutes == 0 ? '馬上看' : '${l.minutes} 分鐘內看',
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    LevelBadge(l.level),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final s in t.symptoms)
                            if (s.level == l.level)
                              PawChip(s.infectious ? '${s.label}（疑似傳染）' : s.label, color: PawColors.canvas, textColor: PawColors.ink),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 24),
          const VetDisclaimer(),
        ],
      ),
    ),
  );
}
