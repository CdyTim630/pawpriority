import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:paw_core/paw_core.dart';

const emergencyPollEvery = Duration(seconds: 3);

/// 急件警示。蓋在所有頁面和對話框上面。有人按「我來處理」後縮成一條，獸醫看完才消失。只有帶班者看得到。
class EmergencyHost extends StatefulWidget {
  const EmergencyHost({super.key, required this.api, required this.user, required this.onDog, required this.child});
  final PawApi api;
  final ValueNotifier<PawUser?> user;
  final ValueChanged<int> onDog;
  final Widget child;

  @override
  State<EmergencyHost> createState() => _EmergencyHostState();
}

class _EmergencyHostState extends State<EmergencyHost> {
  Timer? _timer;
  List<EmergencyAlert> _alerts = const [];
  List<EmergencyAlert> _handling = const [];
  Hospital? _hospital; // 最近、現在有開的
  int _failures = 0;
  int _latest = 0;
  bool _loading = false;
  final _acking = <int>{};
  String? _ackError;

  @override
  void initState() {
    super.initState();
    widget.user.addListener(_switchUser);
  }

  @override
  void dispose() {
    _timer?.cancel();
    widget.user.removeListener(_switchUser);
    super.dispose();
  }

  void _switchUser() {
    _timer?.cancel();
    _latest++; // 前一個人的結果不要了
    _loading = false;
    setState(() {
      _alerts = _handling = const [];
      _failures = 0;
      _ackError = null;
    });
    if (widget.user.value?.role != Role.lead) return;
    _refresh();
    _timer = Timer.periodic(emergencyPollEvery, (_) {
      if (!_loading) _refresh();
    });
  }

  Future<void> _refresh() async {
    final u = widget.user.value;
    if (u == null) return;
    final mine = ++_latest;
    _loading = true;
    List<EmergencyAlert>? got, handling;
    try {
      got = await widget.api.emergencies(u.id, acked: false);
      handling = await widget.api.emergencies(u.id, acked: true);
    } on Object {
      // 沒拿到的就留著舊的
    }
    if (_hospital == null && (handling?.isNotEmpty ?? false)) {
      try {
        final places = (await widget.api.bootstrap(u.id)).places;
        _hospital = places.nearest(places.now).first.hospital;
      } on Object {
        // 下次更新再拿
      }
    }
    if (!mounted || mine != _latest) return;
    _loading = false;
    setState(() {
      if (handling != null) _handling = [...handling.where((a) => !a.withdrawn && a.progress != null)];
      if (got == null) {
        _failures++; // 舊的警示留著
      } else {
        _failures = 0;
        _alerts = [...got.where((a) => !a.withdrawn), ...got.where((a) => a.withdrawn)]; // 按錯的排後面
      }
    });
  }

  Future<void> _ack(EmergencyAlert a) async {
    setState(() {
      _acking.add(a.id);
      _ackError = null;
    });
    try {
      await widget.api.ackEmergency(widget.user.value!.id, a.id);
      if (mounted) await _refresh();
    } on ApiException catch (e) {
      _ackError = '沒有送出，請再按一次。${e.message}';
    }
    if (mounted) setState(() => _acking.remove(a.id));
  }

  @override
  Widget build(BuildContext context) => Column(
    children: [
      if (_alerts.isNotEmpty) _banner(context),
      for (final a in _handling) _HandlingBar(a, key: ValueKey(a.id), hospital: _hospital, onDog: widget.onDog),
      if (_failures >= 2)
        const Material(
          color: PawColors.canvas,
          child: Padding(
            padding: EdgeInsets.all(12),
            child: NoticeBar(icon: CupertinoIcons.wifi_slash, text: '連不上伺服器，現在收不到急件通知，請留意值班電話。', color: PawColors.lemon),
          ),
        ),
      // 自成一個範圍，頁面的遮蔽才不會讓報讀跳過上面的急件
      Expanded(child: Semantics(container: true, child: widget.child)),
    ],
  );

