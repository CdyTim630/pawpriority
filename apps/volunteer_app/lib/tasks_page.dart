import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:paw_core/paw_core.dart';

import 'dog_detail_page.dart';
import 'emergency_center.dart';
import 'home_page.dart';
import 'ios.dart';
import 'question_card.dart';

typedef _Today = ({MyAssignments mine, FollowUp? question});

/// 我每一輪帶哪隻狗，只有已發布的班表。有題目要問我時，放在最上面。
class TasksPage extends StatelessWidget {
  const TasksPage({super.key, required this.api, required this.user, required this.report, required this.changed, this.top, this.leading});
  final PawApi api;
  final PawUser user;
  final OpenReport report;
  final Listenable changed;
  final Widget? top;
  final Widget? leading;

  @override
  Widget build(BuildContext context) => _page(context, EmergencyScope.read(context));

  Future<_Today> _load(EmergencyCenter center) async {
    final question = api.question(user.id).then<FollowUp?>((q) => q, onError: (_) => null); // 讀不到題目，任務照樣要看得到
    final mine = await api.myAssignments(user.id);
    center.assignments = mine; // 急件選狗時，今天帶的排最前面
    return (mine: mine, question: await question);
  }

  Widget _page(BuildContext context, EmergencyCenter center) => TabPage(
    title: '${user.name}的任務',
    leading: leading,
    top: top,
    every: pollEvery,
    trigger: changed,
    load: () => _load(center),
    onUpdate: (before, after) {
      if (before.mine.scheduleId != after.mine.scheduleId) showToast(Navigator.of(context), '班表更新了，請看新的任務');
    },
    slivers: (context, data, refresh) => [
      SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        sliver: SliverList.list(
          children: [
            if (data.question case final q?)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: HomeQuestion(q, key: ValueKey(q.id), api: api, user: user, refresh: refresh),
              ),
            ..._tasks(data.mine),
          ],
        ),
      ),
    ],
  );

  List<Widget> _tasks(MyAssignments data) {
    if (data.scheduleId == null || data.rounds.isEmpty) {
      return [
        const Center(child: DogHero(ids: [6], size: 200)),
        const SizedBox(height: 20),
        Text(
          data.scheduleId == null ? '班表還沒發布' : '這幾天沒有你的輪次',
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
        ),
      ];
    }
    return [
      for (final day in {for (final r in data.rounds) r.time.date}) ...[
        Padding(
          padding: const EdgeInsets.only(top: 8, bottom: 12),
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(dayLabel(day, data.now), style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
              if (data.shifts.where((s) => s.date == day).firstOrNull case final s?)
                Text(s.absent ? '你說這天不來' : '你的時段 ${s.hours}', style: const TextStyle(fontSize: 16, color: PawColors.muted)),
            ],
          ),
        ),
        for (final r in data.rounds.where((r) => r.time.date == day))
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: switch (r.task) {
              final task? when r.present => _TaskCard(r.time, task, api: api, user: user, report: report),
              _ => _EmptyRound(r),
            },
          ),
      ],
    ];
  }
}

class _TaskCard extends StatelessWidget {
  const _TaskCard(this.time, this.task, {required this.api, required this.user, required this.report});
  final PawApi api;
  final PawUser user;
  final RoundTime time;
  final WalkTask task;
  final OpenReport report;

  @override
  Widget build(BuildContext context) {
    final dog = task.animal;
    return Material(
      color: Colors.white,
      borderRadius: pawRadius,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => Navigator.of(context).push(pushed(DogDetailPage(dog, api: api, user: user, report: report))),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              color: PawColors.tileFor(dog.id),
              padding: const EdgeInsets.only(left: 16, right: 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 18),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('第 ${time.seq} 輪　${time.hours}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                          const SizedBox(height: 8),
                          DogName(dog, size: 32),
                          const SizedBox(height: 4),
                          Text('${dog.cage} 籠', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                        ],
                      ),
                    ),
                  ),
                  DogAvatar(id: dog.id, size: 124),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _StatusBar(task),
                  for (final n in task.notes) CareLine(noteIcon(n.kind), n.text),
                  if (dog.note != null) CareLine(CupertinoIcons.info_circle, dog.note!),
                  const SizedBox(height: 16),
                  ReportButtons(dog, onSpeak: () => report(context, dog), onPhoto: () => report(context, dog, photo: true)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StatusBar extends StatelessWidget {
  const _StatusBar(this.task);
  final WalkTask task;

  @override
  Widget build(BuildContext context) {
    final (icon, color, ink) = switch (task.status) {
      OutStatus.ready => (CupertinoIcons.checkmark_circle_fill, PawColors.mint, PawColors.ink),
      OutStatus.waitCorridor => (CupertinoIcons.hourglass, PawColors.lemon, PawColors.ink),
      OutStatus.hold => (CupertinoIcons.hand_raised_fill, PawColors.lemon, PawColors.ink),
      OutStatus.healthHold => (CupertinoIcons.hand_raised_fill, PawColors.dangerTint, PawColors.danger),
    };
    return NoticeBar(icon: icon, text: task.statusText, color: color, textColor: ink);
  }
}

class CareLine extends StatelessWidget {
  const CareLine(this.icon, this.text, {super.key});
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 14, 4, 0),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 24, color: PawColors.primary),
        const SizedBox(width: 12),
        Expanded(child: Text(text, style: const TextStyle(fontSize: 18, height: 1.3))),
      ],
    ),
  );
}

class _EmptyRound extends StatelessWidget {
  const _EmptyRound(this.round);
  final MyRound round;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(20),
    decoration: const BoxDecoration(color: Colors.white, borderRadius: pawRadius),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '第 ${round.time.seq} 輪　${round.time.hours}',
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: PawColors.muted),
        ),
        const SizedBox(height: 6),
        Text(round.present ? '這一輪沒有排到你' : '這一輪不在你的時段裡', style: const TextStyle(fontSize: 18)),
      ],
    ),
  );
}

IconData noteIcon(NoteKind k) => switch (k) {
  NoteKind.together => CupertinoIcons.person_2_fill,
  NoteKind.avoid => CupertinoIcons.nosign,
  NoteKind.handler => CupertinoIcons.star_circle_fill,
};
