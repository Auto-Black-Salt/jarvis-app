import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:jarvis/brain/agent.dart';
import 'package:jarvis/brain/chat_model.dart';

import '../support/fake_chat_model.dart';

class EchoTool implements Tool {
  int runs = 0;

  @override
  ToolSpec get spec => const ToolSpec(
        name: 'echo',
        description: 'Says the text back',
        parameters: {
          'type': 'object',
          'properties': {
            'text': {'type': 'string'}
          }
        },
      );

  @override
  Future<String> run(Map<String, dynamic> arguments) async {
    runs++;
    return 'echo: ${arguments['text']}';
  }
}

class BrokenTool implements Tool {
  @override
  ToolSpec get spec =>
      const ToolSpec(name: 'broken', description: 'Always fails', parameters: {'type': 'object'});

  @override
  Future<String> run(Map<String, dynamic> arguments) async => throw StateError('no network');
}

void main() {
  late FakeChatModel model;

  setUp(() => model = FakeChatModel());

  test('a plain answer streams through and is remembered', () async {
    final agent = Agent(model: model, systemPrompt: 'Be brief.');
    model.answers('Paris it is.');
    expect((await agent.reply('Capital of France?').toList()).join(), 'Paris it is. ');

    model.answers('About two million.');
    await agent.reply('How many people?').toList();
    final second = model.requests[1].messages;
    expect(second.map((m) => m.role), ['system', 'user', 'assistant', 'user']);
    expect(second[0].content, 'Be brief.');
    expect(second[2].content, 'Paris it is. ');
  });

  test('a tool is run and only the final answer is spoken', () async {
    final echo = EchoTool();
    final agent = Agent(model: model, systemPrompt: 's', tools: [echo]);
    model.asksFor('echo', '{"text":"hi"}', id: 'c9');
    model.answers('It said hi.');

    expect((await agent.reply('Try the tool').toList()).join(), 'It said hi. ');
    expect(echo.runs, 1);
    expect(model.requests[0].tools.single.name, 'echo');
    final second = model.requests[1].messages;
    expect(second.map((m) => m.role), ['system', 'user', 'assistant', 'tool']);
    expect(second[2].toolCalls.single.id, 'c9');
    expect(second[3].toolCallId, 'c9');
    expect(second[3].content, 'echo: hi');
  });

  test('an unknown tool is reported back to the model as an error', () async {
    final agent = Agent(model: model, systemPrompt: 's', tools: [EchoTool()]);
    model.asksFor('teleport', '{}');
    model.answers('I cannot do that.');
    await agent.reply('Teleport me').toList();
    expect(model.requests[1].messages.last.role, 'tool');
    expect(model.requests[1].messages.last.content, contains('Error'));
    expect(model.requests[1].messages.last.content, contains('teleport'));
  });

  test('a failing tool and unreadable arguments are errors for the model, not crashes', () async {
    final agent = Agent(model: model, systemPrompt: 's', tools: [BrokenTool(), EchoTool()]);
    model.asksFor('broken', '{}');
    model.asksFor('echo', '{not json');
    model.answers('Sorry.');
    expect((await agent.reply('Go').toList()).join(), 'Sorry. ');
    expect(model.requests[1].messages.last.content, contains('Error'));
    expect(model.requests[2].messages.last.content, contains('Error'));
  });

  test('a model that asks for tools forever is stopped', () async {
    final echo = EchoTool();
    final agent = Agent(model: model, systemPrompt: 's', tools: [echo]);
    model.fallback = () => Stream.fromIterable([
          const ToolCallRequested(ToolCall(id: 'c', name: 'echo', argumentsJson: '{"text":"x"}')),
          const ModelDone(),
        ]);
    await agent.reply('Loop').toList().timeout(const Duration(seconds: 2));
    expect(echo.runs, Agent.maxToolRounds);
    // One last request without tools, so that the model has to answer in words.
    expect(model.requests.length, Agent.maxToolRounds + 1);
    expect(model.requests.last.tools, isEmpty);
  });

  test('cancel ends the reply at once and the next reply works', () async {
    final agent = Agent(model: model, systemPrompt: 's');
    final gate = StreamController<ModelEvent>();
    model.script.add(() => gate.stream);

    final heard = <String>[];
    final done = Completer<void>();
    agent.reply('Tell me a long story').listen(heard.add, onDone: done.complete);
    gate.add(const TextDelta('Once '));
    await Future<void>.delayed(Duration.zero);
    agent.cancel();
    await done.future.timeout(const Duration(seconds: 1));
    gate.add(const TextDelta('upon a time'));
    await Future<void>.delayed(Duration.zero);
    expect(heard, ['Once ']);

    model.answers('Short answer.');
    expect((await agent.reply('Never mind. What time is it?').toList()).join(), 'Short answer. ');
    // What was said before the interruption is part of the conversation.
    expect(model.requests.last.messages.map((m) => m.role), ['system', 'user', 'assistant', 'user']);
    expect(model.requests.last.messages[2].content, 'Once ');
  });

  test('a new question while one is running replaces it', () async {
    final agent = Agent(model: model, systemPrompt: 's');
    final gate = StreamController<ModelEvent>();
    model.script.add(() => gate.stream);
    final first = agent.reply('First').toList();
    await Future<void>.delayed(Duration.zero);
    model.answers('Second answer.');
    final second = await agent.reply('Second').toList();
    expect(await first.timeout(const Duration(seconds: 1)), isEmpty);
    expect(second.join(), 'Second answer. ');
  });

  test('an unreachable model is an error and the question is not kept', () async {
    final agent = Agent(model: model, systemPrompt: 's');
    model.fails();
    await expectLater(agent.reply('Hello?').toList(), throwsA(isA<ModelUnreachable>()));
    model.answers('Here now.');
    await agent.reply('Hello again?').toList();
    expect(model.requests.last.messages.map((m) => m.content), ['s', 'Hello again?']);
  });

  test('only the recent conversation is sent, starting at a question', () async {
    final agent = Agent(model: model, systemPrompt: 's');
    for (var i = 0; i < 13; i++) {
      model.answers('Answer $i.');
      await agent.reply('Question $i').toList();
    }
    final last = model.requests.last.messages;
    expect(last.first.role, 'system');
    expect(last.length - 1, lessThanOrEqualTo(Agent.maxHistory));
    expect(last.length - 1, greaterThanOrEqualTo(Agent.maxHistory - 1));
    expect(last[1].role, 'user');
    expect(last.last.content, 'Question 12');
  });

  test('reset forgets the conversation', () async {
    final agent = Agent(model: model, systemPrompt: 's');
    model.answers('One.');
    await agent.reply('First').toList();
    agent.reset();
    model.answers('Two.');
    await agent.reply('Second').toList();
    expect(model.requests.last.messages.map((m) => m.content), ['s', 'Second']);
  });
}
