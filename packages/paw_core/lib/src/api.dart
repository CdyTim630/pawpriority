import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'basis_models.dart';
import 'case_models.dart';
import 'emergency_models.dart';
import 'models.dart';
import 'profile_models.dart';
import 'record_models.dart';
import 'report_models.dart';
import 'schedule_models.dart';
import 'stool_models.dart';
import 'wound_models.dart';

/// 給使用者看的錯誤，message 直接顯示在畫面上。
class ApiException implements Exception {
  const ApiException(this.message, [this.details = const [], this.status]);
  final String message;

  /// HTTP 狀態碼；null 是沒連上。
  final int? status;
  final List<String> details;

  @override
  String toString() => message;
}

class PawApi {
  PawApi({http.Client? client, String? baseUrl}) : _client = client ?? http.Client(), baseUrl = baseUrl ?? _defaultBase;

  final http.Client _client;
  final String baseUrl;

  static const _configured = String.fromEnvironment('API_BASE');

  /// Android 模擬器要用 10.0.2.2 才連得到電腦；實體手機用 --dart-define=API_BASE 指定。
  static String get _defaultBase {
    if (_configured.isNotEmpty) return _configured;
    final android = !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
    return 'http://${android ? '10.0.2.2' : 'localhost'}:8000';
  }

  Future<List<PawUser>> demoUsers() async {
    final list = await _get('/demo/users') as List;
    return [for (final u in list) PawUser.fromJson(u as Map<String, dynamic>)];
  }

  Future<List<DemoShelter>> demoShelters() async => [
    for (final s in await _get('/demo/shelters') as List) DemoShelter.fromJson(s as Map<String, dynamic>),
  ];

  /// 還原示範資料並重新排班；中型約 4 秒。
  Future<void> resetDemo(String size) => _send('POST', '/demo/reset?size=$size', timeout: const Duration(seconds: 30));

  Future<Bootstrap> bootstrap(int userId) async => Bootstrap.fromJson(await _get('/bootstrap', userId: userId) as Map<String, dynamic>);

  Future<MyAssignments> myAssignments(int userId) async =>
      MyAssignments.fromJson(await _get('/me/assignments', userId: userId) as Map<String, dynamic>);

  Future<WalkSheet> walkSheet(int userId) async => WalkSheet.fromJson(await _get('/walk-sheet', userId: userId) as Map<String, dynamic>);

  /// 在放風單上打勾；往回改就是按錯了。animalId 是畫面上看到的狗，班表換過就會被擋下來。
  Future<void> setWalk(int userId, int roundId, int animalId, WalkState state) =>
      _send('PUT', '/me/walks/$roundId', userId: userId, body: {'animal_id': animalId, 'state': state.name});

  /// 我帶的這隻狗這一趟的放風單。
  Future<WalkRecord> walkRecord(int userId, int roundId, int animalId) async =>
      WalkRecord.fromJson(await _get('/walk-records/$roundId/$animalId', userId: userId) as Map<String, dynamic>);

  /// 志工按「沒問題」。自己點的有傷病或不融洽時，回傳那筆回報的編號，用 [report] 看處理結果。
  Future<int?> confirmRecord(int userId, int roundId, int animalId, {required Map<String, RecordCell> cells, required String note}) async {
    final j = await _send(
      'PUT',
      '/walk-records/$roundId/$animalId',
      userId: userId,
      body: {
        'cells': {
          for (final e in cells.entries) e.key: {'codes': e.value.codes, 'with_id': e.value.withId},
        },
        'note': note,
      },
    );
    return (j as Map)['report_id'] as int?;
  }

  /// 今天的放風單，可以列印的網頁。
  Future<String> printableSheet(int userId) async => utf8.decode((await _request('GET', '/walk-sheet/print', userId: userId)).bodyBytes);

  Future<Board> board(int userId) async => Board.fromJson(await _get('/schedules', userId: userId) as Map<String, dynamic>);

