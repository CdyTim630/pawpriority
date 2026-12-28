import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:paw_core/paw_core.dart';

import 'client_id.dart';
import 'emergency_center.dart';
import 'emergency_page.dart';
import 'ios.dart';
import 'outbox_page.dart';
import 'report_outbox.dart';
import 'report_result.dart';
import 'voice.dart';

const _maxRecord = Duration(seconds: 60);
const _minRecord = Duration(milliseconds: 500);
const _quickTap = Duration(milliseconds: 350);

/// 說話回報：按住說話 → 看文字、可以改 → 送出 → 看 AI 聽成什麼。
class ReportPage extends StatefulWidget {
  const ReportPage({super.key, required this.api, required this.user, required this.voice, this.dog, this.emergencyId, this.sentId});
  final PawApi api;
  final PawUser user;
  final VoiceRecorder Function() voice;

  /// 志工目前帶的狗。句子裡只說「牠」時才會用到。
  final Animal? dog;

  /// 正在補充哪一筆急件；null 是一般回報。
  final int? emergencyId;

  /// 已經補送的回報，直接看結果。
  final int? sentId;

  @override
  State<ReportPage> createState() => _ReportPageState();
}

enum _Mic { idle, starting, recording, hearing }

class _ReportPageState extends State<ReportPage> with WidgetsBindingObserver {
  late final VoiceRecorder _voice = widget.voice();
  final _text = TextEditingController();
  final _focus = FocusNode();
  final _scroll = ScrollController();
  final _watch = Stopwatch();
  Timer? _tick;

  _Mic _mic = _Mic.idle;
  bool _held = false;

  /// 點一下就放開的人：繼續錄，再點一下才結束。
  bool _latched = false;
  final _touch = Stopwatch();
  bool _sending = false;
  String? _message;
  late int? _reportId = widget.sentId;

  /// 沒連上，先存在手機裡的這一則。
  SavedReport? _saved;
  late final ReportOutbox _outbox = OutboxScope.read(context);

  // 送出失敗後重送要用同一個編號，才不會變成兩筆；文字改過就是新的一筆
  String? _clientId;
  String? _clientText;

  bool _mockAi = false;
  List<String> _samples = const [];

