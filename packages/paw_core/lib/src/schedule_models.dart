import 'models.dart';

typedef Json = Map<String, dynamic>;

List<T> _list<T>(Object? raw, T Function(Json) of) => [for (final x in raw as List) of(x as Json)];

/// 一輪放風的日期和時間。日期直接用伺服器給的字，不受手機時區影響。
class RoundTime {
  const RoundTime({required this.date, required this.seq, required this.start, required this.end});

  factory RoundTime.fromJson(Json j) => RoundTime(
    date: j['date'] as String,
    seq: j['seq'] as int,
    start: (j['start'] as String).substring(0, 5),
    end: (j['end'] as String).substring(0, 5),
  );

  final String date;
  final int seq;
  final String start;
  final String end;

  String get hours => '$start–$end';
}

/// 「09:30」→ 570。時間只用來比先後和畫位置，不碰時區。
int minuteOf(String hhmm) => int.parse(hhmm.substring(0, 2)) * 60 + int.parse(hhmm.substring(3, 5));

/// 570 → 「09:30」
String clockOf(int minute) => '${'${minute ~/ 60}'.padLeft(2, '0')}:${'${minute % 60}'.padLeft(2, '0')}';

/// 志工某一天從幾點待到幾點。
class WorkShift {
  WorkShift.fromJson(Json j)
    : userId = j['user_id'] as int,
      date = j['date'] as String,
      start = (j['start'] as String).substring(0, 5),
      end = (j['end'] as String).substring(0, 5),
      absent = j['absent'] as bool;

  final int userId;
  final String date;
  final String start;
  final String end;

  /// 原本會來，後來說不來。
  final bool absent;

  String get hours => '$start–$end';
}

/// 「今天 1/9（六）」。now 是伺服器的時間字串，示範時是固定的時鐘。
String dayLabel(String date, String now) {
  final d = DateTime.parse('${date}T00:00:00Z');
  final days = d.difference(DateTime.parse('${now.substring(0, 10)}T00:00:00Z')).inDays;
  final prefix = switch (days) {
    0 => '今天 ',
    1 => '明天 ',
    _ => '',
  };
  return '$prefix${d.month}/${d.day}（${'一二三四五六日'[d.weekday - 1]}）';
}

// --- 志工端 ---
enum OutStatus {
  ready,
  waitCorridor,
  hold,
  healthHold;

  static OutStatus parse(String s) => switch (s) {
    'ready' => ready,
    'wait_corridor' => waitCorridor,
    'health_hold' => healthHold,
    _ => hold, // 看不懂的狀態一律當作不能出門
  };
}

/// 放風單上走到哪了。
enum WalkState { waiting, out, back }

/// 放風單填到哪了：還沒填、AI 填寫中、等志工確認、已送出。
enum SheetState { none, filling, draft, confirmed }

enum NoteKind { together, avoid, handler }

class TaskNote {
  TaskNote.fromJson(Json j) : kind = NoteKind.values.byName(j['kind'] as String), text = j['text'] as String;
  final NoteKind kind;
  final String text;
}

class WalkTask {
  WalkTask.fromJson(Json j)
    : animal = Animal.fromJson(j['animal'] as Json),
      notes = _list(j['notes'], TaskNote.fromJson),
      status = OutStatus.parse(j['out_status'] as String),
      statusText = j['out_text'] as String,
      walk = WalkState.values.byName(j['walk'] as String),
      sheet = SheetState.values.byName(j['sheet'] as String? ?? 'none');

  final Animal animal;
  final List<TaskNote> notes;
  final OutStatus status;
  final String statusText;
  final WalkState walk;
  final SheetState sheet;
}

class MyRound {
  MyRound.fromJson(Json j)
    : id = j['round_id'] as int,
      time = RoundTime.fromJson(j),
      present = j['present'] as bool,
      task = j['task'] == null ? null : WalkTask.fromJson(j['task'] as Json);

