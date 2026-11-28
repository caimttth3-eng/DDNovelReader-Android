import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

import 'package:duoduo_langdu/services/tts_cache_store.dart';

/// 把 App 支持目录指向临时目录，便于直接验证磁盘扫描逻辑。
class _TempPathProvider extends PathProviderPlatform {
  _TempPathProvider(this.root);
  final String root;

  @override
  Future<String?> getApplicationSupportPath() async => root;

  @override
  Future<String?> getApplicationDocumentsPath() async => root;

  @override
  Future<String?> getTemporaryPath() async => root;
}

void main() {
  late Directory temp;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('tts_cache_scan_');
    PathProviderPlatform.instance = _TempPathProvider(temp.path);
  });

  tearDown(() async {
    try {
      await temp.delete(recursive: true);
    } catch (_) {}
  });

  test('listBookInfos：按书名聚合，读 progress 的句数，缺进度时用文件数兜底', () async {
    final cache = Directory('${temp.path}${Platform.pathSeparator}tts_cache');
    // 书甲：简体中文 · 晓晓 · 1.00x，progress 记录书名与 3 句已完成
    final bookA = Directory([
      cache.path, 'keyA', 'zh-CN-XiaoxiaoNeural', '0',
    ].join(Platform.pathSeparator));
    await bookA.create(recursive: true);
    for (var i = 1; i <= 3; i++) {
      await File('${bookA.path}${Platform.pathSeparator}'
          '${i.toString().padLeft(4, '0')}_00000000.mp3')
          .writeAsBytes(List<int>.filled(100, 0));
    }
    await File('${bookA.path}${Platform.pathSeparator}progress.json').writeAsString(jsonEncode({
      'bookId': 'keyA',
      'book_id': 'keyA',
      'voice': 'zh-CN-XiaoxiaoNeural',
      'rate': '0',
      'title': '测试书甲',
      'total': 10,
      'done': 3,
      'completed': [0, 1, 2],
      'state': 'paused',
    }));

    // 书乙：无 progress.json，只有 2 个 mp3
    final bookB = Directory([
      cache.path, 'keyB', 'en-US-AriaNeural', '-50',
    ].join(Platform.pathSeparator));
    await bookB.create(recursive: true);
    for (var i = 1; i <= 2; i++) {
      await File('${bookB.path}${Platform.pathSeparator}'
          '${i.toString().padLeft(4, '0')}_00000000.mp3')
          .writeAsBytes(List<int>.filled(60, 0));
    }

    final infos = await TtsCacheStore.listBookInfos();
    expect(infos.length, 2);
    // 按占用降序：书甲 300B > 书乙 120B
    final a = infos.firstWhere((e) => e.key == 'keyA');
    final b = infos.firstWhere((e) => e.key == 'keyB');

    expect(a.title, '测试书甲');
    expect(a.bytes, 300);
    expect(a.files, 3);
    expect(a.sentences, 3);
    expect(a.groups.single.voice, 'zh-CN-XiaoxiaoNeural');
    expect(a.groups.single.rateLabel, '1.00x');

    expect(b.title, '');
    expect(b.bytes, 120);
    expect(b.sentences, 2); // 无 progress：退化为已缓存文件数
    expect(b.groups.single.rateLabel, '0.50x');

    // 非 mp3 与 .tmp 不计数
    await File('${bookB.path}${Platform.pathSeparator}notes.txt').writeAsString('x');
    await File('${bookB.path}${Platform.pathSeparator}progress.json.tmp').writeAsString('x');
    final again = await TtsCacheStore.listBookInfos();
    expect(again.firstWhere((e) => e.key == 'keyB').bytes, 120);
  });

  test('listBookInfos：同一本书多个语音/语速分组全部列出', () async {
    final cache = Directory('${temp.path}${Platform.pathSeparator}tts_cache');
    for (final voice in ['zh-CN-XiaoxiaoNeural', 'zh-CN-YunxiNeural']) {
      final dir = Directory([cache.path, 'keyC', voice, '0'].join(Platform.pathSeparator));
      await dir.create(recursive: true);
      await File('${dir.path}${Platform.pathSeparator}0000_00000000.mp3')
          .writeAsBytes(List<int>.filled(40, 0));
    }
    final infos = await TtsCacheStore.listBookInfos();
    final c = infos.firstWhere((e) => e.key == 'keyC');
    expect(c.groups.length, 2);
    expect(c.bytes, 80);
    expect(c.sentences, 2);
  });
}
