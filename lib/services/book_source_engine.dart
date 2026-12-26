// Legado 书源抓取引擎：HTTP 获取（多编码解码）+ 规则解析（搜索/详情/目录/正文）
// + 整本下载拼装成 TXT。
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import '../models/book_source.dart';
import 'legado_rule.dart';
import 'text_decoder.dart';

const String kDefaultMobileUA =
    'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/124.0.0.0 Mobile Safari/537.36';

class SourceResponse {
  SourceResponse(this.status, this.text, this.url);
  final int status;
  final String text;
  final String url;
  bool get ok => status >= 200 && status < 300;
}

/// HTTP 抽象，便于测试注入假实现。
abstract class SourceHttp {
  Future<SourceResponse> fetch(
    String url, {
    String method = 'GET',
    Map<String, String> headers = const {},
    String? body,
    Duration timeout = const Duration(seconds: 15),
  });
}

/// 真实网络实现（dart:io HttpClient）。
class IoSourceHttp implements SourceHttp {
  IoSourceHttp() : _client = HttpClient() {
    _client.connectionTimeout = const Duration(seconds: 12);
    _client.userAgent = kDefaultMobileUA;
  }
  final HttpClient _client;

  @override
  Future<SourceResponse> fetch(
    String url, {
    String method = 'GET',
    Map<String, String> headers = const {},
    String? body,
    Duration timeout = const Duration(seconds: 15),
  }) async {
    var curUrl = url;
    var curMethod = method.toUpperCase();
    var curBody = body;
    for (var hop = 0;; hop++) {
      final uri = Uri.parse(curUrl);
      final req = await _client.openUrl(curMethod, uri).timeout(timeout);
      // 自行处理跳转：POST 收到 301/302/303 时浏览器会改 GET，Dart 不会自动跟。
      req.followRedirects = false;
      req.headers.set('user-agent', kDefaultMobileUA);
      req.headers.set('accept', 'text/html,application/xhtml+xml,application/json,*/*');
      req.headers.set('accept-language', 'zh-CN,zh;q=0.9');
      headers.forEach((k, v) {
        if (k.toLowerCase() == 'user-agent' && v.isEmpty) return;
        req.headers.set(k, v);
      });
      if (curBody != null && curMethod != 'GET') {
        final hasCt = headers.keys.any((k) => k.toLowerCase() == 'content-type');
        if (!hasCt) {
          req.headers.set('content-type', 'application/x-www-form-urlencoded');
        }
        final bytes = utf8.encode(curBody);
        req.contentLength = bytes.length;
        req.add(bytes);
      }
      final resp = await req.close().timeout(timeout);
      final status = resp.statusCode;
      final location = resp.headers.value('location');
      if ((status == 301 ||
              status == 302 ||
              status == 303 ||
              status == 307 ||
              status == 308) &&
          location != null &&
          location.isNotEmpty &&
          hop < 5) {
        await resp.drain<void>().timeout(timeout);
        curUrl = uri.resolve(location).toString();
        if (status == 303 ||
            ((status == 301 || status == 302) &&
                curMethod != 'GET' &&
                curMethod != 'HEAD')) {
          curMethod = 'GET';
          curBody = null;
        }
        continue;
      }
      final builder = BytesBuilder(copy: false);
      await resp.listen(builder.add).asFuture<void>().timeout(timeout);
      final text = decodeTextBytes(builder.takeBytes());
      return SourceResponse(status, text, curUrl);
    }
  }

  void close() => _client.close(force: true);
}

class _SearchRequest {
  _SearchRequest(this.url, this.method, this.body, this.headers, this.unsupported);
  final String url;
  final String method;
  final String? body;
  final Map<String, String> headers;
  final bool unsupported;
}

class BookSourceEngine {
  BookSourceEngine({SourceHttp? http}) : http = http ?? IoSourceHttp();
  final SourceHttp http;

  // ------------------------------------------------------------- 请求构造

  static Map<String, dynamic>? _extractOptions(String s) {
    final i = s.indexOf('{');
    if (i < 0) return null;
    final tail = s.substring(i).trim();
    for (final candidate in [tail, tail.replaceAll("'", '"')]) {
      try {
        final d = jsonDecode(candidate);
        if (d is Map) return d.map((k, v) => MapEntry(k.toString(), v));
      } catch (_) {}
    }
    return null;
  }

