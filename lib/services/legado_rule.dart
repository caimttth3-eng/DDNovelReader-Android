// Legado（阅读）书源规则引擎（简化子集）。
//
// 支持：
//  - 默认语法：class.x / tag.a / id.x / text.xx / children / 属性（text、textNodes、
//    ownText、html、all、href、src、data-*、abs:href）；@ 分段嵌套；索引（负索引、[n]、
//    [!n]）；&& 并列、|| 取首个非空、%% 合并去重；##正则##替换。
//  - @css: CSS 选择器（末尾可接 @text / @href 等属性）。
//  - @xpath: / 以 // 开头的 XPath 常用子集。
//  - @json: JSONPath 常用子集（.key、[n]、[*]、..key）。
//  - 不支持 @js: / <js> / @webview（调用方应提前判定为不支持的书源）。
import 'dart:convert';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

class LegadoRule {
  LegadoRule._();

  /// 把字符串规则应用到根节点（DOM 或 JSON）上，返回所有匹配结果：
  /// DOM 结果可能是 [dom.Element]，字符串结果可能是 String。
  static List<Object> list(Object? root, String rule, {String? baseUrl}) {
    final r = rule.trim();
    if (r.isEmpty || root == null) return const [];
    return _evalTop(root, r, baseUrl: baseUrl, asList: true);
  }

  /// 取单个字符串结果（第一个非空）。
  static String? str(Object? root, String rule, {String? baseUrl}) {
    final r = rule.trim();
    if (r.isEmpty || root == null) return null;
    final res = _evalTop(root, r, baseUrl: baseUrl, asList: false);
    for (final x in res) {
      final s = x is String ? x : _nodeText(x);
      if (s.trim().isNotEmpty) return s.trim();
    }
    return null;
  }

  /// 对任意 HTML 文本解析成 Document。
  static dom.Document parseHtml(String text) => html_parser.parse(text);

  // ---------------------------------------------------------------- 顶层组合

  static List<Object> _evalTop(Object root, String rule,
      {required bool asList, String? baseUrl}) {
    // 顶层 || ：取第一个非空分支
    final orParts = _splitTop(rule, '||');
    if (orParts.length > 1) {
      for (final p in orParts) {
        final r = _evalTop(root, p.trim(), asList: asList, baseUrl: baseUrl);
        if (r.isNotEmpty) return r;
      }
      return const [];
    }
    // 顶层 && ：并列合并
    final andParts = _splitTop(rule, '&&');
    if (andParts.length > 1) {
      final out = <Object>[];
      for (final p in andParts) {
        out.addAll(_evalTop(root, p.trim(), asList: asList, baseUrl: baseUrl));
      }
      return out;
    }
    // 顶层 %% ：合并去重
    final pctParts = _splitTop(rule, '%%');
    if (pctParts.length > 1) {
      final seen = <String>{};
      final out = <Object>[];
      for (final p in pctParts) {
        for (final x in _evalTop(root, p.trim(),
            asList: asList, baseUrl: baseUrl)) {
          final key = x is String ? x : x.toString();
          if (seen.add(key)) out.add(x);
        }
      }
      return out;
    }
    // 拆分 ## 正则替换：rule##regex##replacement（### 同义）
    var body = rule;
    String? regex;
    String replacement = '';
    final idx = body.indexOf('##');
    if (idx >= 0) {
      final rest = body.substring(idx + 2);
      body = body.substring(0, idx).trim();
      if (rest.startsWith('#')) {
        final i2 = rest.indexOf('###');
        if (i2 >= 0) {
          regex = rest.substring(0, i2);
          replacement = rest.substring(i2 + 3);
        } else {
          regex = rest;
        }
      } else {
        final i2 = rest.indexOf('##');
        if (i2 >= 0) {
          regex = rest.substring(0, i2);
          replacement = rest.substring(i2 + 2);
        } else {
          regex = rest;
        }
      }
    }
    final raw = _evalAtomic(root, body, baseUrl: baseUrl, asList: asList);
    if (regex == null || regex.isEmpty) return raw;
    final re = _tryRegExp(regex);
    if (re == null) return raw;
    String apply(String s) => s.replaceAll(re, replacement);
    return raw.map((x) => x is String ? apply(x) : x).toList();
  }

