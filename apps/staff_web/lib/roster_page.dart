import 'package:flutter/material.dart';
import 'package:paw_core/paw_core.dart';

import 'profile_page.dart';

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
              Wrap(
                spacing: 14,
                runSpacing: 14,
                children: [
                  _Stat('在所', '${dogs.length} 隻', PawColors.blue),
                  if (longest != null) _Stat('等最久，可出門', '${longest.name} ${longest.waitDays} 天', PawColors.lemon),
                  _Stat('暫停出門', '${data.pausedCount} 隻', PawColors.dangerTint),
                ],
              ),
              const SizedBox(height: 20),
              TextField(
                onChanged: (q) => setState(() => _query = q),
                style: const TextStyle(fontSize: 17),
                decoration: const InputDecoration(
                  hintText: '找狗：名字、籠位或編號，例如 0622',
                  prefixIcon: Icon(Icons.search_rounded),
                  filled: true,
                  fillColor: Colors.white,
                  border: OutlineInputBorder(borderRadius: BorderRadius.all(Radius.circular(18)), borderSide: BorderSide.none),
                ),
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
  Widget build(BuildContext context) => Container(
    constraints: const BoxConstraints(minWidth: 170),
    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
    decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(20)),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(fontSize: 14, color: PawColors.ink)),
        Text(value, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
      ],
    ),
  );
}