  _SearchRequest _buildSearchRequest(BookSource source, String key, int page) {
    final raw = source.searchUrl.trim();
    if (raw.isEmpty) {
      return _SearchRequest('', 'GET', null, source.header, false);
    }
    Map<String, dynamic>? opt;
    var urlPart = raw;
    // 选项 JSON 以 ",{...}" 形式跟在 URL 后面（不能把 {{key}} 里的 { 误判为选项）
    final optM = RegExp(r',\s*\{').firstMatch(raw);
    if (optM != null) {
      opt = _extractOptions(raw.substring(optM.start + 1));
      urlPart = raw.substring(0, optM.start).trim();
    }
    final method = (opt?['method'] ?? 'GET').toString().toUpperCase();
    var bodyTemplate = opt?['body']?.toString();
    final headers = <String, String>{...source.header};
    if (opt?['headers'] is Map) {
      (opt!['headers'] as Map).forEach((k, v) {
        if (v != null) headers[k.toString()] = v.toString();
      });
    }
    final unsupported = opt?['webView'] == true || opt?['js'] != null;
    String enc(String t) => Uri.encodeQueryComponent(t);
    String apply(String s) => s
        .replaceAll('{{key}}', enc(key))
        .replaceAll('{{searchKey}}', enc(key))
        .replaceAll('{{searchPage}}', '$page')
        .replaceAll('{{page}}', '$page');
    final url = _resolve(source.url, apply(urlPart));
    final body = bodyTemplate == null ? null : apply(bodyTemplate);
    // GET 时 body 拼到 URL 上
    var finalUrl = url;
    if (method == 'GET' && body != null && body.isNotEmpty) {
      final sep = finalUrl.contains('?') ? '&' : '?';
      finalUrl = '$finalUrl$sep$body';
    }
    return _SearchRequest(
      finalUrl,
      method,
      method == 'GET' ? null : body,
      headers,
      unsupported,
    );
  }

  String _resolve(String? base, String href) {
    final h = href.trim();
    if (h.isEmpty) return '';
    if (h.startsWith('http://') || h.startsWith('https://')) return h;
    try {
      if (base != null && base.isNotEmpty) {
        return Uri.parse(base).resolve(h).toString();
      }
      return Uri.parse(h).toString();
    } catch (_) {
      return h;
    }
  }

  Object _rootOf(String text, String? contentType) {
    final t = text.trimLeft();
    final looksJson = (contentType != null && contentType.contains('json')) ||
        t.startsWith('{') ||
        t.startsWith('[');
    if (looksJson) {
      try {
        return jsonDecode(t);
      } catch (_) {}
    }
    return html_parser.parse(text);
  }

  // ------------------------------------------------------------- 搜索

  Future<List<SourceSearchResult>> search(BookSource source, String key,
      {int page = 1}) async {
    if (!source.supported) return const [];
    final req = _buildSearchRequest(source, key, page);
    if (req.url.isEmpty || req.unsupported) return const [];
    final resp = await http.fetch(
      req.url,
      method: req.method,
      headers: req.headers,
      body: req.body,
    );
    if (!resp.ok) {
      throw HttpException('HTTP ${resp.status}');
    }
    final root = _rootOf(resp.text, null);
    final listRule = source.ruleSearchList;
    List<Object> items;
    if (listRule.isEmpty) {
      // 没写 bookList：直接拿整页当一条？多数书源 bookList 必填，视为无结果
      items = const [];
    } else {
      items = LegadoRule.list(root, listRule, baseUrl: resp.url);
    }
    final out = <SourceSearchResult>[];
    final seen = <String>{};
    for (final item in items) {
      final node = item is dom.Element ? item : null;
      final strRoot = item;
      String pick(String rule) {
        if (rule.trim().isEmpty) return '';
        final v = LegadoRule.str(strRoot, rule, baseUrl: resp.url);
        return v?.trim() ?? '';
      }

      var name = pick(source.ruleSearchName);
      if (name.isEmpty && node != null) name = node.text.trim();
      if (name.isEmpty) continue;
      final author = pick(source.ruleSearchAuthor);
      final kind = pick(source.ruleSearchKind);
      final intro = pick(source.ruleSearchIntro);
      final last = pick(source.ruleSearchLastChapter);
      var bookUrl = pick(source.ruleSearchBookUrl);
      if (bookUrl.isEmpty && node != null) {
        bookUrl = node.attributes['href'] ??
            (node.querySelector('a')?.attributes['href'] ?? '');
      }
      bookUrl = _resolve(resp.url, bookUrl);
      if (bookUrl.isEmpty) continue;
      var cover = pick(source.ruleSearchCover);
      if (cover.isNotEmpty) cover = _resolve(resp.url, cover);
      final dedup = '$name|$author|$bookUrl';
      if (!seen.add(dedup)) continue;
      out.add(SourceSearchResult(
        sourceId: source.id,
        sourceName: source.name,
        name: name,
        author: author,
        kind: kind,
        intro: intro,
        lastChapter: last,
        bookUrl: bookUrl,
        coverUrl: cover,
      ));
    }
    return out;
  }

