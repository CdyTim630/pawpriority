import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:paw_core/paw_core.dart';

import 'emergency_center.dart';
import 'ios.dart';
import 'report_page.dart';
import 'voice.dart';

/// 打開急件頁。已經開著就不再疊一頁。
Future<void> showEmergency(NavigatorState navigator, EmergencyCenter center) async {
  if (center.pageOpen) return;
  hideToast();
  center.setPageOpen(true);
  await navigator.push(raised(const EmergencyPage()));
  center.setPageOpen(false);
}

/// 每個畫面右上角固定的紅色按鈕，連選身分的畫面和對話框上面都有。
class EmergencyButtonLayer extends StatelessWidget {
  const EmergencyButtonLayer({super.key, required this.navigator, required this.voice, required this.child});
  final GlobalKey<NavigatorState> navigator;
  final VoiceRecorder Function() voice;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final center = EmergencyScope.watch(context);
    return VoiceScope(
      voice: voice,
      child: Stack(
        children: [
          child,
          if (!center.pageOpen)
            Positioned(
              right: 8,
              top: MediaQuery.paddingOf(context).top - 4, // 和導覽列同一排，不蓋住內容
              child: MediaQuery.withClampedTextScaling(
                maxScaleFactor: 1.3,
                child: Semantics(
                  container: true, // 沒有這行，報讀時按鈕範圍會變成整個螢幕
                  button: true,
                  label: '急件',
                  excludeSemantics: true,
                  onTap: () => _press(center),
                  child: Material(
                    type: MaterialType.transparency,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(26),
                      onTap: () => _press(center),
                      child: Container(
                        height: 52, // 看起來小一點，但整塊都按得到
                        padding: const EdgeInsets.all(6),
                        child: DecoratedBox(
                          decoration: BoxDecoration(color: PawColors.danger, borderRadius: BorderRadius.circular(20)),
                          child: const Padding(
                            padding: EdgeInsets.symmetric(horizontal: 14),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              spacing: 5,
                              children: [
                                Icon(CupertinoIcons.staroflife_fill, color: Colors.white, size: 18),
                                Text(
                                  '急件',
                                  style: TextStyle(fontSize: 17, height: 1.2, fontWeight: FontWeight.w800, color: Colors.white),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  void _press(EmergencyCenter center) {
    center.raise();
    showEmergency(navigator.currentState!, center).ignore();
  }
}

/// 急件頁裡補充狀況時要用的麥克風。
class VoiceScope extends InheritedWidget {
  const VoiceScope({super.key, required this.voice, required super.child});
  final VoiceRecorder Function() voice;

  static VoiceRecorder Function() of(BuildContext context) => context.getInheritedWidgetOfExactType<VoiceScope>()!.voice;

  @override
  bool updateShouldNotify(VoiceScope old) => false;
}

/// 急件：最近的醫院和電話馬上看得到，通知帶班者同時在背景進行，兩邊互不等待。
class EmergencyPage extends StatelessWidget {
  const EmergencyPage({super.key});

  @override
  Widget build(BuildContext context) {
    final center = EmergencyScope.watch(context);
    final places = center.places;
    final [first, ...rest] = places.nearest(places.now);
    final holding = (center.mine?.hold ?? 0) > 0;
    return PopScope(
      canPop: !holding, // 倒數時只留「按錯了」和「立刻通知」，不會不清楚離開後有沒有送出
      child: Scaffold(
        appBar: pageBar(context, '急件', close: '關閉', canLeave: !holding, color: PawColors.danger),
        body: SafeArea(
          bottom: false, // 內容一路到螢幕底，不會被切一條線
          child: ListView(
            padding: EdgeInsets.fromLTRB(16, 16, 16, 24 + MediaQuery.paddingOf(context).bottom),
            children: [
              if (holding) _Hold(center) else _NoticeStatus(center),
              const SizedBox(height: 14),
              if (center.mine != null && !holding) ...[_WhichDog(center), const SizedBox(height: 14)],
              _Nearest(first, places, second: holding || _callDutyFirst(center.mine)),
              if (center.mine != null) ...[const SizedBox(height: 14), _More(center)],
              const SizedBox(height: 24),
              const Text('其他醫院', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
              const SizedBox(height: 10),
              for (final h in rest) Padding(padding: const EdgeInsets.only(bottom: 10), child: _OtherHospital(h, places)),
              const SizedBox(height: 14),
              const VetDisclaimer(),
            ],
          ),
        ),
      ),
    );
  }
}

/// 送醫由帶班者決定，所以在他回應之前，都先打給他。
bool _callDutyFirst(Emergency? e) => e?.ackedBy == null;

/// 示範模式不真的撥號。正式版要在這裡接上撥號。
Future<void> _dial(BuildContext context, String name, String phone) {
  EmergencyScope.read(context).confirm(); // 會撥電話就不是誤觸
  return showAlert<void>(context, title: '示範：會撥給 $name', text: '$phone\n這是示範，沒有真的撥出去。', actions: const [('知道了', null, false)]);
}

/// 收回後離開急件頁，並說清楚帶班者知道了什麼。
void _withdraw(BuildContext context, EmergencyCenter center) {
  final told = center.mine!.hold == 0;
  final navigator = Navigator.of(context);
  center.withdraw();
  navigator.pop();
  showToast(navigator, told ? '好，會告訴帶班者是按錯了' : '已取消，沒有通知帶班者');
}

/// 剛按下的 3 秒。誤觸可以取消，下面的醫院和撥號照常能用。
class _Hold extends StatelessWidget {
  const _Hold(this.center);
  final EmergencyCenter center;

  @override
  Widget build(BuildContext context) {
    final left = center.mine!.hold;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: const BoxDecoration(color: PawColors.dangerTint, borderRadius: pawRadius),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 12,
        children: [
          MergeSemantics(
            child: Row(
              spacing: 14,
              children: [
                SizedBox.square(
                  dimension: 56,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      TweenAnimationBuilder(
                        tween: Tween(begin: 1.0, end: (left - 1) / holdSeconds),
                        duration: const Duration(seconds: 1),
                        builder: (_, v, _) => CircularProgressIndicator(
                          value: v,
                          strokeWidth: 6,
                          strokeCap: StrokeCap.round,
                          color: PawColors.danger,
                          backgroundColor: Colors.white,
                        ),
                      ),
                      Center(
                        child: Text(
                          '$left',
                          textScaler: TextScaler.noScaling,
                          style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800, color: PawColors.danger),
                        ),
                      ),
                    ],
                  ),
                ),
                const Expanded(
                  child: Text('秒後通知帶班者', style: TextStyle(fontSize: 21, fontWeight: FontWeight.w800)),
                ),
              ],
            ),
          ),
          OutlinedButton(
            style: OutlinedButton.styleFrom(backgroundColor: Colors.white, foregroundColor: PawColors.ink, minimumSize: const Size(64, 60)),
            onPressed: () => _withdraw(context, center),
            child: const Text('按錯了，取消', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: PawColors.danger, minimumSize: const Size(64, 60)),
            onPressed: center.confirm,
            child: const Text('立刻通知', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
  }
}

/// 帶班者收到了沒。沒收到時，旁邊就是值班電話。
class _NoticeStatus extends StatelessWidget {
  const _NoticeStatus(this.center);
  final EmergencyCenter center;

  @override
  Widget build(BuildContext context) {
    final e = center.mine;
    final (icon, text, color, ink) = switch (e) {
      null => (CupertinoIcons.person_crop_circle_badge_xmark, '還沒選名字，沒有通知帶班者。請打電話給他。', PawColors.lemon, PawColors.ink),
      Emergency(ackedBy: final who?) => (CupertinoIcons.checkmark_circle_fill, '$who已收到', PawColors.mint, PawColors.ink),
      Emergency(delivered: false, failed: true) => (
        CupertinoIcons.wifi_slash,
        '帶班者還沒收到，請打電話給他。\n連上網路會自動補送。',
        PawColors.dangerTint,
        PawColors.danger,
      ),
      Emergency(late: true) => (CupertinoIcons.phone_down_fill, '帶班者還沒回應，請打電話給他。', PawColors.dangerTint, PawColors.danger),
      Emergency(delivered: true) => (CupertinoIcons.paperplane_fill, '已通知帶班者，等候回應', PawColors.blue, PawColors.ink),
      _ => (CupertinoIcons.paperplane, '正在通知帶班者…', PawColors.blue, PawColors.ink),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        NoticeBar(icon: icon, text: text, color: color, textColor: ink),
        if (e?.ackedBy == null) ...[
          const SizedBox(height: 10),
          _CallButton('打給帶班者', strong: true, onPressed: () => _dial(context, '帶班者（收容所值班電話）', center.places.dutyPhone)),
        ],
        if (e != null && e.canWithdraw)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: OutlinedButton(
              style: OutlinedButton.styleFrom(foregroundColor: PawColors.ink, minimumSize: const Size(64, 50)),
              onPressed: () => _askWithdraw(context, center),
              child: const Text('按錯了，不是急件', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
            ),
          ),
      ],
    );
  }
}

/// 已經通知過，要再問一次：把真的急件收回，比誤觸嚴重。
Future<void> _askWithdraw(BuildContext context, EmergencyCenter center) async {
  final yes = await showAlert(
    context,
    title: '確定是按錯了？',
    text: '帶班者會看到「按錯了」，不會再處理這一筆。',
    actions: const [('是，按錯了', true, true), ('保留急件', false, false)],
  );
  if (yes == true && context.mounted && (center.mine?.canWithdraw ?? false)) _withdraw(context, center);
}

String _hours(NearHospital h) => switch (h) {
  (hospital: Hospital(is24h: true), open: _, km: _) => '24 小時',
  (hospital: final x, open: true, km: _) => '營業中，到 ${x.close}',
  _ => '休息中',
};

/// 同一時間只有一個電話按鈕是實心的，不用想先打哪一支。
class _CallButton extends StatelessWidget {
  const _CallButton(this.label, {required this.strong, required this.onPressed});
  final String label;
  final bool strong;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => FilledButton.icon(
    style: FilledButton.styleFrom(
      backgroundColor: strong ? PawColors.danger : Colors.white,
      foregroundColor: strong ? Colors.white : PawColors.danger,
      side: strong ? null : const BorderSide(color: PawColors.danger, width: 1.5),
      minimumSize: Size(64, strong ? 68 : 54),
    ),
    onPressed: onPressed,
    icon: Icon(CupertinoIcons.phone_fill, size: strong ? 28 : 22),
    label: Text(
      label,
      style: TextStyle(fontSize: strong ? 22 : 18, fontWeight: FontWeight.w800),
    ),
  );
}

class _Nearest extends StatelessWidget {
  const _Nearest(this.near, this.places, {required this.second});
  final NearHospital near;
  final Places places;

  /// 要先找帶班者，醫院排第二。
  final bool second;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(20),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: pawRadius,
      border: Border.all(color: PawColors.danger, width: 2),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          near.open ? '最近、現在有開的動物醫院' : '現在都休息中，這家最近',
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: PawColors.danger),
        ),
        const SizedBox(height: 4),
        Text(near.hospital.name, style: const TextStyle(fontSize: 26, height: 1.25, fontWeight: FontWeight.w800)),
        const SizedBox(height: 4),
        Text('直線 ${near.km.toStringAsFixed(1)} 公里・${_hours(near)}', style: const TextStyle(fontSize: 17)),
        const SizedBox(height: 10),
        Text(second ? '先問過帶班者再送醫；找不到他，就直接打給醫院' : '送醫前請先和帶班者確認', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
        const SizedBox(height: 10),
        _CallButton('打給醫院', strong: !second, onPressed: () => _dial(context, near.hospital.name, near.hospital.phone)),
      ],
    ),
  );
}

class _OtherHospital extends StatelessWidget {
  const _OtherHospital(this.near, this.places);
  final NearHospital near;
  final Places places;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(18, 14, 12, 14),
    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(18)),
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(near.hospital.name, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              const SizedBox(height: 2),
              Text(
                '直線 ${near.km.toStringAsFixed(1)} 公里・${_hours(near)}',
                style: TextStyle(fontSize: 15, color: near.open ? PawColors.ink : PawColors.muted),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        IconButton.filled(
          style: IconButton.styleFrom(
            backgroundColor: near.open ? PawColors.danger : PawColors.canvas,
            foregroundColor: near.open ? Colors.white : PawColors.muted,
            fixedSize: const Size(56, 56),
          ),
          tooltip: '打給${near.hospital.name}',
          onPressed: () => _dial(context, near.hospital.name, near.hospital.phone),
          icon: const Icon(CupertinoIcons.phone_fill),
        ),
      ],
    ),
  );
}

/// 選狗不擋撥號。選了才會暫停那隻狗，避免暫停錯。
class _WhichDog extends StatefulWidget {
  const _WhichDog(this.center);
  final EmergencyCenter center;

  @override
  State<_WhichDog> createState() => _WhichDogState();
}

class _WhichDogState extends State<_WhichDog> {
  bool _another = false;
  String _query = '';
  bool _all = false; // 先列今天自己帶的，醫院才不會被推到下面

  @override
  Widget build(BuildContext context) {
    final center = widget.center;
    final e = center.mine!;
    final dog = center.places.dogs.where((d) => d.id == e.dogId).firstOrNull;
    if (e.dogId != null && !_another) {
      return Container(
        padding: const EdgeInsets.all(16),
        decoration: const BoxDecoration(color: Colors.white, borderRadius: pawRadius),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                _Face(e.dogId!, size: 64),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (dog != null) DogName(dog, size: 24),
                      Text(e.unsent ? '連上網路後會暫停出門' : '已先暫停出門', style: const TextStyle(fontSize: 17)),
                    ],
                  ),
                ),
              ],
            ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                onPressed: () => setState(() => _another = true),
                child: const Text('選錯了，或還有另一隻', style: TextStyle(fontSize: 16)),
              ),
            ),
          ],
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(_another ? '是哪一隻？' : '是哪一隻？不確定就先不選', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
        if (_another)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text('會再通報一筆。${dog?.name ?? '前一隻'}要等獸醫看過才能出門。', style: const TextStyle(fontSize: 16, color: PawColors.muted)),
          ),
        const SizedBox(height: 10),
        if (_all && center.dogs.length > 20) ...[
          CupertinoSearchTextField(
            placeholder: '找狗：名字、籠位或編號',
            style: const TextStyle(fontSize: 17, color: PawColors.ink),
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 13),
            onChanged: (q) => setState(() => _query = q),
          ),
          const SizedBox(height: 10),
        ],
        LayoutBuilder(
          builder: (_, box) => Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              for (final d
                  in !_all || (center.dogs.length > 20 && _query.isEmpty)
                      ? center.dogs.take(4) // 狗很多時先打字找，醫院才不會被推到下面
                      : center.dogs.where((d) => d.matches(_query)).take(center.dogs.length > 20 ? 6 : 20))
                if (d.id != e.dogId)
                  SizedBox(
                    width: (box.maxWidth - 10) / 2, // 兩欄，緊急時少滑一點
                    child: Material(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(16),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: () {
                          center.chooseDog(d.id);
                          setState(() => _another = false);
                        },
                        child: Padding(
                          padding: const EdgeInsets.all(8),
                          child: Row(
                            children: [
                              _Face(d.id, size: 40),
                              const SizedBox(width: 8),
                              Expanded(child: DogName(d)),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
            ],
          ),
        ),
        if (!_all && center.dogs.length > 4)
          TextButton(
            style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
            onPressed: () => setState(() => _all = true),
            child: const Text('是別隻', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
          ),
      ],
    );
  }
}

class _Face extends StatelessWidget {
  const _Face(this.id, {required this.size});
  final int id;
  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    padding: const EdgeInsets.only(top: 4),
    decoration: BoxDecoration(color: PawColors.tileFor(id), borderRadius: BorderRadius.circular(14)),
    child: FittedBox(
      alignment: Alignment.bottomCenter,
      child: DogAvatar(id: id),
    ),
  );
}

/// 補說一句。通知送到之後才能補，才知道要接到哪一筆。
class _More extends StatelessWidget {
  const _More(this.center);
  final EmergencyCenter center;

  @override
  Widget build(BuildContext context) {
    final e = center.mine!;
    if (!e.delivered) {
      return Text(
        e.hold > 0 ? '通知送出後，可以再補充狀況' : '連上網路後，可以再補充狀況',
        textAlign: TextAlign.center,
        style: const TextStyle(fontSize: 17, color: PawColors.muted),
      );
    }
    return FilledButton.icon(
      style: FilledButton.styleFrom(backgroundColor: PawColors.tint, foregroundColor: PawColors.primary),
      onPressed: () => Navigator.of(context).push(
        raised(
          ReportPage(
            api: center.api,
            user: center.user!,
            voice: VoiceScope.of(context),
            dog: center.places.dogs.where((d) => d.id == e.dogId).firstOrNull,
            emergencyId: e.id,
          ),
        ),
      ),
      icon: const Icon(CupertinoIcons.mic_fill, size: 26),
      label: Text('補充狀況給帶班者', style: const TextStyle(fontSize: 18)),
    );
  }
}
