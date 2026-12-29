import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:paw_core/paw_core.dart';

void main() {
  test('App 裡的部位和大小，和後端的表一樣', () {
    final table = jsonDecode(File('../../mock/wound_form.json').readAsStringSync()) as Map;
    List<(Object?, Object?)> rows(String k) => [for (final x in table[k] as List) ((x as Map)['code'], x['label'])];
    expect(rows('parts'), [for (final p in WoundPart.values) (p.name, p.label)]);
    expect(rows('sizes'), [for (final s in WoundSize.values) (s.name, s.label)]);
  });
}
