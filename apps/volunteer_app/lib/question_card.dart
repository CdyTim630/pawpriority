import 'package:flutter/material.dart';
import 'package:paw_core/paw_core.dart';

import 'emergency_center.dart';
import 'emergency_page.dart';
import 'ios.dart';

/// 一次一題，用按鈕回答。
class QuestionCard extends StatelessWidget {
  const QuestionCard(this.question, {super.key, required this.title, required this.onAnswer});
  final FollowUp question;
  final String title;

  /// null 時按鈕不能按（正在送出）。
  final void Function(String)? onAnswer;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: pawRadius,
      border: Border.all(color: PawColors.bright, width: 2),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            for (final id in question.animalIds)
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
            Expanded(
              child: Text(
                title,
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: PawColors.primary),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(question.text, style: const TextStyle(fontSize: 24, height: 1.3, fontWeight: FontWeight.w800)),
        if (question.note case final note?)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(note, style: const TextStyle(fontSize: 16, color: PawColors.muted)),
          ),
        const SizedBox(height: 10),
        for (final o in question.options)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: FilledButton.tonal(
              onPressed: onAnswer == null ? null : () => onAnswer!(o),
              child: Text(o, textAlign: TextAlign.center, style: const TextStyle(fontSize: 19)),
            ),
          ),
      ],
    ),
  );
}

/// 首頁最上面的一題：送出答案、說明結果，再更新。
class HomeQuestion extends StatefulWidget {
  const HomeQuestion(this.question, {super.key, required this.api, required this.user, required this.refresh});
  final FollowUp question;
  final PawApi api;
  final PawUser user;
  final Future<void> Function() refresh;

  @override
  State<HomeQuestion> createState() => _HomeQuestionState();
}

class _HomeQuestionState extends State<HomeQuestion> {
  bool _busy = false;

  Future<void> _answer(String choice) async {
    setState(() => _busy = true);
    final center = EmergencyScope.read(context);
    final nav = Navigator.of(context);
    String message;
    try {
      final got = await widget.api.reply(widget.user.id, widget.question.id, choice);
      message = got.message ?? '謝謝，已加進案件';
      if (got.report?.alert case final alert?) {
        center.adopt(alert);
        showEmergency(nav, center).ignore();
      }
    } on ApiException catch (e) {
      message = e.status == null ? '答案還沒送出。${e.message}' : e.message;
    }
    showToast(nav, message);
    if (mounted) await widget.refresh();
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) => QuestionCard(widget.question, title: '有一題想問你', onAnswer: _busy ? null : _answer);
}
