import 'package:flutter/foundation.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:paw_core/paw_core.dart';

import 'section.dart';

/// 志工怎麼說、AI 或獸醫給幾分。顏色一定配文字；紅色只給當成拉稀的。
class StoolChips extends StatelessWidget {
  const StoolChips(this.p, {super.key});
  final StoolPhoto p;

  @override
  Widget build(BuildContext context) {
    final score = switch (p) {
      StoolPhoto(:final vetScore?) => '獸醫判 ${scoreText(vetScore)} 分',
      StoolPhoto(:final aiScore?) => 'AI 判 ${scoreText(aiScore)} 分',
      StoolPhoto(state: StoolState.pending) => 'AI 判分中',
      StoolPhoto(state: StoolState.unclear) => '太模糊，AI 沒判分',
      _ => 'AI 沒判分',
    };
    final (color, ink) = switch (p.action) {
      StoolAction.diarrhea => (PawColors.dangerTint, PawColors.danger),
      StoolAction.look => (PawColors.lemon, PawColors.ink),
      StoolAction.record => (PawColors.mint, PawColors.ink),
      null => (PawColors.canvas, PawColors.ink),
    };
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        PawChip(score, color: color, textColor: ink),
        PawChip('志工說${p.loose.said}', color: PawColors.canvas, textColor: PawColors.ink),
        if (p.disagree) const PawChip('說法不同，請看照片', color: PawColors.lemon, textColor: PawColors.ink),
      ],
    );
  }
}

/// 後端的照片要帶身分才讀得到，所以自己抓。
class StoolImage extends StatefulWidget {
  const StoolImage({
    super.key,
    required this.api,
    required this.user,
    required this.id,
    this.wound = false,
    this.height,
    this.fit = BoxFit.cover,
  });
  final PawApi api;
  final PawUser user;
  final int id;

  /// 傷口照片，不是便便。
  final bool wound;
  final double? height;
  final BoxFit fit;

  @override
  State<StoolImage> createState() => _StoolImageState();
}

class _StoolImageState extends State<StoolImage> {
  late Future<Uint8List> _bytes = _load();

  Future<Uint8List> _load() => (widget.wound ? widget.api.woundImage : widget.api.stoolImage)(widget.user.id, widget.id);

  @override
  void didUpdateWidget(StoolImage old) {
    super.didUpdateWidget(old);
    if (old.id != widget.id) _bytes = _load();
  }

  @override
  Widget build(BuildContext context) => Container(
    height: widget.height,
    width: double.infinity,
    color: PawColors.canvas,
    child: FutureBuilder(
      future: _bytes,
      builder: (_, got) => switch (got) {
        AsyncSnapshot(:final data?) => Image.memory(
          data,
          fit: widget.fit,
          gaplessPlayback: true,
          semanticLabel: widget.wound ? '傷口照片' : '便便照片',
        ),
        AsyncSnapshot(hasError: true) => Center(
          child: TextButton(
            style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
            onPressed: () => setState(() => _bytes = _load()),
            child: const Text('照片讀不到，再試一次', style: TextStyle(fontSize: 16)),
          ),
        ),
        _ => const Center(child: CircularProgressIndicator()),
      },
    ),
  );
}

/// 一張照片：點了放大、可以改分數。
class StoolCard extends StatelessWidget {
  const StoolCard(this.p, {super.key, required this.api, required this.user, required this.onTap, this.showDog = true});
  final StoolPhoto p;
  final PawApi api;
  final PawUser user;
  final VoidCallback onTap;
  final bool showDog;

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: webRadius,
      side: BorderSide(color: Color(0xFFDDE6EF)),
    ),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          StoolImage(key: ValueKey(p.id), api: api, user: user, id: p.id, height: 170),
          Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 8,
              children: [
                if (showDog)
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('${p.dog.name}・${p.male ? '公' : '母'}', style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
                      ShelterTag(p.dog.shelterNo),
                    ],
                  ),
                Text('${plainDate(p.date)} ${p.time}・${p.userName}拍的', style: const TextStyle(fontSize: 15, color: PawColors.muted)),
                StoolChips(p),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

/// 一排排卡片，寬度夠就多放幾張。
class StoolGrid extends StatelessWidget {
  const StoolGrid({super.key, required this.count, required this.card});
  final int count;
  final Widget Function(int i) card;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (_, box) {
      final n = (box.maxWidth / 270).floor().clamp(1, 5);
      final width = (box.maxWidth - 14 * (n - 1)) / n;
      return Wrap(
        spacing: 14,
        runSpacing: 14,
        children: [for (var i = 0; i < count; i++) SizedBox(width: width, child: card(i))],
      );
    },
  );
}

/// 放大看，改分數。關掉時回傳有沒有改過。
Future<void> openStool(
  BuildContext context, {
  required PawApi api,
  required PawUser user,
  required StoolPhoto photo,
  required List<StoolScore> scores,
  required Future<void> Function() reload,
}) => showDialog<void>(
  context: context,
  builder: (_) => _StoolDialog(api: api, user: user, photo: photo, scores: scores, reload: reload),
);

class _StoolDialog extends StatefulWidget {
  const _StoolDialog({required this.api, required this.user, required this.photo, required this.scores, required this.reload});
  final PawApi api;
  final PawUser user;
  final StoolPhoto photo;
  final List<StoolScore> scores;
  final Future<void> Function() reload;

  @override
  State<_StoolDialog> createState() => _StoolDialogState();
}

class _StoolDialogState extends State<_StoolDialog> {
  late StoolPhoto _p = widget.photo;
  bool _busy = false;
  String? _message;

  Future<void> _set(StoolScore s) async {
    final before = _p;
    setState(() => _busy = true);
    String message;
    try {
      _p = await widget.api.scoreStool(widget.user.id, _p.id, s.score);
      message = _p.paused && !before.paused
          ? '已改成 ${scoreText(s.score)} 分，${_p.dog.name}先暫停出門'
          : _p.paused && s.action != StoolAction.diarrhea
          ? '已改成 ${scoreText(s.score)} 分。${_p.dog.name}還在暫停，要到案件按「可以放風」'
          : '已改成 ${scoreText(s.score)} 分';
      await widget.reload();
    } on ApiException catch (e) {
      message = e.message;
    }
    if (mounted) {
      setState(() {
        _busy = false;
        _message = message;
      });
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('${_p.dog.name}・${plainDate(_p.date)} ${_p.time}'),
    content: SizedBox(
      width: 560,
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: webRadius,
              child: StoolImage(api: widget.api, user: widget.user, id: _p.id, height: 300, fit: BoxFit.contain),
            ),
            const SizedBox(height: 14),
            StoolChips(_p),
            if (_message != null) ...[const SizedBox(height: 14), NoticeBar(icon: CupertinoIcons.info_circle, text: _message!)],
            const SizedBox(height: 18),
            const Text('你判幾分？', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
            const SizedBox(height: 2),
            const Text('數字愈大愈稀。改低不會解除暫停', style: TextStyle(fontSize: 15, color: PawColors.muted)),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final s in widget.scores)
                  Tooltip(
                    message: '${s.label}・${s.action.label}',
                    child: ChoiceChip(
                      label: Text('${scoreText(s.score)}　${s.label}', style: const TextStyle(fontSize: 16)),
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
                      selected: _p.vetScore == s.score,
                      onSelected: _busy ? null : (_) => _set(s),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            const VetDisclaimer(),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        style: TextButton.styleFrom(minimumSize: const Size(72, 48)),
        onPressed: () => Navigator.of(context).pop(),
        child: const Text('關閉', style: TextStyle(fontSize: 16)),
      ),
    ],
  );
}
