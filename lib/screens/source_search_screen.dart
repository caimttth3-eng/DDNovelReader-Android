// 书源搜索：在已启用的书源里搜书、看详情、抓取整本保存为本地 TXT 并加入书架。
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';

import '../i18n.dart';
import '../models/book.dart';
import '../models/book_source.dart';
import '../models/progress.dart';
import '../services/app_storage.dart';
import '../services/source_download_manager.dart';
import '../services/book_parser.dart';
import '../services/book_source_engine.dart';
import '../services/book_source_store.dart';
import 'book_source_screen.dart';

const _bg = Color(0xFFF5F0E8);
const _ink = Color(0xFF5D3A1A);
const _divider = Color(0xFFB5A58A);

class SourceSearchScreen extends StatefulWidget {
  const SourceSearchScreen({super.key});

  static Future<void> open(BuildContext context) {
    return Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const SourceSearchScreen()),
    );
  }

  @override
  State<SourceSearchScreen> createState() => _SourceSearchScreenState();
}

class _SourceSearchScreenState extends State<SourceSearchScreen> {
  final _store = BookSourceStore.instance;
  final _engine = BookSourceEngine();
  final _ctrl = TextEditingController();
  final _focus = FocusNode();

  List<BookSource> _sources = [];
  List<SourceSearchResult> _results = [];
  bool _searching = false;
  bool _searched = false;
  int _failed = 0;
  String? _notice;

  @override
  void initState() {
    super.initState();
    _loadSources();
  }

  Future<void> _loadSources() async {
    final list = await _store.load();
    if (!mounted) return;
    setState(() => _sources = List.of(list));
  }

  @override
  void dispose() {
    _ctrl.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final key = _ctrl.text.trim();
    if (key.isEmpty || _searching) return;
    _focus.unfocus();
    await _loadSources();
    final enabled = _store.enabledSources;
    if (enabled.isEmpty) {
      setState(() {
        _notice = T('sourceNoEnabled');
        _results = [];
        _searched = true;
      });
      return;
    }
    setState(() {
      _searching = true;
      _searched = false;
      _results = [];
      _failed = 0;
      _notice = null;
    });
    final collected = <SourceSearchResult>[];
    var failed = 0;
    await Future.wait(enabled.map((s) async {
      try {
        final r = await _engine.search(s, key).timeout(const Duration(seconds: 20));
        collected.addAll(r);
      } catch (_) {
        failed++;
      }
    }));
    if (!mounted) return;
    // 按书名+作者去重（同一本在多源出现时保留第一个）
    final seen = <String>{};
    final merged = <SourceSearchResult>[];
    for (final r in collected) {
      final k = '${r.name}|${r.author}';
      if (seen.add(k)) merged.add(r);
    }
    setState(() {
      _searching = false;
      _searched = true;
      _results = merged;
      _failed = failed;
    });
  }

  String _shortErr(Object e) {
    var s = e.toString();
    s = s.replaceFirst(RegExp(r'^(HttpException|StateError|Exception):\s*'), '');
    if (s.length > 80) s = '${s.substring(0, 80)}…';
    return s;
  }

