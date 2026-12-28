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
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(message, style: const TextStyle(fontSize: 16))));
    }
  }
}
