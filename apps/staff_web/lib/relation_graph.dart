import 'dart:math';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:paw_core/paw_core.dart';

/// 動物關係圖。有關係的狗排成一圈，沒有關係的放在下面；點一隻狗只亮牠的線。
class RelationGraph extends StatelessWidget {
  const RelationGraph({
    super.key,
    required this.dogs,
    required this.rules,
    required this.selected,
    required this.onSelect,
    required this.center,
    this.maxSide = 440,
  });
  final List<BasisDog> dogs;
  final List<CareRule> rules;
  final int? selected;
  final ValueChanged<int?> onSelect;

  /// 圓圈中間的說明。
  final Widget center;
  final double maxSide;

  /// 有關係的狗超過這個數，一圈就擠不下，改成一組一組畫。
  static const _ringMax = 16;

  List<CareRule> get _edges => [
    for (final r in rules)
      if (r.withId != null) r,
  ];

  /// 從關係最少的狗開始，沿著線一隻接一隻排，線就不太會交叉。
  static List<int> ringOrder(Iterable<int> ids, List<CareRule> edges) {
    final near = {for (final id in ids) id: <int>{}};
    for (final e in edges) {
      near[e.animalId]?.add(e.withId!);
      near[e.withId]?.add(e.animalId);
    }
    final order = <int>[];
    void visit(int id) {
      if (order.contains(id)) return;
      order.add(id);
      for (final n in near[id]!.toList()..sort((a, b) => near[a]!.length.compareTo(near[b]!.length))) {
        visit(n);
      }
    }

    int links(int id) => near[id]!.length;
    (near.keys.toList()..sort((a, b) => links(a) != links(b) ? links(a).compareTo(links(b)) : a.compareTo(b))).forEach(visit);
    return order;
  }

  @override
  Widget build(BuildContext context) {
    final linked = {
      for (final e in _edges) ...[e.animalId, e.withId!],
    };
    return linked.length > _ringMax ? _groups(linked) : _ring();
  }

