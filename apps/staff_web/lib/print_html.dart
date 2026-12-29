/// 打開瀏覽器的列印視窗，印一份後端給的網頁；在列印視窗也能存成 PDF。測試不在瀏覽器裡跑，換成只記下內容的版本。
library;

export 'print_html_stub.dart' if (dart.library.js_interop) 'print_html_web.dart';
