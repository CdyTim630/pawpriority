import 'package:flutter/foundation.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:paw_core/paw_core.dart';

import 'actions.dart';
import 'case_page.dart';
import 'case_parts.dart';
import 'section.dart';

/// 獸醫一打開就知道先看誰。
class CasesPage extends StatelessWidget {
  const CasesPage({super.key, required this.api, required this.user, required this.open, required this.onDog});
  final PawApi api;
  final PawUser user;

  /// 目前打開的案件；null 是清單。
  final ValueNotifier<int?> open;
  final ValueChanged<int> onDog;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: open,
    builder: (_, id, _) => id == null
        ? Polled(
            every: const Duration(seconds: 3),
            load: () => api.cases(user.id),
            builder: (_, list, refresh) => _CaseList(api: api, user: user, list: list, refresh: refresh, onOpen: (id) => open.value = id),
          )
        : CasePage(key: ValueKey(id), api: api, user: user, caseId: id, onOpen: (id) => open.value = id, onDog: onDog),
  );
}

class _CaseList extends StatefulWidget {
  const _CaseList({required this.api, required this.user, required this.list, required this.refresh, required this.onOpen});
  final PawApi api;
  final PawUser user;
  final CaseList list;
  final Future<void> Function() refresh;
  final ValueChanged<int> onOpen;

  @override
  State<_CaseList> createState() => _CaseListState();
}

class _CaseListState extends State<_CaseList> with PageActions {
  /// 正在調整的順序；null 是沒有在調整。
  List<int>? _draft;
  String? _reason;

  @override
  Future<void> reload() => widget.refresh();

  List<int> get _ids => [for (final c in widget.list.open) c.id];

  /// 調整到一半時，有新案件進來或有案件結束。
  bool get _changed => _draft != null && !setEquals(_draft!.toSet(), _ids.toSet());

  void _move(int from, int to) => setState(() => _draft!.insert(to, _draft!.removeAt(from)));

  void _stop() => setState(() => _draft = _reason = null);

  Future<void> _save() async {
    final ids = _draft!, reason = _reason!;
    await run(() async {
      await widget.api.orderCases(widget.user.id, ids, reason);
      _draft = _reason = null;
    }, done: '順序改好了');
  }

