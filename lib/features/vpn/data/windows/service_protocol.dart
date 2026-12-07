import 'dart:async';
import 'dart:convert';

/// The line protocol of the Windows service (docs/windows.md, "Служба и
/// пайп"): one JSON value per line, in both directions.
///
/// Only the codec is here; no pipe and no Windows API, so it runs in the tests
/// on every system.

/// The error of an answer: the service's code (`busy`, `start_failed`, …) and
/// its text, English and for the log.
class ServiceException implements Exception {
  const ServiceException(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => 'ServiceException($code): $message';
}

/// Something the service sent: an answer to a request or an event.
sealed class ServiceMessage {
  const ServiceMessage();
}

/// The answer to the request with the same [id]: [result] or [error].
class ServiceResponse extends ServiceMessage {
  const ServiceResponse({required this.id, this.result, this.error});

  final Object? id;
  final Object? result;
  final ServiceException? error;
}

/// `{"event": name, "data": …}`, sent after `subscribe`.
class ServiceEvent extends ServiceMessage {
  const ServiceEvent(this.name, this.data);

  final String name;
  final Map<String, Object?> data;
}

/// One request line, newline included. [params] is always an object: the
/// service reads it as one (an absent one it would take for an empty request).
String encodeRequest(
  int id,
  String method, [
  Map<String, Object?> params = const {},
]) => '${jsonEncode({'id': id, 'method': method, 'params': params})}\n';

/// Reads one line of the service. Throws [FormatException] for a line that is
/// neither an answer nor an event; the caller skips such a line.
ServiceMessage parseMessage(String line) {
  final Object? value;
  try {
    value = jsonDecode(line);
  } on FormatException {
    throw FormatException('The service sent a line that is not JSON', line);
  }
  if (value is! Map<String, Object?>) {
    throw FormatException('The service sent JSON that is not an object', line);
  }

  final event = value['event'];
  if (event is String) {
    final data = value['data'];
    return ServiceEvent(
      event,
      data is Map<String, Object?> ? data : <String, Object?>{},
    );
  }

  if ((value.containsKey('id') &&
          (value.containsKey('result') || value.containsKey('error'))) ||
      value.containsKey('error')) {
    final error = value['error'];
    return ServiceResponse(
      id: value['id'],
      result: value['result'],
      error: error is Map<String, Object?>
          ? ServiceException(
              '${error['code'] ?? 'internal'}',
              '${error['message'] ?? ''}',
            )
          : null,
    );
  }
  throw FormatException('The service sent a line of an unknown kind', line);
}

/// The lines of a byte stream. A line is only handed on when its newline has
/// arrived, so a message cut by the pipe's buffer is joined, and the tail of a
/// connection that broke in the middle of one is dropped, not parsed.
/// A multi-byte character cut between two chunks is kept whole.
Stream<String> splitLines(Stream<List<int>> bytes) async* {
  final pending = StringBuffer();
  await for (final text in bytes.transform(utf8.decoder)) {
    var rest = text;
    var newline = rest.indexOf('\n');
    while (newline >= 0) {
      pending.write(rest.substring(0, newline));
      final line = pending.toString().trim();
      pending.clear();
      if (line.isNotEmpty) yield line;
      rest = rest.substring(newline + 1);
      newline = rest.indexOf('\n');
    }
    pending.write(rest);
  }
}
