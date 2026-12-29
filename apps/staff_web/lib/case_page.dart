import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:paw_core/paw_core.dart';

import 'actions.dart';
import 'case_parts.dart';
import 'section.dart';
import 'stool_parts.dart';

/// 一個案件：摘要、原始紀錄、同籠的狗、看診動作。
class CasePage extends StatelessWidget {
  const CasePage({super.key, required this.api, required this.user, required this.caseId, required this.onOpen, required this.onDog});
  final PawApi api;
  final PawUser user;
  final int caseId;

  /// null 是回清單。
  final ValueChanged<int?> onOpen;
  final ValueChanged<int> onDog;

  /// 照片讀不到時，案件照樣要看得到。
  Future<(CaseDetail, StoolList?)> _load() async {
    final c = await api.careCase(user.id, caseId);
    if (c.dog == null) return (c, null);
    return (c, await api.stoolPhotos(user.id, animalId: c.dog!.id).then<StoolList?>((s) => s, onError: (_) => null));
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
        child: TextButton.icon(
          style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
          onPressed: () => onOpen(null),
          icon: const Icon(CupertinoIcons.chevron_back),
          label: const Text('案件清單', style: TextStyle(fontSize: 16)),
        ),
      ),
      Expanded(
        child: Polled(
          every: const Duration(seconds: 3),
          load: _load,
          builder: (_, got, refresh) =>
              _CaseView(api: api, user: user, c: got.$1, stools: got.$2, refresh: refresh, onOpen: onOpen, onDog: onDog),
        ),
      ),
    ],
  );
}

class _CaseView extends StatefulWidget {
  const _CaseView({
    required this.api,
    required this.user,
    required this.c,
    required this.stools,
    required this.refresh,
    required this.onOpen,
    required this.onDog,
  });
  final PawApi api;
  final PawUser user;
  final CaseDetail c;
  final StoolList? stools;
  final Future<void> Function() refresh;
  final ValueChanged<int?> onOpen;
  final ValueChanged<int> onDog;

  @override
  State<_CaseView> createState() => _CaseViewState();
}

class _CaseViewState extends State<_CaseView> with PageActions {
  CaseDetail get c => widget.c;
  int get _me => widget.user.id;
  String? _called; // 示範模式不真的撥號
  bool get _open => c.status != CaseStatus.released && c.status != CaseStatus.closedPaused;

  @override
  Future<void> reload() => widget.refresh();

