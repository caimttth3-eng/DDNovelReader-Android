import 'package:flutter_test/flutter_test.dart';

import 'package:duoduo_langdu/services/updater.dart';

void main() {
  group('Updater.parseVersion', () {
    test('三段式', () {
      expect(Updater.parseVersion('1.2.3'), [1, 2, 3]);
    });
    test('v 前缀', () {
      expect(Updater.parseVersion('v1.2.3'), [1, 2, 3]);
      expect(Updater.parseVersion('V2.1.0'), [2, 1, 0]);
    });
    test('不足三段补 0', () {
      expect(Updater.parseVersion('1.2'), [1, 2, 0]);
      expect(Updater.parseVersion('2'), [2, 0, 0]);
    });
    test('历史格式取数字前缀（2.2v2）', () {
      expect(Updater.parseVersion('2.2v2'), [2, 2, 0]);
      expect(Updater.parseVersion('2.0V6c'), [2, 0, 0]);
    });
    test('非法输入归 0', () {
      expect(Updater.parseVersion(''), [0, 0, 0]);
      expect(Updater.parseVersion('abc'), [0, 0, 0]);
    });
  });

  group('Updater.compareVersion', () {
    test('大于', () {
      expect(Updater.compareVersion('1.2.3', '1.2.2'), 1);
      expect(Updater.compareVersion('2.0.0', '1.9.9'), 1);
    });
    test('等于', () {
      expect(Updater.compareVersion('1.2.2', '1.2.2'), 0);
      expect(Updater.compareVersion('v1.2.2', '1.2.2'), 0);
    });
    test('小于', () {
      expect(Updater.compareVersion('1.2.1', '1.2.2'), -1);
      expect(Updater.compareVersion('1.2.2', 'v1.3.0'), -1);
    });
  });

  group('Updater.shouldNotify', () {
    test('远端更高且没跳过 → 提示', () {
      expect(Updater.shouldNotify(latest: 'v1.3.7', current: '1.3.5'), isTrue);
    });
    test('已是最新或更低 → 不提示', () {
      expect(Updater.shouldNotify(latest: 'v1.3.5', current: '1.3.5'), isFalse);
      expect(Updater.shouldNotify(latest: 'v1.3.4', current: '1.3.5'), isFalse);
    });
    test('跳过的是同一版本 → 下次打开不再提示', () {
      expect(
        Updater.shouldNotify(latest: 'v1.3.6', current: '1.3.5', skipped: 'v1.3.6'),
        isFalse,
      );
      expect(
        Updater.shouldNotify(latest: '1.3.6', current: '1.3.5', skipped: 'v1.3.6'),
        isFalse,
      );
    });
    test('跳过更高版本后，远端回落也不再提示', () {
      expect(
        Updater.shouldNotify(latest: 'v1.3.6', current: '1.3.5', skipped: 'v1.3.9'),
        isFalse,
      );
    });
    test('远端又发了更高版本 → 重新提示', () {
      expect(
        Updater.shouldNotify(latest: 'v1.3.8', current: '1.3.5', skipped: 'v1.3.6'),
        isTrue,
      );
    });
    test('空跳过值按未跳过处理', () {
      expect(
        Updater.shouldNotify(latest: 'v1.3.6', current: '1.3.5', skipped: ''),
        isTrue,
      );
      expect(
        Updater.shouldNotify(latest: 'v1.3.6', current: '1.3.5', skipped: null),
        isTrue,
      );
    });
  });
}
