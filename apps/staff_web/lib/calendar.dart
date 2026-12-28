import 'dart:math';

import 'package:flutter/material.dart';
import 'package:paw_core/paw_core.dart';

import 'section.dart';

/// 一列是一位志工，或一隻狗。
enum CalendarRows { people, dogs }

/// 一整天的班表：橫向是時間，從第一個人到，到最後一個人走。
///
/// 看志工時，淺藍色長條是到班時段，狗的方塊只會落在長條裡；看狗時，方塊寫誰帶。
/// 名字固定在左邊；畫面太窄時，時間軸可以左右滑。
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
  final void Function(Person, String date, WorkShift?)? onShift;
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
  Widget build(BuildContext context) {
    // 兩天用一樣的刻度，切換時不會跳
    final from =
        [for (final s in board.shifts) minuteOf(s.start), for (final r in board.rounds) minuteOf(r.time.start)].reduce(min) ~/ 60 * 60;
    final to =
        ([for (final s in board.shifts) minuteOf(s.end), for (final r in board.rounds) minuteOf(r.time.end)].reduce(max) / 60).ceil() * 60;
    final scale = MediaQuery.textScalerOf(context).scale(1);
    final people = rows == CalendarRows.people;
    final here = [
      for (final p in board.volunteers)
        if (_shiftOf(p) != null) p,
    ]..sort((a, b) => minuteOf(_shiftOf(a)!.start).compareTo(minuteOf(_shiftOf(b)!.start)));
    final off = [
      for (final p in board.volunteers)
        if (!here.contains(p)) p,
    ];
    final height = (people ? 84.0 : 54.0) * (1 + (scale - 1) * .7);
    return LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxWidth >= 760;
        final label = min((people ? (wide ? 118.0 : 76.0) : (wide ? 210.0 : 116.0)) * scale, box.maxWidth * .4);
        final axis = _Axis(from, to, max(box.maxWidth - label, (to - from) / 60 * 104));
        final headHeight = 72.0 * scale;
        Widget line(List<Widget> cells) => Container(
          height: height,
          width: axis.width,
          decoration: _lineTop,
          child: Stack(clipBehavior: Clip.none, children: [..._columns(axis), ...cells]),
        );
        Widget first(Widget child) => Container(height: height, width: label, decoration: _lineTop, child: child);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (axis.width > box.maxWidth - label + 1)
              const Padding(
                padding: EdgeInsets.only(bottom: 8),
                child: Row(
                  spacing: 6,
                  children: [
                    Icon(Icons.swipe_rounded, size: 18, color: PawColors.primary),
                    Expanded(
                      child: Text(
                        '時間軸可以左右滑，看其他時段',
                        style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: PawColors.primary),
                      ),
                    ),
                  ],
                ),
              ),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Column(
                  children: [
                    SizedBox(height: headHeight, width: label),
                    if (people)
                      for (final p in here) first(_PersonLabel(p))
                    else
                      for (final g in _dogs) first(_DogLabel(g, roomy: label > 180, onTap: () => onDog(g.id))),
                  ],
                ),
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Column(
                      children: [
                        SizedBox(height: headHeight, width: axis.width, child: _Head(axis, _rounds, scale)),
                        if (people)
                          for (final p in here) line(_personDay(p, _shiftOf(p)!, axis, 24 * scale))
                        else
                          for (final g in _dogs) line(_dogDay(g, axis)),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            if (people && off.isNotEmpty) _Off(off, onAdd: onShift == null ? null : (p) => onShift!(p, date, null)),
          ],
        );
      },
    );
  }

  static const _lineTop = BoxDecoration(
    border: Border(top: BorderSide(color: Color(0xFFE6ECF3))),
  );

  List<Widget> _columns(_Axis d) => [
    for (final r in _rounds)
      Positioned(
        left: d.x(r.time.start),
        width: d.span(r.time),
        top: 0,
        bottom: 0,
        child: const ColoredBox(color: PawColors.canvas),
      ),
  ];

  // --- 看志工 ---
  List<Widget> _personDay(Person p, WorkShift s, _Axis d, double top) => [
    Positioned(
      left: d.x(s.start),
      width: d.x(s.end) - d.x(s.start),
      top: 5,
      bottom: 5,
      child: _ShiftBar(p, s, height: top - 4, onTap: onShift == null ? null : () => onShift!(p, date, s)),
    ),
    for (final r in _rounds) ?_personRound(p, s, d, r, top),
  ];

  Widget? _personRound(Person p, WorkShift s, _Axis d, BoardRound r, double top) {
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
    return Positioned(left: d.x(r.time.start) + 3, width: d.span(r.time) - 6, top: top, bottom: 9, child: child);
  }

  // --- 看狗 ---
  List<Widget> _dogDay(BoardDog g, _Axis d) {
    final why = schedule.unscheduled.where((u) => u.animalId == g.id).firstOrNull;
    final today = {for (final r in _rounds) r.id};
    if (why != null) {
      final gone = schedule.removed.where((c) => c.animalId == g.id && today.contains(c.roundId)).firstOrNull;
      return [
        Positioned.fill(
          top: 7,
          bottom: 7,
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
    var gap = (0.0, d.width);
    for (final (r, _) in ghosts) {
      final from = d.x(r.time.start), to = d.x(r.time.end);
      gap = from < d.width - to ? (max(gap.$1, to + 5), gap.$2) : (gap.$1, min(gap.$2, from - 5));
    }
    return [
      if (cells.isEmpty && other != null)
        // 只寫小字，色塊留給真的安排和暫停；原本的位置還看得到
        Positioned(
          left: gap.$1,
          right: d.width - gap.$2,
          top: 7,
          bottom: 7,
          child: Container(
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: _Fit(
              '已排${dayLabel(other.$1.time.date, board.now).split(' ').first} ${other.$1.time.start.substring(0, 5)}，${other.$2.userName}帶',
              color: PawColors.muted,
            ),
          ),
        ),
      for (final (r, c) in cells)
        _at(
          d,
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
      for (final (r, c) in ghosts) _at(d, r, _Ghost('原本${c.userName}')),
    ];
  }

  Widget _at(_Axis d, BoardRound r, Widget child) =>
      Positioned(left: d.x(r.time.start) + 3, width: d.span(r.time) - 6, top: 5, bottom: 5, child: child);
}

/// 一天的時間軸：把「幾點」換成位置。
class _Axis {
  const _Axis(this.from, this.to, this.width);
  final int from;
  final int to;
  final double width;

  double x(String hhmm) => (minuteOf(hhmm) - from) / (to - from) * width;
  double span(RoundTime t) => x(t.end) - x(t.start);
}

/// 鐘點刻度、第幾輪、中間的午休。
class _Head extends StatelessWidget {
  const _Head(this.axis, this.rounds, this.scale);
  final _Axis axis;
  final List<BoardRound> rounds;
  final double scale;

  @override
  Widget build(BuildContext context) => Stack(
    clipBehavior: Clip.none,
    children: [
      for (var h = axis.from; h <= axis.to; h += 60)
        Positioned(
          top: 0,
          left:
              axis.x(clockOf(h)) -
              (h == axis.from
                  ? 0
                  : h == axis.to
                  ? 48 * scale
                  : 24 * scale),
          width: 48 * scale,
          child: Text(
            clockOf(h),
            textAlign: h == axis.from
                ? TextAlign.left
                : h == axis.to
                ? TextAlign.right
                : TextAlign.center,
            style: const TextStyle(fontSize: 14, color: PawColors.muted),
          ),
        ),
      for (final (a, b) in [for (var i = 1; i < rounds.length; i++) (rounds[i - 1].time, rounds[i].time)])
        if (minuteOf(b.start) - minuteOf(a.end) >= 60)
          Positioned(
            left: axis.x(a.end),
            width: axis.x(b.start) - axis.x(a.end),
            top: 24 * scale,
            bottom: 0,
            child: const Center(child: _Fit('中午休息', color: PawColors.muted)),
          ),
      for (final r in rounds)
        Positioned(
          left: axis.x(r.time.start),
          width: axis.span(r.time),
          top: 24 * scale,
          bottom: 0,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            decoration: const BoxDecoration(
              color: PawColors.canvas,
              borderRadius: BorderRadius.vertical(top: Radius.circular(12)),
            ),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Column(
                children: [
                  Row(
                    spacing: 3,
                    children: [
                      if (r.locked) const Icon(Icons.lock_rounded, size: 14, color: PawColors.muted),
                      Text('第 ${r.time.seq} 輪', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                    ],
                  ),
                  Text(r.locked ? '已開始' : r.time.hours, style: const TextStyle(fontSize: 13, color: PawColors.muted)),
                ],
              ),
            ),
          ),
        ),
    ],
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
            icon: const Icon(Icons.add_rounded, size: 18),
            label: Text(p.senior ? '${p.name}（資深）' : p.name, style: const TextStyle(fontSize: 16), semanticsLabel: '${p.name}這天沒有班，加上時段'),
          ),
      ],
    ),
  );
}

