import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:paw_core/paw_core.dart';

import 'body_picker.dart';
import 'client_id.dart';
import 'emergency_center.dart';
import 'ios.dart';
import 'kept_report.dart';
import 'report_outbox.dart';
import 'tasks_page.dart';
import 'report_result.dart';

/// 拍一張或從相簿選一張；null 是取消。
typedef TakePhoto = Future<Uint8List?> Function({required bool camera});

Future<Uint8List?> phonePhoto({required bool camera}) async {
  final file = await ImagePicker().pickImage(
    source: camera ? ImageSource.camera : ImageSource.gallery,
    maxWidth: 1600,
    maxHeight: 1600,
    imageQuality: 85,
    requestFullMetadata: false, // 不需要拍攝地點，也就不用要整個相簿的權限
  );
  return file?.readAsBytes();
}

/// 要拍什麼。
enum PhotoOf {
  stool('拍便便'),
  wound('拍傷口');

  const PhotoOf(this.title);
  final String title;
}

/// 拍便便：拍一張 → 回答是不是稀的 → 送出。怎麼處理看志工的回答，AI 判分只是輔助。
/// 拍傷口：拍一張 → 點部位、選大小 → 送出。AI 不看，照片給獸醫。
class PhotoPage extends StatefulWidget {
  const PhotoPage({super.key, required this.api, required this.user, required this.dog, required this.of, required this.take});
  final PawApi api;
  final PawUser user;
  final Animal dog;
  final PhotoOf of;
  final TakePhoto take;

  @override
  State<PhotoPage> createState() => _PhotoPageState();
}

class _PhotoPageState extends State<PhotoPage> {
  late final ReportOutbox _outbox = OutboxScope.read(context);
  List<({String id, String label})> _samples = const [];
  Uint8List? _photo;
  Loose? _loose;
  WoundPart? _part;
  WoundSize? _size;
  bool _busy = false;
  String? _message;
  int? _reportId;
  SavedReport? _saved;

  // 送出失敗後重送要用同一個編號，才不會變成兩筆
  String? _clientId;

  bool get _wound => widget.of == PhotoOf.wound;
  bool get _answered => _wound ? _part != null && _size != null : _loose != null;

  @override
  void initState() {
    super.initState();
    _outbox; // 離開這一頁之後才失敗，也要存得進去
    if (EmergencyScope.read(context).places.demoMode) _findSamples();
  }

  Future<void> _findSamples() async {
    try {
      final got = await (_wound ? widget.api.woundSamples() : widget.api.stoolSamples());
      if (mounted) setState(() => _samples = got);
    } on ApiException {
      // 沒有示範照片，還是可以拍
    }
  }

