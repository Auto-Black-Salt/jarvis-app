import 'dart:async';

import 'package:jarvis/brain/chat_model.dart';

class FakeRequest {
  FakeRequest(this.messages, this.tools, this.maxTokens);
  final List<ChatMessage> messages;
  final List<ToolSpec> tools;
  final int maxTokens;
}

/// A model that plays back scripted answers and remembers what it was asked.
class FakeChatModel implements ChatModel {
  /// One entry per request, in order. When they run out, [fallback] is used.
  final List<Stream<ModelEvent> Function()> script = [];
  Stream<ModelEvent> Function() fallback = () => Stream.fromIterable([const ModelDone()]);
  final List<FakeRequest> requests = [];

  void answers(String text) => script.add(() => Stream.fromIterable([
        for (final word in text.split(' ')) TextDelta('$word '),
        const ModelDone(),
      ]));

  void asksFor(String tool, String argumentsJson, {String id = 'call_1'}) =>
      script.add(() => Stream.fromIterable([
            ToolCallRequested(ToolCall(id: id, name: tool, argumentsJson: argumentsJson)),
            const ModelDone(),
          ]));

  void fails() => script.add(() => Stream.error(ModelUnreachable('test')));

  @override
  Stream<ModelEvent> send(List<ChatMessage> messages,
      {List<ToolSpec> tools = const [], int maxTokens = 400}) {
    requests.add(FakeRequest(List.of(messages), List.of(tools), maxTokens));
    final next = script.isEmpty ? fallback : script.removeAt(0);
    return next();
  }
}
