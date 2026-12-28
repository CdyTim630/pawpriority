import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:paw_core/paw_core.dart';

import 'actions.dart';
import 'relation_graph.dart';
import 'section.dart';

typedef _Loaded = ({Board board, Basis? draft, Basis? live});

/// 排班依據：AI 聽懂了什麼、求解器守了什麼、怎麼取捨。全部是排班當下存下來的資料。
class BasisPage extends StatelessWidget {
  const BasisPage({super.key, required this.api, required this.user, required this.dog, required this.onBoard, required this.onDog});
  final PawApi api;
  final PawUser user;

  /// 正在看哪隻狗；從班表點過來時會先選好。
  final ValueNotifier<int?> dog;
  final VoidCallback onBoard;
  final ValueChanged<int> onDog;

  Future<_Loaded> _load() async {
    final board = await api.board(user.id);
    Future<Basis?> of(Schedule? s) async => s == null ? null : await api.basis(user.id, s.id);
    final (draft, live) = await (of(board.draft), of(board.published)).wait;
    return (board: board, draft: draft, live: live);
  }

  @override
  Widget build(BuildContext context) => Polled(
    every: const Duration(seconds: 3),
    load: _load,
    builder: (_, data, refresh) => _BasisView(api: api, user: user, dog: dog, data: data, refresh: refresh, onBoard: onBoard, onDog: onDog),
  );
}

enum _View { dogs, table, relations, order }

class _BasisView extends StatefulWidget {
  const _BasisView({
    required this.api,
    required this.user,
    required this.dog,
    required this.data,
    required this.refresh,
    required this.onBoard,
    required this.onDog,
  });
  final PawApi api;
  final PawUser user;
  final ValueNotifier<int?> dog;
  final _Loaded data;
  final Future<void> Function() refresh;
  final VoidCallback onBoard;
  final ValueChanged<int> onDog;

  @override
  State<_BasisView> createState() => _BasisViewState();
}

class _BasisViewState extends State<_BasisView> with PageActions {
  bool _showDraft = true;
  _View _view = _View.dogs;

  int? get _dog => widget.dog.value;
  void _pick(int? id) => setState(() => widget.dog.value = id);
  List<String>? _order; // 改了還沒重排的順序

  @override
  Future<void> reload() => widget.refresh();

  Future<void> _replan([List<String>? order]) async {
    await run(() => widget.api.replan(widget.user.id, goalOrder: order), done: '已排出新的草稿，志工還看不到');
    if (mounted) {
      setState(() {
        _order = null;
        _showDraft = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final (:board, :draft, :live) = widget.data;
    final b = (_showDraft ? draft : live) ?? draft ?? live;
    return ListView(
      padding: EdgeInsets.all(MediaQuery.sizeOf(context).width < 720 ? 16 : 28),
      children: [
        Wrap(
          spacing: 16,
          runSpacing: 12,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('排班依據', style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800)),
                Text('AI 只負責聽懂話；誰帶哪隻，是排班程式算的', style: TextStyle(fontSize: 16, color: PawColors.muted)),
              ],
            ),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              children: [
                if (draft != null && live != null)
                  SegmentedButton<bool>(
                    style: SegmentedButton.styleFrom(minimumSize: const Size(48, 48)),
                    segments: const [
                      ButtonSegment(value: false, label: Text('目前班表', softWrap: false)),
                      ButtonSegment(value: true, label: Text('草稿', softWrap: false)),
                    ],
                    selected: {b!.isDraft},
                    onSelectionChanged: (s) => setState(() {
                      _showDraft = s.first;
                      _order = null;
                    }),
                  ),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(minimumSize: const Size(64, 48)),
                  onPressed: widget.onBoard,
                  icon: const Icon(Icons.calendar_month_rounded),
                  label: Text(b?.isDraft ?? false ? '回班表發布' : '回班表', style: const TextStyle(fontSize: 16)),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 16),
        if (b == null)
          const NoticeBar(icon: Icons.info_outline_rounded, color: PawColors.blue, text: '還沒有班表。先到「班表」按「排班」。')
        else ...[
          if (b.changes.isNotEmpty) ...[
            NoticeBar(
              icon: Icons.warning_amber_rounded,
              text: '排完之後又有新狀況，重排才會算進來\n${b.changes.join('\n')}',
              action: FilledButton(onPressed: busy ? null : _replan, child: const Text('重排')),
            ),
            const SizedBox(height: 16),
          ],
          if (_view == _View.dogs || _view == _View.relations) ...[
            _Story(b, dog: _view == _View.dogs ? _dog ?? b.dogs.first.id : _dog, now: board.now),
            const SizedBox(height: 16),
          ],
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SegmentedButton<_View>(
              showSelectedIcon: false,
              style: SegmentedButton.styleFrom(minimumSize: const Size(48, 48), textStyle: const TextStyle(fontSize: 16)),
              segments: const [
                ButtonSegment(value: _View.dogs, icon: Icon(Icons.pets_rounded), label: Text('一隻一隻看')),
                ButtonSegment(value: _View.table, icon: Icon(Icons.table_chart_rounded), label: Text('一次看完')),
                ButtonSegment(value: _View.relations, icon: Icon(Icons.hub_rounded), label: Text('關係與規則')),
                ButtonSegment(value: _View.order, icon: Icon(Icons.low_priority_rounded), label: Text('先後順序')),
              ],
              selected: {_view},
              onSelectionChanged: (s) => setState(() => _view = s.first),
            ),
          ),
          const SizedBox(height: 16),
          ...switch (_view) {
            _View.dogs => _dogs(b, board.now),
            _View.table => [
              _Choices(b, now: board.now, selected: _dog, stale: _order != null, onSelect: (id) => _pick(id == _dog ? null : id)),
            ],
            _View.relations => _relations(b),
            _View.order => _goals(b),
          },
        ],
      ],
    );
  }

