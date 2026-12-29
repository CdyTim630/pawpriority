import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paw_core/paw_core.dart';
import 'package:paw_core/testing.dart';
import 'package:staff_web/main.dart';
import 'package:staff_web/stool_parts.dart';

void main() {
  Future<void> open(
    WidgetTester t,
    FakeServer server, {
    String who = '林獸醫',
    Size size = const Size(1280, 1800),
    double textScale = 1,
  }) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    t.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(t.view.reset);
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    await t.pumpWidget(StaffWeb(api: server.api));
    await t.pumpAndSettle();
    await t.ensureVisible(find.text(who));
    await t.tap(find.text(who));
    await t.pumpAndSettle();
  }

  Future<void> tap(WidgetTester t, Finder what) async {
    await t.ensureVisible(what);
    await t.pumpAndSettle();
    await t.tap(what);
    await t.pumpAndSettle();
  }

  FakeServer some() => FakeServer()
    ..stools = [
      fakeStool(4, '豆豆', loose: 'yes'),
      fakeStool(3, '小黑', dog: 1, ai: 3.5, action: 'look', sex: 'F'),
      fakeStool(2, '小白', dog: 7, ai: null),
      fakeStool(1, '小白', dog: 7, day: '01'),
    ];

  testWidgets('便便紀錄：預設近 7 天，可以用時間、分數、性別和名字篩選', (t) async {
    await open(t, some());
    await tap(t, find.text('便便紀錄'));
    expect(find.text('3 張'), findsOneWidget);
    expect(find.byType(VetDisclaimer), findsOneWidget);
    expect(find.text('說法不同，請看照片'), findsOneWidget); // 志工說稀的，AI 判 2.5
    await tap(t, find.text('全部').first);
    expect(find.text('4 張'), findsOneWidget);
    await tap(t, find.text('稀的'));
    expect(find.text('豆豆・公'), findsOneWidget);
    expect(find.text('1 張'), findsOneWidget);
    await tap(t, find.text('沒有分數'));
    expect(find.text('太模糊，AI 沒判分'), findsOneWidget);
    await tap(t, find.text('母'));
    expect(find.textContaining('沒有符合的照片'), findsOneWidget);
    await tap(t, find.text('要看一眼'));
    expect(find.text('小黑・母'), findsOneWidget);
    await t.enterText(find.byType(TextField), '小白');
    await t.pumpAndSettle();
    expect(find.textContaining('沒有符合的照片'), findsOneWidget);
  });

  testWidgets('改分數：送出獸醫的分數，改低時說明還在暫停', (t) async {
    final server = some();
    await open(t, server);
    await tap(t, find.text('便便紀錄'));
    await tap(t, find.byType(StoolCard).first);
    expect(find.text('你判幾分？'), findsOneWidget);
    await tap(t, find.widgetWithText(ChoiceChip, '2.5　形狀清楚'));
    expect(server.requests.last, 'PUT /stool-photos/4/score {"score":2.5}');
    expect(find.textContaining('還在暫停，要到案件按「可以放風」'), findsOneWidget);
    await tap(t, find.text('關閉'));
    expect(find.text('獸醫判 2.5 分'), findsOneWidget);
    expect(find.text('說法不同，請看照片'), findsNothing);
  });

  testWidgets('案件頁看得到那隻狗的照片；沒有照片就不顯示', (t) async {
    final server = some();
    await open(t, server);
    await tap(t, find.text('豆豆'));
    expect(find.text('便便照片'), findsOneWidget);
    expect(find.byType(StoolCard), findsOneWidget);
    server.stools = [];
    await t.pump(const Duration(seconds: 3));
    await t.pumpAndSettle();
    expect(find.text('便便照片'), findsNothing);
  });

  testWidgets('帶班者沒有便便紀錄', (t) async {
    await open(t, some(), who: '阿芳');
    expect(find.text('便便紀錄'), findsNothing);
  });

  testWidgets('窄畫面、字放大 1.6 倍不破版', (t) async {
    await open(t, some(), size: const Size(390, 844), textScale: 1.6);
    await tap(t, find.text('便便紀錄'));
    await t.scrollUntilVisible(
      find.text('豆豆・公'),
      300,
      scrollable: find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)).first,
    );
    await tap(t, find.byType(StoolCard).first);
    expect(find.text('你判幾分？'), findsOneWidget);
  });

  testWidgets('案件：看得到傷口照片、部位、大小，可以放大；綠級寫排進星期一', (t) async {
    final server = FakeServer()
      ..cases = [
        {
          ...fakeCase(9, '阿財'),
          'wound_photos': 2,
          'wounds': [
            {'id': 2, 'at': '2027-01-09T09:20:00+08:00', 'user_name': '阿傑', 'part': '後腳', 'size': '比硬幣小', 'clear': false},
            {'id': 1, 'at': '2027-01-08T09:20:00+08:00', 'user_name': '小安', 'part': '後腳', 'size': '比硬幣小', 'clear': true},
          ],
        },
      ];
    await open(t, server);
    expect(find.text('可以等・排進星期一看診（1/11）'), findsOneWidget);
    expect(find.text('傷口照片 2'), findsOneWidget);
    expect(find.textContaining('超時'), findsNothing);
    await tap(t, find.text('阿財'));
    expect(find.text('後腳・比硬幣小'), findsNWidgets(2));
    expect(find.text('有點模糊'), findsOneWidget);
    await tap(t, find.text('後腳・比硬幣小').first);
    expect(find.text('關閉'), findsOneWidget);
  });

  testWidgets('分級表：綠級寫排進下次看診', (t) async {
    await open(t, FakeServer());
    await tap(t, find.text('分級表'));
    expect(find.text('排進下次看診'), findsOneWidget);
  });
}
