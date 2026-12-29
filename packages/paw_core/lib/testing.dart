/// 測試用的假伺服器，只給 test/ 使用。格式和 backend/ 相同。
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'paw_core.dart';

const _users = [
  {'id': 1, 'name': '阿芳', 'role': 'lead', 'senior': false},
  {'id': 2, 'name': '小美', 'role': 'volunteer', 'senior': true},
  {'id': 7, 'name': '林獸醫', 'role': 'vet', 'senior': false},
];

Map<String, Object?> fakeReport({
  String status = 'done',
  bool emergency = false,
  Object? alert,
  List<Object> results = const [],
  Object? question,
  String text = '阿財今天有拉稀',
  List<Object> sheets = const [],
}) => {
  'id': 1, 'text': text, 'ai_status': status, 'emergency': emergency, 'alert': alert, 'results': results, 'question': question, //
  'sheets': sheets,
};

Map<String, Object?> fakeEmergency(int id, String clientId, {String who = '小美', Object? animal, List<String> quotes = const []}) => {
  'id': id, 'client_id': clientId, 'animal': animal, 'user_names': [who], 'created_at': '2027-01-09T09:00:00+08:00', //
  'symptoms': <String>[], 'quotes': quotes, 'acked_at': null, 'acked_by_name': null, 'withdrawn': false, 'case_status': 'waiting',
};

/// 測試用的收容編號：id 7 是 1150107-M-001。
String fakeNo(int id) => '11501${'$id'.padLeft(2, '0')}-M-001';

Map<String, Object?> fakeCase(int id, String name, {String level = 'green', String status = 'waiting', bool dog = true, String? line}) => {
  'id': id,
  'animal': dog ? {'id': id, 'shelter_no': fakeNo(id), 'name': name, 'cage': 'A1', 'sex': 'M', 'age': 6, 'weight_kg': 22.0} : null,
  'level': level,
  'level_label': '',
  'infectious': id == 8, //
  'status': status, 'symptoms': ['拉稀'], 'line': line ?? '$name一直拉稀。', 'line_by_ai': true, 'summary_state': 'ready',
  'reason': '綠級・剛回報', 'see_within_min': level == 'orange' ? 15 : null,
  'next_visit': level == 'orange' ? null : '排進星期一看診（1/11）', 'alerted_at': null, 'reporters': ['阿傑'],
  'entries': [
    {'at': '2027-01-09T08:50:00+08:00', 'user_name': '小安', 'kind': 'alert', 'text': '按下急件'},
    {'at': '2027-01-09T09:00:00+08:00', 'user_name': '阿傑', 'kind': 'said', 'text': '$name今天有拉稀'},
  ],
  'summary': [
    {'text': '今天有拉稀', 'source': 1},
  ],
  'missing': ['有沒有吃東西'],
  'cagemates': [
    {
      'animal': {'id': 7, 'shelter_no': fakeNo(7), 'name': '小白', 'cage': 'A1'},
      'paused': true,
      'case_id': 7,
    },
  ],
  'other_case_ids': <int>[],
};

/// 最小的一張圖，畫面才畫得出來。
final Uint8List fakePhoto = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==',
);

Map<String, Object?> fakeStool(
  int id,
  String name, {
  int dog = 8,
  String loose = 'no',
  double? ai = 2.5,
  String action = 'record',
  String day = '09',
  String sex = 'M',
}) => {
  'id': id, 'at': '2027-01-${day}T09:20:00+08:00', 'user_name': '阿傑', 'loose': loose, 'state': ai == null ? 'unclear' : 'scored', //
  'animal': {'id': dog, 'shelter_no': fakeNo(dog), 'name': name, 'cage': 'A1', 'sex': sex, 'age': 6, 'weight_kg': 22.0},
  'ai_score': ai, 'vet_score': null, 'vet_name': null, 'action': ai == null ? null : action, 'paused': loose != 'no', 'case_id': null,
};

/// 改欄位就能模擬各種狀況；requests 記錄收到的寫入動作。
class FakeServer {
  int failures = 0;

