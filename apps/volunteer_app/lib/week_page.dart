import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:paw_core/paw_core.dart';

import 'dog_detail_page.dart';
import 'home_page.dart';
import 'ios.dart';

/// 我未來七天的班：哪天幾點到、帶哪幾隻。還沒排的日子直接寫還沒排。
class WeekPage extends StatefulWidget {
  const WeekPage({
    super.key,
    required this.api,
    required this.user,
    required this.report,
    required this.changed,
    required this.onToday,
    this.top,
    this.leading,
  });
  final PawApi api;
  final PawUser user;
  final OpenReport report;
  final ChangeSignal changed;

  /// 今天的事在任務頁做。
  final VoidCallback onToday;
  final Widget? top;
  final Widget? leading;

  @override
  State<WeekPage> createState() => _WeekPageState();
}

class _WeekPageState extends State<WeekPage> {
  final _places = <String, GlobalKey>{};

  void _jump(String day) {
    final at = _places[day]?.currentContext;
    if (at != null) Scrollable.ensureVisible(at, duration: const Duration(milliseconds: 300), curve: Curves.easeOutCubic, alignment: .12);
  }

  @override
  Widget build(BuildContext context) => TabPage<MyAssignments>(
    title: '${widget.user.name}的班表',
    leading: widget.leading,
    top: widget.top,
    every: pollEvery,
    trigger: widget.changed,
    load: () => widget.api.myAssignments(widget.user.id),
    slivers: (context, data, refresh) => [
      SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        // 一次畫完七天，點日期才跳得過去
        sliver: SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _Strip(data, onDay: _jump),
              for (final day in data.week)
                Padding(
                  key: _places.putIfAbsent(day, GlobalKey.new),
                  padding: const EdgeInsets.only(top: 12),
                  child: _Day(
                    data,
                    day,
                    onDog: (a) =>
                        Navigator.of(context).push(pushed(DogDetailPage(a, api: widget.api, user: widget.user, report: widget.report))),
                    onToday: widget.onToday,
                  ),
                ),
            ],
          ),
        ),
      ),
    ],
  );
}

bool _comes(MyAssignments data, String day) => !(data.shiftOn(day)?.absent ?? true) || data.dogsOn(day).isNotEmpty;

/// 七天一眼看完：有班的日子塗色，下面是要帶幾隻。
class _Strip extends StatelessWidget {
  const _Strip(this.data, {required this.onDay});
  final MyAssignments data;
  final ValueChanged<String> onDay;

  @override
  Widget build(BuildContext context) {
    final days = data.week.where((d) => _comes(data, d)).length;
    final dogs = data.week.fold(0, (n, d) => n + data.dogsOn(d).length);
    return Container(
      padding: const EdgeInsets.fromLTRB(8, 16, 8, 10),
      decoration: const BoxDecoration(color: Colors.white, borderRadius: pawRadius),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Text(
              days == 0 ? '7 天內沒有你的班' : '7 天內來 $days 天${dogs == 0 ? '' : '，帶 $dogs 隻'}',
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
            ),
          ),
          MediaQuery.withClampedTextScaling(
            maxScaleFactor: 1.3, // 七格要排在同一列；下面每一天的字照使用者的設定放大
            child: Row(children: [for (final d in data.week) Expanded(child: _cell(d))]),
          ),
        ],
      ),
    );
  }

  Widget _cell(String day) {
    final d = DateTime.parse('${day}T00:00:00Z');
    final today = day == data.today, on = _comes(data, day), n = data.dogsOn(day).length;
    final below = !on
        ? ''
        : n > 0
        ? '$n 隻'
        : data.scheduledDays.contains(day)
        ? '有班'
        : '還沒排';
    return Semantics(
      button: true,
      excludeSemantics: true,
      label: '${dayLabel(day, data.now)}${on ? below : '沒有班'}',
      onTap: () => onDay(day),
      child: CupertinoButton(
        padding: EdgeInsets.zero,
        minimumSize: const Size(40, 84),
        onPressed: () => onDay(day),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: 4,
          children: [
            Text(
              today ? '今天' : '一二三四五六日'[d.weekday - 1],
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: today ? PawColors.primary : PawColors.muted),
            ),
            Container(
              width: 38,
              height: 38,
              alignment: Alignment.center,
              decoration: BoxDecoration(shape: BoxShape.circle, color: on ? (today ? PawColors.primary : PawColors.blue) : null),
              child: Text(
                '${d.day}',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: on ? (today ? Colors.white : PawColors.ink) : PawColors.muted,
                ),
              ),
            ),
            Text(
              below,
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.visible,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: PawColors.muted),
            ),
          ],
        ),
      ),
    );
  }
}