  List<Widget> _dogs(Basis b, String now) {
    final dog = b.dogs.where((d) => d.id == _dog).firstOrNull ?? b.dogs.first;
    return [
      TwoColumns(
        leftFlex: 4,
        rightFlex: 7,
        left: _DogList(b, now: now, selected: dog.id, onSelect: _pick),
        right: _DogWhy(b, dog, now: now, onOpen: () => widget.onDog(dog.id)),
      ),
    ];
  }

  List<Widget> _relations(Basis b) => [
    TwoColumns(
      leftFlex: 6,
      rightFlex: 5,
      left: Section(
        title: '動物關係圖',
        hint: '來自志工的話和帶班者的設定。點一隻狗，只看牠的關係',
        child: Column(
          children: [
            RelationGraph(dogs: b.dogs, rules: b.rules, selected: _dog, onSelect: _pick, center: _GraphNote(b)),
            const SizedBox(height: 12),
            const _Legend(),
          ],
        ),
      ),
      right: _Heard(b, dog: b.dogs.where((d) => d.id == _dog).firstOrNull),
    ),
  ];

  List<Widget> _goals(Basis b) => [
    TwoColumns(
      leftFlex: 6,
      rightFlex: 5,
      left: _Goals(
        b,
        order: _order ?? b.goalOrder,
        busy: busy,
        onOrder: (o) => setState(() => _order = listEquals(o, b.goalOrder) ? null : o),
        onReplan: _order == null ? null : () => _replan(_order),
      ),
      right: _Musts(b),
    ),
  ];
}

/// 「今天 09:30」
String _when(RoundTime t, String now) => '${dayLabel(t.date, now).split(' ').first} ${t.start}';

/// 用一句真的回報，走完從說話到班表的五步。選了狗就用牠的例子。
class _Story extends StatelessWidget {
  const _Story(this.b, {required this.dog, required this.now});
  final Basis b;
  final int? dog;
  final String now;

  String _result(CareRule r) {
    final ids = {r.animalId, ?r.withId};
    final parts = [
      for (final d in b.dogs.where((d) => ids.contains(d.id)))
        (
          name: d.name,
          at: [
            for (final c in d.cells)
              if (c.userName != null) _when(b.rounds.firstWhere((x) => x.id == c.roundId).time, now),
          ],
        ),
    ];
    if (parts.length == 2 && parts[0].at.isNotEmpty && parts[0].at.join() == parts[1].at.join()) {
      return '${parts[0].name}、${parts[1].name}\n都在${parts[0].at.join('、')}';
    }
    return parts.map((p) => '${p.name}：${p.at.isEmpty ? '不出門' : p.at.join('、')}').join('\n');
  }

