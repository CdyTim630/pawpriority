import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paw_core/paw_core.dart';
import 'package:paw_core/testing.dart';
import 'package:staff_web/basis_page.dart';
import 'package:staff_web/main.dart';
import 'package:staff_web/print_html.dart';
import 'package:staff_web/relation_graph.dart';

const wide = Size(1280, 1400), narrow = Size(420, 900);

void main() {
  Future<void> open(WidgetTester t, String name, FakeServer server, {Size size = wide}) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(StaffWeb(api: server.api));
    await t.pumpAndSettle();
    expect(find.text('小美'), findsNothing, reason: '志工不該出現在網頁端');
    await t.ensureVisible(find.text(name));
    await t.tap(find.text(name));
    await t.pumpAndSettle();
  }

  testWidgets('改時段標記沒來 → 重排 → 看差別 → 發布', (t) async {
    final server = FakeServer();
    await open(t, '阿芳', server);
    expect(find.textContaining('符合所有規則'), findsOneWidget);
    expect(find.text('09:00–10:30'), findsOneWidget);
    await t.tap(find.textContaining('明天 1/10（'));
    await t.pumpAndSettle();
    expect(find.text('10:00 離開，來不及'), findsOneWidget);
    await t.tap(find.text('今天 1/9（六）・2 隻'));
    await t.pumpAndSettle();

    await t.tap(find.text('09:00–10:30'));
    await t.pumpAndSettle();
    expect(find.text('可以帶第 1 輪'), findsOneWidget);
    await t.tap(find.text('沒來'));
    await t.pumpAndSettle();
    expect(find.text('這天不會排給小美'), findsOneWidget);
    expect(find.textContaining('會沒人帶'), findsOneWidget, reason: '改時間前就看得到哪隻狗受影響');
    await t.tap(find.text('只存時段'));
    await t.pumpAndSettle();
    expect(server.requests.single, 'PUT /shifts/2/2027-01-09 {"start":"09:00","end":"10:30","absent":true}');
    expect(find.textContaining('班表需要重排'), findsOneWidget);
    expect(find.text('發布給志工'), findsNothing, reason: '重排前沒有東西可以發布');

    await t.tap(find.widgetWithText(FilledButton, '重排'));
    await t.pumpAndSettle();
    expect(find.textContaining('志工還看不到'), findsOneWidget);
    expect(find.text('草稿：3 隻有變動'), findsOneWidget);
    expect(find.text('今天 09:30 小美 → 今天 09:30 阿傑'), findsOneWidget);
    expect(find.textContaining('小美今天沒來'), findsWidgets);
    expect(find.text('今天 10:30 阿傑（多一次）'), findsOneWidget);
    expect(find.text('原本小黑'), findsOneWidget, reason: '小美那一格留下痕跡');
    expect(server.publishedId, 1, reason: '重排不可以自動發布');

    await t.tap(find.text('發布給志工'));
    await t.pumpAndSettle();
    expect(server.publishedId, 2);
    expect(find.textContaining('已發布，志工會看到'), findsOneWidget);
  });

  testWidgets('列印放風單：印後端給的那一頁', (t) async {
    await open(t, '阿芳', FakeServer());
    printedHtml = null;
    await t.tap(find.text('列印放風單'));
    await t.pumpAndSettle();
    expect(printedHtml, '<html>print</html>');
  });

  testWidgets('提問：資深不在由帶班者回答，在場只顯示進度', (t) async {
    final server = FakeServer()
      ..boardQuestion = {
        'id': 6, 'text': '黑妞現在還是只有資深志工能帶嗎？', 'options': ['還是只有資深能帶', '可能不用了，請資深評估', '不確定'], //
        'asked_name': '阿芳', 'mine': true, 'answer': null, 'why': '如果一般志工也能帶，能多 1 隻狗出門',
      };
    await open(t, '阿芳', server, size: narrow);
    await t.scrollUntilVisible(
      find.text('可能不用了，請資深評估'),
      200,
      scrollable: find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)).first,
    );
    await t.ensureVisible(find.text('可能不用了，請資深評估'));
    await t.pumpAndSettle();
    expect(find.textContaining('能多 1 隻狗出門'), findsOneWidget);
    await t.tap(find.text('可能不用了，請資深評估'));
    await t.pumpAndSettle();
    expect(server.requests.single, 'POST /questions/6/answer {"answer":"可能不用了，請資深評估"}');
    // 班表比較高，卡片收起後會捲到畫面上方
    expect(find.text('阿芳回答：可能不用了，請資深評估。規則沒有改變。', skipOffstage: false), findsOneWidget);
    expect(find.text('不確定', skipOffstage: false), findsNothing);

    server.boardQuestion = {...server.boardQuestion!, 'answer': null, 'mine': false, 'asked_name': '小美'};
    await t.pump(const Duration(seconds: 3));
    await t.pumpAndSettle();
    expect(find.text('已經問小美，等回答。', skipOffstage: false), findsOneWidget);
    expect(find.text('不確定', skipOffstage: false), findsNothing);
  });

  testWidgets('滑鼠拖時段下緣：放開先開對話框，按了才存', (t) async {
    final server = FakeServer();
    await open(t, '阿芳', server);
    final head = t.getCenter(find.text('09:00–10:30'));
    // 小美那一欄最下面的把手
    final column = find.byWidgetPredicate((w) => w is MouseRegion && w.cursor == SystemMouseCursors.resizeUpDown);
    final ends = [for (var i = 0; i < column.evaluate().length; i++) t.getCenter(column.at(i))]
      ..sort((a, b) => (a.dx - head.dx).abs().compareTo((b.dx - head.dx).abs()));
    final bottom = ends.take(2).reduce((a, b) => a.dy > b.dy ? a : b);
    final drag = await t.startGesture(bottom, kind: PointerDeviceKind.mouse);
    // 一小時 74 點高
    await drag.moveBy(const Offset(0, 37));
    await drag.moveBy(const Offset(0, 37));
    await drag.up();
    await t.pumpAndSettle();
    expect(server.requests, isEmpty, reason: '放開不能直接存');
    await t.tap(find.text('只存時段'));
    await t.pumpAndSettle();
    expect(server.requests.single, 'PUT /shifts/2/2027-01-09 {"start":"09:00","end":"11:30","absent":false}');
  });

  testWidgets('不能發布時說明原因', (t) async {
    final server = FakeServer()
      ..hasDraft = true
      ..publishError = {
        'message': '狀況變了，這份草稿不能發布，請重排',
        'violations': ['豆豆暫停出門'],
      };
    await open(t, '阿芳', server);
    await t.tap(find.text('發布給志工'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    expect(find.textContaining('豆豆暫停出門'), findsOneWidget);
    expect(server.publishedId, 1);
  });

  testWidgets('清走道要先確認；看草稿時不能按', (t) async {
    final server = FakeServer()..hasDraft = true;
    await open(t, '阿芳', server);
    expect(find.text('已清走道'), findsNothing);
    await t.tap(find.text('目前班表'));
    await t.pumpAndSettle();

    await t.tap(find.text('已清走道'));
    await t.pumpAndSettle();
    await t.tap(find.text('還沒'));
    await t.pumpAndSettle();
    expect(server.corridorCleared, isFalse);

    await t.tap(find.text('已清走道'));
    await t.pumpAndSettle();
    await t.tap(find.text('已清走道').last);
    await t.pumpAndSettle();
    expect(server.corridorCleared, isTrue);
    expect(find.text('小黑已回籠，走道已清'), findsOneWidget);
  });

  testWidgets('名冊把等最久的排前面', (t) async {
    await open(t, '阿芳', FakeServer());
    await t.tap(find.text('動物名冊'));
    await t.pumpAndSettle();
    expect(t.widgetList<DogCard>(find.byType(DogCard)).map((c) => c.animal.name), ['小黑', '豆豆', '小白']);
    expect(find.text('小黑 12 天'), findsOneWidget);
    expect(find.byType(VetDisclaimer), findsNothing);
  });

  testWidgets('名冊可以用編號找狗', (t) async {
    await open(t, '阿芳', FakeServer());
    await t.tap(find.text('動物名冊'));
    await t.pumpAndSettle();
    expect(find.text('1150107-M-001'), findsOneWidget);
    Iterable<String> shown() => t.widgetList<DogCard>(find.byType(DogCard)).map((c) => c.animal.name);
    await t.enterText(find.byType(TextField), '0107');
    await t.pumpAndSettle();
    expect(shown(), ['小白']);
    await t.enterText(find.byType(TextField), '9999');
    await t.pumpAndSettle();
    expect(shown(), isEmpty);
    expect(find.textContaining('找不到這隻狗'), findsOneWidget);
  });

  for (final size in [wide, narrow]) {
    testWidgets('名冊點一隻狗看身分卡，再回名冊（寬 ${size.width}）', (t) async {
      await open(t, '林獸醫', FakeServer(), size: size);
      await t.ensureVisible(find.text('動物名冊'));
      await t.tap(find.text('動物名冊')); // 獸醫一打開是案件
      await t.pumpAndSettle();
      await t.ensureVisible(find.text('小黑'));
      await t.pumpAndSettle();
      await t.tap(find.text('小黑'));
      await t.pumpAndSettle();
      expect(find.text('米克斯'), findsWidgets);
      expect(find.text('那天第 1 隻'), findsOneWidget);
      expect(find.text('524 天'), findsOneWidget);
      await t.scrollUntilVisible(find.text('「今天很乖」'), 200, scrollable: find.byType(Scrollable).last);
      await t.scrollUntilVisible(find.byType(VetDisclaimer), 200, scrollable: find.byType(Scrollable).last);
      expect(t.takeException(), isNull);
      await t.tap(find.widgetWithText(TextButton, '動物名冊'));
      await t.pumpAndSettle();
      expect(find.byType(DogCard), findsWidgets);
    });

    testWidgets('排班依據：點狗看原因，調順序後重排（寬 ${size.width}）', (t) async {
      final server = FakeServer()..basisChanges = ['豆豆暫停出門'];
      await open(t, '阿芳', server, size: size);
      await t.tap(find.text('為什麼這樣排'));
      await t.pumpAndSettle();
      expect(find.textContaining('排完之後又有新狀況'), findsOneWidget);
      expect(find.textContaining('一句話怎麼變成班表'), findsOneWidget);
      expect(find.text('「小白先走，小黑才肯跟上」'), findsWidgets);
      final list = find.descendant(of: find.byType(BasisPage), matching: find.byType(Scrollable)).first;
      await t.scrollUntilVisible(find.text('關係與規則'), 200, scrollable: list);
      await t.ensureVisible(find.text('關係與規則'));
      await t.pumpAndSettle();
      await t.tap(find.text('關係與規則'));
      await t.pumpAndSettle();

      final dog = find.descendant(of: find.byType(RelationGraph), matching: find.text('小黑'));
      await t.scrollUntilVisible(dog, 200, scrollable: list);
      await t.ensureVisible(dog);
      await t.pumpAndSettle();
      await t.tap(dog);
      await t.pumpAndSettle();
      await t.scrollUntilVisible(find.text('小黑的規則'), 200, scrollable: list);
      await t.scrollUntilVisible(find.text('一隻一隻看'), -200, scrollable: list);
      await t.tap(find.text('一隻一隻看'));
      await t.pumpAndSettle();
      await t.scrollUntilVisible(find.text('小黑為什麼這樣排'), 200, scrollable: list);
      expect(find.text('要小白陪，兩隻排在同一輪'), findsOneWidget);
      expect(find.text('排在這裡，小美帶'), findsOneWidget);
      expect(find.text('一天出門一次，已排 09:30'), findsWidgets);
      await t.scrollUntilVisible(find.text('先後順序'), -200, scrollable: list);
      await t.ensureVisible(find.text('先後順序'));
      await t.pumpAndSettle();
      await t.tap(find.text('先後順序'));
      await t.pumpAndSettle();

      expect(find.text('用新順序重排'), findsNothing);
      await t.scrollUntilVisible(find.text('一定要守，不能調整'), 200, scrollable: list);
      await t.pumpAndSettle();
      await t.ensureVisible(find.byTooltip('往前').last);
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('往前').last);
      await t.pumpAndSettle();
      await t.ensureVisible(find.text('用新順序重排'));
      await t.pumpAndSettle();
      await t.tap(find.text('用新順序重排'));
      await t.pumpAndSettle();
      expect(server.requests.single, contains('"corridor_clears","fewest_changes","long_waiters_first"'));
      expect(server.publishedId, 1, reason: '重排不可以自動發布');
      expect(t.takeException(), isNull);
    });
  }

  testWidgets('獸醫端有獸醫聲明，沒有班表', (t) async {
    await open(t, '林獸醫', FakeServer(), size: narrow);
    expect(find.text('班表'), findsNothing);
    await t.scrollUntilVisible(find.byType(VetDisclaimer), 200, scrollable: find.byType(Scrollable).last);
    expect(find.text(VetDisclaimer.text), findsOneWidget);
  });

  testWidgets('看狗：每隻狗什麼時候出門；點一隻看為什麼', (t) async {
    await open(t, '阿芳', FakeServer()..hasDraft = true);
    await t.tap(find.text('看狗'));
    await t.pumpAndSettle();
    expect(find.text('阿傑帶'), findsNWidgets(2));
    expect(find.text('原本小美'), findsOneWidget);
    expect(find.text('暫停出門'), findsOneWidget);
    await t.tap(find.text('原本小美'));
    await t.pumpAndSettle();
    expect(find.text('小黑為什麼這樣排'), findsOneWidget);
    await t.tap(find.textContaining('回班表'));
    await t.pumpAndSettle();
    expect(find.text('阿傑帶'), findsNWidgets(2), reason: '回來還是看狗');
  });

  testWidgets('班表在窄畫面、字放大 1.6 倍不破版', (t) async {
    t.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    await open(t, '阿芳', FakeServer()..hasDraft = true, size: narrow);
    await t.scrollUntilVisible(
      find.text('這兩天不出門'),
      200,
      scrollable: find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.down).first,
    );
    expect(t.takeException(), isNull);
  });

  Map<String, Object?> inbox() => {
    'rules': [
      {
        'id': 8, 'type': 'conflict', 'animal_id': 1, 'with_id': 7, 'status': 'held', 'source': 'report', 'text': '小黑和小白不能碰面', //
        'sources': [
          {'user_name': '阿傑', 'quote': '小黑會咬小白', 'hearsay': true},
        ],
      },
      {
        'id': 6, 'type': 'handler', 'animal_id': 8, 'with_id': null, 'status': 'held', 'source': 'system_default', 'text': '豆豆只有資深志工能帶', //
        'sources': <Object>[],
      },
    ],
    'evaluations': [
      {'id': 1, 'animal_id': 7, 'text': '小白只有資深志工能帶', 'user_name': '小安', 'quote': '誰都能牽了'},
    ],
    'unclear': [
      {
        'report_id': 3, 'user_name': '小安', 'text': '那隻黑的今天走路怪怪的', 'hint_name': null, //
        'results': ['有狗不舒服，但聽不出是哪一隻。'],
      },
    ],
  };

  testWidgets('待確認：對照原句後確認、修改、不採用、處理沒聽懂的', (t) async {
    final server = FakeServer()..inboxBody = inbox();
    await open(t, '阿芳', server);
    await t.tap(find.text('待確認'));
    await t.pumpAndSettle();
    expect(find.text('阿傑聽說：「小黑會咬小白」'), findsOneWidget);
    expect(find.text('不採用'), findsOneWidget, reason: '新狗的預設限制不能不採用');

    await t.tap(find.text('確認沒錯').first);
    await t.pumpAndSettle();
    await t.tap(find.text('不採用'));
    await t.pumpAndSettle();
    await t.tap(find.text('處理好了'));
    await t.pumpAndSettle();
    expect(server.requests, ['POST /rules/8/confirm', 'POST /rules/8/reject', 'POST /reports/3/resolve']);

    await t.tap(find.text('修改'));
    await t.pumpAndSettle();
    await t.tap(find.text('只有資深能帶'));
    await t.pumpAndSettle();
    await t.tap(find.text('改好了'));
    await t.pumpAndSettle();
    expect(server.requests.last, 'PATCH /rules/8 {"type":"handler","animal_id":1,"with_id":null}');
  });

  testWidgets('待確認在窄畫面不破版；沒事時說明', (t) async {
    final server = FakeServer()..inboxBody = inbox();
    await open(t, '阿芳', server, size: narrow);
    await t.tap(find.text('待確認'));
    await t.pumpAndSettle();
    await t.scrollUntilVisible(find.text('可能不用這麼嚴了'), 200, scrollable: find.byType(Scrollable).last);
    expect(t.takeException(), isNull);
    server.inboxBody = {'rules': <Object>[], 'evaluations': <Object>[], 'unclear': <Object>[]};
    await t.pump(const Duration(seconds: 3));
    await t.pumpAndSettle();
    expect(find.text('都處理完了。'), findsOneWidget);
  });
}