class _PersonLabel extends StatelessWidget {
  const _PersonLabel(this.person);
  final Person person;

  @override
  Widget build(BuildContext context) => Align(
    alignment: Alignment.centerLeft,
    child: FittedBox(
      fit: BoxFit.scaleDown,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 3,
        children: [
          Text(person.name, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          if (person.senior) const PawChip('資深', icon: Icons.star_rounded),
        ],
      ),
    ),
  );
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
                ShelterTag(dog.shelterNo, size: 12),
              ],
            ),
          ),
        ),
      ],
    ),
  );
}

/// 到班時段。整條都可以點，改幾點到幾點或標記沒來。
class _ShiftBar extends StatelessWidget {
  const _ShiftBar(this.person, this.shift, {required this.height, required this.onTap});
  final Person person;
  final WorkShift shift;
  final double height;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final off = shift.absent;
    return Semantics(
      button: true,
      label: '${person.name} ${off ? '沒來，原本' : ''}${shift.hours}，改時段',
      excludeSemantics: true,
      child: Material(
        color: off ? const Color(0xFFE9EDF2) : PawColors.blue,
        borderRadius: BorderRadius.circular(14),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Align(
            alignment: Alignment.topLeft,
            child: Container(
              height: height,
              padding: const EdgeInsets.symmetric(horizontal: 9),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Row(
                  spacing: 5,
                  children: [
                    if (off) const Text('沒來', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800)),
                    Text(
                      shift.hours,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: off ? PawColors.muted : const Color(0xFF0A4F8A),
                        decoration: off ? TextDecoration.lineThrough : null,
                      ),
                    ),
                    if (onTap != null) Icon(Icons.edit_rounded, size: 13, color: off ? PawColors.muted : const Color(0xFF0A4F8A)),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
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
  Widget build(BuildContext context) => Tooltip(
    message: tip,
    child: Material(
      color: switch (look) {
        _Look.paused => PawColors.dangerTint,
        _Look.problem => PawColors.lemon,
        _ => dogId == null ? PawColors.blue : Colors.white,
      },
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: switch (look) {
          _Look.changed => const BorderSide(color: PawColors.primary, width: 2.5),
          _Look.paused => const BorderSide(color: PawColors.danger, width: 2),
          _ => const BorderSide(color: Color(0xFFD5E3F1)),
        },
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: LayoutBuilder(
          builder: (_, box) => Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
            child: Row(
              spacing: 7,
              mainAxisAlignment: dogId == null ? MainAxisAlignment.center : MainAxisAlignment.start,
              children: [
                if (dogId != null && box.maxWidth > 92) DogTile(dogId!, size: min(box.maxHeight - 8, note == null ? 40 : 32)),
                Flexible(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Column(
                      crossAxisAlignment: dogId == null ? CrossAxisAlignment.center : CrossAxisAlignment.start,
                      children: [
                        Text(title, style: const TextStyle(fontSize: 16, height: 1.2, fontWeight: FontWeight.w800)),
                        if (note != null)
                          Text(
                            note!,
                            style: TextStyle(
                              fontSize: 13,
                              height: 1.25,
                              fontWeight: FontWeight.w700,
                              color: switch (look) {
                                _Look.paused => PawColors.danger,
                                _Look.problem => PawColors.ink,
                                _ => PawColors.primary,
                              },
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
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
