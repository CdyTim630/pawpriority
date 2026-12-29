import 'schedule_models.dart';

/// 回報結果裡帶的急件。
class AlertRef {
  AlertRef.fromJson(Json j) : id = j['id'] as int, clientId = j['client_id'] as String, animalId = j['animal_id'] as int?;
  final int id;
  final String clientId;
  final int? animalId;
}

class EmergencyDog {
  EmergencyDog.fromJson(Json j)
    : id = j['id'] as int,
      shelterNo = j['shelter_no'] as String? ?? '', // 少了編號，急件還是要跳出來
      name = j['name'] as String,
      cage = j['cage'] as String;
  final int id;
  final String shelterNo;
  final String name;
  final String cage;
}

class EmergencyAlert {
  EmergencyAlert.fromJson(Json j)
    : id = j['id'] as int,
      clientId = j['client_id'] as String,
      dog = j['animal'] == null ? null : EmergencyDog.fromJson(j['animal'] as Json),
      userNames = (j['user_names'] as List).cast<String>(),
      time = (j['created_at'] as String).substring(11, 16),
      symptoms = (j['symptoms'] as List).cast<String>(),
      quotes = (j['quotes'] as List).cast<String>(),
      ackedBy = j['acked_by_name'] as String?,
      withdrawn = j['withdrawn'] as bool? ?? false,
      seeWithin = j['see_within_min'] as int? ?? 0,
      nextVisit = j['next_visit'] as String?,
      seeBy = (j['see_by'] as String?)?.substring(11, 16),
      caseStatus = j['case_status'] as String? ?? 'waiting';

  final int id;
  final String clientId;

  /// null 是還不確定哪一隻。
  final EmergencyDog? dog;
  final List<String> userNames;

  /// 「09:00」
  final String time;

  /// AI 從回報聽到的狀況；空的是還沒說明。
  final List<String> symptoms;
  final List<String> quotes;

  /// 按了「我來處理」的帶班者；null 是還沒收到。
  final String? ackedBy;

  /// 志工說按錯了。
  final bool withdrawn;
  final String caseStatus;

  /// 分級表寫的時間；0 是馬上。
  final int seeWithin;

  /// 獸醫調成綠級後：「排進星期一看診（1/11）」。
  final String? nextVisit;

  /// 最晚幾點要看，「09:15」。
  final String? seeBy;

  /// 獸醫處理到哪裡；null 是結束了，不用再提醒。
  String? get progress => switch (caseStatus) {
    'waiting' =>
      nextVisit != null
          ? '獸醫已$nextVisit'
          : seeWithin == 0
          ? '已排進獸醫案件，要馬上看'
          : seeBy == null
          ? '已排進獸醫案件，要在 $seeWithin 分鐘內看'
          : '已排進獸醫案件，最晚 $seeBy 看',
    'in_care' => '獸醫看診中',
    'at_hospital' => '在外院',
    _ => null,
  };
}