  @override
  Widget build(BuildContext context) {
    final told = [
      for (final r in b.rules)
        if (r.sources.isNotEmpty && !r.pending) r,
    ];
    final mine = told.where((r) => r.animalId == dog || r.withId == dog);
    // 先挑志工剛說的，再挑匯入的
    CareRule? pick(Iterable<CareRule> rules) => rules.where((r) => !r.sources.first.imported).firstOrNull ?? rules.firstOrNull;
    final rule = pick(mine) ?? pick(told);
    final said = rule?.sources.first;
    final steps = [
      (Icons.mic_rounded, Colors.white, '志工說', said == null ? '還沒有回報' : '「${said.quote}」', said?.userName ?? ''),
      if (said?.imported ?? false) // 匯入的不是 AI 聽的，不能算成 AI 的功勞
        (Icons.rule_rounded, Colors.white, '整理成規則', rule!.text, '先前匯入的，不是 AI 聽的')
      else
        (Icons.auto_awesome_rounded, PawColors.lilac, 'AI 整理', rule?.text ?? '—', '只聽懂話，不排班'),
      (
        Icons.how_to_reg_rounded,
        PawColors.lemon,
        '人把關',
        rule == null
            ? '—'
            : rule.held
            ? '先照嚴的做，等你確認'
            : '帶班者確認過',
        '要放寬，一定要人決定',
      ),
      (Icons.calendar_month_rounded, PawColors.blue, '程式排班', rule == null ? '—' : _result(rule), '用算的，不是 AI 決定'),
      (Icons.verified_rounded, PawColors.mint, '再檢查一次', rule == null ? '符合所有規則' : '有照這條排', '排完再核對一次'),
    ];
    final about = b.dogs.where((d) => d.id == (rule?.animalId == dog || rule?.withId == dog ? dog : rule?.animalId)).firstOrNull;
    final picked = b.dogs.where((d) => d.id == dog).firstOrNull;
    final strip = LayoutBuilder(
      builder: (_, box) {
        final row = box.maxWidth >= 900;
        final cards = [
          for (final (i, (icon, color, title, value, sub)) in steps.indexed)
            Container(
              width: double.infinity,
              padding: EdgeInsets.fromLTRB(row && i > 0 ? 24 : 14, 12, 12, 12),
              decoration: ShapeDecoration(
                color: color,
                shape: row
                    ? _Arrow(first: i == 0, last: i == steps.length - 1)
                    : const RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(16))),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    spacing: 6,
                    children: [
                      Icon(icon, size: 18),
                      Expanded(
                        child: Text(title, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(value, style: const TextStyle(fontSize: 16, height: 1.3, fontWeight: FontWeight.w800)),
                  const SizedBox(height: 4),
                  Text(sub, style: const TextStyle(fontSize: 13)),
                ],
              ),
            ),
        ];
        return row
            ? IntrinsicHeight(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 2,
                  children: [for (final c in cards) Expanded(child: c)],
                ),
              )
            : Column(spacing: 6, children: cards);
      },
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          about == null
              ? '一句話怎麼變成班表'
              : picked == null || picked.id == about.id
              ? '一句話怎麼變成班表：以${about.name}為例'
              : '一句話怎麼變成班表：${picked.name}沒有志工說過的規則，以${about.name}為例',
          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 10),
        strip,
      ],
    );
  }
}

/// 往右指的卡片，一張接一張。
class _Arrow extends ShapeBorder {
  const _Arrow({required this.first, required this.last});
  final bool first;
  final bool last;
  static const _tip = 14.0;

