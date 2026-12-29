import 'dart:typed_data';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paw_core/paw_core.dart';
import 'package:paw_core/testing.dart';
import 'package:volunteer_app/client_id.dart';
import 'package:volunteer_app/device_store.dart';
import 'package:volunteer_app/ios.dart';
import 'package:volunteer_app/main.dart';
import 'package:volunteer_app/voice.dart';

import 'helpers.dart';

class FakeMic implements VoiceRecorder {
  bool permission = true;
  Uint8List? sound = wavOf(Uint8List(32000));
  final calls = <String>[];

  @override
  Future<bool> allowed() async => permission;
  @override
  Future<void> start() async => calls.add('start');
  @override
  Future<Uint8List?> stop() async {
    calls.add('stop');
    return sound;
  }

  @override
  Future<void> cancel() async => calls.add('cancel');
  @override
  Future<void> dispose() async {}
}

void main() {
  final mic = FakeMic();
  setUp(() {
    mic
      ..permission = true
      ..sound = wavOf(Uint8List(32000));
    mic.calls.clear();
  });
  Future<void> open(WidgetTester t, FakeServer server, {double textScale = 1, Size size = const Size(390, 844)}) async {
    t.view.physicalSize = size;
    t.view.devicePixelRatio = 1;
    t.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(t.view.reset);
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    await t.pumpWidget(VolunteerApp(api: server.api, voice: () => mic, store: MemoryStore(), bundled: bundledPlaces()));
    await t.pumpAndSettle();
  }

  Future<void> enter(WidgetTester t, FakeServer server, {double textScale = 1, Size size = const Size(390, 844)}) async {
    await open(t, server, textScale: textScale, size: size);
    await t.scrollUntilVisible(find.text('小美'), 80, scrollable: find.byType(Scrollable).first);
    await t.ensureVisible(find.text('小美'));
    await t.pumpAndSettle();
    await t.tap(find.text('小美'));
    await t.pumpAndSettle();
  }

  Map<String, Object?> ask() => {
    'id': 6, 'text': '小黑現在還是要布丁陪才肯走嗎？', 'options': ['還是要布丁陪', '可能不用了，請資深評估', '不確定'], //
    'note': '原本的紀錄：「布丁先走，小黑才肯跟上」', 'animal_ids': [1, 2],
  };

  for (final scale in [1.0, 1.6]) {
    testWidgets('首頁一次一題，按了就消失（字 $scale 倍）', (t) async {
      final server = FakeServer()..question = ask();
      await enter(t, server, textScale: scale, size: const Size(360, 740));
      expect(find.text('有一題想問你'), findsOneWidget);
      expect(find.textContaining('原本的紀錄'), findsOneWidget);
      final loosen = find.text('可能不用了，請資深評估');
      await t.ensureVisible(loosen);
      await t.pumpAndSettle();
      await t.tap(loosen);
      await t.pumpAndSettle();
      expect(server.requests.single, 'POST /questions/6/answer {"answer":"可能不用了，請資深評估"}');
      expect(find.textContaining('現在先照原本的規則'), findsOneWidget);
      expect(find.text('有一題想問你'), findsNothing);
    });
  }

  testWidgets('答案沒送出時題目還在；判成急件就打開急件頁', (t) async {
    final server = FakeServer()..question = ask();
    await enter(t, server);
    server.failures = 1;
    await t.tap(find.text('不確定'));
    await t.pumpAndSettle();
    expect(find.textContaining('答案還沒送出'), findsOneWidget);
    expect(find.text('有一題想問你'), findsOneWidget);

    server
      ..emergencies.add(fakeEmergency(3, 'abc', animal: {'id': 1, 'shelter_no': fakeNo(1), 'name': '小黑', 'cage': 'A1'}))
      ..answered = fakeReport(emergency: true, alert: {'id': 3, 'client_id': 'abc', 'animal_id': 1});
    await t.tap(find.text('不確定'));
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(find.textContaining('示範：電話是假的').evaluate().isNotEmpty || find.textContaining('動物醫院').evaluate().isNotEmpty, isTrue);
  });

  testWidgets('只列出志工', (t) async {
    await open(t, FakeServer());
    expect(find.text('小美'), findsOneWidget);
    expect(find.text('阿芳'), findsNothing);
    expect(find.text('林獸醫'), findsNothing);
  });

  testWidgets('連線失敗時可以再試一次', (t) async {
    await open(t, FakeServer()..failures = 1);
    await t.tap(find.text('再試一次'));
    await t.pumpAndSettle();
    expect(find.text('小美'), findsOneWidget);
  });

  testWidgets('任務卡片：狗、籠位、要跟誰走、要避開誰、沒排到的輪次', (t) async {
    await enter(t, FakeServer());
    expect(find.text('今天 1/9（六）'), findsOneWidget);
    expect(find.text('小黑'), findsOneWidget);
    expect(find.text('A1 籠'), findsOneWidget);
    expect(find.text('等布丁先走（阿傑帶）'), findsOneWidget);
    expect(find.text('不能和阿福碰面'), findsOneWidget);
    expect(find.text('09:30 可以出籠'), findsOneWidget);
    await t.scrollUntilVisible(find.text('這一輪沒有排到你'), 100, scrollable: find.byType(Scrollable).first);
  });

  testWidgets('走道還沒清時不會出現可以出籠，清完後自動更新', (t) async {
    final server = FakeServer()
      ..outStatus = 'wait_corridor'
      ..outText = '先別出籠，等阿福回籠、走道清空';
    await enter(t, server);
    expect(find.textContaining('可以出籠'), findsNothing);
    expect(find.text('先別出籠，等阿福回籠、走道清空'), findsOneWidget);
    server
      ..outStatus = 'ready'
      ..outText = '10:30 可以出籠';
    await t.pump(const Duration(seconds: 10));
    await t.pumpAndSettle();
    expect(find.text('10:30 可以出籠'), findsOneWidget);
  });

  testWidgets('班表發布後，任務換掉並提示', (t) async {
    final server = FakeServer();
    await enter(t, server);
    server.publishedId = 2;
    await t.pump(const Duration(seconds: 10));
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    expect(find.text('小白'), findsOneWidget);
    expect(find.textContaining('班表更新了'), findsOneWidget);
  });

  testWidgets('被標記沒來的輪次不顯示任務', (t) async {
    await enter(t, FakeServer()..meiPresent = false);
    expect(find.text('小黑'), findsNothing);
    expect(find.text('這一輪不在你的時段裡'), findsOneWidget);
  });

  testWidgets('狗狗頁可以依區篩選和看詳情，看不到等待天數', (t) async {
    await enter(t, FakeServer());
    await t.tap(find.text('狗狗'));
    await t.pumpAndSettle();
    expect(find.textContaining('等了'), findsNothing);
    await t.tap(find.text('A 區 1'));
    await t.pumpAndSettle();
    expect(find.text('小白'), findsNothing);
    await t.tap(find.text('小黑'));
    await t.pumpAndSettle();
    expect(find.text('照顧時要知道'), findsOneWidget);
    expect(find.text('要和布丁一起走'), findsOneWidget, reason: '不在今天任務裡的規則也要看得到');
  });

  testWidgets('小螢幕加字放大 1.6 倍不破版', (t) async {
    await enter(t, FakeServer()..outText = '先別出籠，等阿福、大雄回籠、走道清空', textScale: 1.6, size: const Size(360, 640));
    await t.scrollUntilVisible(find.text('這一輪沒有排到你'), 100, scrollable: find.byType(Scrollable).first);
    await t.tap(find.text('狗狗'));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  });

  // --- 說話回報 ---
  Future<void> openReport(WidgetTester t, FakeServer server, {double textScale = 1, Size size = const Size(390, 844)}) async {
    await enter(t, server, textScale: textScale, size: size);
    await t.ensureVisible(find.text('回報小黑'));
    await t.pumpAndSettle();
    await t.tap(find.text('回報小黑'));
    await t.pumpAndSettle();
  }

  /// Stopwatch 走的是真的時間，所以按住要真的等。
  Future<void> hold(WidgetTester t, Duration time) async {
    final finger = await t.startGesture(t.getCenter(find.byIcon(CupertinoIcons.mic_fill)));
    await t.pump();
    await t.pump();
    await t.runAsync(() => Future<void>.delayed(time));
    await finger.up();
    await t.pump();
    await t.pumpAndSettle();
  }

  const long = Duration(milliseconds: 600);
  String field(WidgetTester t) => t.widget<TextField>(find.byType(TextField)).controller!.text;

  testWidgets('按住說話 → 看文字 → 送出 → AI 聽成什麼 → 回答追問', (t) async {
    final server = FakeServer()
      ..reportSteps = [
        fakeReport(status: 'pending'),
        fakeReport(
          results: [
            {'kind': 'health', 'text': '阿財：拉稀。已先暫停出門，等獸醫看過。', 'quote': '阿財今天有拉稀'},
          ],
          question: {
            'id': 5,
            'text': '阿財有看到血嗎？',
            'options': ['有', '沒有', '沒看清楚'],
          },
        ),
      ];
    await openReport(t, server);
    await hold(t, long);
    expect(mic.calls, ['start', 'stop']);
    expect(field(t), '阿財今天有拉稀');
    expect(server.requests, ['POST /transcriptions <32044 bytes>'], reason: '聽寫完不可以自動送出');

    await t.tap(find.text('送出'));
    await t.pump();
    await t.pump();
    expect(find.text('AI 正在聽懂…'), findsOneWidget);
    expect(server.requests.last, contains('"animal_hint_id":1'));
    await t.pump(const Duration(seconds: 1));
    await t.pumpAndSettle();
    expect(find.textContaining('已先暫停出門'), findsOneWidget);
    expect(find.text('你說「阿財今天有拉稀」'), findsOneWidget);

    await t.ensureVisible(find.text('沒有'));
    await t.tap(find.text('沒有'));
    await t.pumpAndSettle();
    expect(server.requests.last, 'POST /questions/5/answer {"answer":"沒有"}');
    expect(find.text('阿財有看到血嗎？'), findsNothing);
    await t.tap(find.text('完成'));
    await t.pumpAndSettle();
    expect(find.text('小美的任務'), findsWidgets);
  });

  testWidgets('底部中間的麥克風在每一頁都能按，不預設狗；回來後馬上更新任務', (t) async {
    final server = FakeServer();
    await enter(t, server);
    for (final tab in ['放風單', '班表', '狗狗', '任務']) {
      await t.tap(find.text(tab));
      await t.pumpAndSettle();
      await t.tap(find.byType(MicButton));
      await t.pumpAndSettle();
      expect(find.textContaining('按住說話'), findsOneWidget);
      expect(find.textContaining('正在看'), findsNothing);
      server.outText = '先不要帶出門，等帶班者通知';
      await t.tap(find.text('取消'));
      await t.pumpAndSettle();
    }
    expect(find.text('先不要帶出門，等帶班者通知'), findsOneWidget);
  });

  testWidgets('點一下就放開：繼續錄，再點一下結束；太短不送去聽寫', (t) async {
    final server = FakeServer();
    await openReport(t, server);
    Future<void> tapTwice(Duration between) async {
      await hold(t, Duration.zero);
      expect(find.textContaining('再點一下結束'), findsOneWidget);
      expect(mic.calls.last, 'start');
      await t.runAsync(() => Future<void>.delayed(between));
      await t.tap(find.byIcon(CupertinoIcons.waveform));
      await t.pump();
      await t.pumpAndSettle();
    }

    await tapTwice(Duration.zero);
    expect(find.textContaining('太短了'), findsOneWidget);
    expect(server.requests, isEmpty);
    await tapTwice(long);
    expect(field(t), '阿財今天有拉稀');
  });

  testWidgets('AI 聽錯了：先確認，再請帶班者看原句', (t) async {
    final server = FakeServer()
      ..reportSteps = [
        fakeReport(
          results: [
            {'kind': 'health', 'text': '阿財：拉稀。已先暫停出門，等獸醫看過。', 'quote': '阿財今天有拉稀'},
            {'kind': 'health', 'text': '妞妞也先暫停出門。', 'quote': '', 'because': '和阿財同籠，怕傳染'},
          ],
        ),
      ];
    await openReport(t, server);
    await t.enterText(find.byType(TextField), '阿財今天有拉稀');
    await t.pump();
    await t.tap(find.text('送出'));
    await t.pumpAndSettle();
    expect(find.text('和阿財同籠，怕傳染'), findsOneWidget);
    expect(find.byType(VetDisclaimer), findsOneWidget);
    await t.ensureVisible(find.text('AI 聽錯了'));
    await t.tap(find.text('AI 聽錯了'));
    await t.pumpAndSettle();
    expect(server.requests.last, isNot(contains('dispute')), reason: '確認前不能送出');
    await t.tap(find.text('請帶班者看'));
    await t.pumpAndSettle();
    expect(server.requests.last, 'POST /reports/1/dispute');
    expect(find.textContaining('請再說一次正確的狀況'), findsOneWidget);
    expect(find.text('AI 聽錯了'), findsNothing);
    await t.tap(find.text('再說一次'));
    await t.pumpAndSettle();
    expect(field(t), '');
  });

  testWidgets('沒有麥克風權限時可以打字', (t) async {
    mic.permission = false;
    final server = FakeServer();
    await openReport(t, server);
    await hold(t, long);
    expect(find.textContaining('沒有麥克風權限'), findsOneWidget);
    expect(mic.calls, isEmpty);
    await t.enterText(find.byType(TextField), '小米擦傷');
    await t.pump();
    await t.tap(find.text('送出'));
    await t.pumpAndSettle();
    expect(server.requests.single, contains('"text":"小米擦傷"'));
  });

  testWidgets('後端說不行時文字還在，可以改了再送', (t) async {
    final server = FakeServer()..rejectReport = '找不到這隻狗';
    await openReport(t, server);
    await t.enterText(find.byType(TextField), '小米擦傷');
    await t.pump();
    await t.tap(find.text('送出'));
    await t.pumpAndSettle();
    expect(find.text('還沒送出。找不到這隻狗'), findsOneWidget);
    expect(field(t), '小米擦傷');
    server.rejectReport = null;
    await t.tap(find.text('送出'));
    await t.pumpAndSettle();
    expect(server.reports, hasLength(1));
    expect(find.text('已送出'), findsOneWidget);
  });

  testWidgets('沒聽懂時，告訴志工原句留給誰', (t) async {
    final server = FakeServer()..reportSteps = [fakeReport(status: 'needs_human')];
    await openReport(t, server);
    await t.enterText(find.byType(TextField), '那隻黑的倒在地上');
    await t.pump();
    await t.tap(find.text('送出'));
    await t.pumpAndSettle();
    expect(find.textContaining('原句已經留給帶班者'), findsOneWidget);
  });

  testWidgets('示範模式挑句子代替錄音', (t) async {
    await openReport(t, FakeServer()..mockAi = true);
    expect(find.byIcon(CupertinoIcons.mic_fill), findsNothing);
    await t.tap(find.text('布丁先走，小黑才肯跟上'));
    await t.pump();
    expect(field(t), '布丁先走，小黑才肯跟上');
  });

  testWidgets('說話回報在小螢幕加字放大 1.6 倍不破版', (t) async {
    final server = FakeServer()
      ..reportSteps = [
        fakeReport(
          status: 'needs_human',
          emergency: true,
          results: [
            {'kind': 'unclear', 'text': '聽不出是哪一隻狗，沒有改任何規則。', 'quote': '那隻黑的會咬小白'},
          ],
          question: {
            'id': 5,
            'text': '阿財有看到血嗎？',
            'options': ['有', '沒有', '沒看清楚'],
          },
        ),
      ];
    await openReport(t, server, textScale: 1.6, size: const Size(360, 640));
    expect(t.takeException(), isNull);
    await t.enterText(find.byType(TextField), '那隻黑的會咬小白');
    await t.pump();
    await t.tap(find.text('送出'));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  });

  test('編號是 UUID v4；WAV 檔頭正確', () {
    expect(newClientId(), matches(RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$')));
    expect(newClientId(), isNot(newClientId()));
    final wav = wavOf(Uint8List(100));
    expect(wav.length, 144);
    expect(String.fromCharCodes(wav.sublist(0, 4)), 'RIFF');
  });
}