  /// 不給 goalOrder 就沿用目前的優先順序。
  Future<void> replan(int userId, {List<String>? goalOrder}) => _send(
    'POST',
    '/schedules',
    userId: userId,
    body: goalOrder == null ? null : {'goal_order': goalOrder},
    timeout: const Duration(seconds: 15),
  );

  Future<Basis> basis(int userId, int scheduleId) async =>
      Basis.fromJson(await _get('/schedules/$scheduleId/basis', userId: userId) as Map<String, dynamic>);

  Future<DogProfile> profile(int userId, int animalId) async =>
      DogProfile.fromJson(await _get('/animals/$animalId', userId: userId) as Map<String, dynamic>);

  Future<void> publish(int userId, int scheduleId) => _send('POST', '/schedules/$scheduleId/publish', userId: userId);

  /// 改某位志工某天的到班時段。原本沒排的日子就新增。不會自動重排。
  Future<void> setShift(int userId, int who, String date, {required String start, required String end, required bool absent}) =>
      _send('PUT', '/shifts/$who/$date', userId: userId, body: {'start': start, 'end': end, 'absent': absent});

  Future<void> clearCorridor(int userId, int roundId) => _send('POST', '/rounds/$roundId/corridor-clear', userId: userId);

  // 說話回報
  Future<List<String>> demoUtterances() async => (await _get('/demo/utterances') as List).cast<String>();

  /// 後端最久等兩次 15 秒，所以這裡等久一點。
  Future<String> transcribe(int userId, Uint8List wav) async {
    final j = await _send('POST', '/transcriptions', userId: userId, bytes: (wav, 'audio/wav'), timeout: const Duration(seconds: 40));
    return (j as Map)['text'] as String;
  }

  /// clientId 相同時，重送只會有一筆。
  Future<int> sendReport(int userId, {required String clientId, required String text, int? hintId, int? emergencyId}) async {
    final j = await _send(
      'POST',
      '/reports',
      userId: userId,
      body: {'client_id': clientId, 'text': text, 'animal_hint_id': hintId, 'emergency_id': emergencyId},
    );
    return (j as Map)['id'] as int;
  }

  Future<Report> report(int userId, int id) async => Report.fromJson(await _get('/reports/$id', userId: userId) as Map<String, dynamic>);

  Future<Report> answer(int userId, int questionId, String answer) async => Report.fromJson(
    await _send('POST', '/questions/$questionId/answer', userId: userId, body: {'answer': answer}) as Map<String, dynamic>,
  );

  /// 現在要問我的一題；沒有就是 null。
  Future<FollowUp?> question(int userId) async {
    final j = await _get('/me/question', userId: userId);
    return j == null ? null : FollowUp.fromJson(j as Map<String, dynamic>);
  }

  /// 回答首頁或班表頁上的題目。傷病的追問會回傳那筆回報。
  Future<Answered> reply(int userId, int questionId, String answer) async => Answered.fromJson(
    await _send('POST', '/questions/$questionId/answer', userId: userId, body: {'answer': answer}) as Map<String, dynamic>,
  );

  // 急件
  /// clientId 相同時，重送只會有一筆；原本沒選狗的會補上狗。
  Future<EmergencyAlert> raiseEmergency(int userId, {required String clientId, int? animalId}) async => EmergencyAlert.fromJson(
    await _send(
      'POST',
      '/emergencies',
      userId: userId,
      body: {'client_id': clientId, 'animal_id': animalId},
      timeout: const Duration(seconds: 4), // 早點知道沒送到，才來得及改打電話
    ) as Map<String, dynamic>,
  );

  /// 按錯了。已經選了狗或說明過狀況時會回 409。
  Future<void> withdrawEmergency(int userId, int id) =>
      _send('POST', '/emergencies/$id/withdraw', userId: userId, timeout: const Duration(seconds: 4));

  Future<EmergencyAlert> emergency(int userId, int id) async =>
      EmergencyAlert.fromJson(await _get('/emergencies/$id', userId: userId) as Map<String, dynamic>);