  /// 收到了，但回覆在路上不見。
  int loseReplies = 0;
  final requests = <String>[];

  bool meiPresent = true;
  bool hasDraft = false;
  bool corridorCleared = false;
  int publishedId = 1;
  String outStatus = 'ready';
  String outText = '09:30 可以出籠';
  Map<String, Object?>? publishError;

  /// 小美今天第一隻狗走到哪了。
  String walk = 'waiting';

  /// 不讓小美打勾的原因。
  String? refuseWalk;

  /// 小黑的放風單填了什麼；null 是還沒填。confirmed 是志工送出過了。
  Map<String, Map<String, Object?>>? record;
  bool recordFilling = false;
  bool recordConfirmed = false;

  /// 送出放風單時，後端回的處理結果編號。
  int? recordReport;

  /// 志工明天以後的時段；班表只排到明天。
  List<Map<String, Object?>> laterShifts = [];

  /// 完全斷線，直到改回 false。
  bool offline = false;

  /// 收到的急件，client_id 相同只有一筆。
  final emergencies = <Map<String, Object?>>[];

  /// 收到的回報，client_id 相同只有一筆。
  final reports = <Map<String, Object?>>[];

  /// 收到回報，但回覆在路上不見。
  int dropReportReplies = 0;

  /// 後端拒絕回報的原因。
  String? rejectReport;

  void ackAll() {
    for (final e in emergencies) {
      e['acked_at'] = _now;
      e['acked_by_name'] = '阿芳';
    }
  }

  /// 獸醫端的案件，照顯示順序。
  List<Map<String, Object?>> cases = [fakeCase(5, '大雄', level: 'orange'), fakeCase(8, '豆豆'), fakeCase(4, '小米')];
  Map<String, Object?>? caseOrder;

  /// 要問志工的題目；回答後清掉。
  Map<String, Object?>? question;
  Map<String, Object?> answered = {'message': '已記下，帶班者會看到。評估過才會改，現在先照原本的規則。'};

  /// 班表頁上的題目。
  Map<String, Object?>? boardQuestion;

  /// 獸醫端的便便照片，新的在前面。
  List<Map<String, Object?>> stools = [];

  String shelter = 'small';

  bool mockAi = false;
  String heard = '阿財今天有拉稀';

  /// 送出回報後，依序回傳的處理結果；最後一個會一直重複。
  List<Map<String, Object?>> reportSteps = [fakeReport()];
  Map<String, Object?> inboxBody = {'rules': <Object>[], 'evaluations': <Object>[], 'unclear': <Object>[]};

  late final api = PawApi(baseUrl: 'http://test', client: MockClient(_handle));

