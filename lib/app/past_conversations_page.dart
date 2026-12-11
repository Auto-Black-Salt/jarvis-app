import 'package:flutter/material.dart';

import 'chat_log.dart';
import 'chat_log_view.dart';
import 'conversation_archive.dart';
import 'home_page.dart';

String _when(DateTime t) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${t.year}-${two(t.month)}-${two(t.day)}  ${two(t.hour)}:${two(t.minute)}';
}

/// The conversations that were ended by starting a new one.
class PastConversationsPage extends StatelessWidget {
  const PastConversationsPage({super.key, required this.archive});
  final ConversationArchive archive;

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: jarvisDark,
    appBar: AppBar(
      backgroundColor: jarvisDark,
      foregroundColor: Colors.white,
      title: const Text('Past conversations'),
    ),
    body: FutureBuilder<List<PastConversation>>(
      future: archive.list(),
      builder: (context, snapshot) {
        final past = snapshot.data;
        if (past == null) return const SizedBox.shrink();
        if (past.isEmpty) {
          return const Center(
            child: Padding(
              padding: EdgeInsets.all(32),
              child: Text(
                'Nothing here yet. A conversation moves here when you start a new one.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.white54),
              ),
            ),
          );
        }
        return ListView.separated(
          itemCount: past.length,
          separatorBuilder: (_, _) => const Divider(height: 1, color: Color(0x224DE8FF)),
          itemBuilder: (context, i) => ListTile(
            title: Text(
              past[i].title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white),
            ),
            subtitle: Text(_when(past[i].endedAt), style: const TextStyle(color: Colors.white54)),
            trailing: const Icon(Icons.chevron_right, color: Colors.white38),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => _PastConversationPage(conversation: past[i])),
            ),
          ),
        );
      },
    ),
  );
}

class _PastConversationPage extends StatefulWidget {
  const _PastConversationPage({required this.conversation});
  final PastConversation conversation;

  @override
  State<_PastConversationPage> createState() => _PastConversationPageState();
}

class _PastConversationPageState extends State<_PastConversationPage> {
  late final ChatLog _log = ChatLog()..restore(widget.conversation.chat);

  @override
  void dispose() {
    _log.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: jarvisDark,
    appBar: AppBar(
      backgroundColor: jarvisDark,
      foregroundColor: Colors.white,
      title: Text(_when(widget.conversation.endedAt)),
    ),
    body: SafeArea(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: ChatLogView(log: _log),
      ),
    ),
  );
}
