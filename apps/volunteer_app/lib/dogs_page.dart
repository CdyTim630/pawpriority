import 'package:flutter/cupertino.dart';
import 'package:paw_core/paw_core.dart';

import 'dog_detail_page.dart';
import 'home_page.dart';
import 'ios.dart';

class DogsPage extends StatefulWidget {
  const DogsPage({super.key, required this.api, required this.user, required this.report, required this.changed, this.top, this.leading});
  final PawApi api;
  final PawUser user;
  final OpenReport report;
  final Listenable changed;
  final Widget? top;
  final Widget? leading;

  @override
  State<DogsPage> createState() => _DogsPageState();
}

class _DogsPageState extends State<DogsPage> {
  String _zone = ''; // 空的是全部
  String _query = '';

  @override
  Widget build(BuildContext context) => TabPage(
    title: '認識狗狗',
    leading: widget.leading,
    top: widget.top,
    every: pollEvery,
    trigger: widget.changed,
    load: () => widget.api.bootstrap(widget.user.id),
    slivers: _slivers,
  );

  List<Widget> _slivers(BuildContext context, Bootstrap data, _) {
    final all = data.animals;
    final zones = {for (final a in all) a.zone}.toList()..sort();
    final dogs = [
      for (final a in all)
        if ((_zone.isEmpty || a.zone == _zone) && a.matches(_query)) a,
    ];
    return [
      SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        sliver: SliverList.list(
          children: [
            _Banner(data),
            const SizedBox(height: 16),
            if (all.length > 20) ...[
              CupertinoSearchTextField(
                placeholder: '找狗：名字、籠位或編號',
                style: const TextStyle(fontSize: 17, color: PawColors.ink),
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 13),
                onChanged: (q) => setState(() => _query = q),
              ),
              const SizedBox(height: 12),
            ],
            CupertinoSlidingSegmentedControl<String>(
              groupValue: _zone,
              onValueChanged: (z) => setState(() => _zone = z ?? ''),
              children: {
                '': _segment('全部 ${all.length}'),
                for (final z in zones) z: _segment(zones.length > 3 ? z : '$z 區 ${all.where((a) => a.zone == z).length}'),
              },
            ),
            const SizedBox(height: 16),
            if (dogs.isEmpty) const Text('找不到這隻狗，換個名字或編號試試', style: TextStyle(fontSize: 17, color: PawColors.muted)),
          ],
        ),
      ),
      SliverPadding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        sliver: SliverGrid.builder(
          gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 220,
            mainAxisExtent: 150 + MediaQuery.textScalerOf(context).scale(92),
            mainAxisSpacing: 14,
            crossAxisSpacing: 14,
          ),
          itemCount: dogs.length,
          itemBuilder: (context, i) => DogCard(
            animal: dogs[i],
            onTap: () =>
                Navigator.of(context).push(pushed(DogDetailPage(dogs[i], api: widget.api, user: widget.user, report: widget.report))),
          ),
        ),
      ),
    ];
  }

  Widget _segment(String label) => Container(
    constraints: const BoxConstraints(minHeight: 44),
    alignment: Alignment.center,
    child: FittedBox(
      fit: BoxFit.scaleDown,
      child: Text(label, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
    ),
  );
}

class _Banner extends StatelessWidget {
  const _Banner(this.data);
  final Bootstrap data;

  @override
  Widget build(BuildContext context) => Text(
    data.pausedCount == 0 ? '${data.animals.length} 隻，今天都可以出門' : '${data.animals.length} 隻，其中 ${data.pausedCount} 隻暫停出門',
    style: const TextStyle(fontSize: 17, color: PawColors.muted),
  );
}
