import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:paw_core/paw_core.dart';

import 'emergency_center.dart';
import 'emergency_page.dart';
import 'outbox_page.dart';
import 'report_outbox.dart';

/// 沒連上：告訴志工已經存在手機裡，會自動補送。
class KeptReport extends StatelessWidget {
  const KeptReport(this.report, {super.key, required this.again, required this.askDanger, required this.onAgain, required this.onOpen});
  final SavedReport report;
  final String again;

  /// 沒有 AI 幫忙判斷，直接問有沒有危險。
  final bool askDanger;
  final VoidCallback onAgain;

  /// 補送成功後看結果。
  final ValueChanged<int> onOpen;

  @override
  Widget build(BuildContext context) {
    final outbox = OutboxScope.watch(context); // 補送成功時跟著更新
    final id = report.reportId;
    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            children: [
              if (id == null) ...[
                const NoticeBar(icon: CupertinoIcons.cloud_upload, text: '現在連不上，連上後會自動補送。可以先去忙。'),
                const SizedBox(height: 14),
              ],
              SavedReportCard(
                report,
                onRemove: () {
                  outbox.remove(report).ignore();
                  onAgain();
                },
                onOpen: () {
                  outbox.remove(report).ignore();
                  onOpen(id!);
                },
              ),
              if (id == null && askDanger) ...[
                const SizedBox(height: 24),
                const Text('狗現在有危險嗎？', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
                const SizedBox(height: 4),
                const Text('沒有網路時 AI 沒辦法幫你判斷', style: TextStyle(fontSize: 16, color: PawColors.muted)),
                const SizedBox(height: 12),
                FilledButton.icon(
                  style: FilledButton.styleFrom(backgroundColor: PawColors.danger),
                  onPressed: () {
                    final center = EmergencyScope.read(context)
                      ..raise()
                      ..confirm();
                    showEmergency(Navigator.of(context), center).ignore();
                  },
                  icon: const Icon(CupertinoIcons.staroflife_fill),
                  label: const Text('有危險，按急件', style: TextStyle(fontSize: 19)),
                ),
              ],
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
          child: Row(
            spacing: 12,
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: onAgain,
                  child: Text(again, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                ),
              ),
              Expanded(
                child: FilledButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('完成', style: TextStyle(fontSize: 18)),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