  /// acked：false 是還沒有人處理，true 是有人接手了。
  Future<List<EmergencyAlert>> emergencies(int userId, {required bool acked}) async => [
    for (final j in await _get('/emergencies?acked=$acked', userId: userId) as List) EmergencyAlert.fromJson(j as Map<String, dynamic>),
  ];

  Future<void> ackEmergency(int userId, int id) => _send('POST', '/emergencies/$id/ack', userId: userId);

  // 看診
  Future<CaseList> cases(int userId) async => CaseList.fromJson(await _get('/cases', userId: userId) as Map<String, dynamic>);

  Future<CaseDetail> careCase(int userId, int id) async =>
      CaseDetail.fromJson(await _get('/cases/$id', userId: userId) as Map<String, dynamic>);

  /// 補上狗時，可能併進那隻狗原本的案件，所以要看回傳的 id。
  Future<CaseDetail> editCase(int userId, int id, {CaseLevel? level, CaseStatus? status, int? animalId}) async => CaseDetail.fromJson(
    await _send(
      'PATCH',
      '/cases/$id',
      userId: userId,
      body: {
        'level': ?level?.name,
        'status': ?switch (status) {
          CaseStatus.inCare => 'in_care',
          CaseStatus.atHospital => 'at_hospital',
          CaseStatus.closedPaused => 'closed_paused',
          _ => null,
        },
        'animal_id': ?animalId,
      },
    ) as Map<String, dynamic>,
  );

  Future<void> releaseCase(int userId, int id) => _send('POST', '/cases/$id/release', userId: userId);

  Future<void> retrySummary(int userId, int id) => _send('POST', '/cases/$id/summary', userId: userId);

  Future<void> orderCases(int userId, List<int> ids, String reason) =>
      _send('PUT', '/cases/order', userId: userId, body: {'case_ids': ids, 'reason': reason});

  Future<void> autoOrderCases(int userId) => _send('DELETE', '/cases/order', userId: userId);

  Future<TriageTable> triage(int userId) async => TriageTable.fromJson(await _get('/triage', userId: userId) as Map<String, dynamic>);

  // 待確認
  Future<Inbox> inbox(int userId) async => Inbox.fromJson(await _get('/inbox', userId: userId) as Map<String, dynamic>);

  Future<void> confirmRule(int userId, int id) => _send('POST', '/rules/$id/confirm', userId: userId);

  Future<void> rejectRule(int userId, int id) => _send('POST', '/rules/$id/reject', userId: userId);

  Future<void> editRule(int userId, int id, {required RuleType type, required int animalId, int? withId}) =>
      _send('PATCH', '/rules/$id', userId: userId, body: {'type': type.name, 'animal_id': animalId, 'with_id': withId});

  /// 「AI 聽錯了」。交給人看，不會自動解除暫停。
  Future<Report> disputeReport(int userId, int id) async =>
      Report.fromJson(await _send('POST', '/reports/$id/dispute', userId: userId) as Map<String, dynamic>);

  /// 帶這隻狗出門前要知道的事。
  Future<DogCare> care(int userId, int animalId) async =>
      DogCare.fromJson(await _get('/animals/$animalId/care', userId: userId) as Map<String, dynamic>);

  Future<void> resolveReport(int userId, int id) => _send('POST', '/reports/$id/resolve', userId: userId);

  // 便便照片
  /// 回傳回報的編號，之後用 [report] 看結果。clientId 相同時，重送只會有一筆。
  Future<int> sendStoolPhoto(
    int userId, {
    required String clientId,
    required int animalId,
    required Loose loose,
    required Uint8List photo,
  }) async {
    final j = await _send(
      'POST',
      '/stool-photos?client_id=$clientId&animal_id=$animalId&loose=${loose.name}',
      userId: userId,
      bytes: (photo, 'image/jpeg'),
      timeout: const Duration(seconds: 30),
    );
    return (j as Map)['id'] as int;
  }

  /// 示範用的照片，沒有實物可拍時用。
  Future<List<({String id, String label})>> stoolSamples() async => [
    for (final s in await _get('/demo/stool-samples') as List) (id: (s as Map)['id'] as String, label: s['label'] as String),
  ];