  Future<void> _get(Future<Uint8List?> Function() from) async {
    setState(() {
      _busy = true;
      _message = null;
    });
    Uint8List? got;
    String? problem;
    try {
      got = await from();
    } on ApiException catch (e) {
      problem = e.message;
    } on PlatformException catch (e) {
      problem = e.code.contains('denied') ? '還沒有允許使用。請到「設定」打開 PawPriority 的相機和照片。' : '這支手機現在不能拍照，請從相簿選一張。';
    } on Object {
      problem = '沒有拿到照片，請再試一次。';
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _message = problem;
      if (got != null) {
        _photo = got;
        _loose = null;
        _part = null;
        _size = null;
        _clientId = null;
      }
    });
  }

  /// 改了答案就是另一筆，不能沿用同一個編號。
  void _pick({Loose? loose, WoundPart? part, WoundSize? size}) => setState(() {
    final before = (_loose, _part, _size);
    _loose = loose ?? _loose;
    _part = part ?? _part;
    _size = size ?? _size;
    if (before != (_loose, _part, _size)) _clientId = null;
  });

  Future<void> _send() async {
    final photo = _photo!;
    final clientId = _clientId ??= newClientId();
    final r = _wound ? _saveAs(clientId, wound: (part: _part!, size: _size!)) : _saveAs(clientId, loose: _loose!);
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final id = r.wound == null
          ? await widget.api.sendStoolPhoto(r.userId, clientId: clientId, animalId: widget.dog.id, loose: r.loose!, photo: photo)
          : await widget.api.sendWoundPhoto(r.userId, clientId: clientId, animalId: widget.dog.id, wound: r.wound!, photo: photo);
      if (mounted) setState(() => _reportId = id);
    } on ApiException catch (e) {
      // 伺服器說不行，要重拍才會過；其他情況先存起來自動補送
      if (e.status != null && e.status! < 500) {
        if (mounted) setState(() => _message = '還沒送出。${e.message}');
      } else {
        await _keep(r, photo);
      }
    }
    if (mounted) setState(() => _busy = false);
  }

  SavedReport _saveAs(String clientId, {Loose? loose, Wound? wound}) => SavedReport(
    clientId: clientId,
    userId: widget.user.id,
    text: wound == null ? loose!.reportText : woundText(wound),
    dogId: widget.dog.id,
    loose: loose,
    wound: wound,
  );

  Future<void> _keep(SavedReport r, Uint8List photo) async {
    try {
      await _outbox.add(r, file: photo);
      if (mounted) setState(() => _saved = r);
    } on Object {
      if (mounted) setState(() => _message = '沒有網路，手機也存不進去。請直接告訴帶班者。');
    }
  }

  void _again() => setState(() {
    _photo = _loose = _part = _size = _reportId = _saved = _clientId = _message = null;
  });

  @override
  Widget build(BuildContext context) {
    final id = _reportId;
    return Scaffold(
      appBar: pageBar(
        context,
        _saved != null
            ? '先存在手機裡'
            : id != null
            ? '已送出'
            : widget.of.title,
        close: _saved == null && id == null ? '取消' : '關閉',
      ),
      body: SafeArea(
        child: _saved != null
            ? KeptReport(
                _saved!,
                again: '再拍一張',
                askDanger: true,
                onAgain: _again,
                onOpen: (id) => setState(() {
                  _saved = null;
                  _reportId = id;
                }),
              )
            : id != null
            ? ReportResultView(api: widget.api, user: widget.user, reportId: id, inEmergency: false, again: '再拍一張', onAgain: _again)
            : _photo == null
            ? _choose()
            : _ask(_photo!),
      ),
    );
  }

  Widget _who() => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: Row(
      children: [
        Container(
          width: 48,
          height: 48,
          padding: const EdgeInsets.only(top: 4),
          decoration: BoxDecoration(color: PawColors.tileFor(widget.dog.id), borderRadius: BorderRadius.circular(14)),
          child: FittedBox(
            alignment: Alignment.bottomCenter,
            child: DogAvatar(id: widget.dog.id),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(child: DogName(widget.dog, size: 20)),
      ],
    ),
  );

  Widget _problem() => _message == null
      ? const SizedBox.shrink()
      : Padding(
          padding: const EdgeInsets.only(bottom: 14),
          child: NoticeBar(icon: CupertinoIcons.info_circle, text: _message!),
        );

  Widget _choose() => ListView(
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
    children: [
      _who(),
      _problem(),
      if (_wound) ...[
        const NoticeBar(
          icon: CupertinoIcons.staroflife_fill,
          color: PawColors.dangerTint,
          textColor: PawColors.danger,
          text: '一直流血、站不起來：不用拍，直接按右上角急件',
        ),
        const SizedBox(height: 6),
        const CareLine(CupertinoIcons.viewfinder, '靠近一點，拍到整個傷口'),
        const CareLine(CupertinoIcons.hand_raised, '不要碰傷口。牠會躲就改用說的'),
        const CareLine(CupertinoIcons.eye_slash, '只拍狗，不要拍到人的臉'),
      ] else ...[
        const CareLine(CupertinoIcons.viewfinder, '靠近一點，讓便便在正中間'),
        const CareLine(CupertinoIcons.sun_max, '亮一點、拿穩再拍'),
        const CareLine(CupertinoIcons.eye_slash, '只拍便便，不要拍到人的臉'),
      ],
      const SizedBox(height: 24),
      FilledButton.icon(
        onPressed: _busy ? null : () => _get(() => widget.take(camera: true)),
        icon: const Icon(CupertinoIcons.camera_fill),
        label: const Text('拍照', style: TextStyle(fontSize: 20)),
      ),
      const SizedBox(height: 12),
      OutlinedButton(
        onPressed: _busy ? null : () => _get(() => widget.take(camera: false)),
        child: const Text('從相簿選', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
      ),
      if (_samples.isNotEmpty) ...[
        const SizedBox(height: 28),
        Text(_wound ? '示範模式：用程式畫的圖代替' : '示範模式：沒有實物時，用這幾張代替', style: TextStyle(fontSize: 15, color: PawColors.muted)),
        const SizedBox(height: 10),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            for (final s in _samples)
              CupertinoButton(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                minimumSize: const Size(48, 48),
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                onPressed: _busy ? null : () => _get(() => _wound ? widget.api.woundSample(s.id) : widget.api.stoolSample(s.id)),
                child: Text(s.label, style: const TextStyle(fontSize: 17, color: PawColors.primary)),
              ),
          ],
        ),
      ],
    ],
  );

  Widget _ask(Uint8List photo) => Column(
    children: [
      Expanded(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          children: [
            _who(),
            ClipRRect(
              borderRadius: pawRadius,
              child: Image.memory(
                photo,
                height: _wound ? 170 : 220,
                width: double.infinity,
                fit: BoxFit.cover,
                semanticLabel: '剛才的照片',
                errorBuilder: (_, _, _) => const SizedBox(height: 80, child: Center(child: Text('這張照片打不開，請再拍一張'))),
              ),
            ),
            Align(
              child: CupertinoButton(
                minimumSize: const Size(48, 48),
                onPressed: _busy ? null : _again,
                child: const Text('重拍', style: TextStyle(fontSize: 18)),
              ),
            ),
            _problem(),
            if (_wound)
              ..._askWound()
            else ...[
              const Text('是不是稀的？', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
              const SizedBox(height: 4),
              const Text('看你現場看到的。AI 只看照片，會判錯', style: TextStyle(fontSize: 16, color: PawColors.muted)),
              const SizedBox(height: 12),
              for (final (l, label) in const [(Loose.yes, '是稀的'), (Loose.no, '不是'), (Loose.unsure, '看不出來')])
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: _Choice(
                    label,
                    on: _loose == l,
                    onTap: _busy ? null : () => _pick(loose: l),
                  ),
                ),
            ],
          ],
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
        child: SizedBox(
          width: double.infinity,
          child: FilledButton(
            onPressed: !_answered || _busy ? null : _send,
            child: _busy
                ? const SizedBox.square(dimension: 24, child: CupertinoActivityIndicator(color: Colors.white))
                : const Text('送出', style: TextStyle(fontSize: 20)),
          ),
        ),
      ),
    ],
  );

  List<Widget> _askWound() => [
    const Text('傷在哪裡？', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
    const SizedBox(height: 4),
    const Text('點狗的身體，或按下面的名稱', style: TextStyle(fontSize: 16, color: PawColors.muted)),
    const SizedBox(height: 12),
    Center(
      child: BodyPicker(
        value: _part,
        onPick: _busy ? null : (p) => _pick(part: p),
      ),
    ),
    const SizedBox(height: 28),
    const Text('傷口多大？', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
    const SizedBox(height: 4),
    const Text('介於中間，選大的那個', style: TextStyle(fontSize: 16, color: PawColors.muted)),
    const SizedBox(height: 12),
    for (final s in WoundSize.values)
      Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: _Choice(
          s.label,
          on: _size == s,
          onTap: _busy ? null : () => _pick(size: s),
        ),
      ),
  ];
}

class _Choice extends StatelessWidget {
  const _Choice(this.label, {required this.on, required this.onTap});
  final String label;
  final bool on;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    inMutuallyExclusiveGroup: true,
    checked: on,
    child: CupertinoButton(
      color: on ? PawColors.blue : Colors.white,
      disabledColor: on ? PawColors.blue : Colors.white,
      borderRadius: BorderRadius.circular(16),
      minimumSize: const Size(48, 56),
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
      onPressed: onTap,
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700, color: PawColors.ink),
            ),
          ),
          Icon(on ? CupertinoIcons.checkmark_circle_fill : CupertinoIcons.circle, color: on ? PawColors.primary : PawColors.muted),
        ],
      ),
    ),
  );
}
