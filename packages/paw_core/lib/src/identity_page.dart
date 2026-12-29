import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'api.dart';
import 'models.dart';
import 'theme.dart';
import 'widgets.dart';

/// 示範用登入：選一個身分，不用密碼。
class IdentityPage extends StatefulWidget {
  const IdentityPage({
    super.key,
    required this.api,
    required this.roles,
    required this.subtitle,
    required this.homeBuilder,
    this.onUser,
    this.bottomSpace = 24,
    this.plain = false,
  });

  /// 網頁用：不放彩色圓點，分區加小標題。
  final bool plain;
  final PawApi api;
  final Set<Role> roles;
  final String subtitle;
  final Widget Function(PawUser) homeBuilder;

  /// 選了身分時通知；按「換身分」回來時是 null。
  final ValueChanged<PawUser?>? onUser;

  /// 右下角有固定按鈕時，清單最後多留一點空間。
  final double bottomSpace;

  @override
  State<IdentityPage> createState() => _IdentityPageState();
}

class _IdentityPageState extends State<IdentityPage> {
  int _version = 0; // 換了收容所就重新讀名單
  String? _switching;

  Future<(List<PawUser>, List<DemoShelter>)> _load() async {
    final users = await widget.api.demoUsers();
    return (users, await widget.api.demoShelters().catchError((_) => <DemoShelter>[]));
  }

  Future<void> _switch(DemoShelter to) async {
    final ok = await showAdaptiveDialog<bool>(
      context: context,
      builder: (context) => AlertDialog.adaptive(
        title: Text('換成${to.label}收容所？'),
        content: const Text('示範資料會重新開始，剛才的回報和班表會清掉。手機和電腦會一起換。'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('取消')),
          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('換')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _switching = to.size);
    String? problem;
    try {
      await widget.api.resetDemo(to.size);
    } on ApiException catch (e) {
      problem = e.message;
    }
    if (!mounted) return;
    setState(() {
      _switching = null;
      _version++;
      _problem = problem;
    });
  }

  String? _problem;

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.white,
    body: Stack(
      children: [
        if (!widget.plain) const Positioned(top: -50, right: -40, child: _Dot(150, PawColors.lemon)),
        if (!widget.plain) const Positioned(top: 90, left: 28, child: _Dot(30, PawColors.sky)),
        if (!widget.plain) const Positioned(top: 250, left: -22, child: _Dot(48, PawColors.lilac)),
        if (!widget.plain) const Positioned(top: 210, right: 30, child: _Dot(18, PawColors.bright)),
        SafeArea(
          child: Loader(
            key: ValueKey(_version),
            load: _load,
            builder: (context, data) => Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 460),
                child: ListView(
                  shrinkWrap: true,
                  padding: EdgeInsets.fromLTRB(24, 24, 24, widget.bottomSpace),
                  children: [
                    Center(child: DogHero(ids: const [2, 1], size: 150, ring: !widget.plain)),
                    const SizedBox(height: 24),
                    const Text.rich(
                      TextSpan(
                        text: '今天是',
                        children: [
                          TextSpan(
                            text: '哪一位',
                            style: TextStyle(color: PawColors.primary),
                          ),
                          TextSpan(text: '？'),
                        ],
                      ),
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 30, fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      widget.subtitle,
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 16, color: PawColors.muted),
                    ),
                    const SizedBox(height: 20),
                    if (data.$2.isNotEmpty) ...[
                      if (widget.plain) const _Caption('收容所'),
                      Row(
                        spacing: 10,
                        children: [
                          for (final s in data.$2)
                            Expanded(
                              child: _ShelterTile(
                                s,
                                busy: _switching == s.size,
                                onTap: s.current || _switching != null ? null : () => _switch(s),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        _switching != null ? '正在換資料、重新排班…' : _problem ?? '都是虛構的示範資料',
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 14, color: PawColors.muted),
                      ),
                      const SizedBox(height: 16),
                    ],
                    if (widget.plain) const _Caption('身分'),
                    for (final u in data.$1.where((u) => widget.roles.contains(u.role)))
                      _UserTile(user: u, onTap: _switching != null ? null : () => _enter(context, u)),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    ),
  );

  Future<void> _enter(BuildContext context, PawUser u) async {
    widget.onUser?.call(u);
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => widget.homeBuilder(u)));
    widget.onUser?.call(null);
  }
}

class _Caption extends StatelessWidget {
  const _Caption(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(left: 4, bottom: 6),
    child: Text(text, style: const TextStyle(fontSize: 14, color: PawColors.muted)),
  );
}

/// 小型或中型收容所，二選一。
class _ShelterTile extends StatelessWidget {
  const _ShelterTile(this.shelter, {required this.busy, required this.onTap});
  final DemoShelter shelter;
  final bool busy;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: shelter.current,
    child: Material(
      color: shelter.current ? PawColors.tint : Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: shelter.current ? PawColors.primary : const Color(0xFFD9E2EC), width: 2),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text('${shelter.label}收容所', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                  ),
                  if (busy)
                    const SizedBox.square(dimension: 18, child: CircularProgressIndicator.adaptive(strokeWidth: 2))
                  else if (shelter.current)
                    const Icon(CupertinoIcons.checkmark_circle_fill, size: 20, color: PawColors.primary),
                ],
              ),
              const SizedBox(height: 2),
              Text('${shelter.dogs} 隻狗', style: const TextStyle(fontSize: 15)),
              Text('一天 ${shelter.perDay} 位志工', style: const TextStyle(fontSize: 15)),
            ],
          ),
        ),
      ),
    ),
  );
}

class _UserTile extends StatelessWidget {
  const _UserTile({required this.user, required this.onTap});
  final PawUser user;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Semantics(
      button: true,
      child: Material(
        color: PawColors.canvas,
        borderRadius: BorderRadius.circular(18),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                CircleAvatar(
                  radius: 22,
                  backgroundColor: PawColors.tileFor(user.id),
                  child: Text(
                    user.name.characters.last,
                    style: const TextStyle(fontWeight: FontWeight.w800, color: PawColors.ink),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Text(user.name, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                ),
                PawChip(user.senior ? '資深志工' : user.role.label),
                const SizedBox(width: 6),
                const Icon(CupertinoIcons.chevron_forward, color: PawColors.muted),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class _Dot extends StatelessWidget {
  const _Dot(this.size, this.color);
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(shape: BoxShape.circle, color: color),
  );
}
