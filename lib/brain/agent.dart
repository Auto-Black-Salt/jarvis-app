import 'dart:async';
import 'dart:convert';

import 'chat_model.dart';

/// Something the model may ask the brain to do for it.
abstract class Tool {
  ToolSpec get spec;

  /// Runs the tool. The returned text goes back to the model.
  Future<String> run(Map<String, dynamic> arguments);
}

/// Holds one conversation with a model: remembers what was said, runs the
/// tools the model asks for, and hands out the words of each final answer.
class Agent {
  /// [history] is an earlier conversation to carry on with.
  Agent({
    required this.model,
    required this.systemPrompt,
    List<Tool> tools = const [],
    List<ChatMessage> history = const [],
  }) : _tools = {for (final t in tools) t.spec.name: t} {
    _history.addAll(history);
  }

  /// How much of the conversation is sent along with each question.
  static const int maxHistory = 20;

  /// How often the model may ask for tools while answering one question.
  static const int maxToolRounds = 5;

  final ChatModel model;
  /// May be replaced between questions (a new language).
  String systemPrompt;
  final Map<String, Tool> _tools;

  /// What Jarvis remembers from before this conversation. Told to the
  /// model with every question, after the system prompt.
  String notes = '';

  String get _system => notes.trim().isEmpty
      ? systemPrompt
      : '$systemPrompt\n\nWhat you remember from earlier conversations with this person '
          '(use it when it helps, do not recite it):\n${notes.trim()}';

  final List<ChatMessage> _history = [];
  _Run? _run;

  /// How many messages of the conversation are remembered right now.
  int get remembered => _history.length;

  /// The conversation so far, without the system prompt.
  List<ChatMessage> get history => List.unmodifiable(_history);

  /// The older part of the conversation: everything except about the
  /// newest [keep] messages. What stays always starts at a question.
  /// Empty while an answer is coming.
  List<ChatMessage> older({required int keep}) {
    if (_run != null) return const [];
    var cut = (_history.length - keep).clamp(0, _history.length);
    while (cut > 0 && cut < _history.length && _history[cut].role != 'user') {
      cut--;
    }
    return _history.sublist(0, cut);
  }

  /// Takes [these] out of the conversation, if they still are its oldest
  /// messages. Answers whether it did.
  bool dropOldest(List<ChatMessage> these) {
    if (these.length > _history.length) return false;
    for (var i = 0; i < these.length; i++) {
      if (!identical(_history[i], these[i])) return false;
    }
    _history.removeRange(0, these.length);
    return true;
  }

  /// Asks [userText] and returns the answer piece by piece. The stream
  /// fails with [ModelUnreachable] when the model cannot be reached. Asking
  /// again while an answer is still coming ends that answer first.
  Stream<String> reply(String userText) {
    cancel();
    final run = _Run(_history.length);
    _run = run;
    _history.add(ChatMessage(role: 'user', content: userText));
    _trim();
    run.historyStart = _history.length - 1;
    unawaited(_drive(run));
    return run.out.stream;
  }

  /// Ends the answer that is coming, at once. What was already said stays
  /// part of the conversation.
  void cancel() {
    final run = _run;
    if (run == null) return;
    _run = null;
    _finish(run, interrupted: true);
  }

  /// Forgets the conversation.
  void reset() {
    cancel();
    _history.clear();
  }

  Future<void> _drive(_Run run) async {
    try {
      for (var round = 0; round <= maxToolRounds; round++) {
        // After the last allowed round the model gets no tools, so that it
        // has to answer in words.
        final offerTools = round < maxToolRounds;
        final calls = <ToolCall>[];
        final text = StringBuffer();
        final events = model.send(
          [ChatMessage(role: 'system', content: _system), ..._history],
          tools: offerTools ? [for (final t in _tools.values) t.spec] : const [],
        );
        final done = Completer<void>();
        run.subscription = events.listen(
          (event) {
            switch (event) {
              case TextDelta(:final text):
                run.said.write(text);
                run.out.add(text);
              case ToolCallRequested(:final call):
                calls.add(call);
              case ModelDone():
                break;
            }
          },
          onError: (Object e, StackTrace s) {
            if (!done.isCompleted) done.completeError(e, s);
          },
          onDone: () {
            if (!done.isCompleted) done.complete();
          },
          cancelOnError: true,
        );
        await done.future;
        if (run.ended) return;
        text.write(run.said);

        if (calls.isEmpty || !offerTools) break;

        // The words before a tool call are the model talking to itself.
        _history.add(ChatMessage(role: 'assistant', content: text.toString(), toolCalls: calls));
        run.said.clear();
        for (final call in calls) {
          final result = await _runTool(call);
          if (run.ended) return;
          _history.add(ChatMessage(role: 'tool', content: result, toolCallId: call.id));
        }
      }
      if (identical(_run, run)) _run = null;
      _finish(run, interrupted: false);
    } catch (e, s) {
      if (run.ended) return;
      if (identical(_run, run)) _run = null;
      run.ended = true;
      // A question that got no answer is not part of the conversation.
      _history.removeRange(run.historyStart.clamp(0, _history.length), _history.length);
      run.out.addError(e is ModelUnreachable ? e : ModelUnreachable('$e'), s);
      unawaited(run.out.close());
    }
  }

  void _finish(_Run run, {required bool interrupted}) {
    if (run.ended) return;
    run.ended = true;
    unawaited(run.subscription?.cancel());
    final said = run.said.toString();
    if (said.isNotEmpty) {
      _history.add(ChatMessage(role: 'assistant', content: said));
    } else if (interrupted || _history.isNotEmpty && _history.last.role != 'assistant') {
      // Nothing was said: forget the question (and any half-done tool work).
      _history.removeRange(run.historyStart.clamp(0, _history.length), _history.length);
    }
    unawaited(run.out.close());
  }

  Future<String> _runTool(ToolCall call) async {
    final tool = _tools[call.name];
    if (tool == null) return 'Error: there is no tool named "${call.name}".';
    final Object? arguments;
    try {
      arguments = jsonDecode(call.argumentsJson.isEmpty ? '{}' : call.argumentsJson);
    } on FormatException {
      return 'Error: the arguments were not valid JSON.';
    }
    if (arguments is! Map<String, dynamic>) return 'Error: the arguments must be a JSON object.';
    try {
      return await tool.run(arguments);
    } catch (e) {
      return 'Error: the tool failed (${e.runtimeType}).';
    }
  }

  /// Keeps the most recent messages, starting at a question: a model must
  /// never see a tool result or an answer whose beginning was cut away.
  void _trim() {
    while (_history.length > maxHistory) {
      _history.removeAt(0);
    }
    while (_history.isNotEmpty && _history.first.role != 'user') {
      _history.removeAt(0);
    }
  }
}

class _Run {
  _Run(this.historyStart);
  final StreamController<String> out = StreamController<String>();
  final StringBuffer said = StringBuffer();
  StreamSubscription<ModelEvent>? subscription;

  /// Where this question sits in the history.
  int historyStart;
  bool ended = false;
}
