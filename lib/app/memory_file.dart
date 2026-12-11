import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../brain/chat_model.dart';
import 'chat_log.dart';

/// The conversation as it is kept between runs of the app: what the brain
/// remembers, and what the chat on the screen shows.
class Memory {
  const Memory({this.history = const [], this.chat = const [], this.notes = '', this.notesAt});
  final List<ChatMessage> history;
  final List<ChatEntry> chat;

  /// The long-term notes, and when they were last written.
  final String notes;
  final DateTime? notesAt;
}

/// Of two copies of the notes (with the time each was written), the newer
/// one. A copy without a time is older than one with.
(String, DateTime?) newerNotes((String, DateTime?) phone, (String, DateTime?)? cloud) {
  if (cloud == null) return phone;
  final p = phone.$2, c = cloud.$2;
  if (c == null) return phone;
  if (p == null) return cloud;
  return c.isAfter(p) ? cloud : phone;
}

String encodeMemory(
  List<ChatMessage> history,
  List<ChatEntry> chat, {
  String notes = '',
  DateTime? notesAt,
}) => jsonEncode({
  'notes': notes,
  if (notesAt != null) 'notesAt': notesAt.toUtc().toIso8601String(),
  'history': [
    for (final m in history)
      {
        'role': m.role,
        'content': m.content,
        if (m.toolCallId != null) 'toolCallId': m.toolCallId,
        if (m.toolCalls.isNotEmpty)
          'toolCalls': [
            for (final c in m.toolCalls) {'id': c.id, 'name': c.name, 'arguments': c.argumentsJson},
          ],
      },
  ],
  'chat': [
    for (final e in chat) {'jarvis': e.byJarvis, 'text': e.text},
  ],
});

/// Reads what [encodeMemory] wrote. Anything unreadable is an empty memory.
Memory decodeMemory(String text) {
  try {
    final data = jsonDecode(text) as Map<String, dynamic>;
    return Memory(
      notes: (data['notes'] as String?) ?? '',
      notesAt: DateTime.tryParse((data['notesAt'] as String?) ?? ''),
      history: [
        for (final m in (data['history'] as List).cast<Map<String, dynamic>>())
          ChatMessage(
            role: m['role'] as String,
            content: m['content'] as String,
            toolCallId: m['toolCallId'] as String?,
            toolCalls: [
              for (final c in ((m['toolCalls'] as List?) ?? const []).cast<Map<String, dynamic>>())
                ToolCall(
                  id: c['id'] as String,
                  name: c['name'] as String,
                  argumentsJson: c['arguments'] as String,
                ),
            ],
          ),
      ],
      chat: [
        for (final e in (data['chat'] as List).cast<Map<String, dynamic>>())
          ChatEntry(byJarvis: e['jarvis'] as bool, text: e['text'] as String),
      ],
    );
  } catch (_) {
    return const Memory();
  }
}

/// Keeps the conversation in the app's own folder on the phone.
class MemoryFile {
  File? _file;

  Future<Memory> load() async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      final file = _file = File('${dir.path}/conversation.json');
      if (!await file.exists()) return const Memory();
      return decodeMemory(await file.readAsString());
    } catch (e) {
      debugPrint('memory: could not read: $e');
      return const Memory();
    }
  }

  Future<void> save(
    List<ChatMessage> history,
    List<ChatEntry> chat, {
    String notes = '',
    DateTime? notesAt,
  }) async {
    try {
      await _file?.writeAsString(
        encodeMemory(history, chat, notes: notes, notesAt: notesAt),
        flush: true,
      );
    } catch (e) {
      debugPrint('memory: could not write: $e');
    }
  }
}
