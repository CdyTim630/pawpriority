import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:paw_core/paw_core.dart';

import 'section.dart';

typedef RuleEdit = ({RuleType type, int animalId, int? withId});

/// AI 聽錯時，改成對的規則。
class EditRuleDialog extends StatefulWidget {
  const EditRuleDialog({super.key, required this.rule, required this.dogs});
  final CareRule rule;
  final List<Animal> dogs;

  @override
  State<EditRuleDialog> createState() => _EditRuleDialogState();
}

class _EditRuleDialogState extends State<EditRuleDialog> {
  late RuleType _type = widget.rule.type;
  late int _dog = widget.rule.animalId;
  late int? _other = widget.rule.withId;

  bool get _pair => _type != RuleType.handler;

  @override
  Widget build(BuildContext context) {
    final valid = !_pair || (_other != null && _other != _dog);
    return AlertDialog(
      title: const Text('改成對的規則'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final s in widget.rule.sources)
                Text('${s.userName}：「${s.quote}」', style: const TextStyle(fontSize: 16, color: PawColors.muted)),
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final t in RuleType.values)
                    ChoiceChip(
                      label: Text(t.label, style: const TextStyle(fontSize: 16)),
                      selected: _type == t,
                      onSelected: (_) => setState(() => _type = t),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              _pick('哪一隻', _dog, (v) => setState(() => _dog = v)),
              if (_pair) ...[
                const SizedBox(height: 16),
                _pick(_type == RuleType.needs ? '要誰陪' : '不能和誰碰面', _other, (v) => setState(() => _other = v)),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('取消')),
        FilledButton(
          onPressed: valid ? () => Navigator.pop(context, (type: _type, animalId: _dog, withId: _pair ? _other : null)) : null,
          child: const Text('改好了'),
        ),
      ],
    );
  }

  Widget _pick(String label, int? value, ValueChanged<int> onChanged) {
    final dog = widget.dogs.where((d) => d.id == value).firstOrNull;
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () async {
        final id = await pickDog(context, widget.dogs, label);
        if (id != null && mounted) onChanged(id);
      },
      child: InputDecorator(
        isEmpty: dog == null,
        decoration: InputDecoration(labelText: label, border: const OutlineInputBorder(), suffixIcon: const Icon(CupertinoIcons.search)),
        child: dog == null ? null : Text('${dog.name}　${dog.shelterNo}', style: const TextStyle(fontSize: 16)),
      ),
    );
  }
}
