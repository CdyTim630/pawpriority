import 'package:flutter_test/flutter_test.dart';
import 'package:paw_core/paw_core.dart';

void main() {
  const dog = Animal(id: 7, name: '小白', sex: 'M', zone: 'B', cage: 'B1', shelterNo: '1150622-M-002');

  test('用名字、籠位或編號的一段都找得到', () {
    for (final q in ['', '小白', 'b1', '0622', '1150622-M-002', '1150622m002', '1150622002', 'AAAEG1150622002', '115/06/22']) {
      expect(dog.matches(q), isTrue, reason: q);
    }
    for (final q in ['小黑', '0623', 'A1', 'AAAEG1150622001']) {
      expect(dog.matches(q), isFalse, reason: q);
    }
  });
}