  static List<Object> _evalAtomic(Object root, String rule,
      {required String? baseUrl, required bool asList}) {
    final r = rule.trim();
    if (r.isEmpty) return const [];
    if (r == '-' || r == 'null' || r == 'none') return const [];
    if (r.startsWith('@js:') || r.contains('<js>') || r == '@js') return const [];

    // @css:
    if (r.startsWith('@css:')) {
      final payload = r.substring(5).trim();
      return _evalCss(root, payload, baseUrl: baseUrl, asList: asList);
    }
    // @xpath: 或 // 开头
    if (r.startsWith('@xpath:')) {
      final payload = r.substring(7).trim();
      return _evalXPath(root, payload, baseUrl: baseUrl);
    }
    if (r.startsWith('//') || r.startsWith('/html') || r.startsWith('//*')) {
      return _evalXPath(root, r, baseUrl: baseUrl);
    }
    // @json:
    if (r.startsWith('@json:')) {
      final data = _jsonRoot(root);
      if (data == null) return const [];
      return _evalJsonPath(data, r.substring(6).trim());
    }
    // JSON 根：不带前缀时按默认 JSON 规则（a.b.c）处理
    if (root is Map || root is List) {
      final res = _evalJsonPath(root, r);
      if (res.isNotEmpty) return res;
    }
    if (root is String) {
      return _evalDom(parseHtml(root), r, baseUrl: baseUrl, asList: asList);
    }
    if (root is dom.Document || root is dom.Element) {
      return _evalDom(root as dynamic, r, baseUrl: baseUrl, asList: asList);
    }
    return const [];
  }

  static Object? _jsonRoot(Object root) {
    if (root is Map || root is List) return root;
    if (root is String) {
      try {
        return jsonDecode(root);
      } catch (_) {
        return null;
      }
    }
    return null;
  }

  // ---------------------------------------------------------------- 默认语法

  static List<Object> _evalDom(Object root, String rule,
      {String? baseUrl, required bool asList}) {
    final segments = rule
        .split('@')
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();
    if (segments.isEmpty) return const [];
    List<dom.Element> nodes;
    List<Object> strings = [];
    if (root is dom.Document) {
      final de = root.documentElement;
      if (de == null) return const [];
      nodes = [de];
    } else if (root is dom.Element) {
      nodes = [root];
    } else {
      return const [];
    }
    String? attr;
    for (var i = 0; i < segments.length; i++) {
      final seg = segments[i];
      if (_isAttr(seg)) {
        attr = seg;
        continue;
      }
      nodes = _applyDefaultSegment(nodes, seg, isFirst: i == 0);
      if (nodes.isEmpty) return const [];
    }
    if (attr != null) {
      for (final n in nodes) {
        final v = _attrValue(n, attr, baseUrl);
        if (v != null) strings.add(v);
      }
      return strings;
    }
    if (!asList) {
      for (final n in nodes) {
        strings.add(_nodeText(n));
      }
      return strings;
    }
    return nodes.cast<Object>();
  }

  static bool _isAttr(String seg) {
    final s = seg;
    if (s == 'text' ||
        s == 'textNodes' ||
        s == 'ownText' ||
        s == 'html' ||
        s == 'all' ||
        s == 'textContent') {
      return true;
    }
    if (s.startsWith('abs:')) return true;
    if (s.startsWith('data-') || s.startsWith('aria-')) return true;
    // 常见 HTML 属性名
    const attrs = {
      'href', 'src', 'title', 'alt', 'value', 'content', 'id', 'class',
      'name', 'action', 'datetime', 'poster', 'style', 'type', 'srcset',
      'data-src', 'data-original', 'data-url',
    };
    return attrs.contains(s);
  }