  Future<bool> _ask(String title, String body, String yes) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: Text(body, style: const TextStyle(fontSize: 17, height: 1.5)),
          actions: [
            TextButton(
              style: TextButton.styleFrom(minimumSize: const Size(72, 48)),
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('取消', style: TextStyle(fontSize: 16)),
            ),
            FilledButton(onPressed: () => Navigator.of(context).pop(true), child: Text(yes)),
          ],
        ),
      ) ??
      false;

  Future<void> _setStatus(CaseStatus s, String done) => run(() => widget.api.editCase(_me, c.id, status: s), done: done);

  Future<void> _release() async {
    final name = c.dog!.name;
    final mates = [
      for (final m in c.cagemates)
        if (m.paused) m.dog.name,
    ];
    final ok = await _ask(
      '$name可以放風了嗎？',
      [
        if (c.otherCaseIds.isEmpty) '會解除暫停，下次重排就能排進去。' else '$name還有其他案件沒放行，全部放行後才能出門。',
        if (mates.isNotEmpty) '同籠的${mates.join('、')}要另外放行。',
      ].join('\n'),
      '可以放風',
    );
    if (ok) await run(() => widget.api.releaseCase(_me, c.id), done: c.otherCaseIds.isEmpty ? '$name可以放風了' : '這筆放行了，$name還有其他案件');
  }

  Future<void> _close() async {
    final ok = c.dog == null
        ? await _ask('結案？', '這個案件沒有選狗，結案後會從清單移除。', '結案')
        : await _ask('結案，但繼續暫停？', '${c.dog!.name}還是不能出門。之後可以從清單下方再放行。', '結案');
    if (ok) await _setStatus(CaseStatus.closedPaused, '已結案');
  }

  Future<void> _setLevel(CaseLevel level) async {
    final urgent = level.index <= CaseLevel.orange.index && c.level.index > CaseLevel.orange.index;
    if (await _ask('從${c.level.label}級改成${level.label}級？', urgent ? '會重新排位，並通知帶班者。' : '會重新排位。', '改成${level.label}級')) {
      await run(() => widget.api.editCase(_me, c.id, level: level), done: '已改成${level.label}級');
    }
  }

  Future<void> _pickDog() async {
    final List<Animal> dogs;
    try {
      dogs = (await widget.api.bootstrap(_me)).animals;
    } on ApiException catch (e) {
      return run(() async => throw e);
    }
    if (!mounted) return;
    final id = await pickDog(context, dogs, '是哪一隻？選了會先暫停出門');
    if (id == null) return;
    int? now;
    await run(() async => now = (await widget.api.editCase(_me, c.id, animalId: id)).id, done: '已選好');
    if (now != null && now != c.id) widget.onOpen(now); // 併進這隻狗原本的案件
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (_, box) => ListView(
      padding: EdgeInsets.symmetric(horizontal: box.maxWidth >= 720 ? 28 : 16, vertical: 8),
      children: [
        _head(),
        const SizedBox(height: 16),
        TwoColumns(
          leftFlex: 3,
          rightFlex: 2,
          left: Column(
            spacing: 16,
            children: [
              if (c.askFirst.isNotEmpty)
                Section(
                  title: '先問清楚',
                  hint: '這種狀況固定要問的，不是 AI 列的。可以問${c.reporters.isEmpty ? '志工' : c.reporters.first}',
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [for (final q in c.askFirst) PawChip(q, color: PawColors.lemon, textColor: PawColors.ink)],
                  ),
                ),
              if (c.wounds.isNotEmpty) _wounds(),
              if (widget.stools case final s? when s.photos.isNotEmpty) _stools(s),
              _Summary(c, onRetry: busy ? null : () => run(() => widget.api.retrySummary(_me, c.id))),
              _Log(c),
            ],
          ),
          right: Column(spacing: 16, children: [if (_open) _levels(), if (c.cagemates.isNotEmpty) _mates()]),
        ),
        const SizedBox(height: 24),
        const VetDisclaimer(),
        const SizedBox(height: 20),
      ],
    ),
  );

  Widget _head() => Container(
    padding: const EdgeInsets.all(20),
    decoration: cardDecoration,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (c.dog case final dog?) ...[DogTile(dog.id, size: 72), const SizedBox(width: 16)],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: 6,
                children: [
                  Wrap(
                    spacing: 10,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(c.title, style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800)),
                      LevelBadge(c.level, size: 34),
                    ],
                  ),
                  if (c.dog case final dog?) ShelterTag(dog.shelterNo, size: 15),
                  if (c.about case final about?)
                    Text(
                      '$about${c.reporters.isEmpty ? '' : '・${c.reporters.join('、')}回報'}',
                      style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
                    ),
                  CaseChips(c),
                  Text(c.reason, style: const TextStyle(fontSize: 15, color: PawColors.muted)),
                ],
              ),
            ),
          ],
        ),
        if (c.otherCaseIds.isNotEmpty) ...[
          const SizedBox(height: 14),
          NoticeBar(
            icon: CupertinoIcons.doc_on_doc,
            text: '${c.dog!.name}還有其他案件沒放行。',
            action: TextButton(
              style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: () => widget.onOpen(c.otherCaseIds.first),
              child: const Text('去看', style: TextStyle(fontSize: 16)),
            ),
          ),
        ],
        const SizedBox(height: 18),
        if (_open && c.dog != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Text('看完後，由你決定能不能恢復出門；在那之前，${c.dog!.name}不會排進班表。', style: const TextStyle(fontSize: 16)),
          ),
        Wrap(spacing: 12, runSpacing: 12, children: _actions()),
        if (_called case final who?)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text('示範：會撥給$who', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
          ),
      ],
    ),
  );

  List<Widget> _actions() {
    VoidCallback? when(VoidCallback f) => busy ? null : f;
    final style = OutlinedButton.styleFrom(
      minimumSize: const Size(64, 56),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(16))),
      textStyle: const TextStyle(fontSize: 17),
    );
    final hospital = OutlinedButton(
      style: style,
      onPressed: when(() => _setStatus(CaseStatus.atHospital, '已記錄送外院')),
      child: const Text('改送外院'),
    );
    final release = FilledButton.icon(
      onPressed: when(_release),
      icon: const Icon(CupertinoIcons.arrow_right_circle_fill),
      label: const Text('可以放風'),
    );
    return [
      if (c.dog == null && _open) FilledButton(onPressed: when(_pickDog), child: const Text('選是哪一隻狗')),
      ...switch (c.status) {
        CaseStatus.waiting => [
          FilledButton(onPressed: when(() => _setStatus(CaseStatus.inCare, '開始看診')), child: const Text('開始看診')),
          hospital,
        ],
        CaseStatus.inCare => [
          if (c.dog != null) release,
          OutlinedButton(style: style, onPressed: when(_close), child: Text(c.dog == null ? '結案' : '結案但繼續暫停')),
          hospital,
        ],
        CaseStatus.atHospital => [
          FilledButton(onPressed: when(() => _setStatus(CaseStatus.inCare, '開始看診')), child: const Text('回來了，開始看診')),
        ],
        CaseStatus.closedPaused => [if (c.dog != null) release],
        CaseStatus.released => const <Widget>[],
      },
      if (_open && c.reporters.isNotEmpty)
        TextButton.icon(
          style: TextButton.styleFrom(minimumSize: const Size(64, 56)),
          onPressed: () => setState(() => _called = c.reporters.last),
          icon: const Icon(CupertinoIcons.phone_fill, size: 20),
          label: Text('打給${c.reporters.last}', style: const TextStyle(fontSize: 17)),
        ),
      if (c.dog case final dog?)
        TextButton(
          style: TextButton.styleFrom(minimumSize: const Size(64, 56)),
          onPressed: () => widget.onDog(dog.id),
          child: const Text('看身分卡', style: TextStyle(fontSize: 17)),
        ),
    ];
  }

  Widget _wounds() => Section(
    title: '傷口照片',
    hint: '新的在前。部位和大小是志工選的，AI 沒有看照片。點一下可以放大',
    child: ShowMore(
      total: c.wounds.length,
      first: 2,
      unit: '張',
      builder: (count) => StoolGrid(
        count: count,
        card: (i) => _WoundCard(c.wounds[i], api: widget.api, user: widget.user),
      ),
    ),
  );

  Widget _stools(StoolList list) => Section(
    title: '便便照片',
    hint: 'AI 會判錯，請看照片。點一下可以放大、改分數',
    child: ShowMore(
      total: list.photos.length,
      first: 2,
      unit: '張',
      builder: (count) => StoolGrid(
        count: count,
        card: (i) => StoolCard(
          list.photos[i],
          api: widget.api,
          user: widget.user,
          showDog: false,
          onTap: () =>
              openStool(context, api: widget.api, user: widget.user, photo: list.photos[i], scores: list.scores, reload: widget.refresh),
        ),
      ),
    ),
  );

  Widget _levels() => Section(
    title: '改級別',
    hint: '志工的回報只會讓級別變急，調低要由你決定。分級表是草案，還沒有獸醫審核過',
    child: Column(
      children: [
        for (final l in CaseLevel.values)
          Semantics(
            selected: l == c.level,
            button: true,
            child: InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: busy || l == c.level ? null : () => _setLevel(l),
              child: Container(
                constraints: const BoxConstraints(minHeight: 48),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: BoxDecoration(color: l == c.level ? PawColors.tint : null, borderRadius: BorderRadius.circular(10)),
                child: Row(
                  spacing: 10,
                  children: [
                    Container(
                      width: 12,
                      height: 12,
                      decoration: BoxDecoration(
                        color: LevelBadge.colors(l).$1,
                        shape: BoxShape.circle,
                        border: Border.all(color: const Color(0x66000000)),
                      ),
                    ),
                    Expanded(child: Text('${l.label}・${l.plain}', style: const TextStyle(fontSize: 16))),
                    if (l == c.level) const Icon(CupertinoIcons.checkmark, size: 18, color: PawColors.primary),
                  ],
                ),
              ),
            ),
          ),
      ],
    ),
  );

  Widget _mates() => Section(
    title: '同籠的狗',
    child: Column(
      spacing: 10,
      children: [
        for (final m in c.cagemates)
          Row(
            children: [
              DogTile(m.dog.id),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(m.dog.name, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                    ShelterTag(m.dog.shelterNo),
                    Text(
                      m.paused
                          ? '暫停出門，要另外放行'
                          : c.symptoms.any((s) => s.contains('誤食'))
                          ? '沒有暫停；可能也吃到，請一起看'
                          : '沒有暫停，照班表出門',
                      style: const TextStyle(fontSize: 15, color: PawColors.muted),
                    ),
                  ],
                ),
              ),
              if (m.caseId case final id?)
                TextButton(
                  style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                  onPressed: () => widget.onOpen(id),
                  child: const Text('看案件', style: TextStyle(fontSize: 16)),
                ),
            ],
          ),
      ],
    ),
  );
}

