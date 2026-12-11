import 'dart:math';

import 'package:flutter/material.dart';

import '../conversation/conversation.dart';
import '../link/ble_robot_link.dart';
import '../link/pairing.dart';
import '../speech/speech.dart';
import 'chat_log_view.dart';
import 'jarvis_controller.dart';
import 'past_conversations_page.dart';
import 'scan_page.dart';
import 'settings_page.dart';

const jarvisDark = Color(0xFF05080F);
const jarvisGlow = Color(0xFF4DE8FF);

class HomePage extends StatefulWidget {
  const HomePage({super.key, required this.controller});
  final JarvisController controller;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _pulse =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 1600))..repeat();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Coming back from iOS Settings: a better voice may have been installed.
    if (state == AppLifecycleState.resumed && widget.controller.ready.value) {
      widget.controller.refreshVoice();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    return Scaffold(
      backgroundColor: jarvisDark,
      body: SafeArea(
        child: ListenableBuilder(
          listenable: Listenable.merge([c.ready, c.problem]),
          builder: (context, _) {
            if (c.problem.value != null) return _Message(c.problem.value!);
            if (!c.ready.value) return const _Message('Starting…');
            return ListenableBuilder(
              listenable: Listenable.merge(
                  [c.robotConnected, c.conversation.state, c.chat, c.voice, c.echoTest, c.language, c.link.status]),
              builder: (context, _) => _body(context, c),
            );
          },
        ),
      ),
    );
  }

  Widget _body(BuildContext context, JarvisController c) {
    final state = c.robotConnected.value ? c.conversation.state.value : ConversationState.disconnected;
    final chatting = c.chat.value.isNotEmpty;
    final link = c.link.status.value;
    final needsCode = link == LinkStatus.unpaired || link == LinkStatus.refused;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Column(
        children: [
          Row(
            children: [
              const Text('JARVIS',
                  style: TextStyle(
                      color: jarvisGlow, fontSize: 15, letterSpacing: 6, fontWeight: FontWeight.w600)),
              const Spacer(),
              if (c.chat.value.isNotEmpty)
                IconButton(
                  tooltip: 'New conversation',
                  icon: const Icon(Icons.add_comment_outlined, color: Colors.white70),
                  onPressed: () => _newConversation(context, c),
                ),
              IconButton(
                tooltip: 'Past conversations',
                icon: const Icon(Icons.history, color: Colors.white70),
                onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
                    builder: (_) => PastConversationsPage(archive: c.archive))),
              ),
              IconButton(
                tooltip: 'Settings',
                icon: const Icon(Icons.settings_outlined, color: Colors.white70),
                onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(builder: (_) => SettingsPage(controller: c))),
              ),
            ],
          ),
          if (c.voice.value == VoiceQuality.compact)
            _Banner('Download a better ${c.language.value.name} voice in iOS Settings'),
          if (c.echoTest.value) const _Banner('Speech test: Jarvis repeats what it hears'),
          Expanded(
            child: Stack(
              children: [
                // The face sits behind; the chat scrolls in front of it.
                Align(
                  alignment: const Alignment(0, -0.35),
                  child: SizedBox(
                    width: 260,
                    height: 260,
                    child: AnimatedBuilder(
                      animation: _pulse,
                      builder: (context, _) =>
                          CustomPaint(painter: _OrbPainter(state: state, phase: _pulse.value)),
                    ),
                  ),
                ),
                if (chatting)
                  Positioned.fill(child: ChatLogView(log: c.chat))
                else
                  Align(
                    alignment: const Alignment(0, 0.75),
                    child: Text(_hint(state, link),
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Colors.white54, fontSize: 15)),
                  ),
              ],
            ),
          ),
          if (needsCode)
            FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: jarvisGlow, foregroundColor: jarvisDark),
              icon: const Icon(Icons.qr_code_scanner),
              label: const Text("Scan the robot's code"),
              onPressed: () => scanRobot(context, c),
            ),
          Padding(
            padding: const EdgeInsets.only(top: 6, bottom: 14),
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 250),
              child: Text(
                _title(state, link),
                key: ValueKey('$state $link'),
                style: TextStyle(
                    color: chatting ? jarvisGlow : Colors.white,
                    fontSize: chatting ? 15 : 24,
                    letterSpacing: chatting ? 1.5 : 0,
                    fontWeight: FontWeight.w500),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _newConversation(BuildContext context, JarvisController c) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: const Color(0xFF0C1320),
        title: const Text('Start a new conversation?', style: TextStyle(color: Colors.white)),
        content: const Text('This chat moves to your past conversations. Nothing is deleted, and Jarvis keeps short notes of it in its memory.',
            style: TextStyle(color: Colors.white70)),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(context).pop(false), child: const Text('Cancel')),
          TextButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('New conversation')),
        ],
      ),
    );
    if (yes == true) await c.newConversation();
  }

  static String _title(ConversationState s, LinkStatus link) => switch (s) {
        ConversationState.disconnected => switch (link) {
            LinkStatus.unpaired => 'Not paired yet',
            LinkStatus.refused => 'The robot does not know this phone',
            _ => 'Looking for the robot',
          },
        ConversationState.idle => 'Ready',
        ConversationState.listening => 'Listening',
        ConversationState.thinking => 'Thinking',
        ConversationState.speaking => 'Speaking',
      };

  static String _hint(ConversationState s, LinkStatus link) => switch (s) {
        ConversationState.disconnected => switch (link) {
            LinkStatus.unpaired => "Scan the code on the robot's screen to make it yours.",
            LinkStatus.refused =>
              'It was paired again. On the robot: swipe left, "Pair a phone", then scan the new code.',
            _ => 'Switch the robot on and keep it nearby.',
          },
        ConversationState.idle => 'Say "Jarvis" to the robot.',
        _ => 'You can lock the phone. Jarvis keeps working.',
      };
}

