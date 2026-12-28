import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:paw_core/paw_core.dart';

import 'client_id.dart';
import 'device_store.dart';

/// 帶班者多久沒回應，就提醒改打值班電話。
const lateAfter = Duration(minutes: 2);
const retryEvery = Duration(seconds: 3);

/// 按下後先等幾秒才通知，讓誤觸的人可以取消。醫院和撥號不用等。
const holdSeconds = 3;

/// 志工按下的一次急件。
class Emergency {
  Emergency({required this.clientId, required this.userId, this.dogId, this.id}) : sentDogId = id == null ? null : dogId;

  Emergency.fromJson(Map<String, dynamic> j)
    : clientId = j['client_id'] as String,
      userId = j['user_id'] as int,
      dogId = j['dog_id'] as int?,
      id = j['id'] as int?,
      withdrawn = j['withdrawn'] as bool? ?? false;

  Map<String, Object?> toJson() => {'client_id': clientId, 'user_id': userId, 'dog_id': dogId, 'id': id, 'withdrawn': withdrawn};

  final String clientId;
  final int userId;
  int? dogId;

  /// 後端的編號；null 是帶班者還沒收到通知。
  int? id;
  int? sentDogId;
  String? ackedBy;

  /// 後端已經沒有這一筆（示範資料重置過）。
  bool gone = false;

  /// 送過，但沒送到。
  bool failed = false;

  /// 太久沒人回應。
  bool late = false;

  /// 倒數剩幾秒；0 是可以送了。不存進手機：倒數中 App 被關掉，重開後照樣通知，寧可多通知一次。
  int hold = 0;

  /// 志工說按錯了，還沒告訴帶班者。
  bool withdrawn = false;

  /// 補充過狀況。
  bool described = false;

  bool get canWithdraw => dogId == null && !described && !gone;

  bool get delivered => id != null;
  bool get unsent => id == null || dogId != sentDogId;
}

/// 急件的資料和送出。整個 App 只有一個，離開急件頁也會繼續重送。
///
/// 醫院名單和撥號完全不靠這裡的網路動作：places 一定有值（下載的、手機存的、或 App 內建的）。
class EmergencyCenter extends ChangeNotifier {
  EmergencyCenter({required this.api, required this.store, required Places bundled}) : places = _saved(store) ?? bundled {
    try {
      for (final j in jsonDecode(store.read(_outboxKey) ?? '[]') as List) {
        _outbox.add(Emergency.fromJson(j as Map<String, dynamic>));
      }
    } on Object {
      _outbox.clear();
    }
    if (_outbox.isNotEmpty) {
      active = _outbox.last;
      _pump();
    }
  }

  static const _placesKey = 'places', _outboxKey = 'emergency_outbox';
  final PawApi api;
  final DeviceStore store;

  Places places;
  MyAssignments? assignments;
  Emergency? active;
  bool pageOpen = false;

  PawUser? _user;
  final _outbox = <Emergency>[];
  Timer? _tick;
  Timer? _lateTimer;
  Timer? _holdTimer;
  bool _busy = false;
  bool _again = false;
  bool _gone = false;

  static Places? _saved(DeviceStore store) {
    try {
      final raw = store.read(_placesKey);
      return raw == null ? null : Places.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } on Object {
      return null; // 存壞了就用內建的
    }
  }

  PawUser? get user => _user;
  set user(PawUser? u) {
    _user = u;
    assignments = null;
    if (u != null) refreshPlaces();
  }

  /// 目前這位志工按的急件。
  Emergency? get mine => active?.userId == _user?.id ? active : null;

  /// 有網路時更新手機裡的醫院名單和狗。
  Future<void> refreshPlaces() async {
    final u = _user;
    if (u == null) return;
    try {
      final fresh = (await api.bootstrap(u.id)).places;
      if (_gone) return;
      places = fresh;
      store.write(_placesKey, jsonEncode(fresh.toJson())).ignore();
      notifyListeners();
    } on Object {
      // 用原本存的
    }
  }

  /// 今天還沒帶完的狗排最前面，其他照編號。
  List<Animal> get dogs {
    final a = assignments;
    final mine = <int>{
      for (final r in a?.rounds ?? const <MyRound>[])
        if (r.present && r.task != null && a!.now.startsWith(r.time.date) && r.time.end.compareTo(a.now.substring(11, 16)) > 0)
          r.task!.animal.id,
    };
    return [for (final id in mine) ...places.dogs.where((d) => d.id == id), ...places.dogs.where((d) => !mine.contains(d.id))];
  }

  /// 按下紅色按鈕。同一件急件還沒人收到時，再按一次只是回到原本那筆。
  void raise() {
    if (_user == null) return;
    final now = mine;
    if (now == null || now.ackedBy != null || now.gone) start(hold: holdSeconds);
  }

  /// 志工用別的動作表示是真的急件（選狗、撥電話、「有危險」），不用再倒數。
  void confirm() {
    final e = mine;
    if (e == null || e.hold == 0) return;
    _holdTimer?.cancel();
    e.hold = 0;
    notifyListeners();
    _pump();
  }

  /// 按錯了。還在倒數就當作沒發生；已經送過就告訴帶班者是誤觸。
  void withdraw() {
    final e = mine;
    if (e == null || !e.canWithdraw) return;
    _holdTimer?.cancel();
    _lateTimer?.cancel();
    active = null;
    if (e.hold > 0) {
      _outbox.remove(e);
    } else {
      e.withdrawn = true;
      if (!_outbox.contains(e)) _outbox.add(e);
    }
    _save();
    notifyListeners();
    _pump();
  }

