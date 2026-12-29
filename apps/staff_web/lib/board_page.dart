import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:paw_core/paw_core.dart';

import 'actions.dart';
import 'calendar.dart';
import 'print_html.dart';
import 'section.dart';
import 'shift_dialog.dart';

/// 班表：看時段 → 重排 → 看差別 → 發布。重排不會自動發布。
class BoardPage extends StatelessWidget {
  const BoardPage({super.key, required this.api, required this.user, required this.onBasis});
  final PawApi api;
  final PawUser user;

  /// 打開排班依據；有給狗就直接看那隻。
  final ValueChanged<int?> onBasis;

  @override
  Widget build(BuildContext context) => Polled(
    every: const Duration(seconds: 3),
    load: () => api.board(user.id),
    builder: (_, board, refresh) => _BoardView(api: api, user: user, board: board, refresh: refresh, onBasis: onBasis),
  );
}

class _BoardView extends StatefulWidget {
  const _BoardView({required this.api, required this.user, required this.board, required this.refresh, required this.onBasis});
  final PawApi api;
  final PawUser user;
  final Board board;
  final Future<void> Function() refresh;
  final ValueChanged<int?> onBasis;

  @override
  State<_BoardView> createState() => _BoardViewState();
}

class _BoardViewState extends State<_BoardView> with PageActions {
  bool _showDraft = true;
  CalendarRows _rows = CalendarRows.people;
  String? _day; // null 是第一天

  int get _me => widget.user.id;

  // 點去看排班依據再回來，檢視和日期還在
  @override
  void initState() {
    super.initState();
    if (PageStorage.maybeOf(context)?.readState(context, identifier: 'board-view') case (final CalendarRows rows, final String? day)) {
      _rows = rows;
      _day = day;
    }
  }

  void _view({CalendarRows? rows, String? day}) {
    setState(() {
      _rows = rows ?? _rows;
      _day = day ?? _day;
    });
    PageStorage.maybeOf(context)?.writeState(context, (_rows, _day), identifier: 'board-view');
  }

  @override
  Future<void> reload() => widget.refresh();

  Future<void> _replan() async {
    setState(() => _showDraft = true);
    await run(() => widget.api.replan(_me));
  }

  Future<void> _publish(int id) => run(() => widget.api.publish(_me, id), done: '已發布，志工會看到新的任務');

  /// 今天的放風單，先印起來，沒網路時用手寫。
  Future<void> _print() => run(() async => printHtml(await widget.api.printableSheet(_me)));

  Future<void> _answer(BoardQuestion q, String choice) => run(() => widget.api.reply(_me, q.id, choice));

  Future<void> _editShift(Person who, String date, WorkShift? shift) async {
    final b = widget.board;
    final got = await editShift(
      context,
      who: who,
      day: dayLabel(date, b.now),
      rounds: [
        for (final r in b.rounds)
          if (r.time.date == date) r,
      ],
      shift: shift,
      taken: {
        for (final c in ((_showDraft ? b.draft : null) ?? b.published ?? b.draft)?.cells ?? const <PlanCell>[])
          if (c.userId == who.id && b.rounds.any((r) => r.id == c.roundId && r.time.date == date && !r.locked)) c.roundId: c.animalName,
      },
    );
    if (got == null || !mounted) return;
    Future<void> save() => widget.api.setShift(_me, who.id, date, start: got.start, end: got.end, absent: got.absent);
    if (!got.replan) return run(save, done: '已記下${who.name}的時段，按「重排」才會改班表');
    setState(() => _showDraft = true);
    await run(() async {
      await save();
      await widget.api.replan(_me);
    });
  }