class _Summary extends StatelessWidget {
  const _Summary(this.c, {required this.onRetry});
  final CaseDetail c;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final said = c.entries.where((e) => e.tells).length;
    if (said >= 2) return _full();
    // 只有一筆時摘要和原句一樣，只留「還沒提到」
    return c.missing.isEmpty
        ? const SizedBox.shrink()
        : Section(title: '紀錄裡還沒提到', hint: '可以問${c.reporters.isEmpty ? '志工' : c.reporters.first}', child: _missing());
  }

  Widget _missing() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: 6,
    children: [
      for (final m in c.missing)
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 8,
          children: [
            const Text('•', style: TextStyle(fontSize: 16, color: PawColors.muted)),
            Expanded(child: Text(m, style: const TextStyle(fontSize: 16))),
          ],
        ),
    ],
  );

  Widget _full() => switch (c.summaryState) {
    SummaryState.none => const SizedBox.shrink(),
    SummaryState.pending => const Section(
      title: 'AI 摘要',
      child: Text('整理中，可以先看下面的原句。', style: TextStyle(fontSize: 17)),
    ),
    SummaryState.failed => Section(
      title: 'AI 摘要',
      child: Row(
        children: [
          const Expanded(child: Text('這次沒有整理成功，請看下面的原句。', style: TextStyle(fontSize: 17))),
          TextButton(
            style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
            onPressed: onRetry,
            child: const Text('再試一次', style: TextStyle(fontSize: 16)),
          ),
        ],
      ),
    ),
    SummaryState.ready => Section(
      title: 'AI 摘要',
      hint: '只整理志工說過的話，號碼是根據哪一筆紀錄',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final s in c.summary)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(s.text, style: const TextStyle(fontSize: 19, height: 1.4, fontWeight: FontWeight.w700)),
                  ),
                  const SizedBox(width: 10),
                  _Number(s.source + 1),
                ],
              ),
            ),
          if (c.missing.isNotEmpty) ...[
            const SizedBox(height: 6),
            const Text('紀錄裡還沒提到', style: TextStyle(fontSize: 15, color: PawColors.muted)),
            const SizedBox(height: 8),
            _missing(),
          ],
        ],
      ),
    ),
  };
}

