import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:paw_core/paw_core.dart';

import 'section.dart';

import 'actions.dart';
import 'edit_rule_dialog.dart';

/// 待確認：AI 聽到的規則、有人想放寬的限制、沒聽懂的原句。
class InboxPage extends StatelessWidget {
  const InboxPage({super.key, required this.api, required this.user});
  final PawApi api;
  final PawUser user;

  @override
  Widget build(BuildContext context) => Polled(
    every: const Duration(seconds: 3),
    load: () => api.inbox(user.id),
    builder: (_, inbox, refresh) => _InboxView(api: api, user: user, inbox: inbox, refresh: refresh),
  );
}

class _InboxView extends StatefulWidget {
  const _InboxView({required this.api, required this.user, required this.inbox, required this.refresh});
  final PawApi api;
  final PawUser user;
  final Inbox inbox;
  final Future<void> Function() refresh;

  @override
  State<_InboxView> createState() => _InboxViewState();
}

class _InboxViewState extends State<_InboxView> with PageActions {
  int get _me => widget.user.id;

  @override
  Future<void> reload() => widget.refresh();

  Future<void> _edit(CareRule r) async {
    final List<Animal> dogs;
    try {
      dogs = (await widget.api.bootstrap(_me)).animals;
    } on ApiException catch (e) {
      return run(() async => throw e);
    }
    if (!mounted) return;
    final change = await showDialog<RuleEdit>(
      context: context,
      builder: (_) => EditRuleDialog(rule: r, dogs: dogs),
    );
    if (change != null) {
      await run(
        () => widget.api.editRule(_me, r.id, type: change.type, animalId: change.animalId, withId: change.withId),
        done: '改好了，還要按「確認沒錯」',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final box = widget.inbox;
    return LayoutBuilder(
      builder: (context, size) => ListView(
        padding: EdgeInsets.symmetric(
          horizontal: size.maxWidth >= 960 ? (size.maxWidth - 900) / 2 : (size.maxWidth >= 720 ? 28 : 16),
          vertical: 28,
        ),
        children: [
          const Text('待確認', style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800)),
          const SizedBox(height: 16),
          if (box.isEmpty) const NoticeBar(icon: CupertinoIcons.checkmark_circle_fill, color: PawColors.mint, text: '都處理完了。'),
          if (box.unclear.isNotEmpty) ...[
            const _Title('要你看原句', 'AI 沒聽懂，或志工說 AI 聽錯了'),
            for (final u in box.unclear) _UnclearCard(u, onDone: busy ? null : () => run(() => widget.api.resolveReport(_me, u.reportId))),
          ],
          for (final (title, hint, rules) in [
            ('AI 聽到的', '對照原句，看有沒有聽錯', [...box.rules.where((r) => !r.systemDefault)]),
            ('新來的狗，先只給資深志工帶', '還沒有人評估過牠', [...box.rules.where((r) => r.systemDefault)]),
          ])
            if (rules.isNotEmpty) ...[
              _Title(title, hint),
              for (final r in rules)
                _RuleCard(
                  r,
                  onConfirm: busy ? null : () => run(() => widget.api.confirmRule(_me, r.id), done: '已確認：${r.text}'),
                  onEdit: busy ? null : () => _edit(r),
                  onReject: busy ? null : () => run(() => widget.api.rejectRule(_me, r.id), done: '不採用這條，重排時不會照它排'),
                ),
            ],
          if (box.evaluations.isNotEmpty) ...[
            const _Title('可能不用這麼嚴了', '規則沒有改變，要請資深志工評估過才會改'),
            for (final e in box.evaluations) _Card(dogs: [e.animalId], title: e.text, children: [_Quote(e.userName, e.quote)]),
          ],
        ],
      ),
    );
  }
}

class _Title extends StatelessWidget {
  const _Title(this.title, this.hint);
  final String title;
  final String hint;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 16, bottom: 12),
    child: Wrap(
      spacing: 12,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(title, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
        Text(hint, style: const TextStyle(fontSize: 15, color: PawColors.muted)),
      ],
    ),
  );
}

class _RuleCard extends StatelessWidget {
  const _RuleCard(this.rule, {required this.onConfirm, required this.onEdit, required this.onReject});
  final CareRule rule;
  final VoidCallback? onConfirm;
  final VoidCallback? onEdit;
  final VoidCallback? onReject;