  @override
  EdgeInsetsGeometry get dimensions => EdgeInsets.zero;

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) => getOuterPath(rect);

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) {
    const round = Radius.circular(16);
    final right = last ? rect.right : rect.right + _tip - 2; // 尖端伸進下一張的缺口
    final path = Path();
    if (first) {
      path
        ..moveTo(rect.left + 16, rect.top)
        ..lineTo(last ? right - 16 : rect.right - 2, rect.top);
    } else {
      path
        ..moveTo(rect.left, rect.top)
        ..lineTo(last ? right - 16 : rect.right - 2, rect.top);
    }
    if (last) {
      path
        ..arcToPoint(Offset(right, rect.top + 16), radius: round)
        ..lineTo(right, rect.bottom - 16)
        ..arcToPoint(Offset(right - 16, rect.bottom), radius: round);
    } else {
      path
        ..lineTo(right, rect.center.dy)
        ..lineTo(rect.right - 2, rect.bottom);
    }
    if (first) {
      path
        ..lineTo(rect.left + 16, rect.bottom)
        ..arcToPoint(Offset(rect.left, rect.bottom - 16), radius: round)
        ..lineTo(rect.left, rect.top + 16)
        ..arcToPoint(Offset(rect.left + 16, rect.top), radius: round);
    } else {
      path
        ..lineTo(rect.left, rect.bottom)
        ..lineTo(rect.left + _tip, rect.center.dy);
    }
    return path..close();
  }

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {}

  @override
  ShapeBorder scale(double t) => this;
}

/// 左邊選狗，等最久的在最上面。
class _DogList extends StatefulWidget {
  const _DogList(this.b, {required this.now, required this.selected, required this.onSelect});
  final Basis b;
  final String now;
  final int selected;
  final ValueChanged<int> onSelect;

  @override
  State<_DogList> createState() => _DogListState();
}

class _DogListState extends State<_DogList> {
  String _query = '';

  Basis get b => widget.b;

  @override
  Widget build(BuildContext context) {
    final found = [
      for (final d in b.dogs)
        if (d.name.contains(_query.trim())) d,
    ];
    final at = found.indexWhere((d) => d.id == widget.selected);
    if (at >= 14) found.insert(0, found.removeAt(at)); // 選到的那隻不能藏在「看全部」裡
    final narrow = MediaQuery.sizeOf(context).width < 900;
    return Section(
      title: '選一隻狗',
      hint: '等最久的在最上面',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (b.dogs.length > 20) ...[DogSearch(hint: '找狗的名字', onChanged: (q) => setState(() => _query = q)), const SizedBox(height: 10)],
          if (found.isEmpty) const Text('找不到這隻狗', style: TextStyle(fontSize: 16, color: PawColors.muted)),
          LayoutBuilder(
            builder: (_, box) => ShowMore(
              total: found.length,
              first: 14,
              unit: '隻',
              builder: (n) => Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final d in found.take(n))
                    SizedBox(
                      width: narrow ? (box.maxWidth - 6) / 2 : box.maxWidth, // 窄畫面排兩欄，少滑一點
                      child: _tile(d, short: narrow),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _tile(BasisDog d, {required bool short}) {
    final on = d.id == widget.selected;
    final walks = [
      for (final c in d.cells)
        if (c.userName != null) _when(b.rounds.firstWhere((r) => r.id == c.roundId).time, widget.now),
    ];
    final result = walks.isNotEmpty
        ? walks.join('\n')
        : d.paused
        ? '暫停出門'
        : '沒排到';
    final color = walks.isNotEmpty
        ? PawColors.primary
        : d.paused
        ? PawColors.danger
        : PawColors.amber;
    final end = Text(
      result,
      textAlign: short ? TextAlign.start : TextAlign.end,
      style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: color),
    );
    return Semantics(
      selected: on,
      button: true,
      child: Material(
        color: on ? PawColors.tint : Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: on ? PawColors.primary : Colors.transparent, width: 2),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => widget.onSelect(d.id),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            child: Row(
              spacing: 10,
              children: [
                DogTile(d.id, size: 38),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(d.name, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                      if (short) end else Text('等 ${d.waitDays} 天', style: const TextStyle(fontSize: 13, color: PawColors.muted)),
                    ],
                  ),
                ),
                if (!short) end,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _GraphNote extends StatelessWidget {
  const _GraphNote(this.b);
  final Basis b;

  @override
  Widget build(BuildContext context) => FittedBox(
    fit: BoxFit.scaleDown,
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          '${{
            for (final r in b.rules)
              if (r.withId != null) ...[r.animalId, r.withId],
          }.length} 隻',
          style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800),
        ),
        Text('有關係紀錄', style: const TextStyle(fontSize: 17, color: PawColors.muted)),
      ],
    ),
  );
}

class _Legend extends StatelessWidget {
  const _Legend();

