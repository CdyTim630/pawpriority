import 'package:flutter/material.dart';
import 'package:paw_core/paw_core.dart';

import 'emergency_host.dart';
import 'staff_shell.dart';

void main() => runApp(StaffWeb(api: PawApi()));

class StaffWeb extends StatefulWidget {
  const StaffWeb({super.key, required this.api});
  final PawApi api;

  @override
  State<StaffWeb> createState() => _StaffWebState();
}

class _StaffWebState extends State<StaffWeb> {
  final _user = ValueNotifier<PawUser?>(null);
  final _openDog = ValueNotifier<int?>(null); // 急件列按「看這隻狗」

  @override
  void dispose() {
    _user.dispose();
    _openDog.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PawApp(
    title: 'PawPriority 管理與獸醫',
    web: true,
    builder: (_, child) => EmergencyHost(api: widget.api, user: _user, onDog: (id) => _openDog.value = id, child: child),
    home: IdentityPage(
      api: widget.api,
      plain: true,
      roles: const {Role.lead, Role.vet},
      subtitle: '帶班者進管理端，獸醫進獸醫端',
      onUser: (u) => _user.value = u,
      homeBuilder: (user) => StaffShell(api: widget.api, user: user, openDog: _openDog),
    ),
  );
}
