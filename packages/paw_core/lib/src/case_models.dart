import 'emergency_models.dart';
import 'schedule_models.dart';
import 'wound_models.dart';

/// 由急到緩。
enum CaseLevel {
  red('紅', '最急'),
  orange('橙', '很急'),
  yellow('黃', '要快'),
  green('綠', '可以等');

  const CaseLevel(this.label, this.plain);
  final String label;

  /// 不用背顏色也懂的說法。
  final String plain;
}

enum CaseStatus {
  waiting('等看診'),
  inCare('看診中'),
  atHospital('在外院'),
  released('已放行'),
  closedPaused('已結案，仍暫停');

  const CaseStatus(this.label);
  final String label;

  static CaseStatus parse(String s) => switch (s) {
    'waiting' => waiting,
    'in_care' => inCare,
    'at_hospital' => atHospital,
    'released' => released,
    'closed_paused' => closedPaused,
    _ => throw FormatException('不認得的狀態：$s'),
  };
}

/// none：沒有東西要整理；failed：沒寫成功，看原句。
enum SummaryState { none, pending, ready, failed }

/// 清單的一列。
class CareCase {
  CareCase.fromJson(Json j)
    : id = j['id'] as int,
      dog = j['animal'] == null ? null : EmergencyDog.fromJson(j['animal'] as Json),
      level = CaseLevel.values.byName(j['level'] as String),
      infectious = j['infectious'] as bool,
      status = CaseStatus.parse(j['status'] as String),
      symptoms = (j['symptoms'] as List).cast<String>(),
      line = j['line'] as String,
      lineByAi = j['line_by_ai'] as bool,
      reason = j['reason'] as String,
      summaryState = SummaryState.values.byName(j['summary_state'] as String),
      seeWithin = j['see_within_min'] as int?,
      nextVisit = j['next_visit'] as String?,
      woundPhotos = j['wound_photos'] as int? ?? 0,
      seeBy = (j['see_by'] as String?)?.substring(11, 16),
      overdue = j['overdue'] as bool? ?? false,
      alertedAt = j['alerted_at'] as String?,
      reporters = (j['reporters'] as List).cast<String>(),
      about = switch (j['animal']) {
        {'sex': final String sex, 'age': final int age, 'weight_kg': final num kg, 'cage': final String cage} =>
          '${sex == 'M' ? '公' : '母'}・約 $age 歲・${kg.toStringAsFixed(1).replaceFirst('.0', '')} 公斤・$cage 籠',
        _ => null,
      };

  final int id;

  /// null 是還不知道哪一隻。
  final EmergencyDog? dog;
  final CaseLevel level;
  final bool infectious;
  final CaseStatus status;
  final List<String> symptoms;

  /// AI 整理的一行；還沒整理好時是最近一句原句。
  final String line;
  final bool lineByAi;

  /// 為什麼排在這裡。由程式寫，只看級別、疑似傳染和等待時間。
  final String reason;
  final SummaryState summaryState;

  /// 分級表寫的時間；0 是馬上，null 是排進下次看診。
  final int? seeWithin;

  /// 綠級不倒數，寫「排進星期一看診（1/11）」。
  final String? nextVisit;

  /// 有幾張傷口照片。
  final int woundPhotos;

  /// 最晚幾點要看，「09:15」。
  final String? seeBy;

  /// 還沒開始看，而且已經超過 [seeWithin]。
  final bool overdue;

  /// 志工按過急件的時間，例如「09:00」。
  final String? alertedAt;
  final List<String> reporters;

  /// 性別、年齡、體重、籠位。
  final String? about;

  String get urgency => overdue
      ? '已超時，${seeWithin == 0 ? '應該馬上看' : '應在 $seeWithin 分鐘內看'}'
      : seeWithin == null
      ? [level.plain, if (status == CaseStatus.waiting) ?nextVisit].join('・')
      : '${level.plain}・${seeWithin == 0
            ? '馬上看'
            : seeBy == null || status != CaseStatus.waiting
            ? '$seeWithin 分鐘內看'
            : '最晚 $seeBy 看'}';

  String get title => dog == null ? '還不知道哪一隻' : dog!.name;
}

class CaseList {
  CaseList.fromJson(Json j)
    : open = [for (final c in j['open'] as List) CareCase.fromJson(c as Json)],
      closedPaused = [for (final c in j['closed_paused'] as List) CareCase.fromJson(c as Json)],
      orderedBy = (j['order'] as Json?)?['user_name'] as String?,
      orderReason = (j['order'] as Json?)?['reason'] as String?,
      orderReasons = (j['order_reasons'] as List).cast<String>();

  final List<CareCase> open;
  final List<CareCase> closedPaused;

  /// 獸醫調過順序時才有。
  final String? orderedBy;
  final String? orderReason;
  final List<String> orderReasons;
}

class CaseEntry {
  CaseEntry.fromJson(Json j)
    : date = (j['at'] as String).substring(0, 10),
      time = (j['at'] as String).substring(11, 16),
      userName = j['user_name'] as String?,
      disputed = j['kind'] == 'dispute',
      tells = j['kind'] != 'dispute' && j['kind'] != 'alert',
      text = j['text'] as String;

  final String date;
  final String time;

  /// null 是系統或匯入的紀錄。
  final String? userName;
  final String text;

  /// 志工說 AI 聽錯了。
  final bool disputed;

  /// 有說到狀況；「按下急件」沒有。
  final bool tells;
}

class Cagemate {
  Cagemate.fromJson(Json j) : dog = EmergencyDog.fromJson(j['animal'] as Json), paused = j['paused'] as bool, caseId = j['case_id'] as int?;
  final EmergencyDog dog;
  final bool paused;
  final int? caseId;
}

class CaseDetail extends CareCase {
  CaseDetail.fromJson(super.j)
    : entries = [for (final e in j['entries'] as List) CaseEntry.fromJson(e as Json)],
      summary = [for (final s in j['summary'] as List) (text: (s as Json)['text'] as String, source: s['source'] as int)],
      missing = (j['missing'] as List).cast<String>(),
      askFirst = (j['ask_first'] as List? ?? const []).cast<String>(),
      cagemates = [for (final m in j['cagemates'] as List) Cagemate.fromJson(m as Json)],
      otherCaseIds = (j['other_case_ids'] as List).cast<int>(),
      wounds = [for (final w in j['wounds'] as List? ?? const []) WoundPhoto.fromJson(w as Json)],
      super.fromJson();

  final List<CaseEntry> entries;

  /// source 是根據 entries 的第幾筆。
  final List<({String text, int source})> summary;
  final List<String> missing;

  /// 這種狀況固定要先問的事，不管說過沒有。
  final List<String> askFirst;
  final List<Cagemate> cagemates;

  /// 同一隻狗其他還沒放行的案件。
  final List<int> otherCaseIds;

  /// 傷口照片，新的在前。
  final List<WoundPhoto> wounds;
}

class TriageTable {
  TriageTable.fromJson(Json j)
    : approved = j['approved_by_vet'] as bool,
      levels = [
        for (final l in j['levels'] as List)
          (level: CaseLevel.values.byName((l as Json)['level'] as String), minutes: l['see_within_min'] as int?),
      ],
      symptoms = [
        for (final s in j['symptoms'] as List)
          (
            label: (s as Json)['label'] as String,
            level: CaseLevel.values.byName(s['level'] as String),
            infectious: s['infectious'] as bool,
          ),
      ];

  final bool approved;
  final List<({CaseLevel level, int? minutes})> levels;
  final List<({String label, CaseLevel level, bool infectious})> symptoms;
}
