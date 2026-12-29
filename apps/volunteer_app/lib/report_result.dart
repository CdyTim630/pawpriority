import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:paw_core/paw_core.dart';

import 'emergency_center.dart';
import 'emergency_page.dart';
import 'ios.dart';
import 'question_card.dart';

/// 送出後：AI 聽成什麼、做了什麼處理、要不要再問一題。
class ReportResultView extends StatefulWidget {
  const ReportResultView({
    super.key,
    required this.api,
    required this.user,
    required this.reportId,
    required this.inEmergency,
    required this.onAgain,
    this.again = '回報別件事',
    this.onSheet,
    this.canDispute = true,
  });
  final PawApi api;
  final PawUser user;
  final int reportId;

  /// 從急件頁來補充的，按完成就會回到急件頁。
  final bool inEmergency;
  final VoidCallback onAgain;
  final String again;

  /// 看這句話填好的放風單。
  final ValueChanged<SheetRef>? onSheet;

  /// 志工自己在放風單上點的，沒有「AI 聽錯了」。
  final bool canDispute;

  @override
  State<ReportResultView> createState() => _ReportResultViewState();
}

class _ReportResultViewState extends State<ReportResultView> {
  Report? _report;
  Timer? _timer;
  String? _error;
  bool _answering = false;
  bool _jumped = false;

  bool get _pending => (_report?.status ?? ReportStatus.pending) == ReportStatus.pending;

  @override
  void initState() {
    super.initState();
    _check();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _check() async {
    try {
      final r = await widget.api.report(widget.user.id, widget.reportId);
      if (!mounted) return;
      setState(() {
        _report = r;
        _error = null;
      });
      _jump(r);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _error = '已經送出，但暫時看不到結果。${e.message}');
    }
    if (_pending) _timer = Timer(const Duration(seconds: 1), _check);
  }

  Future<void> _answer(FollowUp q, String choice) async {
    setState(() => _answering = true);
    try {
      final r = await widget.api.answer(widget.user.id, q.id, choice);
      if (mounted) {
        setState(() {
          _report = r;
          _error = null;
        });
        _jump(r);
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = '答案還沒送出。${e.message}');
    }
    if (mounted) setState(() => _answering = false);
  }

  /// 判成急件就自動打開急件頁，只跳一次。
  void _jump(Report r) {
    final alert = r.alert;
    if (alert == null) return;
    final center = EmergencyScope.read(context);
    if (widget.inEmergency) return center.poke();
    if (_jumped) return;
    _jumped = true;
    center.adopt(alert);
    showEmergency(Navigator.of(context), center).ignore();
  }

  /// 說 AI 聽錯了，請帶班者看原句。已經先做的暫停不會因此解除。
  Future<void> _dispute() async {
    final yes = await showAlert(
      context,
      title: 'AI 聽錯了？',
      text: '帶班者會看你的原句。已經暫停的狗，先繼續暫停。',
      actions: const [('返回', false, false), ('請帶班者看', true, false)],
    );
    if (yes != true || !mounted) return;
    setState(() => _answering = true);
    try {
      final r = await widget.api.disputeReport(widget.user.id, widget.reportId);
      if (mounted) {
        setState(() {
          _report = r;
          _error = null;
        });
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = '還沒送出。${e.message}');
    }
    if (mounted) setState(() => _answering = false);
  }

  void _danger() {
    final center = EmergencyScope.read(context)
      ..raise()
      ..confirm();
    showEmergency(Navigator.of(context), center).ignore();
  }

