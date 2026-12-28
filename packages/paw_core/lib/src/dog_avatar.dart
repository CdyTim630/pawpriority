import 'package:flutter/material.dart';

/// 每隻狗的長相由 id 決定，示範用；正式版換成真的照片。
class DogAvatar extends StatelessWidget {
  const DogAvatar({super.key, required this.id, this.size = 96});
  final int id;
  final double size;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: CustomPaint(size: Size.square(size), painter: _DogPainter(_looks[(id - 1) % _looks.length])),
  );
}

typedef _Look = ({Color coat, Color ear, Color? patch, bool pointy, Color collar});

const _looks = <_Look>[
  (coat: Color(0xFF3B3B42), ear: Color(0xFF26262B), patch: null, pointy: false, collar: Color(0xFF73C3FF)), // 小黑
  (coat: Color(0xFFF2C077), ear: Color(0xFFB8733A), patch: null, pointy: false, collar: Color(0xFF0074D1)), // 布丁
  (coat: Color(0xFFA9703F), ear: Color(0xFF7A4B25), patch: Color(0xFFF6E7D3), pointy: true, collar: Color(0xFF3FA66B)), // 阿福
  (coat: Color(0xFFF7DFA6), ear: Color(0xFFE2B963), patch: null, pointy: true, collar: Color(0xFF8B6FE8)), // 小米
  (coat: Color(0xFFFFFFFF), ear: Color(0xFF8A5A34), patch: Color(0xFFB98456), pointy: false, collar: Color(0xFF0795FF)), // 大雄
  (coat: Color(0xFFDDB892), ear: Color(0xFFB98B62), patch: null, pointy: false, collar: Color(0xFFFFB23F)), // 奶茶
  (coat: Color(0xFFFFFFFF), ear: Color(0xFFE9E4DC), patch: null, pointy: true, collar: Color(0xFF0074D1)), // 小白
  (coat: Color(0xFFFFFFFF), ear: Color(0xFF45454C), patch: Color(0xFF5A5A62), pointy: false, collar: Color(0xFFFFB23F)), // 豆豆
  (coat: Color(0xFFE8A64C), ear: Color(0xFFC47F28), patch: Color(0xFFFFF1DC), pointy: true, collar: Color(0xFF0795FF)), // 阿財
  (coat: Color(0xFFC46F42), ear: Color(0xFF94492A), patch: null, pointy: false, collar: Color(0xFF3FA66B)), // 妞妞
  (coat: Color(0xFF4A4148), ear: Color(0xFF2F282D), patch: Color(0xFFC98D5A), pointy: true, collar: Color(0xFF8B6FE8)), // 黑妞
  (coat: Color(0xFFF0933F), ear: Color(0xFFC76A1C), patch: Color(0xFFFFFFFF), pointy: true, collar: Color(0xFF3FA66B)), // 旺財
];

class _DogPainter extends CustomPainter {
  const _DogPainter(this.look);
  final _Look look;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 100);
    Paint fill(Color c) => Paint()..color = c;
    final dark = look.coat.computeLuminance() < 0.12;
    final line = fill(dark ? const Color(0xFF15151A) : const Color(0xFF2B2422));
    final muzzle = fill(dark ? const Color(0xFF6A646C) : const Color(0xFFFFF8EE));

    // 身體與項圈
    canvas.drawPath(
      Path()
        ..moveTo(20, 100)
        ..cubicTo(20, 80, 34, 72, 50, 72)
        ..cubicTo(66, 72, 80, 80, 80, 100)
        ..close(),
      fill(look.coat),
    );
    canvas.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(31, 74, 38, 7), const Radius.circular(4)), fill(look.collar));
    canvas.drawCircle(const Offset(50, 84), 4.5, fill(const Color(0xFFFFD257)));

    Path ear(double s) {
      double x(double v) => 50 + (v - 50) * s;
      return look.pointy
          ? (Path()
              ..moveTo(x(24), 40)
              ..quadraticBezierTo(x(17), 16, x(23), 9)
              ..quadraticBezierTo(x(38), 13, x(46), 27)
              ..close())
          : (Path()
              ..moveTo(x(32), 23)
              ..cubicTo(x(14), 20, x(7), 40, x(12), 58)
              ..cubicTo(x(15), 68, x(27), 64, x(29), 50)
              ..close());
    }

    if (look.pointy) {
      canvas.drawPath(ear(1), fill(look.ear));
      canvas.drawPath(ear(-1), fill(look.ear));
    }
    // 頭
    final head = Path()..addRRect(RRect.fromRectAndRadius(const Rect.fromLTWH(20, 18, 60, 60), const Radius.circular(29)));
    canvas.drawPath(head, fill(look.coat));
    if (look.patch case final patch?) {
      canvas.save();
      canvas.clipPath(head);
      look.pointy
          ? canvas.drawOval(const Rect.fromLTWH(43, 10, 14, 44), fill(patch))
          : canvas.drawOval(const Rect.fromLTWH(53, 24, 26, 30), fill(patch));
      canvas.restore();
    }
    if (!look.pointy) {
      canvas.drawPath(ear(1), fill(look.ear));
      canvas.drawPath(ear(-1), fill(look.ear));
    }
    // 臉
    canvas.drawOval(const Rect.fromLTWH(33, 48, 34, 27), muzzle);
    for (final x in const [38.0, 62.0]) {
      canvas.drawCircle(Offset(x, 44), 4.6, dark ? fill(Colors.white) : line);
      canvas.drawCircle(Offset(x, 44), dark ? 3.4 : 0, line);
      canvas.drawCircle(Offset(x + 1.4, 42.4), 1.4, fill(Colors.white));
    }
    canvas.drawOval(const Rect.fromLTWH(44, 51, 12, 8.5), line);
    canvas.drawPath(
      Path()
        ..moveTo(46, 66)
        ..quadraticBezierTo(50, 77, 54, 66)
        ..close(),
      fill(const Color(0xFFFF8E8E)),
    );
    canvas.drawPath(
      Path()
        ..moveTo(41, 64)
        ..quadraticBezierTo(46, 69, 50, 64)
        ..quadraticBezierTo(54, 69, 59, 64)
        ..moveTo(50, 59)
        ..lineTo(50, 64),
      Paint()
        ..color = line.color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_DogPainter old) => old.look != look;
}
