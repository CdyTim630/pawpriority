import 'places.dart';

enum Role {
  volunteer('志工'),
  lead('帶班者'),
  vet('獸醫');

  const Role(this.label);
  final String label;
}

class PawUser {
  const PawUser({required this.id, required this.name, required this.role, required this.senior});

  factory PawUser.fromJson(Map<String, dynamic> j) =>
      PawUser(id: j['id'] as int, name: j['name'] as String, role: Role.values.byName(j['role'] as String), senior: j['senior'] as bool);

  final int id;
  final String name;
  final Role role;
  final bool senior;
}

class Animal {
  const Animal({
    required this.id,
    required this.name,
    required this.sex,
    required this.zone,
    required this.cage,
    required this.shelterNo,
    this.note,
    this.paused = false,
    this.waitDays,
  });

  factory Animal.fromJson(Map<String, dynamic> j) => Animal(
    id: j['id'] as int,
    shelterNo: j['shelter_no'] as String? ?? '',
    name: j['name'] as String,
    sex: j['sex'] as String,
    zone: j['zone'] as String,
    cage: j['cage'] as String,
    note: j['note'] as String?,
    paused: j['paused'] as bool,
    waitDays: j['wait_days'] as int?,
  );

  final int id;

  /// 收容編號。App 更新前存在手機裡的舊資料沒有編號，會是空的。
  final String shelterNo;

  /// 用名字、籠位或編號找。編號可以只打一段，不用打橫線；也可以貼全國公告的寫法（AAAEG1150622002）。
  bool matches(String query) {
    String plain(String s) => s.toUpperCase().replaceAll(RegExp(r'[-/\s]'), '');
    final q = plain(query);
    final digits = q.replaceFirst(RegExp(r'^[A-Z]{3,}(?=\d)'), ''); // 去掉所碼
    return [name, cage, shelterNo].any((s) => plain(s).contains(q)) || shelterNo.replaceAll(RegExp(r'\D'), '').contains(digits);
  }

  final String name;
  final String sex;
  final String zone;
  final String cage;
  final String? note;

  /// 傷病暫停，不能帶出門。
  final bool paused;

  /// 只有帶班者和獸醫拿得到，志工是 null。
  final int? waitDays;

  String get sexLabel => sex == 'M' ? '公' : '母';
}

/// 示範用的收容所規模。一次只有一間的資料。
class DemoShelter {
  DemoShelter.fromJson(Map<String, dynamic> j)
    : size = j['size'] as String,
      label = j['label'] as String,
      dogs = j['dogs'] as int,
      volunteers = j['volunteers'] as int,
      perDay = j['per_day'] as int,
      current = j['current'] as bool;

  final String size;
  final String label;
  final int dogs;

  /// 登記的志工；perDay 是一天到班的人數。
  final int volunteers;
  final int perDay;
  final bool current;
}

class Bootstrap {
  const Bootstrap({
    required this.user,
    required this.shelterName,
    required this.dutyPhone,
    required this.mockAi,
    required this.animals,
    required this.places,
  });

  factory Bootstrap.fromJson(Map<String, dynamic> j) => Bootstrap(
    user: PawUser.fromJson(j['user'] as Map<String, dynamic>),
    shelterName: (j['shelter'] as Map<String, dynamic>)['name'] as String,
    dutyPhone: (j['shelter'] as Map<String, dynamic>)['duty_phone'] as String,
    mockAi: j['ai_mode'] != 'gemini',
    animals: [for (final a in j['animals'] as List) Animal.fromJson(a as Map<String, dynamic>)],
    places: Places.fromJson(j),
  );

  final PawUser user;
  final String shelterName;
  final String dutyPhone;

  /// 後端沒有接語音辨識，App 用挑句子代替錄音。
  final bool mockAi;
  final List<Animal> animals;

  /// 存在手機裡，沒網路時急件頁也能用。
  final Places places;

  int get pausedCount => animals.where((a) => a.paused).length;
}
