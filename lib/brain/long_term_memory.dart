import 'agent.dart';
import 'chat_model.dart';
import 'language.dart';

/// Jarvis's lasting memory: short notes about the person and about what was
/// talked about. When a conversation grows long, its older part is taken out
/// of the conversation and worked into the notes by the model, so that every
/// question is sent with the notes and only the recent messages.
class LongTermMemory {
  LongTermMemory({required this.model, this.notes = '', this.now = DateTime.now});

  /// The clock, so that the notes can carry real dates.
  final DateTime Function() now;

  /// A conversation longer than this many messages is compressed...
  static const int compressAbove = 16;

  /// ...down to this many of its newest messages.
  static const int keepRecent = 6;

  /// The notes never grow beyond this many characters.
  static const int maxNotesLength = 2000;

  static const String _instructions = '''
You keep the long-term memory of Jarvis, a small desk robot that talks with one person.
You get the notes so far and a part of a conversation. Write the new notes that replace the old ones.
- Keep lasting facts about the person: name, people and pets, likes and dislikes, plans, things they asked Jarvis to remember.
- Keep one short line for each topic that was talked about.
- Keep what is still true in the old notes. When something changed, keep the newer fact.
- Write days and dates in full ("on 18 December 2026"), never "tomorrow" or "next Friday".
- Leave out small talk, greetings and anything Jarvis could not answer.
Write plain short lines, at most 250 words in all. Write only the notes, nothing else.''';

  /// The language the notes are written in.
  Language language = Language.english;

  /// May be replaced (new settings).
  ChatModel model;
  String notes;

  /// Works the older part of [agent]'s conversation into the notes, when it
  /// has grown long; with [everything], all of it, however short. Answers
  /// whether the notes changed. When the model fails, nothing changes.
  Future<bool> compress(Agent agent, {bool everything = false}) async {
    agent.notes = notes;
    if (!everything && agent.history.length <= compressAbove) return false;
    final older = agent.older(keep: everything ? 0 : keepRecent);
    final said = [
      for (final m in older)
        if (m.content.trim().isNotEmpty && (m.role == 'user' || m.role == 'assistant'))
          '${m.role == 'user' ? 'Person' : 'Jarvis'}: ${m.content.replaceFirst(_faceTag, '').trim()}',
    ];
    if (said.isEmpty) return false;

    final written = StringBuffer();
    try {
      final events = model.send([
        ChatMessage(
          role: 'system',
          content: '$_instructions\nWrite the notes in ${language.name}.',
        ),
        ChatMessage(
          role: 'user',
          content:
              'Today is ${now().toIso8601String().substring(0, 10)}.\n\n'
              'Notes so far:\n${notes.isEmpty ? '(none)' : notes}\n\n'
              'Conversation:\n${said.join('\n')}',
        ),
      ], maxTokens: 600);
      await for (final event in events) {
        if (event is TextDelta) written.write(event.text);
      }
    } catch (_) {
      return false;
    }
    var next = written.toString().trim();
    if (next.isEmpty) return false;
    if (next.length > maxNotesLength) next = next.substring(0, maxNotesLength).trimRight();

    // Only now is the older part taken out of the conversation.
    if (!agent.dropOldest(older)) return false;
    notes = next;
    agent.notes = next;
    return true;
  }

  /// Forgets everything that was noted.
  void erase(Agent agent) {
    notes = '';
    agent.notes = '';
  }

  static final _faceTag = RegExp(r'^\s*\[\w+\]\s*');
}
