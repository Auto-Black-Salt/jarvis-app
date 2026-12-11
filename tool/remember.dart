// Shows what the configured model writes into the long-term notes for a
// sample conversation, through the same code the app uses:
//
//   dart run tool/remember.dart
//   dart run tool/remember.dart --url http://host:1234 --model some/model
import 'dart:io';

import 'package:jarvis/brain/agent.dart';
import 'package:jarvis/brain/chat_model.dart';
import 'package:jarvis/brain/long_term_memory.dart';
import 'package:jarvis/brain/openai_style_model.dart';
import 'package:jarvis/brain/reply_shaping.dart';

Future<void> main(List<String> args) async {
  var url = 'http://192.168.0.26:1234';
  var modelName = 'openai/gpt-oss-20b';
  for (var i = 0; i + 1 < args.length; i++) {
    if (args[i] == '--url') url = args[i + 1];
    if (args[i] == '--model') modelName = args[i + 1];
  }
  final model = OpenAiStyleModel(baseUrl: Uri.parse(url), model: modelName);
  const said = [
    ('Hello, my name is Sam.', '[happy] Nice to meet you, Sam.'),
    ('I have a dog called Biscuit.', '[love] Biscuit is a lovely name.'),
    ('How do you solve a quadratic equation?', '[neutral] Use the quadratic formula.'),
    ('What is the weather like?', '[sad] I cannot check the weather yet.'),
    ('I am flying to Lisbon next Friday.', '[happy] That sounds like a nice trip.'),
  ];
  final agent = Agent(model: model, systemPrompt: systemPrompt, history: [
    for (final (q, a) in said) ...[
      ChatMessage(role: 'user', content: q),
      ChatMessage(role: 'assistant', content: a),
    ],
  ]);
  final memory = LongTermMemory(model: model, notes: 'Sam drinks tea, not coffee.');
  final clock = Stopwatch()..start();
  final changed = await memory.compress(agent, everything: true);
  stdout.writeln('changed: $changed after ${clock.elapsedMilliseconds} ms, '
      '${agent.history.length} messages left');
  stdout.writeln('--- notes ---\n${memory.notes}\n-------------');

  final shaper = ReplyShaper();
  final answer = StringBuffer();
  await for (final delta in agent.reply('Where am I going next week, and who should I take along?')) {
    shaper.add(delta).forEach(answer.writeln);
  }
  shaper.finish().forEach(answer.writeln);
  stdout.writeln('asked afterwards, with only the notes: $answer');
  exit(0);
}