  // ------------------------------------------------------------- 详情

  Future<SourceBookInfo> bookInfo(
      BookSource source, String bookUrl, {SourceSearchResult? fallback}) async {
    final info = SourceBookInfo(
      name: fallback?.name ?? '',
      author: fallback?.author ?? '',
      intro: fallback?.intro ?? '',
      kind: fallback?.kind ?? '',
      lastChapter: fallback?.lastChapter ?? '',
      coverUrl: fallback?.coverUrl ?? '',
      tocUrl: '',
    );
    if (!source.supported) return info;
    try {
      final resp = await http.fetch(bookUrl, headers: source.header);
      if (!resp.ok) return info;
      final root = _rootOf(resp.text, null);
      String pick(String rule) {
        if (rule.trim().isEmpty) return '';
        return LegadoRule.str(root, rule, baseUrl: resp.url)?.trim() ?? '';
      }

      final name = pick(source.ruleBookName);
      final author = pick(source.ruleBookAuthor);
      final intro = pick(source.ruleBookIntro);
      final kind = pick(source.ruleBookKind);
      final last = pick(source.ruleBookLastChapter);
      var cover = pick(source.ruleBookCover);
      if (cover.isNotEmpty) cover = _resolve(resp.url, cover);
      final tocRaw = pick(source.ruleBookTocUrl);
      final tocUrl = tocRaw.isEmpty ? '' : _resolve(resp.url, tocRaw);
      return SourceBookInfo(
        name: name.isEmpty ? info.name : name,
        author: author.isEmpty ? info.author : author,
        intro: intro.isEmpty ? info.intro : intro,
        kind: kind.isEmpty ? info.kind : kind,
        lastChapter: last.isEmpty ? info.lastChapter : last,
        coverUrl: cover.isEmpty ? info.coverUrl : cover,
        tocUrl: tocUrl.isEmpty ? resp.url : tocUrl,
      );
    } catch (_) {
      return info;
    }
  }

  // ------------------------------------------------------------- 目录

  static final RegExp _fallbackChapterRe = RegExp(
      r'^\s*(第\s*[0-9零一二三四五六七八九十百千万两]+\s*[章章节回卷部篇卷]|Chapter\s+\d+|序章|楔子|后记|番外)');

