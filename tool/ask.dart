// Asks the configured model one question from the command line, through the
// same code the app uses. For checking a server by hand:
//
//   dart run tool/ask.dart "What is the capital of France?"
//   dart run tool/ask.dart "My name is Sam." "What is my name?"
//   dart run tool/ask.dart --url http://host:1234 --model some/model "Hello"
import 'dart:io';

import 'package:jarvis/brain/agent.dart';
import 'package:jarvis/brain/language.dart';
import 'package:jarvis/brain/prompt.dart';
import 'package:jarvis/brain/openai_style_model.dart';
import 'package:jarvis/brain/reply_shaping.dart';

Future<void> main(List<String> args) async {
  var url = 'http://192.168.0.26:1234';
  var modelName = 'openai/gpt-oss-20b';
  var language = Language.english;
  final words = <String>[];
  for (var i = 0; i < args.length; i++) {
    if (args[i] == '--url' && i + 1 < args.length) {
      url = args[++i];
    } else if (args[i] == '--model' && i + 1 < args.length) {
      modelName = args[++i];
    } else if (args[i] == '--lang' && i + 1 < args.length) {
      language = Language.fromCode(args[++i]);
    } else {
      words.add(args[i]);
    }
  }
  if (words.isEmpty) {
    stderr.writeln(
      'usage: dart run tool/ask.dart [--url U] [--model M] [--lang en|hu] "question"',
    );
    exit(64);
  }

  final agent = Agent(
    model: OpenAiStyleModel(baseUrl: Uri.parse(url), model: modelName),
    systemPrompt: systemPromptFor(language),
  );
  // Each argument is one question; they are asked one after the other in the
  // same conversation, so a later one may refer to an earlier one.
  for (final question in words) {
    stdout.writeln('you: $question');
    final shaper = ReplyShaper();
    final clock = Stopwatch()..start();
    int? firstMs;
    final raw = StringBuffer();
    try {
      await for (final delta in agent.reply(question)) {
        firstMs ??= clock.elapsedMilliseconds;
        raw.write(delta);
        for (final s in shaper.add(delta)) {
          stdout.writeln('[${clock.elapsedMilliseconds} ms] say: $s');
        }
      }
      for (final s in shaper.finish()) {
        stdout.writeln('[${clock.elapsedMilliseconds} ms] say: $s');
      }
      stdout.writeln(
        'face: ${shaper.emotion} -> robot "${robotEmotionFor(shaper.emotion ?? 'neutral')}"',
      );
      stdout.writeln(
        'first words after $firstMs ms, done after ${clock.elapsedMilliseconds} ms',
      );
      stdout.writeln('raw: $raw');
    } on Exception catch (e) {
      stderr.writeln('failed: $e');
      exit(1);
    }
  }
  exit(0);
}