  static List<dom.Element> _applyDefaultSegment(List<dom.Element> current,
      String seg, {required bool isFirst}) {
    // 每段都可能带 [...] 索引，如 children[0]、tag.a[1]、tag.a[-1:0]、tr!0
    final selectors = <String>[];
    String stripBracket(String raw) {
      final br = raw.indexOf('[');
      if (br >= 0 && raw.endsWith(']')) {
        selectors.add(raw.substring(br + 1, raw.length - 1).trim());
        return raw.substring(0, br).trim();
      }
      return raw;
    }

    final tokens = seg.split('.');
    final headRaw = stripBracket(tokens[0].trim());
    const kinds = {'class', 'tag', 'id', 'text', 'children', 'tagName'};

    if (kinds.contains(headRaw)) {
      final name = tokens.length > 1 ? stripBracket(tokens[1].trim()) : '';
      for (var i = 2; i < tokens.length; i++) {
        final tt = tokens[i].trim();
        if (tt.isEmpty) continue;
        final br = tt.indexOf('[');
        if (br >= 0 && tt.endsWith(']')) {
          selectors.add(tt.substring(br + 1, tt.length - 1).trim());
          final pre = tt.substring(0, br).trim();
          if (pre.isNotEmpty) selectors.add(pre);
        } else {
          selectors.add(tt);
        }
      }
      List<dom.Element> candidates;
      switch (headRaw) {
        case 'class':
          candidates = _descendants(current, (e) => _hasClass(e, name));
          break;
        case 'tag':
        case 'tagName':
          final t = name.toLowerCase();
          candidates = _descendants(current, (e) => e.localName == t);
          break;
        case 'id':
          candidates = _descendants(current, (e) => e.id == name);
          break;
        case 'text':
          final exact = _descendants(current, (e) => e.text.trim() == name);
          candidates = exact.isNotEmpty
              ? exact
              : _descendants(current, (e) => e.text.contains(name));
          break;
        case 'children':
          candidates = [
            for (final n in current)
              ...n.children
          ];
          break;
        default:
          candidates = const [];
      }
      for (final s in selectors) {
        candidates = _applySelector(candidates, s);
      }
      return candidates;
    }

    // 非关键字：Legado 允许直接写 CSS 风格选择器：
    //   .odd.1 / #author@tbody@tr!0 / a.0 / h3.0.1 / tr!0 / #count span.0:3
    final cssParts = <String>[];
    final leadingDot = tokens[0].isEmpty && tokens.length > 1;
    for (var i = leadingDot ? 1 : 0; i < tokens.length; i++) {
      var t = tokens[i].trim();
      if (t.isEmpty) continue;
      // 末尾粘着的 !n（排除索引）
      final ex = RegExp(r'!(\d+)$').firstMatch(t);
      if (ex != null) {
        selectors.add('!${ex.group(1)}');
        t = t.substring(0, ex.start).trim();
      }
      final br = t.indexOf('[');
      if (br >= 0 && t.endsWith(']')) {
        selectors.add(t.substring(br + 1, t.length - 1).trim());
        t = t.substring(0, br).trim();
      }
      if (t.isEmpty) continue;
      if (int.tryParse(t) != null || RegExp(r'^!?\d+([:,]\d+)*$').hasMatch(t)) {
        selectors.add(t);
        continue;
      }
      if (leadingDot) {
        cssParts.add('.$t');
      } else {
        cssParts.add(i == (leadingDot ? 1 : 0) ? t : '$t');
      }
    }
    final css = cssParts.join();
    if (css.isEmpty) return const [];
    final out = <dom.Element>[];
    final seen = <dom.Element>{};
    for (final root in current) {
      List<dom.Element> found;
      try {
        found = root.querySelectorAll(css).toList();
      } catch (_) {
        found = const [];
      }
      for (final e in found) {
        if (seen.add(e)) out.add(e);
      }
    }
    var candidates = out;
    for (final s in selectors) {
      candidates = _applySelector(candidates, s);
    }
    return candidates;
  }