  Future<List<SourceChapter>> chapters(
      BookSource source, SourceBookInfo info, String bookUrl) async {
    if (!source.supported) return const [];
    final tocUrl = info.tocUrl.isNotEmpty ? info.tocUrl : bookUrl;
    final resp = await http.fetch(tocUrl, headers: source.header);
    if (!resp.ok) throw HttpException('目录 HTTP ${resp.status}');
    final root = _rootOf(resp.text, null);
    final rule = source.ruleTocList;
    final out = <SourceChapter>[];
    final seen = <String>{};
    void add(String name, String url) {
      final u = _resolve(resp.url, url);
      if (u.isEmpty) return;
      final n = name.trim();
      if (n.isEmpty) return;
      if (!seen.add(u)) return;
      out.add(SourceChapter(name: n, url: u));
    }

    if (rule.isNotEmpty) {
      for (final item in LegadoRule.list(root, rule, baseUrl: resp.url)) {
        final node = item is dom.Element ? item : null;
        var name = source.ruleTocName.isEmpty
            ? ''
            : (LegadoRule.str(item, source.ruleTocName, baseUrl: resp.url) ?? '');
        if (name.trim().isEmpty && node != null) name = node.text.trim();
        var url = source.ruleTocUrl.isEmpty
            ? ''
            : (LegadoRule.str(item, source.ruleTocUrl, baseUrl: resp.url) ?? '');
        if (url.trim().isEmpty && node != null) {
          url = node.attributes['href'] ??
              (node.querySelector('a')?.attributes['href'] ?? '');
        }
        if (url.trim().isEmpty && item is String) url = item;
        add(name, url);
      }
    }
    // 兜底：规则没抓到任何章节时，从页面链接里按章节标题模式找
    if (out.isEmpty && root is dom.Document) {
      for (final a in root.querySelectorAll('a')) {
        final t = a.text.trim();
        final h = a.attributes['href'];
        if (h == null || h.isEmpty) continue;
        if (t.length > 40) continue;
        if (_fallbackChapterRe.hasMatch(t)) add(t, h);
      }
    }
    return out;
  }

  // ------------------------------------------------------------- 正文

  Future<String> content(BookSource source, String chapterUrl,
      {String chapterName = ''}) async {
    if (!source.supported) return '';
    if (source.ruleContent.trim().isEmpty) {
      throw StateError('书源未配置正文规则');
    }
    var url = chapterUrl;
    final parts = <String>[];
    final visited = <String>{};
    for (var page = 0; page < 20; page++) {
      if (url.isEmpty || !visited.add(url)) break;
      final resp = await http.fetch(url, headers: source.header);
      if (!resp.ok) throw HttpException('正文 HTTP ${resp.status}');
      final root = _rootOf(resp.text, null);
      final rawText = _extractContent(root, source.ruleContent, resp.url);
      final cleaned = applyReplaceRegex(rawText, source.ruleContentReplaceRegex);
      if (cleaned.trim().isNotEmpty) parts.add(cleaned);
      // 下一页
      String next = '';
      if (source.ruleContentNextUrl.isNotEmpty &&
          !RegExp(r'@js:|<js>', caseSensitive: false)
              .hasMatch(source.ruleContentNextUrl)) {
        final v = LegadoRule.str(root, source.ruleContentNextUrl, baseUrl: resp.url);
        if (v != null && v.trim().isNotEmpty) {
          next = _resolve(resp.url, v.trim());
        }
      }
      if (next.isEmpty || next == url) break;
      url = next;
    }
    final merged = parts.join('\n');
    return cleanContent(merged);
  }

  String _extractContent(root, String rule, String baseUrl) {
    final res = LegadoRule.list(root, rule, baseUrl: baseUrl);
    if (res.isEmpty) return '';
    final sb = StringBuffer();
    for (final x in res) {
      if (x is dom.Element) {
        sb.write(_htmlToText(x.innerHtml));
        sb.write('\n');
      } else {
        final s = x.toString();
        if (s.contains('<')) {
          sb.write(_htmlToText(s));
        } else {
          sb.write(s);
        }
        sb.write('\n');
      }
    }
    return sb.toString();
  }

  /// HTML 片段转纯文本：<br> 与块级结束标签转换行，去 script/style，实体解码。
  static String _htmlToText(String html) {
    var s = html;
    s = s.replaceAll(RegExp(r'<script[\s\S]*?</script>', caseSensitive: false), '');
    s = s.replaceAll(RegExp(r'<style[\s\S]*?</style>', caseSensitive: false), '');
    s = s.replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n');
    s = s.replaceAll(
        RegExp(r'</(p|div|section|article|li|h[1-6]|tr|dd|dt)\s*>', caseSensitive: false),
        '\n');
    s = s.replaceAll(RegExp(r'<(p|div|section|article|li|h[1-6]|tr|dd|dt)(\s[^>]*)?>',
            caseSensitive: false),
        '\n');
    final frag = html_parser.parseFragment(s);
    final sb = StringBuffer();
    void walk(dom.Node n) {
      if (n is dom.Text) {
        sb.write(n.text);
        return;
      }
      if (n is dom.Element && n.localName == 'br') {
        sb.write('\n');
        return;
      }
      for (final c in n.nodes) {
        walk(c);
      }
    }
    walk(frag);
    var text = sb.toString();
    text = text.replaceAll('\u00a0', ' ').replaceAll('\u3000', ' ');
    final lines = text.split('\n').map((l) => l.trimRight()).toList();
    return lines.join('\n');
  }

