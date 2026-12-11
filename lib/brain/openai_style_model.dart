import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'chat_model.dart';

/// Any server that speaks the OpenAI chat-completions protocol: OpenAI
/// itself, LM Studio, Ollama, llama.cpp and many others.
class OpenAiStyleModel implements ChatModel {
  OpenAiStyleModel({
    required this.baseUrl,
    this.apiKey,
    required this.model,
    http.Client? client,
    this.timeout = const Duration(seconds: 20),
  }) : _client = client ?? http.Client();

  final Uri baseUrl;
  final String? apiKey;
  final String model;

  /// The longest wait for the server to answer, and between two pieces of
  /// its answer.
  final Duration timeout;
  final http.Client _client;

  Uri get _endpoint {
    var path = baseUrl.path;
    while (path.endsWith('/')) {
      path = path.substring(0, path.length - 1);
    }
    if (!path.endsWith('/v1')) path = '$path/v1';
    return baseUrl.replace(path: '$path/chat/completions');
  }

  @override
  Stream<ModelEvent> send(
    List<ChatMessage> messages, {
    List<ToolSpec> tools = const [],
    int maxTokens = 400,
  }) async* {
    final request = http.Request('POST', _endpoint)
      ..headers['content-type'] = 'application/json'
      ..headers['accept'] = 'text/event-stream'
      ..body = jsonEncode({
        'model': model,
        'stream': true,
        'max_tokens': maxTokens,
        'messages': [for (final m in messages) _messageJson(m)],
        if (tools.isNotEmpty)
          'tools': [
            for (final t in tools)
              {
                'type': 'function',
                'function': {
                  'name': t.name,
                  'description': t.description,
                  'parameters': t.parameters,
                },
              },
          ],
      });
    final key = apiKey;
    if (key != null && key.isNotEmpty) request.headers['authorization'] = 'Bearer $key';

    final http.StreamedResponse response;
    try {
      response = await _client.send(request).timeout(timeout);
    } on TimeoutException {
      throw ModelUnreachable('no answer within ${timeout.inSeconds} s');
    } catch (e) {
      throw ModelUnreachable('cannot connect: ${e.runtimeType}');
    }
    if (response.statusCode >= 400) {
      // Read and drop the body so that the connection is released.
      unawaited(response.stream.drain<void>().catchError((_) {}));
      throw ModelUnreachable('server answered ${response.statusCode}');
    }

    // Tool calls arrive in pieces, keyed by their position.
    final calls = <int, _PartialCall>{};
    final lines = response.stream
        .timeout(timeout)
        .transform(utf8.decoder)
        .transform(const LineSplitter());
    try {
      await for (final line in lines) {
        if (!line.startsWith('data:')) continue;
        final data = line.substring(5).trim();
        if (data == '[DONE]') break;
        final Object? json;
        try {
          json = jsonDecode(data);
        } on FormatException {
          continue;
        }
        if (json is! Map) continue;
        final choices = json['choices'];
        if (choices is! List || choices.isEmpty) continue;
        final choice = choices.first;
        if (choice is! Map) continue;
        final delta = choice['delta'];
        if (delta is! Map) continue;

        // 'reasoning' and 'reasoning_content' are the model thinking aloud:
        // never spoken, so never read.
        final content = delta['content'];
        if (content is String && content.isNotEmpty) yield TextDelta(content);

        final toolCalls = delta['tool_calls'];
        if (toolCalls is List) {
          for (final tc in toolCalls) {
            if (tc is! Map) continue;
            final index = tc['index'] is int ? tc['index'] as int : 0;
            final partial = calls.putIfAbsent(index, _PartialCall.new);
            if (tc['id'] is String) partial.id = tc['id'] as String;
            final function = tc['function'];
            if (function is Map) {
              if (function['name'] is String) partial.name += function['name'] as String;
              if (function['arguments'] is String) {
                partial.arguments.write(function['arguments'] as String);
              }
            }
          }
        }
      }
    } on TimeoutException {
      throw ModelUnreachable('the answer stopped for ${timeout.inSeconds} s');
    } on ModelUnreachable {
      rethrow;
    } catch (e) {
      throw ModelUnreachable('the connection broke: ${e.runtimeType}');
    }

    final indexes = calls.keys.toList()..sort();
    for (final i in indexes) {
      final c = calls[i]!;
      if (c.name.isEmpty) continue;
      yield ToolCallRequested(ToolCall(
        id: c.id.isEmpty ? 'call_$i' : c.id,
        name: c.name,
        argumentsJson: c.arguments.isEmpty ? '{}' : c.arguments.toString(),
      ));
    }
    yield const ModelDone();
  }

  static Map<String, dynamic> _messageJson(ChatMessage m) => {
        'role': m.role,
        'content': m.content,
        if (m.toolCalls.isNotEmpty)
          'tool_calls': [
            for (final c in m.toolCalls)
              {
                'id': c.id,
                'type': 'function',
                'function': {'name': c.name, 'arguments': c.argumentsJson},
              },
          ],
        if (m.toolCallId != null) 'tool_call_id': m.toolCallId,
      };
}

class _PartialCall {
  String id = '';
  String name = '';
  final StringBuffer arguments = StringBuffer();
}