class _Day extends StatelessWidget {
  const _Day(this.data, this.day, {required this.onDog, required this.onToday});
  final MyAssignments data;
  final String day;
  final ValueChanged<Animal> onDog;
  final VoidCallback onToday;

  @override
  Widget build(BuildContext context) {
    final shift = data.shiftOn(day), title = dayLabel(day, data.now);
    if (!_comes(data, day)) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
        child: Text('$title　${shift == null ? '沒有班' : '你說這天不來'}', style: const TextStyle(fontSize: 17, color: PawColors.muted)),
      );
    }
    final planned = data.scheduledDays.contains(day), rounds = data.roundsOn(day);
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 14),
      decoration: const BoxDecoration(color: Colors.white, borderRadius: pawRadius),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          if (shift != null && !shift.absent) _Step(shift.start, const _Mark('到收容所'), first: true),
          if (!planned)
            const _Step('', _Mark('還沒排狗，帶班者發布後會出現在這裡'))
          else
            for (final r in rounds)
              _Step(r.time.start, switch (r.task) {
                final task? when r.present => _DogStep(task, onTap: () => onDog(task.animal)),
                _ => _Mark(r.present ? '這一輪沒有排到你' : '這一輪不在你的時段裡'),
              }, last: shift == null && r == rounds.last),
          if (shift != null && !shift.absent) _Step(shift.end, const _Mark('離開'), last: true),
          if (day == data.today && data.dogsOn(day).isNotEmpty)
            CupertinoButton(
              minimumSize: const Size(48, 48),
              onPressed: onToday,
              child: const Text('去今天的任務', style: TextStyle(fontSize: 17)),
            ),
        ],
      ),
    );
  }
}

/// 一天的時間軸：左邊時間，中間一條線，右邊做什麼。
class _Step extends StatelessWidget {
  const _Step(this.time, this.child, {this.first = false, this.last = false});
  final String time;
  final Widget child;
  final bool first;
  final bool last;

  @override
  Widget build(BuildContext context) {
    const line = Color(0xFFC9D6E3);
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            width: MediaQuery.textScalerOf(context).scale(50),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                time,
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, fontFeatures: [FontFeature.tabularFigures()]),
              ),
            ),
          ),
          SizedBox(
            width: 14,
            child: Column(
              children: [
                Expanded(child: Container(width: 2, color: first ? null : line)),
                Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: child is _DogStep ? PawColors.primary : Colors.white,
                    border: Border.all(color: child is _DogStep ? PawColors.primary : line, width: 2),
                  ),
                ),
                Expanded(child: Container(width: 2, color: last ? null : line)),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Align(alignment: Alignment.centerLeft, child: child),
          ),
        ],
      ),
    );
  }
}

class _Mark extends StatelessWidget {
  const _Mark(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 10),
    child: Text(text, style: const TextStyle(fontSize: 16, color: PawColors.muted)),
  );
}

class _DogStep extends StatelessWidget {
  const _DogStep(this.task, {required this.onTap});
  final WalkTask task;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final dog = task.animal;
    final state = switch ((task.walk, task.status)) {
      (_, OutStatus.healthHold) => const PawChip.paused(),
      (WalkState.back, _) => const PawChip('已回籠', color: PawColors.mint, textColor: PawColors.ink),
      (WalkState.out, _) => const PawChip('出門中'),
      _ => null,
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Material(
        color: PawColors.tileFor(dog.id),
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 12, 8),
            child: Row(
              spacing: 10,
              children: [
                DogAvatar(id: dog.id, size: 48),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      DogName(dog),
                      Wrap(
                        spacing: 10,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text('${dog.cage} 籠', style: const TextStyle(fontSize: 16)),
                          ?state,
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
