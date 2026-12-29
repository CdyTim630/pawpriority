import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paw_core/paw_core.dart';
import 'package:paw_core/testing.dart';
import 'package:volunteer_app/device_store.dart';
import 'package:volunteer_app/main.dart';

import 'helpers.dart';

void main() {
  Future<void> enter(WidgetTester t, FakeServer server, {double textScale = 1, Size size = const Size(390, 844)}) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    t.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(t.view.reset);
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    await t.pumpWidget(VolunteerApp(api: server.api, store: MemoryStore(), bundled: bundledPlaces()));
    await t.pumpAndSettle();
    await t.scrollUntilVisible(find.text('小美'), 80, scrollable: find.byType(Scrollable).first);
    await t.ensureVisible(find.text('小美'));
    await t.pumpAndSettle();
    await t.tap(find.text('小美'));
    await t.pumpAndSettle();
  }

  Future<void> press(WidgetTester t, String text) async {
    await t.ensureVisible(find.text(text));
    await t.pumpAndSettle();
    await t.tap(find.text(text));
    await t.pumpAndSettle();
  }

  Future<void> goTo(WidgetTester t, String tab) async {
    await t.tap(find.text(tab));
    await t.pumpAndSettle();
  }

  Map<String, Object?> shift(String date, {bool absent = false}) => {
    'user_id': 2, 'date': date, 'start': '09:00:00', 'end': '12:00:00', 'absent': absent, //
  };

  testWidgets('帶出門 → 回籠了，按錯可以退一步', (t) async {
    final server = FakeServer();
    await enter(t, server);
    await press(t, '帶小黑出門');
    expect(server.requests.last, 'PUT /me/walks/1 {"animal_id":1,"state":"out"}');
    await press(t, '按錯了，還沒出門');
    expect(server.requests.last, contains('waiting'));
    await press(t, '帶小黑出門');
    await press(t, '小黑回籠了');
    expect(server.requests.last, contains('back'));
    expect(find.text('帶小黑出門'), findsNothing);
    expect(find.textContaining('1 張放風單還沒送出'), findsOneWidget);
    expect(find.text('按錯了，還在外面'), findsOneWidget);
    expect(find.text('填小黑的放風單'), findsOneWidget);
  });

  testWidgets('還不能出門時沒有出門按鈕', (t) async {
    await enter(
      t,
      FakeServer()
        ..outStatus = 'wait_corridor'
        ..outText = '先別出籠，等阿福回籠、走道清空',
    );
    expect(find.text('帶小黑出門'), findsNothing);
  });

  testWidgets('被擋下來或沒連上時說明原因，狀態不變', (t) async {
    final server = FakeServer()..refuseWalk = '先帶布丁回籠，再帶下一隻';
    await enter(t, server);
    await press(t, '帶小黑出門');
    expect(find.text('先帶布丁回籠，再帶下一隻'), findsOneWidget);
    expect(find.text('帶小黑出門'), findsOneWidget);
    server.offline = true;
    await press(t, '帶小黑出門');
    expect(find.textContaining('還沒記到'), findsOneWidget);
    await t.pump(const Duration(seconds: 5));
    await t.pumpAndSettle();
  });

  testWidgets('放風單：誰帶哪隻、走到哪了、今天先不要帶的狗；自己的可以直接打勾', (t) async {
    final server = FakeServer();
    await enter(t, server);
    await goTo(t, '放風單');
    expect(find.text('出門中 1'), findsOneWidget);
    expect(find.text('還沒出門 2'), findsOneWidget);
    expect(find.text('阿傑帶・A1 籠'), findsNWidgets(2));
    expect(find.text('你帶・A1 籠'), findsOneWidget);
    await press(t, '帶小黑出門');
    await t.scrollUntilVisible(find.text('出門中 2'), -120, scrollable: find.byType(Scrollable).hitTestable().first);
    await t.scrollUntilVisible(find.text('今天先不要帶'), 120, scrollable: find.byType(Scrollable).hitTestable().first);
    await t.pumpAndSettle();
    expect(find.text('等走道'), findsOneWidget);
    await t.scrollUntilVisible(find.byType(VetDisclaimer), 120, scrollable: find.byType(Scrollable).hitTestable().first);
    expect(find.text('豆豆'), findsOneWidget);
  });

  testWidgets('班表：七天，還沒排和沒有班分得清楚', (t) async {
    await enter(t, FakeServer()..laterShifts = [shift('2027-01-13'), shift('2027-01-14', absent: true)]);
    await t.scrollUntilVisible(find.text('下次：1/13（三）'), 120, scrollable: find.byType(Scrollable).hitTestable().first);
    await goTo(t, '班表');
    expect(find.text('7 天內來 2 天，帶 1 隻'), findsOneWidget);
    expect(find.text('明天 1/10（日）　沒有班'), findsOneWidget);
    expect(find.text('還沒排狗，帶班者發布後會出現在這裡'), findsOneWidget);
    expect(find.text('1/14（四）　你說這天不來'), findsOneWidget);
    expect(find.text('1/15（五）　沒有班'), findsOneWidget);
    await press(t, '去今天的任務');
    await t.scrollUntilVisible(find.text('帶小黑出門'), -120, scrollable: find.byType(Scrollable).hitTestable().first);
  });

  testWidgets('任務頁點「下次」會到班表', (t) async {
    await enter(t, FakeServer()..laterShifts = [shift('2027-01-13')]);
    await t.scrollUntilVisible(find.text('下次：1/13（三）'), 120, scrollable: find.byType(Scrollable).hitTestable().first);
    await press(t, '下次：1/13（三）');
    expect(find.text('7 天內來 2 天，帶 1 隻'), findsOneWidget);
  });

  for (final tab in ['任務', '放風單', '班表']) {
    testWidgets('$tab：小螢幕加字放大 1.6 倍不破版', (t) async {
      await enter(t, FakeServer()..laterShifts = [shift('2027-01-13')], textScale: 1.6, size: const Size(360, 640));
      await goTo(t, tab);
      for (var i = 0; i < 8; i++) {
        await t.drag(find.byType(CustomScrollView).hitTestable().first, const Offset(0, -400));
        await t.pumpAndSettle();
      }
      expect(t.takeException(), isNull);
    });
  }
}
