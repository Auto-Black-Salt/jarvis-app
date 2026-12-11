import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../brain/chat_model.dart';
import 'chat_log.dart';
import 'memory_file.dart';

/// A conversation that was ended by starting a new one.
class PastConversation {
  const PastConversation({
    required this.endedAt,
    required this.title,
    required this.chat,
    required this.history,
  });
  final DateTime endedAt;

  /// The first thing the person said.
  final String title;
  final List<ChatEntry> chat;
  final List<ChatMessage> history;
}

/// Every ended conversation, one file each, in the app's own folder on the
/// phone. Nothing here is ever deleted by the app.
class ConversationArchive {
  ConversationArchive(this._home);

  /// Where the app keeps its files.
  final Future<Directory> Function() _home;

  static const int _titleLength = 60;

  Future<Directory> _folder() async {
    final dir = Directory('${(await _home()).path}/conversations');
    await dir.create(recursive: true);
    return dir;
  }

  /// Puts a conversation away. An empty one is not kept.
  Future<void> add(
    List<ChatMessage> history,
    List<ChatEntry> chat, {
    required DateTime endedAt,
  }) async {
    if (chat.isEmpty) return;
    try {
      final dir = await _folder();
      final stamp = endedAt.toIso8601String().substring(0, 19).replaceAll(':', '-');
      var file = File('${dir.path}/$stamp.json');
      for (var n = 2; await file.exists(); n++) {
        file = File('${dir.path}/$stamp-$n.json');
      }
      final body = jsonDecode(encodeMemory(history, chat)) as Map<String, dynamic>
        ..remove('notes')
        ..['endedAt'] = endedAt.toIso8601String();
      await file.writeAsString(jsonEncode(body), flush: true);
    } catch (e) {
      debugPrint('archive: could not write: $e');
    }
  }

  /// All past conversations, newest first.
  Future<List<PastConversation>> list() async {
    final past = <PastConversation>[];
    try {
      final dir = await _folder();
      await for (final file in dir.list()) {
        if (file is! File || !file.path.endsWith('.json')) continue;
        try {
          final text = await file.readAsString();
          final endedAt = DateTime.parse(
            (jsonDecode(text) as Map<String, dynamic>)['endedAt'] as String,
          );
          final memory = decodeMemory(text);
          if (memory.chat.isEmpty) continue;
          final first = memory.chat.firstWhere((e) => !e.byJarvis, orElse: () => memory.chat.first);
          var title = first.text.trim();
          if (title.length > _titleLength) {
            title = '${title.substring(0, _titleLength - 1).trimRight()}…';
          }
          past.add(
            PastConversation(
              endedAt: endedAt,
              title: title,
              chat: memory.chat,
              history: memory.history,
            ),
          );
        } catch (_) {
          // An unreadable file is left where it is and not shown.
        }
      }
    } catch (e) {
      debugPrint('archive: could not read: $e');
    }
    past.sort((a, b) => b.endedAt.compareTo(a.endedAt));
    return past;
  }
}
