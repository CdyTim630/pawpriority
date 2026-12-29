import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:paw_core/paw_core.dart';

/// 在狗的輪廓上點傷在哪裡。下面的按鈕是同一件事，給看不懂輪廓、字放大或用讀屏的人。
class BodyPicker extends StatelessWidget {
  const BodyPicker({super.key, required this.value, required this.onPick});
  final WoundPart? value;
  final ValueChanged<WoundPart>? onPick;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      ExcludeSemantics(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: AspectRatio(
            aspectRatio: _width / _height,
            child: LayoutBuilder(
              builder: (_, box) => GestureDetector(
                key: const Key('body'),
                behavior: HitTestBehavior.opaque,
                onTapUp: onPick == null
                    ? null
                    : (d) {
                        final hit = partAt(d.localPosition * (_width / box.maxWidth));
                        if (hit != null) onPick!(hit);
                      },
                child: CustomPaint(painter: _BodyPainter(value)),
              ),
            ),
          ),
        ),
      ),
      const SizedBox(height: 10),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        alignment: WrapAlignment.center,
        children: [
          for (final p in WoundPart.values)
            Semantics(
              inMutuallyExclusiveGroup: true,
              checked: value == p,
              child: CupertinoButton(
                color: value == p ? PawColors.primary : Colors.white,
                disabledColor: value == p ? PawColors.primary : Colors.white,
                borderRadius: BorderRadius.circular(16),
                minimumSize: const Size(48, 48),
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                onPressed: onPick == null ? null : () => onPick!(p),
                child: Text(
                  p.label,
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: value == p ? Colors.white : PawColors.ink),
                ),
              ),
            ),
        ],
      ),
    ],
  );
}

const _width = 340.0, _height = 220.0;

Path _leg(double x) => Path()
  ..addRRect(RRect.fromLTRBAndCorners(x, 128, x + 36, 212, bottomLeft: const Radius.circular(12), bottomRight: const Radius.circular(16)));

/// 後面的畫在上面，點的時候也先算上面的。
final Map<WoundPart, Path> _shapes = {
  WoundPart.tail: Path()
    ..moveTo(82, 74)
    ..cubicTo(50, 78, 44, 54, 34, 26)
    ..cubicTo(30, 14, 12, 18, 14, 34)
    ..cubicTo(18, 68, 34, 92, 58, 100)
    ..cubicTo(56, 118, 62, 138, 88, 140)
    ..close(),
  WoundPart.hind: _leg(74),
  WoundPart.front: _leg(196),
  WoundPart.belly: Path()
    ..moveTo(80, 108)
    ..lineTo(240, 108)
    ..cubicTo(244, 136, 232, 152, 208, 152)
    ..cubicTo(170, 146, 140, 140, 108, 150)
    ..cubicTo(88, 152, 78, 134, 80, 108)
    ..close(),
  WoundPart.back: Path()
    ..moveTo(80, 110)
    ..cubicTo(76, 84, 84, 70, 108, 70)
    ..lineTo(210, 70)
    ..lineTo(238, 110)
    ..close(),
  WoundPart.neck: Path()
    ..moveTo(204, 72)
    ..lineTo(238, 42)
    ..lineTo(270, 84)
    ..lineTo(240, 122)
    ..close(),
  WoundPart.head: Path()
    ..moveTo(236, 50)
    ..cubicTo(236, 20, 284, 12, 296, 40)
    ..cubicTo(306, 50, 330, 50, 330, 66)
    ..cubicTo(330, 84, 304, 88, 280, 88)
    ..cubicTo(250, 88, 236, 72, 236, 50)
    ..close(),
  WoundPart.ear: Path()
    ..moveTo(262, 26)
    ..cubicTo(240, 18, 222, 36, 224, 66)
    ..cubicTo(226, 82, 246, 82, 250, 66)
    ..cubicTo(252, 52, 264, 46, 262, 26)
    ..close(),
};

/// 點到輪廓外一點點，算最近的那一塊；離太遠就不算。
WoundPart? partAt(Offset at) {
  for (final e in _shapes.entries.toList().reversed) {
    if (e.value.contains(at)) return e.key;
  }
  for (final r in const [6.0, 12.0, 18.0]) {
    for (final e in _shapes.entries.toList().reversed) {
      for (final d in const [
        Offset(1, 0),
        Offset(-1, 0),
        Offset(0, 1),
        Offset(0, -1),
        Offset(.7, .7),
        Offset(-.7, .7),
        Offset(.7, -.7),
        Offset(-.7, -.7),
      ]) {
        if (e.value.contains(at + d * r)) return e.key;
      }
    }
  }
  return null;
}

class _BodyPainter extends CustomPainter {
  const _BodyPainter(this.value);
  final WoundPart? value;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / _width);
    final edge = Paint()
      ..color = PawColors.canvas
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4
      ..strokeJoin = StrokeJoin.round;
    // 遠側的腳只是讓它看起來像狗，不能選
    final far = Paint()..color = PawColors.sky.withValues(alpha: .45);
    canvas
      ..drawPath(_leg(112), far)
      ..drawPath(_leg(168), far);
    for (final e in _shapes.entries) {
      canvas
        ..drawPath(e.value, Paint()..color = e.key == value ? PawColors.primary : PawColors.sky)
        ..drawPath(e.value, edge);
    }
    canvas
      ..drawCircle(const Offset(284, 46), 4, Paint()..color = PawColors.ink)
      ..drawCircle(const Offset(326, 60), 5, Paint()..color = PawColors.ink);
  }

  @override
  bool shouldRepaint(_BodyPainter old) => old.value != value;
}