  static List<dom.Element> _applySelector(List<dom.Element> list, String spec) {
    final s = spec.trim();
    if (s.isEmpty) return list;
    if (s.startsWith('!')) return _applyExclude(list, s.substring(1));
    if (s.contains(':')) return _applyRange(list, s);
    if (s.contains(',')) {
      final out = <dom.Element>[];
      for (final p in s.split(',')) {
        final n = int.tryParse(p.trim());
        if (n == null) continue;
        final i = n < 0 ? list.length + n : n;
        if (i >= 0 && i < list.length) out.add(list[i]);
      }
      return out;
    }
    final n = int.tryParse(s);
    if (n == null) return list;
    final i = n < 0 ? list.length + n : n;
    if (i >= 0 && i < list.length) return [list[i]];
    return const [];
  }

  static List<dom.Element> _applyExclude(List<dom.Element> list, String spec) {
    final idxs = <int>{};
    for (final p in spec.split(',')) {
      final n = int.tryParse(p.trim());
      if (n != null) idxs.add(n < 0 ? list.length + n : n);
    }
    final out = <dom.Element>[];
    for (var i = 0; i < list.length; i++) {
      if (!idxs.contains(i)) out.add(list[i]);
    }
    return out;
  }

  static List<dom.Element> _applyRange(List<dom.Element> list, String spec) {
    final parts = spec.split(':');
    var start = int.tryParse(parts[0].trim());
    var end = parts.length > 1 ? int.tryParse(parts[1].trim()) : null;
    if (start != null && start < 0) start = list.length + start;
    // Legado 的 [-1:0] 表示从倒数第一个取到末尾
    if (start != null && end == 0 && (parts[0].contains('-') || parts[1].trim() == '0')) {
      end = list.length;
    }
    if (end != null && end < 0) end = list.length + end;
    start ??= 0;
    end ??= list.length;
    start = start.clamp(0, list.length);
    end = end.clamp(0, list.length);
    if (end < start) return const [];
    return list.sublist(start, end);
  }

  static List<dom.Element> _descendants(
      List<dom.Element> roots, bool Function(dom.Element) test) {
    final out = <dom.Element>[];
    for (final r in roots) {
      for (final e in _allElements(r)) {
        if (test(e)) out.add(e);
      }
    }
    return out;
  }

  /// 包含自身在内的全部后代元素（文档顺序）。
  static List<dom.Element> _allElements(dom.Node root) {
    final out = <dom.Element>[];
    void walk(dom.Node n) {
      if (n is dom.Element) {
        out.add(n);
        for (final c in n.children) {
          walk(c);
        }
      } else {
        for (final c in n.nodes) {
          walk(c);
        }
      }
    }
    walk(root);
    return out;
  }

  static bool _hasClass(dom.Element e, String cls) {
    if (cls.isEmpty) return false;
    final c = e.attributes['class'];
    if (c == null) return false;
    return c.split(RegExp(r'\s+')).contains(cls);
  }

  static String _nodeText(Object node) {
    if (node is dom.Element) return node.text.trim();
    return node.toString().trim();
  }

  static String? _attrValue(dom.Element n, String attr, String? baseUrl) {
    switch (attr) {
      case 'text':
      case 'textContent':
        return n.text.trim();
      case 'ownText':
        final sb = StringBuffer();
        for (final c in n.nodes) {
          if (c is dom.Text) sb.write(c.text);
        }
        return sb.toString().trim();
      case 'textNodes':
        final sb = StringBuffer();
        for (final c in n.nodes) {
          if (c is dom.Text) sb.write(c.text.trim());
        }
        return sb.toString().trim();
      case 'html':
        return n.innerHtml.trim();
      case 'all':
        return n.outerHtml.trim();
    }
    if (attr.startsWith('abs:')) {
      final name = attr.substring(4);
      final v = n.attributes[name];
      if (v == null) return null;
      return _resolveUrl(baseUrl, v);
    }
    final v = n.attributes[attr];
    return v?.trim();
  }