  @override
  Widget build(BuildContext context) => const Wrap(
    spacing: 16,
    runSpacing: 6,
    alignment: WrapAlignment.center,
    children: [
      _Key(Icons.arrow_forward_rounded, PawColors.primary, '要陪，箭頭指向陪的狗'),
      _Key(Icons.cancel_rounded, PawColors.amber, '不能碰面'),
      _Key(Icons.more_horiz_rounded, PawColors.muted, '虛線：還沒確認'),
      _Key(Icons.stars_rounded, PawColors.primary, '只有資深能帶'),
      _Key(Icons.pause_circle_filled, PawColors.danger, '暫停出門'),
    ],
  );
}

class _Key extends StatelessWidget {
  const _Key(this.icon, this.color, this.text);
  final IconData icon;
  final Color color;
  final String text;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    spacing: 5,
    children: [
      Icon(icon, size: 18, color: color),
      Flexible(child: Text(text, style: const TextStyle(fontSize: 14))),
    ],
  );
}

/// 一條規則和它的原句。
class _RuleLine extends StatelessWidget {
  const _RuleLine(this.rule);
  final CareRule rule;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(color: PawColors.canvas, borderRadius: BorderRadius.circular(18)),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 4,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(rule.text, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
            if (rule.held) const PawChip('已經先照這條排', color: PawColors.lemon, textColor: PawColors.ink),
            if (rule.pending) const PawChip('還沒生效'),
          ],
        ),
        for (final s in rule.sources)
          Text('${s.userName}${s.hearsay ? '聽說' : ''}：「${s.quote}」', style: const TextStyle(fontSize: 15, color: PawColors.muted)),
        if (rule.sources.isEmpty)
          Text(rule.systemDefault ? '新來的狗，先只給資深志工帶' : '帶班者設定', style: const TextStyle(fontSize: 15, color: PawColors.muted)),
      ],
    ),
  );
}

class _Heard extends StatelessWidget {
  const _Heard(this.b, {required this.dog});
  final Basis b;

  /// 選了狗就只列牠的。
  final BasisDog? dog;

  @override
  Widget build(BuildContext context) {
    final rules = b.rules.where((r) => dog == null || r.animalId == dog!.id || r.withId == dog!.id).toList();
    return Section(
      title: dog == null ? '這些規則從哪來' : '${dog!.name}的規則',
      hint: '來自志工回報和帶班者設定',
      child: rules.isEmpty
          ? const Text('還沒有規則', style: TextStyle(fontSize: 16, color: PawColors.muted))
          : ShowMore(
              total: rules.length,
              first: 10,
              unit: '條',
              builder: (n) => Column(spacing: 8, children: [for (final r in rules.take(n)) _RuleLine(r)]),
            ),
    );
  }
}

