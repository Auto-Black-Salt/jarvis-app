import 'package:flutter/foundation.dart';

import '../conversation/conversation.dart';

/// One bubble in the chat: a question, or a whole answer.
@immutable
class ChatEntry {
  const ChatEntry({required this.byJarvis, required this.text});
  final bool byJarvis;
  final String text;
}

/// What was said in this session, newest last. Sentences of one answer are
/// joined into one bubble as they are spoken.
class ChatLog extends ValueNotifier<List<ChatEntry>> {
  ChatLog({this.keep = 200}) : super(const []);

  /// How many bubbles are kept.
  final int keep;

  /// Starts a new, empty chat.
  void clear() => value = const [];

  /// Shows an earlier chat again.
  void restore(List<ChatEntry> entries) => value = List.unmodifiable(entries);

  void add(Spoken spoken) {
    final entries = [...value];
    if (spoken.byJarvis && entries.isNotEmpty && entries.last.byJarvis) {
      entries.last = ChatEntry(byJarvis: true, text: '${entries.last.text} ${spoken.text}');
    } else {
      entries.add(ChatEntry(byJarvis: spoken.byJarvis, text: spoken.text));
    }
    if (entries.length > keep) entries.removeRange(0, entries.length - keep);
    value = List.unmodifiable(entries);
  }
}
