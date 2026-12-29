import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:paw_core/paw_core.dart';

import 'section.dart';

/// replan：存好後馬上重排。
typedef ShiftEdit = ({String start, String end, bool absent, bool replan});

const _step = 15, _earliest = 7 * 60, _latest = 20 * 60;

/// 改一位志工某一天從幾點待到幾點。馬上顯示這段時間能帶哪幾輪，不用等重排才知道。
Future<ShiftEdit?> editShift(
  BuildContext context, {
  required Person who,
  required String day,
  required List<BoardRound> rounds,
  WorkShift? shift,
  Map<int, String> taken = const {},
}) => showDialog<ShiftEdit>(
  context: context,
  builder: (_) => _ShiftDialog(who: who, day: day, rounds: rounds, shift: shift, taken: taken),
);

class _ShiftDialog extends StatefulWidget {
  const _ShiftDialog({required this.who, required this.day, required this.rounds, required this.shift, required this.taken});
  final Person who;
  final String day;
  final List<BoardRound> rounds;
  final WorkShift? shift;

  /// 還沒開始、排給這位志工的輪次 id 和狗名。
  final Map<int, String> taken;

  @override
  State<_ShiftDialog> createState() => _ShiftDialogState();
}

class _ShiftDialogState extends State<_ShiftDialog> {
  late int _start = minuteOf(widget.shift?.start ?? widget.rounds.first.time.start);
  late int _end = minuteOf(widget.shift?.end ?? widget.rounds.last.time.end);
  late bool _comes = !(widget.shift?.absent ?? false);

  @override
  Widget build(BuildContext context) {
    final fits = [
      for (final r in widget.rounds)
        if (_start <= minuteOf(r.time.start) && minuteOf(r.time.end) <= _end) r,
    ];
    final result = !_comes
        ? '這天不會排給${widget.who.name}'
        : fits.isEmpty
        ? '待不到完整的一輪，不會排給${widget.who.name}'
        : '可以帶${fits.map((r) => '第 ${r.time.seq} 輪').join('、')}';
    final lost = [
      for (final r in widget.rounds)
        if (widget.taken[r.id] case final dog? when !_comes || !fits.contains(r)) '$dog（第 ${r.time.seq} 輪）',
    ];
    return AlertDialog(
      title: Text('${widget.who.name}・${widget.day}', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
      content: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 16,
          children: [
            Segmented<bool>(
              value: _comes,
              options: const {true: (null, '會來'), false: (null, '沒來')},
              onChanged: (v) => setState(() => _comes = v),
            ),
            if (_comes)
              Row(
                spacing: 12,
                children: [
                  Expanded(child: _pick('幾點到', _start, _earliest, _end - _step, (v) => _start = v)),
                  Expanded(child: _pick('待到幾點', _end, _start + _step, _latest, (v) => _end = v)),
                ],
              ),
            NoticeBar(
              icon: fits.isEmpty || !_comes ? CupertinoIcons.calendar_badge_minus : CupertinoIcons.calendar_badge_plus,
              color: fits.isEmpty || !_comes ? PawColors.lemon : PawColors.mint,
              text: result,
            ),
            if (lost.isNotEmpty)
              NoticeBar(icon: CupertinoIcons.exclamationmark_circle, color: PawColors.lemon, text: '${lost.join('、')}會沒人帶，重排後換人'),
            const Text('只存時段：狗的安排先不動。\n存好並重排：產生草稿，你發布後志工才看得到。', style: TextStyle(fontSize: 15, color: PawColors.muted)),
          ],
        ),
      ),
      actions: [
        TextButton(
          style: TextButton.styleFrom(minimumSize: const Size(64, 48), foregroundColor: PawColors.muted),
          onPressed: () => Navigator.pop(context),
          child: const Text('取消', style: TextStyle(fontSize: 16)),
        ),
        OutlinedButton(
          style: OutlinedButton.styleFrom(minimumSize: const Size(64, 48)),
          onPressed: () => _done(replan: false),
          child: const Text('只存時段', style: TextStyle(fontSize: 16)),
        ),
        FilledButton(onPressed: () => _done(replan: true), child: const Text('存好並重排')),
      ],
    );
  }

  void _done({required bool replan}) =>
      Navigator.pop(context, (start: clockOf(_start), end: clockOf(_end), absent: !_comes, replan: replan));

  Widget _pick(String label, int value, int from, int to, void Function(int) set) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 4,
    children: [
      Text(label, style: const TextStyle(fontSize: 14, color: PawColors.muted)),
      _menu(label, value, from, to, set),
    ],
  );

  Widget _menu(String label, int value, int from, int to, void Function(int) set) => DropdownButtonFormField<int>(
    key: ValueKey((label, value, from, to)),
    initialValue: value,
    isExpanded: true,
    icon: const Icon(CupertinoIcons.chevron_up_chevron_down, size: 16, color: PawColors.muted),
    borderRadius: BorderRadius.circular(12),
    decoration: InputDecoration(
    ),
    items: [
      for (final m in {for (var m = from; m <= to; m += _step) m - m % _step, value}.toList()..sort())
        DropdownMenuItem(
          value: m,
          child: Text(clockOf(m), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
        ),
    ],
    onChanged: (v) => setState(() => set(v!)),
  );
}