class _WoundCard extends StatelessWidget {
  const _WoundCard(this.w, {required this.api, required this.user});
  final WoundPhoto w;
  final PawApi api;
  final PawUser user;

  String get _title => '${w.part}・${w.size}';
  String get _by => '${plainDate(w.date)} ${w.time}・${w.userName}拍的';

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: webRadius,
      side: BorderSide(color: hairline),
    ),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: () => _open(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          StoolImage(key: ValueKey(w.id), api: api, user: user, id: w.id, wound: true, height: 170),
          Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 6,
              children: [
                Text(_title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                Text(_by, style: const TextStyle(fontSize: 15, color: PawColors.muted)),
                if (!w.clear) const PawChip('有點模糊', color: PawColors.lemon, textColor: PawColors.ink),
              ],
            ),
          ),
        ],
      ),
    ),
  );

  Future<void> _open(BuildContext context) => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(_title),
      content: SizedBox(
        width: 720,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 14,
            children: [
              ClipRRect(
                borderRadius: webRadius,
                child: StoolImage(api: api, user: user, id: w.id, wound: true, height: 460, fit: BoxFit.contain),
              ),
              Text(_by, style: const TextStyle(fontSize: 16, color: PawColors.muted)),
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
    ),
  );
}

class _Number extends StatelessWidget {
  const _Number(this.n);
  final int n;

  @override
  Widget build(BuildContext context) => Semantics(
    label: '第 $n 筆紀錄',
    excludeSemantics: true,
    child: Container(
      constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
      alignment: Alignment.center,
      decoration: const BoxDecoration(color: PawColors.tint, shape: BoxShape.circle),
      child: Text(
        '$n',
        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: PawColors.primary),
      ),
    ),
  );
}

class _Log extends StatelessWidget {
  const _Log(this.c);
  final CaseDetail c;

  @override
  Widget build(BuildContext context) => Section(
    title: '原始紀錄',
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 14,
      children: [
        for (final (i, e) in c.entries.indexed)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _Number(i + 1),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${plainDate(e.date)} ${e.time}・${e.userName ?? '系統紀錄'}',
                      style: const TextStyle(fontSize: 14, color: PawColors.muted),
                    ),
                    Text(
                      e.text,
                      style: TextStyle(
                        fontSize: 17,
                        height: 1.4,
                        fontWeight: e.disputed ? FontWeight.w800 : FontWeight.w400,
                        backgroundColor: e.disputed ? PawColors.lemon : null,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
      ],
    ),
  );
}