/// Opens the scanner and pairs with the robot whose code was read.
Future<void> scanRobot(BuildContext context, JarvisController c) async {
  final scanned = await Navigator.of(context)
      .push(MaterialPageRoute<RobotPairing>(builder: (_) => const ScanPage()));
  if (scanned != null) await c.pairWith(scanned);
}

class _Message extends StatelessWidget {
  const _Message(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Text(text,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white70, fontSize: 16)),
        ),
      );
}

class _Banner extends StatelessWidget {
  const _Banner(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        margin: const EdgeInsets.only(top: 8),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: const Color(0x33FFB84D),
          border: Border.all(color: const Color(0x88FFB84D)),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text(text, style: const TextStyle(color: Color(0xFFFFD08A), fontSize: 14)),
      );
}

/// A glowing ring that shows what Jarvis is doing, in the robot's colours.
class _OrbPainter extends CustomPainter {
  _OrbPainter({required this.state, required this.phase});
  final ConversationState state;
  final double phase;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.shortestSide / 2 - 14;
    final wave = (sin(phase * 2 * pi) + 1) / 2;
    final dim = state == ConversationState.disconnected;
    final strength = switch (state) {
      ConversationState.disconnected => 0.25,
      ConversationState.idle => 0.55 + 0.1 * wave,
      ConversationState.listening => 0.6 + 0.4 * wave,
      ConversationState.thinking => 0.7,
      ConversationState.speaking => 0.75 + 0.25 * wave,
    };
    final glow = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 10
      ..color = jarvisGlow.withValues(alpha: 0.35 * strength)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 16);
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round
      ..color = (dim ? Colors.white38 : jarvisGlow).withValues(alpha: dim ? 0.4 : strength);

    if (state == ConversationState.thinking || state == ConversationState.disconnected) {
      // A running arc.
      final start = phase * 2 * pi;
      final rect = Rect.fromCircle(center: center, radius: radius);
      canvas.drawArc(rect, start, pi * 0.7, false, glow);
      canvas.drawArc(rect, start, pi * 0.7, false, ring);
    } else {
      final r = radius * (state == ConversationState.speaking ? 0.94 + 0.06 * wave : 1);
      canvas.drawCircle(center, r, glow);
      canvas.drawCircle(center, r, ring);
    }

    // Two eyes, as on the robot.
    final eye = Paint()..color = (dim ? Colors.white24 : jarvisGlow.withValues(alpha: 0.9));
    final open = state == ConversationState.listening ? 1.1 : 1.0;
    for (final dx in [-34.0, 34.0]) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: center + Offset(dx, -6), width: 26, height: 40 * open),
          const Radius.circular(12),
        ),
        eye,
      );
    }
  }

  @override
  bool shouldRepaint(_OrbPainter old) => old.state != state || old.phase != phase;
}
