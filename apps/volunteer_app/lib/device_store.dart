import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 存在手機裡的小資料：醫院名單、還沒送到的急件和回報。
abstract class DeviceStore {
  String? read(String key);
  Future<void> write(String key, String value);

  /// 還沒送出的錄音，一段一個檔案。存不進去時會丟出錯誤。
  Future<void> saveSound(String name, Uint8List wav);
  Future<Uint8List?> sound(String name);

  /// 只留這些錄音，其他刪掉。
  Future<void> keepSounds(Set<String> names);
}

class PhoneStore implements DeviceStore {
  PhoneStore._(this._prefs);
  final SharedPreferencesWithCache _prefs;

  static Future<DeviceStore> open() async {
    try {
      return PhoneStore._(await SharedPreferencesWithCache.create(cacheOptions: const SharedPreferencesWithCacheOptions()));
    } on Object {
      return MemoryStore(); // 存不了也要能打開 App
    }
  }

  @override
  String? read(String key) => _prefs.getString(key);

  @override
  Future<void> write(String key, String value) => _prefs.setString(key, value);

  /// 路徑每次重查：iOS 更新 App 後資料夾會換位置。
  static Future<Directory> _folder() async => Directory('${(await getApplicationSupportDirectory()).path}/unsent').create(recursive: true);

  @override
  Future<void> saveSound(String name, Uint8List wav) async => File('${(await _folder()).path}/$name.wav').writeAsBytes(wav, flush: true);

  @override
  Future<Uint8List?> sound(String name) async {
    final f = File('${(await _folder()).path}/$name.wav');
    return await f.exists() ? f.readAsBytes() : null;
  }

  @override
  Future<void> keepSounds(Set<String> names) async {
    await for (final f in (await _folder()).list()) {
      if (!names.contains(f.uri.pathSegments.last.replaceAll('.wav', ''))) await f.delete();
    }
  }
}

class MemoryStore implements DeviceStore {
  final data = <String, String>{};
  final sounds = <String, Uint8List>{};

  @override
  String? read(String key) => data[key];

  @override
  Future<void> write(String key, String value) async => data[key] = value;

  @override
  Future<void> saveSound(String name, Uint8List wav) async => sounds[name] = wav;

  @override
  Future<Uint8List?> sound(String name) async => sounds[name];

  @override
  Future<void> keepSounds(Set<String> names) async => sounds.removeWhere((k, _) => !names.contains(k));
}
