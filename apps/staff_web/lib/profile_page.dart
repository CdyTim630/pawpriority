import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:paw_core/paw_core.dart';

import 'section.dart';

/// 一隻狗的身分卡：基本資料、和其他狗的關係、在這裡的日子。
class ProfilePage extends StatelessWidget {
  const ProfilePage({super.key, required this.api, required this.user, required this.dogId, required this.onBack, required this.onOpen});
  final PawApi api;
  final PawUser user;
  final int dogId;
  final VoidCallback onBack;
  final ValueChanged<int> onOpen;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
        child: TextButton.icon(
          style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
          onPressed: onBack,
          icon: const Icon(CupertinoIcons.chevron_back),
          label: const Text('動物名冊', style: TextStyle(fontSize: 16)),
        ),
      ),
      Expanded(
        child: Polled(
          key: ValueKey(dogId),
          every: const Duration(seconds: 3),
          load: () => api.profile(user.id, dogId),
          builder: (_, p, _) => ListView(
            padding: const EdgeInsets.fromLTRB(28, 8, 28, 28),
            children: [
              _Hero(p),
              const SizedBox(height: 16),
              _Numbers(p),
              const SizedBox(height: 16),
              TwoColumns(
                left: _Facts(p),
                right: Column(
                  spacing: 16,
                  children: [
                    _Friends(p, onOpen: onOpen),
                    _Life(p),
                  ],
                ),
              ),
              const SizedBox(height: 24),
              const VetDisclaimer(),
            ],
          ),
        ),
      ),
    ],
  );
}

class _Hero extends StatelessWidget {
  const _Hero(this.p);
  final DogProfile p;

  @override
  Widget build(BuildContext context) {
    final a = p.animal;
    return LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxWidth >= 620;
        final words = Column(
          crossAxisAlignment: wide ? CrossAxisAlignment.start : CrossAxisAlignment.center,
          children: [
            DogName(a, size: 36),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: wide ? WrapAlignment.start : WrapAlignment.center,
              children: [
                PawChip(p.breed, color: Colors.white, textColor: PawColors.ink),
                PawChip(a.sexLabel, color: Colors.white, textColor: PawColors.ink),
                PawChip('約 ${p.age} 歲', color: Colors.white, textColor: PawColors.ink),
                if (a.paused) const PawChip.paused(),
              ],
            ),
            if (a.note case final note?) ...[
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                decoration: const BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.only(
                    topLeft: Radius.circular(20),
                    topRight: Radius.circular(20),
                    bottomRight: Radius.circular(20),
                    bottomLeft: Radius.circular(4), // 像狗自己說的話
                  ),
                ),
                child: Text(note, style: const TextStyle(fontSize: 18, height: 1.4, fontWeight: FontWeight.w600)),
              ),
            ],
          ],
        );
        return Container(
          padding: const EdgeInsets.fromLTRB(28, 20, 28, 0),
          decoration: BoxDecoration(color: PawColors.tileFor(a.id), borderRadius: webRadius),
          child: wide
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    DogAvatar(id: a.id, size: 156),
                    const SizedBox(width: 28),
                    Expanded(
                      child: Padding(padding: const EdgeInsets.only(bottom: 16), child: words),
                    ),
                  ],
                )
              : Column(
                  children: [
                    words,
                    const SizedBox(height: 16),
                    DogAvatar(id: a.id, size: 170),
                  ],
                ),
        );
      },
    );
  }
}

class _Numbers extends StatelessWidget {
  const _Numbers(this.p);
  final DogProfile p;

