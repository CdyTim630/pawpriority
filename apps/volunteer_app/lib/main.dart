import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:paw_core/paw_core.dart';

import 'device_store.dart';
import 'emergency_center.dart';
import 'emergency_page.dart';
import 'home_page.dart';
import 'photo_page.dart';
import 'report_outbox.dart';
import 'voice.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final store = await PhoneStore.open();
  final bundled = Places.fromJson(jsonDecode(await rootBundle.loadString('assets/places.json')) as Map<String, dynamic>);
  runApp(VolunteerApp(api: PawApi(), store: store, bundled: bundled));
}

class VolunteerApp extends StatefulWidget {
  const VolunteerApp({
    super.key,
    required this.api,
    required this.store,
    required this.bundled,
    this.voice = MicRecorder.new,
    this.takePhoto = phonePhoto,
  });
  final PawApi api;
  final DeviceStore store;

  /// 第一次打開就沒網路時用的醫院名單。
  final Places bundled;

  /// 測試時換成假的麥克風。
  final VoiceRecorder Function() voice;

  /// 測試時換成假的相機。
  final TakePhoto takePhoto;

  @override
  State<VolunteerApp> createState() => _VolunteerAppState();
}

class _VolunteerAppState extends State<VolunteerApp> {
  late final _center = EmergencyCenter(api: widget.api, store: widget.store, bundled: widget.bundled);
  late final _outbox = ReportOutbox(api: widget.api, store: widget.store);
  final _navigator = GlobalKey<NavigatorState>();

  @override
  void initState() {
    super.initState();
    _outbox; // 一打開 App 就補送，不等選好名字
  }

  @override
  void dispose() {
    _outbox.dispose();
    _center.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PawApp(
    title: 'PawPriority 志工',
    ios: true,
    navigatorKey: _navigator,
    builder: (_, child) => EmergencyScope(
      center: _center,
      child: OutboxScope(
        outbox: _outbox,
        child: EmergencyButtonLayer(navigator: _navigator, voice: widget.voice, child: child),
      ),
    ),
    home: IdentityPage(
      api: widget.api,
      roles: const {Role.volunteer},
      subtitle: '選自己的名字，開始今天的照顧',
      onUser: (u) => _center.user = u,
      homeBuilder: (user) => HomePage(api: widget.api, user: user, voice: widget.voice, takePhoto: widget.takePhoto),
    ),
  );
}