  static String _resolveUrl(String? base, String href) {
    final h = href.trim();
    if (h.isEmpty) return h;
    try {
      if (base != null && base.isNotEmpty) {
        return Uri.parse(base).resolve(h).toString();
      }
      return Uri.parse(h).toString();
    } catch (_) {
      return h;
    }
  }

  // ---------------------------------------------------------------- @css:

  static List<Object> _evalCss(Object root, String payload,
      {String? baseUrl, required bool asList}) {
    dom.Element? doc;
    if (root is dom.Document) {
      doc = root.documentElement;
    } else if (root is dom.Element) {
      doc = root;
    } else if (root is String) {
      doc = parseHtml(root).documentElement;
    }
    if (doc == null) return const [];

    var selector = payload.trim();
    String? attr;
    // 末尾 @attr
    final at = selector.lastIndexOf('@');
    if (at > 0) {
      final tail = selector.substring(at + 1).trim();
      if (_isAttr(tail)) {
        attr = tail;
        selector = selector.substring(0, at).trim();
      }
    }
    List<dom.Element> nodes;
    try {
      nodes = selector == 'html' || selector == ''
          ? [doc]
          : doc.querySelectorAll(selector).toList();
    } catch (_) {
      return const [];
    }
    if (nodes.isEmpty) return const [];
    if (attr != null) {
      final out = <Object>[];
      for (final n in nodes) {
        final v = _attrValue(n, attr, baseUrl);
        if (v != null) out.add(v);
      }
      return out;
    }
    if (asList) return nodes.cast<Object>();
    return nodes.map((n) => n.text.trim()).toList();
  }

  // ---------------------------------------------------------------- @xpath: 子集

  static List<Object> _evalXPath(Object root, String xpath,
      {String? baseUrl}) {
    dom.Node? docNode;
    if (root is dom.Document) {
      docNode = root;
    } else if (root is dom.Element) {
      docNode = root;
    } else if (root is String) {
      docNode = parseHtml(root);
    }
    if (docNode == null) return const [];
    var xp = xpath.trim();
    if (xp.startsWith('@xpath:')) xp = xp.substring(7).trim();
    if (xp.isEmpty) return const [];

    // 末尾属性 / text() 抽取
    String? attr;
    final mEnd = RegExp(r'/(text\(\)|@[\w:-]+|textNodes|ownText|html)$').firstMatch(xp);
    if (mEnd != null) {
      final t = mEnd.group(1)!;
      xp = xp.substring(0, mEnd.start).trim();
      if (t == 'text()') attr = 'text';
      else if (t.startsWith('@')) attr = t.substring(1);
      else attr = t;
    }
    // 末尾 [1] 这类位置谓词由步骤解析统一处理

    final steps = _parseXPathSteps(xp);
    if (steps == null) return const [];
    if (steps.isEmpty) {
      // 仅属性：作用于根元素
      final el = docNode is dom.Document
          ? docNode.documentElement
          : (docNode is dom.Element ? docNode : null);
      if (el == null) return const [];
      final v = attr == null ? el.text.trim() : _attrValue(el, attr, baseUrl);
      return v == null ? const [] : [v];
    }
    var nodes = <dom.Element>[];
    for (var i = 0; i < steps.length; i++) {
      final st = steps[i];
      List<dom.Element> cand;
      if (i == 0) {
        if (docNode is dom.Document) {
          final de = docNode.documentElement;
          if (de == null) return const [];
          cand = st.descendant ? _allElements(de) : [de];
        } else {
          final el = docNode as dom.Element;
          if (st.descendant) {
            cand = _allElements(el).where((e) => e != el).toList();
          } else {
            cand = _axisElements([el], st);
          }
        }
      } else {
        cand = _axisElements(nodes, st);
      }
      // 标签过滤
      cand = cand.where((e) {
        final t = st.test;
        if (t == '*' || t.isEmpty) return true;
        return e.localName?.toLowerCase() == t.toLowerCase();
      }).toList();
      // 谓词过滤
      for (final p in st.preds) {
        cand = _applyXPred(cand, p);
      }
      nodes = cand;
      if (nodes.isEmpty) return const [];
    }
    if (attr != null) {
      final out = <Object>[];
      for (final n in nodes) {
        final v = _attrValue(n, attr, baseUrl);
        if (v != null) out.add(v);
      }
      return out;
    }
    return nodes.cast<Object>();
  }

