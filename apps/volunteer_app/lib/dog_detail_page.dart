import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:paw_core/paw_core.dart';

import 'home_page.dart';
import 'tasks_page.dart';

class DogDetailPage extends StatefulWidget {
  const DogDetailPage(this.animal, {super.key, required this.api, required this.user, required this.report});
  final Animal animal;
  final PawApi api;
  final PawUser user;
  final OpenReport report;

  @override
  State<DogDetailPage> createState() => _DogDetailPageState();
}

class _DogDetailPageState extends State<DogDetailPage> {
  DogCare? _care;
  bool _failed = false;

  Animal get a => widget.animal;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final care = await widget.api.care(widget.user.id, a.id);
      if (!mounted) return;
      setState(() {
        _care = care;
        _failed = false;
      });
    } on ApiException {
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _report() async {
    await widget.report(context, a);
    if (mounted) await _load(); // 剛說的話可能多了一條規則
  }

  @override
  Widget build(BuildContext context) {
    final paused = _care == null ? (a.paused ? '等獸醫看過' : null) : _care!.paused;
    return Scaffold(
      backgroundColor: PawColors.tileFor(a.id),
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: CupertinoButton(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                minimumSize: const Size(48, 48),
                onPressed: () => Navigator.of(context).pop(),
                child: const Icon(CupertinoIcons.back, size: 30, semanticLabel: '返回'),
              ),
            ),
            DogHero(ids: [a.id], size: 200),
            const SizedBox(height: 16),
            Expanded(
              child: Container(
                width: double.infinity,
                decoration: const BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.vertical(top: Radius.circular(32)),
                ),
                child: ListView(
                  padding: EdgeInsets.fromLTRB(24, 26, 24, 24 + MediaQuery.paddingOf(context).bottom),
                  children: [
                    DogName(a, size: 30),
                    const SizedBox(height: 6),
                    Text('${a.cage} 籠・${a.sexLabel}', style: const TextStyle(fontSize: 18, color: PawColors.muted)),
                    if (paused != null) ...[
                      const SizedBox(height: 18),
                      NoticeBar(
                        icon: CupertinoIcons.hand_raised_fill,
                        color: PawColors.dangerTint,
                        textColor: PawColors.danger,
                        text: '先不要帶出門\n$paused',
                      ),
                    ],
                    const SizedBox(height: 24),
                    const Text('照顧時要知道', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
                    for (final n in _care?.notes ?? const <TaskNote>[]) CareLine(noteIcon(n.kind), n.text),
                    if (a.note case final note?) CareLine(CupertinoIcons.info_circle, note),
                    if (_care != null && _care!.notes.isEmpty && a.note == null) const CareLine(CupertinoIcons.info_circle, '還沒有特別的規則'),
                    if (_failed)
                      const Padding(
                        padding: EdgeInsets.only(top: 14),
                        child: NoticeBar(icon: CupertinoIcons.wifi_slash, text: '現在讀不到完整規則，出門前請先問帶班者'),
                      ),
                    const SizedBox(height: 26),
                    ReportButton(a, onPressed: _report),
                    if (paused != null) ...[const SizedBox(height: 22), const VetDisclaimer()],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 從某一隻狗開始回報；說「牠」時就知道是誰。
class ReportButton extends StatelessWidget {
  const ReportButton(this.dog, {super.key, required this.onPressed});
  final Animal dog;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => FilledButton.icon(
    style: FilledButton.styleFrom(backgroundColor: PawColors.tint, foregroundColor: PawColors.primary),
    onPressed: onPressed,
    icon: const Icon(CupertinoIcons.mic_fill, size: 24),
    label: Text('回報${dog.name}', style: const TextStyle(fontSize: 18)),
  );
}
