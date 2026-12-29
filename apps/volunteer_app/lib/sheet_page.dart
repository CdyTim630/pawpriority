import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:paw_core/paw_core.dart';

import 'dog_detail_page.dart';
import 'home_page.dart';
import 'ios.dart';
import 'walk_button.dart';

/// 今天的放風單：像貼在牆上的那張紙，每一輪誰帶哪隻、出門了沒、回籠了沒，大家看到的都一樣。
class SheetPage extends StatelessWidget {
  const SheetPage({super.key, required this.api, required this.user, required this.report, required this.changed, this.top, this.leading});
  final PawApi api;
  final PawUser user;
  final OpenReport report;
  final ChangeSignal changed;
  final Widget? top;
  final Widget? leading;

  @override
  Widget build(BuildContext context) => TabPage<WalkSheet>(
    title: '放風單',
    leading: leading,
    top: top,
    every: pollEvery,
    trigger: changed,
    load: () => api.walkSheet(user.id),
    slivers: (context, sheet, refresh) => [
      SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        sliver: SliverList.list(
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 8, bottom: 12),
              child: Text(
                dayLabel(sheet.now.substring(0, 10), sheet.now),
                style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
              ),
            ),
            if (sheet.scheduleId == null)
              const _Plain('班表還沒發布')
            else ...[
              _Progress(sheet),
              for (final r in sheet.rounds) ..._round(context, r),
            ],
            if (sheet.paused.isNotEmpty) ...[
              const _Heading('今天先不要帶', '等獸醫看過'),
              _Card(
                children: [for (final a in sheet.paused) _DogLine(a, onTap: () => _open(context, a), tail: const PawChip.paused())],
              ),
              const Padding(padding: EdgeInsets.fromLTRB(4, 14, 4, 0), child: VetDisclaimer()),
            ],
          ],
        ),
      ),
    ],
  );

  void _open(BuildContext context, Animal a) => Navigator.of(context).push(pushed(DogDetailPage(a, api: api, user: user, report: report)));

  List<Widget> _round(BuildContext context, SheetRound r) => [
    _Heading('第 ${r.time.seq} 輪', r.time.hours),
    if (r.rows.isEmpty)
      const _Plain('這一輪沒有狗要出門')
    else
      _Card(
        children: [
          for (final x in r.rows)
            Container(
              color: x.mine ? PawColors.tint : null,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _DogLine(
                    x.task.animal,
                    who: x.mine ? '你帶' : '${x.userName}帶',
                    onTap: () => _open(context, x.task.animal),
                    tail: _Ticks(x.task),
                  ),
                  if (x.mine)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                      child: WalkButton(api: api, user: user, roundId: r.id, task: x.task, changed: changed),
                    ),
                ],
              ),
            ),
        ],
      ),
  ];
}

/// 今天帶到哪了。
class _Progress extends StatelessWidget {
  const _Progress(this.sheet);
  final WalkSheet sheet;

  @override
  Widget build(BuildContext context) {
    final parts = [
      (sheet.count(WalkState.back), '已回籠', const Color(0xFF3E9B57)),
      (sheet.count(WalkState.out), '出門中', PawColors.bright),
      (sheet.count(WalkState.waiting), '還沒出門', const Color(0xFFC9D6E3)),
    ];
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: const BoxDecoration(color: Colors.white, borderRadius: pawRadius),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 14,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(99),
            child: Row(
              children: [
                for (final (n, _, color) in parts)
                  if (n > 0)
                    Expanded(
                      flex: n,
                      child: Container(height: 12, color: color),
                    ),
              ],
            ),
          ),
          Wrap(
            spacing: 18,
            runSpacing: 6,
            children: [
              for (final (n, label, color) in parts)
                Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 6,
                  children: [
                    Icon(CupertinoIcons.circle_fill, size: 12, color: color),
                    Text('$label $n', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                  ],
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 紙本上的兩格勾：出門、回籠。不能出門時改寫原因。
class _Ticks extends StatelessWidget {
  const _Ticks(this.task);
  final WalkTask task;

  @override
  Widget build(BuildContext context) {
    if (task.walk == WalkState.waiting && task.status != OutStatus.ready) {
      return task.status == OutStatus.healthHold
          ? const PawChip.paused()
          : PawChip(task.status == OutStatus.waitCorridor ? '等走道' : '先等等', color: PawColors.lemon, textColor: PawColors.ink);
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 14,
      children: [_tick('出門', task.walk != WalkState.waiting), _tick('回籠', task.walk == WalkState.back)],
    );
  }

  static Widget _tick(String label, bool on) => Semantics(
    label: on ? '已$label' : '還沒$label',
    excludeSemantics: true,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          on ? CupertinoIcons.checkmark_circle_fill : CupertinoIcons.circle,
          size: 26,
          color: on ? PawColors.primary : const Color(0xFF9FB0C2),
        ),
        Text(label, style: const TextStyle(fontSize: 13, color: PawColors.muted)),
      ],
    ),
  );
}

class _DogLine extends StatelessWidget {
  const _DogLine(this.dog, {this.who, required this.tail, required this.onTap});
  final Animal dog;
  final String? who;
  final Widget tail;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final name = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DogName(dog, size: 19),
        Text([?who, '${dog.cage} 籠'].join('・'), style: const TextStyle(fontSize: 16, color: PawColors.muted)),
      ],
    );
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 16, 12),
        child: Row(
          spacing: 12,
          children: [
            DogAvatar(id: dog.id, size: 52),
            // 字放大時勾勾放到下面，名字才不會被擠掉
            Expanded(
              child: MediaQuery.textScalerOf(context).scale(1) > 1.2
                  ? Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 8, children: [name, tail])
                  : Row(
                      spacing: 8,
                      children: [
                        Expanded(child: name),
                        tail,
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Heading extends StatelessWidget {
  const _Heading(this.title, this.detail);
  final String title;
  final String detail;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 24, 4, 10),
    child: Wrap(
      spacing: 10,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(title, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
        Text(detail, style: const TextStyle(fontSize: 16, color: PawColors.muted)),
      ],
    ),
  );
}

class _Card extends StatelessWidget {
  const _Card({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.white,
    borderRadius: pawRadius,
    clipBehavior: Clip.antiAlias,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, c) in children.indexed) ...[
          if (i > 0) const Divider(height: 1, thickness: .5, indent: 78, color: Color(0xFFD5DEEA)),
          c,
        ],
      ],
    ),
  );
}

class _Plain extends StatelessWidget {
  const _Plain(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(20),
    decoration: const BoxDecoration(color: Colors.white, borderRadius: pawRadius),
    child: Text(text, style: const TextStyle(fontSize: 18)),
  );
}
