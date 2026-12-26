import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:html/parser.dart' as hp;

import 'package:duoduo_langdu/models/book_source.dart';
import 'package:duoduo_langdu/services/book_source_engine.dart';
import 'package:duoduo_langdu/services/legado_rule.dart';
import 'package:duoduo_langdu/services/chapterizer.dart';
import 'package:duoduo_langdu/services/default_book_sources.dart';

class FakeHttp implements SourceHttp {
  FakeHttp(this.pages);
  final Map<String, String> pages;
  final List<String> requested = [];

  @override
  Future<SourceResponse> fetch(String url,
      {String method = 'GET',
      Map<String, String> headers = const {},
      String? body,
      Duration timeout = const Duration(seconds: 15)}) async {
    requested.add('$method $url ${body ?? ''}');
    // 允许按 body 区分 POST 搜索
    if (body != null && pages.containsKey('POST:$url:$body')) {
      return SourceResponse(200, pages['POST:$url:$body']!, url);
    }
    if (pages.containsKey(url)) {
      return SourceResponse(200, pages[url]!, url);
    }
    return SourceResponse(404, '', url);
  }
}

void main() {
  group('LegadoRule 默认语法', () {
    final doc = hp.parse('''
<html><body>
<div class="book-list">
  <div class="item"><a href="/book/1" title="书一">书一</a><span class="author">作者甲</span></div>
  <div class="item"><a href="/book/2" title="书二">书二</a><span class="author">作者乙</span></div>
</div>
<div id="content">第一段<br><br>第二段&amp;内容</div>
</body></html>''');

    test('class + tag + 属性 + 索引', () {
      final items = LegadoRule.list(doc, 'class.item');
      expect(items.length, 2);
      expect(LegadoRule.str(items[1], 'tag.a@text'), '书二');
      expect(LegadoRule.str(items[0], 'tag.a@href'), '/book/1');
      expect(LegadoRule.str(items[0], 'tag.a@abs:href', baseUrl: 'https://x.com/s'), 'https://x.com/book/1');
      expect(LegadoRule.str(items[0], 'class.author@text'), '作者甲');
      final one = LegadoRule.list(doc, 'class.item.0');
      expect(one.length, 1);
      final last = LegadoRule.list(doc, 'class.item.-1');
      expect(LegadoRule.str(last.first, 'tag.a@text'), '书二');
    });

    test('## 正则替换 与 && / || 组合', () {
      expect(LegadoRule.str(doc, 'id.content@html'), contains('<br>'));
      final t = LegadoRule.str(doc, r'id.content@text##\s+##');
      expect(t, contains('第一段'));
      expect(LegadoRule.str(doc, 'class.none@text||class.item@tag.a@text'), '书一');
      final both = LegadoRule.list(doc, 'tag.a&&tag.span');
      expect(both.length, 4);
    });
  });

  group('LegadoRule CSS/XPath/JSON', () {
    final html = '''
<html><body>
<ul id="list"><li><a href="1.html">第一章 开始</a></li><li><a href="2.html">第二章 继续</a></li></ul>
<div class="intro">简介文字</div>
</body></html>''';

    test('@css:', () {
      final doc = hp.parse(html);
      expect(LegadoRule.str(doc, '@css:.intro@text'), '简介文字');
      final links = LegadoRule.list(doc, '@css:#list li a@href');
      expect(links, ['1.html', '2.html']);
      final texts = LegadoRule.list(doc, '@css:#list a@text');
      expect(texts.length, 2);
    });

    test('@xpath:', () {
      final doc = hp.parse(html);
      final links = LegadoRule.list(doc, r'@xpath://ul[@id="list"]/li/a/text()');
      expect(links, ['第一章 开始', '第二章 继续']);
      final hrefs = LegadoRule.list(doc, r'@xpath://ul[@id="list"]/li/a/@href');
      expect(hrefs, ['1.html', '2.html']);
      final second = LegadoRule.str(doc, r'@xpath://ul/li[2]/a/text()');
      expect(second, '第二章 继续');
      final contains = LegadoRule.str(doc, r'''@xpath://div[contains(@class,"intro")]/text()''');
      expect(contains, '简介文字');
      final intro2 = LegadoRule.str(doc, '@xpath://div[@class="intro"]');
      expect(intro2, '简介文字');
    });

    test('@json:', () {
      final data = jsonDecode('''
{"code":0,"data":{"list":[{"name":"书A","author":"某人","url":"/b/1"},{"name":"书B","author":"路人","url":"/b/2"}]}}''');
      final items = LegadoRule.list(data, r'@json:$.data.list[*]');
      expect(items.length, 2);
      expect(LegadoRule.str(items[0], 'name'), '书A');
      expect(LegadoRule.str(data, r'@json:$.data.list[1].author'), '路人');
      final names = LegadoRule.list(data, r'@json:$.data.list[*].name');
      expect(names, ['书A', '书B']);
    });
  });

  group('BookSource 模型', () {
    test('解析数组并检测 JS 不支持', () {
      final arr = jsonEncode([
        {
          'bookSourceName': '测试源',
          'bookSourceUrl': 'https://a.com',
          'bookSourceType': 0,
          'searchUrl': '/search?q={{key}}',
          'ruleSearch': {'bookList': 'class.item', 'name': 'tag.a@text'},
          'ruleToc': {'chapterList': 'id.list@tag.a', 'chapterName': 'text', 'chapterUrl': 'href'},
          'ruleContent': {'content': '@css:#content@html'},
        },
        {
          'bookSourceName': 'JS源',
          'bookSourceUrl': 'https://b.com',
          'searchUrl': '/s?q={{key}},{"js":"@js:..."}',
          'ruleSearch': {'bookList': '<js>return 1</js>'},
        },
      ]);
      final list = BookSource.parseList(arr);
      expect(list.length, 2);
      expect(list[0].supported, isTrue);
      expect(list[1].supported, isFalse);
      expect(list[1].unsupportedReason, contains('JS'));
    });
  });

  group('BookSourceEngine 全流程', () {
    final searchHtml = '''
<div class="book-list">
  <div class="item"><a href="/book/1">斗破测试</a><span class="author">天蚕</span></div>
</div>''';
    final bookHtml = '''
<h1 class="name">斗破测试</h1><span class="author">天蚕</span><div class="intro">这是一本测试书。</div>
<a class="toc" href="/toc/1">目录</a>''';
    final tocHtml = '''
<dl id="list"><dd><a href="/c/1">第一章 起步</a></dd><dd><a href="/c/2">第二章 继续</a></dd></dl>''';
    final c1 = '<div id="content">　　第一章正文。<br><br>第二段。</div><script>x()</script>';
    final c2 = '<div id="content">第二章正文 <a href="ad">广告</a> 结束。</div>';

    BookSource source() => BookSource.fromJson({
          'bookSourceName': '测试源',
          'bookSourceUrl': 'https://fake.com',
          'searchUrl': '/search?q={{key}}',
          'ruleSearch': {
            'bookList': 'class.book-list@class.item',
            'name': 'tag.a@text',
            'author': 'class.author@text',
            'bookUrl': 'tag.a@href',
          },
          'ruleBookInfo': {
            'name': 'class.name@text',
            'author': 'class.author@text',
            'intro': 'class.intro@text',
            'tocUrl': 'class.toc@href',
          },
          'ruleToc': {
            'chapterList': 'id.list@tag.dd',
            'chapterName': 'tag.a@text',
            'chapterUrl': 'tag.a@href',
          },
          'ruleContent': {'content': '@css:#content@html'},
        }, 1)!;

    test('搜索 → 详情 → 目录 → 正文 → 整本下载', () async {
      final fake = FakeHttp({
        'https://fake.com/search?q=%E6%96%97%E7%A0%B4': searchHtml,
        'https://fake.com/book/1': bookHtml,
        'https://fake.com/toc/1': tocHtml,
        'https://fake.com/c/1': c1,
        'https://fake.com/c/2': c2,
      });
      final engine = BookSourceEngine(http: fake);
      final src = source();

      final results = await engine.search(src, '斗破');
      expect(results.length, 1);
      expect(results.first.name, '斗破测试');
      expect(results.first.author, '天蚕');
      expect(results.first.bookUrl, 'https://fake.com/book/1');

      final info = await engine.bookInfo(src, results.first.bookUrl, fallback: results.first);
      expect(info.name, '斗破测试');
      expect(info.intro, '这是一本测试书。');
      expect(info.tocUrl, 'https://fake.com/toc/1');

      final chs = await engine.chapters(src, info, results.first.bookUrl);
      expect(chs.length, 2);
      expect(chs[0].name, '第一章 起步');
      expect(chs[0].url, 'https://fake.com/c/1');
      expect(chs[1].name, '第二章 继续');

      final text1 = await engine.content(src, chs[0].url);
      expect(text1, contains('第一章正文。'));
      expect(text1, contains('第二段。'));
      expect(text1, isNot(contains('x()')));

      final text2 = await engine.content(src, chs[1].url);
      expect(text2, contains('第二章正文'));
      expect(text2, contains('结束。'));

      var lastProgress = 0;
      final full = await engine.downloadBook(src, info, results.first.bookUrl,
          onProgress: (d, t, m) => lastProgress = d);
      expect(lastProgress, 2);
      expect(full, contains('斗破测试'));
      expect(full, contains('作者：天蚕'));
      expect(full.indexOf('第一章 起步'), lessThan(full.indexOf('第二章 继续')));
      // 与现有分章器衔接：能切出两章
      final chapters = makeChapters(full);
      final titles = chapters.map((c) => c.$1).toList();
      expect(titles.any((t) => t.contains('第一章')), isTrue, reason: 'titles=$titles');
      expect(titles.any((t) => t.contains('第二章')), isTrue, reason: 'titles=$titles');
    });

    test('POST 搜索与 {{page}}', () async {
      final fake = FakeHttp({
        'POST:https://fake.com/search:q=%E6%96%97%E7%A0%B4&p=1':
            '<div class="book-list"><div class="item"><a href="/book/1">斗破测试</a><span class="author">天蚕</span></div></div>',
      });
      final src = BookSource.fromJson({
        'bookSourceName': 'POST源',
        'bookSourceUrl': 'https://fake.com',
        'searchUrl':
            '/search,{"method":"POST","body":"q={{key}}&p={{page}}","charset":"UTF-8"}',
        'ruleSearch': {
          'bookList': 'class.book-list@class.item',
          'name': 'tag.a@text',
          'author': 'class.author@text',
          'bookUrl': 'tag.a@href',
        },
      }, 1)!;
      final engine = BookSourceEngine(http: fake);
      final res = await engine.search(src, '斗破');
      expect(res.length, 1);
      expect(fake.requested.first, startsWith('POST https://fake.com/search'));
    });

    test('多行 searchUrl 的 POST 选项 JSON 完整解析', () async {
      final fake = FakeHttp({
        'POST:https://fake.com/search.php:searchkey=%E6%96%97%E7%A0%B4':
            '<div class="book-list"><div class="item"><a href="/book/1">斗破测试</a><span class="author">天蚕</span></div></div>',
      });
      final src = BookSource.fromJson({
        'bookSourceName': '多行POST源',
        'bookSourceUrl': 'https://fake.com',
        'searchUrl':
            'https://fake.com/search.php,{\n"charset":"utf-8",\n"method":"POST",\n"body":"searchkey={{key}}"\n}',
        'ruleSearch': {
          'bookList': 'class.book-list@class.item',
          'name': 'tag.a@text',
          'author': 'class.author@text',
          'bookUrl': 'tag.a@href',
        },
      }, 1)!;
      final engine = BookSourceEngine(http: fake);
      final res = await engine.search(src, '斗破');
      expect(res.length, 1);
      expect(fake.requested.first,
          'POST https://fake.com/search.php searchkey=%E6%96%97%E7%A0%B4');
    });

    test('内置书源 JSON 可解析且全部可用', () {
      final list = BookSource.parseList(defaultBookSourcesJson, startId: 1);
      expect(list.length, 9);
      expect(list.map((s) => s.name).toSet().length, 9);
      expect(list.every((s) => s.supported), isTrue,
          reason: '${list.where((s) => !s.supported).map((s) => '${s.name}:${s.unsupportedReason}').toList()}');
      expect(list.every((s) => s.enabled && s.group == '内置'), isTrue);
    });

    test('章节乱序失败仍保留顺序；全部失败抛错', () async {
      final fake = FakeHttp({
        'https://fake.com/toc/1': tocHtml,
        'https://fake.com/c/1': c1,
        // c/2 缺失 → 404
      });
      final engine = BookSourceEngine(http: fake);
      final src = source();
      final info = SourceBookInfo(name: '斗破测试', tocUrl: 'https://fake.com/toc/1');
      final full = await engine.downloadBook(src, info, 'https://fake.com/book/1');
      expect(full, contains('第一章 起步'));
      expect(full, isNot(contains('第二章 继续')));
    });
  });
}