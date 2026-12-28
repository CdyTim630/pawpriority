import 'package:flutter/material.dart';
import 'package:paw_core/paw_core.dart';

/// 白色卡片，上面一行標題和說明。
class Section extends StatelessWidget {
  const Section({super.key, required this.title, this.hint, required this.child});
  final String title;
  final String? hint;
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(20),
    decoration: const BoxDecoration(color: Colors.white, borderRadius: pawRadius),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
        if (hint != null) ...[const SizedBox(height: 2), Text(hint!, style: const TextStyle(fontSize: 14, color: PawColors.muted))],
        const SizedBox(height: 14),
        child,
      ],
    ),
  );
}

/// 寬的時候左右兩欄，窄的時候上下排。
class TwoColumns extends StatelessWidget {
  const TwoColumns({super.key, required this.left, required this.right, this.leftFlex = 1, this.rightFlex = 1});
  final Widget left;
  final Widget right;
  final int leftFlex;
  final int rightFlex;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (_, box) => box.maxWidth >= 760
        ? Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 16,
            children: [
              Expanded(flex: leftFlex, child: left),
              Expanded(flex: rightFlex, child: right),
            ],
          )
        : Column(spacing: 16, children: [left, right]),
  );
}

/// 小方塊裡的一隻狗。
class DogTile extends StatelessWidget {
  const DogTile(this.id, {super.key, this.size = 48});
  final int id;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    padding: EdgeInsets.only(top: size / 12),
    decoration: BoxDecoration(color: PawColors.tileFor(id), borderRadius: BorderRadius.circular(size * .28)),
    child: FittedBox(
      alignment: Alignment.bottomCenter,
      child: DogAvatar(id: id),
    ),
  );
}

/// 項目很多時先列前幾個，按一下再看全部。
class ShowMore extends StatefulWidget {
  const ShowMore({super.key, required this.total, this.first = 12, required this.unit, required this.builder});
  final int total;
  final int first;
  final String unit;

  /// 給要顯示幾個。
  final Widget Function(int count) builder;

  @override
  State<ShowMore> createState() => _ShowMoreState();
}

class _ShowMoreState extends State<ShowMore> {
  bool _all = false;

  @override
  Widget build(BuildContext context) {
    final many = widget.total > widget.first + 3; // 只多幾個就直接列完
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        widget.builder(many && !_all ? widget.first : widget.total),
        if (many)
          TextButton.icon(
            style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
            onPressed: () => setState(() => _all = !_all),
            icon: Icon(_all ? Icons.expand_less_rounded : Icons.expand_more_rounded),
            label: Text(_all ? '收起來' : '看全部 ${widget.total} ${widget.unit}', style: const TextStyle(fontSize: 16)),
          ),
      ],
    );
  }
}

/// 找狗的輸入框。
class DogSearch extends StatelessWidget {
  const DogSearch({super.key, required this.onChanged, this.hint = '找狗：名字、籠位或編號'});
  final ValueChanged<String> onChanged;
  final String hint;

  @override
  Widget build(BuildContext context) => TextField(
    onChanged: onChanged,
    style: const TextStyle(fontSize: 16),
    decoration: InputDecoration(
      hintText: hint,
      prefixIcon: const Icon(Icons.search_rounded),
      filled: true,
      fillColor: PawColors.canvas,
      border: const OutlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(16)), borderSide: BorderSide.none),
    ),
  );
}

/// 從名冊選一隻狗。狗多的時候可以打字找。
Future<int?> pickDog(BuildContext context, List<Animal> dogs, String title) =>
    showDialog<int>(context: context, builder: (_) => _PickDog(dogs, title));

class _PickDog extends StatefulWidget {
  const _PickDog(this.dogs, this.title);
  final List<Animal> dogs;
  final String title;

  @override
  State<_PickDog> createState() => _PickDogState();
}

class _PickDogState extends State<_PickDog> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final shown = widget.dogs.where((d) => d.matches(_query)).toList();
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 420,
        height: 480,
        child: Column(
          children: [
            if (widget.dogs.length > 12) ...[DogSearch(onChanged: (q) => setState(() => _query = q)), const SizedBox(height: 10)],
            Expanded(
              child: shown.isEmpty
                  ? const Text('找不到這隻狗，換個名字或編號試試', style: TextStyle(fontSize: 16, color: PawColors.muted))
                  : ListView.builder(
                      itemCount: shown.length,
                      itemBuilder: (context, i) => InkWell(
                        borderRadius: BorderRadius.circular(14),
                        onTap: () => Navigator.of(context).pop(shown[i].id),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
                          child: Row(
                            children: [
                              DogTile(shown[i].id),
                              const SizedBox(width: 12),
                              Flexible(child: DogName(shown[i])),
                            ],
                          ),
                        ),
                      ),
                    ),
            ),
          ],
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消'))],
    );
  }
}
