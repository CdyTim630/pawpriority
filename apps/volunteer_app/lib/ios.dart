import 'dart:async';
import 'dart:ui';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:paw_core/paw_core.dart';

/// 志工端照 iPhone 的習慣做：大標題、下拉更新、從下面升起的頁面、上方通知、系統對話框。

/// 有大標題的分頁。往上滑，標題會縮進導覽列。
class TabPage<T> extends StatelessWidget {
  const TabPage({
    super.key,
    required this.title,
    required this.every,
    required this.load,
    required this.slivers,
    this.leading,
    this.top,
    this.trigger,
    this.onUpdate,
  });
  final String title;

  /// 放左邊，右邊固定是急件。
  final Widget? leading;

  /// 標題下方，讀不到資料時也看得到。
  final Widget? top;
  final Duration every;
  final Future<T> Function() load;
  final Listenable? trigger;
  final void Function(T before, T after)? onUpdate;
  final List<Widget> Function(BuildContext, T data, Future<void> Function() refresh) slivers;

  // 左右留 16，和系統大標題、左上角的字對齊
  @override
  Widget build(BuildContext context) => Polled<T>.custom(
    every: every,
    load: load,
    trigger: trigger,
    onUpdate: onUpdate,
    layout: (context, data, error, refresh) => CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
      slivers: [
        CupertinoSliverNavigationBar(
          largeTitle: Text(title),
          leading: leading,
          automaticallyImplyLeading: false,
          transitionBetweenRoutes: false, // 兩個分頁同時存在，不能共用轉場動畫
          backgroundColor: PawColors.canvas.withValues(alpha: .86),
          border: null,
        ),
        CupertinoSliverRefreshControl(onRefresh: refresh),
        if (top != null) SliverToBoxAdapter(child: top),
        if (data != null && error != null)
          const SliverPadding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 12),
            sliver: SliverToBoxAdapter(
              child: NoticeBar(icon: CupertinoIcons.wifi_slash, text: '連不上伺服器，下面是稍早的資料'),
            ),
          ),
        if (data != null)
          ...slivers(context, data, refresh)
        else
          SliverFillRemaining(
            hasScrollBody: false,
            child: error == null ? const Center(child: CupertinoActivityIndicator(radius: 14)) : LoadError(error, onRetry: refresh),
          ),
        SliverPadding(padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom + 40)), // 麥克風不擋最後一項
      ],
    ),
  );
}

/// 導覽列。close 有字的是從下面升起的頁面，左上角用文字離開；沒有就是往回的箭頭。
CupertinoNavigationBar pageBar(BuildContext context, String title, {String? close, bool canLeave = true, Color? color}) {
  final ink = color == null ? PawColors.primary : Colors.white;
  return CupertinoNavigationBar(
    automaticallyImplyLeading: canLeave && close == null,
    backgroundColor: color ?? PawColors.canvas,
    border: null,
    transitionBetweenRoutes: false,
    leading: canLeave && close != null
        ? CupertinoButton(
            padding: EdgeInsets.zero,
            minimumSize: const Size(48, 44),
            onPressed: () => Navigator.of(context).maybePop(),
            child: Text(close, style: TextStyle(fontSize: 17, color: ink)),
          )
        : null,
    middle: Text(
      title,
      style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: color == null ? PawColors.ink : Colors.white),
    ),
  );
}

/// 往右推進的頁面，可以從左邊滑回來。
Route<void> pushed(Widget page) => MaterialPageRoute<void>(builder: (_) => page);

/// 從下面升起、做完就關掉的頁面。
Route<void> raised(Widget page) => MaterialPageRoute<void>(builder: (_) => page, fullscreenDialog: true);

/// 系統樣式的對話框。
Future<R?> showAlert<R>(
  BuildContext context, {
  required String title,
  required String text,
  required List<(String, R, bool danger)> actions,
}) => showCupertinoDialog<R>(
  context: context,
  builder: (dialog) => CupertinoAlertDialog(
    title: Text(title, style: const TextStyle(fontSize: 18)),
    content: Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Text(text, style: const TextStyle(fontSize: 16, height: 1.35)),
    ),
    actions: [
      for (final (i, (label, value, danger)) in actions.indexed)
        CupertinoDialogAction(
          isDefaultAction: i == actions.length - 1,
          isDestructiveAction: danger,
          onPressed: () => Navigator.of(dialog).pop(value),
          child: Text(label),
        ),
    ],
  ),
);

OverlayEntry? _shown;

/// 打開急件時先收掉，不能蓋住急件頁。
void hideToast() {
  if (_shown?.mounted ?? false) _shown!.remove();
  _shown = null;
}

/// 從上面滑下來的通知，4 秒後收起，往上滑可以先收。
void showToast(NavigatorState navigator, String text) {
  hideToast();
  late final OverlayEntry entry;
  entry = OverlayEntry(
    builder: (_) => _Toast(
      text,
      onDone: () {
        if (entry.mounted) entry.remove();
      },
    ),
  );
  _shown = entry;
  navigator.overlay!.insert(entry);
}

class _Toast extends StatefulWidget {
  const _Toast(this.text, {required this.onDone});
  final String text;
  final VoidCallback onDone;

  @override
  State<_Toast> createState() => _ToastState();
}

