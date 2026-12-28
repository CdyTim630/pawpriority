import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:paw_core/paw_core.dart';

import 'helpers.dart';

Map<String, dynamic> mock(String name) => jsonDecode(File('../../mock/$name.json').readAsStringSync()) as Map<String, dynamic>;

void main() {
  test('內建名單和 mock 資料一樣', () {
    final raw = bundledPlaces().toJson(), hospitals = mock('hospitals');
    expect(raw['hospitals'], hospitals['hospitals']);
    expect(raw['shelter'], hospitals['shelter']);
    expect(raw['now'], mock('shifts')['demo_now']);
  });

  test('醫院排序符合標準答案', () {
    final places = bundledPlaces();
    final expected = mock('expected')['hospitals'] as Map<String, dynamic>;
    expect(expected, hasLength(2));
    for (final MapEntry(key: at, value: rows) in expected.entries) {
      final got = places.nearest(taipei(DateTime.parse(at)));
      expect(
        [
          for (final h in got) {'id': h.hospital.id, 'open_now': h.open, 'km': double.parse(h.km.toStringAsFixed(1))},
        ],
        rows,
        reason: at,
      );
    }
  });

  test('打烊的那一分鐘算休息，公休日整天休息', () {
    final h = Hospital.fromJson({
      'id': 1, 'name': '', 'lat': 0, 'lng': 0, 'phone': '', 'is_24h': false, //
      'open': '09:00', 'close': '21:00', 'closed_weekdays': [6],
    });
    expect(h.isOpen(DateTime(2027, 1, 9, 8, 59)), isFalse);
    expect(h.isOpen(DateTime(2027, 1, 9, 9)), isTrue);
    expect(h.isOpen(DateTime(2027, 1, 9, 20, 59)), isTrue);
    expect(h.isOpen(DateTime(2027, 1, 9, 21)), isFalse);
    expect(h.isOpen(DateTime(2027, 1, 10, 12)), isFalse, reason: '星期日公休');
  });
}
