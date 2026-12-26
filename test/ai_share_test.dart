import 'package:flutter_test/flutter_test.dart';

import 'package:duoduo_langdu/i18n.dart';
import 'package:duoduo_langdu/services/ai_share.dart';

void main() {
  setUp(() => AppI18n.current = AppLang.zhHans);

  group('问 AI 分享文本', () {
    test('句子：带提示词、书名与章节名', () {
      final p = buildSentenceShare(
        book: '斗破苍穹',
        chapter: '第一章 陨落的天才',
        sentence: '  三十年河东，三十年河西。  ',
      );
      expect(p.subject, '斗破苍穹 · 第一章 陨落的天才');
      expect(p.text, contains('请帮我讲解下面这句话'));
      expect(p.text, contains('三十年河东，三十年河西。'));
      expect(p.text, isNot(contains('  三十年'))); // 首尾空白已清理
    });

    test('章节：超长截断并追加提示', () {
      final long = '字' * 13000;
      final p = buildChapterShare(
        book: '斗破苍穹',
        chapter: '第一章',
        content: long,
        maxChars: 12000,
      );
      expect(p.text.length, lessThan(long.length));
      expect(p.text, contains('仅截取了前 12000 字'));
      // 正文字符数不超过上限
      final body = p.text.split('\n\n').last.split('\n……').first;
      expect(body.length, 12000);
    });

    test('章节：未超长不追加截断提示', () {
      final p = buildChapterShare(
        book: '书',
        chapter: '章',
        content: '短正文',
        maxChars: 12000,
      );
      expect(p.text, isNot(contains('仅截取')));
      expect(p.text, endsWith('短正文'));
    });

    test('英文界面使用英文提示词', () {
      AppI18n.current = AppLang.en;
      final p = buildSentenceShare(book: 'B', chapter: 'C', sentence: 'Hello');
      expect(p.text, contains('Please explain the following sentence'));
    });

    test('章节截断不会把 emoji 代理对切成半个字符', () {
      final content = '${'a' * 9}😀${'b' * 10}';
      final p = buildChapterShare(book: 'B', chapter: 'C', content: content, maxChars: 10);
      // maxChars=10 落在 😀 的中间，应退到 9 保留完整 emoji
      final body = p.text.split('\n\n').last.split('\n……').first;
      expect(body, 'a' * 9);
    });
  });
}