  Future<void> _openDetail(SourceSearchResult res) async {
    BookSource? source;
    for (final s in _store.sources) {
      if (s.id == res.sourceId) {
        source = s;
        break;
      }
    }
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: _bg,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) => _DetailSheet(
        result: res,
        source: source,
        engine: _engine,
        onAdd: (info) {
          Navigator.of(ctx).pop();
          _downloadAndAdd(res, source!, info);
        },
      ),
    );
  }

  Future<void> _downloadAndAdd(
      SourceSearchResult res, BookSource source, SourceBookInfo info) async {
    final title = info.name.isNotEmpty ? info.name : res.name;
    final mgr = SourceDownloadManager.instance;
    mgr.begin(title, T('sourceFetchingToc'));
    final progress = mgr.progress;
    BuildContext? dialogCtx;
    var closed = false;
    void minimizeDialog() {
      if (closed) return;
      closed = true;
      final c = dialogCtx;
      if (c != null && c.mounted) Navigator.of(c).pop();
    }
    final dialogFuture = showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) {
        dialogCtx = ctx;
        return PopScope(
          canPop: false,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) minimizeDialog();
          },
          child: AlertDialog(
            backgroundColor: _bg,
            title: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis),
            content: ValueListenableBuilder<String>(
              valueListenable: progress,
              builder: (_, v, __) => Row(
                children: [
                  const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Text(v,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 13, color: _ink)),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: minimizeDialog,
                child: const Text('最小化'),
              ),
              TextButton(
                onPressed: mgr.requestCancel,
                child: Text(T('cancel')),
              ),
            ],
          ),
        );
      },
    );
    var closed2 = false;
    void closeDialog() {
      if (closed2) return;
      closed2 = true;
      minimizeDialog();
    }

    String? err;
    try {
      final text = await _engine.downloadBook(
        source,
        info,
        res.bookUrl,
        onProgress: (done, total, name) {
          progress.value = T('sourceFetchProgress',
              {'done': done, 'total': total, 'name': name});
        },
        isCancelled: () => mgr.isCancelled,
      );
      final id = '${DateTime.now().microsecondsSinceEpoch}_${title.hashCode}';
      final dir = await getApplicationDocumentsDirectory();
      final bookDir = Directory('${dir.path}/books');
      if (!await bookDir.exists()) await bookDir.create(recursive: true);
      final path = '${bookDir.path}/$id.txt';
      await File(path).writeAsString(text);
      final book = await BookParser.parseInBackground(
        id: id,
        filePath: path,
        title: title,
        format: BookFormat.txt,
        addedAt: DateTime.now(),
      );
      final meta = BookMeta(
        id: id,
        title: title,
        filePath: path,
        format: BookFormat.txt.name,
        addedAt: DateTime.now(),
        parseOk: book.parseOk,
        parseError: book.parseError,
        contentKey: book.contentKey,
        totalChars: book.totalDisplayLength,
        chapterCount: book.chapterCount,
      );
      await AppStorage().addBook(meta);
    } catch (e) {
      err = e.toString().contains('已取消') ? T('sourceCancelled') : T('sourceAddFailed', {'err': _shortErr(e)});
    }
    mgr.end();
    closeDialog();
    await dialogFuture;
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(err ?? T('sourceAddDone')),
        duration: const Duration(seconds: 3),
      ));
  }

  @override
  Widget build(BuildContext context) {
    final hint = _searched
        ? (_results.isEmpty
            ? (_notice ??
                (_failed > 0
                    ? '${T('sourceSearchEmpty')}（${T('sourceSearchFailed', {'n': _failed})}）'
                    : T('sourceSearchEmpty')))
            : null)
        : null;
    return Scaffold(
      backgroundColor: _bg,
      appBar: AppBar(
        backgroundColor: _bg,
        foregroundColor: _ink,
        title: Text(T('bookSourceSearch')),
        actions: [
          IconButton(
            tooltip: T('bookSourceManage'),
            icon: const Icon(Icons.tune),
            onPressed: () {
              BookSourceScreen.open(context).then((_) {
                if (mounted) _loadSources();
              });
            },
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _ctrl,
                    focusNode: _focus,
                    textInputAction: TextInputAction.search,
                    onSubmitted: (_) => _search(),
                    style: const TextStyle(fontSize: 15, color: _ink),
                    decoration: InputDecoration(
                      hintText: T('sourceSearchHint'),
                      isDense: true,
                      filled: true,
                      fillColor: Colors.white,
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 10),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: const BorderSide(color: _divider),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: const BorderSide(color: _divider),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: _ink,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 12),
                  ),
                  onPressed: _searching ? null : _search,
                  child: Text(T('sourceSearch')),
                ),
              ],
            ),
          ),
          if (_searching)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                  const SizedBox(width: 8),
                  Text(T('sourceSearching'),
                      style: const TextStyle(fontSize: 12, color: _ink)),
                ],
              ),
            )
          else if (_results.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(
                T('sourceResultCount',
                    {'n': _sources.where((s) => s.enabled && s.supported).length, 'm': _results.length}),
                style: const TextStyle(fontSize: 12, color: _ink),
              ),
            ),
          if (hint != null)
            Expanded(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(hint,
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 14, color: _ink)),
                ),
              ),
            )
          else
            Expanded(
              child: ListView.separated(
                itemCount: _results.length,
                separatorBuilder: (_, __) =>
                    const Divider(height: 1, color: _divider),
                itemBuilder: (ctx, i) {
                  final r = _results[i];
                  final sub = [r.author, r.kind, r.sourceName]
                      .where((e) => e.trim().isNotEmpty)
                      .join(' · ');
                  return ListTile(
                    title: Text(r.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 15, color: _ink)),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (sub.isNotEmpty)
                          Text(sub,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 12)),
                        if (r.lastChapter.isNotEmpty)
                          Text(r.lastChapter,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 11)),
                      ],
                    ),
                    onTap: () => _openDetail(r),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}