  Future<http.Response> _handle(http.Request req) async {
    if (offline) throw http.ClientException('offline');
    if (failures > 0) {
      failures--;
      throw http.ClientException('offline');
    }
    final path = req.url.path.replaceFirst('/api/v1', '');
    if (path == '/demo/users') return _json(_users);
    if (path == '/demo/shelters') {
      return _json([
        {'size': 'small', 'label': '小型', 'dogs': 12, 'volunteers': 5, 'per_day': 5, 'current': shelter == 'small'},
        {'size': 'medium', 'label': '中型', 'dogs': 150, 'volunteers': 25, 'per_day': 10, 'current': shelter == 'medium'},
      ]);
    }
    if (path == '/demo/reset') {
      shelter = req.url.queryParameters['size']!;
      return _json({});
    }
    if (path == '/demo/stool-samples') {
      return _json([
        {'id': 'normal', 'label': '成形的'},
        {'id': 'loose', 'label': '不成形的'},
      ]);
    }
    if (path == '/demo/wound-samples') {
      return _json([
        {'id': 'scrape', 'label': '小擦傷（示意圖）'},
      ]);
    }
    if (path.startsWith('/demo/wound-samples/')) return http.Response.bytes(fakePhoto, 200);
    if (path.startsWith('/demo/stool-samples/')) return http.Response.bytes(fakePhoto, 200);
    if (path == '/demo/utterances') return _json(['阿財今天有拉稀', '布丁先走，小黑才肯跟上']);
    final id = int.tryParse(req.headers['X-Demo-User'] ?? '');
    final user = _users.where((u) => u['id'] == id).firstOrNull;
    if (user == null) return _json({'detail': '請先選擇身分'}, 401);
    if (req.method != 'GET') {
      final body = switch (path) {
        '/transcriptions' => '<${req.bodyBytes.length} bytes>',
        '/stool-photos' => '${req.url.queryParameters['loose']} <${req.bodyBytes.length} bytes>',
        '/wound-photos' => '${req.url.queryParameters['part']} ${req.url.queryParameters['size']} <${req.bodyBytes.length} bytes>',
        _ => req.body,
      };
      requests.add('${req.method} $path $body'.trim());
    }

    if ((req.method, path) == ('POST', '/emergencies')) _raise(jsonDecode(req.body) as Map, user['name']! as String);

    if ((req.method, path) == ('POST', '/reports') && rejectReport == null) {
      final body = jsonDecode(req.body) as Map<String, Object?>;
      if (reports.every((r) => r['client_id'] != body['client_id'])) reports.add(body);
      if (dropReportReplies > 0) {
        dropReportReplies--;
        throw http.ClientException('reply lost');
      }
    }

    if ((req.method, path) == ('POST', '/wound-photos') && rejectReport == null) {
      final q = req.url.queryParameters;
      if (reports.every((r) => r['client_id'] != q['client_id'])) {
        final wound = (part: WoundPart.values.byName(q['part']!), size: WoundSize.values.byName(q['size']!));
        reports.add({...q, 'text': woundText(wound), 'photo': true});
      }
    }

    if ((req.method, path) == ('POST', '/stool-photos') && rejectReport == null) {
      final q = req.url.queryParameters;
      if (reports.every((r) => r['client_id'] != q['client_id'])) {
        reports.add({...q, 'text': Loose.values.byName(q['loose']!).reportText, 'photo': true});
      }
    }

    if (loseReplies > 0) {
      loseReplies--;
      throw http.ClientException('reply lost');
    }

    switch ((req.method, path)) {
      case ('GET', '/bootstrap'):
        final staff = user['role'] != 'volunteer';
        return _json({
          'user': user,
          'demo_mode': true,
          'now': _now,
          'shelter': {'name': '示範動物之家', 'lat': 25.0, 'lng': 121.5, 'duty_phone': '02-0000-0000'},
          'hospitals': _hospitals,
          'ai_mode': mockAi ? 'mock' : 'gemini',
          'animals': [
            _dog(7, '小白', 'B', wait: staff ? 4 : null),
            _dog(1, '小黑', 'A', wait: staff ? 12 : null),
            _dog(8, '豆豆', 'B', wait: staff ? 10 : null, paused: true),
          ],
        });
      case ('GET', '/animals/1/care' || '/animals/7/care' || '/animals/8/care'):
        return _json({
          'paused': path.contains('8') ? '拉稀，等獸醫看' : null,
          'notes': [
            {'kind': 'together', 'text': '要和布丁一起走'},
          ],
        });
      case ('POST', '/reports/1/dispute'):
        return _json({...reportSteps.last, 'ai_status': 'needs_human', 'question': null, 'disputed': true});
      case ('GET', '/animals/1'):
        return _json(_profile);
      case ('GET', '/schedules/1/basis' || '/schedules/2/basis'):
        return _json(_basis(draft: path.contains('2')));
      case ('GET', '/me/assignments'):
        return _json({
          'now': _now,
          'schedule_id': publishedId,
          'rounds': _myRounds(),
          'shifts': [_shifts.first, ...laterShifts],
          'scheduled_days': ['2027-01-09', '2027-01-10'],
        });
      case ('GET', '/walk-sheet'):
        return _json({
          'now': _now,
          'schedule_id': publishedId,
          'rounds': [
            {
              ..._rounds[0],
              'rows': [
                {'user_name': '阿傑', 'mine': false, 'task': _task(2, '布丁', walk: 'out')},
                {'user_name': '小美', 'mine': true, 'task': _task(1, '小黑', walk: walk, status: outStatus, text: outText, sheet: _sheet)},
              ],
            },
            {
              ..._rounds[1],
              'rows': [
                {'user_name': '阿傑', 'mine': false, 'task': _task(3, '阿福', status: 'wait_corridor', text: '先別出籠，等小黑回籠、走道清空')},
              ],
            },
          ],
          'paused': [_dog(8, '豆豆', 'B', paused: true)],
        });
      case ('PUT', '/me/walks/1'):
        if (refuseWalk != null) return _json({'detail': refuseWalk}, 409);
        walk = (jsonDecode(req.body) as Map)['state'] as String;
        return http.Response('', 204);
      case ('GET', '/walk-sheet/print'):
        return http.Response('<html>print</html>', 200);
      case ('GET', '/walk-records/1/1'):
        final answer = _json(_record());
        recordFilling = false; // 下一次來就填好了
        return answer;
      case ('PUT', '/walk-records/1/1'):
        final cells = (jsonDecode(req.body) as Map)['cells'] as Map;
        record = {
          for (final e in cells.entries) e.key as String: {'codes': (e.value as Map)['codes'], 'with_id': (e.value as Map)['with_id']},
        };
        recordConfirmed = true;
        return _json({'report_id': recordReport});
      case ('GET', '/schedules'):
        return _json({
          'now': _now,
          'rounds': [
            for (final r in _rounds)
              {
                ...r,
                'id': r['round_id'],
                'capacity': 4,
                'locked': false,
                'present_ids': [if (meiPresent && r['round_id'] == 1) 2, if (r['round_id'] != 3) 3],
              },
          ],
          'volunteers': _people,
          'shifts': _shifts,
          'dogs': _dogs,
          'published': _schedule(publishedId, draft: false),
          'draft': hasDraft ? _schedule(publishedId + 1, draft: true) : null,
          'question': boardQuestion,
        });
      case ('PUT', '/shifts/2/2027-01-09'):
        meiPresent = !((jsonDecode(req.body) as Map)['absent'] as bool);
        return http.Response('', 204);
      case ('POST', '/schedules'):
        hasDraft = true;
        return _json(_schedule(publishedId + 1, draft: true), 201);
      case ('POST', '/schedules/2/publish'):
        if (publishError != null) return _json({'detail': publishError}, 409);
        publishedId = 2;
        hasDraft = false;
        return _json(_schedule(2, draft: false));
      case ('POST', '/rounds/1/corridor-clear'):
        corridorCleared = true;
        return http.Response('', 204);
    }
    switch ((req.method, path)) {
      case ('POST', '/emergencies'):
        final key = (jsonDecode(req.body) as Map)['client_id'];
        return _json(emergencies.firstWhere((e) => e['client_id'] == key), 201);
      case ('GET', '/emergencies'):
        return _json([
          for (final e in emergencies)
            if ((e['acked_at'] != null) == (req.url.queryParameters['acked'] == 'true')) e,
        ]);
      case ('GET', _) when path.startsWith('/emergencies/'):
        final e = emergencies.where((e) => path.endsWith('/${e['id']}')).firstOrNull;
        return e == null ? _json({'detail': '找不到這筆急件'}, 404) : _json(e);
      case ('POST', _) when path.endsWith('/withdraw'):
        final e = emergencies.firstWhere((e) => path.contains('/${e['id']}/'));
        if (e['animal'] != null) return _json({'detail': '已經選了狗'}, 409);
        e.addAll({'withdrawn': true, 'acked_at': null, 'acked_by_name': null});
        return _json(e);
      case ('POST', _) when path.endsWith('/ack'):
        ackAll();
        return _json(emergencies.first);
      case ('POST', '/transcriptions'):
        return _json({'text': heard});
      case ('POST', '/reports' || '/stool-photos' || '/wound-photos'):
        if (rejectReport != null) return _json({'detail': rejectReport}, 422);
        return _json({'id': 1}, 202);
      case ('GET', '/reports/1'):
        return _json({
          ...reportSteps.length > 1 ? reportSteps.removeAt(0) : reportSteps.first,
          if (reports.isNotEmpty) 'text': reports.last['text'],
          if (reports.isNotEmpty) 'from_photo': reports.last['photo'] ?? false,
        });
      case ('POST', '/questions/5/answer'):
        return _json(reportSteps.last = {...reportSteps.last, 'question': null});
      case ('GET', '/me/question'):
        return _json(question);
      case ('POST', '/questions/6/answer'):
        question = null;
        boardQuestion?['answer'] = (jsonDecode(req.body) as Map)['answer'];
        return _json(answered);
      case ('GET', '/cases'):
        bool closed(Map<String, Object?> c) => c['status'] == 'closed_paused';
        return _json({
          'open': [
            for (final c in cases)
              if (!closed(c) && c['status'] != 'released') c,
          ],
          'closed_paused': cases.where(closed).toList(),
          'order': caseOrder,
          'order_reasons': ['現場看過，有狗比較急', '其他'],
        });
      case ('PUT', '/cases/order'):
        final body = jsonDecode(req.body) as Map;
        cases = [for (final id in body['case_ids'] as List) cases.firstWhere((c) => c['id'] == id)];
        caseOrder = {'user_name': '林獸醫', 'reason': body['reason']};
        return http.Response('', 204);
      case ('DELETE', '/cases/order'):
        caseOrder = null;
        return http.Response('', 204);
      case ('GET', '/stool-photos'):
        final dog = req.url.queryParameters['animal_id'];
        return _json({
          'now': _now,
          'approved_by_vet': false,
          'photos': [
            for (final s in stools)
              if (dog == null || '${(s['animal']! as Map)['id']}' == dog) s,
          ],
          'scores': [
            for (final (s, l, a) in const [(2.5, '形狀清楚', 'record'), (3.5, '濕軟沒有裂痕', 'look'), (4, '幾乎沒有形狀', 'diarrhea')])
              {'score': s, 'label': l, 'action': a},
          ],
        });
      case ('GET', _) when path.startsWith('/stool-photos/') || path.startsWith('/wound-photos/'):
        return http.Response.bytes(fakePhoto, 200);
      case ('PUT', _) when path.startsWith('/stool-photos/'):
        final s = stools.firstWhere((s) => path.contains('/${s['id']}/'));
        final score = (jsonDecode(req.body) as Map)['score'] as num;
        s.addAll({'vet_score': score, 'vet_name': '林獸醫', 'action': score >= 4 ? 'diarrhea' : 'record', if (score >= 4) 'paused': true});
        return _json(s);
      case ('GET', '/triage'):
        return _json({
          'approved_by_vet': false,
          'levels': [
            for (final (l, m) in const [('red', 0), ('orange', 15), ('yellow', 60), ('green', null)]) {'level': l, 'see_within_min': m},
          ],
          'symptoms': [
            {'label': '叫不醒', 'level': 'red', 'infectious': false},
            {'label': '拉稀', 'level': 'green', 'infectious': true},
          ],
        });
      case (_, _) when path.startsWith('/cases/'):
        final c = cases.where((c) => '${c['id']}' == path.split('/')[2]).firstOrNull;
        if (c == null) return _json({'detail': '找不到這個案件'}, 404);
        if (path.endsWith('/release')) c['status'] = 'released';
        if (req.method == 'PATCH') {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          final dog = body.remove('animal_id');
          c.addAll(body);
          if (dog != null) c['animal'] = {'id': dog, 'shelter_no': fakeNo(dog as int), 'name': '小黑', 'cage': 'A1'};
        }
        return _json(c);
      case ('GET', '/inbox'):
        return _json(inboxBody);
      case ('POST' || 'PATCH', _) when path.startsWith('/rules/') || path.startsWith('/reports/'):
        return http.Response('', 204);
    }
    return _json({'detail': 'Not Found'}, 404);
  }

