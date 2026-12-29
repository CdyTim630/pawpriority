import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:paw_core/paw_core.dart';

import 'emergency_page.dart';
import 'home_page.dart';
import 'ios.dart';
import 'record_page.dart';

/// 放風單上的勾：帶出門 → 回籠了 → 確認放風單。按錯可以退一步，送出後就不能退。還不能出門時不顯示，原因在上面的狀態列。
class WalkButton extends StatefulWidget {
  const WalkButton({super.key, required this.api, required this.user, required this.roundId, required this.task, required this.changed});
  final PawApi api;
  final PawUser user;
  final int roundId;
  final WalkTask task;
  final ChangeSignal changed;

  @override
  State<WalkButton> createState() => _WalkButtonState();
}

class _WalkButtonState extends State<WalkButton> {
  bool _busy = false;

  Future<void> _set(WalkState to) async {
    final navigator = Navigator.of(context);
    setState(() => _busy = true);
    try {
      await widget.api.setWalk(widget.user.id, widget.roundId, widget.task.animal.id, to);
    } on ApiException catch (e) {
      showToast(navigator, e.status == null ? '還沒記到，現在連不上。連上後再按一次' : e.message);
    }
    widget.changed.notify(); // 被擋下來時也更新，畫面可能是舊的
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _record() async {
    final page = RecordPage(
      api: widget.api,
      user: widget.user,
      voice: VoiceScope.of(context),
      roundId: widget.roundId,
      dogId: widget.task.animal.id,
    );
    await Navigator.of(context).push(raised(page));
    if (mounted) widget.changed.notify();
  }

  @override
  Widget build(BuildContext context) {
    final task = widget.task, name = task.animal.name;
    final (label, icon, next) = switch (task.walk) {
      WalkState.waiting => ('帶$name出門', CupertinoIcons.arrow_right_circle_fill, WalkState.out),
      WalkState.out => ('$name回籠了', CupertinoIcons.house_fill, WalkState.back),
      WalkState.back => (null, null, null),
    };
    if (task.walk == WalkState.waiting && task.status != OutStatus.ready) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (label != null) ...[
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: _busy ? null : () => _set(next!),
            icon: Icon(icon, size: 24),
            label: Text(label, style: const TextStyle(fontSize: 19)),
          ),
        ],
        if (task.walk == WalkState.back)
          if (task.sheet == SheetState.confirmed)
            CupertinoButton(
              minimumSize: const Size(48, 48),
              onPressed: _record,
              child: const Row(
                mainAxisAlignment: MainAxisAlignment.center,
                spacing: 8,
                children: [
                  Icon(CupertinoIcons.checkmark_circle_fill, size: 22),
                  Flexible(child: Text('放風單已送出', style: TextStyle(fontSize: 17))),
                ],
              ),
            )
          else ...[
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: _record,
              icon: const Icon(CupertinoIcons.doc_text_fill, size: 24),
              label: Text(switch (task.sheet) {
                SheetState.draft => '確認$name的放風單',
                SheetState.filling => 'AI 正在填放風單',
                _ => '填$name的放風單',
              }, style: const TextStyle(fontSize: 19)),
            ),
          ],
        if (task.walk == WalkState.out || (task.walk == WalkState.back && task.sheet != SheetState.confirmed))
          CupertinoButton(
            minimumSize: const Size(48, 48),
            onPressed: _busy ? null : () => _set(task.walk == WalkState.out ? WalkState.waiting : WalkState.out),
            child: Text(task.walk == WalkState.out ? '按錯了，還沒出門' : '按錯了，還在外面', style: const TextStyle(fontSize: 17)),
          ),
      ],
    );
  }
}
