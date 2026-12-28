import 'emergency_models.dart';
import 'schedule_models.dart';

/// 志工回答「是不是稀的？」。處理先看這個，不等 AI。
enum Loose {
  yes('是稀的'),
  no('不是稀的'),
  unsure('看不出來是不是稀的');

  const Loose(this.said);
  final String said;

  /// 和後端存的那一句相同，補送時用來確認是同一筆。
  String get reportText => '拍了便便照片：$said';
}

/// 分數對應的處理，由後端的表決定。
enum StoolAction {
  record('正常範圍'),
  look('要看一眼'),
  diarrhea('當成拉稀');

  const StoolAction(this.label);
  final String label;
}

enum StoolState { pending, scored, unclear, failed }

class StoolPhoto {
  StoolPhoto.fromJson(Json j)
    : id = j['id'] as int,
      date = (j['at'] as String).substring(0, 10),
      time = (j['at'] as String).substring(11, 16),
      dog = EmergencyDog.fromJson(j['animal'] as Json),
      male = (j['animal'] as Json)['sex'] == 'M',
      userName = j['user_name'] as String,
      loose = Loose.values.byName(j['loose'] as String),
      state = StoolState.values.byName(j['state'] as String),
      aiScore = (j['ai_score'] as num?)?.toDouble(),
      vetScore = (j['vet_score'] as num?)?.toDouble(),
      vetName = j['vet_name'] as String?,
      action = j['action'] == null ? null : StoolAction.values.byName(j['action'] as String),
      paused = j['paused'] as bool,
      caseId = j['case_id'] as int?;

  final int id;
  final String date;
  final String time;
  final EmergencyDog dog;
  final bool male;
  final String userName;
  final Loose loose;
  final StoolState state;
  final double? aiScore;
  final double? vetScore;
  final String? vetName;

  /// 依獸醫的分數；獸醫還沒看就依 AI 的。null 是沒有分數。
  final StoolAction? action;
  final bool paused;

  /// 這隻狗還沒結束的案件。
  final int? caseId;

  bool get byVet => vetScore != null;

  /// 獸醫還沒看之前，志工和 AI 有一個說是稀的就算。
  bool get treatedAsLoose => action == StoolAction.diarrhea || (!byVet && loose != Loose.no);

  /// AI 和志工說法不同，請獸醫優先看。
  bool get disagree =>
      !byVet &&
      switch (loose) {
        Loose.yes => action != null && action != StoolAction.diarrhea,
        Loose.no => action == StoolAction.diarrhea,
        Loose.unsure => false,
      };
}

typedef StoolScore = ({double score, String label, StoolAction action});

class StoolList {
  StoolList.fromJson(Json j)
    : today = (j['now'] as String).substring(0, 10),
      photos = [for (final p in j['photos'] as List) StoolPhoto.fromJson(p as Json)],
      scores = [
        for (final s in j['scores'] as List)
          (
            score: ((s as Json)['score'] as num).toDouble(),
            label: s['label'] as String,
            action: StoolAction.values.byName(s['action'] as String),
          ),
      ],
      approved = j['approved_by_vet'] as bool;

  final String today;
  final List<StoolPhoto> photos;
  final List<StoolScore> scores;
  final bool approved;
}

/// 2.5、3，不寫 3.0。
String scoreText(double s) => s.toStringAsFixed(1).replaceFirst('.0', '');
