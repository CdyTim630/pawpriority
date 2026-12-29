import 'dart:math';

import 'package:flutter/cupertino.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:paw_core/paw_core.dart';

import 'section.dart';

/// 一列是一位志工，或一隻狗。
enum CalendarRows { people, dogs }

/// 一整天的班表，照行事曆的樣子畫。
///
/// 看志工時，時間由上往下，一欄一位志工：淺藍色是到班時段（滑鼠可以拖，放開後在對話框確認），
/// 深一點的方塊是帶哪隻狗。看狗時，一列一隻狗、一欄一輪，方塊寫誰帶。
class ScheduleCalendar extends StatelessWidget {
  const ScheduleCalendar({
    super.key,
    required this.board,
    required this.schedule,
    required this.rows,
    required this.date,
    required this.onShift,
    required this.onDog,
  });
  final Board board;
  final Schedule schedule;
  final CalendarRows rows;
  final String date;

  /// 點志工的時段；null 是現在不能改。
  final Future<void> Function(Person, String date, WorkShift?)? onShift;
  final ValueChanged<int> onDog;

  List<BoardRound> get _rounds => [
    for (final r in board.rounds)
      if (r.time.date == date) r,
  ];

  /// 狗很多時只列當天有出門的，沒排到的在班表下面。
  static const manyDogs = 20;

  List<BoardDog> get _dogs {
    if (board.dogs.length <= manyDogs) return board.dogs;
    final today = {for (final r in _rounds) r.id};
    final out = {
      for (final a in schedule.cells)
        if (today.contains(a.roundId)) a.animalId,
    };
    return [
      for (final d in board.dogs)
        if (out.contains(d.id)) d,
    ];
  }