  static List<_XStep>? _parseXPathSteps(String xp) {
    final steps = <_XStep>[];
    var i = 0;
    var pendingDesc = false;
    while (i < xp.length) {
      final c = xp[i];
      if (c == '/') {
        if (i + 1 < xp.length && xp[i + 1] == '/') {
          pendingDesc = true;
          i += 2;
        } else {
          pendingDesc = false;
          i++;
        }
        continue;
      }
      if (c == '|') {
        // 联合：只取第一个分支
        break;
      }
      if (c == '[') {
        return null;
      }
      // 读取一个 step 直到下一个 '/'（不在 [] 和引号内）
      final start = i;
      var depth = 0;
      String? q;
      while (i < xp.length) {
        final ch = xp[i];
        if (q != null) {
          if (ch == q) q = null;
        } else if (ch == '"' || ch == "'") {
          q = ch;
        } else if (ch == '[') {
          depth++;
        } else if (ch == ']') {
          depth--;
        } else if (ch == '/' && depth == 0) {
          break;
        }
        i++;
      }
      var seg = xp.substring(start, i).trim();
      if (seg.isEmpty || seg == '.') continue;
      if (seg == '..') {
        steps.add(_XStep(descendant: false, axis: 'parent', test: '*', preds: []));
        continue;
      }
      var axis = pendingDesc ? 'descendant' : 'child';
      if (!pendingDesc && steps.isEmpty) axis = 'child';
      final axisIdx = seg.indexOf('::');
      if (axisIdx >= 0) {
        final ax = seg.substring(0, axisIdx).trim();
        seg = seg.substring(axisIdx + 2).trim();
        axis = ax;
      }
      // 拆分 tag 与谓词
      final br = seg.indexOf('[');
      var tag = br >= 0 ? seg.substring(0, br) : seg;
      tag = tag.split(':').last; // 去命名空间前缀
      final preds = <String>[];
      if (br >= 0) {
        var k = br;
        while (k < seg.length) {
          if (seg[k] == '[') {
            var d = 0;
            var j = k;
            String? q2;
            for (; j < seg.length; j++) {
              final ch = seg[j];
              if (q2 != null) {
                if (ch == q2) q2 = null;
              } else if (ch == '"' || ch == "'") {
                q2 = ch;
              } else if (ch == '[') {
                d++;
              } else if (ch == ']') {
                d--;
                if (d == 0) break;
              }
            }
            if (j < seg.length) {
              preds.add(seg.substring(k + 1, j).trim());
              k = j + 1;
            } else {
              break;
            }
          } else {
            k++;
          }
        }
      }
      steps.add(_XStep(descendant: pendingDesc, axis: axis, test: tag, preds: preds));
      pendingDesc = false;
    }
    return steps;
  }

  static List<dom.Element> _axisElements(List<dom.Element> bases, _XStep st) {
    final cand = <dom.Element>[];
    for (final b in bases) {
      if (st.axis == 'following-sibling') {
        var sib = b.nextElementSibling;
        while (sib != null) {
          cand.add(sib);
          sib = sib.nextElementSibling;
        }
      } else if (st.axis == 'child') {
        cand.addAll(b.children);
      } else if (st.axis == 'self') {
        cand.add(b);
      } else if (st.axis == 'parent') {
        final p = b.parent;
        if (p is dom.Element) cand.add(p);
      } else {
        // descendant / descendant-or-self
        if (st.axis == 'descendant-or-self') cand.add(b);
        cand.addAll(_allElements(b));
      }
    }
    return cand;
  }