  @override
  Widget build(BuildContext context) => _Card(
    dogs: [rule.animalId, ?rule.withId],
    title: rule.text,
    chip: rule.held
        ? const PawChip('已經先照這條排', color: PawColors.lemon, textColor: PawColors.ink, icon: CupertinoIcons.shield_fill)
        : const PawChip('還沒生效', icon: CupertinoIcons.hourglass),
    actions: [
      if (!rule.systemDefault) ...[
        TextButton(
          style: _size,
          onPressed: onReject,
          child: const Text('不採用', style: TextStyle(fontSize: 16)),
        ),
        OutlinedButton(
          style: _size,
          onPressed: onEdit,
          child: const Text('修改', style: TextStyle(fontSize: 16)),
        ),
      ],
      rule.systemDefault
          ? OutlinedButton(style: _size, onPressed: onConfirm, child: const Text('知道了，先維持'))
          : FilledButton(style: _size, onPressed: onConfirm, child: const Text('確認沒錯')),
    ],
    children: [
      for (final s in rule.sources) _Quote(s.userName, s.quote, hearsay: s.hearsay),
      if (rule.systemDefault) const Text('想讓一般志工也能帶，要先請資深志工評估。這裡還不能直接改。', style: TextStyle(fontSize: 16, color: PawColors.muted)),
      if (!rule.systemDefault) ...[
        if (rule.held) const Text('安全起見，已經先照嚴的做。', style: TextStyle(fontSize: 15)),
        Text(
          rule.held
              ? '確認後：繼續照這條'
              : '確認後：重排時${switch (rule.type) {
                  RuleType.needs => '兩隻會排在同一輪',
                  RuleType.conflict => '兩隻不會排在同一輪',
                  RuleType.handler => '只排給資深志工',
                }}',
          style: const TextStyle(fontSize: 15),
        ),
        Text(rule.held ? '不採用：取消這條' : '不採用：照原本的排', style: const TextStyle(fontSize: 15)),
      ],
    ],
  );

  static final _size = ButtonStyle(minimumSize: WidgetStateProperty.all(const Size(72, 48)));
}

class _UnclearCard extends StatelessWidget {
  const _UnclearCard(this.report, {required this.onDone});
  final UnclearReport report;
  final VoidCallback? onDone;

  @override
  Widget build(BuildContext context) => _Card(
    dogs: const [],
    title: '「${report.text}」',
    chip: report.disputed ? const PawChip('志工說 AI 聽錯了', color: PawColors.lemon, textColor: PawColors.ink) : null,
    actions: [
      OutlinedButton(
        style: _RuleCard._size,
        onPressed: onDone,
        child: const Text('處理好了', style: TextStyle(fontSize: 16)),
      ),
    ],
    children: [
      Text(
        report.hintName == null ? '${report.userName}說的' : '${report.userName}說的，當時在看${report.hintName}',
        style: const TextStyle(fontSize: 16, color: PawColors.muted),
      ),
      for (final r in report.results) Text(r, style: const TextStyle(fontSize: 16)),
    ],
  );
}

class _Quote extends StatelessWidget {
  const _Quote(this.who, this.quote, {this.hearsay = false});
  final String who;
  final String quote;
  final bool hearsay;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.symmetric(vertical: 4),
    padding: const EdgeInsets.fromLTRB(12, 4, 0, 4),
    decoration: const BoxDecoration(
      border: Border(left: BorderSide(color: PawColors.sky, width: 3)),
    ),
    child: Text('$who${hearsay ? '聽說' : ''}：「$quote」', style: const TextStyle(fontSize: 17, height: 1.4)),
  );
}

class _Card extends StatelessWidget {
  const _Card({required this.dogs, required this.title, required this.children, this.chip, this.actions = const []});
  final List<int> dogs;
  final String title;
  final List<Widget> children;
  final Widget? chip;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.only(bottom: 12),
    padding: const EdgeInsets.all(18),
    decoration: cardDecoration,
    child: LayoutBuilder(
      builder: (context, box) {
        final buttons = Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: actions);
        if (box.maxWidth >= 620) {
          return Row(
            spacing: 16,
            children: [
              Expanded(child: _info()),
              if (actions.isNotEmpty) buttons,
            ],
          );
        }
        return Column(crossAxisAlignment: CrossAxisAlignment.start, spacing: 14, children: [_info(), if (actions.isNotEmpty) buttons]);
      },
    ),
  );

  Widget _info() => Row(
    children: [
      for (final id in dogs)
        Container(
          width: 48,
          height: 48,
          margin: const EdgeInsets.only(right: 8),
          padding: const EdgeInsets.only(top: 4),
          decoration: BoxDecoration(color: PawColors.tileFor(id), borderRadius: BorderRadius.circular(14)),
          child: FittedBox(
            alignment: Alignment.bottomCenter,
            child: DogAvatar(id: id),
          ),
        ),
      if (dogs.isNotEmpty) const SizedBox(width: 6),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: 4,
          children: [
            Wrap(
              spacing: 10,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                ?chip,
              ],
            ),
            ...children,
          ],
        ),
      ),
    ],
  );
}
