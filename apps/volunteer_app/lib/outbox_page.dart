import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:paw_core/paw_core.dart';

import 'emergency_center.dart';
import 'ios.dart';
import 'report_outbox.dart';
import 'report_page.dart';
import 'voice.dart';

/// 首頁上方：還有幾則沒送出、補送後的結果。沒有的時候不佔位置。
class OutboxBar extends StatelessWidget {
  const OutboxBar({super.key, required this.user, required this.voice});
  final PawUser user;
  final VoiceRecorder Function() voice;

  @override
  Widget build(BuildContext context) {
    final all = OutboxScope.watch(context).of(user.id);
    if (all.isEmpty) return const SizedBox.shrink();
    final waiting = all.where((r) => r.waiting).length;
    final problems = all.where((r) => r.problem != null).length;
    final urgent = all.any((r) => r.result?.emergency ?? false);
    final asks = all.any((r) => r.result?.question != null);
    final (icon, text, color, ink) = urgent
        ? (CupertinoIcons.staroflife_fill, '補送的回報是急件！已通知帶班者。', PawColors.dangerTint, PawColors.danger)
        : problems > 0
        ? (CupertinoIcons.exclamationmark_circle, '$problems 則回報送不出去，請看原因', PawColors.lemon, PawColors.ink)
        : waiting > 0
        ? (CupertinoIcons.cloud_upload, '$waiting 則回報尚未送出，連上後自動補送', PawColors.lemon, PawColors.ink)
        : (CupertinoIcons.checkmark_circle_fill, asks ? '回報已補送，還有一題想問你' : '回報已補送', PawColors.mint, PawColors.ink);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: NoticeBar(
        icon: icon,
        text: text,
        color: color,
        textColor: ink,
        action: TextButton(
          style: TextButton.styleFrom(minimumSize: const Size(48, 48), foregroundColor: ink),
          onPressed: () => Navigator.of(context).push(pushed(OutboxPage(user: user, voice: voice))),
          child: const Text('查看', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
        ),
      ),
    );
  }
}

/// 存在手機裡的每一則回報。
class OutboxPage extends StatelessWidget {
  const OutboxPage({super.key, required this.user, required this.voice});
  final PawUser user;
  final VoiceRecorder Function() voice;

  @override
  Widget build(BuildContext context) {
    final outbox = OutboxScope.watch(context);
    final all = outbox.of(user.id);
    return Scaffold(
      appBar: pageBar(context, '補送的回報'),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          children: [
            if (all.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 48),
                child: Text(
                  '都處理完了',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
                ),
              ),
            for (final r in all)
              Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: SavedReportCard(r, onRemove: () => outbox.remove(r), onOpen: () => _open(context, outbox, r)),
              ),
          ],
        ),
      ),
    );
  }

  void _open(BuildContext context, ReportOutbox outbox, SavedReport r) {
    Navigator.of(context)
        .push(raised(ReportPage(api: outbox.api, user: user, voice: voice, emergencyId: r.emergencyId, sentId: r.reportId)));
    outbox.remove(r).ignore(); // 看過就不用再提醒
  }
}

class SavedReportCard extends StatelessWidget {
  const SavedReportCard(this.report, {super.key, required this.onRemove, this.onOpen});
  final SavedReport report;
  final VoidCallback onRemove;
  final VoidCallback? onOpen;

  @override
  Widget build(BuildContext context) {
    final r = report;
    final (state, color) = r.delivered
        ? ('已補送', PawColors.mint)
        : r.problem != null
        ? ('送不出去', PawColors.lemon)
        : r.sending
        ? ('正在補送…', PawColors.blue)
        : ('尚未送出', PawColors.lemon);
    final dog = EmergencyScope.read(context).places.dogs.where((d) => d.id == r.dogId).firstOrNull;
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: const BoxDecoration(color: Colors.white, borderRadius: pawRadius),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(12)),
                child: Text(state, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
              ),
              if (dog != null) Text(dog.name, style: const TextStyle(fontSize: 16, color: PawColors.muted)),
            ],
          ),
          if (r.text.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(r.text, style: const TextStyle(fontSize: 19, height: 1.4, fontWeight: FontWeight.w700)),
            ),
          if (r.seconds != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Row(
                children: [
                  const Icon(CupertinoIcons.waveform, color: PawColors.primary),
                  const SizedBox(width: 8),
                  Text('錄音 ${r.seconds} 秒', style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700)),
                ],
              ),
            ),
          if (r.problem != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(r.problem!, style: const TextStyle(fontSize: 16, color: PawColors.muted)),
            ),
          const SizedBox(height: 6),
          if (r.delivered)
            FilledButton.tonal(
              onPressed: onOpen,
              child: const Text('看結果', style: TextStyle(fontSize: 18)),
            )
          else
            TextButton(
              style: TextButton.styleFrom(minimumSize: const Size(48, 48), padding: EdgeInsets.zero),
              // 正在送的時候後端可能已經收到，不能假裝刪得掉
              onPressed: r.sending ? null : onRemove,
              child: const Text('刪除，不要送', style: TextStyle(fontSize: 16)),
            ),
        ],
      ),
    );
  }
}