  Widget _banner(BuildContext context) => Semantics(
    liveRegion: true,
    child: Material(
      color: _alerts.every((a) => a.withdrawn) ? PawColors.lemon : PawColors.danger,
      child: SafeArea(
        bottom: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.5),
          child: ListView.separated(
            shrinkWrap: true,
            itemCount: _alerts.length + (_ackError == null ? 0 : 1),
            separatorBuilder: (_, _) => const Divider(color: Colors.white38, height: 1),
            itemBuilder: (_, i) => i < _alerts.length
                ? ColoredBox(
                    color: _alerts[i].withdrawn ? PawColors.lemon : PawColors.danger,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(24, 14, 24, 14),
                      child: _AlertRow(
                        _alerts[i],
                        onDog: widget.onDog,
                        onAck: _acking.contains(_alerts[i].id) ? null : () => _ack(_alerts[i]),
                      ),
                    ),
                  )
                : ColoredBox(
                    color: PawColors.danger,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(24, 10, 24, 14),
                      child: Text(_ackError!, style: const TextStyle(fontSize: 16, color: Colors.white)),
                    ),
                  ),
          ),
        ),
      ),
    ),
  );
}

/// 有人接手後的一條，不擋住其他工作。下一步要打的電話都留著。
class _HandlingBar extends StatefulWidget {
  const _HandlingBar(this.alert, {super.key, required this.hospital, required this.onDog});
  final EmergencyAlert alert;
  final Hospital? hospital;
  final ValueChanged<int> onDog;

  @override
  State<_HandlingBar> createState() => _HandlingBarState();
}

class _HandlingBarState extends State<_HandlingBar> {
  /// 示範模式不真的撥號。
  String? _called;

  Widget _call(String who) => OutlinedButton.icon(
    style: OutlinedButton.styleFrom(
      backgroundColor: Colors.white,
      foregroundColor: PawColors.danger,
      side: const BorderSide(color: PawColors.danger),
      minimumSize: const Size(48, 48),
      textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
    ),
    onPressed: () => setState(() => _called = who),
    icon: const Icon(CupertinoIcons.phone_fill, size: 18),
    label: Text('打給$who'),
  );

  /// 通報、接手、看診、看完，走到哪一步。
  Widget _steps(EmergencyAlert a) {
    final step = switch (a.caseStatus) {
      'waiting' => 2,
      _ => 3,
    };
    return Wrap(
      spacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final (i, s) in [
          '${a.userNames.first}通報',
          '${a.ackedBy}接手',
          a.caseStatus == 'at_hospital' ? '在外院' : '獸醫看診',
          '看完',
        ].indexed) ...[
          if (i > 0) const Icon(CupertinoIcons.chevron_forward, size: 18, color: PawColors.muted),
          Icon(
            i < step ? CupertinoIcons.checkmark_circle_fill : CupertinoIcons.circle,
            size: 17,
            color: i < step ? PawColors.danger : PawColors.muted,
          ),
          Text(
            s,
            style: TextStyle(
              fontSize: 15,
              fontWeight: i < step ? FontWeight.w700 : FontWeight.w400,
              color: i < step ? PawColors.ink : PawColors.muted,
            ),
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.alert;
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          ['${a.dog?.name ?? '還不知道哪一隻'}急件（${a.time}）', ...a.symptoms, ?a.progress].join('・'),
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: PawColors.danger),
        ),
        Text(
          _called == null ? '先問志工狀況；獸醫趕不上就送醫院。' : '示範：會撥給$_called',
          style: TextStyle(fontSize: 15, fontWeight: _called == null ? FontWeight.w400 : FontWeight.w800, color: PawColors.ink),
        ),
        const SizedBox(height: 4),
        _steps(a),
      ],
    );
    final actions = Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (a.dog case final dog?)
          TextButton(
            style: TextButton.styleFrom(minimumSize: const Size(48, 48), foregroundColor: PawColors.danger),
            onPressed: () => widget.onDog(dog.id),
            child: const Text('看這隻狗', style: TextStyle(fontSize: 16)),
          ),
        _call(a.userNames.first),
        if (widget.hospital case final h?) _call(h.name),
      ],
    );
    return Material(
      color: PawColors.dangerTint,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 10),
        child: LayoutBuilder(
          builder: (_, box) => box.maxWidth < 820
              ? Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 8, children: [text, actions])
              : Row(
                  spacing: 14,
                  children: [
                    const Icon(CupertinoIcons.exclamationmark_octagon_fill, size: 26, color: PawColors.danger),
                    Expanded(child: text),
                    actions,
                  ],
                ),
        ),
      ),
    );
  }
}

