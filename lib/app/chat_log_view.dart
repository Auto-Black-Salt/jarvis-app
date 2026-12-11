import 'package:flutter/material.dart';

import 'chat_log.dart';

/// The chat as bubbles, newest at the bottom. The bubbles are see-through
/// and the list fades out at the top, so what lies behind stays visible.
class ChatLogView extends StatelessWidget {
  const ChatLogView({super.key, required this.log});
  final ChatLog log;

  static const _glow = Color(0xFF4DE8FF);

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<List<ChatEntry>>(
        valueListenable: log,
        builder: (context, entries, _) => ShaderMask(
          blendMode: BlendMode.dstIn,
          shaderCallback: (rect) => const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Colors.transparent, Colors.black],
            stops: [0, 0.12],
          ).createShader(rect),
          child: ListView.builder(
            // Reversed: the newest bubble stays in view without scrolling.
            reverse: true,
            padding: const EdgeInsets.only(top: 32, bottom: 8),
            itemCount: entries.length,
            itemBuilder: (context, i) => _Bubble(entries[entries.length - 1 - i]),
          ),
        ),
      );
}

class _Bubble extends StatelessWidget {
  const _Bubble(this.entry);
  final ChatEntry entry;

  @override
  Widget build(BuildContext context) {
    final jarvis = entry.byJarvis;
    return Align(
      alignment: jarvis ? Alignment.centerLeft : Alignment.centerRight,
      child: Container(
        constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.78),
        margin: const EdgeInsets.symmetric(vertical: 5),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: jarvis ? const Color(0xB30C1320) : const Color(0x99182234),
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(16),
            topRight: const Radius.circular(16),
            bottomLeft: Radius.circular(jarvis ? 4 : 16),
            bottomRight: Radius.circular(jarvis ? 16 : 4),
          ),
          border: Border.all(
              color: jarvis
                  ? ChatLogView._glow.withValues(alpha: 0.35)
                  : Colors.white.withValues(alpha: 0.12)),
        ),
        child: Text(
          entry.text,
          style: TextStyle(
              color: jarvis ? Colors.white : Colors.white70, fontSize: 16, height: 1.35),
        ),
      ),
    );
  }
}