/// 一隻狗的答案：排在哪、別的時段為什麼不行、依據哪些規則。
class _DogWhy extends StatelessWidget {
  const _DogWhy(this.b, this.dog, {required this.now, required this.onOpen});
  final Basis b;
  final BasisDog dog;
  final String now;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final rank = b.dogs.indexOf(dog) + 1;
    final walks = [
      for (final c in dog.cells)
        if (c.userName != null) '${_when(b.rounds.firstWhere((r) => r.id == c.roundId).time, now)}，${c.userName}帶',
    ];
    final rules = b.rules.where((r) => r.animalId == dog.id || r.withId == dog.id);
    return Section(
      title: '${dog.name}為什麼這樣排',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              DogTile(dog.id, size: 72),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 2,
                  children: [
                    Text(
                      walks.isEmpty ? '這次沒有出門' : walks.join('\n'),
                      style: const TextStyle(fontSize: 22, height: 1.3, fontWeight: FontWeight.w800),
                    ),
                    Text(
                      '等了 ${dog.waitDays} 天，${b.dogs.length} 隻裡等第 $rank 久',
                      style: const TextStyle(fontSize: 15, color: PawColors.muted),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          for (final s in dog.reasons)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Padding(
                    padding: EdgeInsets.only(top: 2),
                    child: Icon(Icons.check_rounded, size: 20, color: PawColors.primary),
                  ),
                  const SizedBox(width: 8),
                  Expanded(child: Text(s, style: const TextStyle(fontSize: 16, height: 1.4))),
                ],
              ),
            ),
          const SizedBox(height: 8),
          const Text('每個時間，為什麼排或不排', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          LayoutBuilder(
            builder: (_, box) {
              final days = {for (final r in b.rounds) r.time.date};
              final perDay = [for (final d in days) b.rounds.where((r) => r.time.date == d).length].fold(1, max);
              final columns = box.maxWidth >= 520 ? min(perDay, 4) : 2; // 一天一列
              return Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [for (final c in dog.cells) SizedBox(width: (box.maxWidth - 8 * (columns - 1)) / columns, child: _round(c))],
              );
            },
          ),
          if (rules.isNotEmpty) ...[
            const SizedBox(height: 18),
            const Text('依據的規則', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
            const SizedBox(height: 8),
            Column(spacing: 8, children: [for (final r in rules) _RuleLine(r)]),
          ],
          const SizedBox(height: 16),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(minimumSize: const Size(64, 48)),
            onPressed: onOpen,
            icon: const Icon(Icons.badge_rounded),
            label: const Text('看身分卡', style: TextStyle(fontSize: 16)),
          ),
        ],
      ),
    );
  }

  Widget _round(BasisCell c) {
    final r = b.rounds.firstWhere((r) => r.id == c.roundId);
    final on = c.userName != null;
    final ink = on ? Colors.white : PawColors.ink;
    return Container(
      constraints: const BoxConstraints(minHeight: 116),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: on ? PawColors.primary : PawColors.canvas, borderRadius: BorderRadius.circular(16)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 3,
        children: [
          Text(
            _when(r.time, now),
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: ink),
          ),
          Text(r.time.hours, style: TextStyle(fontSize: 13, color: on ? Colors.white : PawColors.muted)),
          const SizedBox(height: 2),
          Text(
            on ? '排在這裡，${c.userName}帶' : c.whyNot ?? '',
            style: TextStyle(fontSize: 14, height: 1.3, fontWeight: FontWeight.w700, color: on || !dog.paused ? ink : PawColors.danger),
          ),
        ],
      ),
    );
  }
}

/// 每隻狗每一輪最後選了誰；沒排的寫原因，和「一隻一隻看」同一句話。
class _Choices extends StatefulWidget {
  const _Choices(this.b, {required this.now, required this.selected, required this.onSelect, this.stale = false});
  final Basis b;
  final String now;
  final int? selected;
  final ValueChanged<int> onSelect;

  /// 順序改了還沒重算。
  final bool stale;

  @override
  State<_Choices> createState() => _ChoicesState();
}

class _ChoicesState extends State<_Choices> {
  bool? _out = true; // 狗多時先只看有排到的；null 是全部

