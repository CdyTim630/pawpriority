import 'schedule_models.dart';

/// 傷在哪裡。名稱和代號要和 mock/wound_form.json 一樣（test/wound_test.dart 會檢查）。
/// 寫在 App 裡，沒有網路時才選得到。
enum WoundPart {
  head('頭臉'),
  ear('耳朵'),
  neck('脖子'),
  back('背'),
  belly('胸腹'),
  front('前腳'),
  hind('後腳'),
  tail('尾巴、屁股');

  const WoundPart(this.label);
  final String label;
}

/// 多大。算大傷口還是小傷口由後端查表，App 不判斷。
enum WoundSize {
  coin('比硬幣小'),
  palm('大約掌心大'),
  larger('比掌心大'),
  unsure('看不清楚多大');

  const WoundSize(this.label);
  final String label;
}

typedef Wound = ({WoundPart part, WoundSize size});

/// 和後端存的那一句相同，補送時用來確認是同一筆。
String woundText(Wound w) => '拍了傷口照片：${w.part.label}，${w.size.label}';

/// 案件裡的一張傷口照片。
class WoundPhoto {
  WoundPhoto.fromJson(Json j)
    : id = j['id'] as int,
      date = (j['at'] as String).substring(0, 10),
      time = (j['at'] as String).substring(11, 16),
      userName = j['user_name'] as String,
      part = j['part'] as String,
      size = j['size'] as String,
      clear = j['clear'] as bool;

  final int id;
  final String date;
  final String time;
  final String userName;
  final String part;
  final String size;
  final bool clear;
}
