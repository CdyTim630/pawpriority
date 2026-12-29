import 'emergency_models.dart';
import 'schedule_models.dart';

List<T> _list<T>(Object? raw, T Function(Json) of) => [for (final x in raw as List) of(x as Json)];

// --- 志工端：說話回報 ---
enum ReportStatus {
  pending,
  done,
  needsHuman;

  static ReportStatus parse(String s) => switch (s) {
    'pending' => pending,
    'done' => done,
    _ => needsHuman, // 看不懂的狀態一律交給人
  };
}

enum ResultKind { health, rule, evaluation, note, unclear }

class ReportResult {
  ReportResult.fromJson(Json j)
    : kind = ResultKind.values.byName(j['kind'] as String),
      text = j['text'] as String,
      quote = j['quote'] as String,
      because = j['because'] as String?,
      animalIds = (j['animal_ids'] as List? ?? const []).cast<int>();

  final ResultKind kind;
  final String text;

  /// AI 是根據哪一段話判斷的。追問的答案沒有引用，是空字串。
  final String quote;

  /// 不是從原句來的（例如同籠），說明原因。
  final String? because;
  final List<int> animalIds;
}

class FollowUp {
  FollowUp.fromJson(Json j)
    : id = j['id'] as int,
      text = j['text'] as String,
      options = (j['options'] as List).cast<String>(),
      note = j['note'] as String?,
      animalIds = (j['animal_ids'] as List? ?? const []).cast<int>();

  final int id;
  final String text;
  final List<String> options;

  /// 這條規則原本怎麼來的。
  final String? note;
  final List<int> animalIds;
}

/// 回答之後：規則的題目給一句說明，傷病的追問給更新後的回報。
class Answered {
  Answered.fromJson(Json j) : message = j['message'] as String?, report = j.containsKey('message') ? null : Report.fromJson(j);
  final String? message;
  final Report? report;
}

/// 這句話填進了哪一張放風單。
class SheetRef {
  SheetRef.fromJson(Json j) : roundId = j['round_id'] as int, animalId = j['animal_id'] as int, name = j['name'] as String;

  final int roundId;
  final int animalId;
  final String name;
}

class Report {
  Report.fromJson(Json j)
    : id = j['id'] as int,
      text = j['text'] as String,
      status = ReportStatus.parse(j['ai_status'] as String),
      emergency = j['emergency'] as bool,
      alert = j['alert'] == null ? null : AlertRef.fromJson(j['alert'] as Json),
      results = _list(j['results'], ReportResult.fromJson),
      disputed = j['disputed'] as bool? ?? false,
      fromPhoto = j['from_photo'] as bool? ?? false,
      sheets = _list(j['sheets'] ?? const <Object>[], SheetRef.fromJson),
      question = j['question'] == null ? null : FollowUp.fromJson(j['question'] as Json);

  final int id;
  final String text;
  final ReportStatus status;
  final bool emergency;

  /// 這次回報建立（或併入）的急件。
  final AlertRef? alert;
  final List<ReportResult> results;

  /// 已經說過「AI 聽錯了」。
  final bool disputed;

  /// 便便照片，不是用說的。
  final bool fromPhoto; // 便便或傷口照片
  final List<SheetRef> sheets;
  final FollowUp? question;
}

// --- 管理端：待確認 ---
enum RuleType {
  needs('要陪'),
  conflict('不能碰面'),
  handler('只有資深能帶');

  const RuleType(this.label);
  final String label;
}

class RuleSource {
  RuleSource.fromJson(Json j) : userName = j['user_name'] as String, quote = j['quote'] as String, hearsay = j['hearsay'] as bool;
  final String userName;
  final String quote;
  final bool hearsay;

  /// 示範的起始資料，不是志工在系統裡說的。
  bool get imported => userName == '先前的紀錄';
}

class CareRule {
  CareRule.fromJson(Json j)
    : id = j['id'] as int,
      type = RuleType.values.byName(j['type'] as String),
      animalId = j['animal_id'] as int,
      withId = j['with_id'] as int?,
      held = j['status'] == 'held',
      pending = j['status'] == 'pending',
      fromReport = j['source'] == 'report',
      systemDefault = j['source'] == 'system_default',
      text = j['text'] as String,
      sources = _list(j['sources'], RuleSource.fromJson);

  final int id;
  final RuleType type;
  final int animalId;
  final int? withId;

  /// 還沒確認，但已經先擋下。
  final bool held;

  /// 還沒確認，也還不影響班表。
  final bool pending;

  /// AI 從志工的話聽出來的。
  final bool fromReport;

  /// 新狗的預設限制，不能直接退回或修改。
  final bool systemDefault;
  final String text;
  final List<RuleSource> sources;
}

class EvaluationAsk {
  EvaluationAsk.fromJson(Json j)
    : animalId = j['animal_id'] as int,
      text = j['text'] as String,
      userName = j['user_name'] as String,
      quote = j['quote'] as String;

  final int animalId;
  final String text;
  final String userName;
  final String quote;
}

class UnclearReport {
  UnclearReport.fromJson(Json j)
    : reportId = j['report_id'] as int,
      userName = j['user_name'] as String,
      text = j['text'] as String,
      hintName = j['hint_name'] as String?,
      disputed = j['disputed'] as bool? ?? false,
      results = (j['results'] as List).cast<String>();

  final int reportId;
  final String userName;
  final String text;
  final String? hintName;

  /// 志工說 AI 聽錯了。
  final bool disputed;
  final List<String> results;
}

class Inbox {
  Inbox.fromJson(Json j)
    : rules = _list(j['rules'], CareRule.fromJson),
      evaluations = _list(j['evaluations'], EvaluationAsk.fromJson),
      unclear = _list(j['unclear'], UnclearReport.fromJson);

  final List<CareRule> rules;
  final List<EvaluationAsk> evaluations;
  final List<UnclearReport> unclear;

  bool get isEmpty => rules.isEmpty && evaluations.isEmpty && unclear.isEmpty;
}
