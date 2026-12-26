// 接收系统「分享」/「用其他应用打开」传来的文件（Android 原生侧复制到私有目录后给出路径）。
import 'package:flutter/services.dart';

class ShareIntentService {
  static const MethodChannel _ch = MethodChannel('com.ddnovelreader/share_intent');

  /// 取出尚未处理的分享文件路径（冷启动和热启动都走这里）。
  static Future<List<String>> takeSharedFiles() async {
    try {
      final r = await _ch.invokeMethod<List<dynamic>>('getSharedFiles');
      if (r == null) return const [];
      return r.whereType<String>().toList();
    } catch (_) {
      return const [];
    }
  }

  /// 应用已在前台时再次收到分享，原生侧发 onShared 通知。
  static void setListener(Future<void> Function() onShared) {
    _ch.setMethodCallHandler((call) async {
      if (call.method == 'onShared') {
        await onShared();
      }
      return null;
    });
  }
}