  static List<dom.Element> _applyXPred(List<dom.Element> list, String pred) {
    final p = pred.trim();
    if (p.isEmpty) return list;
    final n = int.tryParse(p);
    if (n != null) {
      final i = n < 0 ? list.length + n : n - 1;
      if (i >= 0 && i < list.length) return [list[i]];
      return const [];
    }
    if (p == 'last()') {
      return list.isEmpty ? const [] : [list.last];
    }
    // position() = n / position()=n
    final posM = RegExp(r'^position\(\)\s*=\s*(\d+)$').firstMatch(p);
    if (posM != null) {
      final i = int.parse(posM.group(1)!) - 1;
      if (i >= 0 && i < list.length) return [list[i]];
      return const [];
    }
    // contains(@attr,'val') 或 contains(text(),'val') 或 contains(.,'val')
    final cm = RegExp(r'''^contains\(\s*(@[\w:-]+|text\(\)|\.)\s*,\s*['"]([^'"]*)['"]\s*\)$''').firstMatch(p);
    if (cm != null) {
      final target = cm.group(1)!;
      final val = cm.group(2)!;
      return list.where((e) {
        String s;
        if (target == 'text()' || target == '.') {
          s = e.text;
        } else {
          s = e.attributes[target.substring(1)] ?? '';
        }
        return s.contains(val);
      }).toList();
    }
    final sw = RegExp(r'''^starts-with\(\s*(@[\w:-]+|text\(\)|\.)\s*,\s*['"]([^'"]*)['"]\s*\)$''').firstMatch(p);
    if (sw != null) {
      final target = sw.group(1)!;
      final val = sw.group(2)!;
      return list.where((e) {
        String s;
        if (target == 'text()' || target == '.') {
          s = e.text;
        } else {
          s = e.attributes[target.substring(1)] ?? '';
        }
        return s.startsWith(val);
      }).toList();
    }
    // not(...)
    if (p.startsWith('not(') && p.endsWith(')')) {
      final inner = p.substring(4, p.length - 1).trim();
      final excluded = _applyXPred(list, inner).toSet();
      return list.where((e) => !excluded.contains(e)).toList();
    }
    // @attr 比较：@attr="v" / @attr='v' / @attr!="v"
    final am = RegExp(r'''^(@[\w:-]+|text\(\))\s*(!=|=)\s*['"]([^'"]*)['"]$''').firstMatch(p);
    if (am != null) {
      final target = am.group(1)!;
      final op = am.group(2)!;
      final val = am.group(3)!;
      return list.where((e) {
        String s;
        if (target == 'text()') {
          s = e.text.trim();
        } else {
          s = e.attributes[target.substring(1)] ?? '';
        }
        return op == '=' ? s == val : s != val;
      }).toList();
    }
    // @attr 存在
    final ex = RegExp(r'^@([\w:-]+)$').firstMatch(p);
    if (ex != null) {
      final a = ex.group(1)!;
      return list.where((e) => e.attributes.containsKey(a)).toList();
    }
    // text()="v"
    // 其他复杂谓词：忽略（保留全部）
    return list;
  }

  // ---------------------------------------------------------------- @json: 子集

