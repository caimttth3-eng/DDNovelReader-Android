// Legado（阅读）书源模型：只保留本应用用到的字段，其余原样保存在 raw 中。
// 兼容 Legado 3.0 导出的书源 JSON 数组（也接受单个对象）。
import 'dart:convert';

/// 一个书源（对应 Legado 的一条 BookSource）。
class BookSource {
  BookSource({
    required this.id,
    required this.name,
    required this.url,
    required this.group,
    required this.type,
    required this.enabled,
    required this.searchUrl,
    required this.searchRule,
    required this.bookInfoRule,
    required this.tocRule,
    required this.contentRule,
    required this.header,
    required this.raw,
    this.unsupportedReason = '',
  });

  /// 本地自增整数 id（Legado 书源原 id 可能重复/缺失，导入时重编）。
  int id;
  String name;

  /// 书源首页地址，也用作相对链接解析的基准。
  String url;
  String group;

  /// 0 文本，1 音频，2 图片，3 文件（本应用只处理 0）。
  int type;
  bool enabled;
  String searchUrl;
  Map<String, dynamic> searchRule;
  Map<String, dynamic> bookInfoRule;
  Map<String, dynamic> tocRule;
  Map<String, dynamic> contentRule;
  Map<String, String> header;

  /// 无法支持时的原因（如包含 @js: / <js> 动态脚本），空串表示支持。
  String unsupportedReason;

  final Map<String, dynamic> raw;

  bool get supported => unsupportedReason.isEmpty;

  Map<String, dynamic> toJson() => {
        ...raw,
        '_id': id,
        '_enabled': enabled,
      };

  static Map<String, dynamic> _asMap(dynamic v) {
    if (v is Map) return v.map((k, x) => MapEntry(k.toString(), x));
    if (v is String && v.trim().startsWith('{')) {
      try {
        final d = jsonDecode(v);
        if (d is Map) return d.map((k, x) => MapEntry(k.toString(), x));
      } catch (_) {}
    }
    return const {};
  }

  static String _asString(dynamic v) => v == null ? '' : v.toString();

  static int _asInt(dynamic v, [int fallback = 0]) {
    if (v is int) return v;
    if (v is num) return v.toInt();
    if (v is String) return int.tryParse(v) ?? fallback;
    return fallback;
  }

  static Map<String, String> _parseHeader(dynamic v) {
    final m = _asMap(v);
    final out = <String, String>{};
    m.forEach((k, x) {
      if (x != null) out[k] = x.toString();
    });
    return out;
  }

  /// 从 Legado 书源 JSON 构造。返回 null 表示不是合法书源（缺名字和地址）。
  static BookSource? fromJson(dynamic json, int id) {
    if (json is! Map) return null;
    final raw = json.map((k, v) => MapEntry(k.toString(), v));
    final name = _asString(raw['bookSourceName']).trim();
    final url = _asString(raw['bookSourceUrl']).trim();
    if (name.isEmpty && url.isEmpty) return null;

    final searchRule = _asMap(raw['ruleSearch']);
    final bookInfoRule = _asMap(raw['ruleBookInfo']);
    final tocRule = _asMap(raw['ruleToc']);
    final contentRule = _asMap(raw['ruleContent']);

    final source = BookSource(
      id: id,
      name: name.isEmpty ? url : name,
      url: url,
      group: _asString(raw['bookSourceGroup']).trim(),
      type: _asInt(raw['bookSourceType'], 0),
      enabled: raw['enabled'] is bool
          ? raw['enabled'] as bool
          : (_asInt(raw['_enabled'], 1) != 0),
      searchUrl: _asString(raw['searchUrl']),
      searchRule: searchRule,
      bookInfoRule: bookInfoRule,
      tocRule: tocRule,
      contentRule: contentRule,
      header: _parseHeader(raw['header']),
      raw: raw,
    );
    source.unsupportedReason = source._detectUnsupported();
    return source;
  }

  /// 第一版引擎不支持的动态脚本：@js: / <js>、@webview、登录要求。
  /// 只检查搜索/目录/正文这些必需链路；详情规则里的 JS 可降级忽略。
  String _detectUnsupported() {
    if (type != 0) return '非文本类书源';
    final all = <String>[
      searchUrl,
      for (final m in [searchRule, tocRule, contentRule])
        for (final v in m.values) v is String ? v : v.toString(),
    ].join('\n');
    if (RegExp(r'@js:|<js>|@webview|@webView', caseSensitive: false)
        .hasMatch(all)) {
      return '包含 JS 动态规则';
    }
    final loginUi = raw['loginUi'];
    if (loginUi is List && loginUi.isNotEmpty) {
      return '需要登录';
    }
    return '';
  }