  @override
  Widget build(BuildContext context) {
    final list = widget.list, draft = _draft;
    final late = list.open.where((c) => c.overdue).length;
    return LayoutBuilder(
      builder: (_, box) => ListView(
        key: const PageStorageKey('cases'),
        padding: EdgeInsets.all(box.maxWidth >= 720 ? 28 : 16),
        children: [
          Wrap(
            spacing: 16,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            children: [
              Wrap(
                spacing: 14,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text('案件 ${list.open.length}', style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w800)),
                  if (late > 0) PawChip('$late 件已超時', color: PawColors.danger, textColor: Colors.white, icon: CupertinoIcons.alarm_fill),
                ],
              ),
              if (draft == null && list.open.length > 1)
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(minimumSize: const Size(64, 48)),
                  onPressed: busy ? null : () => setState(() => _draft = _ids),
                  icon: const Icon(CupertinoIcons.arrow_up_arrow_down),
                  label: const Text('調整順序', style: TextStyle(fontSize: 16)),
                ),
            ],
          ),
          const SizedBox(height: 4),
          const Text(
            '先看最急的；同級時，疑似傳染的在前，再看誰等最久。\n級別照「分級表」查，不是 AI 判的。分級表是草案，還沒有獸醫審核過。',
            style: TextStyle(fontSize: 16, height: 1.5, color: PawColors.muted),
          ),
          const SizedBox(height: 16),
          if (draft != null)
            ..._editing(draft)
          else ...[
            if (list.orderedBy case final who?)
              Padding(
                padding: const EdgeInsets.only(bottom: 14),
                child: NoticeBar(
                  icon: CupertinoIcons.arrow_up_arrow_down,
                  color: PawColors.blue,
                  text: '$who調過順序：${list.orderReason}',
                  action: TextButton(
                    style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                    onPressed: busy ? null : () => run(() => widget.api.autoOrderCases(widget.user.id), done: '改回自動排序'),
                    child: const Text('改回自動', style: TextStyle(fontSize: 16)),
                  ),
                ),
              ),
            if (list.open.isEmpty) const NoticeBar(icon: CupertinoIcons.checkmark_circle_fill, color: PawColors.mint, text: '沒有等看診的狗。'),
            for (final (i, c) in list.open.indexed)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: _CaseRow(c, number: i + 1, onTap: () => widget.onOpen(c.id)),
              ),
          ],
          if (list.closedPaused.isNotEmpty && draft == null) ...[
            const Padding(
              padding: EdgeInsets.only(top: 16, bottom: 12),
              child: Text('已結案，仍暫停出門', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
            ),
            for (final c in list.closedPaused)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: _CaseRow(c, onTap: () => widget.onOpen(c.id)),
              ),
          ],
          const SizedBox(height: 24),
          const VetDisclaimer(),
        ],
      ),
    );
  }

  List<Widget> _editing(List<int> draft) {
    final byId = {for (final c in widget.list.open) c.id: c};
    return [
      if (_changed)
        const Padding(
          padding: EdgeInsets.only(bottom: 14),
          child: NoticeBar(icon: CupertinoIcons.arrow_2_squarepath, text: '清單剛剛有變動。請按「取消」看新的清單，再調整。'),
        ),
      ReorderableListView.builder(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        buildDefaultDragHandles: false,
        itemCount: draft.length,
        onReorderItem: _move,
        itemBuilder: (_, i) => Padding(
          key: ValueKey(draft[i]),
          padding: const EdgeInsets.only(bottom: 10),
          child: Material(
            color: Colors.white,
            borderRadius: BorderRadius.circular(18),
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Row(
                children: [
                  ReorderableDragStartListener(
                    index: i,
                    child: const MouseRegion(
                      cursor: SystemMouseCursors.grab,
                      child: SizedBox.square(dimension: 48, child: Icon(CupertinoIcons.line_horizontal_3, color: PawColors.muted)),
                    ),
                  ),
                  if (byId[draft[i]] case final c?) ...[
                    LevelBadge(c.level, size: 36),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Wrap(
                        spacing: 12,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(c.title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                          if (c.dog case final dog?) ShelterTag(dog.shelterNo),
                        ],
                      ),
                    ),
                  ] else
                    const Expanded(
                      child: Text('這個案件已經結束', style: TextStyle(fontSize: 16, color: PawColors.muted)),
                    ),
                  IconButton(
                    tooltip: '往前',
                    constraints: const BoxConstraints.tightFor(width: 48, height: 48),
                    onPressed: i == 0 ? null : () => _move(i, i - 1),
                    icon: const Icon(CupertinoIcons.arrow_up),
                  ),
                  IconButton(
                    tooltip: '往後',
                    constraints: const BoxConstraints.tightFor(width: 48, height: 48),
                    onPressed: i == draft.length - 1 ? null : () => _move(i, i + 1),
                    icon: const Icon(CupertinoIcons.arrow_down),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
      const SizedBox(height: 8),
      Section(
        title: '為什麼要改？',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final r in widget.list.orderReasons)
                  ChoiceChip(
                    label: Text(r, style: const TextStyle(fontSize: 16)),
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
                    selected: _reason == r,
                    onSelected: (_) => setState(() => _reason = r),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 12,
              runSpacing: 10,
              children: [
                FilledButton(
                  onPressed: busy || _changed || _reason == null || listEquals(draft, _ids) ? null : _save,
                  child: const Text('儲存順序'),
                ),
                TextButton(
                  style: TextButton.styleFrom(minimumSize: const Size(72, 56)),
                  onPressed: busy ? null : _stop,
                  child: const Text('取消', style: TextStyle(fontSize: 17)),
                ),
              ],
            ),
          ],
        ),
      ),
    ];
  }
}

class _CaseRow extends StatelessWidget {
  const _CaseRow(this.c, {this.number, required this.onTap});
  final CareCase c;
  final int? number;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: webRadius,
      side: BorderSide(color: hairline),
    ),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: LayoutBuilder(
          builder: (_, box) => Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (number != null && box.maxWidth >= 480)
                SizedBox(
                  width: 34,
                  height: 44,
                  child: Center(
                    child: Text(
                      '$number',
                      style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: PawColors.muted),
                    ),
                  ),
                ),
              LevelBadge(c.level),
              const SizedBox(width: 14),
              if (box.maxWidth >= 480) ...[
                c.dog == null
                    ? const SizedBox.square(dimension: 56, child: Icon(CupertinoIcons.question_circle, size: 36, color: PawColors.muted))
                    : DogTile(c.dog!.id, size: 56),
                const SizedBox(width: 14),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 6,
                  children: [
                    Wrap(
                      spacing: 12,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(c.title, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
                        if (c.dog case final dog?) ShelterTag(dog.shelterNo),
                        CaseChips(c),
                      ],
                    ),
                    if (c.about case final about?)
                      Text(
                        '$about${c.reporters.isEmpty ? '' : '・${c.reporters.join('、')}回報'}',
                        style: const TextStyle(fontSize: 15, color: PawColors.muted),
                      ),
                    Text(c.line, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17, height: 1.4)),
                    Text(
                      '${c.reason}${c.summaryState == SummaryState.pending ? '・AI 整理中' : ''}',
                      style: const TextStyle(fontSize: 14, color: PawColors.muted),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 56, child: Icon(CupertinoIcons.chevron_forward, color: PawColors.muted)),
            ],
          ),
        ),
      ),
    ),
  );
}
