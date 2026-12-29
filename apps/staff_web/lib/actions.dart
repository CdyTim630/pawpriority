import 'dart:async';

import 'package:flutter/material.dart';
import 'package:paw_core/paw_core.dart';

/// 按鈕動作共用的流程：執行期間鎖住所有按鈕，不管成功失敗都重新讀取，再顯示結果。
mixin PageActions<W extends StatefulWidget> on State<W> {
  bool busy = false;

  Future<void> reload();

  Future<void> run(Future<void> Function() action, {String? done}) async {
    setState(() => busy = true);
    String? message = done;
    try {
      await action();
    } on ApiException catch (e) {
      message = [e.message, ...e.details].join('\n');
    }
    await reload();
    if (!mounted) return;
    setState(() => busy = false);
    if (message != null) {
      showNotice(context, message);
    }
  }
}

OverlayEntry? _shown;

/// 上方置中的通知，4 秒後收起，點一下可以先收。
void showNotice(BuildContext context, String text) {
  if (_shown?.mounted ?? false) _shown!.remove();
  late final OverlayEntry entry;
  entry = OverlayEntry(
    builder: (_) => _Notice(
      text,
      onDone: () {
        if (entry.mounted) entry.remove();
      },
    ),
  );
  _shown = entry;
  Overlay.of(context, rootOverlay: true).insert(entry);
}

class _Notice extends StatefulWidget {
  const _Notice(this.text, {required this.onDone});
  final String text;
  final VoidCallback onDone;

  @override
  State<_Notice> createState() => _NoticeState();
}

class _NoticeState extends State<_Notice> {
  late final Timer _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer(const Duration(seconds: 4), widget.onDone);
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Positioned(
    top: 12,
    left: 16,
    right: 16,
    child: SafeArea(
      child: Center(
        child: Semantics(
          liveRegion: true,
          child: GestureDetector(
            onTap: widget.onDone,
            child: Container(
              constraints: const BoxConstraints(maxWidth: 440),
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
              decoration: const BoxDecoration(
                color: Color(0xF7FFFFFF),
                borderRadius: BorderRadius.all(Radius.circular(14)),
                boxShadow: [BoxShadow(color: Color(0x33000000), blurRadius: 24, offset: Offset(0, 8))],
              ),
              child: Material(
                type: MaterialType.transparency,
                child: Text(widget.text, style: const TextStyle(fontSize: 16, height: 1.35, fontWeight: FontWeight.w600)),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
