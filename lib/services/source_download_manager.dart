// 书源整本抓取的后台任务状态：弹窗最小化后继续抓取，书架底部展示进度。
import 'package:flutter/foundation.dart';

class SourceDownloadManager {
  SourceDownloadManager._();
  static final SourceDownloadManager instance = SourceDownloadManager._();

  final ValueNotifier<bool> active = ValueNotifier<bool>(false);
  final ValueNotifier<String> title = ValueNotifier<String>('');
  final ValueNotifier<String> progress = ValueNotifier<String>('');
  bool _cancel = false;

  bool get isCancelled => _cancel;

  void begin(String bookTitle, String initialMessage) {
    _cancel = false;
    title.value = bookTitle;
    progress.value = initialMessage;
    active.value = true;
  }

  void requestCancel() {
    if (!active.value) return;
    _cancel = true;
    progress.value = '正在取消…';
  }

  void end() {
    active.value = false;
    _cancel = false;
  }
}