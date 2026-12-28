import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paw_core/testing.dart';
import 'package:volunteer_app/device_store.dart';
import 'package:volunteer_app/emergency_page.dart';
import 'package:volunteer_app/ios.dart';
import 'package:volunteer_app/main.dart';

import 'app_test.dart' show FakeMic;
import 'helpers.dart';

void main() {
  Future<void> open(
    WidgetTester t,
    FakeServer server, {
    DeviceStore? store,
    bool enter = true,
    double textScale = 1,
    Size size = const Size(390, 844),
  }) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    t.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(t.view.reset);
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    await t.pumpWidget(
      VolunteerApp(key: UniqueKey(), api: server.api, voice: FakeMic.new, store: store ?? MemoryStore(), bundled: bundledPlaces()),
    );
    await t.pumpAndSettle();
    if (!enter) return;
    await t.scrollUntilVisible(find.text('小美'), 80, scrollable: find.byType(Scrollable).first);
    await t.tap(find.text('小美'));
    await t.pumpAndSettle();
  }

  final red = find.descendant(of: find.byType(EmergencyButtonLayer), matching: find.widgetWithText(InkWell, '急件'));
  Future<void> press(WidgetTester t) async {
    await t.tap(red);
    await t.pumpAndSettle();
  }

  Future<void> wait(WidgetTester t, int seconds) async {
    await t.pump(Duration(seconds: seconds));
    await t.pumpAndSettle();
  }

  List<Object?> posts(FakeServer s) => [
    for (final r in s.requests)
      if (r.startsWith('POST /emergencies {')) (jsonDecode(r.substring(18)) as Map)['client_id'],
  ];

  testWidgets('第一次打開就沒網路、還沒選名字：急件頁打得開、醫院排序對、按得到撥號', (t) async {
    await open(t, FakeServer()..offline = true, enter: false);
    await press(t);
    final names = [for (final h in bundledPlaces().nearest(bundledPlaces().now)) h.hospital.name];
    expect(find.text(names.first), findsOneWidget);
    expect(find.text('最近、現在有開的動物醫院'), findsOneWidget);
    expect(find.textContaining('沒有通知帶班者'), findsOneWidget);
    await t.tap(find.text('打給醫院'));
    await t.pumpAndSettle();
    expect(find.text('示範：會撥給 ${names.first}'), findsOneWidget);
    expect(find.textContaining('沒有真的撥出去'), findsOneWidget);
  });

  testWidgets('按下 → 已通知 → 選狗 → 帶班者按知道了 → 已收到', (t) async {
    final server = FakeServer();
    await open(t, server);
    await press(t);
    expect(red, findsNothing, reason: '急件頁不再顯示按鈕');
    expect(find.textContaining('已通知帶班者'), findsOneWidget);
    expect(server.emergencies.single['animal'], isNull, reason: '沒選狗不可以亂猜');

    await t.scrollUntilVisible(find.text('小黑'), 100, scrollable: find.byType(Scrollable).last);
    await t.tap(find.text('小黑'));
    await t.pumpAndSettle();
    expect((server.emergencies.single['animal']! as Map)['id'], 1);
    expect(find.text('已先暫停出門'), findsOneWidget);

    server.ackAll();
    await wait(t, 3);
    await t.scrollUntilVisible(find.text('阿芳已收到'), -100, scrollable: find.byType(Scrollable).last);
    expect(find.text('打給帶班者'), findsNothing);
  });

  testWidgets('誤觸：3 秒內取消，帶班者完全不知道；醫院一開始就看得到', (t) async {
    final store = MemoryStore(), server = FakeServer();
    await open(t, server, store: store);
    await t.tap(red);
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    expect(find.text('打給醫院'), findsOneWidget, reason: '不用等倒數');
    expect(find.text('秒後通知帶班者'), findsOneWidget);
    expect(find.text('關閉'), findsNothing);
    await t.tap(find.text('按錯了，取消'));
    await t.pumpAndSettle();
    expect(find.text('已取消，沒有通知帶班者'), findsOneWidget);
    await wait(t, 10);
    expect(posts(server), isEmpty);
    expect(jsonDecode(store.data['emergency_outbox']!), isEmpty);
    await press(t);
    expect(server.emergencies, hasLength(1), reason: '取消後還能再按');
  });

  testWidgets('倒數中按立刻通知或打給醫院，都馬上送出', (t) async {
    for (final say in ['立刻通知', '打給醫院']) {
      final server = FakeServer();
      await open(t, server);
      await t.tap(red);
      await t.pump();
      await t.pump(const Duration(milliseconds: 500));
      expect(server.emergencies, isEmpty);
      await t.tap(find.text(say));
      await t.pump();
      await t.pump(const Duration(milliseconds: 100));
      expect(server.emergencies, hasLength(1), reason: say);
      await t.pumpAndSettle();
    }
  });

  testWidgets('送出後才發現按錯：再問一次才收回，斷網時會補告訴帶班者', (t) async {
    final server = FakeServer();
    await open(t, server);
    await press(t);
    await t.tap(find.text('按錯了，不是急件'));
    await t.pumpAndSettle();
    await t.tap(find.text('保留急件'));
    await t.pumpAndSettle();
    expect(find.textContaining('已通知帶班者'), findsOneWidget);
    server.offline = true;
    await t.tap(find.text('按錯了，不是急件'));
    await t.pumpAndSettle();
    await t.tap(find.text('是，按錯了'));
    await t.pumpAndSettle();
    expect(find.text('已告訴帶班者是按錯了'), findsNothing, reason: '還沒送到，不能說已經告訴了');
    expect(server.emergencies.single['withdrawn'], isFalse);
    server.offline = false;
    await wait(t, 3);
    await wait(t, 3);
    expect(server.emergencies.single['withdrawn'], isTrue);
  });

  testWidgets('選了狗就不能收回', (t) async {
    final server = FakeServer();
    await open(t, server);
    await press(t);
    await t.scrollUntilVisible(find.text('小黑'), 100, scrollable: find.byType(Scrollable).last);
    await t.tap(find.text('小黑'));
    await t.pumpAndSettle();
    await t.scrollUntilVisible(find.text('打給帶班者'), -100, scrollable: find.byType(Scrollable).last);
    expect(find.text('按錯了，不是急件'), findsNothing);
  });

  testWidgets('斷網時按：先說沒收到，恢復後自動補送，只有一筆', (t) async {
    final server = FakeServer();
    await open(t, server);
    server.offline = true;
    await press(t);
    expect(find.textContaining('帶班者還沒收到，請打電話給他'), findsOneWidget);
    await wait(t, 9);
    expect(server.emergencies, isEmpty);
    server
      ..offline = false
      ..loseReplies = 1; // 後端收到了，但 App 不知道，會再送一次
    await wait(t, 3);
    await wait(t, 3);
    expect(find.textContaining('已通知帶班者'), findsOneWidget);
    expect(posts(server).length, greaterThan(1));
    expect(posts(server).toSet(), hasLength(1), reason: '重送要用同一個編號');
    expect(server.emergencies, hasLength(1));
  });

  testWidgets('還沒送到就關掉 App，重開後補送同一筆', (t) async {
    final store = MemoryStore(), server = FakeServer();
    await open(t, server, store: store);
    server.offline = true;
    await press(t);
    final key = (jsonDecode(store.data['emergency_outbox']!) as List).single as Map;
    server.offline = false;
    await open(t, server, store: store, enter: false);
    expect(server.emergencies.single['client_id'], key['client_id']);
    expect(jsonDecode(store.data['emergency_outbox']!), isEmpty);
  });

  testWidgets('兩分鐘沒人回應，改請志工打電話；同一件再按不會變兩筆', (t) async {
    final server = FakeServer();
    await open(t, server);
    await press(t);
    await wait(t, 110); // 前面還有倒數的幾秒
    expect(find.textContaining('已通知帶班者'), findsOneWidget);
    await wait(t, 12);
    expect(find.textContaining('還沒回應，請打電話給他'), findsOneWidget);
    await t.tap(find.text('關閉'));
    await t.pumpAndSettle();
    await press(t);
    expect(server.emergencies, hasLength(1));
  });

  testWidgets('選錯狗：另開一筆，前一隻保持暫停', (t) async {
    final server = FakeServer();
    await open(t, server);
    await press(t);
    final list = find.byType(Scrollable).last;
    await t.scrollUntilVisible(find.text('小黑'), 100, scrollable: list);
    await t.tap(find.text('小黑'));
    await t.pumpAndSettle();
    await t.ensureVisible(find.text('選錯了，或還有另一隻'));
    await t.tap(find.text('選錯了，或還有另一隻'));
    await t.pumpAndSettle();
    expect(find.textContaining('小黑要等獸醫看過才能出門'), findsOneWidget);
    await t.ensureVisible(find.text('小白'));
    await t.tap(find.text('小白'));
    await t.pumpAndSettle();
    expect([for (final e in server.emergencies) (e['animal']! as Map)['id']], [1, 7]);
  });

  testWidgets('回報被判成急件：自動跳到急件頁一次，不會再通報一筆', (t) async {
    final server = FakeServer()
      ..emergencies.add(fakeEmergency(9, 'x'))
      ..reportSteps = [
        fakeReport(emergency: true, alert: {'id': 9, 'client_id': 'x', 'animal_id': 1}),
      ];
    await open(t, server);
    await t.tap(find.byType(MicButton));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), '小黑好像吃到老鼠藥');
    await t.pump();
    await t.tap(find.text('送出'));
    await t.pumpAndSettle();
    expect(find.text('打給醫院'), findsOneWidget);
    expect(find.textContaining('已通知帶班者'), findsOneWidget);
    expect(posts(server), isEmpty);
    await t.tap(find.text('關閉'));
    await t.pumpAndSettle();
    await wait(t, 5);
    expect(find.text('打給醫院'), findsNothing, reason: '只自動跳一次');
    expect(find.text('看最近的動物醫院'), findsOneWidget);
  });

  testWidgets('急件頁補充狀況：接到同一筆', (t) async {
    final server = FakeServer()..reportSteps = [fakeReport(status: 'needs_human', emergency: true)];
    await open(t, server);
    await press(t);
    await t.scrollUntilVisible(find.text('補充狀況給帶班者'), 100, scrollable: find.byType(Scrollable).last);
    await t.tap(find.text('補充狀況給帶班者'));
    await t.pumpAndSettle();
    expect(find.text('補充急件狀況'), findsOneWidget);
    await t.enterText(find.byType(TextField), '有一點擦傷');
    await t.pump();
    await t.tap(find.text('送出'));
    await t.pumpAndSettle();
    expect(server.requests.where((r) => r.startsWith('POST /reports')).single, contains('"emergency_id":1'));
    await t.tap(find.text('完成'));
    await t.pumpAndSettle();
    expect(find.textContaining('是哪一隻'), findsOneWidget);
  });

  testWidgets('AI 沒聽懂時，可以直接按急件', (t) async {
    final server = FakeServer()..reportSteps = [fakeReport(status: 'needs_human')];
    await open(t, server);
    await t.tap(find.byType(MicButton));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), '那隻黑的怪怪的');
    await t.pump();
    await t.tap(find.text('送出'));
    await t.pumpAndSettle();
    expect(find.text('狗現在有危險嗎？'), findsOneWidget);
    await t.ensureVisible(find.text('有危險，按急件'));
    await t.tap(find.text('有危險，按急件'));
    await t.pumpAndSettle();
    expect(server.emergencies, hasLength(1));
    expect(find.text('打給醫院'), findsOneWidget);
  });

  testWidgets('小螢幕加字放大 1.6 倍不破版', (t) async {
    final server = FakeServer();
    await open(t, server, textScale: 1.6, size: const Size(360, 640));
    await press(t);
    for (final text in ['小黑', '補充狀況給帶班者', '其他醫院']) {
      await t.scrollUntilVisible(find.text(text), 80, scrollable: find.byType(Scrollable).last);
    }
    expect(t.takeException(), isNull);
  });
}
