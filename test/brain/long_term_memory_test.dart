import 'package:flutter_test/flutter_test.dart';
import 'package:jarvis/brain/agent.dart';
import 'package:jarvis/brain/chat_model.dart';
import 'package:jarvis/brain/long_term_memory.dart';

import '../support/fake_chat_model.dart';

/// [turns] questions with their answers: q0, a0, q1, a1, ...
List<ChatMessage> talk(int turns) => [
  for (var i = 0; i < turns; i++) ...[
    ChatMessage(role: 'user', content: 'q$i'),
    ChatMessage(role: 'assistant', content: '[happy] a$i'),
  ],
];

void main() {
  test('the notes are told to the model with every question', () async {
    final model = FakeChatModel()..answers('Hi Sam.');
    final agent = Agent(model: model, systemPrompt: 'PROMPT')..notes = 'The person is called Sam.';

    await agent.reply('hello').drain<void>();

    final system = model.requests.single.messages.first;
    expect(system.role, 'system');
    expect(system.content, startsWith('PROMPT'));
    expect(system.content, contains('The person is called Sam.'));
  });

  test('without notes the system prompt is sent as it is', () async {
    final model = FakeChatModel()..answers('Hi.');
    final agent = Agent(model: model, systemPrompt: 'PROMPT');
    await agent.reply('hello').drain<void>();
    expect(model.requests.single.messages.first.content, 'PROMPT');
  });

  test('a short conversation is left alone', () async {
    final model = FakeChatModel();
    final agent = Agent(model: model, systemPrompt: 's', history: talk(8)); // 16 messages
    final memory = LongTermMemory(model: model);

    expect(await memory.compress(agent), isFalse);
    expect(model.requests, isEmpty);
    expect(agent.history, hasLength(16));
  });

  test('a long conversation: the older part becomes notes, the newest six messages stay', () async {
    final model = FakeChatModel()..answers('Sam likes tea.');
    final agent = Agent(model: model, systemPrompt: 's', history: talk(9)); // 18 messages
    final memory = LongTermMemory(model: model, notes: 'Old note.');

    expect(await memory.compress(agent), isTrue);

    expect(memory.notes, 'Sam likes tea.');
    expect(agent.notes, 'Sam likes tea.');
    expect(agent.history.map((m) => m.content), [
      'q6',
      '[happy] a6',
      'q7',
      '[happy] a7',
      'q8',
      '[happy] a8',
    ]);
    final asked = model.requests.single.messages;
    expect(asked.first.role, 'system');
    expect(asked.last.content, contains('Old note.'));
    expect(asked.last.content, contains('Person: q0'));
    expect(asked.last.content, contains('Jarvis: a5')); // without the face tag
    expect(asked.last.content, isNot(contains('q6')));
  });

  test('the model is told the date, so that "next Friday" can be noted as a day', () async {
    final model = FakeChatModel()..answers('Flies to Lisbon on 18 December 2026.');
    final agent = Agent(model: model, systemPrompt: 's', history: talk(9));
    final memory = LongTermMemory(model: model, now: () => DateTime(2026, 12, 11));
    await memory.compress(agent);
    expect(model.requests.single.messages.last.content, contains('Today is 2026-12-11'));
  });

  test('when the model cannot be reached nothing is lost', () async {
    final model = FakeChatModel()..fails();
    final agent = Agent(model: model, systemPrompt: 's', history: talk(9));
    final memory = LongTermMemory(model: model, notes: 'Old note.');

    expect(await memory.compress(agent), isFalse);
    expect(memory.notes, 'Old note.');
    expect(agent.history, hasLength(18));
  });

  test('an empty answer from the model does not wipe the notes', () async {
    final model = FakeChatModel()..answers('');
    final agent = Agent(model: model, systemPrompt: 's', history: talk(9));
    final memory = LongTermMemory(model: model, notes: 'Old note.');

    expect(await memory.compress(agent), isFalse);
    expect(memory.notes, 'Old note.');
    expect(agent.history, hasLength(18));
  });

  test('everything: the whole conversation goes into the notes, however short', () async {
    final model = FakeChatModel()..answers('Sam has a dog called Biscuit.');
    final agent = Agent(model: model, systemPrompt: 's', history: talk(2));
    final memory = LongTermMemory(model: model);

    expect(await memory.compress(agent, everything: true), isTrue);
    expect(agent.history, isEmpty);
    expect(memory.notes, 'Sam has a dog called Biscuit.');
  });

  test('nothing to remember: no request is made', () async {
    final model = FakeChatModel();
    final agent = Agent(model: model, systemPrompt: 's');
    expect(await LongTermMemory(model: model).compress(agent, everything: true), isFalse);
    expect(model.requests, isEmpty);
  });

  test('very long notes are cut to the limit', () async {
    final model = FakeChatModel()..answers(List.filled(1000, 'word').join(' '));
    final agent = Agent(model: model, systemPrompt: 's', history: talk(9));
    final memory = LongTermMemory(model: model);
    await memory.compress(agent);
    expect(memory.notes.length, lessThanOrEqualTo(LongTermMemory.maxNotesLength));
  });
}