  String ruleOf(Map<String, dynamic> rule, String key) {
    final v = rule[key];
    return v == null ? '' : v.toString().trim();
  }

  /// 搜索规则字段
  String get ruleSearchList => ruleOf(searchRule, 'bookList');
  String get ruleSearchName => ruleOf(searchRule, 'name');
  String get ruleSearchAuthor => ruleOf(searchRule, 'author');
  String get ruleSearchKind => ruleOf(searchRule, 'kind');
  String get ruleSearchLastChapter => ruleOf(searchRule, 'lastChapter');
  String get ruleSearchIntro => ruleOf(searchRule, 'intro');
  String get ruleSearchCover => ruleOf(searchRule, 'coverUrl');
  String get ruleSearchBookUrl => ruleOf(searchRule, 'bookUrl');

  String get ruleBookName => ruleOf(bookInfoRule, 'name');
  String get ruleBookAuthor => ruleOf(bookInfoRule, 'author');
  String get ruleBookIntro => ruleOf(bookInfoRule, 'intro');
  String get ruleBookCover => ruleOf(bookInfoRule, 'coverUrl');
  String get ruleBookTocUrl => ruleOf(bookInfoRule, 'tocUrl');
  String get ruleBookKind => ruleOf(bookInfoRule, 'kind');
  String get ruleBookLastChapter => ruleOf(bookInfoRule, 'lastChapter');

  String get ruleTocList => ruleOf(tocRule, 'chapterList');
  String get ruleTocName => ruleOf(tocRule, 'chapterName');
  String get ruleTocUrl => ruleOf(tocRule, 'chapterUrl');
  String get ruleTocNextUrl => ruleOf(tocRule, 'nextTocUrl');

  String get ruleContent => ruleOf(contentRule, 'content');
  String get ruleContentNextUrl => ruleOf(contentRule, 'nextContentUrl');
  String get ruleContentReplaceRegex => ruleOf(contentRule, 'replaceRegex');
  String get ruleContentTitle => ruleOf(contentRule, 'title');

  /// 把一组书源 JSON 解析为列表；支持数组、单个对象、或 {bookSources:[...]}。
  static List<BookSource> parseList(String text, {int startId = 1}) {
    dynamic data;
    try {
      data = jsonDecode(text);
    } catch (_) {
      return const [];
    }
    List<dynamic> items;
    if (data is List) {
      items = data;
    } else if (data is Map && data['bookSources'] is List) {
      items = data['bookSources'] as List;
    } else if (data is Map && data['bookSourceName'] != null) {
      items = [data];
    } else {
      return const [];
    }
    final out = <BookSource>[];
    var id = startId;
    for (final item in items) {
      final s = fromJson(item, id);
      if (s != null) {
        out.add(s);
        id++;
      }
    }
    return out;
  }

  /// 导出为 Legado 可识别的 JSON 数组（保留原始字段，去掉内部 _ 字段）。
  static String encodeList(List<BookSource> list) {
    final arr = list.map((s) {
      final m = Map<String, dynamic>.from(s.raw);
      m.removeWhere((k, _) => k.startsWith('_'));
      m['enabled'] = s.enabled;
      m['bookSourceName'] = s.name;
      m['bookSourceUrl'] = s.url;
      m['bookSourceGroup'] = s.group;
      return m;
    }).toList();
    return jsonEncode(arr);
  }
}

/// 搜索结果（书源里的一条书）
class SourceSearchResult {
  SourceSearchResult({
    required this.sourceId,
    required this.sourceName,
    required this.name,
    required this.author,
    required this.kind,
    required this.intro,
    required this.lastChapter,
    required this.bookUrl,
    required this.coverUrl,
  });
  final int sourceId;
  final String sourceName;
  final String name;
  final String author;
  final String kind;
  final String intro;
  final String lastChapter;
  final String bookUrl;
  final String coverUrl;
}

/// 详情页补充信息
class SourceBookInfo {
  SourceBookInfo({
    this.name = '',
    this.author = '',
    this.intro = '',
    this.kind = '',
    this.lastChapter = '',
    this.coverUrl = '',
    this.tocUrl = '',
  });
  final String name;
  final String author;
  final String intro;
  final String kind;
  final String lastChapter;
  final String coverUrl;
  final String tocUrl;
}

/// 目录里的一个章节
class SourceChapter {
  SourceChapter({required this.name, required this.url});
  final String name;
  final String url;
}