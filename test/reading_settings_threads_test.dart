import 'package:flutter_test/flutter_test.dart';

import 'package:duoduo_langdu/services/app_storage.dart';

void main() {
  group('ReadingSettings 缓存线程数', () {
    test('默认值：整本 2、在线 3', () {
      final s = ReadingSettings();
      expect(s.wholeBookCacheThreads, 2);
      expect(s.onlineCacheThreads, 3);
    });

    test('toJson/fromJson 往返保留线程数', () {
      final s = ReadingSettings()
        ..wholeBookCacheThreads = 5
        ..onlineCacheThreads = 6;
      final back = ReadingSettings.fromJson(s.toJson());
      expect(back.wholeBookCacheThreads, 5);
      expect(back.onlineCacheThreads, 6);
    });

    test('越界与缺失回落：1–8 之外夹回范围，缺字段用默认', () {
      final low = ReadingSettings.fromJson({
        'wholeBookCacheThreads': 0,
        'onlineCacheThreads': -3,
      });
      expect(low.wholeBookCacheThreads, 1);
      expect(low.onlineCacheThreads, 1);

      final high = ReadingSettings.fromJson({
        'wholeBookCacheThreads': 99,
        'onlineCacheThreads': 12,
      });
      expect(high.wholeBookCacheThreads, 8);
      expect(high.onlineCacheThreads, 8);

      final missing = ReadingSettings.fromJson({'fontSize': 20});
      expect(missing.wholeBookCacheThreads, 2);
      expect(missing.onlineCacheThreads, 3);
    });
  });
}
