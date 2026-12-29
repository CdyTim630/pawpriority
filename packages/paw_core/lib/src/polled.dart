import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'theme.dart';

/// 讀資料並定時更新。更新失敗時保留舊資料，並在上方說明；第一次就失敗才顯示整頁錯誤。
class Polled<T> extends StatefulWidget {
  const Polled({
    super.key,
    required this.load,
    required this.every,
    required Widget Function(BuildContext, T data, Future<void> Function() refresh) this.builder,
    this.onUpdate,
    this.trigger,
  }) : layout = null;

  /// 自己決定讀取中、讀不到、資料是舊的時候怎麼排。
  const Polled.custom({
    super.key,
    required this.load,
    required this.every,
    required Widget Function(BuildContext, T? data, Object? error, Future<void> Function() refresh) this.layout,
    this.onUpdate,
    this.trigger,
  }) : builder = null;
  final Future<T> Function() load;
  final Duration every;

  /// refresh 用在按完按鈕後立刻更新。
  final Widget Function(BuildContext, T data, Future<void> Function() refresh)? builder;
  final Widget Function(BuildContext, T? data, Object? error, Future<void> Function() refresh)? layout;
  final void Function(T before, T after)? onUpdate;

  /// 通知時立刻更新，不等下一次。
  final Listenable? trigger;

  @override
  State<Polled<T>> createState() => _PolledState<T>();
}

class _PolledState<T> extends State<Polled<T>> {
  T? _data;
  Object? _error;
  Timer? _timer;
  int _latest = 0;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _refresh();
    widget.trigger?.addListener(_refresh);
    _timer = Timer.periodic(widget.every, (_) {
      if (!_loading) _refresh();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    widget.trigger?.removeListener(_refresh);
    super.dispose();
  }

  Future<void> _refresh() async {
    final mine = ++_latest; // 較早送出、較晚回來的結果要丟掉
    _loading = true;
    T? data;
    Object? error;
    try {
      data = await widget.load();
    } catch (e) {
      error = e;
    }
    if (!mounted || mine != _latest) return;
    _loading = false;
    final before = _data;
    setState(() {
      _error = error;
      if (error == null) _data = data;
    });
    if (error == null && before != null) widget.onUpdate?.call(before, data as T);
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    if (widget.layout case final layout?) return layout(context, data, _error, _refresh);
    if (data == null) {
      return _error == null ? const Center(child: CircularProgressIndicator.adaptive()) : LoadError(_error!, onRetry: _refresh);
    }
    return Column(
      children: [
        if (_error != null)
          Container(
            width: double.infinity,
            color: PawColors.lemon,
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
            child: const Text('連不上伺服器，下面是稍早的資料', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
          ),
        Expanded(child: widget.builder!(context, data, _refresh)),
      ],
    );
  }
}

class LoadError extends StatelessWidget {
  const LoadError(this.error, {super.key, required this.onRetry});
  final Object error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(CupertinoIcons.wifi_slash, size: 48, color: PawColors.muted),
          const SizedBox(height: 12),
          Text('$error', textAlign: TextAlign.center, style: const TextStyle(fontSize: 17)),
          const SizedBox(height: 20),
          FilledButton(onPressed: onRetry, child: const Text('再試一次')),
        ],
      ),
    ),
  );
}