  Future<void> _clear(CorridorStep c, BoardRound r) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('走道清空了嗎？'),
        content: Text('請先確認第 ${r.time.seq} 輪的狗都回籠、走道沒有狗。\n確認後，${c.secondName}不用再等走道。', style: const TextStyle(fontSize: 17, height: 1.5)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('還沒')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('已清走道')),
        ],
      ),
    );
    if (yes ?? false) await run(() => widget.api.clearCorridor(_me, r.id));
  }

  @override
  Widget build(BuildContext context) {
    final b = widget.board;
    final draft = b.draft;
    final onDraft = draft != null && (_showDraft || b.published == null);
    final shown = onDraft ? draft : b.published;
    return LayoutBuilder(
      builder: (context, box) => ListView(
        key: const PageStorageKey('board'),
        padding: EdgeInsets.all(box.maxWidth >= 720 ? 28 : 16),
        children: [
          _header(b, onDraft, shown),
          const SizedBox(height: 16),
          _status(b, onDraft),
          if (shown != null) ...[
            const SizedBox(height: 16),
            // 發布前先看到，不會被長長的班表蓋住
            if (b.question case final q?) ...[_AskCard(q, onAnswer: busy ? null : (o) => _answer(q, o)), const SizedBox(height: 16)],
            _calendar(b, shown),
            for (final c in shown.corridor) ...[const SizedBox(height: 12), _corridor(b, c, onDraft)],
            if (_rows == CalendarRows.people || b.dogs.length > ScheduleCalendar.manyDogs) ...[
              const SizedBox(height: 24),
              _Unscheduled(shown.unscheduled, days: {for (final r in b.rounds) r.time.date}.length, onDog: widget.onBasis),
            ],
          ],
        ],
      ),
    );
  }

  Widget _calendar(Board b, Schedule shown) {
    final days = {for (final r in b.rounds) r.time.date}.toList();
    final day = days.contains(_day) ? _day! : days.first;
    final narrow = MediaQuery.sizeOf(context).width < 720;
    String count(String d) {
      final ids = {
        for (final r in b.rounds)
          if (r.time.date == d) r.id,
      };
      final changed =
          shown.cells.where((c) => c.change != null && ids.contains(c.roundId)).length +
          shown.removed.where((c) => ids.contains(c.roundId)).length;
      return '${shown.cells.where((c) => ids.contains(c.roundId)).length} 隻${changed == 0 ? '' : '，有變動'}';
    }

    return Container(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
      decoration: const BoxDecoration(color: Colors.white, borderRadius: webRadius),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 16,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            children: [
              Segmented<CalendarRows>(
                value: _rows,
                options: const {CalendarRows.people: (CupertinoIcons.person_2_fill, '看志工'), CalendarRows.dogs: (CupertinoIcons.paw, '看狗')},
                onChanged: (v) => _view(rows: v),
              ),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Segmented<String>(
                  value: day,
                  options: {
                    for (final d in days) d: (null, '${narrow ? dayLabel(d, b.now).split(' ').first : dayLabel(d, b.now)}・${count(d)}'),
                  },
                  onChanged: (v) => _view(day: v),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            _rows == CalendarRows.people
                ? '淺藍色是到班時段：點一下可以改，用滑鼠拖它或拖上下緣也可以；狗只會排在時段裡'
                : '${b.dogs.length > ScheduleCalendar.manyDogs ? '只列這天出門的狗，' : ''}等最久的在最上面；點一格看為什麼這樣排',
            style: const TextStyle(fontSize: 15, color: PawColors.muted),
          ),
          const SizedBox(height: 16),
          ScheduleCalendar(board: b, schedule: shown, rows: _rows, date: day, onShift: busy ? null : _editShift, onDog: widget.onBasis),
        ],
      ),
    );
  }

  Widget _corridor(Board b, CorridorStep c, bool onDraft) {
    final r = b.rounds.firstWhere((r) => r.id == c.roundId);
    return c.cleared
        ? NoticeBar(icon: CupertinoIcons.checkmark_circle_fill, color: PawColors.mint, text: '${c.firstName}已回籠，走道已清')
        : NoticeBar(
            icon: CupertinoIcons.hourglass,
            text: '${dayLabel(r.time.date, b.now)}換輪時：${c.firstName}回籠、走道清空後，第 ${r.time.seq + 1} 輪的${c.secondName}才能出籠',
            action: busy || onDraft ? null : FilledButton(onPressed: () => _clear(c, r), child: const Text('已清走道')),
          );
  }

  Widget _header(Board b, bool onDraft, Schedule? shown) => Wrap(
    spacing: 16,
    runSpacing: 12,
    alignment: WrapAlignment.spaceBetween,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      const Text('班表', style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800)),
      Wrap(
        spacing: 12,
        runSpacing: 12,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (b.draft != null && b.published != null)
            Segmented<bool>(
              value: onDraft,
              options: const {false: (null, '目前班表'), true: (null, '草稿')},
              onChanged: (v) => setState(() => _showDraft = v),
            ),
          if (b.draft != null || b.published != null)
            TextButton.icon(
              style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: () => widget.onBasis(null),
              icon: const Icon(CupertinoIcons.circle_grid_hex),
              label: const Text('為什麼這樣排', style: TextStyle(fontSize: 16)),
            ),
          if (b.published != null)
            TextButton.icon(
              style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: busy ? null : _print,
              icon: const Icon(CupertinoIcons.printer),
              label: const Text('列印放風單', style: TextStyle(fontSize: 16)),
            ),
          // 下面的提醒已經有「重排」時，這裡不重複
          if (shown == null || (shown.violations.isEmpty && shown.changes.isEmpty))
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(minimumSize: const Size(110, 48)),
              onPressed: busy ? null : _replan,
              icon: busy
                  ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(CupertinoIcons.arrow_2_circlepath),
              label: Text(b.published == null && b.draft == null ? '排班' : '重排', style: const TextStyle(fontSize: 16)),
            ),
        ],
      ),
    ],
  );

  /// 現在是什麼狀況、下一步按哪裡。
  Widget _status(Board b, bool onDraft) {
    final shown = onDraft ? b.draft : b.published;
    if (shown == null) return const NoticeBar(icon: CupertinoIcons.info_circle, color: PawColors.blue, text: '還沒有班表，請按「排班」。');
    final replan = FilledButton(onPressed: busy ? null : _replan, child: const Text('重排'));
    if (shown.violations.isNotEmpty) {
      return NoticeBar(
        icon: CupertinoIcons.exclamationmark_triangle,
        text: '${onDraft ? '狀況變了，這份草稿不能發布' : '班表需要重排'}\n${shown.violations.join('\n')}',
        action: replan,
      );
    }
    if (shown.changes.isNotEmpty) {
      return NoticeBar(icon: CupertinoIcons.clock, text: '排完之後有新狀況，重排才會算進來\n${shown.changes.join('\n')}', action: replan);
    }
    if (onDraft) return _DraftCard(b, onPublish: busy ? null : () => _publish(shown.id), onDog: widget.onBasis);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 8,
      children: [
        const Icon(CupertinoIcons.checkmark_circle_fill, size: 20, color: Color(0xFF248A3D)),
        Expanded(child: Text('已發布，志工看到的就是這份。符合所有規則。${_tally(b, shown)}', style: const TextStyle(fontSize: 16))),
      ],
    );
  }
}