  void _raise(Map<dynamic, dynamic> body, String who) {
    var e = emergencies.where((e) => e['client_id'] == body['client_id']).firstOrNull;
    if (e == null) emergencies.add(e = fakeEmergency(emergencies.length + 1, body['client_id'] as String, who: who));
    final dog = body['animal_id'] as int?;
    if (dog != null) {
      e['animal'] ??= {
        'id': dog,
        'shelter_no': fakeNo(dog),
        'name': const {1: '小黑', 7: '小白', 8: '豆豆'}[dog],
        'cage': 'A1',
      };
    }
  }

  static const _hospitals = [
    {
      'id': 1, 'name': '近的醫院', 'lat': 25.006, 'lng': 121.504, 'phone': '00-0000-0001', 'is_24h': false, //
      'open': '10:00', 'close': '20:00', 'closed_weekdays': [5, 6],
    },
    {
      'id': 2, 'name': '有開的醫院', 'lat': 25.013, 'lng': 121.495, 'phone': '00-0000-0002', 'is_24h': false, //
      'open': '09:00', 'close': '21:00', 'closed_weekdays': [6],
    },
  ];

  List<String> basisChanges = [];

  static final _rules = [
    {
      'id': 1, 'type': 'needs', 'animal_id': 1, 'with_id': 7, 'status': 'active', 'source': 'report', 'text': '小黑要小白陪', //
      'sources': [
        {'user_name': '阿傑', 'quote': '小白先走，小黑才肯跟上', 'hearsay': false},
      ],
    },
    {
      'id': 2, 'type': 'conflict', 'animal_id': 1, 'with_id': 8, 'status': 'pending', 'source': 'report', 'text': '小黑和豆豆不能碰面', //
      'sources': <Object>[],
    },
  ];