  /// 互相有關係的狗一組。三隻以上畫成小圈，兩隻的畫成一張小卡；選到的那組排最前面。
  Widget _groups(Set<int> linked) {
    final near = {for (final id in linked) id: <int>{}};
    for (final e in _edges) {
      near[e.animalId]!.add(e.withId!);
      near[e.withId]!.add(e.animalId);
    }
    final left = {...linked}, groups = <Set<int>>[];
    while (left.isNotEmpty) {
      final group = <int>{}, todo = [left.first];
      while (todo.isNotEmpty) {
        final id = todo.removeLast();
        if (group.add(id)) todo.addAll(near[id]!);
      }
      left.removeAll(group);
      groups.add(group);
    }
    final byId = {for (final d in dogs) d.id: d};
    int rank(Set<int> g) => (g.contains(selected) ? 1000 : 0) + g.length;
    groups.sort((a, b) => rank(b).compareTo(rank(a)));
    final pairs = groups.where((g) => g.length == 2).toList();
    final chosen = byId[selected];
    return Column(
      children: [
        if (chosen != null && !linked.contains(chosen.id))
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text('${chosen.name}還沒有關係紀錄', style: const TextStyle(fontSize: 16, color: PawColors.muted)),
          ),
        if (selected != null && pairs.isNotEmpty && pairs.first.contains(selected)) ...[
          _pair(pairs.removeAt(0), byId),
          const SizedBox(height: 12),
        ],
        for (final g in groups)
          if (g.length > 2) ...[
            RelationGraph(
              dogs: [
                for (final d in dogs)
                  if (g.contains(d.id)) d,
              ],
              rules: [
                for (final r in _edges)
                  if (g.contains(r.animalId)) r,
              ],
              selected: g.contains(selected) ? selected : null,
              onSelect: onSelect,
              center: const SizedBox(),
              maxSide: 180.0 + g.length * 30,
            ),
            const SizedBox(height: 12),
          ],
        Wrap(alignment: WrapAlignment.center, spacing: 10, runSpacing: 10, children: [for (final g in pairs) _pair(g, byId)]),
        const SizedBox(height: 12),
        Text('其他 ${dogs.length - linked.length} 隻還沒有關係紀錄', style: const TextStyle(fontSize: 14, color: PawColors.muted)),
      ],
    );
  }

  Widget _pair(Set<int> group, Map<int, BasisDog> byId) {
    final e = _edges.firstWhere((e) => group.contains(e.animalId));
    final avoid = e.type == RuleType.conflict, on = group.contains(selected);
    Widget node(int id) => SizedBox(
      width: 64,
      child: _Node(byId[id]!, size: 44, selected: id == selected, faded: false, onTap: () => onSelect(id == selected ? null : id)),
    );
    return Semantics(
      label: e.text,
      child: Container(
        padding: const EdgeInsets.fromLTRB(6, 10, 6, 6),
        decoration: BoxDecoration(color: on ? PawColors.tint : PawColors.canvas, borderRadius: BorderRadius.circular(18)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            node(e.animalId),
            Padding(
              padding: const EdgeInsets.only(bottom: 20),
              child: Column(
                children: [
                  Icon(
                    avoid ? CupertinoIcons.xmark_circle_fill : CupertinoIcons.arrow_right,
                    size: 24,
                    color: avoid ? PawColors.amber : PawColors.primary,
                  ),
                  if (e.pending) const Icon(CupertinoIcons.ellipsis, size: 16, color: PawColors.muted),
                ],
              ),
            ),
            node(e.withId!),
          ],
        ),
      ),
    );
  }

  Widget _ring() => LayoutBuilder(
    builder: (context, box) {
      final side = min(box.maxWidth, maxSide);
      final node = side < 420 ? 44.0 : 58.0;
      final label = MediaQuery.textScalerOf(context).scale(22);
      final byId = {for (final d in dogs) d.id: d};
      final linked = {
        for (final e in _edges) ...[e.animalId, e.withId!],
      };
      final order = ringOrder(byId.keys.where(linked.contains), _edges);
      final alone = [
        for (final d in dogs)
          if (!linked.contains(d.id)) d,
      ];
      final r = (side - node - label) / 2 - 4;
      final at = {
        for (final (i, id) in order.indexed)
          id: Offset(side / 2, (side - label) / 2) + Offset.fromDirection(-pi / 2 + i * 2 * pi / order.length, r),
      };
      bool lit(CareRule e) => selected == null || e.animalId == selected || e.withId == selected;
      final bright = {
        for (final e in _edges)
          if (lit(e)) ...[e.animalId, e.withId],
      };
      Widget dogNode(int id) => _Node(
        byId[id]!,
        size: node,
        selected: id == selected,
        faded: selected != null && id != selected && !bright.contains(id),
        onTap: () => onSelect(id == selected ? null : id),
      );
      final ring = Center(
        child: SizedBox.square(
          dimension: side,
          child: Stack(
            children: [
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => onSelect(null),
                  child: CustomPaint(painter: _Lines(_edges, at, lit, Offset(side / 2, (side - label) / 2), node)),
                ),
              ),
              Center(
                child: IgnorePointer(
                  child: SizedBox(width: side * .3, child: center),
                ),
              ),
              for (final id in order)
                Positioned(left: at[id]!.dx - (node + 24) / 2, top: at[id]!.dy - node / 2, width: node + 24, child: dogNode(id)),
            ],
          ),
        ),
      );
      return Column(
        children: [
          if (order.isNotEmpty) ring,
          if (alone.isNotEmpty) ...[
            const Padding(
              padding: EdgeInsets.only(top: 4, bottom: 10),
              child: Text('還沒有關係紀錄', style: TextStyle(fontSize: 14, color: PawColors.muted)),
            ),
            Wrap(
              alignment: WrapAlignment.center,
              runSpacing: 8,
              children: [for (final d in alone) SizedBox(width: node + 24, child: dogNode(d.id))],
            ),
          ],
        ],
      );
    },
  );
}

