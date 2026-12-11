// ignore_for_file: prefer_interpolation_to_compose_strings
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jarvis/brain/chat_model.dart';
import 'package:jarvis/brain/openai_style_model.dart';

String sse(Map<String, dynamic> delta, {String? finish}) =>
    'data: ${jsonEncode({
          'choices': [
            {'index': 0, 'delta': delta, 'finish_reason': finish}
          ]
        })}\n\n';

/// A server that answers with [body], cut into network chunks of [chunk] bytes.
MockClient serverSending(String body, {int chunk = 1 << 20, void Function(http.BaseRequest, String)? onRequest}) =>
    MockClient.streaming((request, bodyStream) async {
      final sent = await bodyStream.bytesToString();
      onRequest?.call(request, sent);
      final bytes = utf8.encode(body);
      final parts = <List<int>>[
        for (var i = 0; i < bytes.length; i += chunk)
          bytes.sublist(i, i + chunk > bytes.length ? bytes.length : i + chunk),
      ];
      return http.StreamedResponse(Stream.fromIterable(parts), 200);
    });

OpenAiStyleModel modelWith(http.Client client) => OpenAiStyleModel(
      baseUrl: Uri.parse('http://server.test:1234'),
      model: 'test-model',
      client: client,
    );

const hello = [ChatMessage(role: 'user', content: 'Hello')];

final textStream = sse({'role': 'assistant'}) +
    sse({'reasoning': 'secret thoughts'}) +
    sse({'reasoning_content': 'more secret thoughts'}) +
    sse({'content': 'Paris '}) +
    sse({'content': 'is '}) +
    sse({'content': 'nice.'}, finish: 'stop') +
    'data: [DONE]\n\n';

void main() {
  test('text arrives as deltas; reasoning never appears', () async {
    final events = await modelWith(serverSending(textStream)).send(hello).toList();
    expect(events.whereType<TextDelta>().map((e) => e.text), ['Paris ', 'is ', 'nice.']);
    expect(events.last, isA<ModelDone>());
    expect(events.length, 4);
  });

  test('lines split across network chunks parse the same', () async {
    final events = await modelWith(serverSending(textStream, chunk: 7)).send(hello).toList();
    expect(events.whereType<TextDelta>().map((e) => e.text).join(), 'Paris is nice.');
    expect(events.last, isA<ModelDone>());
  });

  test('a tool call split over deltas comes out whole', () async {
    final body = sse({
          'tool_calls': [
            {
              'index': 0,
              'id': 'call_7',
              'type': 'function',
              'function': {'name': 'echo', 'arguments': '{"te'}
            }
          ]
        }) +
        sse({
          'tool_calls': [
            {
              'index': 0,
              'function': {'arguments': 'xt":"hi"}'}
            }
          ]
        }, finish: 'tool_calls') +
        'data: [DONE]\n\n';
    final events = await modelWith(serverSending(body)).send(hello).toList();
    final calls = events.whereType<ToolCallRequested>().toList();
    expect(calls.length, 1);
    expect(calls.single.call.id, 'call_7');
    expect(calls.single.call.name, 'echo');
    expect(calls.single.call.argumentsJson, '{"text":"hi"}');
    expect(events.last, isA<ModelDone>());
  });

  test('a stream that ends without DONE still finishes', () async {
    final events =
        await modelWith(serverSending(sse({'content': 'Hi.'}))).send(hello).toList();
    expect(events.last, isA<ModelDone>());
  });

  test('HTTP 500 means the model is unreachable', () {
    final client = MockClient((_) async => http.Response('boom', 500));
    expect(modelWith(client).send(hello).toList(), throwsA(isA<ModelUnreachable>()));
  });

  test('a refused connection means the model is unreachable', () {
    final client = MockClient((_) async => throw const SocketException('refused'));
    expect(modelWith(client).send(hello).toList(), throwsA(isA<ModelUnreachable>()));
  });

  test('a server that goes quiet means the model is unreachable', () {
    final client = MockClient.streaming((request, body) async =>
        http.StreamedResponse(Stream<List<int>>.fromFuture(Future.delayed(const Duration(seconds: 5), () => <int>[])), 200));
    final model = OpenAiStyleModel(
      baseUrl: Uri.parse('http://server.test:1234'),
      model: 'm',
      client: client,
      timeout: const Duration(milliseconds: 50),
    );
    expect(model.send(hello).toList(), throwsA(isA<ModelUnreachable>()));
  });

  test('the request carries the model, the limit, the key and the tools', () async {
    late http.BaseRequest seen;
    late Map<String, dynamic> body;
    final client = serverSending(textStream, onRequest: (r, b) {
      seen = r;
      body = jsonDecode(b) as Map<String, dynamic>;
    });
    final model = OpenAiStyleModel(
      baseUrl: Uri.parse('http://server.test:1234/'),
      apiKey: 'k-123',
      model: 'test-model',
      client: client,
    );
    await model.send(
      const [
        ChatMessage(role: 'system', content: 'Be brief.'),
        ChatMessage(role: 'user', content: 'Hello'),
        ChatMessage(role: 'assistant', content: '', toolCalls: [
          ToolCall(id: 'c1', name: 'echo', argumentsJson: '{"text":"a"}'),
        ]),
        ChatMessage(role: 'tool', content: 'a', toolCallId: 'c1'),
      ],
      tools: const [
        ToolSpec(name: 'echo', description: 'Says it back', parameters: {'type': 'object'}),
      ],
    ).toList();

    expect(seen.url.toString(), 'http://server.test:1234/v1/chat/completions');
    expect(seen.headers['authorization'], 'Bearer k-123');
    expect(body['model'], 'test-model');
    expect(body['max_tokens'], 400);
    expect(body['stream'], true);
    expect(body['tools'][0]['function']['name'], 'echo');
    final messages = body['messages'] as List;
    expect(messages[2]['tool_calls'][0]['function']['arguments'], '{"text":"a"}');
    expect(messages[3]['tool_call_id'], 'c1');
  });

  test('no key means no authorization header, no tools means no tools field', () async {
    late http.BaseRequest seen;
    late Map<String, dynamic> body;
    final client = serverSending(textStream, onRequest: (r, b) {
      seen = r;
      body = jsonDecode(b) as Map<String, dynamic>;
    });
    await modelWith(client).send(hello).toList();
    expect(seen.headers.containsKey('authorization'), isFalse);
    expect(body.containsKey('tools'), isFalse);
  });

  test('a base address that already ends in /v1 is not doubled', () async {
    late http.BaseRequest seen;
    final client = serverSending(textStream, onRequest: (r, _) => seen = r);
    await OpenAiStyleModel(baseUrl: Uri.parse('https://api.test/v1'), model: 'm', client: client)
        .send(hello)
        .toList();
    expect(seen.url.toString(), 'https://api.test/v1/chat/completions');
  });
}
