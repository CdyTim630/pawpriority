import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'dog_avatar.dart';
import 'models.dart';
import 'polled.dart';
import 'theme.dart';

/// 圓形底襯加外圈，放一隻或兩隻狗。
class DogHero extends StatelessWidget {
  const DogHero({super.key, required this.ids, this.size = 220, this.ring = true});
  final bool ring;
  final List<int> ids;
  final double size;

  @override
  Widget build(BuildContext context) {
    final pair = ids.length > 1;
    final dog = size * (pair ? .48 : .78);
    return SizedBox.square(
      dimension: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: ring ? Border.all(color: PawColors.sky, width: 3) : null,
            ),
            child: SizedBox.square(dimension: size),
          ),
          Container(
            width: size * .88,
            height: size * .88,
            decoration: const BoxDecoration(shape: BoxShape.circle, color: PawColors.bright),
          ),
          Positioned(
            bottom: size * .06,
            child: ClipPath(
              clipper: _BowlClipper(size * .88),
              child: SizedBox(
                // 兩隻時只重疊耳朵，臉不互相擋，也不會被圓邊裁到
                width: pair ? dog * 1.72 : dog,
                height: dog,
                child: Stack(
                  children: [
                    for (final (i, id) in ids.indexed)
                      Positioned(
                        left: i * dog * .72,
                        child: DogAvatar(id: id, size: dog),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 只裁掉超出圓形底部的身體，頭和耳朵可以突出圓外。
class _BowlClipper extends CustomClipper<Path> {
  const _BowlClipper(this.diameter);
  final double diameter;

  @override
  Path getClip(Size size) {
    final r = diameter / 2, center = Offset(size.width / 2, size.height - r);
    return Path()
      ..addOval(Rect.fromCircle(center: center, radius: r))
      ..addRect(Rect.fromLTRB(0, -50, size.width, center.dy));
  }

  @override
  bool shouldReclip(_BowlClipper old) => old.diameter != diameter;
}

class PawChip extends StatelessWidget {
  const PawChip(this.label, {super.key, this.color = PawColors.tint, this.textColor = PawColors.primary, this.icon});

  const PawChip.paused({super.key})
    : label = '暫停出門',
      color = PawColors.dangerTint,
      textColor = PawColors.danger,
      icon = CupertinoIcons.pause_circle_fill;

  final String label;
  final Color color;
  final Color textColor;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
    decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(99)),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[Icon(icon, size: 15, color: textColor), const SizedBox(width: 4)],
        Flexible(
          child: Text(
            label,
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: textColor),
          ),
        ),
      ],
    ),
  );
}

/// 狗的卡片。
class DogCard extends StatelessWidget {
  const DogCard({super.key, required this.animal, this.onTap});
  final Animal animal;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final a = animal;
    return Material(
      color: Colors.white,
      borderRadius: pawRadius,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Container(
                  width: double.infinity,
                  decoration: BoxDecoration(color: PawColors.tileFor(a.id), borderRadius: BorderRadius.circular(18)),
                  child: Stack(
                    children: [
                      Positioned.fill(
                        top: 10,
                        child: FittedBox(
                          alignment: Alignment.bottomCenter,
                          child: DogAvatar(id: a.id),
                        ),
                      ),
                      if (a.paused) const Positioned(top: 8, left: 8, child: PawChip.paused()),
                    ],
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(6, 10, 6, 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    DogName(a),
                    const SizedBox(height: 2),
                    Text(
                      a.waitDays == null ? '${a.cage} 籠・${a.sexLabel}' : '${a.cage} 籠・等了 ${a.waitDays} 天',
                      style: const TextStyle(fontSize: 14, color: PawColors.muted),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 名字和收容編號。畫面上認狗一律用這兩個，不顯示程式用的 id。
class DogName extends StatelessWidget {
  const DogName(this.animal, {super.key, this.size = 18});
  final Animal animal;
  final double size;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        animal.name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: size, fontWeight: FontWeight.w800),
      ),
      ShelterTag(animal.shelterNo, size: size >= 28 ? 16 : 13),
    ],
  );
}

/// 收容編號，畫成項圈上的吊牌。放不下時縮小，不截斷。
class ShelterTag extends StatelessWidget {
  const ShelterTag(this.no, {super.key, this.size = 13});
  final String no;
  final double size;

  @override
  Widget build(BuildContext context) => no.isEmpty
      ? const SizedBox.shrink()
      : FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Container(
            margin: const EdgeInsets.symmetric(vertical: 3),
            padding: EdgeInsets.fromLTRB(size * .5, 2, size * .65, 2),
            decoration: BoxDecoration(
              color: PawColors.canvas,
              border: Border.all(color: const Color(0xFFD5DEEA)),
              borderRadius: BorderRadius.horizontal(left: Radius.circular(size), right: Radius.circular(size * .4)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: size * .45,
                  height: size * .45,
                  decoration: BoxDecoration(
                    color: Colors.white,
                    shape: BoxShape.circle,
                    border: Border.all(color: PawColors.muted, width: 1.2),
                  ),
                ),
                SizedBox(width: size * .4),
                Text(
                  no,
                  semanticsLabel: '編號 $no',
                  style: TextStyle(
                    fontSize: size,
                    fontWeight: FontWeight.w600,
                    color: PawColors.muted,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ),
        );
}

/// 讀取中、失敗可重試、成功三種狀態。
class Loader<T> extends StatefulWidget {
  const Loader({super.key, required this.load, required this.builder});
  final Future<T> Function() load;
  final Widget Function(BuildContext, T) builder;

  @override
  State<Loader<T>> createState() => _LoaderState<T>();
}

class _LoaderState<T> extends State<Loader<T>> {
  late Future<T> _future = widget.load();

  @override
  Widget build(BuildContext context) => FutureBuilder<T>(
    future: _future,
    builder: (context, snap) {
      if (snap.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator.adaptive());
      if (snap.hasError) {
        return LoadError(
          snap.error!,
          onRetry: () => setState(() {
            _future = widget.load();
          }),
        );
      }
      return widget.builder(context, snap.data as T);
    },
  );
}

/// 主辦方要求的聲明，原文照放。獸醫端和所有顯示傷病級別的畫面都要有。
class VetDisclaimer extends StatelessWidget {
  const VetDisclaimer({super.key});

  static const text =
      '本作品提供之資訊僅供輔助參考，不能取代獸醫師之診斷、治療或專業建議。'
      '貓犬之健康與營養需求可能因個體狀況而異，如有健康疑慮或需要調整飲食與照護方式，請諮詢合格獸醫師。';

  @override
  Widget build(BuildContext context) => const Text(text, style: TextStyle(fontSize: 14, height: 1.5, color: Color(0xFF3F4F63)));
}