class _DetailSheet extends StatefulWidget {
  const _DetailSheet({
    required this.result,
    required this.source,
    required this.engine,
    required this.onAdd,
  });

  final SourceSearchResult result;
  final BookSource? source;
  final BookSourceEngine engine;
  final void Function(SourceBookInfo info) onAdd;

  @override
  State<_DetailSheet> createState() => _DetailSheetState();
}

class _DetailSheetState extends State<_DetailSheet> {
  SourceBookInfo? _info;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final r = widget.result;
    var info = SourceBookInfo(
      name: r.name,
      author: r.author,
      intro: r.intro,
      kind: r.kind,
      lastChapter: r.lastChapter,
      coverUrl: r.coverUrl,
      tocUrl: '',
    );
    final src = widget.source;
    if (src != null && src.supported) {
      try {
        info = await widget.engine
            .bookInfo(src, r.bookUrl, fallback: r)
            .timeout(const Duration(seconds: 20));
      } catch (_) {}
    }
    if (!mounted) return;
    setState(() {
      _info = info;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final r = widget.result;
    final info = _info;
    final name = (info?.name.isNotEmpty ?? false) ? info!.name : r.name;
    final author = (info?.author.isNotEmpty ?? false) ? info!.author : r.author;
    final intro = (info?.intro.isNotEmpty ?? false) ? info!.intro : r.intro;
    final kind = (info?.kind.isNotEmpty ?? false) ? info!.kind : r.kind;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(name,
                style: const TextStyle(
                    fontSize: 18, fontWeight: FontWeight.bold, color: _ink)),
            if (author.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(author,
                    style:
                        const TextStyle(fontSize: 13, color: Color(0xFF8A6A4A))),
              ),
            if (kind.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    for (final k in kind.split(RegExp(r'[,，\s]+')))
                      if (k.trim().isNotEmpty)
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: _ink.withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(k.trim(),
                              style:
                                  const TextStyle(fontSize: 11, color: _ink)),
                        ),
                  ],
                ),
              ),
            const SizedBox(height: 10),
            if (_loading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 12),
                child: LinearProgressIndicator(minHeight: 2),
              )
            else
              ConstrainedBox(
                constraints: BoxConstraints(
                    maxHeight: MediaQuery.of(context).size.height * 0.35),
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (intro.isNotEmpty)
                        Text(intro,
                            style: const TextStyle(
                                fontSize: 13, height: 1.5, color: _ink)),
                      if (info != null && info.lastChapter.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Text('${info.lastChapter}',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 12, color: Color(0xFF8A6A4A))),
                        ),
                    ],
                  ),
                ),
              ),
            const SizedBox(height: 14),
            Text(
              T('sourceAddDesc'),
              style: const TextStyle(fontSize: 11, color: Color(0xFF8A6A4A)),
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: _ink,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                ),
                onPressed: (_loading || widget.source == null)
                    ? null
                    : () => widget.onAdd(
                          info ??
                              SourceBookInfo(
                                name: name,
                                author: author,
                                intro: intro,
                                kind: kind,
                                lastChapter: r.lastChapter,
                                coverUrl: r.coverUrl,
                              ),
                        ),
                child: Text(T('sourceAddToShelf')),
              ),
            ),
          ],
        ),
      ),
    );
  }
}