  /// replaceRegex：每行形如 `##regex##replacement`（replacement 可空）。
  static String applyReplaceRegex(String text, String rule) {
    if (rule.trim().isEmpty) return text;
    var out = text;
    for (final line in rule.split(RegExp(r'\r?\n'))) {
      var l = line.trim();
      if (l.isEmpty) continue;
      if (l.startsWith('##')) l = l.substring(2);
      final idx = l.indexOf('##');
      String pattern;
      String repl = '';
      if (idx >= 0) {
        pattern = l.substring(0, idx);
        repl = l.substring(idx + 2);
      } else {
        pattern = l;
      }
      if (pattern.isEmpty) continue;
      try {
        out = out.replaceAll(RegExp(pattern), repl);
      } catch (_) {}
    }
    return out;
  }

  static String cleanContent(String s) {
    final lines = s.replaceAll('\r', '').split('\n').map((l) => l.trim()).toList();
    final out = <String>[];
    var blank = 0;
    for (final l in lines) {
      if (l.isEmpty) {
        blank++;
        if (blank <= 1 && out.isNotEmpty) out.add('');
      } else {
        blank = 0;
        out.add(l);
      }
    }
    while (out.isNotEmpty && out.last.isEmpty) {
      out.removeLast();
    }
    return out.join('\n');
  }

  // ------------------------------------------------------------- 整本下载

  /// 抓取全部章节正文并拼成 TXT 文本。部分章节失败不会中断，结果里用占位行标出。
  Future<String> downloadBook(
    BookSource source,
    SourceBookInfo info,
    String bookUrl, {
    void Function(int done, int total, String message)? onProgress,
    bool Function()? isCancelled,
  }) async {
    final toc = await chapters(source, info, bookUrl);
    if (toc.isEmpty) {
      throw StateError('没有抓到目录');
    }
    final contents = List<String?>.filled(toc.length, null);
    final failed = <int>[];
    var done = 0;
    var nextIndex = 0;
    const workers = 4;
    Future<void> worker() async {
      while (true) {
        if (isCancelled?.call() == true) return;
        final i = nextIndex++;
        if (i >= toc.length) return;
        var ok = false;
        for (var attempt = 0; attempt < 2 && !ok; attempt++) {
          if (isCancelled?.call() == true) return;
          try {
            final text = await content(source, toc[i].url,
                chapterName: toc[i].name);
            if (text.trim().isNotEmpty) {
              contents[i] = text;
              ok = true;
            }
          } catch (_) {
            // 重试一次
          }
        }
        if (!ok) failed.add(i);
        done++;
        onProgress?.call(done, toc.length, toc[i].name);
      }
    }

    await Future.wait(List.generate(workers, (_) => worker()));
    if (isCancelled?.call() == true) {
      throw StateError('已取消');
    }
    final okCount = contents.where((e) => e != null && e.trim().isNotEmpty).length;
    if (okCount == 0) {
      throw StateError('正文全部抓取失败');
    }
    final sb = StringBuffer();
    sb.writeln(info.name.isNotEmpty ? info.name : '未知书名');
    if (info.author.isNotEmpty) sb.writeln('作者：${info.author}');
    sb.writeln();
    for (var i = 0; i < toc.length; i++) {
      final body = contents[i];
      if (body == null || body.trim().isEmpty) continue;
      sb.writeln(toc[i].name.trim());
      sb.writeln(body.trim());
      sb.writeln();
    }
    return sb.toString();
  }
}