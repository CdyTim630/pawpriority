import 'dart:math';

import 'models.dart';
import 'schedule_models.dart';

class Hospital {
  Hospital.fromJson(Json j)
    : id = j['id'] as int,
      name = j['name'] as String,
      lat = (j['lat'] as num).toDouble(),
      lng = (j['lng'] as num).toDouble(),
      phone = j['phone'] as String,
      is24h = j['is_24h'] as bool,
      open = j['open'] as String?,
      close = j['close'] as String?,
      closedWeekdays = (j['closed_weekdays'] as List).cast<int>();

  final int id;
  final String name;
  final double lat;
  final double lng;
  final String phone;
  final bool is24h;
  final String? open;
  final String? close;

  /// 0 是星期一。
  final List<int> closedWeekdays;

  /// now 是台灣時間。
  bool isOpen(DateTime now) {
    if (is24h) return true;
    if (open == null || close == null || closedWeekdays.contains(now.weekday - 1)) return false;
    String two(int n) => '$n'.padLeft(2, '0');
    final hm = '${two(now.hour)}:${two(now.minute)}';
    return open!.compareTo(hm) <= 0 && hm.compareTo(close!) < 0;
  }
}

typedef NearHospital = ({Hospital hospital, bool open, double km});

/// 把時間換成台灣時間的年月日時分，不受手機時區影響。
DateTime taipei(DateTime t) => t.toUtc().add(const Duration(hours: 8));

/// 急件頁需要的全部資料。可以整包存在手機，沒網路、沒後端也能用。
class Places {
  Places.fromJson(Json j)
    : _raw = {for (final k in _keys) k: j[k]},
      demoMode = j['demo_mode'] as bool,
      _serverNow = taipei(DateTime.parse(j['now'] as String)),
      lat = ((j['shelter'] as Json)['lat'] as num).toDouble(),
      lng = ((j['shelter'] as Json)['lng'] as num).toDouble(),
      dutyPhone = (j['shelter'] as Json)['duty_phone'] as String,
      hospitals = [for (final h in j['hospitals'] as List) Hospital.fromJson(h as Json)],
      dogs = [for (final a in j['animals'] as List? ?? const []) Animal.fromJson(a as Json)];

  static const _keys = ['demo_mode', 'now', 'shelter', 'hospitals', 'animals'];
  final Json _raw;
  Json toJson() => _raw;

  final bool demoMode;
  final DateTime _serverNow;
  final double lat;
  final double lng;
  final String dutyPhone;
  final List<Hospital> hospitals;
  final List<Animal> dogs;

  /// 示範時用固定的時鐘。
  DateTime get now => demoMode ? _serverNow : taipei(DateTime.now());

  /// 營業中的在前，再比離收容所的直線距離。打烊的也列出來。
  List<NearHospital> nearest(DateTime now) =>
      [for (final h in hospitals) (hospital: h, open: h.isOpen(now), km: _km(h))]
        ..sort((a, b) => a.open != b.open ? (a.open ? -1 : 1) : a.km.compareTo(b.km));

  double _km(Hospital h) {
    final dx = (h.lng - lng) * 111.32 * cos(lat * pi / 180);
    final dy = (h.lat - lat) * 110.57;
    return sqrt(dx * dx + dy * dy);
  }
}
