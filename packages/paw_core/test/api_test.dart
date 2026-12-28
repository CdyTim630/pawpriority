import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paw_core/paw_core.dart';
import 'package:paw_core/testing.dart';

Matcher fails(String text) => throwsA(isA<ApiException>().having((e) => e.message, 'message', contains(text)));

void main() {
  test('中文名字和身分解析正確', () async {
    final data = await FakeServer().api.bootstrap(1);
    expect(data.user.role, Role.lead);
    expect(data.animals.map((a) => a.name), ['小白', '小黑', '豆豆']);
    expect(data.pausedCount, 1);
  });

  test('錯誤訊息看得懂', () async {
    await expectLater((FakeServer()..failures = 1).api.demoUsers(), fails('連不上'));
    await expectLater(FakeServer().api.bootstrap(99), fails('身分'));
    await expectLater(FakeServer().api.publish(1, 9), fails('Not Found'));
  });

  test('不能發布時帶出違規清單', () async {
    final server = FakeServer()
      ..publishError = {
        'message': '請重排',
        'violations': ['豆豆暫停出門'],
      };
    await expectLater(server.api.publish(1, 2), throwsA(isA<ApiException>().having((e) => e.details, 'details', ['豆豆暫停出門'])));
  });

  test('日期用收容所的日期，不受手機時區影響', () {
    const now = '2027-01-09T00:30:00+08:00';
    expect(dayLabel('2027-01-09', now), '今天 1/9（六）');
    expect(dayLabel('2027-01-10', now), '明天 1/10（日）');
    expect(dayLabel('2027-01-11', now), '1/11（一）');
  });

  test('看不懂的出籠狀態當作不能出門', () => expect(OutStatus.parse('something_new'), OutStatus.hold));

  testWidgets('更新失敗時保留舊資料，恢復後提示消失', (t) async {
    var n = 0;
    await t.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Polled<int>(
          every: const Duration(seconds: 3),
          load: () async => ++n == 2 ? throw const ApiException('斷線') : n,
          builder: (_, data, _) => Text('第 $data 次'),
        ),
      ),
    );
    await t.pump();
    expect(find.text('第 1 次'), findsOneWidget);
    await t.pump(const Duration(seconds: 3));
    await t.pump();
    expect(find.text('第 1 次'), findsOneWidget);
    expect(find.textContaining('稍早的資料'), findsOneWidget);
    await t.pump(const Duration(seconds: 3));
    await t.pump();
    expect(find.text('第 3 次'), findsOneWidget);
    expect(find.textContaining('稍早的資料'), findsNothing);
  });
}