  Map<String, Object?> _basis({required bool draft}) => {
    'compare': [
      {'title': '出門的狗', 'by_hand': '2 隻', 'solver': '3 隻', 'better': true},
    ],
    'id': draft ? 2 : 1,
    'status': draft ? 'draft' : 'published',
    'changes': basisChanges,
    'solver': {'version': '9', 'choices': 12, 'limits': 9, 'seconds': 0.05},
    'goal_order': Basis.defaultOrder,
    'rounds': [
      for (final r in _rounds)
        {
          ...r,
          'id': r['round_id'],
          'capacity': 4,
          'locked': false,
          'people': ['小美', '阿傑'],
        },
    ],
    'rules': _rules,
    'dogs': [
      _why(1, '小黑', 12, ['要小白陪，兩隻排在同一輪'], '小美'),
      _why(8, '豆豆', 10, ['這次不出門：暫停出門'], null, paused: true),
      _why(7, '小白', 4, ['陪小黑一起出門'], '阿傑'),
    ],
    'goals': [
      for (final k in Basis.defaultOrder) {'key': k, 'title': '目標 $k', 'result': '結果', 'proven': true},
    ],
    'checks': [
      {'title': '暫停出門的狗不出門', 'detail': '豆豆'},
    ],
  };

  static Map<String, Object?> _why(int id, String name, int wait, List<String> reasons, String? by, {bool paused = false}) => {
    'animal_id': id,
    'name': name,
    'wait_days': wait,
    'paused': paused,
    'senior_only': false,
    'scheduled': by != null,
    'reasons': reasons, //
    'cells': [
      {'round_id': 1, 'options': paused ? 0 : 2, 'user_name': by, 'why_not': by == null ? '暫停出門' : null},
      for (final r in [2, 3]) {'round_id': r, 'options': paused ? 0 : 2, 'user_name': null, 'why_not': paused ? '暫停出門' : '一天出門一次，已排 09:30'},
    ],
  };

