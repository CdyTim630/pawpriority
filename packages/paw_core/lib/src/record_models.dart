import 'models.dart';
import 'places.dart';
import 'schedule_models.dart';

/// 放風單上的一個選項。
class RecordOption {
  RecordOption.fromJson(Json j)
    : code = j['code'] as String,
      label = j['label'] as String,
      usual = j['usual'] as bool,
      withDog = j['with_dog'] as bool,
      health = j['symptom'] != null;

  final String code;
  final String label;

  /// 平常的樣子。
  final bool usual;

  /// 要再選是跟哪一隻。
  final bool withDog;

  /// 選了會先暫停出門，等獸醫看。
  final bool health;
}

/// 標出來的原因：傷病，或和上次不一樣。
enum RecordMark { health, changed }

/// 一格填了什麼。codes 是空的就是沒說到。
class RecordCell {
  const RecordCell(this.codes, [this.withId]);
  final List<String> codes;
  final int? withId;

  bool same(RecordCell o) => withId == o.withId && codes.length == o.codes.length && codes.every(o.codes.contains);
}

class RecordField {
  RecordField.fromJson(Json j)
    : code = j['code'] as String,
      label = j['label'] as String,
      multi = j['multi'] as bool,
      options = [for (final o in j['options'] as List) RecordOption.fromJson(o as Json)],
      cell = RecordCell((j['codes'] as List).cast<String>(), j['with_id'] as int?),
      quotes = (j['quotes'] as List).cast<String>(),
      last = (j['last'] as Json?)?['text'] as String?,
      mark = j['mark'] == null ? null : RecordMark.values.byName(j['mark'] as String);

  final String code;
  final String label;
  final bool multi;
  final List<RecordOption> options;
  final RecordCell cell;

  /// AI 是根據哪幾句填的。
  final List<String> quotes;

  /// 上一次寫的。
  final String? last;
  final RecordMark? mark;
}

/// 一隻狗走完一次的放風單。AI 先填，志工送出才算數。
class WalkRecord {
  WalkRecord.fromJson(Json j)
    : now = j['now'] as String,
      animal = Animal.fromJson(j['animal'] as Json),
      coat = j['coat'] as String,
      time = RoundTime.fromJson(j['round'] as Json),
      outAt = _clock(j['out_at'])!,
      backAt = _clock(j['back_at']),
      care = (j['care'] as List).cast<String>(),
      paused = j['paused'] as String?,
      state = SheetState.values.byName(j['state'] as String),
      aiFailed = j['ai_failed'] as bool,
      first = j['first'] as bool,
      said = (j['said'] as List).cast<String>(),
      fields = [for (final f in j['fields'] as List) RecordField.fromJson(f as Json)],
      note = j['note'] as String,
      confirmedAt = _clock(j['confirmed_at']);

  final String now;
  final Animal animal;
  final String coat;
  final RoundTime time;
  final String outAt;

  /// null 是還在外面。
  final String? backAt;

  /// 個性與注意事項。
  final List<String> care;
  final String? paused;
  final SheetState state;
  final bool aiFailed;

  /// 這隻狗的第一張，沒有上次可以比。
  final bool first;
  final List<String> said;
  final List<RecordField> fields;
  final String note;
  final String? confirmedAt;

  /// 台灣時間的「09:35」。
  static String? _clock(Object? iso) {
    if (iso == null) return null;
    final t = taipei(DateTime.parse(iso as String));
    return clockOf(t.hour * 60 + t.minute);
  }
}
