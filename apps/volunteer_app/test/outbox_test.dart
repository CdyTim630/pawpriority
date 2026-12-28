import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paw_core/testing.dart';
import 'package:volunteer_app/device_store.dart';
import 'package:volunteer_app/ios.dart';
import 'package:volunteer_app/main.dart';

import 'app_test.dart' show FakeMic;
import 'helpers.dart';

void main() {
  Future<void> open(WidgetTester t, FakeServer server, DeviceStore store, {double textScale = 1, Size size = const Size(390, 844)}) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    t.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(t.view.reset);
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    await t.pumpWidget(VolunteerApp(key: UniqueKey(), api: server.api, voice: FakeMic.new, store: store, bundled: bundledPlaces()));
    await t.pumpAndSettle();
  }

  Future<void> enter(WidgetTester t) async {
    await t.scrollUntilVisible(find.text('小美'), 80, scrollable: find.byType(Scrollable).first);
    await t.tap(find.text('小美'));
    await t.pumpAndSettle();
    await t.tap(find.byType(MicButton));
    await t.pumpAndSettle();
  }

  Future<void> type(WidgetTester t, String text) async {
    await t.enterText(find.byType(TextField), text);
    await t.pump();
    await t.tap(find.text('送出'));
    await t.pumpAndSettle();
  }

  Future<void> speak(WidgetTester t) async {
    final finger = await t.startGesture(t.getCenter(find.byIcon(CupertinoIcons.mic_fill)));
    await t.pump();
    await t.pump();
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 600)));
    await finger.up();
    await t.pump();
    await t.pumpAndSettle();
  }

  Future<void> wait(WidgetTester t, [int seconds = 5]) async {
    await t.pump(Duration(seconds: seconds));
    await t.pumpAndSettle();
  }

  int heardCount(FakeServer s) => s.requests.where((r) => r.startsWith('POST /transcriptions')).length;

  testWidgets('斷線打字送出：先存手機並問有沒有危險，連上後補送一筆，看過結果就不再提醒', (t) async {
    final server = FakeServer();
    await open(t, server, MemoryStore());
    await enter(t);
    server.offline = true;
    await type(t, '小米擦傷');
    expect(find.text('先存在手機裡'), findsOneWidget);
    expect(find.text('尚未送出'), findsOneWidget);
    expect(find.text('有危險，按急件'), findsOneWidget);
    await t.tap(find.text('完成'));
    await t.pumpAndSettle();
    expect(find.textContaining('1 則回報尚未送出'), findsOneWidget);
    await wait(t, 30);
    expect(server.reports, isEmpty);

    server.offline = false;
    await wait(t);
    expect(server.reports.single['text'], '小米擦傷');
    expect(find.text('回報已補送'), findsOneWidget);
    await wait(t, 30);
    expect(server.requests.where((r) => r.startsWith('POST /reports')), hasLength(1));

    await t.tap(find.text('查看'));
    await t.pumpAndSettle();
    await t.tap(find.text('看結果'));
    await t.pumpAndSettle();
    expect(find.text('已送出'), findsOneWidget);
    await t.tap(find.text('完成'));
    await t.pumpAndSettle();
    expect(find.text('都處理完了'), findsOneWidget);
  });

  testWidgets('斷線錄音：存成檔案，關掉 App 再開，自動聽寫並補送一筆，錄音刪掉', (t) async {
    final server = FakeServer();
    final store = MemoryStore();
    await open(t, server, store);
    await enter(t);
    server.offline = true;
    await speak(t);
    expect(find.text('錄音 1 秒'), findsOneWidget);
    expect(store.sounds, hasLength(1));

    server.offline = false;
    await open(t, server, store); // 還沒選名字就會補送
    await wait(t);
    expect(server.reports.single['text'], '阿財今天有拉稀');
    expect(server.reports.single['client_id'], isNotNull);
    expect(store.sounds, isEmpty);
    await wait(t, 30);
    expect(server.reports, hasLength(1));
    expect(heardCount(server), 1);
  });

  testWidgets('後端收到了但回覆不見：用同一個編號重送，只有一筆', (t) async {
    final server = FakeServer();
    await open(t, server, MemoryStore());
    await enter(t);
    server.loseReplies = 1;
    await type(t, '小米擦傷');
    expect(find.text('尚未送出'), findsOneWidget);
    expect(server.reports, hasLength(1));
    await wait(t);
    expect(find.text('已補送'), findsOneWidget);
    expect(server.requests.where((r) => r.startsWith('POST /reports')), hasLength(2));
    expect(server.reports, hasLength(1));
  });

  testWidgets('聽寫完、送出時中斷：重開後不再聽寫一次，內容和編號都一樣', (t) async {
    final server = FakeServer();
    final store = MemoryStore();
    await open(t, server, store);
    await enter(t);
    server.offline = true;
    await speak(t);
    server.offline = false;
    server.loseReplies = 0;
    server.dropReportReplies = 1;
    await wait(t);
    expect(server.reports, hasLength(1));
    expect(find.text('尚未送出'), findsOneWidget);
    server.heard = '換了一種聽法';
    await open(t, server, store);
    await wait(t);
    expect(server.reports.single['text'], '阿財今天有拉稀');
    expect(server.requests.where((r) => r.startsWith('POST /reports')).toSet(), hasLength(1));
    expect(server.requests.where((r) => r.startsWith('POST /reports')), hasLength(2));
    expect(heardCount(server), 1);
  });

  testWidgets('刪除後不會送；後端拒絕的會說原因，不會一直重試', (t) async {
    final server = FakeServer();
    await open(t, server, MemoryStore());
    await enter(t);
    server.offline = true;
    await type(t, '說錯了');
    await t.tap(find.text('刪除，不要送'));
    await t.pumpAndSettle();
    await type(t, '小米擦傷');
    server
      ..offline = false
      ..rejectReport = '找不到這隻狗';
    await wait(t);
    await wait(t, 60);
    expect(find.text('送不出去'), findsOneWidget);
    expect(find.text('找不到這隻狗'), findsOneWidget);
    final sent = server.requests.where((r) => r.startsWith('POST /reports')).toList();
    expect(sent, hasLength(1));
    expect(sent.single, contains('小米擦傷'));
  });

  testWidgets('補送後才發現是急件：首頁變紅色提醒；小螢幕字放大 1.6 倍不破版', (t) async {
    final server = FakeServer()..reportSteps = [fakeReport(emergency: true)];
    await open(t, server, MemoryStore(), textScale: 1.6, size: const Size(360, 640));
    await enter(t);
    server.offline = true;
    await type(t, '大雄剛剛好像吃到老鼠藥，牠一直吐，站不起來，旁邊的人說牠早上就怪怪的');
    expect(t.takeException(), isNull);
    await t.tap(find.text('完成'));
    await t.pumpAndSettle();
    server.offline = false;
    await wait(t);
    expect(find.textContaining('補送的回報是急件'), findsOneWidget);
    await t.tap(find.text('查看'));
    await t.pumpAndSettle();
    expect(find.text('已補送'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('示範資料重置後，同一個編號是別的回報：不拿別人的結果', (t) async {
    final server = FakeServer();
    final store = MemoryStore();
    await open(t, server, store);
    await enter(t);
    server.offline = true;
    await type(t, '小米擦傷');
    server.offline = false;
    await wait(t);
    server.reports.single['text'] = '別人的回報';
    await open(t, server, store);
    await wait(t);
    await t.tap(find.text('小美'));
    await t.pumpAndSettle();
    expect(find.textContaining('已補送'), findsNothing);
  });
}
