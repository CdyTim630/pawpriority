import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paw_core/paw_core.dart';
import 'package:paw_core/testing.dart';
import 'package:volunteer_app/body_picker.dart';
import 'package:volunteer_app/device_store.dart';
import 'package:volunteer_app/main.dart';
import 'package:volunteer_app/photo_page.dart';

import 'app_test.dart' show FakeMic;
import 'helpers.dart';

void main() {
  Future<void> open(
    WidgetTester t,
    FakeServer server, {
    DeviceStore? store,
    TakePhoto? take,
    double textScale = 1,
    Size size = const Size(390, 844),
  }) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    t.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(t.view.reset);
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    await t.pumpWidget(
      VolunteerApp(
        key: UniqueKey(),
        api: server.api,
        voice: FakeMic.new,
        takePhoto: take ?? ({required camera}) async => fakePhoto,
        store: store ?? MemoryStore(),
        bundled: bundledPlaces(),
      ),
    );
    await t.pumpAndSettle();
    await t.scrollUntilVisible(find.text('小美'), 80, scrollable: find.byType(Scrollable).first);
    await t.ensureVisible(find.text('小美'));
    await t.pumpAndSettle();
    await t.tap(find.text('小美'));
    await t.pumpAndSettle();
  }

  Future<void> tap(WidgetTester t, Finder what) async {
    await t.ensureVisible(what);
    await t.pumpAndSettle();
    await t.tap(what);
    await t.pumpAndSettle();
  }

  Future<void> shoot(WidgetTester t, String answer) async {
    await t.scrollUntilVisible(find.text('拍便便'), 200, scrollable: find.byType(Scrollable).first);
    await tap(t, find.text('拍便便').first);
    await tap(t, find.text('拍照'));
    await t.scrollUntilVisible(find.text(answer), 120, scrollable: find.byType(Scrollable).last);
    await tap(t, find.text(answer));
    await tap(t, find.text('送出'));
  }

  final paused = fakeReport(
    text: '拍了便便照片：是稀的',
    results: [
      {
        'kind': 'health',
        'text': '小黑先暫停出門，等獸醫看',
        'quote': '是稀的',
        'animal_ids': [1],
      },
    ],
    question: {
      'id': 5,
      'text': '有看到血嗎？',
      'options': ['有', '沒有', '不確定'],
    },
  );

  testWidgets('從任務卡拍一張、回答是稀的：送出後看到處理結果，再問有沒有血', (t) async {
    final server = FakeServer()..reportSteps = [paused];
    await open(t, server);
    await shoot(t, '是稀的');
    expect(server.requests.single, 'POST /stool-photos yes <${fakePhoto.length} bytes>');
    expect(server.reports.single['animal_id'], isNotNull);
    expect(find.text('小黑先暫停出門，等獸醫看'), findsOneWidget);
    expect(find.text('有看到血嗎？'), findsOneWidget);
    expect(find.byType(VetDisclaimer), findsOneWidget);
    expect(find.text('AI 聽錯了'), findsNothing);
    await tap(t, find.text('再拍一張'));
    expect(find.text('拍照'), findsOneWidget);
  });

  testWidgets('沒回答是不是稀的，不能送出；取消拍照留在原頁', (t) async {
    final server = FakeServer();
    var cancel = true;
    await open(t, server, take: ({required camera}) async => cancel ? null : fakePhoto);
    await tap(t, find.text('拍便便').first);
    await tap(t, find.text('拍照'));
    expect(find.text('拍照'), findsOneWidget);
    cancel = false;
    await tap(t, find.text('從相簿選'));
    await tap(t, find.text('送出'));
    expect(server.reports, isEmpty);
  });

  testWidgets('沒有相機或沒允許：說明原因，還是可以用示範照片', (t) async {
    final server = FakeServer();
    await open(
      t,
      server,
      take: ({required camera}) async => throw PlatformException(code: camera ? 'no_available_camera' : 'photo_access_denied'),
    );
    await tap(t, find.text('拍便便').first);
    await tap(t, find.text('拍照'));
    expect(find.textContaining('請從相簿選一張'), findsOneWidget);
    await tap(t, find.text('從相簿選'));
    expect(find.textContaining('還沒有允許使用'), findsOneWidget);
    await tap(t, find.text('不成形的'));
    expect(find.text('是不是稀的？'), findsOneWidget);
  });

  testWidgets('斷線：照片先存手機，關掉 App 再開會補送一筆，照片刪掉', (t) async {
    final server = FakeServer()..reportSteps = [paused];
    final store = MemoryStore();
    await open(t, server, store: store);
    await tap(t, find.text('拍便便').first);
    await tap(t, find.text('拍照'));
    await tap(t, find.text('是稀的'));
    server.offline = true;
    await tap(t, find.text('送出'));
    expect(find.text('先存在手機裡'), findsOneWidget);
    expect(find.text('有危險，按急件'), findsOneWidget);
    expect(store.files.keys.single, endsWith('.jpg'));

    server.offline = false;
    await open(t, server, store: store);
    await t.pump(const Duration(seconds: 5));
    await t.pumpAndSettle();
    expect(server.reports.single['loose'], 'yes');
    expect(store.files, isEmpty);
    expect(find.text('回報已補送，還有一題想問你'), findsOneWidget);
    await t.pump(const Duration(seconds: 30));
    expect(server.reports, hasLength(1));
  });

  testWidgets('後端收到了但回覆不見：用同一個編號重送，只有一筆', (t) async {
    final server = FakeServer()..reportSteps = [paused];
    await open(t, server);
    await tap(t, find.text('拍便便').first);
    await tap(t, find.text('拍照'));
    await tap(t, find.text('是稀的'));
    server.loseReplies = 1;
    await tap(t, find.text('送出'));
    await t.pump(const Duration(seconds: 5));
    await t.pumpAndSettle();
    expect(server.requests.where((r) => r.startsWith('POST /stool-photos')), hasLength(2));
    expect(server.reports, hasLength(1));
    expect(find.text('已補送'), findsOneWidget);
  });

  testWidgets('後端說照片不行：留在原頁說明，不存起來', (t) async {
    final server = FakeServer()..rejectReport = '照片讀不到，請再拍一張';
    await open(t, server);
    await shoot(t, '不是');
    expect(find.text('還沒送出。照片讀不到，請再拍一張'), findsOneWidget);
    expect(find.text('先存在手機裡'), findsNothing);
  });

  // --- 傷口 ---
  final hurt = fakeReport(
    results: [
      {
        'kind': 'health',
        'text': '小黑：大傷口。已先暫停出門，等獸醫看過。',
        'quote': '後腳，大約掌心大',
        'animal_ids': [1],
      },
    ],
  );

  Future<void> shootWound(WidgetTester t, {bool byChip = false}) async {
    await t.scrollUntilVisible(find.text('拍傷口'), 200, scrollable: find.byType(Scrollable).first);
    await tap(t, find.text('拍傷口').first);
    await t.scrollUntilVisible(find.text('拍照'), 120, scrollable: find.byType(Scrollable).last);
    await tap(t, find.text('拍照'));
    if (byChip) {
      await t.scrollUntilVisible(find.text('後腳'), 120, scrollable: find.byType(Scrollable).last);
      await tap(t, find.text('後腳'));
    } else {
      await t.ensureVisible(find.byKey(const Key('body')));
      await t.pumpAndSettle();
      final box = t.getRect(find.byKey(const Key('body')));
      await t.tapAt(box.topLeft + Offset(92, 185) * (box.width / 340));
      await t.pumpAndSettle();
    }
    await t.scrollUntilVisible(find.text('大約掌心大'), 120, scrollable: find.byType(Scrollable).last);
    await tap(t, find.text('大約掌心大'));
  }

  testWidgets('拍傷口：在狗身上點部位、選大小，送出後看到暫停', (t) async {
    final server = FakeServer()..reportSteps = [hurt];
    await open(t, server);
    await shootWound(t);
    await tap(t, find.text('送出'));
    expect(server.requests.single, 'POST /wound-photos hind palm <${fakePhoto.length} bytes>');
    expect(find.text('小黑：大傷口。已先暫停出門，等獸醫看過。'), findsOneWidget);
    expect(find.byType(VetDisclaimer), findsOneWidget);
    expect(find.text('AI 聽錯了'), findsNothing);
  });

  testWidgets('拍傷口：部位和大小都選了才能送出；先提醒大量流血要按急件', (t) async {
    final server = FakeServer();
    await open(t, server);
    await tap(t, find.text('拍傷口').first);
    expect(find.textContaining('直接按右上角急件'), findsOneWidget);
    await tap(t, find.text('小擦傷（示意圖）'));
    await tap(t, find.text('送出'));
    await tap(t, find.text('耳朵'));
    await tap(t, find.text('送出'));
    expect(server.reports, isEmpty);
  });

  testWidgets('拍傷口斷線：存手機，補送一筆，部位和大小不變', (t) async {
    final server = FakeServer()..reportSteps = [hurt];
    final store = MemoryStore();
    await open(t, server, store: store);
    await shootWound(t);
    server.offline = true;
    await tap(t, find.text('送出'));
    expect(find.text('先存在手機裡'), findsOneWidget);
    expect(find.text('拍了傷口照片：後腳，大約掌心大'), findsOneWidget);
    server.offline = false;
    await open(t, server, store: store);
    await t.pump(const Duration(seconds: 5));
    await t.pumpAndSettle();
    expect((server.reports.single['part'], server.reports.single['size']), ('hind', 'palm'));
    expect(store.files, isEmpty);
  });

  testWidgets('拍傷口：小手機、字放大 1.6 倍不破版', (t) async {
    final server = FakeServer()..reportSteps = [hurt];
    await open(t, server, textScale: 1.6, size: const Size(320, 568));
    await shootWound(t, byChip: true);
    await tap(t, find.text('送出'));
    expect(find.textContaining('大傷口'), findsOneWidget);
  });

  test('輪廓上每一塊都點得到，離太遠不算', () {
    const at = {
      WoundPart.head: Offset(300, 70), WoundPart.ear: Offset(238, 56), WoundPart.neck: Offset(246, 96), WoundPart.back: Offset(150, 90), //
      WoundPart.belly: Offset(160, 125), WoundPart.front: Offset(214, 190), WoundPart.hind: Offset(92, 190), WoundPart.tail: Offset(24, 34),
    };
    at.forEach((part, p) => expect(partAt(p), part));
    expect(at.keys.toSet(), WoundPart.values.toSet());
    expect(partAt(const Offset(320, 200)), isNull);
  });

  testWidgets('小手機、字放大 1.6 倍不破版', (t) async {
    final server = FakeServer()..reportSteps = [paused];
    await open(t, server, textScale: 1.6, size: const Size(320, 568));
    await shoot(t, '看不出來');
    expect(find.text('小黑先暫停出門，等獸醫看'), findsOneWidget);
  });
}
