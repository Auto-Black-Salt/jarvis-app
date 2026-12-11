import 'package:flutter_test/flutter_test.dart';
import 'package:jarvis/brain/agent.dart';
import 'package:jarvis/brain/language.dart';
import 'package:jarvis/brain/long_term_memory.dart';
import 'package:jarvis/brain/prompt.dart';

import '../support/fake_chat_model.dart';
import 'long_term_memory_test.dart' show talk;

void main() {
  test('English is the language a new phone starts with', () {
    expect(Language.fromCode(null), Language.english);
    expect(Language.fromCode('xx'), Language.english);
    expect(Language.fromCode('hu'), Language.hungarian);
    expect(Language.hungarian.locale, 'hu-HU');
    expect(Language.english.locale, 'en-US');
  });

  test('the English instructions are the ones used so far', () {
    expect(systemPromptFor(Language.english), systemPrompt);
  });

  test('the Hungarian instructions ask for Hungarian answers but keep the English face names', () {
    final prompt = systemPromptFor(Language.hungarian);
    expect(prompt, contains('Answer in Hungarian'));
    expect(prompt, isNot(contains('Answer in English')));
    for (final e in emotions) {
      expect(prompt, contains(e));
    }
  });

  test('each language has its own apology', () {
    expect(Language.english.apology, "Sorry, I can't reach my brain right now.");
    expect(Language.hungarian.apology, isNot(Language.english.apology));
    expect(Language.hungarian.apology, isNotEmpty);
  });

  test('the notes are written in the chosen language', () async {
    final model = FakeChatModel()..answers('Sam szereti a teát.');
    final agent = Agent(model: model, systemPrompt: 's', history: talk(9));
    final memory = LongTermMemory(model: model)..language = Language.hungarian;
    await memory.compress(agent);
    expect(model.requests.single.messages.first.content, contains('Write the notes in Hungarian'));
  });

  test('a new language changes the instructions of a running conversation', () async {
    final model = FakeChatModel()..answers('Szia.');
    final agent = Agent(model: model, systemPrompt: systemPromptFor(Language.english));
    agent.systemPrompt = systemPromptFor(Language.hungarian);
    await agent.reply('szia').drain<void>();
    expect(model.requests.single.messages.first.content, contains('Answer in Hungarian'));
  });
}
