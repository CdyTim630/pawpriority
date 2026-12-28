import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:paw_core/paw_core.dart';

import 'dogs_page.dart';
import 'ios.dart';
import 'outbox_page.dart';
import 'report_page.dart';
import 'tasks_page.dart';
import 'voice.dart';

/// 打開說話回報，帶上目前的狗。
typedef OpenReport = Future<void> Function(BuildContext context, Animal dog);

class ChangeSignal extends ChangeNotifier {
  void notify() => notifyListeners();
}

/// 志工端更新頻率。
const pollEvery = Duration(seconds: 10);

class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.api, required this.user, required this.voice});
  final PawApi api;
  final PawUser user;
  final VoiceRecorder Function() voice;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  int _tab = 0;

  /// 回報回來後馬上更新，任務卡片可能已經改變。
  final _reported = ChangeSignal();

  @override
  void dispose() {
    _reported.dispose();
    super.dispose();
  }

  Future<void> _report(BuildContext context, [Animal? dog]) async {
    await Navigator.of(context).push(raised(ReportPage(api: widget.api, user: widget.user, voice: widget.voice, dog: dog)));
    if (mounted) _reported.notify();
  }

  @override
  Widget build(BuildContext context) {
    final top = OutboxBar(user: widget.user, voice: widget.voice);
    final leave = CupertinoButton(
      padding: EdgeInsets.zero,
      minimumSize: const Size(48, 44),
      onPressed: () => Navigator.of(context).pop(),
      child: const Text('換身分', style: TextStyle(fontSize: 17)),
    );
    return Scaffold(
      extendBody: true, // 內容從半透明選單後面滑過
      body: IndexedStack(
        index: _tab,
        children: [
          TasksPage(api: widget.api, user: widget.user, report: _report, changed: _reported, top: top, leading: leave),
          DogsPage(api: widget.api, user: widget.user, report: _report, changed: _reported, top: top, leading: leave),
        ],
      ),
      bottomNavigationBar: PawTabBar(tab: _tab, onTab: (i) => setState(() => _tab = i), onMic: () => _report(context)),
    );
  }
}