class _Node extends StatelessWidget {
  const _Node(this.dog, {required this.size, required this.selected, required this.faded, required this.onTap});
  final BasisDog dog;
  final double size;
  final bool selected;
  final bool faded;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: selected,
    label: '${dog.name}${dog.paused ? '，暫停出門' : ''}${dog.seniorOnly ? '，只有資深能帶' : ''}',
    excludeSemantics: true,
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Column(
        children: [
          AnimatedOpacity(
            duration: const Duration(milliseconds: 180),
            opacity: !faded
                ? 1
                : dog.paused
                ? .6
                : .35, // 名字不變淡，還要看得清楚
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Container(
                  width: size,
                  height: size,
                  clipBehavior: Clip.antiAlias,
                  foregroundDecoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: selected
                          ? PawColors.primary
                          : dog.paused
                          ? PawColors.danger
                          : Colors.white,
                      width: selected ? 4 : 3,
                    ),
                  ),
                  decoration: BoxDecoration(shape: BoxShape.circle, color: PawColors.tileFor(dog.id)),
                  child: Padding(
                    padding: EdgeInsets.only(top: size * .16),
                    child: DogAvatar(id: dog.id, size: size),
                  ),
                ),
                if (dog.seniorOnly)
                  const Positioned(
                    right: -4,
                    top: -4,
                    child: CircleAvatar(
                      radius: 11,
                      backgroundColor: PawColors.primary,
                      child: Icon(CupertinoIcons.star_fill, size: 16, color: Colors.white),
                    ),
                  ),
                if (dog.paused)
                  const Positioned(
                    right: -4,
                    bottom: -2,
                    child: CircleAvatar(
                      radius: 11,
                      backgroundColor: PawColors.danger,
                      child: Icon(CupertinoIcons.pause_fill, size: 15, color: Colors.white),
                    ),
                  ),
              ],
            ),
          ),
          DecoratedBox(
            // 線從名字後面穿過時還看得清楚
            decoration: BoxDecoration(color: Colors.white.withValues(alpha: .85), borderRadius: BorderRadius.circular(6)),
            child: Text(
              dog.name,
              maxLines: 1,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: selected
                    ? PawColors.primary
                    : faded
                    ? PawColors.muted
                    : PawColors.ink,
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class _Lines extends CustomPainter {
  _Lines(this.edges, this.at, this.lit, this.middle, this.node);
  final List<CareRule> edges;
  final Map<int, Offset> at;
  final bool Function(CareRule) lit;
  final Offset middle;
  final double node;

  @override
  void paint(Canvas canvas, Size size) {
    for (final e in edges) {
      final a = at[e.animalId], b = at[e.withId];
      if (a == null || b == null) continue;
      final avoid = e.type == RuleType.conflict;
      final color = (avoid ? PawColors.amber : PawColors.primary).withValues(alpha: lit(e) ? 1 : .12);
      final paint = Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.5
        ..strokeCap = StrokeCap.round;
      final bend = Offset.lerp((a + b) / 2, middle, .35)!; // 往圓心彎，不會壓到旁邊的狗
      final whole =
          (Path()
                ..moveTo(a.dx, a.dy)
                ..quadraticBezierTo(bend.dx, bend.dy, b.dx, b.dy))
              .computeMetrics()
              .first;
      final path = whole.extractPath(node / 2 + 4, whole.length - node / 2 - 4); // 停在頭像外緣，變淡時不會穿過臉
      final line = path.computeMetrics().first;
      if (e.pending) {
        for (var d = 0.0; d < line.length; d += 12) {
          canvas.drawPath(line.extractPath(d, d + 5), paint);
        }
      } else {
        canvas.drawPath(path, paint);
      }
      final fill = Paint()..color = color;
      if (avoid) {
        final m = line.getTangentForOffset(line.length / 2)!.position;
        canvas.drawCircle(m, 10, Paint()..color = Colors.white);
        canvas.drawCircle(m, 9, fill);
        final x = Paint()
          ..color = Colors.white
          ..strokeWidth = 2.6
          ..strokeCap = StrokeCap.round;
        canvas.drawLine(m + const Offset(-3.2, -3.2), m + const Offset(3.2, 3.2), x);
        canvas.drawLine(m + const Offset(3.2, -3.2), m + const Offset(-3.2, 3.2), x);
      } else {
        // 箭頭指向陪的狗
        final t = line.getTangentForOffset(line.length)!;
        final v = t.vector / t.vector.distance, n = Offset(-v.dy, v.dx);
        final tip = t.position;
        canvas.drawPath(Path()..addPolygon([tip, tip - v * 13 + n * 7.5, tip - v * 13 - n * 7.5], true), fill);
      }
    }
  }

  @override
  bool shouldRepaint(_Lines old) => true;
}
