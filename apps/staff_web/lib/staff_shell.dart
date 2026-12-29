import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:paw_core/paw_core.dart';

import 'basis_page.dart';
import 'board_page.dart';
import 'case_list_page.dart';
import 'inbox_page.dart';
import 'roster_page.dart';
import 'stool_page.dart';
import 'triage_page.dart';

typedef _Destination = ({IconData icon, String label, Widget page});

/// 選單和版面。看得到哪些頁由角色決定；真正的權限在後端檢查。
class StaffShell extends StatefulWidget {
  const StaffShell({super.key, required this.api, required this.user, required this.openDog});
  final PawApi api;
  final PawUser user;

  /// 急件列要求打開的狗；處理完會清成 null。
  final ValueNotifier<int?> openDog;

  @override
  State<StaffShell> createState() => _StaffShellState();
}

class _StaffShellState extends State<StaffShell> {
  int _at = 0;
  final _dog = ValueNotifier<int?>(null);
  final _case = ValueNotifier<int?>(null);
  final _why = ValueNotifier<int?>(null); // 排班依據正在看哪隻狗

  /// 選單上的數字：還有幾件事等著處理。
  final _todo = ValueNotifier(0);
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    widget.openDog.addListener(_showDog);
    _count();
    _timer = Timer.periodic(const Duration(seconds: 5), (_) => _count());
  }

  void _showDog() {
    final id = widget.openDog.value;
    if (id == null) return;
    widget.openDog.value = null;
    Navigator.of(context).popUntil((r) => r is! PopupRoute); // 對話框開著時先關掉
    _openDog(id);
  }

  Future<void> _count() async {
    try {
      final int n;
      if (widget.user.role == Role.lead) {
        final box = await widget.api.inbox(widget.user.id);
        n = box.rules.length + box.unclear.length;
      } else {
        n = (await widget.api.cases(widget.user.id)).open.length;
      }
      if (mounted) _todo.value = n;
    } on Object {
      // 數字晚一點更新沒關係；連不上時頁面自己會說
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    widget.openDog.removeListener(_showDog);
    _todo.dispose();
    _dog.dispose();
    _case.dispose();
    _why.dispose();
    super.dispose();
  }

  void _openDog(int id) {
    _dog.value = id;
    _go('動物名冊');
  }

  void _openCase(int id) {
    _case.value = id;
    _go('案件');
  }

  void _openBasis(int? dog) {
    _why.value = dog;
    _go('排班依據');
  }

  void _go(String label) => setState(() => _at = _pages.indexWhere((p) => p.label == label));

  late final List<_Destination> _pages = [
    if (widget.user.role == Role.lead) ...[
      (icon: CupertinoIcons.calendar, label: '班表', page: BoardPage(api: widget.api, user: widget.user, onBasis: _openBasis)),
      (
        icon: CupertinoIcons.circle_grid_hex,
        label: '排班依據',
        page: BasisPage(api: widget.api, user: widget.user, dog: _why, onBoard: () => _go('班表'), onDog: _openDog),
      ),
      (icon: CupertinoIcons.checkmark_square, label: '待確認', page: InboxPage(api: widget.api, user: widget.user)),
    ],
    if (widget.user.role == Role.vet) ...[
      (
        icon: CupertinoIcons.bandage,
        label: '案件',
        page: CasesPage(api: widget.api, user: widget.user, open: _case, onDog: _openDog),
      ),
      (icon: CupertinoIcons.camera, label: '便便紀錄', page: StoolPage(api: widget.api, user: widget.user, onCase: _openCase)),
      (icon: CupertinoIcons.list_bullet, label: '分級表', page: TriagePage(api: widget.api, user: widget.user)),
    ],
    (icon: CupertinoIcons.paw, label: '動物名冊', page: RosterPage(api: widget.api, user: widget.user, dog: _dog)),
  ];

  String get _endName => widget.user.role == Role.vet ? '獸醫端' : '管理端';

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: LayoutBuilder(
        builder: (context, box) {
          final page = KeyedSubtree(key: ValueKey(_at), child: _pages[_at].page);
          return box.maxWidth >= 900
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _sideBar(),
                    Expanded(child: page),
                  ],
                )
              : Column(
                  children: [
                    _topBar(),
                    Expanded(child: page),
                  ],
                );
        },
      ),
    ),
  );

  Widget _sideBar() => Container(
    width: 232,
    decoration: const BoxDecoration(
      color: Color(0xFFEDF1F6),
      border: Border(right: BorderSide(color: Color(0x22000000))),
    ),
    padding: const EdgeInsets.all(14),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Row(
          children: [
            DogAvatar(id: 2, size: 40),
            SizedBox(width: 10),
            Expanded(
              child: FittedBox(
                alignment: Alignment.centerLeft,
                fit: BoxFit.scaleDown,
                child: Text('PawPriority', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
              ),
            ),
          ],
        ),
        const SizedBox(height: 28),
        for (var i = 0; i < _pages.length; i++) Padding(padding: const EdgeInsets.only(bottom: 2), child: _item(i)),
        const Spacer(),
        Text(widget.user.name, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
        Text('$_endName・${widget.user.role.label}', style: const TextStyle(fontSize: 14, color: PawColors.muted)),
        const SizedBox(height: 8),
        const Align(alignment: Alignment.centerLeft, child: _SwitchUser()),
      ],
    ),
  );

  Widget _topBar() => Container(
    color: Colors.white,
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
    child: Column(
      children: [
        Row(
          children: [
            const DogAvatar(id: 2, size: 32),
            const SizedBox(width: 8),
            Expanded(
              child: Text('$_endName・${widget.user.name}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
            ),
            const _SwitchUser(),
          ],
        ),
        if (_pages.length > 1)
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(spacing: 2, children: [for (var i = 0; i < _pages.length; i++) IntrinsicWidth(child: _item(i, compact: true))]),
          ),
      ],
    ),
  );

  /// compact：窄畫面不放圖示，四頁才看得到全部。
  Widget _item(int i, {bool compact = false}) {
    final on = i == _at;
    final color = on ? PawColors.primary : PawColors.muted;
    return Semantics(
      selected: on,
      button: true,
      child: Material(
        color: on ? const Color(0x1A0067BD) : Colors.transparent,
        borderRadius: BorderRadius.circular(9),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () {
            _dog.value = _case.value = _why.value = null;
            setState(() => _at = i);
          },
          child: Container(
            constraints: const BoxConstraints(minHeight: 48),
            padding: EdgeInsets.symmetric(horizontal: compact ? 10 : 14, vertical: 10),
            child: Row(
              children: [
                if (!compact) ...[Icon(_pages[i].icon, size: 20, color: color), const SizedBox(width: 10)],
                Expanded(
                  child: Text(
                    _pages[i].label,
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: color),
                  ),
                ),
                if (_pages[i].label == '待確認' || _pages[i].label == '案件')
                  ValueListenableBuilder(
                    valueListenable: _todo,
                    builder: (_, n, _) => n == 0
                        ? const SizedBox.shrink()
                        : Semantics(
                            label: '$n 件待處理',
                            excludeSemantics: true,
                            child: Container(
                              constraints: const BoxConstraints(minWidth: 26),
                              margin: const EdgeInsets.only(left: 8),
                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                              decoration: BoxDecoration(color: PawColors.primary, borderRadius: BorderRadius.circular(13)),
                              child: Text(
                                '$n',
                                textAlign: TextAlign.center,
                                style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: Colors.white),
                              ),
                            ),
                          ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SwitchUser extends StatelessWidget {
  const _SwitchUser();

  @override
  Widget build(BuildContext context) =>
      TextButton.icon(onPressed: () => Navigator.of(context).pop(), icon: const Icon(CupertinoIcons.arrow_right_arrow_left), label: const Text('換身分'));
}