  @override
  Widget build(BuildContext context) {
    final _Choices(:b, :now, :selected, :stale, :onSelect) = widget;
    final many = b.dogs.length > 20;
    final dogs = [
      for (final d in b.dogs)
        if (!many || _out == null || d.scheduled == _out) d,
    ];
    final out = b.dogs.where((d) => d.scheduled).length;
    final longest = b.dogs.fold(1, (m, d) => d.waitDays > m ? d.waitDays : m);
    return Section(
      title: '每隻狗、每個時間，一次看完',
      hint: stale ? '這是用原本順序排的結果，重排後才會更新' : '藍色是最後的安排，其他格寫的是為什麼沒排在那裡',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (many) ...[
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (v, label) in [(true, '排到的 $out 隻'), (false, '沒排到的 ${b.dogs.length - out} 隻'), (null, '全部')])
                  ChoiceChip(
                    label: Text(label, style: const TextStyle(fontSize: 16)),
                    selected: _out == v,
                    onSelected: (_) => setState(() => _out = v),
                  ),
              ],
            ),
            const SizedBox(height: 14),
          ],
          ShowMore(
            total: dogs.length,
            first: 20,
            unit: '隻',
            builder: (n) => LayoutBuilder(
              builder: (context, box) {
                final scale = MediaQuery.textScalerOf(context).scale(1);
                final first = 176.0 * scale, cell = ((box.maxWidth - first) / b.rounds.length).clamp(98.0 * scale, 400.0);
                return SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: SizedBox(
                    width: first + cell * b.rounds.length,
                    child: Table(
                      columnWidths: {0: FixedColumnWidth(first)},
                      defaultColumnWidth: FixedColumnWidth(cell),
                      defaultVerticalAlignment: TableCellVerticalAlignment.middle,
                      children: [
                        TableRow(
                          children: [
                            const SizedBox(),
                            for (final r in b.rounds)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 10),
                                child: Column(
                                  children: [
                                    Text(
                                      dayLabel(r.time.date, now),
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(fontSize: 13, color: PawColors.muted),
                                    ),
                                    Text(r.time.start, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                                    Text(
                                      r.locked ? '已開始' : '${r.people.length} 人到場',
                                      style: const TextStyle(fontSize: 13, color: PawColors.muted),
                                    ),
                                  ],
                                ),
                              ),
                          ],
                        ),
                        for (final d in dogs.take(n))
                          TableRow(
                            decoration: BoxDecoration(
                              color: d.id == selected ? PawColors.tint : null,
                              borderRadius: BorderRadius.circular(14),
                            ),
                            children: [
                              InkWell(
                                borderRadius: BorderRadius.circular(14),
                                onTap: () => onSelect(d.id),
                                child: Padding(
                                  padding: const EdgeInsets.all(6),
                                  child: Row(
                                    children: [
                                      DogTile(d.id, size: 40),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          spacing: 3,
                                          children: [
                                            Text(
                                              '${d.name}　${d.waitDays} 天',
                                              maxLines: 1,
                                              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                                            ),
                                            ClipRRect(
                                              borderRadius: BorderRadius.circular(9),
                                              child: LinearProgressIndicator(
                                                value: d.waitDays / longest,
                                                minHeight: 6,
                                                color: PawColors.sky,
                                                backgroundColor: PawColors.canvas,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              for (final c in d.cells) _cell(c, d),
                            ],
                          ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _cell(BasisCell c, BasisDog d) {
    final chosen = c.userName != null, none = c.options == 0;
    return Container(
      margin: const EdgeInsets.all(4),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      constraints: const BoxConstraints(minHeight: 42),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: chosen
            ? PawColors.primary
            : none
            ? Colors.white
            : PawColors.canvas,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        chosen
            ? c.userName!
            : d.paused
            ? '暫停'
            : (c.whyNot ?? '').startsWith('一天出門一次')
            ? c.whyNot!
                  .split('，')
                  .last // 「已排 10:30」
            : c.whyNot == '能帶牠的人都在帶別隻'
            ? '人手滿了' // 整片重複時，短一點才看得到別的原因
            : c.whyNot ?? '',
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: chosen ? 15 : 13,
          height: 1.25,
          fontWeight: chosen ? FontWeight.w800 : FontWeight.w500,
          color: chosen
              ? Colors.white
              : d.paused
              ? PawColors.danger
              : PawColors.muted,
        ),
      ),
    );
  }
}

/// 目標的先後就是權重：上面的先滿足，下面的不能讓上面變差。
class _Goals extends StatelessWidget {
  const _Goals(this.b, {required this.order, required this.busy, required this.onOrder, required this.onReplan});
  final Basis b;
  final List<String> order;
  final bool busy;
  final ValueChanged<List<String>> onOrder;

  /// 順序沒改時是 null。
  final VoidCallback? onReplan;

  void _move(int from, int to) {
    final next = [...order];
    next.insert(to, next.removeAt(from));
    onOrder(next);
  }

  @override
  Widget build(BuildContext context) {
    final changed = onReplan != null;
    final byKey = {for (final g in b.goals) g.key: g};
    return Section(
      title: '程式先顧什麼，可以調整',
      hint: '先把第 1 項做到最好，再顧第 2 項，依序下去',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (i, key) in order.indexed)
            Container(
              key: ValueKey(key),
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.fromLTRB(14, 8, 4, 8),
              decoration: BoxDecoration(color: PawColors.canvas, borderRadius: BorderRadius.circular(18)),
              child: Row(
                children: [
                  CircleAvatar(
                    radius: 17,
                    backgroundColor: PawColors.primary,
                    child: Text(
                      '${i + 1}',
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: Colors.white),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(byKey[key]!.title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                        if (!changed)
                          Text(switch (byKey[key]!) {
                            BasisGoal(proven: null, :final result) => result,
                            BasisGoal(proven: true, :final result) => result,
                            BasisGoal(:final result) => '$result（時間內找到最好的）',
                          }, style: const TextStyle(fontSize: 14, color: PawColors.muted)),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: '往前',
                    constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                    onPressed: busy || i == 0 ? null : () => _move(i, i - 1),
                    icon: const Icon(Icons.arrow_upward_rounded),
                  ),
                  IconButton(
                    tooltip: '往後',
                    constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                    onPressed: busy || i == order.length - 1 ? null : () => _move(i, i + 1),
                    icon: const Icon(Icons.arrow_downward_rounded),
                  ),
                ],
              ),
            ),
          if (changed)
            const Padding(
              padding: EdgeInsets.only(top: 4, bottom: 10),
              child: Text('順序改了，還沒重算', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            )
          else if (b.goals.every((g) => g.proven ?? true) && b.goals.any((g) => g.proven ?? false))
            const Padding(
              padding: EdgeInsets.only(top: 4, bottom: 6),
              child: Text('已經算到底：照這個順序，沒有更好的排法', style: TextStyle(fontSize: 15, color: PawColors.muted)),
            ),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (changed) FilledButton(onPressed: busy ? null : onReplan, child: const Text('用新順序重排')),
              if (changed)
                TextButton(
                  style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                  onPressed: () => onOrder(b.goalOrder),
                  child: const Text('不改了'),
                ),
              if (!listEquals(order, Basis.defaultOrder))
                TextButton(
                  style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                  onPressed: () => onOrder(Basis.defaultOrder),
                  child: const Text('換回預設順序'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Musts extends StatelessWidget {
  const _Musts(this.b);
  final Basis b;

  @override
  Widget build(BuildContext context) => Section(
    title: '一定要守，不能調整',
    hint: '排完由另一段程式重新檢查',
    child: Column(
      children: [
        for (final c in b.checks)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.lock_rounded, size: 20, color: PawColors.primary),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(c.title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                      Text(c.detail, style: const TextStyle(fontSize: 14, color: PawColors.muted)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        _Technical(b),
      ],
    ),
  );
}

/// 給想看細節的人；平常收起來。
class _Technical extends StatelessWidget {
  const _Technical(this.b);
  final Basis b;

  @override
  Widget build(BuildContext context) => Theme(
    data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
    child: Material(
      type: MaterialType.transparency,
      child: ExpansionTile(
        tilePadding: EdgeInsets.zero,
        childrenPadding: const EdgeInsets.only(bottom: 8),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        title: const Text('技術細節', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
        children: [
          Text('OR-Tools 求解器：${b.choices} 個可選安排、${b.limits} 條限制，${b.seconds} 秒算完', style: const TextStyle(fontSize: 15, height: 1.4)),
          const SizedBox(height: 14),
          // tools/benchmark.py 跑出來的平均。改了求解器要重跑，再更新這裡和 docs/4-scheduling.md
          const Text('40 隻狗、12 位志工的虛構收容所，和「照等待天數一隻一隻排」比，8 組平均', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          const Text('出門的狗 21.5 → 22.4 隻，沒排到的狗最久等 10.1 → 9.0 天，清走道 1.0 → 0 次', style: TextStyle(fontSize: 15, height: 1.4)),
          if (b.compare.isNotEmpty && b.compare.every((c) => c.byHand == c.solver))
            const Text('這份班表很小，兩種排法結果一樣。', style: TextStyle(fontSize: 15, height: 1.4, color: PawColors.muted))
          else if (b.compare.isNotEmpty) ...[
            const SizedBox(height: 14),
            const Text('這份班表', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            Table(
              columnWidths: const {0: FlexColumnWidth(2)},
              children: [
                for (final (i, row) in [
                  ('', '一隻一隻排', '求解器', false),
                  for (final c in b.compare) (c.title, c.byHand, c.solver, c.better),
                ].indexed)
                  TableRow(
                    children: [
                      for (final (k, cell) in [row.$1, row.$2, row.$3].indexed)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 5),
                          child: Text(
                            cell,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: k == 2 && row.$4 ? FontWeight.w800 : FontWeight.w500,
                              color: i == 0
                                  ? PawColors.muted
                                  : k == 2 && row.$4
                                  ? PawColors.primary
                                  : PawColors.ink,
                            ),
                          ),
                        ),
                    ],
                  ),
              ],
            ),
          ],
        ],
      ),
    ),
  );
}
