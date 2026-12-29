import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:paw_core/paw_core.dart';

import 'emergency_center.dart';
import 'ios.dart';
import 'report_page.dart';
import 'report_result.dart';
import 'voice.dart';

/// 一隻狗走完的放風單。AI 照志工說的先填，有變化的放最上面；志工看過、按「沒問題」才算數。
class RecordPage extends StatefulWidget {
  const RecordPage({super.key, required this.api, required this.user, required this.voice, required this.roundId, required this.dogId});
  final PawApi api;
  final PawUser user;
  final VoiceRecorder Function() voice;
  final int roundId;
  final int dogId;

  @override
  State<RecordPage> createState() => _RecordPageState();
}

class _RecordPageState extends State<RecordPage> {
  final _note = TextEditingController();
  WalkRecord? _record;

  /// 志工改過的格子。
  final _edits = <String, RecordCell>{};
  Timer? _timer;
  bool _sending = false;
  ApiException? _error;
  String? _problem;

  /// 志工自己點的有傷病或不融洽：先看處理結果，再回來。
  int? _reportId;

  late final List<Animal> _dogs = EmergencyScope.read(context).places.dogs;

  @override
  void initState() {
    super.initState();
    _note.addListener(() => setState(() {}));
    _load();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _note.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    _timer?.cancel();
    final before = _record;
    try {
      final r = await widget.api.walkRecord(widget.user.id, widget.roundId, widget.dogId);
      if (!mounted) return;
      setState(() {
        _error = null;
        // 又說了一句，AI 重填過的格子以新的為準
        for (final f in r.fields) {
          final old = before?.fields.where((o) => o.code == f.code).firstOrNull;
          if (old != null && !old.cell.same(f.cell)) _edits.remove(f.code);
        }
        if (before == null || _note.text == before.note) _note.text = r.note;
        _record = r;
      });
      if (r.state == SheetState.filling) _timer = Timer(const Duration(seconds: 1), _load);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _error = e);
      if (_record?.state == SheetState.filling) _timer = Timer(const Duration(seconds: 3), _load);
    }
  }

  RecordCell _cell(RecordField f) => _edits[f.code] ?? f.cell;
  bool get _changed => _edits.isNotEmpty || _note.text.trim() != _record!.note;

  String _text(RecordField f) {
    final c = _cell(f);
    final text = [
      for (final o in f.options)
        if (c.codes.contains(o.code)) o.label,
    ].join('、');
    final other = _dogs.where((d) => d.id == c.withId).firstOrNull;
    return other == null ? text : '$text（${other.name}）';
  }

  bool _health(RecordField f) => f.options.any((o) => o.health && _cell(f).codes.contains(o.code));

  Future<void> _edit(RecordField f) async {
    final got = await showModalBottomSheet<RecordCell>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: PawColors.canvas,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => _Picker(f, _cell(f), [
        for (final d in _dogs)
          if (d.id != widget.dogId) d,
      ]),
    );
    if (got == null || !mounted) return;
    setState(() => got.same(f.cell) ? _edits.remove(f.code) : _edits[f.code] = got);
  }

  Future<void> _speak() async {
    await Navigator.of(context)
        .push(raised(ReportPage(api: widget.api, user: widget.user, voice: widget.voice, dog: _record!.animal, fromSheet: true)));
    if (mounted) await _load();
  }

  Future<void> _send() async {
    final navigator = Navigator.of(context), r = _record!;
    FocusScope.of(context).unfocus();
    setState(() {
      _sending = true;
      _problem = null;
    });
    try {
      final id = await widget.api.confirmRecord(
        widget.user.id,
        widget.roundId,
        widget.dogId,
        cells: {
          for (final f in r.fields)
            if (_cell(f).codes.isNotEmpty) f.code: _cell(f),
        },
        note: _note.text.trim(),
      );
      if (!mounted) return;
      if (id == null) {
        navigator.pop();
        return showToast(navigator, '${r.animal.name}的放風單送出了');
      }
      setState(() => _reportId = id);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _problem = e.status == null ? '還沒送出，現在連不上。填的都還在，連上後再按一次' : e.message);
      if (e.status == 409) await _load();
    }
    if (mounted) setState(() => _sending = false);
  }

  Future<void> _leave() async {
    final ok = _edits.isEmpty && (_record == null || _note.text.trim() == _record!.note)
        ? true
        : await showAlert(context, title: '還沒送出', text: '離開的話，剛才改的不會留著。', actions: const [('不留，離開', true, true), ('繼續填', false, false)]);
    if (ok == true && mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final r = _record, id = _reportId;
    if (id != null) {
      return Scaffold(
        appBar: pageBar(context, '放風單已送出', close: '關閉'),
        body: SafeArea(
          child: ReportResultView(
            api: widget.api,
            user: widget.user,
            reportId: id,
            inEmergency: false,
            canDispute: false,
            again: '看放風單',
            onAgain: () {
              _edits.clear();
              setState(() => _reportId = null);
              _load();
            },
          ),
        ),
      );
    }
    return PopScope(
      canPop: r == null || !_changed,
      onPopInvokedWithResult: (done, _) {
        if (!done) _leave();
      },
      child: Scaffold(
        appBar: pageBar(context, r == null ? '放風單' : '${r.animal.name}的放風單', close: '取消'),
        body: SafeArea(
          child: r == null
              ? (_error == null ? const Center(child: CupertinoActivityIndicator(radius: 14)) : LoadError(_error!, onRetry: _load))
              : _form(r),
        ),
      ),
    );
  }

  Widget _form(WalkRecord r) {
    final filling = r.state == SheetState.filling;
    final marked = [
      for (final f in r.fields)
        if (f.mark != null) f,
    ];
    marked.sort((a, b) => (a.mark?.index ?? 0) - (b.mark?.index ?? 0)); // 傷病在前
    final same = [
      for (final f in r.fields)
        if (f.mark == null && f.cell.codes.isNotEmpty) f,
    ];
    final blank = [
      for (final f in r.fields)
        if (f.cell.codes.isEmpty) f,
    ];
    final empty = r.fields.every((f) => _cell(f).codes.isEmpty);
    return Column(
      children: [
        Expanded(
          child: ListView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            children: [
              _Who(r),
              if (r.paused case final why?)
                _gap(
                  NoticeBar(
                    icon: CupertinoIcons.hand_raised_fill,
                    color: PawColors.dangerTint,
                    textColor: PawColors.danger,
                    text: '先不要再帶出門：$why',
                  ),
                ),
              if (r.confirmedAt case final at? when r.state == SheetState.confirmed && !_changed)
                _gap(NoticeBar(icon: CupertinoIcons.checkmark_circle_fill, color: PawColors.mint, text: '$at 已送出')),
              if (filling)
                _gap(
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 20),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      spacing: 12,
                      children: [
                        CupertinoActivityIndicator(radius: 12),
                        Flexible(
                          child: Text('AI 正在幫你填…', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700)),
                        ),
                      ],
                    ),
                  ),
                )
              else ...[
                if (r.aiFailed) _gap(const NoticeBar(icon: CupertinoIcons.info_circle, text: 'AI 這次沒填成，請自己點')),
                if (marked.isNotEmpty) ...[
                  const _Heading('請看這幾項'),
                  for (final f in marked)
                    _gap(_Marked(f, _text(f), health: _health(f), edited: _edits.containsKey(f.code), onTap: () => _edit(f))),
                ] else if (same.isNotEmpty && !r.first)
                  _gap(const NoticeBar(icon: CupertinoIcons.checkmark_circle_fill, color: PawColors.mint, text: '說到的都和上次一樣')),
                if (same.isNotEmpty) ...[
                  _Heading(r.first ? '其他說到的' : '和上次一樣'),
                  _Lines([for (final f in same) _line(f)]),
                ],
                if (blank.isNotEmpty) ...[
                  _Heading(empty ? '點一格來填' : '沒說到，有看到再補'),
                  _Lines([for (final f in blank) _line(f)]),
                ],
              ],
              const _Heading('備註'),
              TextField(
                controller: _note,
                minLines: 1,
                maxLines: 4,
                maxLength: 300,
                style: const TextStyle(fontSize: 18),
                decoration: const InputDecoration(
                  hintText: '沒有可以不寫',
                  filled: true,
                  fillColor: Colors.white,
                  counterText: '',
                  contentPadding: EdgeInsets.all(18),
                  border: OutlineInputBorder(borderRadius: pawRadius, borderSide: BorderSide.none),
                  enabledBorder: OutlineInputBorder(borderRadius: pawRadius, borderSide: BorderSide.none),
                ),
              ),
              if (r.said.isNotEmpty) ...[
                const _Heading('你說的'),
                for (final s in r.said)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                    child: Text('「$s」', style: const TextStyle(fontSize: 17, height: 1.4, color: PawColors.muted)),
                  ),
              ],
              if (r.care.isNotEmpty) ...[
                const _Heading('個性與注意事項'),
                for (final c in r.care)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                    child: Text('・$c', style: const TextStyle(fontSize: 17, height: 1.4)),
                  ),
              ],
              if (r.paused != null || r.fields.any(_health)) const Padding(padding: EdgeInsets.only(top: 16), child: VetDisclaimer()),
            ],
          ),
        ),
        _bottom(r, filling: filling, empty: empty),
      ],
    );
  }

  Widget _line(RecordField f) => _Line(f, _text(f), health: _health(f), edited: _edits.containsKey(f.code), onTap: () => _edit(f));

  Widget _bottom(WalkRecord r, {required bool filling, required bool empty}) {
    final out = r.backAt == null, sent = r.state == SheetState.confirmed && !_changed;
    final speakFirst = empty && !filling;
    final speak = Row(
      mainAxisAlignment: MainAxisAlignment.center,
      spacing: 8,
      children: [
        const Icon(CupertinoIcons.mic_fill, size: 24),
        Flexible(child: Text(speakFirst ? '用說的，AI 幫你填' : '再說一句', style: const TextStyle(fontSize: 18))),
      ],
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 10,
        children: [
          if (_problem != null) NoticeBar(icon: CupertinoIcons.info_circle, text: _problem!),
          if (!speakFirst && !sent)
            Text(
              out ? '按「回籠了」之後才能送出' : '送出就是你簽名：${widget.user.name}',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 16, color: PawColors.muted),
            ),
          if (speakFirst)
            FilledButton(onPressed: _sending ? null : _speak, child: speak)
          else ...[
            if (!sent)
              FilledButton(
                onPressed: out || filling || _sending ? null : _send,
                child: _sending
                    ? const SizedBox.square(dimension: 24, child: CupertinoActivityIndicator(color: Colors.white))
                    : Text(_edits.isEmpty ? '沒問題，送出' : '改好了，送出', style: const TextStyle(fontSize: 20)),
              ),
            CupertinoButton(
              minimumSize: const Size(48, 48),
              padding: EdgeInsets.zero,
              onPressed: filling || _sending ? null : _speak,
              child: speak,
            ),
          ],
        ],
      ),
    );
  }

  static Widget _gap(Widget child) => Padding(padding: const EdgeInsets.only(bottom: 12), child: child);
}