/// 「符合規則」不等於每隻都排到，要一起說。
String _tally(Board b, Schedule s) {
  final out = {for (final c in s.cells) c.animalId}.length, stay = s.unscheduled.length;
  final days = {for (final r in b.rounds) r.time.date}.length;
  return '${days == 2 ? '這兩天' : '這 $days 天'}排到 $out 隻${stay == 0 ? '，每隻都排到了' : '，總共 $stay 隻不出門'}。';
}

/// 草稿和目前班表差在哪，一隻狗一行：原本 → 現在。
class _DraftCard extends StatelessWidget {
  const _DraftCard(this.board, {required this.onPublish, required this.onDog});
  final Board board;
  final VoidCallback? onPublish;
  final ValueChanged<int> onDog;

  String _slot(int roundId, String who) {
    final t = board.rounds.firstWhere((r) => r.id == roundId).time;
    return '${dayLabel(t.date, board.now).split(' ').first} ${t.start.substring(0, 5)} $who';
  }

  /// 為什麼跟著變：原本帶的人不來，或接了別隻空出來的位置。只說對得出來的事實。
  String? _cause(int animalId) {
    final draft = board.draft!;
    bool here(int roundId, String who) =>
        board.volunteers.any((p) => p.name == who && board.rounds.firstWhere((r) => r.id == roundId).presentIds.contains(p.id));
    String gone(int roundId, String who) {
      final day = board.rounds.firstWhere((r) => r.id == roundId).time.date;
      final comes = board.rounds.any((r) => r.time.date == day && here(r.id, who)); // 只是改了時段
      return '$who${dayLabel(day, board.now).split(' ').first}${comes ? '改了時段' : '沒來'}';
    }

    for (final c in draft.removed) {
      if (c.animalId == animalId && !here(c.roundId, c.userName)) return gone(c.roundId, c.userName);
    }
    for (final c in draft.cells) {
      if (c.animalId != animalId || c.change == null) continue;
      if (c.change == 'handler' && !here(c.roundId, c.previousUserName!)) return gone(c.roundId, c.previousUserName!);
      for (final r in draft.removed) {
        if (r.roundId == c.roundId && r.userName == c.userName && r.animalId != animalId) return '接${r.animalName}空出來的時段';
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final draft = board.draft!;
    final changes = [
      for (final g in board.dogs)
        (
          dog: g,
          was: [
            for (final c in draft.removed)
              if (c.animalId == g.id) _slot(c.roundId, c.userName),
            for (final c in draft.cells)
              if (c.animalId == g.id && c.change == 'handler') _slot(c.roundId, c.previousUserName!),
          ],
          now: [
            for (final c in draft.cells)
              if (c.animalId == g.id && c.change != null) _slot(c.roundId, c.userName),
          ],
          why: draft.unscheduled.where((u) => u.animalId == g.id).firstOrNull,
        ),
    ].where((c) => c.was.isNotEmpty || c.now.isNotEmpty).toList();
    final stay = changes.where((c) => c.why != null).length;
    final canPublish = board.published == null || changes.isNotEmpty;
    final roomy = MediaQuery.sizeOf(context).width >= 720;
    final publish = FilledButton(onPressed: onPublish, child: const Text('發布給志工'));
    changes.sort((a, b) => (a.why == null ? 1 : 0).compareTo(b.why == null ? 1 : 0));
    final title = board.published == null
        ? '第一份草稿'
        : changes.isEmpty
        ? '草稿和目前班表一樣，不用發布'
        : stay == changes.length
        ? '草稿：$stay 隻改成不出門'
        : '草稿：${changes.length} 隻有變動${stay == 0 ? '' : '，其中 $stay 隻改成不出門'}';
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: const BoxDecoration(color: PawColors.blue, borderRadius: webRadius),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          Row(
            spacing: 12,
            children: [
              const Icon(CupertinoIcons.calendar_badge_plus, size: 24),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                    Text('已檢查，符合所有規則。志工還看不到。\n${_tally(board, draft)}', style: const TextStyle(fontSize: 15)),
                  ],
                ),
              ),
              if (canPublish && roomy) publish,
            ],
          ),
          if (canPublish && !roomy) publish,
          if (changes.isNotEmpty && board.published != null)
            LayoutBuilder(
              builder: (_, box) {
                final columns = (box.maxWidth / 330).floor().clamp(1, 3);
                return Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    for (final c in changes)
                      SizedBox(
                        width: (box.maxWidth - 10 * (columns - 1)) / columns,
                        child: _Change(
                          c.dog,
                          was: c.was,
                          now: c.now,
                          why: c.why,
                          cause: c.why == null ? _cause(c.dog.id) : null,
                          onTap: () => onDog(c.dog.id),
                        ),
                      ),
                  ],
                );
              },
            ),
        ],
      ),
    );
  }
}

