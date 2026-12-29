import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:paw_core/paw_core.dart';

import 'device_store.dart';

const outboxEvery = Duration(seconds: 5);

/// 伺服器連得上、但這一則一直失敗時，愈等愈久（最多每 12 次試一次），免得一直重傳錄音。
const _maxSkip = 12;

String joinHeard(String before, String heard) => before.isEmpty ? heard : '$before，$heard';

/// 沒連上時存在手機裡的一則回報。
class SavedReport {
  SavedReport({
    required this.clientId,
    required this.userId,
    required this.text,
    this.seconds,
    this.dogId,
    this.emergencyId,
    this.loose,
    this.wound,
  });

  SavedReport.fromJson(Map<String, dynamic> j)
    : clientId = j['client_id'] as String,
      userId = j['user_id'] as int,
      text = j['text'] as String,
      seconds = j['seconds'] as int?,
      dogId = j['dog_id'] as int?,
      emergencyId = j['emergency_id'] as int?,
      loose = j['loose'] == null ? null : Loose.values.byName(j['loose'] as String),
      wound = switch (j) {
        {'part': final String part, 'size': final String size} => (
          part: WoundPart.values.byName(part),
          size: WoundSize.values.byName(size),
        ),
        _ => null,
      },
      reportId = j['report_id'] as int?,
      problem = j['problem'] as String?;

  Map<String, Object?> toJson() => {
    'client_id': clientId, 'user_id': userId, 'text': text, 'seconds': seconds, 'dog_id': dogId, //
    'emergency_id': emergencyId,
    'loose': loose?.name,
    'part': wound?.part.name,
    'size': wound?.size.name,
    'report_id': reportId,
    'problem': problem,
  };

  /// 重送都用同一個，後端才不會變成兩筆。
  final String clientId;
  final int userId;
  String text;

  /// 還沒聽寫的錄音有幾秒；null 是只有文字。
  int? seconds;
  final int? dogId;
  final int? emergencyId;

  /// 便便照片的回答。
  final Loose? loose;

  /// 傷口照片的部位和大小。兩個都是 null 就是說話回報。
  final Wound? wound;

  bool get _isPhoto => loose != null || wound != null;

  /// 還要留在手機裡的檔案。
  String? get _file => _isPhoto && !delivered
      ? '$clientId.jpg'
      : seconds != null
      ? '$clientId.wav'
      : null;

  /// 後端的編號；null 是還沒送到。
  int? reportId;

  /// 再送也不會成功的原因。
  String? problem;

  /// 送到之後 AI 的結果。
  Report? result;

  bool sending = false;
  int _fails = 0;
  int _skip = 0;

  bool get delivered => reportId != null;
  bool get waiting => !delivered && problem == null;
  bool get _settled => problem != null || (result != null && result!.status != ReportStatus.pending);
}

/// 還沒送出的回報。整個 App 只有一個，離開頁面、關掉 App 再打開都會繼續補送。
class ReportOutbox extends ChangeNotifier {
  ReportOutbox({required this.api, required this.store}) {
    try {
      for (final j in jsonDecode(store.read(_key) ?? '[]') as List) {
        _items.add(SavedReport.fromJson(j as Map<String, dynamic>));
      }
    } on Object {
      _items.clear();
    }
    if (_items.isNotEmpty) {
      _tidy();
      _pump();
    }
  }

  static const _key = 'report_outbox';
  final PawApi api;
  final DeviceStore store;
  final _items = <SavedReport>[];
  Timer? _tick;
  bool _busy = false;
  bool _gone = false;

  List<SavedReport> of(int userId) => [
    for (final r in _items)
      if (r.userId == userId) r,
  ];

  /// file 是錄音或照片。存好才回來；存不進手機時會丟出錯誤，這一則就不算存了。
  Future<void> add(SavedReport r, {Uint8List? file}) async {
    if (file != null) await store.saveFile(r._file!, file);
    _items.add(r);
    try {
      await _write();
    } on Object {
      _items.remove(r);
      rethrow;
    }
    _changed();
    _schedule();
  }

  Future<void> remove(SavedReport r) async {
    _items.remove(r);
    _changed();
    await _save();
    _tidy();
  }

  void _changed() {
    if (!_gone) notifyListeners();
  }