  @override
  Widget build(BuildContext context) {
    final next = p.nextWalk;
    final d = next?.date.split('-').map(int.parse).toList();
    final items = [
      ('來到這裡', '${p.daysHere} 天', plainDate(p.intakeDate), Colors.white),
      ('等出門', p.animal.waitDays == null ? '沒有紀錄' : '${p.animal.waitDays} 天', '從上次出門算起', Colors.white),
      if (p.animal.paused)
        ('下次出門', '先暫停', '等獸醫看過', PawColors.dangerTint)
      else if (next == null)
        ('下次出門', '還沒排到', '看目前發布的班表', Colors.white)
      else
        ('下次出門', '${d![1]}/${d[2]} ${next.start}', '${next.userName}帶', Colors.white),
      ('誰能帶', p.seniorOnly ? '只有資深' : '都可以', p.seniorOnly ? '一般志工先不要牽' : '到場的志工', Colors.white),
    ];
    return LayoutBuilder(
      builder: (_, box) {
        final columns = box.maxWidth >= 720 ? 4 : 2;
        return Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            for (final (label, value, sub, color) in items)
              Container(
                width: (box.maxWidth - 12 * (columns - 1)) / columns,
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(20)),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: const TextStyle(fontSize: 14),
                      strutStyle: const StrutStyle(fontSize: 14, height: 1.3, forceStrutHeight: true),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      value,
                      style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
                      strutStyle: const StrutStyle(fontSize: 22, height: 1.35, forceStrutHeight: true), // 中文和數字一樣高，四張卡才會齊
                    ),
                    const SizedBox(height: 2),
                    Text(
                      sub,
                      style: const TextStyle(fontSize: 13, color: PawColors.ink),
                      strutStyle: const StrutStyle(fontSize: 13, height: 1.35, forceStrutHeight: true),
                    ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}

class _Facts extends StatelessWidget {
  const _Facts(this.p);
  final DogProfile p;

  @override
  Widget build(BuildContext context) {
    final a = p.animal;
    final kg = p.weightKg == p.weightKg.roundToDouble() ? p.weightKg.toStringAsFixed(0) : '${p.weightKg}';
    final rows = [
      ('品種', p.breed),
      ('毛色', p.coat),
      ('性別', '${a.sexLabel}，${p.neutered ? '已結紮' : '還沒結紮'}'),
      ('年齡', '約 ${p.age} 歲（估計 ${p.birthYear} 年生）'),
      ('體型', '${p.size}，$kg 公斤'),
      ('籠位', '${a.zone} 區 ${a.cage}'),
      ('入所', '${plainDate(p.intakeDate)}，${p.intakeFrom}'),
    ];
    return Section(
      title: '身分資料',
      child: Column(
        children: [
          _Number(p.number),
          const SizedBox(height: 8),
          for (final (i, (label, value)) in rows.indexed)
            Container(
              padding: const EdgeInsets.symmetric(vertical: 11),
              decoration: BoxDecoration(
                border: i == 0 ? null : const Border(top: BorderSide(color: PawColors.canvas, width: 2)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: MediaQuery.textScalerOf(context).scale(76),
                    child: Text(label, style: const TextStyle(fontSize: 15, color: PawColors.muted)),
                  ),
                  Expanded(
                    child: Text(value, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// 編號拆開來看：每一段代表什麼。
class _Number extends StatelessWidget {
  const _Number(this.parts);
  final List<({String text, String means})> parts;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(color: PawColors.canvas, borderRadius: BorderRadius.circular(18)),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('收容編號', style: TextStyle(fontSize: 14, color: PawColors.muted)),
        const SizedBox(height: 8),
        Wrap(
          spacing: 18,
          runSpacing: 10,
          children: [
            for (final (i, x) in parts.indexed)
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(x.text, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
                  Container(
                    width: 28,
                    height: 4,
                    margin: const EdgeInsets.symmetric(vertical: 4),
                    decoration: BoxDecoration(
                      color: const [PawColors.bright, PawColors.lemon, PawColors.lilac][i % 3],
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  Text(x.means, style: const TextStyle(fontSize: 13, color: PawColors.muted)),
                ],
              ),
          ],
        ),
      ],
    ),
  );
}

class _Friends extends StatelessWidget {
  const _Friends(this.p, {required this.onOpen});
  final DogProfile p;
  final ValueChanged<int> onOpen;

  @override
  Widget build(BuildContext context) => Section(
    title: '和其他狗的關係',
    hint: p.links.isEmpty ? null : '點一隻狗，看牠的身分卡',
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 10,
      children: [
        if (p.links.isEmpty) const Text('還沒有和其他狗的紀錄', style: TextStyle(fontSize: 16, color: PawColors.muted)),
        for (final x in p.links)
          Material(
            color: PawColors.canvas,
            borderRadius: BorderRadius.circular(18),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => onOpen(x.animalId),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Row(
                  children: [
                    DogTile(x.animalId, size: 52),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 6,
                        children: [
                          Text(x.name, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: [
                              for (final t in x.ties)
                                PawChip(
                                  t.confirmed ? t.text : '${t.text}（待確認）',
                                  icon: switch (t.kind) {
                                    TieKind.avoid => CupertinoIcons.nosign,
                                    TieKind.together => CupertinoIcons.heart_fill,
                                    TieKind.cage => CupertinoIcons.house_fill,
                                  },
                                  color: switch (t.kind) {
                                    TieKind.avoid => PawColors.lemon,
                                    TieKind.together => PawColors.blue,
                                    TieKind.cage => Colors.white,
                                  },
                                  textColor: PawColors.ink,
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const Icon(CupertinoIcons.chevron_forward, color: PawColors.muted),
                  ],
                ),
              ),
            ),
          ),
      ],
    ),
  );
}

class _Life extends StatelessWidget {
  const _Life(this.p);
  final DogProfile p;

  static (IconData, Color, Color) _look(LifeKind k) => switch (k) {
    LifeKind.intake => (CupertinoIcons.house_fill, PawColors.blue, PawColors.ink),
    LifeKind.walk => (CupertinoIcons.arrow_right_circle_fill, PawColors.mint, PawColors.ink),
    LifeKind.pause => (CupertinoIcons.pause_fill, PawColors.dangerTint, PawColors.danger),
    LifeKind.release => (CupertinoIcons.checkmark, PawColors.mint, PawColors.ink),
    LifeKind.said => (CupertinoIcons.mic_fill, PawColors.lilac, PawColors.ink),
  };

  @override
  Widget build(BuildContext context) => Section(
    title: '在這裡的日子',
    hint: '最近的在上面',
    child: Column(
      children: [
        for (final (i, e) in p.timeline.indexed)
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Column(
                  children: [
                    CircleAvatar(
                      radius: 20,
                      backgroundColor: _look(e.kind).$2,
                      child: Icon(_look(e.kind).$1, size: 20, color: _look(e.kind).$3),
                    ),
                    if (i < p.timeline.length - 1) Expanded(child: Container(width: 3, color: PawColors.canvas)),
                  ],
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 22),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(plainDate(e.date), style: const TextStyle(fontSize: 14, color: PawColors.muted)),
                        Text(e.title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                        if (e.detail != null) Text(e.detail!, style: const TextStyle(fontSize: 15, height: 1.45)),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    ),
  );
}
