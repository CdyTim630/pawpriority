import 'models.dart';
import 'schedule_models.dart';

enum TieKind { avoid, together, cage }

/// 和另一隻狗的一種關係。
class Tie {
  Tie.fromJson(Json j) : kind = TieKind.values.byName(j['kind'] as String), text = j['text'] as String, confirmed = j['confirmed'] as bool;
  final TieKind kind;
  final String text;
  final bool confirmed;
}

class DogLink {
  DogLink.fromJson(Json j)
    : animalId = j['animal_id'] as int,
      name = j['name'] as String,
      ties = [for (final t in j['ties'] as List) Tie.fromJson(t as Json)];

  final int animalId;
  final String name;
  final List<Tie> ties;
}

enum LifeKind { intake, walk, pause, release, said }

class LifeEvent {
  LifeEvent.fromJson(Json j)
    : date = j['date'] as String,
      kind = LifeKind.values.byName(j['kind'] as String),
      title = j['title'] as String,
      detail = j['detail'] as String?;

  final String date;
  final LifeKind kind;
  final String title;
  final String? detail;
}

class NextWalk {
  NextWalk.fromJson(Json j)
    : date = j['date'] as String,
      start = (j['start'] as String).substring(0, 5),
      userName = j['user_name'] as String;

  final String date;
  final String start;
  final String userName;
}

/// 名冊的身分卡。只有帶班者和獸醫拿得到。
class DogProfile {
  DogProfile.fromJson(Json j)
    : number = [for (final n in j['number'] as List) (text: (n as Json)['text'] as String, means: n['means'] as String)],
      animal = Animal.fromJson(j['animal'] as Json),
      breed = j['breed'] as String,
      coat = j['coat'] as String,
      age = j['age'] as int,
      birthYear = j['birth_year'] as int,
      weightKg = (j['weight_kg'] as num).toDouble(),
      size = j['size'] as String,
      neutered = j['neutered'] as bool,
      intakeDate = j['intake_date'] as String,
      intakeFrom = j['intake_from'] as String,
      daysHere = j['days_here'] as int,
      seniorOnly = j['senior_only'] as bool,
      nextWalk = j['next_walk'] == null ? null : NextWalk.fromJson(j['next_walk'] as Json),
      links = [for (final x in j['links'] as List) DogLink.fromJson(x as Json)],
      timeline = [for (final x in j['timeline'] as List) LifeEvent.fromJson(x as Json)];

  /// 收容編號拆開來看。
  final List<({String text, String means})> number;
  final Animal animal;
  final String breed;
  final String coat;
  final int age;
  final int birthYear;
  final double weightKg;
  final String size;
  final bool neutered;
  final String intakeDate;
  final String intakeFrom;
  final int daysHere;
  final bool seniorOnly;
  final NextWalk? nextWalk;
  final List<DogLink> links;
  final List<LifeEvent> timeline;
}

/// 2025-08-03 → 2025/8/3
String plainDate(String iso) {
  final d = iso.split('-').map(int.parse).toList();
  return '${d[0]}/${d[1]}/${d[2]}';
}

/// 帶這隻狗出門前要知道的事，只有已經生效的規則。
class DogCare {
  DogCare.fromJson(Json j) : paused = j['paused'] as String?, notes = [for (final n in j['notes'] as List) TaskNote.fromJson(n as Json)];

  /// 為什麼暫停出門；null 是沒有暫停。
  final String? paused;
  final List<TaskNote> notes;
}