  int get _me => widget.user.id;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _outbox; // 離開這一頁之後才失敗，也要存得進去
    _text.addListener(() => setState(() {}));
    _prepare();
  }

  Future<void> _prepare() async {
    try {
      final b = await widget.api.bootstrap(_me);
      final samples = b.mockAi ? await widget.api.demoUtterances() : const <String>[];
      if (mounted) {
        setState(() {
          _mockAi = b.mockAi;
          _samples = samples;
        });
      }
    } on ApiException {
      // 讀不到也能打字；送出時會再說明連線問題
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) _drop();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _tick?.cancel();
    if (_mic == _Mic.recording) _voice.cancel().ignore();
    _voice.dispose().ignore();
    _text.dispose();
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  // --- 錄音 ---
  Future<void> _press() async {
    if (_mic != _Mic.idle || _sending) return;
    _focus.unfocus();
    _held = true;
    setState(() {
      _mic = _Mic.starting;
      _message = null;
    });
    try {
      if (!await _voice.allowed()) return _idle('沒有麥克風權限。可以改用打字，或到手機的設定裡打開。');
      if (!_held) return _idle('可以開始了，按住再說一次。'); // 剛才放開去按系統的詢問視窗
      await _voice.start();
    } on Object {
      return _idle('麥克風打不開，請改用打字。');
    }
    if (!mounted) return;
    _watch
      ..reset()
      ..start();
    setState(() => _mic = _Mic.recording);
    _tick = Timer.periodic(const Duration(milliseconds: 250), (_) {
      if (_watch.elapsed >= _maxRecord) {
        _release();
      } else {
        setState(() {});
      }
    });
    if (!_held) await _release();
  }

  void _down() {
    if (_mic == _Mic.recording && _latched) {
      _release();
    } else {
      _touch
        ..reset()
        ..start();
      _press();
    }
  }

  void _up() {
    if (_latched) return;
    if (_mic == _Mic.recording && _touch.elapsed < _quickTap) {
      setState(() => _latched = true);
    } else {
      _release();
    }
  }

  Future<void> _release() async {
    _held = _latched = false;
    if (_mic != _Mic.recording) return;
    _tick?.cancel();
    _watch.stop();
    setState(() => _mic = _Mic.hearing);
    try {
      final wav = await _voice.stop();
      if (_watch.elapsed < _minRecord || wav == null) return _idle('太短了，請再說一次。');
      await _hear(wav);
    } on ApiException catch (e) {
      _idle(e.message);
    } on Object {
      _idle('沒有錄成功，請再試一次或改用打字。');
    }
  }

  Future<void> _hear(Uint8List wav) async {
    final before = _text.text.trim();
    final String heard;
    try {
      heard = await widget.api.transcribe(_me, wav);
    } on ApiException catch (e) {
      if (e.status != null) rethrow; // 連得上但聽不了，請志工改用打字
      return _keep(before, wav: wav);
    }
    if (!mounted) return;
    _text.text = joinHeard(before, heard);
    _idle(heard.contains('聽不清楚') ? '有些地方聽不清楚，請改一下再送出。' : null);
  }

  /// 沒連上：存在手機裡，連上後自動補送。
  Future<void> _keep(String text, {Uint8List? wav, String? clientId}) async {
    final r = SavedReport(
      clientId: clientId ?? newClientId(),
      userId: _me,
      text: text,
      seconds: wav == null ? null : _watch.elapsed.inSeconds.clamp(1, _maxRecord.inSeconds),
      dogId: widget.dog?.id,
      emergencyId: widget.emergencyId,
    );
    try {
      await _outbox.add(r, wav: wav);
    } on Object {
      return _idle('沒有網路，手機也存不進去。請直接告訴帶班者。');
    }
    if (mounted) setState(() => _saved = r);
    _idle();
  }

  void _drop() {
    _held = _latched = false;
    if (_mic != _Mic.recording) return;
    _tick?.cancel();
    _voice.cancel().ignore();
    _idle('剛才的錄音中斷了，請再說一次。');
  }

  void _idle([String? message]) {
    if (!mounted) return;
    setState(() {
      _mic = _Mic.idle;
      _message = message;
    });
  }

  // --- 送出 ---
  Future<void> _send() async {
    final text = _text.text.trim();
    if (_clientId == null || _clientText != text) {
      _clientId = newClientId();
      _clientText = text;
    }
    _focus.unfocus();
    setState(() {
      _sending = true;
      _message = null;
    });
    try {
      final id = await widget.api.sendReport(
        _me,
        clientId: _clientId!,
        text: text,
        hintId: widget.dog?.id,
        emergencyId: widget.emergencyId,
      );
      if (mounted) setState(() => _reportId = id);
    } on ApiException catch (e) {
      // 伺服器說不行，改了才會過；其他情況先存起來自動重送
      if (e.status != null && e.status! < 500) {
        if (mounted) setState(() => _message = '還沒送出。${e.message}');
      } else {
        await _keep(text, clientId: _clientId);
      }
    }
    if (mounted) setState(() => _sending = false);
  }

  void _again() => setState(() {
    _reportId = null;
    _saved = null;
    _clientId = null;
    _text.clear();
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
            : widget.emergencyId == null
            ? '說話回報'
            : '補充急件狀況',
        close: _saved == null && id == null ? '取消' : '關閉',
      ),
      body: SafeArea(
        child: _saved != null
            ? _kept(_saved!)
            : id == null
            ? _compose()
            : ReportResultView(api: widget.api, user: widget.user, reportId: id, inEmergency: widget.emergencyId != null, onAgain: _again),
      ),
    );
  }

  Widget _kept(SavedReport r) {
    OutboxScope.watch(context); // 補送成功時跟著更新
    final id = r.reportId;
    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            children: [
              if (id == null) ...[
                const NoticeBar(icon: CupertinoIcons.cloud_upload, text: '現在連不上，連上後會自動補送。可以先去忙。'),
                const SizedBox(height: 14),
              ],
              SavedReportCard(
                r,
                onRemove: () {
                  _outbox.remove(r).ignore();
                  _again();
                },
                onOpen: () {
                  _outbox.remove(r).ignore();
                  setState(() {
                    _saved = null;
                    _reportId = id;
                  });
                },
              ),
              if (id == null && widget.emergencyId == null) ...[
                const SizedBox(height: 24),
                const Text('狗現在有危險嗎？', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
                const SizedBox(height: 4),
                const Text('沒有網路時 AI 沒辦法幫你判斷', style: TextStyle(fontSize: 16, color: PawColors.muted)),
                const SizedBox(height: 12),
                FilledButton.icon(
                  style: FilledButton.styleFrom(backgroundColor: PawColors.danger),
                  onPressed: () {
                    final center = EmergencyScope.read(context)
                      ..raise()
                      ..confirm();
                    showEmergency(Navigator.of(context), center).ignore();
                  },
                  icon: const Icon(CupertinoIcons.staroflife_fill),
                  label: const Text('有危險，按急件', style: TextStyle(fontSize: 19)),
                ),
              ],
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
          child: Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: _again,
                  child: const Text('回報別件事', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('完成', style: TextStyle(fontSize: 18)),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _compose() {
    final dog = widget.dog;
    final ready = _text.text.trim().isNotEmpty && _mic == _Mic.idle && !_sending;
    final typing = MediaQuery.viewInsetsOf(context).bottom > 0; // 鍵盤打開時收起大麥克風，才看得到自己打的字
    return Column(
      children: [
        Expanded(
          child: ListView(
            controller: _scroll,
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            children: [
              if (dog != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 14),
                  child: Row(
                    children: [
                      Container(
                        width: 48,
                        height: 48,
                        padding: const EdgeInsets.only(top: 4),
                        decoration: BoxDecoration(color: PawColors.tileFor(dog.id), borderRadius: BorderRadius.circular(14)),
                        child: FittedBox(
                          alignment: Alignment.bottomCenter,
                          child: DogAvatar(id: dog.id),
                        ),
                      ),
                      const SizedBox(width: 12),
                      const Text('正在看　', style: TextStyle(fontSize: 16, color: PawColors.muted)),
                      Expanded(child: DogName(dog, size: 20)),
                    ],
                  ),
                ),
              TextField(
                controller: _text,
                focusNode: _focus,
                enabled: !_sending && _mic == _Mic.idle,
                minLines: 3,
                maxLines: 6,
                maxLength: 500,
                style: const TextStyle(fontSize: 21, height: 1.45, fontWeight: FontWeight.w600),
                decoration: const InputDecoration(
                  hintText: '說的話會出現在這裡，\n也可以直接打字。',
                  hintStyle: TextStyle(fontSize: 19, color: PawColors.muted, fontWeight: FontWeight.w400),
                  filled: true,
                  fillColor: Colors.white,
                  counterText: '',
                  contentPadding: EdgeInsets.all(20),
                  border: OutlineInputBorder(borderRadius: pawRadius, borderSide: BorderSide.none),
                ),
              ),
              if (_message != null)
                Padding(
                  padding: const EdgeInsets.only(top: 14),
                  child: NoticeBar(icon: CupertinoIcons.info_circle, text: _message!),
                ),
              if (!_mockAi && _text.text.isEmpty && _message == null) ...[
                const SizedBox(height: 22),
                const Text(
                  '可以這樣說',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: PawColors.muted),
                ),
                const SizedBox(height: 10),
                for (final (icon, say) in const [
                  (CupertinoIcons.bandage_fill, '「阿財今天有拉稀」'),
                  (CupertinoIcons.person_2_fill, '「布丁先走，小黑才肯跟上」'),
                  (CupertinoIcons.nosign, '「旺財跟大雄差點打起來」'),
                ])
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Row(
                      spacing: 12,
                      children: [
                        Icon(icon, size: 22, color: PawColors.primary),
                        Expanded(child: Text(say, style: const TextStyle(fontSize: 18))),
                      ],
                    ),
                  ),
              ],
              if (_mockAi) ...[
                const SizedBox(height: 18),
                const Text('示範模式：沒有接語音辨識，挑一句代替錄音', style: TextStyle(fontSize: 15, color: PawColors.muted)),
                const SizedBox(height: 8),
                for (final s in _samples)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Material(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(16),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: () {
                          _text.text = s;
                          _scroll.jumpTo(0);
                        },
                        child: Container(
                          constraints: const BoxConstraints(minHeight: 48),
                          alignment: Alignment.centerLeft,
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                          child: Text(s, style: const TextStyle(fontSize: 17)),
                        ),
                      ),
                    ),
                  ),
              ],
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!_mockAi && typing)
                CupertinoButton(
                  minimumSize: const Size(48, 48),
                  padding: EdgeInsets.zero,
                  onPressed: _focus.unfocus,
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: 6,
                    children: [
                      Icon(CupertinoIcons.mic_fill, size: 20),
                      Text('改用說的', style: TextStyle(fontSize: 17)),
                    ],
                  ),
                )
              else if (!_mockAi) ...[
                _micButton(),
                const SizedBox(height: 16),
              ],
              FilledButton(
                onPressed: ready ? _send : null,
                child: _sending
                    ? const SizedBox.square(dimension: 24, child: CupertinoActivityIndicator(color: Colors.white))
                    : const Text('送出', style: TextStyle(fontSize: 20)),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _micButton() {
    final recording = _mic == _Mic.recording;
    final label = switch (_mic) {
      _Mic.recording => '${_latched ? '再點一下結束' : '放開就結束'}　${_watch.elapsed.inSeconds} 秒',
      _Mic.hearing => '正在聽寫…',
      _ => '按住說話，或點一下開始',
    };
    return Column(
      children: [
        Semantics(
          button: true,
          label: recording ? '結束錄音' : '開始錄音',
          // 螢幕報讀的使用者沒辦法按住，改成點兩下開始、再點兩下結束
          onTap: () => recording ? _release() : _press(),
          excludeSemantics: true,
          child: Listener(
            onPointerDown: (_) => _down(),
            onPointerUp: (_) => _up(),
            onPointerCancel: (_) => _release(),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              width: 112,
              height: 112,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: _mic == _Mic.hearing ? PawColors.sky : PawColors.primary,
                border: Border.all(color: recording ? PawColors.sky : PawColors.blue, width: recording ? 10 : 6),
              ),
              child: _mic == _Mic.hearing
                  ? const CupertinoActivityIndicator(radius: 20, color: Colors.white)
                  : Icon(recording ? CupertinoIcons.waveform : CupertinoIcons.mic_fill, size: 52, color: Colors.white),
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(label, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
      ],
    );
  }
}