  @override
  Widget build(BuildContext context) {
    final r = _report;
    final q = r?.question;
    final sheet = widget.onSheet == null || _pending || q != null || (r?.disputed ?? false) ? null : r?.sheets.firstOrNull;
    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            children: [
              if (_error != null) _gap(NoticeBar(icon: CupertinoIcons.wifi_slash, text: _error!)),
              if (_pending)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 48),
                  child: Column(
                    children: [
                      const DogHero(ids: [4], size: 180),
                      const SizedBox(height: 24),
                      const CupertinoActivityIndicator(radius: 14),
                      const SizedBox(height: 16),
                      Text(
                        r == null ? '處理中…' : (r.fromPhoto ? 'AI 正在看照片…' : 'AI 正在聽懂…'),
                        style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(height: 6),
                      const Text('回報已經送出，可以先去忙', style: TextStyle(fontSize: 16, color: PawColors.muted)),
                    ],
                  ),
                )
              else if (r != null) ...[
                if (r.emergency && !widget.inEmergency)
                  _gap(
                    NoticeBar(
                      icon: CupertinoIcons.staroflife_fill,
                      color: PawColors.dangerTint,
                      textColor: PawColors.danger,
                      text: '這是急件！已通知帶班者。',
                    ),
                  ),
                if (r.alert != null && !widget.inEmergency)
                  _gap(_RedButton('看最近的動物醫院', onPressed: () => showEmergency(Navigator.of(context), EmergencyScope.read(context)))),
                if (r.disputed)
                  _gap(const NoticeBar(icon: CupertinoIcons.checkmark_circle_fill, color: PawColors.mint, text: '好，請再說一次正確的狀況。'))
                else if (r.status == ReportStatus.needsHuman) ...[
                  _gap(const NoticeBar(icon: CupertinoIcons.ear, text: 'AI 沒有完全聽懂，原句已經留給帶班者看。')),
                  if (!r.emergency) ...[
                    _gap(const Text('狗現在有危險嗎？', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800))),
                    _gap(_RedButton('有危險，按急件', onPressed: _danger)),
                  ],
                ],
                for (final x in r.results) _gap(_ResultCard(x)),
                if (r.results.isEmpty && r.status == ReportStatus.done)
                  _gap(const NoticeBar(icon: CupertinoIcons.checkmark_circle_fill, color: PawColors.mint, text: '已記錄，沒有需要處理的事。')),
                if (q != null) _gap(QuestionCard(q, title: '再問一題', onAnswer: _answering ? null : (c) => _answer(q, c))),
                if (widget.canDispute &&
                    !r.disputed &&
                    !r.fromPhoto &&
                    !widget.inEmergency &&
                    r.results.any((x) => x.kind != ResultKind.unclear))
                  Center(
                    child: CupertinoButton(
                      minimumSize: const Size(48, 48),
                      onPressed: _answering ? null : _dispute,
                      child: const Text('AI 聽錯了', style: TextStyle(fontSize: 18)),
                    ),
                  ),
                if (r.results.any((x) => x.kind == ResultKind.health)) const VetDisclaimer(),
              ],
            ],
          ),
        ),
        if (r?.results.any((x) => x.kind == ResultKind.health) ?? false)
          Container(
            width: double.infinity, // 不管捲到哪裡都看得到；全文在上面最後一段
            color: PawColors.canvas,
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: const Text(
              '只供參考，不能取代獸醫師的診斷',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
          child: Row(
            spacing: 12,
            children: [
              // 還有題目沒答時，不要用最顯眼的按鈕請人離開
              Expanded(
                child: _BottomButton(r?.disputed ?? false ? '再說一次' : widget.again, strong: r?.disputed ?? false, onPressed: widget.onAgain),
              ),
              Expanded(
                child: _BottomButton(
                  sheet != null
                      ? '看放風單'
                      : q == null
                      ? '完成'
                      : '跳過這題',
                  strong: q == null && !(r?.disputed ?? false),
                  onPressed: sheet != null ? () => widget.onSheet!(sheet) : () => Navigator.of(context).pop(),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  static Widget _gap(Widget child) => Padding(padding: const EdgeInsets.only(bottom: 14), child: child);
}

class _BottomButton extends StatelessWidget {
  const _BottomButton(this.label, {required this.strong, required this.onPressed});
  final String label;
  final bool strong;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final text = Text(label, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700));
    return strong ? FilledButton(onPressed: onPressed, child: text) : OutlinedButton(onPressed: onPressed, child: text);
  }
}

class _RedButton extends StatelessWidget {
  const _RedButton(this.label, {required this.onPressed});
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: double.infinity,
    child: FilledButton.icon(
      style: FilledButton.styleFrom(backgroundColor: PawColors.danger),
      onPressed: onPressed,
      icon: const Icon(CupertinoIcons.staroflife_fill),
      label: Text(label, style: const TextStyle(fontSize: 19)),
    ),
  );
}

class _ResultCard extends StatelessWidget {
  const _ResultCard(this.result);
  final ReportResult result;

  @override
  Widget build(BuildContext context) {
    final (icon, color, ink) = switch (result.kind) {
      ResultKind.health => (CupertinoIcons.bandage_fill, PawColors.dangerTint, PawColors.danger),
      ResultKind.rule => (CupertinoIcons.shield_fill, PawColors.blue, PawColors.primary),
      ResultKind.evaluation => (CupertinoIcons.person_crop_circle_badge_checkmark, PawColors.lilac, PawColors.ink),
      ResultKind.note => (CupertinoIcons.square_pencil, PawColors.mint, PawColors.ink),
      ResultKind.unclear => (CupertinoIcons.question_circle_fill, PawColors.lemon, PawColors.ink),
    };
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: const BoxDecoration(color: Colors.white, borderRadius: pawRadius),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(14)),
            child: Icon(icon, color: ink, size: 26),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(result.text, style: const TextStyle(fontSize: 19, height: 1.4, fontWeight: FontWeight.w700)),
                if (result.because case final why?)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(why, style: const TextStyle(fontSize: 16, color: PawColors.muted)),
                  )
                else if (result.quote.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text('你說「${result.quote}」', style: const TextStyle(fontSize: 16, color: PawColors.muted)),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
