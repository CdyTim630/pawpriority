import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paw_core/paw_core.dart';
import 'package:paw_core/testing.dart';
import 'package:staff_web/main.dart';
import 'package:staff_web/relation_graph.dart';
import 'package:staff_web/section.dart';

Map<String, dynamic> dog(int id) => {
  'animal_id': id,
  'name': '狗$id',
  'wait_days': 3,
  'paused': false,
  'senior_only': false,
  'scheduled': false,
  'reasons': <String>[],
  'cells': <Object>[],
};

void main() {
  testWidgets('換成中型收容所：先問一次，取消就不換', (t) async {
    final server = FakeServer();
    await t.pumpWidget(StaffWeb(api: server.api));
    await t.pumpAndSettle();
    expect(find.text('150 隻狗'), findsOneWidget);

    await t.tap(find.text('中型收容所'));
    await t.pumpAndSettle();
    await t.tap(find.text('取消'));
    await t.pumpAndSettle();
    expect(server.shelter, 'small');

    await t.tap(find.text('中型收容所'));
    await t.pumpAndSettle();
    await t.tap(find.text('換'));
    await t.pumpAndSettle();
    expect(server.shelter, 'medium');
    expect(find.text('阿芳'), findsOneWidget, reason: '換完還在選身分');
  });

  testWidgets('項目多時先列一部分', (t) async {
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ShowMore(total: 30, first: 5, unit: '隻', builder: (n) => Text('列了 $n')),
        ),
      ),
    );
    expect(find.text('列了 5'), findsOneWidget);
    await t.tap(find.text('看全部 30 隻'));
    await t.pump();
    expect(find.text('列了 30'), findsOneWidget);
  });

  testWidgets('關係很多時分組畫，選到的那組在最前面', (t) async {
    t.view.physicalSize = const Size(1200, 2400);
    addTearDown(t.view.reset);
    int? picked = 20;
    final rules = [
      for (var i = 1; i < 21; i += 2)
        CareRule.fromJson({
          'id': i,
          'type': i % 4 == 1 ? 'conflict' : 'needs',
          'animal_id': i,
          'with_id': i + 1,
          'status': 'active',
          'text': '狗$i 和狗${i + 1}',
          'source': 'manual',
          'sources': <Object>[],
        }),
    ];
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: RelationGraph(
              dogs: [for (var i = 1; i <= 40; i++) BasisDog.fromJson(dog(i))],
              rules: rules,
              selected: picked,
              onSelect: (id) => picked = id,
              center: const SizedBox(),
            ),
          ),
        ),
      ),
    );
    expect(find.text('其他 20 隻還沒有關係紀錄'), findsOneWidget);
    expect(t.getTopLeft(find.text('狗20')).dy, lessThan(t.getTopLeft(find.text('狗1')).dy));
    await t.tap(find.text('狗2'));
    expect(picked, 2);
    expect(t.takeException(), isNull);
  });
}
