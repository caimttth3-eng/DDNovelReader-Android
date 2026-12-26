import 'package:flutter_test/flutter_test.dart';
import 'package:duoduo_langdu/services/chapterizer.dart';

void main() {
  group('chapterizer 智能分章', () {
    test('识别 第X章（阿拉伯/中文数字）', () {
      final text = '第一章 初识\n正文甲。\n\n第二章 发展\n正文乙。\n\n第三十三章 大结局\n正文丙。';
      final chapters = makeChapters(text);
      expect(chapters.length, 3);
      expect(chapters[0].$1, contains('第一章'));
      expect(chapters[1].$1, contains('第二章'));
      // 与 PC 端 _extract_title 一致：行内出现特殊章节名（大结局）时从该处截取，
      // PC 实测同样得到 '大结局'（跨端缓存必须同标题，故以此为准）
      expect(chapters[2].$1, '大结局');
    });

    test('识别 第X卷（卷级标题）', () {
      final text = '第一卷 风云起\n卷一正文。\n\n第二卷 天地变\n卷二正文。';
      final chapters = makeChapters(text);
      expect(chapters.length, greaterThanOrEqualTo(2));
      expect(chapters[0].$1, contains('第一卷'));
      expect(chapters[1].$1, contains('第二卷'));
    });

    test('识别 Chapter N（英文章节）', () {
      final text = 'Chapter 1 Start\nEnglish body one.\n\nChapter 2 Continue\nEnglish body two.';
      final chapters = makeChapters(text);
      expect(chapters.length, greaterThanOrEqualTo(2));
      expect(chapters[0].$1, contains('Chapter 1'));
      expect(chapters[1].$1, contains('Chapter 2'));
    });

    test('识别 序章/楔子/番外 等特殊章节', () {
      final text = '序章 引子\n序章正文。\n\n第一章 正篇\n正篇正文。\n\n番外 后日谈\n番外正文。';
      final chapters = makeChapters(text);
      expect(chapters.length, 3);
      // '序章 引子' 行内 '引子' 位于行首之后 → 与 PC 一致从该处截取，标题为 '引子'
      expect(chapters[0].$1, '引子');
      expect(chapters[1].$1, contains('第一章'));
      expect(chapters[2].$1, contains('番外'));
    });

    test('识别 书名前缀 的"书名 第1章"格式', () {
      final text = '凡人修仙传 第1章 山村少年\n正文一。\n\n凡人修仙传 第2章 初入仙门\n正文二。';
      final chapters = makeChapters(text);
      expect(chapters.length, greaterThanOrEqualTo(2));
      expect(chapters[0].$1, contains('第1章'));
      // 标题应剥离书名前缀
      expect(chapters[0].$1, isNot(contains('凡人修仙传')));
    });

    test('分隔线 + 短标题：与 PC 一致不做章节切分', () {
      final text = '初入江湖\n------------\n正文一。\n\n锋芒毕露\n------------\n正文二。';
      final chapters = makeChapters(text);
      // PC 端 _looks_like_title 不认这种"短标题+分隔线"，两侧统一走 fallback，
      // 只有 1 节；跨端标题/偏移必须一致，故以此为准
      expect(chapters.length, 1);
      expect(chapters[0].$1, '第 1 节');
    });

    test('无章节标题的长文本：与 PC 一致按单段 fallback', () {
      final longBody = List.filled(400, '这是一个很长的自然段落文本，没有章节标题。').join();
      final chapters = makeChapters(longBody);
      // 全文无换行 → 单个自然段，PC fallback_split 同样只产出 1 节
      expect(chapters.length, 1);
      expect(chapters[0].$1, contains('第 1 节'));
    });

    test('简短文本单章（fallback 兜底）', () {
      final chapters = makeChapters('只有一小段正文，不成章节。');
      expect(chapters.length, 1);
      final title = chapters[0].$1;
      expect(title.contains('正文') || title.contains('第 1 节'), isTrue);
    });

    test('内层标题规范化后比原文长时不得越界 RangeError', () {
      // 第1章 的标题名把紧随其后的「第2章：…」也吞进去了（全角冒号在名字字符集内），
      // 规范化标题 '第1章 第2章：测试名' 比原文跨度长；曾按 off+title.length 切正文直接崩
      final text =
          '正文。第1章：第2章：测试名\n内容一\n。第3章 正常名\n内容二\n。第4章 又一章\n内容三';
      final chapters = makeChapters(text);
      expect(chapters.length, greaterThanOrEqualTo(2));
      expect(chapters.map((c) => c.$2).join(), contains('内容三'));
    });
  });
}
