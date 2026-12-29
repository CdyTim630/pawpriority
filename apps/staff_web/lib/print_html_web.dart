import 'dart:async';
import 'dart:js_interop';

extension type _Node._(JSObject _) implements JSObject {
  external void append(JSObject child);
  external void remove();
  external void setAttribute(String name, String value);
  external set srcdoc(String html);
  external set onload(JSFunction f);
  external _Window get contentWindow;
}

extension type _Window._(JSObject _) implements JSObject {
  external void focus();
  external void print();
}

@JS('document.createElement')
external _Node _create(String tag);

@JS('document.querySelector')
external _Node? _find(String selector);

@JS('document.body')
external _Node get _body;

/// 放在看不見的框裡直接列印，不開新分頁，才不會被瀏覽器擋。
Future<void> printHtml(String html) async {
  _find('#print-frame')?.remove(); // 上一次的
  final loaded = Completer<void>();
  final frame = _create('iframe')
    ..setAttribute('id', 'print-frame')
    ..setAttribute('aria-hidden', 'true')
    ..setAttribute('style', 'position:fixed;right:0;bottom:0;width:0;height:0;border:0')
    ..onload = (() {
      if (!loaded.isCompleted) loaded.complete();
    }).toJS
    ..srcdoc = html;
  _body.append(frame);
  await loaded.future;
  frame.contentWindow
    ..focus()
    ..print();
}
