import 'package:flutter_test/flutter_test.dart';
import 'package:jarvis/app/chat_log.dart';
import 'package:jarvis/app/memory_file.dart';
import 'package:jarvis/brain/agent.dart';
import 'package:jarvis/brain/chat_model.dart';

import '../support/fake_chat_model.dart';

void main() {
  test('what was said survives being written down and read back', () {
    const history = [
      ChatMessage(role: 'user', content: 'what is 2 + 2'),
      ChatMessage(
        role: 'assistant',
        content: '',
        toolCalls: [ToolCall(id: 'c1', name: 'add', argumentsJson: '{"a":2,"b":2}')],
      ),
      ChatMessage(role: 'tool', content: '4', toolCallId: 'c1'),
      ChatMessage(role: 'assistant', content: 'It is four.'),
    ];
    const chat = [
      ChatEntry(byJarvis: false, text: 'what is 2 + 2'),
      ChatEntry(byJarvis: true, text: 'It is four.'),
    ];

    final memory = decodeMemory(encodeMemory(history, chat));

    expect(memory.history.map((m) => '${m.role}|${m.content}|${m.toolCallId}'), [
      'user|what is 2 + 2|null',
      'assistant||null',
      'tool|4|c1',
      'assistant|It is four.|null',
    ]);
    final call = memory.history[1].toolCalls.single;
    expect([call.id, call.name, call.argumentsJson], ['c1', 'add', '{"a":2,"b":2}']);
    expect(memory.chat.map((e) => '${e.byJarvis}|${e.text}'), [
      'false|what is 2 + 2',
      'true|It is four.',
    ]);
  });

  test('the notes and their time are kept too', () {
    final at = DateTime.utc(2026, 12, 11, 14);
    final memory = decodeMemory(
      encodeMemory(const [], const [], notes: 'Sam likes tea.', notesAt: at),
    );
    expect(memory.notes, 'Sam likes tea.');
    expect(memory.notesAt, at);
  });

  test('of the notes on the phone and in iCloud, the newer ones win', () {
    final older = DateTime.utc(2026, 12, 10);
    final newer = DateTime.utc(2026, 12, 11);
    expect(newerNotes(('phone', older), ('cloud', newer)).$1, 'cloud');
    expect(newerNotes(('phone', newer), ('cloud', older)).$1, 'phone');
    expect(newerNotes(('phone', null), ('cloud', older)).$1, 'cloud');
    expect(newerNotes(('phone', older), null).$1, 'phone');
    expect(newerNotes(('', null), null).$1, '');
  });

  test('a damaged or missing file is an empty memory', () {
    for (final text in ['', 'not json', '[1,2]', '{"history": 5, "chat": "x"}']) {
      final memory = decodeMemory(text);
      expect(memory.history, isEmpty, reason: text);
      expect(memory.chat, isEmpty, reason: text);
      expect(memory.notes, '', reason: text);
    }
  });

  test('an agent given an earlier conversation sends it with the next question', () async {
    final model = FakeChatModel()..answers('Your name is Sam.');
    final agent = Agent(
      model: model,
      systemPrompt: 's',
      history: const [
        ChatMessage(role: 'user', content: 'my name is Sam'),
        ChatMessage(role: 'assistant', content: 'Nice to meet you, Sam.'),
      ],
    );

    await agent.reply('what is my name').drain<void>();

    expect(model.requests.single.messages.map((m) => m.content.trim()), [
      's',
      'my name is Sam',
      'Nice to meet you, Sam.',
      'what is my name',
    ]);
    expect(agent.history.map((m) => m.content.trim()), [
      'my name is Sam',
      'Nice to meet you, Sam.',
      'what is my name',
      'Your name is Sam.',
    ]);
  });
}