  void start({int? dogId, int hold = 0}) {
    final u = _user;
    if (u == null) return;
    final e = Emergency(clientId: newClientId(), userId: u.id, dogId: dogId)..hold = hold;
    _outbox.add(e);
    _save();
    _follow(e);
  }

  /// 狗選定後就會暫停出門，不能自己改回來；換一隻要另開一筆。
  void chooseDog(int dogId) {
    final e = mine;
    if (e == null || e.dogId != null) return start(dogId: dogId);
    _holdTimer?.cancel();
    e
      ..hold = 0
      ..dogId = dogId;
    if (!_outbox.contains(e)) _outbox.add(e);
    _save();
    notifyListeners();
    _pump();
  }

  /// 說話回報被判成急件，後端已經通知帶班者了。
  void adopt(AlertRef a) {
    final u = _user;
    if (u == null || mine?.id == a.id) return;
    _follow(Emergency(clientId: a.clientId, userId: u.id, dogId: a.animalId, id: a.id)..described = true);
  }

  void _follow(Emergency e) {
    active = e;
    _lateTimer?.cancel();
    _lateTimer = Timer(lateAfter, () {
      e.late = true;
      notifyListeners();
    });
    _holdTimer?.cancel();
    if (e.hold > 0) {
      _holdTimer = Timer.periodic(const Duration(seconds: 1), (t) {
        if (--e.hold == 0) {
          t.cancel();
          _pump();
        }
        notifyListeners();
      });
    }
    notifyListeners();
    _pump();
  }

  void _save() => store.write(_outboxKey, jsonEncode([for (final e in _outbox) e.toJson()])).ignore();

  /// 送出還沒送到的，再問帶班者收到了沒。沒事做就停下來。
  Future<void> _pump() async {
    if (_busy) {
      _again = true;
      return;
    }
    _busy = true;
    do {
      _again = false;
      for (final e in [..._outbox]) {
        if (e.hold > 0) continue;
        await _send(e);
        if (_gone) return;
      }
      await _askAcked();
      if (_gone) return;
    } while (_again);
    _busy = false;
    final a = active;
    final more = _outbox.isNotEmpty || (a != null && a.ackedBy == null && !a.gone);
    if (!more) {
      _tick?.cancel();
      _tick = null;
    } else {
      _tick ??= Timer.periodic(retryEvery, (_) {
        if (!_busy) _pump();
      });
    }
  }

  Future<void> _send(Emergency e) async {
    final dog = e.dogId; // 等回覆時可能又選了狗
    try {
      if (e.withdrawn && e.delivered) return await _sendWithdraw(e);
      final got = await api.raiseEmergency(e.userId, clientId: e.clientId, animalId: dog);
      e
        ..id = got.id
        ..sentDogId = dog
        ..dogId = e.dogId ?? got.dog?.id
        ..failed = false;
      if (got.dog != null && dog == null) e.sentDogId = e.dogId;
      if (e.withdrawn) return await _sendWithdraw(e);
      if (!e.unsent) _outbox.remove(e);
    } on Object {
      e.failed = true;
    }
    if (_gone) return;
    _save();
    notifyListeners();
  }

  /// 連不上時留在待送裡，下一次再試。
  Future<void> _sendWithdraw(Emergency e) async {
    try {
      await api.withdrawEmergency(e.userId, e.id!);
    } on ApiException catch (x) {
      if (x.status != 409 && x.status != 404) rethrow;
      if (x.status == 409 && active == null) active = e..described = true; // 收不回，回到這筆急件
      e.withdrawn = false;
    }
    _outbox.remove(e);
    if (_gone) return;
    _save();
    notifyListeners();
  }

  Future<void> _askAcked() async {
    final e = active;
    if (e == null || e.withdrawn || !e.delivered || e.ackedBy != null || e.gone) return;
    try {
      final got = await api.emergency(e.userId, e.id!);
      if (_gone) return;
      e.ackedBy = got.ackedBy;
      e.described = e.described || got.quotes.isNotEmpty || got.symptoms.isNotEmpty;
      if (e.dogId == null && got.dog != null) e.dogId = e.sentDogId = got.dog!.id; // 補充時說了狗名
      if (e.ackedBy != null) _lateTimer?.cancel();
      notifyListeners();
    } on ApiException catch (x) {
      if (_gone || x.status != 404) return;
      e.gone = e.late = true;
      notifyListeners();
    } on Object {
      // 下一次再問；太久沒收到時畫面會提醒打電話
    }
  }

  /// 補充完馬上更新，不等下一次。
  void poke() {
    mine?.described = true;
    notifyListeners();
    _pump();
  }

  void setPageOpen(bool open) {
    pageOpen = open;
    if (!open && active?.ackedBy != null) active = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _gone = true;
    _tick?.cancel();
    _lateTimer?.cancel();
    _holdTimer?.cancel();
    super.dispose();
  }
}

class EmergencyScope extends InheritedNotifier<EmergencyCenter> {
  const EmergencyScope({super.key, required EmergencyCenter center, required super.child}) : super(notifier: center);

  /// 會跟著更新畫面。
  static EmergencyCenter watch(BuildContext context) => context.dependOnInheritedWidgetOfExactType<EmergencyScope>()!.notifier!;

  static EmergencyCenter read(BuildContext context) => context.getInheritedWidgetOfExactType<EmergencyScope>()!.notifier!;
}