  WorkShift? _shiftOf(Person p) => board.shifts.where((s) => s.userId == p.id && s.date == date).firstOrNull;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final scale = MediaQuery.textScalerOf(context).scale(1);
      return rows == CalendarRows.people ? _peopleGrid(box.maxWidth, scale) : _dogGrid(box.maxWidth, scale);
    },
  );

  static const _lineTop = BoxDecoration(
    border: Border(top: BorderSide(color: Color(0xFFE6ECF3))),
  );

  Widget _swipeHint() => const Padding(
    padding: EdgeInsets.only(bottom: 8),
    child: Row(
      spacing: 6,
      children: [
        Icon(CupertinoIcons.hand_draw, size: 18, color: PawColors.primary),
        Expanded(
          child: Text('可以左右滑，看其他欄', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: PawColors.primary)),
        ),
      ],
    ),
  );

  /// 午休裡沒有人到或離開的那一段，畫短一點。
  (int, int)? _quiet() {
    final times = [for (final r in _rounds) r.time];
    for (var i = 1; i < times.length; i++) {
      final a = minuteOf(times[i - 1].end), b = minuteOf(times[i].start);
      if (b - a < 60) continue;
      final marks = [
        a,
        ...{
          for (final s in board.shifts)
            for (final m in [minuteOf(s.start), minuteOf(s.end)])
              if (m > a && m < b) m,
        }.toList()..sort(),
        b,
      ];
      var best = (marks[0], marks[1]);
      for (var j = 2; j < marks.length; j++) {
        if (marks[j] - marks[j - 1] > best.$2 - best.$1) best = (marks[j - 1], marks[j]);
      }
      return best.$2 - best.$1 >= 60 ? best : null;
    }
    return null;
  }

  // --- 看志工：時間由上往下 ---
  Widget _peopleGrid(double full, double scale) {
    // 兩天用一樣的刻度，切換時不會跳
    final from =
        [for (final s in board.shifts) minuteOf(s.start), for (final r in board.rounds) minuteOf(r.time.start)].reduce(min) ~/ 60 * 60;
    final to =
        ([for (final s in board.shifts) minuteOf(s.end), for (final r in board.rounds) minuteOf(r.time.end)].reduce(max) / 60).ceil() * 60;
    final here = [
      for (final p in board.volunteers)
        if (_shiftOf(p) != null) p,
    ]..sort((a, b) => minuteOf(_shiftOf(a)!.start).compareTo(minuteOf(_shiftOf(b)!.start)));
    final off = [
      for (final p in board.volunteers)
        if (!here.contains(p)) p,
    ];
    final axis = _Axis(from, to, 74 * (1 + (scale - 1) * .8), skip: _quiet());
    final gutter = min(118.0 * scale, full * .36);
    final column = max(min((full - gutter) / max(here.length, 1), 260.0 * scale), 120.0 * scale);
    final width = column * here.length;
    final head = 76.0 * scale;
    final now = board.now.length >= 16 && board.now.startsWith(date) ? board.now.substring(11, 16) : null;
    final showNow = now != null && minuteOf(now) > from && minuteOf(now) < to;
    // 第一條線上面留一點空間給鐘點
    const top = 12.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (width > full - gutter + 1) _swipeHint(),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: gutter,
              child: Column(
                children: [
                  SizedBox(height: head),
                  SizedBox(height: axis.height + top * 2, child: _Gutter(axis, _rounds, top)),
                ],
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SizedBox(
                  width: width,
                  child: Column(
                    children: [
                      SizedBox(
                        height: head,
                        child: Row(
                          children: [
                            for (final p in here)
                              SizedBox(
                                width: column,
                                child: _PersonHead(p, _shiftOf(p)!, onTap: onShift == null ? null : () => onShift!(p, date, _shiftOf(p))),
                              ),
                          ],
                        ),
                      ),
                      SizedBox(
                        height: axis.height + top * 2,
                        child: Stack(
                          children: [
                            for (final r in _rounds)
                              Positioned(
                                left: 0,
                                right: 0,
                                top: top + axis.y(r.time.start),
                                height: axis.tall(r.time),
                                child: const ColoredBox(color: Color(0xFFF8FAFC)),
                              ),
                            if (axis.skip case (final a, final b))
                              Positioned(
                                left: 0,
                                right: 0,
                                top: top + axis.at(a),
                                height: axis.at(b) - axis.at(a),
                                child: const ColoredBox(color: Color(0xFFF1F4F9)),
                              ),
                            for (var h = axis.from; h <= axis.to; h += 60)
                              if (!axis.inside(h))
                              Positioned(
                                left: 0,
                                right: 0,
                                top: top + axis.y(clockOf(h)),
                                child: const Divider(height: 1, color: Color(0xFFE6ECF3)),
                              ),
                            for (final (i, p) in here.indexed)
                              Positioned(
                                left: i * column,
                                width: column,
                                top: top,
                                height: axis.height,
                                child: _ShiftColumn(
                                  key: ValueKey((p.id, date)),
                                  person: p,
                                  shift: _shiftOf(p)!,
                                  date: date,
                                  axis: axis,
                                  rounds: _rounds,
                                  taken: {
                                    for (final c in schedule.cells)
                                      if (c.userId == p.id) c.roundId: c.animalName,
                                  },
                                  events: [for (final r in _rounds) ?_personRound(p, _shiftOf(p)!, axis, r)],
                                  onShift: onShift == null ? null : (s) => onShift!(p, date, s),
                                ),
                              ),
                            if (showNow)
                              Positioned(
                                left: 0,
                                right: 0,
                                top: top + axis.y(now) - 1,
                                child: const IgnorePointer(child: ColoredBox(color: PawColors.primary, child: SizedBox(height: 2))),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
        if (off.isNotEmpty) _Off(off, onAdd: onShift == null ? null : (p) => onShift!(p, date, null)),
      ],
    );
  }

  Widget? _personRound(Person p, WorkShift s, _Axis d, BoardRound r) {
    final cell = schedule.cells.where((c) => c.roundId == r.id && c.userId == p.id).firstOrNull;
    final was = [
      for (final c in schedule.removed)
        if (c.roundId == r.id && c.userName == p.name) c.animalName,
      for (final c in schedule.cells)
        if (c.roundId == r.id && c.change == 'handler' && c.previousUserName == p.name) c.animalName,
    ];
    final Widget child;
    if (cell != null) {
      final paused = !r.locked && board.dogs.any((g) => g.id == cell.animalId && g.paused);
      final gone = !r.locked && !r.presentIds.contains(p.id);
      child = _Card(
        dogId: cell.animalId,
        title: cell.animalName,
        note: paused
            ? '暫停出門'
            : gone
            ? '要換人'
            : switch (cell.change) {
                null => null,
                _ when was.isNotEmpty => '原本${was.join('、')}',
                'handler' => '換人帶',
                _ => '新排',
              },
        look: paused
            ? _Look.paused
            : gone
            ? _Look.problem
            : cell.change != null
            ? _Look.changed
            : _Look.normal,
        tip: '${cell.animalName}（${cell.animalNo}）\n${p.name}帶，${r.time.hours}\n點一下看為什麼',
        onTap: () => onDog(cell.animalId),
      );
    } else if (was.isNotEmpty) {
      child = _Ghost('原本${was.join('、')}');
    } else if (s.absent || r.locked) {
      return null;
    } else if (r.presentIds.contains(p.id)) {
      child = const _Ghost('待命');
    } else {
      // 有一部分時間在，但待不到整輪
      final late = minuteOf(s.start) > minuteOf(r.time.start);
      if (min(minuteOf(s.end), minuteOf(r.time.end)) - max(minuteOf(s.start), minuteOf(r.time.start)) < 15) return null;
      child = _Fit(late ? '${s.start.substring(0, 5)} 才到，趕不上' : '${s.end.substring(0, 5)} 離開，來不及', color: PawColors.muted);
    }
    return Positioned(left: 8, right: 8, top: d.y(r.time.start) + 2, height: d.tall(r.time) - 4, child: child);
  }

  // --- 看狗：一欄一輪 ---
  Widget _dogGrid(double full, double scale) {
    final roomy = full >= 760;
    final label = min((roomy ? 210.0 : 116.0) * scale, full * .4);
    final rounds = _rounds;
    final column = max((full - label) / max(rounds.length, 1), 116.0 * scale);
    final width = column * rounds.length;
    final height = 56.0 * (1 + (scale - 1) * .7);
    final head = 52.0 * scale;
    Widget first(Widget child) => Container(height: height, width: label, decoration: _lineTop, child: child);
    Widget row(BoardDog g) => Container(height: height, width: width, decoration: _lineTop, child: Stack(children: _dogDay(g, rounds, column)));
    // 這天沒事、排在另一天的，收到下面
    final today = {for (final r in rounds) r.id};
    final paused = {for (final u in schedule.unscheduled) u.animalId};
    bool elsewhere(BoardDog g) =>
        !paused.contains(g.id) &&
        !schedule.cells.any((c) => c.animalId == g.id && today.contains(c.roundId)) &&
        !schedule.removed.any((c) => c.animalId == g.id && today.contains(c.roundId)) &&
        schedule.cells.any((c) => c.animalId == g.id);
    final now = [
      for (final g in _dogs)
        if (!elsewhere(g)) g,
    ];
    final later = [
      for (final g in _dogs)
        if (elsewhere(g)) g,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (width > full - label + 1) _swipeHint(),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Column(
              children: [
                SizedBox(height: head, width: label),
                for (final g in now) first(_DogLabel(g, roomy: label > 180, onTap: () => onDog(g.id))),
                if (later.isNotEmpty) first(_GroupName('另一天出門（${later.length}）')),
                for (final g in later) first(_DogLabel(g, roomy: label > 180, onTap: () => onDog(g.id))),
              ],
            ),
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Column(
                  children: [
                    SizedBox(
                      height: head,
                      width: width,
                      child: Row(
                        children: [for (final r in rounds) SizedBox(width: column, child: _RoundName(r))],
                      ),
                    ),
                    for (final g in now) row(g),
                    if (later.isNotEmpty) Container(height: height, width: width, decoration: _lineTop),
                    for (final g in later) row(g),
                  ],
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  // --- 看狗 ---
  List<Widget> _dogDay(BoardDog g, List<BoardRound> rounds, double column) {
    double left(BoardRound r) => rounds.indexWhere((o) => o.id == r.id) * column;
    Widget at(BoardRound r, Widget child) => Positioned(left: left(r) + 4, width: column - 8, top: 5, bottom: 5, child: child);
    final width = column * rounds.length;
    final why = schedule.unscheduled.where((u) => u.animalId == g.id).firstOrNull;
    final today = {for (final r in _rounds) r.id};
    if (why != null) {
      final gone = schedule.removed.where((c) => c.animalId == g.id && today.contains(c.roundId)).firstOrNull;
      return [
        Positioned(
          left: 4,
          right: 4,
          top: 6,
          bottom: 6,
          child: Container(
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: why.isHealth ? PawColors.dangerTint : PawColors.lemon,
              borderRadius: BorderRadius.circular(12),
            ),
            child: _Fit(
              gone == null ? why.reasonText : '${why.reasonText}（原本${gone.userName}帶）',
              color: why.isHealth ? PawColors.danger : PawColors.ink,
            ),
          ),
        ),
      ];
    }
    final cells = [
      for (final r in _rounds)
        for (final c in schedule.cells)
          if (c.roundId == r.id && c.animalId == g.id) (r, c),
    ];
    final ghosts = [
      for (final r in _rounds)
        for (final c in schedule.removed)
          if (c.roundId == r.id && c.animalId == g.id) (r, c),
    ];
    final other = [
      for (final r in board.rounds)
        for (final c in schedule.cells)
          if (r.time.date != date && c.roundId == r.id && c.animalId == g.id) (r, c),
    ].firstOrNull;
    var gap = (0.0, width);
    for (final (r, _) in ghosts) {
      final from = left(r), to = from + column;
      gap = from < width - to ? (max(gap.$1, to), gap.$2) : (gap.$1, min(gap.$2, from));
    }
    return [
      if (cells.isEmpty && other != null)
        // 只寫小字，色塊留給真的安排和暫停；原本的位置還看得到
        Positioned(
          left: gap.$1,
          right: width - gap.$2,
          top: 6,
          bottom: 6,
          child: Container(
            alignment: Alignment.centerLeft,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: _Fit(
              '已排${dayLabel(other.$1.time.date, board.now).split(' ').first} ${other.$1.time.start.substring(0, 5)}，${other.$2.userName}帶',
              color: PawColors.muted,
            ),
          ),
        ),
      for (final (r, c) in cells)
        at(
          r,
          _Card(
            title: '${c.userName}帶',
            note: g.paused && !r.locked
                ? '暫停出門'
                : switch (c.change) {
                    null => null,
                    'handler' => '原本${c.previousUserName}',
                    _ => '新排',
                  },
            look: g.paused && !r.locked
                ? _Look.paused
                : c.change != null
                ? _Look.changed
                : _Look.normal,
            tip: '${g.name} ${r.time.hours}\n點一下看為什麼',
            onTap: () => onDog(g.id),
          ),
        ),
      for (final (r, c) in ghosts) at(r, _Ghost('原本${c.userName}')),
    ];
  }

}

/// 一天的時間軸：把「幾點」換成由上往下的位置。
class _Axis {
  const _Axis(this.from, this.to, this.hour, {this.skip});
  final int from;
  final int to;

  /// 一小時幾點高。
  final double hour;

  /// 壓短的一段（分鐘）。
  final (int, int)? skip;
  static const _short = 36.0;

  double get height => at(to);
  bool inside(int m) => skip != null && m > skip!.$1 && m < skip!.$2;

  double at(int m) {
    double plain(int m) => (m - from) / 60 * hour;
    if (skip case (final a, final b) when m > a) {
      return m < b ? plain(a) + _short * (m - a) / (b - a) : plain(a) + _short + (m - b) / 60 * hour;
    }
    return plain(m);
  }

  /// [at] 的反過來，拖曳時用。
  double minutesAt(double y) {
    if (skip case (final a, final b) when y > at(a)) {
      return y < at(b) ? a + (y - at(a)) / _short * (b - a) : b + (y - at(b)) / hour * 60;
    }
    return from + y / hour * 60;
  }

  double y(String hhmm) => at(minuteOf(hhmm));
  double tall(RoundTime t) => y(t.end) - y(t.start);
}

/// 左邊的鐘點、第幾輪、午休。
class _Gutter extends StatelessWidget {
  const _Gutter(this.axis, this.rounds, this.top);
  final _Axis axis;
  final List<BoardRound> rounds;
  final double top;

  @override
  Widget build(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context).scale(1);
    return LayoutBuilder(
      builder: (context, box) {
        final hours = min(46.0 * scale, box.maxWidth * .42);
        return Stack(
          clipBehavior: Clip.none,
          children: [
            for (var h = axis.from; h <= axis.to; h += 60)
              if (!axis.inside(h))
              Positioned(
                left: 0,
                width: hours,
                top: top + axis.y(clockOf(h)) - 10 * scale,
                height: 20 * scale,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(clockOf(h), style: const TextStyle(fontSize: 13, color: PawColors.muted)),
                ),
              ),
            if (axis.skip case (final a, final b))
              Positioned(
                left: hours,
                right: 6,
                top: top + axis.at(a),
                height: axis.at(b) - axis.at(a),
                child: const Center(child: _Fit('午休', color: PawColors.muted)),
              ),
            for (final r in rounds)
              Positioned(
                left: hours,
                right: 6,
                top: top + axis.y(r.time.start),
                height: axis.tall(r.time),
                child: _RoundName(r),
              ),
          ],
        );
      },
    );
  }
}

/// 第幾輪、幾點到幾點；開始了的加鎖頭。
class _RoundName extends StatelessWidget {
  const _RoundName(this.round);
  final BoardRound round;

  @override
  Widget build(BuildContext context) => FittedBox(
    fit: BoxFit.scaleDown,
    child: Column(
      children: [
        Row(
          spacing: 3,
          children: [
            if (round.locked) const Icon(CupertinoIcons.lock_fill, size: 13, color: PawColors.muted, semanticLabel: '已開始'),
            Text('第 ${round.time.seq} 輪', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
          ],
        ),
        Text(round.time.hours, style: const TextStyle(fontSize: 12, color: PawColors.muted)),
      ],
    ),
  );
}

class _GroupName extends StatelessWidget {
  const _GroupName(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.bottomLeft,
    child: Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: _Fit(text, color: PawColors.muted),
    ),
  );
}

/// 這天沒有班的志工收成一行，點一下就能加時段。
class _Off extends StatelessWidget {
  const _Off(this.people, {required this.onAdd});
  final List<Person> people;
  final ValueChanged<Person>? onAdd;

  @override
  Widget build(BuildContext context) => Container(
    decoration: ScheduleCalendar._lineTop,
    padding: const EdgeInsets.only(top: 10),
    child: Wrap(
      spacing: 10,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        const Text('這天沒有班', style: TextStyle(fontSize: 15, color: PawColors.muted)),
        for (final p in people)
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48)),
            onPressed: onAdd == null ? null : () => onAdd!(p),
            icon: const Icon(CupertinoIcons.add, size: 18),
            label: Text(p.senior ? '${p.name}（資深）' : p.name, style: const TextStyle(fontSize: 16), semanticsLabel: '${p.name}這天沒有班，加上時段'),
          ),
      ],
    ),
  );
}

/// 欄頭：名字和到班時段，點時段可以改。
class _PersonHead extends StatelessWidget {
  const _PersonHead(this.person, this.shift, {required this.onTap});
  final Person person;
  final WorkShift shift;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final off = shift.absent;
    final color = off ? PawColors.muted : PawColors.primary;
    return Semantics(
      button: true,
      label: '${person.name}${person.senior ? '（資深）' : ''} ${off ? '沒來，原本' : ''}${shift.hours}，改時段',
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6),
            child: Column(
              spacing: 2,
              children: [
                Row(
                  spacing: 4,
                  children: [
                    Text(person.name, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                    if (person.senior) const Icon(CupertinoIcons.star_fill, size: 13, color: PawColors.primary),
                  ],
                ),
                Row(
                  spacing: 4,
                  children: [
                    if (off) const Text('沒來', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800)),
                    Text(
                      shift.hours,
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: color, decoration: off ? TextDecoration.lineThrough : null),
                    ),
                    if (onTap != null) Icon(CupertinoIcons.pencil, size: 13, color: color),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

enum _Grab { move, start, end }

/// 一位志工的一欄：到班時段當底，上面放帶狗的方塊。
///
/// 滑鼠可以拖整段，或拖上下緣改時間（15 分鐘一格），拖的時候就看得到會帶不到哪一輪。
/// 放開只是打開對話框，按下去才會存。觸控不拖，留給捲動。
class _ShiftColumn extends StatefulWidget {
  const _ShiftColumn({
    super.key,
    required this.person,
    required this.shift,
    required this.date,
    required this.axis,
    required this.rounds,
    required this.taken,
    required this.events,
    required this.onShift,
  });
  final Person person;
  final WorkShift shift;
  final String date;
  final _Axis axis;
  final List<BoardRound> rounds;

  /// 這位志工排到的輪次 id 和狗名。
  final Map<int, String> taken;
  final List<Widget> events;
  final Future<void> Function(WorkShift)? onShift;

  @override
  State<_ShiftColumn> createState() => _ShiftColumnState();
}

class _ShiftColumnState extends State<_ShiftColumn> {
  _Grab? _grab;
  double _moved = 0;

  (int, int) get _times {
    var from = minuteOf(widget.shift.start), to = minuteOf(widget.shift.end);
    if (_grab == null) return (from, to);
    final edge = _grab == _Grab.end ? to : from;
    final by = ((widget.axis.minutesAt(widget.axis.at(edge) + _moved) - edge) / 15).round() * 15;
    switch (_grab!) {
      case _Grab.move:
        final int lo = min<int>(widget.axis.from - from, 0), hi = max<int>(widget.axis.to - to, 0);
        final int d = by.clamp(lo, hi);
        return (from + d, to + d);
      case _Grab.start:
        from = (from + by).clamp(min<int>(widget.axis.from, from), to - 15);
      case _Grab.end:
        to = (to + by).clamp(from + 15, max<int>(widget.axis.to, to));
    }
    return (from, to);
  }

  Widget _handle(_Grab grab, {required Widget child, MouseCursor cursor = SystemMouseCursors.grab}) => MouseRegion(
    cursor: cursor,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      supportedDevices: const {PointerDeviceKind.mouse},
      dragStartBehavior: DragStartBehavior.down,
      onVerticalDragStart: (_) => setState(() {
        _grab = grab;
        _moved = 0;
      }),
      onVerticalDragUpdate: (d) => setState(() => _moved += d.delta.dy),
      onVerticalDragCancel: () => setState(() => _grab = null),
      onVerticalDragEnd: (_) => _drop(),
      child: child,
    ),
  );

  Future<void> _drop() async {
    final (from, to) = _times;
    if (from == minuteOf(widget.shift.start) && to == minuteOf(widget.shift.end)) return setState(() => _grab = null);
    // 對話框開著時，色塊停在放開的位置
    await widget.onShift!(
      WorkShift.fromJson({'user_id': widget.person.id, 'date': widget.date, 'start': clockOf(from), 'end': clockOf(to), 'absent': false}),
    );
    if (mounted) setState(() => _grab = null);
  }

  @override
  Widget build(BuildContext context) {
    final (from, to) = _times;
    final top = widget.axis.y(clockOf(from)), bottom = widget.axis.y(clockOf(to));
    final absent = widget.shift.absent;
    final can = widget.onShift != null && !absent;
    final block = Material(
      color: absent ? const Color(0x14667085) : const Color(0xFFE3EFFD),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: _grab == null ? const Color(0xFFC7DEFA) : PawColors.primary, width: _grab == null ? 1 : 2),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(onTap: widget.onShift == null ? null : () => widget.onShift!(widget.shift)),
    );
    final fits = [
      for (final r in widget.rounds)
        if (from <= minuteOf(r.time.start) && minuteOf(r.time.end) <= to) r,
    ];
    final lost = [
      for (final r in widget.rounds)
        if (!r.locked && !fits.contains(r)) ?widget.taken[r.id],
    ];
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned(left: 3, right: 3, top: top, height: bottom - top, child: can ? _handle(_Grab.move, child: block) : block),
        ...widget.events,
        // 把手畫在狗卡上面，時段剛好從某一輪開始時才拖得到
        if (can) ...[
          for (final (grab, y) in [(_Grab.start, top), (_Grab.end, bottom - 12)])
            Positioned(
              left: 3,
              right: 3,
              top: y,
              height: 12,
              child: _handle(
                grab,
                cursor: SystemMouseCursors.resizeUpDown,
                child: const Center(
                  child: DecoratedBox(
                    decoration: BoxDecoration(color: Color(0xFF8DB8E8), borderRadius: BorderRadius.all(Radius.circular(2))),
                    child: SizedBox(width: 28, height: 3),
                  ),
                ),
              ),
            ),
        ],
        if (_grab != null)
          Positioned(
            left: 0,
            right: 0,
            top: max(top - 46, 0),
            child: IgnorePointer(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                decoration: BoxDecoration(color: lost.isEmpty ? PawColors.ink : PawColors.lemon, borderRadius: BorderRadius.circular(8)),
                child: Text(
                  '${clockOf(from)}–${clockOf(to)}\n${lost.isNotEmpty
                      ? '${lost.join('、')}要換人'
                      : fits.isEmpty
                      ? '待不到一輪'
                      : '可帶 ${fits.length} 輪'}',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13, height: 1.3, fontWeight: FontWeight.w700, color: lost.isEmpty ? Colors.white : PawColors.ink),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _DogLabel extends StatelessWidget {
  const _DogLabel(this.dog, {required this.roomy, required this.onTap});
  final BoardDog dog;
  final bool roomy;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(12),
    child: Row(
      spacing: 10,
      children: [
        if (roomy) DogTile(dog.id, size: 42),
        Expanded(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text.rich(
                  TextSpan(
                    text: dog.name,
                    children: [
                      TextSpan(
                        text: '　等 ${dog.waitDays} 天',
                        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: PawColors.muted),
                      ),
                    ],
                  ),
                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                ),
              ],
            ),
          ),
        ),
      ],
    ),
  );
}

/// 藍框是和目前班表不同；紅底是狗暫停了；黃底是人不在了，要重排。
enum _Look { normal, changed, paused, problem }

/// 排好的一格。
class _Card extends StatelessWidget {
  const _Card({this.dogId, required this.title, required this.note, required this.look, required this.tip, required this.onTap});
  final int? dogId;
  final String title;
  final String? note;
  final _Look look;
  final String tip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final accent = switch (look) {
      _Look.paused => PawColors.danger,
      _Look.problem => const Color(0xFFB7791F),
      _ => PawColors.primary,
    };
    return Tooltip(
      message: tip,
      child: Material(
        color: switch (look) {
          _Look.paused => PawColors.dangerTint,
          _Look.problem => PawColors.lemon,
          _ => Colors.white,
        },
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: look == _Look.changed || look == _Look.paused ? BorderSide(color: accent, width: 2) : const BorderSide(color: Color(0xFF9CC4F2)),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: LayoutBuilder(
            builder: (_, box) => Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ColoredBox(color: accent, child: const SizedBox(width: 4)),
                const SizedBox(width: 6),
                if (dogId != null && box.maxWidth > 100) ...[
                  Center(child: DogTile(dogId!, size: min(box.maxHeight - 10, 34))),
                  const SizedBox(width: 8),
                ],
                Expanded(
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(title, style: const TextStyle(fontSize: 15, height: 1.2, fontWeight: FontWeight.w800)),
                          if (note != null)
                            Text(
                              note!,
                              style: TextStyle(fontSize: 12, height: 1.25, fontWeight: FontWeight.w700, color: look == _Look.problem ? PawColors.ink : accent),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 4),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 虛線框：沒有排，或原本在這裡。
class _Ghost extends StatelessWidget {
  const _Ghost(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: const _Dashes(),
    child: Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: _Fit(text, color: PawColors.muted),
      ),
    ),
  );
}

class _Fit extends StatelessWidget {
  const _Fit(this.text, {required this.color});
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => FittedBox(
    fit: BoxFit.scaleDown,
    child: Text(
      text,
      style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: color),
    ),
  );
}

class _Dashes extends CustomPainter {
  const _Dashes();

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0xFF9FB2C6)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4;
    final path = Path()..addRRect(RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(12)));
    for (final m in path.computeMetrics()) {
      for (var d = 0.0; d < m.length; d += 9) {
        canvas.drawPath(m.extractPath(d, d + 5), paint);
      }
    }
  }

  @override
  bool shouldRepaint(_Dashes old) => false;
}
