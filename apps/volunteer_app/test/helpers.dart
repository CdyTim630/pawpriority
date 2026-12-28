import 'dart:convert';
import 'dart:io';

import 'package:paw_core/paw_core.dart';

/// App 內建、沒網路時用的醫院名單。
Places bundledPlaces() => Places.fromJson(jsonDecode(File('assets/places.json').readAsStringSync()) as Map<String, dynamic>);
