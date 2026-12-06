@TestOn('windows')
library;

import 'dart:io' show pid;

import 'package:flutter_test/flutter_test.dart';
import 'package:slipstream/core/platform/windows/single_instance.dart';

void main() {
  // A name of its own: a running Slipstream must not be mistaken for the test.
  final name = 'SlipstreamTestInstance$pid';

  test('the first claim wins, the second sees it taken', () {
    final first = SingleInstance.claim(name);
    expect(first, isNotNull);
    addTearDown(() => first!.release());

    expect(SingleInstance.claim(name), isNull);
  });

  test('after release the name is free again', () {
    SingleInstance.claim(name)!.release();
    final again = SingleInstance.claim(name);
    expect(again, isNotNull);
    again!.release();
  });

  test('different names do not disturb each other', () {
    final a = SingleInstance.claim('${name}A')!;
    final b = SingleInstance.claim('${name}B');
    expect(b, isNotNull);
    a.release();
    b!.release();
  });

  test('looking for a window that is not there finds nothing', () {
    expect(activateWindow('No such window $pid'), isFalse);
  });
}
