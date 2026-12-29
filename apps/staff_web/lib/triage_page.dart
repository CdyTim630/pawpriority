import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart' show Divider;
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
        padding: pagePadding(box.maxWidth),
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Text('分級表', style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800)),
              if (!t.approved) const DraftTag('草案，未經獸醫核定'),
            ],
          ),
          const SizedBox(height: 4),
          const Text('案件的級別是程式查這張表，不是 AI 決定', style: TextStyle(fontSize: 16, color: PawColors.muted)),
          const SizedBox(height: 16),
          Container(
            decoration: cardDecoration,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 10, 18, 10),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 62 + MediaQuery.textScalerOf(context).scale(box.maxWidth >= 620 ? 128 : 92),
                        child: const Text('級別與時限', style: TextStyle(fontSize: 13, color: PawColors.muted)),
                      ),
                      const Expanded(
                        child: Text('症狀', style: TextStyle(fontSize: 13, color: PawColors.muted)),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1, color: hairline),
                for (final (i, l) in t.levels.indexed) ...[
                  if (i > 0) const Divider(height: 1, color: hairline),
                  Padding(
                    padding: const EdgeInsets.all(18),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        LevelBadge(l.level, size: 36),
                        const SizedBox(width: 14),
                        SizedBox(
                          width: MediaQuery.textScalerOf(context).scale(box.maxWidth >= 620 ? 128 : 92),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('${l.level.label}級', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                              Text(switch (l.minutes) {
                                0 => '馬上看',
                                null => '排進下次看診',
                                final m => '$m 分鐘內看',
                              }, style: const TextStyle(fontSize: 14, color: PawColors.muted)),
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            [
                              for (final s in t.symptoms)
                                if (s.level == l.level) s.infectious ? '${s.label}（疑似傳染）' : s.label,
                            ].join('、'),
                            style: const TextStyle(fontSize: 17, height: 1.6),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 24),
          const VetDisclaimer(),
        ],
      ),
    ),
  );
}
