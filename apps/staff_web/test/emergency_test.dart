import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paw_core/testing.dart';
import 'package:staff_web/main.dart';

void main() {
  Future<void> open(WidgetTester t, String name, FakeServer server, {Size size = const Size(1280, 1000)}) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(StaffWeb(api: server.api));
    await t.pumpAndSettle();
    await t.ensureVisible(find.text(name));
    await t.tap(find.text(name));
    await t.pumpAndSettle();
  }

  const dog = {'id': 5, 'name': '大雄', 'cage': 'A3'};

  testWidgets('急件 5 秒內跳出來，蓋過對話框，按了才消失', (t) async {
    final server = FakeServer();
    await open(t, '阿芳', server);
    expect(find.textContaining('急件・'), findsNothing);
    showDialog<void>(
      context: t.element(find.byType(Scaffold).last),
      builder: (_) => const AlertDialog(title: Text('擋路的對話框')),
    );
    await t.pumpAndSettle();
    server.emergencies.add(fakeEmergency(1, 'a', animal: dog, quotes: ['好像吃到老鼠藥'])..['symptoms'] = ['中毒、誤食']);
    await t.pump(const Duration(seconds: 4));
    await t.pumpAndSettle();
    expect(find.text('急件・大雄（A3 籠）'), findsOneWidget);
    expect(find.semantics.byLabel('我來處理'), findsOne, reason: '報讀也要找得到，不能被頁面擋住');
    expect(find.text('小美 09:00 通報・中毒、誤食'), findsOneWidget);
    expect(find.text('「好像吃到老鼠藥」'), findsOneWidget);
    await t.pump(const Duration(seconds: 30));
    expect(find.text('我來處理'), findsOneWidget, reason: '不會自己消失');

    await t.tap(find.text('我來處理'));
    await t.pumpAndSettle();
    expect(server.requests.last, startsWith('POST /emergencies/1/ack'));
    expect(find.text('我來處理'), findsNothing);
    expect(find.text('擋路的對話框'), findsOneWidget);
    expect(find.text('大雄急件（09:00）・中毒、誤食・已排進獸醫案件，要馬上看'), findsOneWidget, reason: '有人接手後縮成一條');
    expect(find.text('阿芳接手'), findsOneWidget);
    await t.tap(find.textContaining('打給').last); // 醫院
    await t.pump();
    expect(find.textContaining('示範：會撥給'), findsOneWidget, reason: '示範不真的撥號');
  });

  testWidgets('還不知道哪隻、還沒說明時照實寫；確認失敗要留著', (t) async {
    final server = FakeServer()..emergencies.add(fakeEmergency(1, 'a'));
    await open(t, '阿芳', server);
    expect(find.text('急件・還不知道是哪一隻狗'), findsOneWidget);
    expect(find.textContaining('還沒說明狀況'), findsOneWidget);
    server.offline = true;
    await t.tap(find.text('我來處理'));
    await t.pumpAndSettle();
    expect(find.textContaining('沒有送出，請再按一次'), findsOneWidget);
    expect(find.text('我來處理'), findsOneWidget);
    await t.pump(const Duration(seconds: 7));
    await t.pumpAndSettle();
    expect(find.textContaining('現在收不到急件通知'), findsOneWidget);
    expect(find.text('急件・還不知道是哪一隻狗'), findsOneWidget, reason: '斷線時警示不能不見');
  });

  testWidgets('志工按錯了：不用紅色，按知道了才消失', (t) async {
    final server = FakeServer()..emergencies.add(fakeEmergency(1, 'a')..['withdrawn'] = true);
    await open(t, '阿芳', server);
    expect(find.text('小美按錯了，不是急件（09:00）'), findsOneWidget);
    expect(find.textContaining('急件・'), findsNothing);
    await t.tap(find.text('知道了'));
    await t.pumpAndSettle();
    expect(find.textContaining('按錯了'), findsNothing);
  });

  testWidgets('獸醫看不到管理端的警示', (t) async {
    final server = FakeServer()..emergencies.add(fakeEmergency(1, 'a'));
    await open(t, '林獸醫', server);
    await t.pump(const Duration(seconds: 4));
    expect(find.textContaining('急件・'), findsNothing);
  });

  testWidgets('很多件、小螢幕也不破版', (t) async {
    final server = FakeServer()
      ..emergencies.addAll([
        for (var i = 1; i < 6; i++) fakeEmergency(i, '$i', animal: dog, quotes: ['倒在地上一直抽，叫牠沒有反應，旁邊有吐出來的東西']),
      ]);
    await open(t, '阿芳', server, size: const Size(420, 800));
    expect(find.text('我來處理'), findsWidgets);
    expect(t.takeException(), isNull);
  });
}