class _Who extends StatelessWidget {
  const _Who(this.r);
  final WalkRecord r;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: Row(
      spacing: 14,
      children: [
        Container(
          width: 64,
          height: 64,
          padding: const EdgeInsets.only(top: 4),
          decoration: BoxDecoration(color: PawColors.tileFor(r.animal.id), borderRadius: BorderRadius.circular(18)),
          child: FittedBox(
            alignment: Alignment.bottomCenter,
            child: DogAvatar(id: r.animal.id),
          ),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 2,
            children: [
              DogName(r.animal, size: 22),
              Text('${r.animal.cage} 籠・${r.coat}', style: const TextStyle(fontSize: 16, color: PawColors.muted)),
              Text(
                '${dayLabel(r.time.date, r.now)}　${r.backAt == null ? '${r.outAt} 出門' : '${r.outAt}–${r.backAt}'}',
                style: const TextStyle(fontSize: 16, color: PawColors.muted),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 14, 4, 10),
    child: Text(text, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
  );
}

/// 有變化或要送獸醫的一格：這次、上次、AI 根據哪一句。
class _Marked extends StatelessWidget {
  const _Marked(this.f, this.text, {required this.health, required this.edited, required this.onTap});
  final RecordField f;
  final String text;
  final bool health;
  final bool edited;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ask = f.options.any((o) => o.withDog && text == o.label); // 還不知道是跟哪一隻
    return Material(
      color: health ? PawColors.dangerTint : PawColors.lemon,
      borderRadius: pawRadius,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 4,
                  children: [
                    Text(f.label, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                    Text(
                      text.isEmpty ? '沒看到' : text,
                      style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: health ? PawColors.danger : PawColors.ink),
                    ),
                    if (ask)
                      const Text(
                        '跟哪一隻？點一下選',
                        style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: PawColors.primary),
                      ),
                    if (f.last case final last?) Text(last == text ? '和上次一樣' : '上次：$last', style: const TextStyle(fontSize: 16)),
                    if (edited)
                      const Text('你改的', style: TextStyle(fontSize: 16))
                    else
                      for (final q in f.quotes) Text('你說「$q」', style: const TextStyle(fontSize: 16)),
                  ],
                ),
              ),
              const Text(
                '改',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: PawColors.primary),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Lines extends StatelessWidget {
  const _Lines(this.children);
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.white,
    borderRadius: pawRadius,
    clipBehavior: Clip.antiAlias,
    child: Column(
      children: [
        for (final (i, c) in children.indexed) ...[
          if (i > 0) const Divider(height: 1, thickness: .5, indent: 18, color: Color(0xFFD5DEEA)),
          c,
        ],
      ],
    ),
  );
}

class _Line extends StatelessWidget {
  const _Line(this.f, this.text, {required this.health, required this.edited, required this.onTap});
  final RecordField f;
  final String text;
  final bool health;
  final bool edited;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    child: Container(
      constraints: const BoxConstraints(minHeight: 54),
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
      child: Row(
        spacing: 12,
        children: [
          Text(f.label, style: const TextStyle(fontSize: 17)),
          Expanded(
            child: Text(
              text.isNotEmpty
                  ? text
                  : f.last == null
                  ? '沒說到'
                  : '上次：${f.last}',
              textAlign: TextAlign.end,
              style: TextStyle(
                fontSize: 17,
                fontWeight: text.isEmpty ? FontWeight.w400 : FontWeight.w700,
                color: health
                    ? PawColors.danger
                    : text.isEmpty
                    ? PawColors.muted
                    : edited
                    ? PawColors.primary
                    : PawColors.ink,
              ),
            ),
          ),
          const Icon(CupertinoIcons.chevron_forward, size: 18, color: PawColors.muted),
        ],
      ),
    ),
  );
}

/// 從下面升起的選項。選「不融洽」會再問是跟哪一隻。
class _Picker extends StatefulWidget {
  const _Picker(this.f, this.now, this.dogs);
  final RecordField f;
  final RecordCell now;
  final List<Animal> dogs;

