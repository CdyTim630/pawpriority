import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:paw_core/paw_core.dart';

import 'section.dart';
import 'stool_parts.dart';

enum _When {
  today('今天', 1),
  week('近 7 天', 7),
  all('全部', null);

  const _When(this.label, this.days);
  final String label;
  final int? days;
}

enum _Sex {
  all('全部'),
  male('公'),
  female('母');

  const _Sex(this.label);
  final String label;
}

enum _Show {
  all('全部'),
  loose('稀的'),
  look('要看一眼'),
  normal('正常範圍'),
  none('沒有分數');

  const _Show(this.label);
  final String label;

  bool has(StoolPhoto p) => switch (this) {
    all => true,
    loose => p.treatedAsLoose,
    look => p.action == StoolAction.look || p.disagree,
    normal => p.action == StoolAction.record && !p.treatedAsLoose,
    none => p.action == null,
  };
}

/// 便便紀錄：志工拍的照片，新的在前面。誰先看還是照案件清單。
class StoolPage extends StatefulWidget {
  const StoolPage({super.key, required this.api, required this.user, required this.onCase});
  final PawApi api;
  final PawUser user;
  final ValueChanged<int> onCase;

  @override
  State<StoolPage> createState() => _StoolPageState();
}

class _StoolPageState extends State<StoolPage> {
  _When _when = _When.week;
  _Sex _sex = _Sex.all;
  _Show _show = _Show.all;
  String _query = '';

  bool _match(StoolPhoto p, String today) {
    final days = DateTime.parse(today).difference(DateTime.parse(p.date)).inDays;
    return (_when.days == null || days < _when.days!) &&
        (_sex == _Sex.all || p.male == (_sex == _Sex.male)) &&
        _show.has(p) &&
        (_query.trim().isEmpty ||
            [p.dog.name, p.dog.cage, p.dog.shelterNo].any((s) => s.toUpperCase().contains(_query.trim().toUpperCase())));
  }

  @override
  Widget build(BuildContext context) => Polled(
    every: const Duration(seconds: 5),
    load: () => widget.api.stoolPhotos(widget.user.id),
    builder: (context, list, refresh) {
      final shown = [
        for (final p in list.photos)
          if (_match(p, list.today)) p,
      ];
      return LayoutBuilder(
        builder: (_, box) => ListView(
          padding: pagePadding(box.maxWidth),
          children: [
            Wrap(
              spacing: 12,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                const Text('便便紀錄', style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800)),
                if (!list.approved) const DraftTag('幾分算拉稀是草案，未經獸醫核定'),
              ],
            ),
            const SizedBox(height: 4),
            const Text('AI 會判錯，請看照片。誰先看，照案件清單', style: TextStyle(fontSize: 16, color: PawColors.muted)),
            const SizedBox(height: 16),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: DogSearch(onChanged: (q) => setState(() => _query = q)),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 20,
              runSpacing: 10,
              children: [
                _filter('時間', _When.values, _when, (v) => v.label, (v) => _when = v),
                _filter('性別', _Sex.values, _sex, (v) => v.label, (v) => _sex = v),
                _filter('分數', _Show.values, _show, (v) => v.label, (v) => _show = v),
              ],
            ),
            const SizedBox(height: 18),
            if (shown.isEmpty)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 48),
                decoration: cardDecoration,
                child: Column(
                  spacing: 12,
                  children: [
                    const Icon(CupertinoIcons.camera, size: 44, color: PawColors.muted),
                    Text(
                      list.photos.isEmpty ? '還沒有照片。志工在 App 按「拍便便」就會出現在這裡' : '沒有符合的照片，換個條件試試',
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 17, color: PawColors.muted),
                    ),
                  ],
                ),
              )
            else ...[
              Text('${shown.length} 張', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
              const SizedBox(height: 10),
              ShowMore(
                total: shown.length,
                unit: '張',
                builder: (count) => StoolGrid(
                  count: count,
                  card: (i) => Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      StoolCard(
                        shown[i],
                        api: widget.api,
                        user: widget.user,
                        onTap: () =>
                            openStool(context, api: widget.api, user: widget.user, photo: shown[i], scores: list.scores, reload: refresh),
                      ),
                      if (shown[i].caseId case final id?)
                        TextButton(
                          style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                          onPressed: () => widget.onCase(id),
                          child: Text('看${shown[i].dog.name}的案件', style: const TextStyle(fontSize: 16)),
                        ),
                    ],
                  ),
                ),
              ),
            ],
            const SizedBox(height: 24),
            const VetDisclaimer(),
          ],
        ),
      );
    },
  );

  Widget _filter<T extends Object>(String title, List<T> values, T now, String Function(T) label, void Function(T) set) => Row(
    mainAxisSize: MainAxisSize.min,
    spacing: 8,
    children: [
      Text(title, style: const TextStyle(fontSize: 15, color: PawColors.muted)),
      Flexible(
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Segmented<T>(
            value: now,
            options: {for (final v in values) v: (null, label(v))},
            onChanged: (v) => setState(() => set(v)),
          ),
        ),
      ),
    ],
  );
}