class _Change extends StatelessWidget {
  const _Change(this.dog, {required this.was, required this.now, required this.why, required this.cause, required this.onTap});
  final BoardDog dog;
  final List<String> was;
  final List<String> now;
  final Unscheduled? why;
  final String? cause;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final result = now.isNotEmpty
        ? now.join('、')
        : why != null
        ? '不出門：${why!.reasonText}'
        : '這天不出門，另一天照舊';
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 5, 10, 5),
          child: Row(
            spacing: 10,
            children: [
              DogTile(dog.id, size: 38),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text.rich(
                      TextSpan(
                        text: dog.name,
                        children: [
                          if (cause case final cause?)
                            TextSpan(
                              text: '　$cause',
                              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w400, color: PawColors.muted),
                            ),
                        ],
                      ),
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                    ),
                    Text.rich(
                      TextSpan(
                        children: [
                          if (was.isNotEmpty)
                            TextSpan(
                              text: was.join('、'),
                              style: const TextStyle(
                                fontWeight: FontWeight.w400,
                                color: PawColors.muted,
                                decoration: TextDecoration.lineThrough,
                              ),
                            ),
                          TextSpan(text: was.isEmpty ? '$result（多一次）' : ' → $result'),
                        ],
                      ),
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: now.isEmpty && (why?.isHealth ?? false) ? PawColors.danger : PawColors.primary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 重排後最值得問的一題。資深在場就問資深，這裡只顯示進度；都不在場才由帶班者回答。
class _AskCard extends StatelessWidget {
  const _AskCard(this.question, {required this.onAnswer});
  final BoardQuestion question;
  final void Function(String)? onAnswer;

  @override
  Widget build(BuildContext context) {
    final q = question;
    final status = q.answer != null
        ? '${q.askedName}回答：${q.answer}。規則沒有改變。'
        : q.mine
        ? '這次的班表先不變。你的回答會用來決定，要不要請資深志工評估。'
        : '已經問${q.askedName}，等回答。';
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: const BoxDecoration(color: PawColors.lilac, borderRadius: webRadius),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(CupertinoIcons.question_circle_fill, size: 26),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 6,
              children: [
                Text(q.text, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
                Text('${q.why}。', style: const TextStyle(fontSize: 16)),
                Text(status, style: const TextStyle(fontSize: 16)),
                if (q.mine && q.answer == null)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        for (final o in q.options)
                          OutlinedButton(
                            style: OutlinedButton.styleFrom(backgroundColor: Colors.white, minimumSize: const Size(48, 48)),
                            onPressed: onAnswer == null ? null : () => onAnswer!(o),
                            child: Text(o, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Unscheduled extends StatelessWidget {
  const _Unscheduled(this.dogs, {required this.days, required this.onDog});
  final List<Unscheduled> dogs;
  final int days;
  final ValueChanged<int> onDog;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        '${days == 2 ? '這兩天不出門' : '這 $days 天不出門'}${dogs.length > 3 ? '　${dogs.length} 隻' : ''}',
        style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
      ),
      const SizedBox(height: 12),
      if (dogs.isEmpty) const Text('每隻狗都排到了', style: TextStyle(fontSize: 16, color: PawColors.muted)),
      ShowMore(
        total: dogs.length,
        unit: '隻',
        builder: (n) => Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            for (final d in dogs.take(n))
              Material(
                color: Colors.white,
                borderRadius: BorderRadius.circular(18),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => onDog(d.animalId),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 10, 16, 10),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        DogAvatar(id: d.animalId, size: 40),
                        const SizedBox(width: 10),
                        Flexible(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(d.animalName, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                              ShelterTag(d.animalNo, size: 12),
                            ],
                          ),
                        ),
                        const SizedBox(width: 10),
                        PawChip(
                          d.reasonText,
                          color: d.isHealth ? PawColors.dangerTint : PawColors.lemon,
                          textColor: d.isHealth ? PawColors.danger : PawColors.ink,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    ],
  );
}
