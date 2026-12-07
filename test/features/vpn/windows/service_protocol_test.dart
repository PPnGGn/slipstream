import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:slipstream/features/vpn/data/windows/service_protocol.dart';

void main() {
  group('encodeRequest', () {
    test('is one line of JSON that ends with a newline', () {
      final line = encodeRequest(7, 'start', {'mode': 'tun', 'ipv6': true});
      expect(line.endsWith('\n'), isTrue);
      expect(line.indexOf('\n'), line.length - 1);
      expect(jsonDecode(line), {
        'id': 7,
        'method': 'start',
        'params': {'mode': 'tun', 'ipv6': true},
      });
    });

    test('sends empty params as an object, not null', () {
      final decoded = jsonDecode(encodeRequest(1, 'status')) as Map;
      expect(decoded['params'], <String, Object?>{});
    });

    test('keeps a config with newlines on one line', () {
      final line = encodeRequest(1, 'start', {'configJson': '{\n"a": 1\n}'});
      expect(line.split('\n').length, 2); // the line and the empty tail
    });
  });

  group('parseMessage', () {
    test('an answer with a result', () {
      final msg = parseMessage('{"id":3,"result":{"listenAddr":"127.0.0.1:9"}}');
      expect(msg, isA<ServiceResponse>());
      final r = msg as ServiceResponse;
      expect(r.id, 3);
      expect(r.error, isNull);
      expect((r.result as Map)['listenAddr'], '127.0.0.1:9');
    });

    test('an answer with an error', () {
      final msg =
          parseMessage('{"id":3,"error":{"code":"busy","message":"a session"}}')
              as ServiceResponse;
      expect(msg.error?.code, 'busy');
      expect(msg.error?.message, 'a session');
    });

    test('a connection-level error with null or omitted id', () {
      final nullId =
          parseMessage(
                '{"id":null,"error":{"code":"forbidden","message":"not console"}}',
              )
              as ServiceResponse;
      expect(nullId.id, isNull);
      expect(nullId.error?.code, 'forbidden');

      final noId =
          parseMessage(
                '{"error":{"code":"too_large","message":"over 16 MB"}}',
              )
              as ServiceResponse;
      expect(noId.id, isNull);
      expect(noId.error?.code, 'too_large');
    });

    test('an answer with an empty result', () {
      final msg = parseMessage('{"id":4,"result":{}}') as ServiceResponse;
      expect(msg.result, <String, Object?>{});
      expect(msg.error, isNull);
    });

    test('an event', () {
      final msg =
          parseMessage('{"event":"status","data":{"state":"connected"}}')
              as ServiceEvent;
      expect(msg.name, 'status');
      expect(msg.data, {'state': 'connected'});
    });

    test('an event without data has empty data', () {
      final msg = parseMessage('{"event":"tunnel_lost"}') as ServiceEvent;
      expect(msg.data, <String, Object?>{});
    });

    test('a line that is not JSON is a FormatException', () {
      expect(() => parseMessage('listening'), throwsFormatException);
    });

    test('JSON that is neither an answer nor an event is a FormatException', () {
      expect(() => parseMessage('[1,2]'), throwsFormatException);
      expect(() => parseMessage('{"hello":1}'), throwsFormatException);
    });
  });

  group('splitLines', () {
    Future<List<String>> run(List<List<int>> chunks) =>
        splitLines(Stream.fromIterable(chunks)).toList();

    test('joins a line that arrives in pieces', () async {
      final bytes = utf8.encode('{"a":1}\n{"b":2}\n');
      final lines = await run([
        bytes.sublist(0, 4),
        bytes.sublist(4, 9),
        bytes.sublist(9),
      ]);
      expect(lines, ['{"a":1}', '{"b":2}']);
    });

    test('does not break a character cut in the middle', () async {
      final bytes = utf8.encode('{"t":"ключ"}\n');
      final lines = await run([bytes.sublist(0, 8), bytes.sublist(8)]);
      expect(lines, ['{"t":"ключ"}']);
    });

    test('several lines in one chunk', () async {
      final lines = await run([utf8.encode('1\n2\n3\n')]);
      expect(lines, ['1', '2', '3']);
    });

    test('skips empty lines', () async {
      final lines = await run([utf8.encode('1\n\n2\n')]);
      expect(lines, ['1', '2']);
    });

    test('drops a final line with no newline: it was cut off', () async {
      final lines = await run([utf8.encode('1\n{"half":')]);
      expect(lines, ['1']);
    });
  });

  group('ServiceException', () {
    test('prints the code and the message', () {
      expect(
        const ServiceException('busy', 'a session is running').toString(),
        contains('busy'),
      );
    });
  });
}