  final int id;
  final RoundTime time;
  final bool present;
  final WalkTask? task;
}

class MyAssignments {
  MyAssignments.fromJson(Json j)
    : now = j['now'] as String,
      scheduleId = j['schedule_id'] as int?,
      rounds = _list(j['rounds'], MyRound.fromJson),
      shifts = _list(j['shifts'], WorkShift.fromJson),
      scheduledDays = (j['scheduled_days'] as List).cast<String>().toSet();

  final String now;
  final int? scheduleId;
  final List<MyRound> rounds;
  final List<WorkShift> shifts;

  /// 已發布的班表排到哪幾天。不在裡面的是還沒排，不是沒排到。
  final Set<String> scheduledDays;

  String get today => now.substring(0, 10);

  /// 從今天起的七天。
  List<String> get week {
    final first = DateTime.parse('${today}T00:00:00Z');
    return [for (var i = 0; i < 7; i++) first.add(Duration(days: i)).toIso8601String().substring(0, 10)];
  }

  WorkShift? shiftOn(String day) => shifts.where((s) => s.date == day).firstOrNull;
  List<MyRound> roundsOn(String day) => [
    for (final r in rounds)
      if (r.time.date == day) r,
  ];

  /// 這天要帶的狗。
  List<WalkTask> dogsOn(String day) => [
    for (final r in roundsOn(day))
      if (r.present) ?r.task,
  ];
}

/// 今天的放風單：每一輪誰帶哪隻、走到哪了。
class WalkSheet {
  WalkSheet.fromJson(Json j)
    : now = j['now'] as String,
      scheduleId = j['schedule_id'] as int?,
      rounds = _list(j['rounds'], SheetRound.fromJson),
      paused = _list(j['paused'], Animal.fromJson);

  final String now;
  final int? scheduleId;
  final List<SheetRound> rounds;

  /// 今天先不要帶的狗。
  final List<Animal> paused;

  int count(WalkState s) => [for (final r in rounds) ...r.rows].where((x) => x.task.walk == s).length;
}

class SheetRound {
  SheetRound.fromJson(Json j) : id = j['round_id'] as int, time = RoundTime.fromJson(j), rows = _list(j['rows'], SheetRow.fromJson);

  final int id;
  final RoundTime time;
  final List<SheetRow> rows;
}

class SheetRow {
  SheetRow.fromJson(Json j) : userName = j['user_name'] as String, mine = j['mine'] as bool, task = WalkTask.fromJson(j['task'] as Json);

  final String userName;
  final bool mine;
  final WalkTask task;
}

// --- 管理端 ---
class Person {
  Person.fromJson(Json j) : id = j['id'] as int, name = j['name'] as String, senior = j['senior'] as bool;

  final int id;
  final String name;
  final bool senior;
}

/// 排班頁左邊的一隻狗。
class BoardDog {
  BoardDog.fromJson(Json j)
    : id = j['id'] as int,
      name = j['name'] as String,
      shelterNo = j['shelter_no'] as String,
      waitDays = j['wait_days'] as int,
      paused = j['paused'] as bool;

  final int id;
  final String name;
  final String shelterNo;
  final int waitDays;
  final bool paused;
}

class BoardRound {
  BoardRound.fromJson(Json j)
    : id = j['id'] as int,
      time = RoundTime.fromJson(j),
      capacity = j['capacity'] as int,
      locked = j['locked'] as bool,
      presentIds = (j['present_ids'] as List).cast<int>().toSet();

  final int id;
  final RoundTime time;
  final int capacity;
  final bool locked;

  /// 整輪都在的志工。排班只會用這些人。
  final Set<int> presentIds;
}

class PlanCell {
  PlanCell.fromJson(Json j)
    : roundId = j['round_id'] as int,
      userId = j['user_id'] as int,
      userName = j['user_name'] as String,
      animalId = j['animal_id'] as int,
      animalName = j['animal_name'] as String,
      animalNo = j['animal_no'] as String,
      change = j['change'] as String?,
      previousUserName = j['previous_user_name'] as String?;