  @override
  State<_Picker> createState() => _PickerState();
}

class _PickerState extends State<_Picker> {
  late final _codes = {...widget.now.codes};
  bool _whichDog = false;
  String _query = '';

  void _done(RecordCell c) => Navigator.of(context).pop(c);

  void _tap(RecordOption o) {
    if (o.withDog) return setState(() => _whichDog = true);
    if (!widget.f.multi) return _done(RecordCell([o.code]));
    setState(() {
      if (!_codes.remove(o.code)) {
        // 「沒有異常」和異常不會同時選
        _codes.removeWhere((c) => widget.f.options.any((x) => x.code == c && x.usual != o.usual));
        _codes.add(o.code);
      }
    });
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(16, 20, 16, 16 + MediaQuery.viewInsetsOf(context).bottom),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(_whichDog ? '跟哪一隻不融洽？' : widget.f.label, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
        const SizedBox(height: 14),
        if (_whichDog && widget.dogs.length > 8) ...[
          CupertinoSearchTextField(
            placeholder: '找狗：名字、籠位或編號',
            style: const TextStyle(fontSize: 17, color: PawColors.ink),
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 13),
            onChanged: (q) => setState(() => _query = q),
          ),
          const SizedBox(height: 10),
        ],
        Flexible(child: ListView(shrinkWrap: true, children: _whichDog ? _dogRows() : _options())),
        if (widget.f.multi && !_whichDog)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: FilledButton(
              onPressed: () => _done(RecordCell([..._codes])),
              child: const Text('好了', style: TextStyle(fontSize: 20)),
            ),
          ),
      ],
    ),
  );

  List<Widget> _options() => [
    for (final o in widget.f.options)
      _Row(o.label, note: o.health ? '會先暫停出門，等獸醫看' : null, on: _codes.contains(o.code), onTap: () => _tap(o)),
    if (widget.now.codes.isNotEmpty) _Row('這次沒看到', on: false, onTap: () => _done(const RecordCell([]))),
    if (widget.f.options.any((o) => o.health)) const Padding(padding: EdgeInsets.only(top: 6), child: VetDisclaimer()),
  ];

  List<Widget> _dogRows() {
    final code = widget.f.options.firstWhere((o) => o.withDog).code;
    return [
      for (final d in widget.dogs.where((d) => d.matches(_query)).take(30))
        _Row(
          d.name,
          note: '${d.cage} 籠・${d.shelterNo}',
          face: d.id,
          on: widget.now.withId == d.id,
          onTap: () => _done(RecordCell([code], d.id)),
        ),
      _Row('不確定是哪一隻', on: false, onTap: () => _done(RecordCell([code]))),
    ];
  }
}

class _Row extends StatelessWidget {
  const _Row(this.label, {this.note, this.face, required this.on, required this.onTap});
  final String label;
  final String? note;
  final int? face;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Semantics(
      checked: on,
      child: CupertinoButton(
        color: on ? PawColors.blue : Colors.white,
        borderRadius: BorderRadius.circular(16),
        minimumSize: const Size(48, 54),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
        onPressed: onTap,
        child: Row(
          spacing: 12,
          children: [
            if (face case final id?) DogAvatar(id: id, size: 40),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: PawColors.ink),
                  ),
                  if (note != null) Text(note!, style: const TextStyle(fontSize: 15, color: PawColors.muted)),
                ],
              ),
            ),
            if (on) const Icon(CupertinoIcons.checkmark_circle_fill, color: PawColors.primary),
          ],
        ),
      ),
    ),
  );
}
