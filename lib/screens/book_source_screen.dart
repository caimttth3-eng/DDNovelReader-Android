// 书源管理：导入 Legado 书源 JSON（文件 / 剪贴板）、启用开关、删除、清空。
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../i18n.dart';
import '../models/book_source.dart';
import '../services/book_source_store.dart';

const _bg = Color(0xFFF5F0E8);
const _ink = Color(0xFF5D3A1A);
const _divider = Color(0xFFB5A58A);

class BookSourceScreen extends StatefulWidget {
  const BookSourceScreen({super.key});

  static Future<void> open(BuildContext context) {
    return Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const BookSourceScreen()),
    );
  }

  @override
  State<BookSourceScreen> createState() => _BookSourceScreenState();
}

class _BookSourceScreenState extends State<BookSourceScreen> {
  final _store = BookSourceStore.instance;
  List<BookSource> _sources = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final list = await _store.load();
    if (!mounted) return;
    setState(() {
      _sources = List.of(list);
      _loading = false;
    });
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _importText(String text) async {
    final n = await _store.importText(text);
    await _reload();
    _toast(n > 0 ? T('sourceImportOk', {'n': n}) : T('sourceImportFail'));
  }

  Future<void> _importFromFile() async {
    try {
      // ignore: deprecated_member_use
      final result = await FilePicker.pickFiles(
        allowMultiple: false,
        type: FileType.custom,
        allowedExtensions: ['json', 'txt'],
      );
      if (result.isEmpty) return;
      final path = result.first.path;
      if (path == null) return;
      final bytes = await File(path).readAsBytes();
      String text;
      try {
        text = utf8.decode(bytes);
      } catch (_) {
        text = utf8.decode(bytes, allowMalformed: true);
      }
      await _importText(text);
    } catch (e) {
      _toast(T('sourceImportFail'));
    }
  }

  Future<void> _importFromClipboard() async {
    String text = '';
    try {
      final data = await Clipboard.getData('text/plain');
      text = data?.text ?? '';
    } catch (_) {}
    if (text.trim().isNotEmpty) {
      final before = _sources.length;
      final n = await _store.importText(text);
      if (n > 0 || before > 0) {
        await _reload();
        if (n > 0) {
          _toast(T('sourceImportOk', {'n': n}));
          return;
        }
      }
    }
    if (!mounted) return;
    await _showPasteDialog();
  }

  Future<void> _showPasteDialog() async {
    final ctrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _bg,
        title: Text(T('sourceImportClipboard'),
            style: const TextStyle(color: _ink, fontSize: 18)),
        content: SizedBox(
          width: double.maxFinite,
          child: TextField(
            controller: ctrl,
            maxLines: 8,
            style: const TextStyle(fontSize: 13, color: _ink),
            decoration: InputDecoration(
              hintText: T('sourceImportPlaceholder'),
              border: const OutlineInputBorder(),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(T('cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(T('sourceConfirmImport')),
          ),
        ],
      ),
    );
    if (ok == true && ctrl.text.trim().isNotEmpty) {
      await _importText(ctrl.text);
    }
  }

  Future<void> _delete(BookSource s) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _bg,
        content: Text(T('sourceDeleteConfirm', {'name': s.name})),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(T('cancel'))),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(T('delete'),
                  style: const TextStyle(color: Colors.red))),
        ],
      ),
    );
    if (ok == true) {
      await _store.remove(s.id);
      await _reload();
    }
  }

  Future<void> _clearAll() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _bg,
        content: Text(T('sourceDeleteAllConfirm')),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(T('cancel'))),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(T('delete'),
                  style: const TextStyle(color: Colors.red))),
        ],
      ),
    );
    if (ok == true) {
      await _store.clear();
      await _reload();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _bg,
      appBar: AppBar(
        backgroundColor: _bg,
        foregroundColor: _ink,
        title: Text(T('bookSourceManage')),
        actions: [
          PopupMenuButton<String>(
            icon: const Icon(Icons.add),
            onSelected: (v) {
              if (v == 'file') _importFromFile();
              if (v == 'clip') _importFromClipboard();
              if (v == 'clear') _clearAll();
            },
            itemBuilder: (_) => [
              PopupMenuItem(
                value: 'file',
                child: Row(children: [
                  const Icon(Icons.file_open_outlined),
                  const SizedBox(width: 8),
                  Text(T('sourceImportFile')),
                ]),
              ),
              PopupMenuItem(
                value: 'clip',
                child: Row(children: [
                  const Icon(Icons.content_paste_go),
                  const SizedBox(width: 8),
                  Text(T('sourceImportClipboard')),
                ]),
              ),
              if (_sources.isNotEmpty)
                PopupMenuItem(
                  value: 'clear',
                  child: Row(children: [
                    const Icon(Icons.delete_sweep_outlined, color: Colors.red),
                    const SizedBox(width: 8),
                    Text(T('sourceDeleteAll'),
                        style: const TextStyle(color: Colors.red)),
                  ]),
                ),
            ],
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _sources.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      T('sourceEmpty'),
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: _ink, fontSize: 14),
                    ),
                  ),
                )
              : ListView.separated(
                  itemCount: _sources.length,
                  separatorBuilder: (_, __) =>
                      const Divider(height: 1, color: _divider),
                  itemBuilder: (ctx, i) {
                    final s = _sources[i];
                    final sub = <String>[
                      if (s.group.isNotEmpty) s.group,
                      if (s.url.isNotEmpty) s.url,
                    ].join(' · ');
                    return ListTile(
                      title: Text(
                        s.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: s.supported ? _ink : _ink.withValues(alpha: 0.5),
                          fontSize: 15,
                        ),
                      ),
                      subtitle: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (sub.isNotEmpty)
                            Text(sub,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 12)),
                          if (!s.supported)
                            Text(
                              T('sourceUnsupportedTip',
                                  {'reason': s.unsupportedReason}),
                              style: const TextStyle(
                                  fontSize: 12, color: Colors.redAccent),
                            ),
                        ],
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Switch(
                            value: s.enabled && s.supported,
                            activeThumbColor: _ink,
                            onChanged: s.supported
                                ? (v) async {
                                    await _store.setEnabled(s.id, v);
                                    await _reload();
                                  }
                                : null,
                          ),
                          IconButton(
                            icon: const Icon(Icons.delete_outline, size: 20),
                            onPressed: () => _delete(s),
                          ),
                        ],
                      ),
                    );
                  },
                ),
    );
  }
}