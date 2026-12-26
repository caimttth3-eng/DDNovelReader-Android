import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:duoduo_langdu/models/book.dart';
import 'package:duoduo_langdu/services/book_parser.dart';

void main() {
  test('parseInBackground 与 parse 结果一致', () async {
    final dir = await Directory.systemTemp.createTemp('dd_parser_bg_');
    final file = File('${dir.path}/book.txt');
    await file.writeAsString('第一章 开始\n这是第一段。这是第二句！\n\n第二章 继续\n再来一段，还有一句。\n');
    final addedAt = DateTime(2026, 1, 1);
    final sync = await BookParser().parse(
      id: 'bg-test',
      filePath: file.path,
      title: '后台解析测试',
      format: BookFormat.txt,
      addedAt: addedAt,
    );
    final bg = await BookParser.parseInBackground(
      id: 'bg-test-2',
      filePath: file.path,
      title: '后台解析测试',
      format: BookFormat.txt,
      addedAt: addedAt,
    );
    expect(bg.parseOk, isTrue);
    expect(bg.chapters.length, sync.chapters.length);
    expect(bg.contentKey, sync.contentKey);
    expect(bg.totalDisplayLength, sync.totalDisplayLength);
    for (var c = 0; c < sync.chapters.length; c++) {
      expect(bg.chapters[c].title, sync.chapters[c].title);
      expect(bg.chapters[c].paragraphs.length, sync.chapters[c].paragraphs.length);
      for (var p = 0; p < sync.chapters[c].paragraphs.length; p++) {
        expect(bg.chapters[c].paragraphs[p].display, sync.chapters[c].paragraphs[p].display);
        expect(bg.chapters[c].paragraphs[p].tts, sync.chapters[c].paragraphs[p].tts);
      }
    }
    await dir.delete(recursive: true);
  });
}