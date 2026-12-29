import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:paw_core/paw_core.dart';

import 'profile_page.dart';
import 'section.dart';

/// 動物名冊。管理端和獸醫端共用。
class RosterPage extends StatelessWidget {
  const RosterPage({super.key, required this.api, required this.user, required this.dog});
  final PawApi api;
  final PawUser user;

  /// 目前打開的身分卡；null 是名冊。
  final ValueNotifier<int?> dog;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: dog,
    builder: (_, id, _) => id == null
        ? Polled(
            every: const Duration(seconds: 3),
            load: () => api.bootstrap(user.id),
            builder: (_, data, _) => _Roster(data, onOpen: (id) => dog.value = id),
          )
        : ProfilePage(api: api, user: user, dogId: id, onBack: () => dog.value = null, onOpen: (id) => dog.value = id),
  );
}

class _Roster extends StatefulWidget {
  const _Roster(this.data, {required this.onOpen});
  final Bootstrap data;
  final ValueChanged<int> onOpen;

  @override
  State<_Roster> createState() => _RosterState();
}

class _RosterState extends State<_Roster> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final data = widget.data;
    final dogs = [...data.animals]..sort((a, b) => (b.waitDays ?? 0).compareTo(a.waitDays ?? 0));
    final longest = dogs.where((d) => !d.paused).firstOrNull;
    final shown = dogs.where((d) => d.matches(_query)).toList();
    return CustomScrollView(
      key: const PageStorageKey('roster'), // 看完身分卡回來，停在原本的位置
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(28, 28, 28, 20),
          sliver: SliverList.list(
            children: [
              const Text('動物名冊', style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800)),
              const SizedBox(height: 4),
              Text('${data.shelterName}・等最久的在前面，點一隻看身分卡', style: const TextStyle(fontSize: 16, color: PawColors.muted)),
              const SizedBox(height: 20),
              Container(
                decoration: cardDecoration,
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
                child: Wrap(
                  spacing: 48,
                  runSpacing: 12,
                  children: [
                    _Stat('在所', '${dogs.length} 隻', PawColors.ink),
                    if (longest != null) _Stat('等最久，可出門', '${longest.name} ${longest.waitDays} 天', PawColors.ink),
                    _Stat('暫停出門', '${data.pausedCount} 隻', PawColors.danger),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: DogSearch(hint: '找狗：名字、籠位或編號', onChanged: (q) => setState(() => _query = q)),
              ),
              if (shown.isEmpty)
                const Padding(
                  padding: EdgeInsets.only(top: 20),
                  child: Text('找不到這隻狗，換個名字或編號試試', style: TextStyle(fontSize: 17, color: PawColors.muted)),
                ),
            ],
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 28),
          sliver: SliverGrid.builder(
            gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 230,
              mainAxisExtent: 150 + MediaQuery.textScalerOf(context).scale(92),
              mainAxisSpacing: 16,
              crossAxisSpacing: 16,
            ),
            itemCount: shown.length,
            itemBuilder: (_, i) => DogCard(animal: shown[i], onTap: () => widget.onOpen(shown[i].id)),
          ),
        ),
        SliverPadding(
          padding: const EdgeInsets.all(28),
          sliver: SliverToBoxAdapter(child: data.user.role == Role.vet ? const VetDisclaimer() : null),
        ),
      ],
    );
  }
}

class _Stat extends StatelessWidget {
  const _Stat(this.label, this.value, this.color);
  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label, style: const TextStyle(fontSize: 13, color: PawColors.muted)),
      Text(
        value,
        style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700, color: color),
      ),
    ],
  );
}
