import 'dart:async';

import 'package:slipstream/features/vpn/data/windows/pipe_channel.dart';
import 'package:slipstream/features/vpn/data/windows/service_protocol.dart';

/// What the app asks of the service. An interface so the code that uses it is
/// tested with a fake.
abstract interface class ServiceApi {
  /// Sends [method] and returns the `result` of the answer.
  ///
  /// Throws [ServiceException] when the service answers with an error and
  /// [ServiceUnavailable] when there is no answer: the pipe is not there, the
  /// service hung up, or [timeout] passed without a line.
  Future<Map<String, Object?>> call(
    String method, {
    Map<String, Object?> params,
    Duration timeout,
  });

  /// A subscription to the events of the service, not started yet.
  ServiceWatching watch();
}

/// A subscription to the events of the service that keeps itself alive.
abstract interface class ServiceWatching {
  Stream<WatchEvent> get events;

  void start();

  /// Ends the subscription; it can be started again.
  Future<void> stop();
}

/// Requests to the service: one short connection per request, as the protocol
/// wants (docs/windows.md). Knows nothing of Windows: the pipe is a
/// [PipeConnector].
class ServiceClient implements ServiceApi {
  ServiceClient(this._connector);

  final PipeConnector _connector;
  var _nextId = 0;

  @override
  Future<Map<String, Object?>> call(
    String method, {
    Map<String, Object?> params = const {},
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final channel = await _connector.open();
    final id = ++_nextId;
    try {
      await channel.send(encodeRequest(id, method, params));
      await for (final line in channel.lines.timeout(timeout)) {
        final ServiceMessage message;
        try {
          message = parseMessage(line);
        } on FormatException {
          continue; // not ours to understand; the answer is still to come
        }
        if (message is! ServiceResponse) continue;
        // Connection-level refusals (`forbidden`, `too_large`, malformed JSON)
        // arrive before a request id exists (`"id": null`).
        if (message.id != id && (message.id != null || message.error == null)) {
          continue;
        }
        final error = message.error;
        if (error != null) throw error;
        final result = message.result;
        return result is Map<String, Object?> ? result : <String, Object?>{};
      }
      throw ServiceUnavailable(
        PipeFailure.other,
        'the service hung up before answering "$method"',
      );
    } on TimeoutException {
      throw ServiceUnavailable(
        PipeFailure.other,
        'no answer to "$method" in ${timeout.inSeconds} s',
      );
    } finally {
      await _closeQuietly(channel);
    }
  }

  @override
  ServiceWatcher watch({
    List<Duration> retryDelays = const [
      Duration(milliseconds: 500),
      Duration(seconds: 1),
      Duration(seconds: 2),
      Duration(seconds: 5),
    ],
  }) => ServiceWatcher(_connector, retryDelays: retryDelays);
}

Future<void> _closeQuietly(PipeChannel channel) async {
  try {
    await channel.close();
  } on Object {
    // The connection is gone either way.
  }
}

/// What a [ServiceWatcher] reports.
sealed class WatchEvent {
  const WatchEvent();
}

/// Subscribed: events follow, the current status first.
class WatchConnected extends WatchEvent {
  const WatchConnected();
}

/// An event of the service.
class WatchEventArrived extends WatchEvent {
  const WatchEventArrived(this.event);

  final ServiceEvent event;
}

/// The connection is gone or never came. Said once per outage, not on every
/// retry; [reason] is the last thing that went wrong.
class WatchLost extends WatchEvent {
  const WatchLost(this.reason);

  final ServiceUnavailable reason;
}

/// Keeps a subscription to the service alive: connects, `subscribe`, passes
/// the events on, and when the connection ends (the service restarted, was
/// updated, or is not installed yet) connects again, slower and slower.
class ServiceWatcher implements ServiceWatching {
  ServiceWatcher(
    this._connector, {
    this.retryDelays = const [Duration(seconds: 1)],
  });

  final PipeConnector _connector;
  final List<Duration> retryDelays;
  final _events = StreamController<WatchEvent>.broadcast();

  PipeChannel? _channel;
  Completer<void>? _sleep;
  Future<void>? _loop;
  var _stopped = false;
  var _lostReported = false;

  @override
  Stream<WatchEvent> get events => _events.stream;

  @override
  void start() {
    if (_loop != null) return;
    _stopped = false;
    _loop = _run();
  }

  /// Ends the loop and hangs up. Events stop; the watcher can be started again.
  @override
  Future<void> stop() async {
    _stopped = true;
    _sleep?.complete();
    final channel = _channel;
    if (channel != null) await _closeQuietly(channel);
    await _loop;
    _loop = null;
  }

  Future<void> _run() async {
    var attempt = 0;
    while (!_stopped) {
      ServiceUnavailable? reason;
      PipeChannel? channel;
      try {
        channel = await _connector.open();
        _channel = channel;
        if (_stopped) break;
        await channel.send(encodeRequest(1, 'subscribe'));
        await for (final line in channel.lines) {
          final ServiceMessage message;
          try {
            message = parseMessage(line);
          } on FormatException {
            continue;
          }
          switch (message) {
            case ServiceResponse(:final error?):
              reason = ServiceUnavailable(
                PipeFailure.other,
                'subscribe refused: ${error.code}',
              );
            case ServiceResponse():
              attempt = 0;
              _lostReported = false;
              _emit(const WatchConnected());
            case ServiceEvent():
              _emit(WatchEventArrived(message));
          }
          if (reason != null) break;
        }
        reason ??= const ServiceUnavailable(
          PipeFailure.other,
          'the service hung up',
        );
      } on ServiceUnavailable catch (e) {
        reason = e;
      } on Object catch (e) {
        reason = ServiceUnavailable(PipeFailure.other, '$e');
      } finally {
        _channel = null;
        if (channel != null) await _closeQuietly(channel);
      }
      if (_stopped) break;

      if (!_lostReported) {
        _lostReported = true;
        _emit(WatchLost(reason));
      }
      await _wait(retryDelays[attempt.clamp(0, retryDelays.length - 1)]);
      attempt++;
    }
  }

  void _emit(WatchEvent event) {
    if (!_events.isClosed && !_stopped) _events.add(event);
  }

  Future<void> _wait(Duration delay) async {
    final wake = _sleep = Completer<void>();
    await Future.any([Future<void>.delayed(delay), wake.future]);
    _sleep = null;
  }
}
