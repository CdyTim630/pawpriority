import 'package:flutter/gestures.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paw_core/paw_core.dart';
import 'package:paw_core/testing.dart';
import 'package:staff_web/main.dart';

void main() {
  Future<void> open(WidgetTester t, FakeServer server, {Size size = const Size(1280, 1400), double textScale = 1}) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    t.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(t.view.reset);
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    await t.pumpWidget(StaffWeb(api: server.api));
    await t.pumpAndSettle();
    await t.ensureVisible(find.text('林獸醫'));
    await t.tap(find.text('林獸醫'));
    await t.pumpAndSettle();
  }

  Future<void> tap(WidgetTester t, String text) async {
    await t.ensureVisible(find.text(text).last);
    await t.pumpAndSettle();
    await t.tap(find.text(text).last);
    await t.pumpAndSettle();
  }

  List<String> order(WidgetTester t) {
    final names = ['大雄', '豆豆', '小米'];
    return names..sort((a, b) => t.getTopLeft(find.text(a)).dy.compareTo(t.getTopLeft(find.text(b)).dy));
  }

  testWidgets('一打開就是照順序的案件，有摘要、理由和聲明', (t) async {
    await open(t, FakeServer());
    expect(order(t), ['大雄', '豆豆', '小米']);
    expect(find.text('大雄一直拉稀。'), findsOneWidget);
    expect(find.text('綠級・剛回報'), findsWidgets);
    expect(find.byType(VetDisclaimer), findsOneWidget);
    expect(find.text('班表'), findsNothing);
  });

  testWidgets('開始看診 → 可以放風：先確認，並提醒同籠的要另外放行', (t) async {
    final server = FakeServer();
    await open(t, server);
    await tap(t, '豆豆');
    expect(find.text('可以放風'), findsNothing, reason: '還沒看診不能放行');
    expect(find.text('今天有拉稀'), findsNothing, reason: '只有一筆時不重複寫摘要');
    expect(find.text('有沒有吃東西'), findsOneWidget);
    await tap(t, '開始看診');
    expect(server.requests.last, 'PATCH /cases/8 {"status":"in_care"}');
    await tap(t, '可以放風');
    expect(find.textContaining('同籠的小白要另外放行'), findsOneWidget);
    expect(server.requests, hasLength(1), reason: '確認前不能送出');
    await tap(t, '可以放風');
    expect(server.requests.last, 'POST /cases/8/release');
    expect(find.text('豆豆可以放風了'), findsOneWidget);
    await tap(t, '案件清單');
    expect(find.text('豆豆'), findsNothing);
  });

  testWidgets('結案但繼續暫停：留在清單下方，之後可以放行', (t) async {
    final server = FakeServer()..cases[1]['status'] = 'in_care';
    await open(t, server);
    await tap(t, '豆豆');
    await tap(t, '結案但繼續暫停');
    await tap(t, '結案');
    await tap(t, '案件清單');
    expect(find.text('已結案，仍暫停出門'), findsOneWidget);
    await tap(t, '豆豆');
    expect(find.text('可以放風'), findsOneWidget);
  });

  testWidgets('改級別要確認', (t) async {
    final server = FakeServer();
    await open(t, server);
    await tap(t, '小米');
    await tap(t, '橙・很急');
    expect(find.textContaining('並通知帶班者'), findsOneWidget);
    await tap(t, '取消');
    expect(server.requests, isEmpty);
    await tap(t, '橙・很急');
    await tap(t, '改成橙級');
    expect(server.requests.single, 'PATCH /cases/4 {"level":"orange"}');
  });

  testWidgets('調整順序：要選原因才能存，可以改回自動', (t) async {
    final server = FakeServer();
    await open(t, server);
    await tap(t, '調整順序');
    FilledButton save() => t.widget(find.widgetWithText(FilledButton, '儲存順序'));
    await t.tap(find.byTooltip('往前').last);
    await t.pumpAndSettle();
    expect(order(t), ['大雄', '小米', '豆豆']);
    expect(save().onPressed, isNull);
    await tap(t, '現場看過，有狗比較急');
    await tap(t, '儲存順序');
    expect(server.requests.single, 'PUT /cases/order {"case_ids":[5,4,8],"reason":"現場看過，有狗比較急"}');
    expect(find.text('林獸醫調過順序：現場看過，有狗比較急'), findsOneWidget);
    expect(order(t), ['大雄', '小米', '豆豆']);
    await tap(t, '改回自動');
    expect(server.requests.last, 'DELETE /cases/order');
  });

  testWidgets('用拖的也能調整順序', (t) async {
    await open(t, FakeServer());
    await tap(t, '調整順序');
    final drag = await t.startGesture(t.getCenter(find.byIcon(CupertinoIcons.line_horizontal_3).last), kind: PointerDeviceKind.mouse);
    for (var i = 0; i < 10; i++) {
      await drag.moveBy(const Offset(0, -20));
      await t.pump(const Duration(milliseconds: 20));
    }
    await drag.up();
    await t.pumpAndSettle();
    expect(order(t).first, '小米');
  });

  testWidgets('調整到一半有新案件：不能存，順序不會自己跳掉', (t) async {
    final server = FakeServer();
    await open(t, server);
    await tap(t, '調整順序');
    await t.tap(find.byTooltip('往前').last);
    await tap(t, '其他');
    server.cases = [fakeCase(1, '小黑', level: 'red'), ...server.cases];
    await t.pump(const Duration(seconds: 3));
    await t.pumpAndSettle();
    expect(find.textContaining('清單剛剛有變動'), findsOneWidget);
    expect(order(t), ['大雄', '小米', '豆豆']);
    expect(t.widget<FilledButton>(find.widgetWithText(FilledButton, '儲存順序')).onPressed, isNull);
    await tap(t, '取消');
    expect(find.text('小黑'), findsOneWidget);
  });

  testWidgets('不知道哪一隻：先選狗，不能放行', (t) async {
    final server = FakeServer()..cases = [fakeCase(9, '', level: 'red', status: 'in_care', dog: false)];
    await open(t, server);
    await tap(t, '還不知道哪一隻');
    expect(find.text('可以放風'), findsNothing);
    await tap(t, '選是哪一隻狗');
    await t.tap(find.descendant(of: find.byType(AlertDialog), matching: find.byType(DogName)).at(1), warnIfMissed: false);
    await t.pumpAndSettle();
    expect(server.requests.single, 'PATCH /cases/9 {"animal_id":1}');
    expect(find.text('可以放風'), findsOneWidget);
  });

  testWidgets('摘要失敗：說清楚，原句還在，可以再試', (t) async {
    final server = FakeServer()
      ..cases[1].addAll({'summary_state': 'failed', 'summary': <Object>[], 'missing': <String>[], 'line_by_ai': false});
    (server.cases[1]['entries']! as List).add({'at': '2027-01-09T09:05:00+08:00', 'user_name': '小安', 'kind': 'said', 'text': '豆豆又拉了一次'});
    await open(t, server);
    await tap(t, '豆豆');
    expect(find.textContaining('沒有整理成功'), findsOneWidget);
    expect(find.text('豆豆今天有拉稀'), findsOneWidget);
    await tap(t, '再試一次');
    expect(server.requests.single, 'POST /cases/8/summary');
  });

  testWidgets('分級表標示草案', (t) async {
    await open(t, FakeServer());
    await tap(t, '分級表');
    expect(find.text('草案，未經獸醫核定'), findsOneWidget);
    expect(find.text('拉稀（疑似傳染）'), findsOneWidget);
    expect(find.byType(VetDisclaimer), findsOneWidget);
  });

  testWidgets('窄畫面、字放大 1.6 倍不破版', (t) async {
    await open(t, FakeServer(), size: const Size(420, 900), textScale: 1.6);
    await tap(t, '調整順序');
    await tap(t, '取消');
    await tap(t, '豆豆');
    await t.scrollUntilVisible(find.text('同籠的狗'), 200, scrollable: find.byType(Scrollable).last);
    await tap(t, '案件清單');
    await tap(t, '分級表');
    expect(t.takeException(), isNull);
  });
}