  Future<void> _write() => store.write(_key, jsonEncode([for (final r in _items) r.toJson()]));

  Future<void> _save() async {
    try {
      await _write();
    } on Object {
      // 手機存不進去，App 開著的時候仍會繼續送
    }
  }

  void _tidy() => store.keepFiles({for (final r in _items) ?r._file}).ignore();

  void _schedule() {
    if (_gone) return;
    if (_items.every((r) => r._settled)) {
      _tick?.cancel();
      _tick = null;
    } else {
      _tick ??= Timer.periodic(outboxEvery, (_) => _pump());
    }
  }

  Future<void> _pump() async {
    if (_busy) return;
    _busy = true;
    try {
      for (final r in [..._items]) {
        if (_gone) return;
        if (r._settled || !_items.contains(r)) continue;
        if (r._skip > 0) {
          r._skip--;
          continue;
        }
        if (r.delivered) {
          await _askResult(r);
        } else {
          try {
            await api.bootstrap(r.userId); // 先確認連得上，才傳錄音
          } on Object {
            break;
          }
          if (_gone) return;
          if (_items.contains(r)) await _send(r);
        }
      }
    } finally {
      _busy = false;
      _schedule();
    }
  }

  Future<void> _send(SavedReport r) async {
    r.sending = true;
    _changed();
    try {
      if (r.seconds != null) {
        final wav = await store.file(r._file!);
        final heard = wav == null ? '' : (await api.transcribe(r.userId, wav)).trim();
        if (heard.isEmpty && r.text.isEmpty) {
          r.problem = '這段錄音聽不出內容，請再說一次。';
        } else {
          if (heard.isNotEmpty) r.text = joinHeard(r.text, heard);
          if (r.text.length > 500) r.text = r.text.substring(0, 500).trim(); // 後端的上限
        }
        r.seconds = null;
        await _save(); // 先記下文字再送，中斷後重送的內容才會一樣
        _tidy();
      }
      if (r._isPhoto) {
        await _sendPhoto(r);
      } else if (r.problem == null) {
        r.reportId = await api.sendReport(r.userId, clientId: r.clientId, text: r.text, hintId: r.dogId, emergencyId: r.emergencyId);
      }
    } on ApiException catch (e) {
      final s = e.status;
      if (s != null && s >= 400 && s < 500) {
        r.problem = e.message;
      } else {
        _later(r);
      }
    } on Object {
      _later(r);
    }
    r.sending = false;
    if (_gone) return _save().ignore();
    _changed();
    await _save();
    if (r.delivered) await _askResult(r);
  }

  Future<void> _sendPhoto(SavedReport r) async {
    final photo = await store.file(r._file!);
    if (photo == null) {
      r.problem = '照片不見了，請再拍一張。';
      return;
    }
    r.reportId = r.wound == null
        ? await api.sendStoolPhoto(r.userId, clientId: r.clientId, animalId: r.dogId!, loose: r.loose!, photo: photo)
        : await api.sendWoundPhoto(r.userId, clientId: r.clientId, animalId: r.dogId!, wound: r.wound!, photo: photo);
    _tidy();
  }

  void _later(SavedReport r) {
    r._skip = (1 << r._fails.clamp(0, 4)) - 1;
    if (r._skip > _maxSkip) r._skip = _maxSkip;
    r._fails++;
  }

  Future<void> _askResult(SavedReport r) async {
    try {
      final got = await api.report(r.userId, r.reportId!);
      if (got.text != r.text) return await remove(r); // 示範資料重置過，同一個編號已經是別的回報
      r.result = got;
      _changed();
    } on ApiException catch (e) {
      if (e.status == 404) await remove(r); // 示範資料重置過
    } on Object {
      // 下一次再問
    }
  }

  @override
  void dispose() {
    _gone = true;
    _tick?.cancel();
    super.dispose();
  }
}

class OutboxScope extends InheritedNotifier<ReportOutbox> {
  const OutboxScope({super.key, required ReportOutbox outbox, required super.child}) : super(notifier: outbox);

  /// 會跟著更新畫面。
  static ReportOutbox watch(BuildContext context) => context.dependOnInheritedWidgetOfExactType<OutboxScope>()!.notifier!;

  static ReportOutbox read(BuildContext context) => context.getInheritedWidgetOfExactType<OutboxScope>()!.notifier!;
}