  final int roundId;
  final int userId;
  final String userName;
  final int animalId;
  final String animalName;
  final String animalNo;

  /// 和已發布的班表比：null 沒變、added 這輪新排、handler 換人帶。
  final String? change;
  final String? previousUserName;
}

class RemovedCell {
  RemovedCell.fromJson(Json j)
    : roundId = j['round_id'] as int,
      animalId = j['animal_id'] as int,
      animalName = j['animal_name'] as String,
      userName = j['user_name'] as String;

  final int roundId;
  final int animalId;
  final String animalName;
  final String userName;
}

class Unscheduled {
  Unscheduled.fromJson(Json j)
    : animalId = j['animal_id'] as int,
      animalName = j['animal_name'] as String,
      animalNo = j['animal_no'] as String,
      reason = j['reason'] as String,
      reasonText = j['reason_text'] as String;

  final int animalId;
  final String animalName;
  final String animalNo;
  final String reason;
  final String reasonText;

  bool get isHealth => reason == 'health_paused' || reason == 'companion_paused';
}

class CorridorStep {
  CorridorStep.fromJson(Json j)
    : roundId = j['round_id'] as int,
      nextRoundId = j['next_round_id'] as int,
      firstName = j['first_name'] as String,
      secondName = j['second_name'] as String,
      cleared = j['cleared'] as bool;

  final int roundId;
  final int nextRoundId;
  final String firstName;
  final String secondName;
  final bool cleared;
}

class Schedule {
  Schedule.fromJson(Json j)
    : id = j['id'] as int,
      cells = _list(j['assignments'], PlanCell.fromJson),
      removed = _list(j['removed'], RemovedCell.fromJson),
      unscheduled = _list(j['unscheduled'], Unscheduled.fromJson),
      changes = (j['changes'] as List).cast<String>(),
      violations = (j['violations'] as List).cast<String>(),
      corridor = _list(j['corridor'], CorridorStep.fromJson);

  final int id;
  final List<PlanCell> cells;
  final List<RemovedCell> removed;
  final List<Unscheduled> unscheduled;

  /// 排完之後才發生的事，重排才會算進來。
  final List<String> changes;

  /// 用現在的規則和到場狀況檢查。不是空的就要重排。
  final List<String> violations;
  final List<CorridorStep> corridor;

  int get changeCount => cells.where((c) => c.change != null).length;
}

class Board {
  Board.fromJson(Json j)
    : now = j['now'] as String,
      rounds = _list(j['rounds'], BoardRound.fromJson),
      volunteers = _list(j['volunteers'], Person.fromJson),
      shifts = _list(j['shifts'], WorkShift.fromJson),
      dogs = _list(j['dogs'], BoardDog.fromJson),
      published = j['published'] == null ? null : Schedule.fromJson(j['published'] as Json),
      draft = j['draft'] == null ? null : Schedule.fromJson(j['draft'] as Json),
      question = j['question'] == null ? null : BoardQuestion.fromJson(j['question'] as Json);

  final String now;
  final List<BoardRound> rounds;
  final List<Person> volunteers;
  final List<WorkShift> shifts;

  /// 等最久的在前。
  final List<BoardDog> dogs;
  final Schedule? published;
  final Schedule? draft;
  final BoardQuestion? question;
}

/// 放寬哪一條規則班表會變好：問了誰、答了沒。
class BoardQuestion {
  BoardQuestion.fromJson(Json j)
    : id = j['id'] as int,
      text = j['text'] as String,
      options = (j['options'] as List).cast<String>(),
      askedName = j['asked_name'] as String,
      mine = j['mine'] as bool,
      answer = j['answer'] as String?,
      why = j['why'] as String;

  final int id;
  final String text;
  final List<String> options;
  final String askedName;

  /// 資深都不在場，由帶班者回答。
  final bool mine;
  final String? answer;
  final String why;
}