  static final _profile = {
    'animal': _dog(1, '小黑', 'A', wait: 12),
    'number': [
      {'text': '1150101', 'means': '115 年 1 月 1 日入所'},
      {'text': 'M', 'means': '公'},
      {'text': '001', 'means': '那天第 1 隻'},
    ],
    'breed': '米克斯', 'coat': '全黑', 'age': 8, 'birth_year': 2019, 'weight_kg': 14.5, 'size': '中型', 'neutered': true, //
    'intake_date': '2025-08-03', 'intake_from': '民眾通報', 'days_here': 524, 'senior_only': false,
    'next_walk': {'date': '2027-01-09', 'seq': 1, 'start': '09:30:00', 'user_name': '小美'},
    'links': [
      {
        'animal_id': 7, 'name': '小白', //
        'ties': [
          {'kind': 'together', 'text': '小黑要小白陪', 'confirmed': true},
          {'kind': 'cage', 'text': '同籠', 'confirmed': true},
        ],
      },
    ],
    'timeline': [
      {'date': '2027-01-09', 'kind': 'said', 'title': '阿傑回報', 'detail': '「今天很乖」'},
      {'date': '2025-08-03', 'kind': 'intake', 'title': '來到這裡', 'detail': '民眾通報'},
    ],
  };

  static const _now = '2027-01-09T09:00:00+08:00';
  static const _rounds = [
    {'round_id': 1, 'date': '2027-01-09', 'seq': 1, 'start': '09:30:00', 'end': '10:15:00'},
    {'round_id': 2, 'date': '2027-01-09', 'seq': 2, 'start': '10:30:00', 'end': '11:15:00'},
    {'round_id': 3, 'date': '2027-01-10', 'seq': 1, 'start': '09:30:00', 'end': '10:15:00'},
  ];