class _ToastState extends State<_Toast> with SingleTickerProviderStateMixin {
  late final _slide = AnimationController(vsync: this, duration: const Duration(milliseconds: 280))..forward();
  late final _timer = Timer(const Duration(seconds: 4), _close);

  @override
  void initState() {
    super.initState();
    _timer;
  }

  @override
  void dispose() {
    _timer.cancel();
    _slide.dispose();
    super.dispose();
  }

  Future<void> _close() async {
    _timer.cancel();
    await _slide.reverse();
    widget.onDone();
  }

  @override
  Widget build(BuildContext context) => Positioned(
    top: 0,
    left: 12,
    right: 12,
    child: SafeArea(
      child: SlideTransition(
        position: Tween(
          begin: const Offset(0, -2.2),
          end: Offset.zero,
        ).animate(CurvedAnimation(parent: _slide, curve: Curves.easeOutCubic)),
        child: GestureDetector(
          onTap: _close,
          onVerticalDragEnd: (d) {
            if ((d.primaryVelocity ?? 0) < 0) _close();
          },
          child: Semantics(
            liveRegion: true,
            child: Container(
              margin: const EdgeInsets.only(top: 52), // 讓開右上角的急件
              decoration: const BoxDecoration(
                borderRadius: pawRadius,
                boxShadow: [BoxShadow(color: Color(0x33000000), blurRadius: 24, offset: Offset(0, 8))],
              ),
              child: ClipRRect(
                borderRadius: pawRadius,
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
                  child: Material(
                    color: const Color(0xF2FFFFFF),
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Row(
                        spacing: 12,
                        children: [
                          const Icon(CupertinoIcons.bell_fill, size: 24, color: PawColors.primary),
                          Expanded(
                            child: Text(widget.text, style: const TextStyle(fontSize: 17, height: 1.35, fontWeight: FontWeight.w700)),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// 半透明的底部選單，中間是圓形麥克風。
class PawTabBar extends StatelessWidget {
  const PawTabBar({super.key, required this.tab, required this.onTab, required this.onMic});
  final int tab;
  final ValueChanged<int> onTab;
  final VoidCallback onMic;

  @override
  Widget build(BuildContext context) => MediaQuery.withClampedTextScaling(
    maxScaleFactor: 1.35, // 和系統選單一樣有上限；頁面裡的字照使用者的設定放大
    child: Stack(
      clipBehavior: Clip.none,
      children: [
        ClipRect(
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
            child: Container(
              decoration: const BoxDecoration(
                color: Color(0xE6FFFFFF),
                border: Border(top: BorderSide(color: Color(0x33000000), width: .33)),
              ),
              child: SafeArea(
                top: false,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(child: _item(0, CupertinoIcons.checkmark_circle, '任務', on: CupertinoIcons.checkmark_circle_fill)),
                    Expanded(child: _item(1, CupertinoIcons.doc_text, '放風單', on: CupertinoIcons.doc_text_fill)),
                    Expanded(
                      child: Semantics(
                        button: true,
                        excludeSemantics: true,
                        label: '說話回報',
                        onTap: onMic,
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: onMic,
                          child: const Padding(
                            padding: EdgeInsets.only(top: 46, bottom: 4),
                            child: Text(
                              '說話回報',
                              textAlign: TextAlign.center,
                              maxLines: 1,
                              softWrap: false,
                              overflow: TextOverflow.visible,
                              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: PawColors.muted),
                            ),
                          ),
                        ),
                      ),
                    ),
                    Expanded(child: _item(2, CupertinoIcons.calendar, '班表')),
                    Expanded(child: _item(3, CupertinoIcons.paw, '狗狗', on: CupertinoIcons.paw_solid)),
                  ],
                ),
              ),
            ),
          ),
        ),
        Positioned(
          top: -18,
          left: 0,
          right: 0,
          child: Center(child: MicButton(onPressed: onMic)),
        ),
      ],
    ),
  );

  Widget _item(int i, IconData icon, String label, {IconData? on}) {
    final selected = tab == i;
    final color = selected ? PawColors.primary : PawColors.muted;
    return Semantics(
      selected: selected,
      child: CupertinoButton(
        padding: const EdgeInsets.only(top: 7, bottom: 4),
        minimumSize: const Size(48, 52),
        onPressed: () => onTab(i),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          spacing: 2,
          children: [
            Icon(selected ? on ?? icon : icon, size: 25, color: color),
            Text(
              label,
              maxLines: 1,
              softWrap: false,
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: color),
            ),
          ],
        ),
      ),
    );
  }
}

/// 底部中間的圓形麥克風，在哪一頁都按得到。
class MicButton extends StatelessWidget {
  const MicButton({super.key, required this.onPressed});
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    // 下面的「說話回報」已經會被報讀
    child: CupertinoButton(
      padding: EdgeInsets.zero,
      minimumSize: Size.zero,
      pressedOpacity: .7,
      onPressed: onPressed,
      child: Container(
        width: 62,
        height: 62,
        decoration: BoxDecoration(
          color: PawColors.primary,
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white, width: 4),
          boxShadow: const [BoxShadow(color: Color(0x40005A9E), blurRadius: 14, offset: Offset(0, 5))],
        ),
        child: const Icon(CupertinoIcons.mic_fill, size: 29, color: Colors.white),
      ),
    ),
  );
}