  Future<Uint8List> stoolSample(String id) async => (await _request('GET', '/demo/stool-samples/$id')).bodyBytes;

  /// 只有獸醫看得到。不給 animalId 就是全部，新的在前面。
  Future<StoolList> stoolPhotos(int userId, {int? animalId}) async => StoolList.fromJson(
    await _get('/stool-photos${animalId == null ? '' : '?animal_id=$animalId'}', userId: userId) as Map<String, dynamic>,
  );

  Future<Uint8List> stoolImage(int userId, int id) async => (await _request('GET', '/stool-photos/$id/image', userId: userId)).bodyBytes;

  // 傷口照片，AI 不看
  Future<int> sendWoundPhoto(
    int userId, {
    required String clientId,
    required int animalId,
    required Wound wound,
    required Uint8List photo,
  }) async {
    final j = await _send(
      'POST',
      '/wound-photos?client_id=$clientId&animal_id=$animalId&part=${wound.part.name}&size=${wound.size.name}',
      userId: userId,
      bytes: (photo, 'image/jpeg'),
      timeout: const Duration(seconds: 30),
    );
    return (j as Map)['id'] as int;
  }

  Future<List<({String id, String label})>> woundSamples() async => [
    for (final s in await _get('/demo/wound-samples') as List) (id: (s as Map)['id'] as String, label: s['label'] as String),
  ];

  Future<Uint8List> woundSample(String id) async => (await _request('GET', '/demo/wound-samples/$id')).bodyBytes;

  /// 只有獸醫看得到。
  Future<Uint8List> woundImage(int userId, int id) async => (await _request('GET', '/wound-photos/$id/image', userId: userId)).bodyBytes;

  Future<StoolPhoto> scoreStool(int userId, int id, double score) async =>
      StoolPhoto.fromJson(await _send('PUT', '/stool-photos/$id/score', userId: userId, body: {'score': score}) as Map<String, dynamic>);

  Future<Object?> _get(String path, {int? userId}) => _send('GET', path, userId: userId);

  Future<Object?> _send(
    String method,
    String path, {
    int? userId,
    Object? body,
    (Uint8List, String)? bytes,
    Duration timeout = const Duration(seconds: 8),
  }) async {
    final text = utf8.decode((await _request(method, path, userId: userId, body: body, bytes: bytes, timeout: timeout)).bodyBytes);
    return text.isEmpty ? null : jsonDecode(text);
  }

  /// bytes 是檔案內容和格式。
  Future<http.Response> _request(
    String method,
    String path, {
    int? userId,
    Object? body,
    (Uint8List, String)? bytes,
    Duration timeout = const Duration(seconds: 8),
  }) async {
    final req = http.Request(method, Uri.parse('$baseUrl/api/v1$path'));
    if (userId != null) req.headers['X-Demo-User'] = '$userId';
    if (body != null) {
      req.headers['Content-Type'] = 'application/json';
      req.body = jsonEncode(body);
    }
    if (bytes case (final data, final type)) {
      req.headers['Content-Type'] = type;
      req.bodyBytes = data;
    }
    final http.Response res;
    try {
      res = await _client.send(req).then(http.Response.fromStream).timeout(timeout);
    } on Exception {
      throw const ApiException('連不上伺服器，請確認網路後再試一次');
    }
    if (res.statusCode < 300) return res;
    if (res.statusCode == 401) throw const ApiException('請重新選擇身分', [], 401);
    throw _error(res.statusCode, utf8.decode(res.bodyBytes, allowMalformed: true));
  }

  /// 後端的 detail 是一句話，或 {message, violations}。
  static ApiException _error(int status, String text) {
    Object? detail;
    try {
      detail = (jsonDecode(text) as Map)['detail'];
    } on Object {
      detail = null;
    }
    return switch (detail) {
      final String message => ApiException(message, const [], status),
      {'message': final String message, 'violations': final List<dynamic> v} => ApiException(message, v.cast<String>(), status),
      _ => ApiException('伺服器出了點問題（$status）', const [], status),
    };
  }
}