  static const _people = [
    {'id': 2, 'name': '小美', 'senior': true},
    {'id': 3, 'name': '阿傑', 'senior': false},
  ];

  List<Map<String, Object?>> get _shifts => [
    {'user_id': 2, 'date': '2027-01-09', 'start': '09:00:00', 'end': '10:30:00', 'absent': !meiPresent},
    {'user_id': 3, 'date': '2027-01-09', 'start': '09:00:00', 'end': '12:00:00', 'absent': false},
    {'user_id': 3, 'date': '2027-01-10', 'start': '09:00:00', 'end': '10:00:00', 'absent': false},
  ];

  static final _dogs = [
    for (final (id, name, wait) in const [(1, '小黑', 12), (8, '豆豆', 10), (3, '阿福', 7), (7, '小白', 4)])
      {'id': id, 'name': name, 'shelter_no': fakeNo(id), 'wait_days': wait, 'paused': id == 8},
  ];

  List<Object> _myRounds() => [
    {
      ..._rounds[0],
      'present': meiPresent,
      'task': {
        'animal': _dog(publishedId == 1 ? 1 : 7, publishedId == 1 ? '小黑' : '小白', 'A'),
        'notes': [
          {'kind': 'together', 'text': '等布丁先走（阿傑帶）'},
          {'kind': 'avoid', 'text': '不能和阿福碰面'},
        ],
        'out_status': outStatus,
        'out_text': outText,
        'walk': walk,
        'sheet': _sheet,
      },
    },
    {..._rounds[1], 'present': true, 'task': null},
  ];

  String get _sheet => recordFilling
      ? 'filling'
      : recordConfirmed
      ? 'confirmed'
      : record == null
      ? 'none'
      : 'draft';

  static const _form = [
    ('willing', '走動意願', [('eager', '主動走', true, null), ('coax', '要鼓勵', false, null)], '主動走'),
    ('dogs', '和其他狗', [('fine', '融洽', true, null), ('conflict', '不融洽', false, null)], null),
    ('stool', '大便', [('normal', '正常', true, null), ('bloody', '血便', false, 'bloody_stool')], '正常'),
    ('looks', '外觀異常', [('ok', '沒有異常', true, null), ('dull', '精神不振', false, 'unclear'), ('skin', '皮膚異常', false, 'unclear')], '沒有異常'),
  ];

