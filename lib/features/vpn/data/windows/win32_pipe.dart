import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:slipstream/core/platform/windows/kernel32.dart';
import 'package:slipstream/features/vpn/data/windows/pipe_channel.dart';
import 'package:slipstream/features/vpn/data/windows/service_protocol.dart';

/// The pipe the service listens on (`winvpn.DefaultPipeName`).
const defaultPipeName = 'SlipstreamCore';

const _readSize = 64 * 1024;

/// Opens the named pipe of the service with the Windows API.
///
/// The client opens the pipe with `SECURITY_SQOS_PRESENT | SECURITY_IMPERSONATION`:
/// the service imports the geo files **as the user who asked**
/// (`ImpersonateNamedPipeClient`), which it may only do if the client lets it.
class Win32PipeConnector implements PipeConnector {
  Win32PipeConnector({this.pipeName = defaultPipeName});

  final String pipeName;

  @override
  Future<PipeChannel> open() async {
    resolveKernel32();
    final path = r'\\.\pipe\' + pipeName;
    final name = path.toNativeUtf16();
    try {
      for (var attempt = 0; ; attempt++) {
        final handle = createFileW(
          name,
          genericRead | genericWrite,
          0,
          nullptr,
          openExisting,
          fileFlagOverlapped | securitySqosPresent | securityImpersonation,
          0,
        );
        if (handle != invalidHandleValue) {
          return Win32PipeChannel._(handle);
        }
        final error = getLastError();
        // Every instance of the pipe is serving somebody: the service makes a
        // new one in a moment.
        if (error == errorPipeBusy && attempt < 5) {
          waitNamedPipeW(name, 1000);
          continue;
        }
        // A failure never has the code 0: that is the code lost on the way (see
        // kernel32.dart). Asking again gets the real one.
        if (error == 0 && attempt < 5) continue;
        throw ServiceUnavailable(
          switch (error) {
            errorFileNotFound => PipeFailure.notFound,
            errorAccessDenied => PipeFailure.accessDenied,
            _ => PipeFailure.other,
          },
          'CreateFile $path failed with error $error',
        );
      }
    } finally {
      calloc.free(name);
    }
  }
}

/// A connection to the service. Reading happens in an isolate of its own (a
/// read on a pipe waits for the other side, and the window must not wait with
/// it); writing is a short call from the isolate that uses the channel.
class Win32PipeChannel implements PipeChannel {
  Win32PipeChannel._(this._handle) {
    _stopEvent = createEventW(nullptr, 1, 0, nullptr);
    _writeEvent = createEventW(nullptr, 1, 0, nullptr);
    _port.listen(_onMessage);
    lines = splitLines(_bytes.stream);
    Isolate.spawn(
      _readLoop,
      _ReaderStart(_handle, _stopEvent, _port.sendPort),
    ).catchError((Object _) {
      // No isolate, no reading: the channel ends as if the service hung up.
      _readerDone.complete();
      unawaited(_bytes.close());
      return Isolate.current;
    });
  }

  final int _handle;
  late final int _stopEvent;
  late final int _writeEvent;
  final _port = ReceivePort();
  final _bytes = StreamController<List<int>>();
  final _readerDone = Completer<void>();
  Future<void>? _closing;

  @override
  late final Stream<String> lines;

  void _onMessage(Object? message) {
    if (message == null) {
      if (!_readerDone.isCompleted) _readerDone.complete();
      if (!_bytes.isClosed) unawaited(_bytes.close());
    } else if (message is TransferableTypedData && !_bytes.isClosed) {
      _bytes.add(message.materialize().asUint8List());
    }
  }

  @override
  Future<void> send(String line) async {
    if (_closing != null) {
      throw const ServiceUnavailable(PipeFailure.other, 'the channel is closed');
    }
    final bytes = utf8.encode(line);
    final data = calloc<Uint8>(bytes.length);
    final written = calloc<Uint32>();
    resetEvent(_writeEvent);
    final overlapped = newOverlapped(_writeEvent);
    var outstanding = false; // the system may still be reading `data`
    try {
      data.asTypedList(bytes.length).setAll(0, bytes);
      outstanding = true;
      var ok = writeFile(_handle, data, bytes.length, written, overlapped);
      if (ok == 0) {
        ok = overlappedPending(overlapped)
            ? waitOverlappedResult(_handle, overlapped, written, 1)
            : pollOverlappedResult(_handle, overlapped, written, 0);
      }
      outstanding = overlappedPending(overlapped);
      if (ok == 0 || written.value != bytes.length) {
        throw const ServiceUnavailable(PipeFailure.other, 'WriteFile failed');
      }
    } finally {
      if (outstanding) abandonOverlapped(_handle, overlapped, written);
      calloc.free(data);
      calloc.free(written);
      calloc.free(overlapped);
    }
  }

  @override
  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    // The reader is asleep inside the wait: this wakes it, it cancels its read
    // and leaves. Only then is the handle closed, never under its feet.
    setEvent(_stopEvent);
    await _readerDone.future.timeout(
      const Duration(seconds: 3),
      onTimeout: () {},
    );
    closeHandle(_handle);
    closeHandle(_stopEvent);
    closeHandle(_writeEvent);
    _port.close();
    if (!_bytes.isClosed) unawaited(_bytes.close());
  }
}

class _ReaderStart {
  const _ReaderStart(this.handle, this.stopEvent, this.port);

  final int handle;
  final int stopEvent;
  final SendPort port;
}

/// Runs in its own isolate: reads the pipe until the service hangs up or the
/// stop event is set, and sends every piece to [_ReaderStart.port]; `null`
/// says it is over.
void _readLoop(_ReaderStart start) {
  resolveKernel32();
  final buffer = calloc<Uint8>(_readSize);
  final transferred = calloc<Uint32>();
  final readEvent = createEventW(nullptr, 1, 0, nullptr);
  final overlapped = newOverlapped(readEvent);
  final waits = calloc<IntPtr>(2);
  waits[0] = readEvent;
  waits[1] = start.stopEvent;
  // True while the system may still be filling `buffer`: it must not be freed
  // then, whatever way the loop was left.
  var outstanding = false;
  try {
    while (true) {
      resetEvent(readEvent);
      transferred.value = 0;
      outstanding = true;
      var ok = readFile(start.handle, buffer, _readSize, transferred, overlapped);
      if (ok == 0) {
        // Pending, or failed at once? The structure says; the error code
        // cannot be trusted (see kernel32.dart).
        if (overlappedPending(overlapped)) {
          final woke = waitForMultipleObjects(2, waits, 0, infinite);
          // Told to stop: the finally below withdraws the read.
          if (woke != waitObject0) break;
        }
        ok = pollOverlappedResult(start.handle, overlapped, transferred, 0);
      }
      // Done one way or another, unless the system says it still runs.
      outstanding = overlappedPending(overlapped);
      // Data is what was read. `ok` false with bytes in hand is a message that
      // is longer than the buffer (ERROR_MORE_DATA): the rest is the next read.
      final count = transferred.value;
      if (ok != 0 || count > 0) {
        if (count > 0) {
          start.port.send(
            TransferableTypedData.fromList([buffer.asTypedList(count)]),
          );
        }
        continue;
      }
      // Nothing and no success: the service hung up, or the read failed for good.
      break;
    }
  } finally {
    if (outstanding) abandonOverlapped(start.handle, overlapped, transferred);
    start.port.send(null);
    closeHandle(readEvent);
    calloc.free(buffer);
    calloc.free(transferred);
    calloc.free(overlapped);
    calloc.free(waits);
  }
}
