import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:paw_core/paw_core.dart';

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

/// 拍便便：拍一張 → 回答是不是稀的 → 送出。怎麼處理看志工的回答，AI 判分只是輔助。
class PhotoPage extends StatefulWidget {
  const PhotoPage({super.key, required this.api, required this.user, required this.dog, required this.take});
  final PawApi api;
  final PawUser user;
  final Animal dog;
  final TakePhoto take;

  @override
  State<PhotoPage> createState() => _PhotoPageState();
}

class _PhotoPageState extends State<PhotoPage> {
  late final ReportOutbox _outbox = OutboxScope.read(context);
  List<({String id, String label})> _samples = const [];
  Uint8List? _photo;
  Loose? _loose;
  bool _busy = false;
  String? _message;
  int? _reportId;
  SavedReport? _saved;

  // 送出失敗後重送要用同一個編號，才不會變成兩筆
  String? _clientId;

  @override
  void initState() {
    super.initState();
    _outbox; // 離開這一頁之後才失敗，也要存得進去
    if (EmergencyScope.read(context).places.demoMode) _findSamples();
  }

  Future<void> _findSamples() async {
    try {
      final got = await widget.api.stoolSamples();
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
        _clientId = null;
      }
    });
  }

  void _pick(Loose l) => setState(() {
    if (_loose != l) _clientId = null;
    _loose = l;
  });

  Future<void> _send() async {
    final photo = _photo!, loose = _loose!;
    final clientId = _clientId ??= newClientId();
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final id = await widget.api.sendStoolPhoto(widget.user.id, clientId: clientId, animalId: widget.dog.id, loose: loose, photo: photo);
      if (mounted) setState(() => _reportId = id);
    } on ApiException catch (e) {
      // 伺服器說不行，要重拍才會過；其他情況先存起來自動補送
      if (e.status != null && e.status! < 500) {
        if (mounted) setState(() => _message = '還沒送出。${e.message}');
      } else {
        await _keep(clientId, loose, photo);
      }
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _keep(String clientId, Loose loose, Uint8List photo) async {
    final r = SavedReport(clientId: clientId, userId: widget.user.id, text: loose.reportText, dogId: widget.dog.id, loose: loose);
    try {
      await _outbox.add(r, file: photo);
      if (mounted) setState(() => _saved = r);
    } on Object {
      if (mounted) setState(() => _message = '沒有網路，手機也存不進去。請直接告訴帶班者。');
    }
  }

  void _again() => setState(() {
    _photo = _loose = _reportId = _saved = _clientId = _message = null;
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
            : '拍便便',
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
      const CareLine(CupertinoIcons.viewfinder, '靠近一點，讓便便在正中間'),
      const CareLine(CupertinoIcons.sun_max, '亮一點、拿穩再拍'),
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
        const Text('示範模式：沒有實物時，用這幾張代替', style: TextStyle(fontSize: 15, color: PawColors.muted)),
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
                onPressed: _busy ? null : () => _get(() => widget.api.stoolSample(s.id)),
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
                height: 220,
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
            const Text('是不是稀的？', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
            const SizedBox(height: 4),
            const Text('看你現場看到的。AI 只看照片，會判錯', style: TextStyle(fontSize: 16, color: PawColors.muted)),
            const SizedBox(height: 12),
            for (final (l, label) in const [(Loose.yes, '是稀的'), (Loose.no, '不是'), (Loose.unsure, '看不出來')])
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: _Choice(label, on: _loose == l, onTap: _busy ? null : () => _pick(l)),
              ),
          ],
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
        child: SizedBox(
          width: double.infinity,
          child: FilledButton(
            onPressed: _loose == null || _busy ? null : _send,
            child: _busy
                ? const SizedBox.square(dimension: 24, child: CupertinoActivityIndicator(color: Colors.white))
                : const Text('送出', style: TextStyle(fontSize: 20)),
          ),
        ),
      ),
    ],
  );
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
