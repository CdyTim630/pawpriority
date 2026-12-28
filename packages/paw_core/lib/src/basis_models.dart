import 'report_models.dart';
import 'schedule_models.dart';

class BasisRound {
  BasisRound.fromJson(Json j)
    : id = j['id'] as int,
      time = RoundTime.fromJson(j),
      capacity = j['capacity'] as int,
      locked = j['locked'] as bool,
      people = (j['people'] as List).cast<String>();

  final int id;
  final RoundTime time;
  final int capacity;
  final bool locked;
  final List<String> people;
}

class BasisGoal {
  BasisGoal.fromJson(Json j)
    : key = j['key'] as String,
      title = j['title'] as String,
      result = j['result'] as String,
      proven = j['proven'] as bool?;

  final String key;
  final String title;
  final String result;

  /// true 是求解器已證明沒有更好的，false 是時間內找到最好的，null 是這次沒有算。
  final bool? proven;
}

class BasisCheck {
  BasisCheck.fromJson(Json j) : title = j['title'] as String, detail = j['detail'] as String;
  final String title;
  final String detail;
}

/// 同一批狗，一隻一隻照順序排和求解器排的差別。
class BasisCompare {
  BasisCompare.fromJson(Json j)
    : title = j['title'] as String,
      byHand = j['by_hand'] as String,
      solver = j['solver'] as String,
      better = j['better'] as bool;
  final String title;
  final String byHand;
  final String solver;
  final bool better;
}

class BasisCell {
  BasisCell.fromJson(Json j)
    : roundId = j['round_id'] as int,
      options = j['options'] as int,
      userName = j['user_name'] as String?,
      whyNot = j['why_not'] as String?;
  final int roundId;

  /// 這一輪有幾個人可以帶牠。
  final int options;
  final String? userName;

  /// 沒排在這一輪的原因；null 是排在這裡。
  final String? whyNot;
}

class BasisDog {
  BasisDog.fromJson(Json j)
    : id = j['animal_id'] as int,
      name = j['name'] as String,
      waitDays = j['wait_days'] as int,
      paused = j['paused'] as bool,
      seniorOnly = j['senior_only'] as bool,
      scheduled = j['scheduled'] as bool,
      reasons = (j['reasons'] as List).cast<String>(),
      cells = [for (final c in j['cells'] as List) BasisCell.fromJson(c as Json)];

  final int id;
  final String name;
  final int waitDays;
  final bool paused;
  final bool seniorOnly;
  final bool scheduled;
  final List<String> reasons;
  final List<BasisCell> cells;
}

/// 排班當下的快照：求解器看到什麼、守了什麼、怎麼取捨。
class Basis {
  Basis.fromJson(Json j)
    : id = j['id'] as int,
      isDraft = j['status'] == 'draft',
      version = (j['solver'] as Json)['version'] as String,
      choices = (j['solver'] as Json)['choices'] as int,
      limits = (j['solver'] as Json)['limits'] as int,
      seconds = ((j['solver'] as Json)['seconds'] as num).toDouble(),
      goalOrder = (j['goal_order'] as List).cast<String>(),
      changes = (j['changes'] as List).cast<String>(),
      rounds = [for (final x in j['rounds'] as List) BasisRound.fromJson(x as Json)],
      rules = [for (final x in j['rules'] as List) CareRule.fromJson(x as Json)],
      dogs = [for (final x in j['dogs'] as List) BasisDog.fromJson(x as Json)],
      goals = [for (final x in j['goals'] as List) BasisGoal.fromJson(x as Json)],
      checks = [for (final x in j['checks'] as List) BasisCheck.fromJson(x as Json)],
      compare = [for (final x in j['compare'] as List? ?? const []) BasisCompare.fromJson(x as Json)];

  static const defaultOrder = ['longest_wait_unwalked', 'dogs_out', 'corridor_clears', 'long_waiters_first', 'fewest_changes'];

  final int id;
  final bool isDraft;
  final String version;
  final int choices;
  final int limits;
  final double seconds;
  final List<String> goalOrder;

  /// 排完之後才發生的事，重排才會算進來。
  final List<String> changes;
  final List<BasisRound> rounds;
  final List<CareRule> rules;
  final List<BasisDog> dogs;
  final List<BasisGoal> goals;
  final List<BasisCheck> checks;

  /// 換過先後順序時是空的，目標不同不能比。
  final List<BasisCompare> compare;
}
