import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paw_core/paw_core.dart';
import 'package:paw_core/testing.dart';
import 'package:volunteer_app/device_store.dart';
import 'package:volunteer_app/main.dart';

import 'helpers.dart';

/// AI 填好的：要鼓勵（和上次不同）、大便正常（和上次一樣）。
Map<String, Map<String, Object?>> filled() => {
  'willing': {
    'codes': ['coax'],
    'mark': 'changed',
    'quote': '要用哄的',
  },
  'stool': {
    'codes': ['normal'],
    'quote': '大便正常',
  },
};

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
    await t.ensureVisible(find.text(text).last);
    await t.pumpAndSettle();
    await t.tap(find.text(text).last);
    await t.pumpAndSettle();
  }

  Future<void> settleToast(WidgetTester t) async {
    await t.pump(const Duration(seconds: 5));
    await t.pumpAndSettle();
  }

  double top(WidgetTester t, String text) => t.getTopLeft(find.text(text)).dy;

  testWidgets('只標出和上次不同的，按「沒問題」就送出', (t) async {
    final server = FakeServer()
      ..walk = 'back'
      ..record = filled();
    await enter(t, server);
    expect(find.textContaining('1 張放風單還沒送出'), findsOneWidget);
    await press(t, '確認小黑的放風單');
    expect(find.text('要鼓勵'), findsOneWidget);
    expect(find.text('上次：主動走'), findsOneWidget);
    expect(find.text('你說「要用哄的」'), findsOneWidget);
    expect(top(t, '請看這幾項'), lessThan(top(t, '和上次一樣')), reason: '有變化的在最上面');
    expect(top(t, '走動意願'), lessThan(top(t, '大便')));
    expect(find.text('沒說到，有看到再補'), findsOneWidget);
    expect(find.text('送出就是你簽名：小美'), findsOneWidget);
    expect(server.requests, isEmpty, reason: '沒按之前不算數');

    await press(t, '沒問題，送出');
    expect(
      server.requests.last,
      'PUT /walk-records/1/1 {"cells":{"willing":{"codes":["coax"],"with_id":null},"stool":{"codes":["normal"],"with_id":null}},"note":""}',
    );
    expect(find.text('小黑的放風單送出了'), findsOneWidget);
    expect(find.text('放風單已送出'), findsOneWidget);
    expect(find.textContaining('都帶完了'), findsOneWidget);
    expect(find.text('按錯了，還在外面'), findsNothing, reason: '簽過名就不能退回去');
    await settleToast(t);
  });

  testWidgets('改一格就送出；沒看到的可以清掉', (t) async {
    final server = FakeServer()
      ..walk = 'back'
      ..record = filled();
    await enter(t, server);
    await press(t, '確認小黑的放風單');
    await press(t, '走動意願');
    await press(t, '主動走');
    expect(find.text('你改的'), findsOneWidget);
    await press(t, '大便');
    await press(t, '這次沒看到');
    await press(t, '改好了，送出');
    expect(server.requests.last, contains('"cells":{"willing":{"codes":["eager"],"with_id":null}}'));
    await settleToast(t);
  });

  testWidgets('不融洽：選是跟哪一隻', (t) async {
    final server = FakeServer()
      ..walk = 'back'
      ..record = {
        'dogs': {
          'codes': ['conflict'],
          'mark': 'changed',
          'quote': '對別的狗很兇',
        },
      };
    await enter(t, server);
    await press(t, '確認小黑的放風單');
    await press(t, '跟哪一隻？點一下選');
    await press(t, '不融洽');
    expect(find.text('跟哪一隻不融洽？'), findsOneWidget);
    expect(find.text('小黑'), findsNothing, reason: '不會是自己');
    await press(t, '小白');
    expect(find.text('不融洽（小白）'), findsOneWidget);
    await press(t, '改好了，送出');
    expect(server.requests.last, contains('"dogs":{"codes":["conflict"],"with_id":7}'));
    await settleToast(t);
  });

  testWidgets('自己點了傷病：先說會暫停，送出後看處理結果和追問', (t) async {
    final server = FakeServer()
      ..walk = 'back'
      ..record = filled()
      ..recordReport = 1
      ..reportSteps = [
        fakeReport(
          results: [
            {
              'kind': 'health',
              'text': '小黑先暫停出門，等獸醫看',
              'quote': '',
              'because': '你在放風單上選的',
              'animal_ids': [1],
            },
          ],
          question: {
            'id': 5,
            'text': '還在流血嗎？',
            'options': ['有', '沒有'],
          },
        ),
      ];
    await enter(t, server);
    await press(t, '確認小黑的放風單');
    await press(t, '外觀異常');
    expect(find.text('會先暫停出門，等獸醫看'), findsNWidgets(2));
    await press(t, '沒有異常');
    await press(t, '精神不振');
    await press(t, '皮膚異常');
    await press(t, '好了');
    expect(find.text('精神不振、皮膚異常'), findsOneWidget, reason: '選了異常，「沒有異常」就拿掉');
    await press(t, '改好了，送出');
    expect(server.requests.last, contains('"looks":{"codes":["dull","skin"]'));
    expect(find.text('小黑先暫停出門，等獸醫看'), findsOneWidget);
    expect(find.text('還在流血嗎？'), findsOneWidget);
    expect(find.text('AI 聽錯了'), findsNothing);
  });

  testWidgets('空白的先用說的；說完 AI 填，再確認', (t) async {
    final server = FakeServer()
      ..walk = 'back'
      ..mockAi = true
      ..reportSteps = [
        fakeReport(
          sheets: [
            {'round_id': 1, 'animal_id': 1, 'name': '小黑'},
          ],
        ),
      ];
    await enter(t, server);
    await press(t, '填小黑的放風單');
    expect(find.text('沒問題，送出'), findsNothing, reason: '空白的不能簽名');
    await press(t, '用說的，AI 幫你填');
    await press(t, '阿財今天有拉稀');
    server
      ..record = filled()
      ..recordFilling = true;
    await press(t, '送出');
    await t.ensureVisible(find.text('看放風單'));
    await t.tap(find.text('看放風單'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    expect(find.text('AI 正在幫你填…'), findsOneWidget);
    await t.pump(const Duration(seconds: 1));
    await t.pumpAndSettle();
    expect(find.text('要鼓勵'), findsOneWidget);
    expect(find.text('沒問題，送出'), findsOneWidget);
  });

  testWidgets('從卡片說完，直接接到放風單；看完回到任務', (t) async {
    final server = FakeServer()
      ..walk = 'back'
      ..mockAi = true
      ..record = filled()
      ..reportSteps = [
        fakeReport(
          sheets: [
            {'round_id': 1, 'animal_id': 1, 'name': '小黑'},
          ],
        ),
      ];
    await enter(t, server);
    await t.tap(find.text('說話回報'));
    await t.pumpAndSettle();
    await press(t, '阿財今天有拉稀');
    await press(t, '送出');
    await press(t, '看放風單');
    await press(t, '沒問題，送出');
    expect(find.text('放風單已送出'), findsOneWidget);
    await settleToast(t);
  });

  testWidgets('沒連上：填的都還在，再按一次', (t) async {
    final server = FakeServer()
      ..walk = 'back'
      ..record = filled();
    await enter(t, server);
    await press(t, '確認小黑的放風單');
    await press(t, '走動意願');
    await press(t, '主動走');
    server.offline = true;
    await press(t, '改好了，送出');
    expect(find.textContaining('還沒送出，現在連不上'), findsOneWidget);
    server.offline = false;
    await press(t, '改好了，送出');
    expect(server.requests.last, contains('eager'));
    await settleToast(t);
  });

  testWidgets('改了還沒送出就離開，先問一聲', (t) async {
    final server = FakeServer()
      ..walk = 'back'
      ..record = filled();
    await enter(t, server);
    await press(t, '確認小黑的放風單');
    await press(t, '走動意願');
    await press(t, '主動走');
    await press(t, '取消');
    await press(t, '繼續填');
    expect(find.text('你改的'), findsOneWidget);
    await press(t, '取消');
    await press(t, '不留，離開');
    expect(find.text('確認小黑的放風單'), findsOneWidget);
    expect(server.requests, isEmpty);
  });

  testWidgets('小螢幕加字放大 1.6 倍不破版', (t) async {
    final server = FakeServer()
      ..walk = 'back'
      ..record = {
        ...filled(),
        'looks': {
          'codes': ['dull', 'skin'],
          'mark': 'health',
          'quote': '沒什麼精神，肚子紅紅一片',
        },
      };
    await enter(t, server, textScale: 1.6, size: const Size(360, 640));
    await press(t, '確認小黑的放風單');
    for (var i = 0; i < 5; i++) {
      await t.drag(find.byType(ListView).hitTestable().first, const Offset(0, -300));
      await t.pumpAndSettle();
    }
    expect(find.byType(VetDisclaimer), findsOneWidget);
    for (var i = 0; i < 6; i++) {
      await t.drag(find.byType(ListView).hitTestable().first, const Offset(0, 300));
      await t.pumpAndSettle();
    }
    await t.scrollUntilVisible(find.text('精神不振、皮膚異常'), 80, scrollable: find.byType(Scrollable).hitTestable().first);
    await press(t, '精神不振、皮膚異常');
    expect(find.text('好了'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
