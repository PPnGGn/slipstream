import 'dart:async';
import 'dart:convert';

import 'package:slipstream/features/vpn/data/windows/pipe_channel.dart';

/// One end of a pipe the tests drive by hand: [sent] holds the lines the
/// code under test wrote, [push] plays what the service says.
class FakePipeChannel implements PipeChannel {
  final _lines = StreamController<String>();
  final sent = <String>[];
  var closed = false;

  @override
  Stream<String> get lines => _lines.stream;

  @override
  Future<void> send(String line) async {
    if (closed) throw StateError('send on a closed channel');
    sent.add(line);
    _onSend?.call(line);
  }

  void Function(String line)? _onSend;

  /// Answers every line the code writes with [reply] (null: no answer).
  void autoReply(String? Function(Map<String, Object?> request) reply) {
    _onSend = (line) {
      final request = jsonDecode(line) as Map<String, Object?>;
      final answer = reply(request);
      if (answer != null) push(answer);
    };
  }

  /// A line from the service. A text with newlines arrives as several lines.
  void push(String text) {
    for (final line in text.split('\n')) {
      if (!_lines.isClosed) _lines.add(line);
    }
  }

  /// The service hangs up.
  Future<void> hangUp() => _lines.close();

  @override
  Future<void> close() async {
    closed = true;
    if (!_lines.isClosed) await _lines.close();
  }
}

/// Hands out the channels it is given, one per [open]; with none left, or with
/// [failure] set, [open] throws like a pipe that is not there.
class FakePipeConnector implements PipeConnector {
  final channels = <FakePipeChannel>[];
  PipeFailure? failure;
  var opened = 0;

  @override
  Future<PipeChannel> open() async {
    opened++;
    final why = failure;
    if (why != null) throw ServiceUnavailable(why, 'fake');
    if (channels.isEmpty) {
      throw const ServiceUnavailable(PipeFailure.notFound, 'no channel left');
    }
    return channels.removeAt(0);
  }
}
