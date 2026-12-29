import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:paw_core/paw_core.dart';

import 'dog_detail_page.dart';
import 'emergency_center.dart';
import 'home_page.dart';
import 'ios.dart';
import 'question_card.dart';
import 'walk_button.dart';

typedef _Today = ({MyAssignments mine, FollowUp? question});

/// 今天我每一輪帶哪隻狗，只有已發布的班表。有題目要問我時，放在最上面。之後幾天在班表頁。
class TasksPage extends StatelessWidget {
  const TasksPage({
    super.key,
    required this.api,
    required this.user,
    required this.report,
    required this.changed,
    required this.onWeek,
    this.top,
    this.leading,
  });
  final PawApi api;
  final PawUser user;
  final OpenReport report;
  final ChangeSignal changed;

  /// 去班表頁看之後幾天。
  final VoidCallback onWeek;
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
    final rounds = data.roundsOn(data.today), dogs = data.dogsOn(data.today), shift = data.shiftOn(data.today);
    final next = data.week.skip(1).where((d) => data.shiftOn(d) != null || data.dogsOn(d).isNotEmpty).firstOrNull;
    final coming = next == null ? null : _Next(data, next, onTap: onWeek);
    if (data.scheduleId == null || rounds.isEmpty) {
      return [
        const Center(child: DogHero(ids: [6], size: 200)),
        const SizedBox(height: 20),
        Text(
          data.scheduleId == null ? '班表還沒發布' : '今天沒有你的班',
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 24),
        ?coming,
      ];
    }
    final back = dogs.where((d) => d.walk == WalkState.back).length;
    final unsent = dogs.where((d) => d.walk == WalkState.back && d.sheet != SheetState.confirmed).length;
    return [
      Padding(
        padding: const EdgeInsets.only(top: 8, bottom: 12),
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(dayLabel(data.today, data.now), style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
            Text(
              [
                if (shift != null) shift.absent ? '你說這天不來' : '你的時段 ${shift.hours}',
                if (back > 0 && back < dogs.length)
                  '帶完 $back／${dogs.length} 隻'
                else if (unsent > 0)
                  '$unsent 張放風單還沒送出'
                else if (back > 0)
                  '都帶完了',
              ].join('・'),
              style: const TextStyle(fontSize: 16, color: PawColors.muted),
            ),
          ],
        ),
      ),
      for (final r in rounds)
        Padding(
          padding: const EdgeInsets.only(bottom: 16),
          child: switch (r.task) {
            final task? when r.present => _TaskCard(r, task, api: api, user: user, report: report, changed: changed),
            _ => _EmptyRound(r),
          },
        ),
      ?coming,
    ];
  }
}

/// 下一次什麼時候來，點了去班表頁。
class _Next extends StatelessWidget {
  const _Next(this.data, this.day, {required this.onTap});
  final MyAssignments data;
  final String day;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final shift = data.shiftOn(day), dogs = data.dogsOn(day);
    return Material(
      color: Colors.white,
      borderRadius: pawRadius,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Row(
            spacing: 14,
            children: [
              const Icon(CupertinoIcons.calendar, size: 28, color: PawColors.primary),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 2,
                  children: [
                    Text('下次：${dayLabel(day, data.now)}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                    Text(
                      [
                        if (shift != null) shift.absent ? '你說這天不來' : shift.hours,
                        if (dogs.isNotEmpty) '帶${dogs.map((d) => d.animal.name).join('、')}',
                      ].join('・'),
                      style: const TextStyle(fontSize: 16, color: PawColors.muted),
                    ),
                  ],
                ),
              ),
              const Icon(CupertinoIcons.chevron_forward, size: 20, color: PawColors.muted),
            ],
          ),
        ),
      ),
    );
  }
}

class _TaskCard extends StatelessWidget {
  const _TaskCard(this.round, this.task, {required this.api, required this.user, required this.report, required this.changed});
  final PawApi api;
  final PawUser user;
  final MyRound round;
  final WalkTask task;
  final OpenReport report;
  final ChangeSignal changed;

  @override
  Widget build(BuildContext context) {
    final dog = task.animal, time = round.time, back = task.walk == WalkState.back;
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
                  DogAvatar(id: dog.id, size: back ? 84 : 124), // 帶完的縮小，眼睛先看到下一隻
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _StatusBar(task),
                  if (!back) ...[
                    for (final n in task.notes) CareLine(noteIcon(n.kind), n.text),
                    if (dog.note != null) CareLine(CupertinoIcons.info_circle, dog.note!),
                  ],
                  WalkButton(api: api, user: user, roundId: round.id, task: task, changed: changed),
                  const SizedBox(height: 16),
                  ReportButtons(
                    dog,
                    onSpeak: () => report(context, dog),
                    onPhoto: (what) => report(context, dog, photo: what),
                  ),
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
      OutStatus.ready when task.walk == WalkState.out => (CupertinoIcons.paw_solid, PawColors.blue, PawColors.ink),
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
