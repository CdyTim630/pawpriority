import 'dart:async';
import 'dart:typed_data';

import 'package:record/record.dart';

const _rate = 16000;

/// 按住說話的錄音。聲音只留在記憶體；沒連上時才由 ReportOutbox 存成檔案，聽寫完就刪掉。
abstract class VoiceRecorder {
  /// 沒有麥克風權限時回傳 false。第一次會跳出系統的詢問視窗。
  Future<bool> allowed();
  Future<void> start();

  /// 回傳 16 kHz 單聲道 WAV；沒有錄到聲音時是 null。
  Future<Uint8List?> stop();
  Future<void> cancel();
  Future<void> dispose();
}

class MicRecorder implements VoiceRecorder {
  final _mic = AudioRecorder();
  final _pcm = BytesBuilder(copy: false);
  StreamSubscription<Uint8List>? _sub;
  Completer<void>? _ended;

  @override
  Future<bool> allowed() => _mic.hasPermission();

  @override
  Future<void> start() async {
    _pcm.clear();
    final stream = await _mic.startStream(const RecordConfig(encoder: AudioEncoder.pcm16bits, sampleRate: _rate, numChannels: 1));
    final ended = _ended = Completer<void>();
    void end([Object? _]) {
      if (!ended.isCompleted) ended.complete();
    }

    _sub = stream.listen(_pcm.add, onDone: end, onError: end);
  }

  @override
  Future<Uint8List?> stop() async {
    await _mic.stop();
    // 最後一小段聲音可能還在路上
    await _ended?.future.timeout(const Duration(milliseconds: 500), onTimeout: () {});
    await _sub?.cancel();
    final pcm = _pcm.takeBytes();
    return pcm.isEmpty ? null : wavOf(pcm);
  }

  @override
  Future<void> cancel() async {
    await _mic.cancel();
    await _sub?.cancel();
    _pcm.clear();
  }

  @override
  Future<void> dispose() async {
    await _sub?.cancel();
    await _mic.dispose();
  }
}

/// 在 16-bit PCM 前面加上 WAV 檔頭。
Uint8List wavOf(Uint8List pcm) {
  final head = ByteData(44);
  void tag(int at, String s) {
    for (var i = 0; i < s.length; i++) {
      head.setUint8(at + i, s.codeUnitAt(i));
    }
  }

  tag(0, 'RIFF');
  head.setUint32(4, 36 + pcm.length, Endian.little);
  tag(8, 'WAVEfmt ');
  head
    ..setUint32(16, 16, Endian.little)
    ..setUint16(20, 1, Endian.little)
    ..setUint16(22, 1, Endian.little)
    ..setUint32(24, _rate, Endian.little)
    ..setUint32(28, _rate * 2, Endian.little)
    ..setUint16(32, 2, Endian.little)
    ..setUint16(34, 16, Endian.little);
  tag(36, 'data');
  head.setUint32(40, pcm.length, Endian.little);
  return Uint8List.fromList([...head.buffer.asUint8List(), ...pcm]);
}