  static List<Object> _evalJsonPath(Object data, String path) {
    var p = path.trim();
    if (p.startsWith('@json:')) p = p.substring(6).trim();
    if (p == r'$' || p.isEmpty) return <Object>[data];
    if (p.startsWith(r'$.')) p = p.substring(2);
    else if (p.startsWith(r'$')) p = p.substring(1);
    final tokens = <String>[];
    var i = 0;
    final sb = StringBuffer();
    while (i < p.length) {
      final c = p[i];
      if (c == '.') {
        if (sb.isNotEmpty) {
          tokens.add(sb.toString());
          sb.clear();
        }
        if (i + 1 < p.length && p[i + 1] == '.') {
          tokens.add('..');
          i += 2;
        } else {
          i++;
        }
      } else if (c == '[') {
        if (sb.isNotEmpty) {
          tokens.add(sb.toString());
          sb.clear();
        }
        final end = p.indexOf(']', i);
        if (end < 0) break;
        tokens.add('[${p.substring(i + 1, end)}]');
        i = end + 1;
      } else {
        sb.write(c);
        i++;
      }
    }
    if (sb.isNotEmpty) tokens.add(sb.toString());
    if (tokens.isEmpty) return [data];

    List<Object> cur = [data];
    for (var ti = 0; ti < tokens.length; ti++) {
      final t = tokens[ti];
      if (t == '..') continue; // 下一个 token 做递归下降
      final recursive = ti > 0 && tokens[ti - 1] == '..';
      final next = <Object>[];
      if (t.startsWith('[') && t.endsWith(']')) {
        final inner = t.substring(1, t.length - 1).trim();
        if (inner == '*') {
          for (final x in cur) {
            if (x is List) {
              next.addAll(x.whereType<Object>());
            } else if (x is Map) {
              next.addAll(x.values.whereType<Object>());
            }
          }
        } else if ((inner.startsWith("'") && inner.endsWith("'")) ||
            (inner.startsWith('"') && inner.endsWith('"'))) {
          final key = inner.substring(1, inner.length - 1);
          for (final x in cur) {
            if (x is Map && x.containsKey(key)) next.add(x[key]);
          }
        } else if (inner.contains(',')) {
          for (final part in inner.split(',')) {
            _jsonIndexStep(cur, part.trim(), next);
          }
        } else {
          _jsonIndexStep(cur, inner, next);
        }
      } else {
        for (final x in cur) {
          if (recursive) {
            _jsonCollectAll(x, t, next);
          } else {
            if (x is Map && x.containsKey(t)) next.add(x[t]);
            else if (x is List && t == 'length') next.add(x.length);
          }
        }
      }
      cur = next;
      if (cur.isEmpty) return const [];
    }
    // 展开最后一层列表（Legado JSONPath 结果常是列表）
    final out = <Object>[];
    for (final x in cur) {
      if (x is List) {
        out.addAll(x.cast<Object>());
      } else {
        out.add(x);
      }
    }
    return out;
  }

  static void _jsonCollectAll(Object? node, String key, List<Object> out) {
    if (node is Map) {
      if (node.containsKey(key)) out.add(node[key]);
      for (final v in node.values) {
        _jsonCollectAll(v, key, out);
      }
    } else if (node is List) {
      for (final v in node) {
        _jsonCollectAll(v, key, out);
      }
    }
  }

  static void _jsonIndexStep(List<Object> cur, String part, List<Object> next) {
    final idx = int.tryParse(part);
    if (idx == null) return;
    for (final x in cur) {
      if (x is List) {
        final i = idx < 0 ? x.length + idx : idx;
        if (i >= 0 && i < x.length) next.add(x[i]);
      }
    }
  }

  // ---------------------------------------------------------------- 工具

  static RegExp? _tryRegExp(String pattern) {
    try {
      return RegExp(pattern);
    } catch (_) {
      try {
        return RegExp(pattern, caseSensitive: false);
      } catch (_) {
        return null;
      }
    }
  }

  /// 在顶层（不在 [] / () / 引号内）按分隔符拆分。
  static List<String> _splitTop(String s, String sep) {
    final out = <String>[];
    var depth = 0;
    String? q;
    var start = 0;
    for (var i = 0; i < s.length; i++) {
      final c = s[i];
      if (q != null) {
        if (c == q) q = null;
        continue;
      }
      if (c == '"' || c == "'") {
        q = c;
      } else if (c == '[' || c == '(') {
        depth++;
      } else if (c == ']' || c == ')') {
        depth--;
      } else if (depth == 0 &&
          i + sep.length <= s.length &&
          s.substring(i, i + sep.length) == sep) {
        // 不要拆开 ## 或 ||| 之类
        if (sep == '||' && i > 0 && s[i - 1] == '|') continue;
        out.add(s.substring(start, i));
        i += sep.length - 1;
        start = i + 1;
      }
    }
    out.add(s.substring(start));
    return out;
  }
}

class _XStep {
  _XStep({
    required this.descendant,
    required this.axis,
    required this.test,
    required this.preds,
  });
  final bool descendant;
  final String axis;
  final String test;
  final List<String> preds;
}