  Map<String, Object?> _record() => {
    'now': _now,
    'animal': _dog(1, '小黑', 'A'),
    'coat': '全黑',
    'round': _rounds[0],
    'user_name': '小美',
    'out_at': '2027-01-09T01:35:00Z',
    'back_at': walk == 'back' ? '2027-01-09T02:10:00Z' : null,
    'care': ['怕打雷'],
    'paused': null,
    'state': _sheet,
    'ai_failed': false,
    'first': false,
    'said': [if (record != null) '小黑要用哄的，大便正常'],
    'fields': [
      for (final (code, label, options, last) in _form)
        {
          'code': code, 'label': label, 'section': '', 'multi': code == 'looks', //
          'options': [
            for (final (c, l, usual, symptom) in options)
              {'code': c, 'label': l, 'usual': usual, 'with_dog': c == 'conflict', 'symptom': symptom},
          ],
          'codes': recordFilling ? <String>[] : record?[code]?['codes'] ?? <String>[],
          'with_id': record?[code]?['with_id'],
          'text': '',
          'quotes': [?record?[code]?['quote']],
          'last': last == null ? null : {'date': '2027-01-02', 'text': last},
          'mark': recordFilling ? null : record?[code]?['mark'],
        },
    ],
    'note': '',
    'confirmed_at': recordConfirmed ? '2027-01-09T02:15:00Z' : null,
  };

  static Map<String, Object?> _task(
    int id,
    String name, {
    String walk = 'waiting',
    String status = 'ready',
    String text = '',
    String sheet = 'none',
  }) => {
    'animal': _dog(id, name, 'A'),
    'notes': <Object>[], //
    'out_status': status, 'out_text': text, 'walk': walk, 'sheet': sheet,
  };

  Map<String, Object?> _schedule(int id, {required bool draft}) => {
    'id': id,
    'status': draft ? 'draft' : 'published',
    'published_at': null,
    'values': <String, int>{},
    'assignments': [
      if (id == 1)
        _cell(1, 2, '小美', 1, '小黑')
      else
        _cell(1, 3, '阿傑', 1, '小黑', change: draft ? 'handler' : null, before: draft ? '小美' : null),
      _cell(2, 3, '阿傑', 3, '阿福', change: draft ? 'added' : null),
    ],
    'removed': [
      if (draft) {'round_id': 1, 'animal_id': 7, 'animal_name': '小白', 'user_name': '阿傑'},
    ],
    'unscheduled': [
      {'animal_id': 8, 'animal_name': '豆豆', 'animal_no': fakeNo(8), 'reason': 'health_paused', 'reason_text': '暫停出門'},
    ],
    'changes': [if (id == 1 && !meiPresent) '1/9 小美沒來'],
    'violations': [if (id == 1 && !meiPresent) '1/9 第 1 輪：小美沒有到場（原本帶小黑）'],
    'corridor': [
      {'round_id': 1, 'next_round_id': 2, 'first_name': '小黑', 'second_name': '阿福', 'cleared': corridorCleared},
    ],
  };

  static Map<String, Object?> _cell(int round, int uid, String user, int aid, String dog, {String? change, String? before}) => {
    'round_id': round, 'user_id': uid, 'user_name': user, 'animal_id': aid, 'animal_name': dog, 'animal_no': fakeNo(aid), //
    'change': change, 'previous_user_name': before,
  };

  static Map<String, Object?> _dog(int id, String name, String zone, {int? wait, bool paused = false}) => {
    'id': id, 'shelter_no': fakeNo(id), 'name': name, 'species': 'dog', 'sex': 'M', 'zone': zone, //
    'cage': '${zone}1', 'note': '膽小，出籠前會先趴著', 'paused': paused, 'wait_days': wait,
  };

  static http.Response _json(Object? body, [int status = 200]) =>
      http.Response.bytes(utf8.encode(jsonEncode(body)), status, headers: {'content-type': 'application/json'});
}
