/// What the brain needs from a language model, whoever provides it.
library;

class ToolCall {
  const ToolCall({required this.id, required this.name, required this.argumentsJson});
  final String id;
  final String name;

  /// The arguments as the model wrote them: JSON text, not yet checked.
  final String argumentsJson;
}

class ChatMessage {
  const ChatMessage({
    required this.role,
    required this.content,
    this.toolCalls = const [],
    this.toolCallId,
  });

  /// 'system', 'user', 'assistant' or 'tool'.
  final String role;
  final String content;

  /// For an assistant message that asks for tools.
  final List<ToolCall> toolCalls;

  /// For a tool message: which request this answers.
  final String? toolCallId;
}

class ToolSpec {
  const ToolSpec({required this.name, required this.description, required this.parameters});
  final String name;
  final String description;

  /// JSON Schema of the arguments.
  final Map<String, dynamic> parameters;
}

sealed class ModelEvent {
  const ModelEvent();
}

/// The next piece of the answer.
class TextDelta extends ModelEvent {
  const TextDelta(this.text);
  final String text;
}

/// The model wants a tool to be run before it goes on.
class ToolCallRequested extends ModelEvent {
  const ToolCallRequested(this.call);
  final ToolCall call;
}

/// The model has finished this turn. Always the last event.
class ModelDone extends ModelEvent {
  const ModelDone();
}

abstract class ChatModel {
  /// Asks the model to continue [messages]. Events arrive as the model
  /// produces them. The stream fails with [ModelUnreachable] when the model
  /// cannot be reached or stops answering.
  Stream<ModelEvent> send(
    List<ChatMessage> messages, {
    List<ToolSpec> tools = const [],
    int maxTokens = 400,
  });
}

class ModelUnreachable implements Exception {
  ModelUnreachable(this.reason);
  final String reason;

  @override
  String toString() => 'ModelUnreachable: $reason';
}
