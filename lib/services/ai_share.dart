import 'dart:ui';

import 'package:share_plus/share_plus.dart';

import '../i18n.dart';

/// 交给系统分享面板（豆包 / Kimi 等 AI App）的文本内容。
class AiSharePayload {
  final String text;
  final String subject;

  const AiSharePayload({required this.text, required this.subject});
}

String _displayWidthTruncate(String s, int maxChars) {
  if (s.length <= maxChars) return s;
  var cut = maxChars;
  // 避免把代理对（emoji 等）切成半个字符
  if (cut > 0 && (s.codeUnitAt(cut) & 0xFC00) == 0xDC00) cut--;
  return s.substring(0, cut);
}

/// 句子分享：带上书名与章节名，方便 AI 理解上下文。
AiSharePayload buildSentenceShare({
  required String book,
  required String chapter,
  required String sentence,
}) {
  final b = StringBuffer()
    ..writeln(T('aiAskSentence'))
    ..writeln()
    ..write(sentence.trim());
  final meta = [book.trim(), chapter.trim()].where((e) => e.isNotEmpty).join(' · ');
  return AiSharePayload(text: b.toString(), subject: meta);
}

/// 章节分享：整章正文（超长截断）并附总结提示词。
AiSharePayload buildChapterShare({
  required String book,
  required String chapter,
  required String content,
  int maxChars = 12000,
}) {
  final body = _displayWidthTruncate(content.trim(), maxChars);
  final b = StringBuffer()
    ..writeln(T('aiAskChapter'))
    ..writeln()
    ..write(body);
  if (body.length < content.trim().length) {
    b
      ..writeln()
      ..write(T('aiTruncated', {'n': '$maxChars'}));
  }
  final meta = [book.trim(), chapter.trim()].where((e) => e.isNotEmpty).join(' · ');
  return AiSharePayload(text: b.toString(), subject: meta);
}

/// 调起系统分享面板；不指定目标 App，由用户在面板里选择（豆包、Kimi 等）。
Future<ShareResult> shareAiPayload(AiSharePayload payload, {Rect? origin}) {
  return SharePlus.instance.share(ShareParams(
    text: payload.text,
    subject: payload.subject,
    title: payload.subject,
    sharePositionOrigin: origin,
  ));
}