// 书源持久化：应用私有目录 book_sources.json。
import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../models/book_source.dart';
import 'default_book_sources.dart';

class BookSourceStore {
  BookSourceStore._();
  static final BookSourceStore instance = BookSourceStore._();

  static const String _fileName = 'book_sources.json';

  List<BookSource> _sources = [];
  bool _loaded = false;
  Future<void>? _loading;

  List<BookSource> get sources => List.unmodifiable(_sources);

  Future<File> _file() async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/$_fileName');
  }

  Future<List<BookSource>> load({bool force = false}) async {
    if (_loaded && !force) return sources;
    if (_loading != null) {
      await _loading;
      return sources;
    }
    final f = _file();
    _loading = () async {
      try {
        final file = await f;
        if (await file.exists()) {
          final text = await file.readAsString();
          _sources = BookSource.parseList(text, startId: 1);
          // 保持已存的 enabled 状态
          try {
            final arr = jsonDecode(text);
            if (arr is List) {
              for (final s in _sources) {
                dynamic raw;
                for (final item in arr) {
                  if (item is Map &&
                      (item['bookSourceUrl'] ?? '').toString().trim() == s.url &&
                      (item['bookSourceName'] ?? '').toString().trim() == s.name) {
                    raw = item;
                    break;
                  }
                }
                if (raw is Map && raw['_enabled'] is bool) {
                  s.enabled = raw['_enabled'] as bool;
                }
              }
            }
          } catch (_) {}
        }
      } catch (_) {
        _sources = [];
      }
      await _seedBuiltins();
      _loaded = true;
    }();
    await _loading;
    _loading = null;
    return sources;
  }

  /// 首次启动播种内置书源；只执行一次，用户删除后不会回填。
  Future<void> _seedBuiltins() async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      final marker = File('${dir.path}/book_sources_builtin_v1.seeded');
      if (await marker.exists()) return;
      final parsed = BookSource.parseList(defaultBookSourcesJson, startId: 1);
      final existing = _sources.map((s) => '${s.name}|${s.url}').toSet();
      var id = _nextId;
      var added = 0;
      for (final s in parsed) {
        if (!existing.add('${s.name}|${s.url}')) continue;
        s.id = id++;
        s.enabled = true;
        _sources.add(s);
        added++;
      }
      if (added > 0) await save();
      try {
        await marker.writeAsString('1');
      } catch (_) {}
    } catch (_) {}
  }

  Future<void> save() async {
    try {
      final file = await _file();
      await file.writeAsString(jsonEncode(_sources.map((s) => s.toJson()).toList()));
    } catch (_) {}
  }

  int get _nextId {
    var max = 0;
    for (final s in _sources) {
      if (s.id > max) max = s.id;
    }
    return max + 1;
  }

  /// 导入书源 JSON 文本，返回新增数量（按 名称+地址 去重，已存在的跳过）。
  Future<int> importText(String text) async {
    await load();
    final parsed = BookSource.parseList(text, startId: _nextId);
    if (parsed.isEmpty) return 0;
    final existing = _sources.map((s) => '${s.name}|${s.url}').toSet();
    var added = 0;
    var id = _nextId;
    for (final s in parsed) {
      final key = '${s.name}|${s.url}';
      if (!existing.add(key)) continue;
      s.id = id++;
      _sources.add(s);
      added++;
    }
    if (added > 0) await save();
    return added;
  }

  Future<void> remove(int id) async {
    _sources.removeWhere((s) => s.id == id);
    await save();
  }

  Future<void> clear() async {
    _sources.clear();
    await save();
  }

  Future<void> setEnabled(int id, bool enabled) async {
    for (final s in _sources) {
      if (s.id == id) s.enabled = enabled;
    }
    await save();
  }

  List<BookSource> get enabledSources =>
      _sources.where((s) => s.enabled && s.supported).toList();
}