class _AlertRow extends StatefulWidget {
  const _AlertRow(this.alert, {required this.onAck, required this.onDog});
  final EmergencyAlert alert;
  final ValueChanged<int> onDog;
  final VoidCallback? onAck;

  @override
  State<_AlertRow> createState() => _AlertRowState();
}

class _AlertRowState extends State<_AlertRow> {
  /// 示範模式不真的撥號。
  bool _called = false;

  EmergencyAlert get alert => widget.alert;
  VoidCallback? get onAck => widget.onAck;

  /// 志工說按錯了，不是紅色。帶班者可能已經去找人，所以還是要按一下才消失。
  Widget _withdrawn() => Row(
    children: [
      const Icon(CupertinoIcons.arrow_uturn_left, size: 28),
      const SizedBox(width: 16),
      Expanded(
        child: Text(
          '${alert.userNames.join('、')}按錯了，不是急件（${alert.time}）',
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
        ),
      ),
      const SizedBox(width: 16),
      FilledButton(onPressed: onAck, child: const Text('知道了')),
    ],
  );

  @override
  Widget build(BuildContext context) {
    if (alert.withdrawn) return _withdrawn();
    final dog = alert.dog;
    final text = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          dog == null ? '急件・還不知道是哪一隻狗' : '急件・${dog.name}（${dog.cage} 籠）',
          style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: Colors.white),
        ),
        const SizedBox(height: 2),
        Text(
          '${dog == null || dog.shelterNo.isEmpty ? '' : '編號 ${dog.shelterNo}・'}${alert.userNames.join('、')} ${alert.time} 通報'
          '${alert.symptoms.isEmpty ? '' : '・${alert.symptoms.join('、')}'}',
          style: const TextStyle(fontSize: 17, color: Colors.white),
        ),
        Text(
          alert.quotes.isEmpty ? '還沒說明狀況，請直接聯絡志工' : alert.quotes.map((q) => '「$q」').join(' '),
          style: const TextStyle(fontSize: 17, color: Colors.white),
        ),
        Text(
          _called ? '示範：會撥給${alert.userNames.first}' : 'AI 整理只供參考，不能取代獸醫判斷',
          style: TextStyle(fontSize: 14, fontWeight: _called ? FontWeight.w800 : FontWeight.w400, color: Colors.white),
        ),
      ],
    );
    final plain = OutlinedButton.styleFrom(
      foregroundColor: Colors.white,
      side: const BorderSide(color: Colors.white70),
      minimumSize: const Size(64, 56),
      textStyle: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
    );
    final button = FilledButton(
      style: FilledButton.styleFrom(
        backgroundColor: Colors.white,
        foregroundColor: PawColors.danger,
        disabledBackgroundColor: Colors.white70,
      ),
      onPressed: onAck,
      child: Text(onAck == null ? '送出中…' : '我來處理', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
    );
    final more = [
      if (dog != null) OutlinedButton(style: plain, onPressed: () => widget.onDog(dog.id), child: const Text('看這隻狗')),
      OutlinedButton.icon(
        style: plain,
        onPressed: () => setState(() => _called = true),
        icon: const Icon(CupertinoIcons.phone_fill, size: 20),
        label: Text('打給${alert.userNames.first}'),
      ),
    ];
    return LayoutBuilder(
      builder: (context, box) => box.maxWidth < 620
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                text,
                const SizedBox(height: 12),
                button,
                const SizedBox(height: 8),
                Wrap(spacing: 8, runSpacing: 8, children: more),
              ],
            )
          : Row(
              children: [
                const Icon(CupertinoIcons.exclamationmark_octagon_fill, color: Colors.white, size: 40),
                const SizedBox(width: 16),
                Expanded(child: text),
                const SizedBox(width: 16),
                Wrap(spacing: 10, runSpacing: 8, children: [...more, button]),
              ],
            ),
    );
  }
}
