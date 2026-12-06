import 'dart:ffi';

import 'package:ffi/ffi.dart';

/// The few kernel32 functions the Windows build of the app uses, bound by hand
/// with dart:ffi (no package between the app and the API). Handles are plain
/// ints (`HANDLE` is pointer-sized, `IntPtr`). Nothing here runs on another
/// platform: the library is opened on first use.
///
/// **`GetLastError` is not reliable from Dart.** It has to be read right after
/// the call that failed, but the Dart runtime may call the Windows API itself in
/// between (the first use of a binding looks the function up; a garbage
/// collection or another safepoint does the rest), and the code is then 0. It
/// read 0 after a `ReadFile` that was in fact pending, and the buffer was freed
/// under a read still in progress. So: the bindings are all made first
/// ([resolveKernel32]), most of them are `isLeaf` (a plain call, as few
/// surprises as possible; a leaf call must be quick, so the ones that wait are
/// not), and **no decision depends on the code read**: whether an operation is
/// pending is read from the `OVERLAPPED` ([overlappedPending]), whether a call
/// worked from its result. The code is for the log.

// Access and flags of CreateFileW.
const genericRead = 0x80000000;
const genericWrite = 0x40000000;
const openExisting = 3;
const fileFlagOverlapped = 0x40000000;

/// With `securityImpersonation` these say how far the server may act as this
/// user. The service imports the geo files as the user who asked, which it can
/// only do if the client does not forbid it (docs/windows.md, "import_geo").
const securitySqosPresent = 0x00100000;
const securityImpersonation = 0x00020000;

const invalidHandleValue = -1;
const infinite = 0xFFFFFFFF;
const waitObject0 = 0;

// Errors that mean something to the callers.
const errorFileNotFound = 2;
const errorAccessDenied = 5;
const errorBrokenPipe = 109;
const errorMoreData = 234;
const errorPipeBusy = 231;
const errorPipeNotConnected = 233;
const errorIoPending = 997;
const errorOperationAborted = 995;

/// Size of the `OVERLAPPED` structure on 64-bit Windows, and where its event
/// handle sits (the app is only built for x64).
const overlappedSize = 32;
const _overlappedEventIndex = 3; // in IntPtr-sized slots

final _kernel32 = DynamicLibrary.open('kernel32.dll');

final createFileW = _kernel32
    .lookupFunction<
      IntPtr Function(
        Pointer<Utf16>,
        Uint32,
        Uint32,
        Pointer<Void>,
        Uint32,
        Uint32,
        IntPtr,
      ),
      int Function(Pointer<Utf16>, int, int, Pointer<Void>, int, int, int)
    >('CreateFileW', isLeaf: true);

final readFile = _kernel32
    .lookupFunction<
      Int32 Function(
        IntPtr,
        Pointer<Uint8>,
        Uint32,
        Pointer<Uint32>,
        Pointer<Uint8>,
      ),
      int Function(int, Pointer<Uint8>, int, Pointer<Uint32>, Pointer<Uint8>)
    >('ReadFile', isLeaf: true);

final writeFile = _kernel32
    .lookupFunction<
      Int32 Function(
        IntPtr,
        Pointer<Uint8>,
        Uint32,
        Pointer<Uint32>,
        Pointer<Uint8>,
      ),
      int Function(int, Pointer<Uint8>, int, Pointer<Uint32>, Pointer<Uint8>)
    >('WriteFile', isLeaf: true);

/// The result of an operation that has finished, without waiting: for the
/// ones that have not, it fails at once.
final pollOverlappedResult = _kernel32
    .lookupFunction<
      Int32 Function(IntPtr, Pointer<Uint8>, Pointer<Uint32>, Int32),
      int Function(int, Pointer<Uint8>, Pointer<Uint32>, int)
    >('GetOverlappedResult', isLeaf: true);

/// Waits (bWait = TRUE) for the operation to finish. Not a leaf call: it may
/// take a while. The error after it is not available.
final waitOverlappedResult = _kernel32
    .lookupFunction<
      Int32 Function(IntPtr, Pointer<Uint8>, Pointer<Uint32>, Int32),
      int Function(int, Pointer<Uint8>, Pointer<Uint32>, int)
    >('GetOverlappedResult');

final cancelIoEx = _kernel32
    .lookupFunction<
      Int32 Function(IntPtr, Pointer<Uint8>),
      int Function(int, Pointer<Uint8>)
    >('CancelIoEx', isLeaf: true);

final closeHandle = _kernel32
    .lookupFunction<Int32 Function(IntPtr), int Function(int)>(
      'CloseHandle',
      isLeaf: true,
    );

final createEventW = _kernel32
    .lookupFunction<
      IntPtr Function(Pointer<Void>, Int32, Int32, Pointer<Utf16>),
      int Function(Pointer<Void>, int, int, Pointer<Utf16>)
    >('CreateEventW', isLeaf: true);

final setEvent = _kernel32
    .lookupFunction<Int32 Function(IntPtr), int Function(int)>(
      'SetEvent',
      isLeaf: true,
    );

final resetEvent = _kernel32
    .lookupFunction<Int32 Function(IntPtr), int Function(int)>(
      'ResetEvent',
      isLeaf: true,
    );

/// Waits: not a leaf call.
final waitForMultipleObjects = _kernel32
    .lookupFunction<
      Uint32 Function(Uint32, Pointer<IntPtr>, Int32, Uint32),
      int Function(int, Pointer<IntPtr>, int, int)
    >('WaitForMultipleObjects');

/// Waits: not a leaf call.
final waitNamedPipeW = _kernel32
    .lookupFunction<
      Int32 Function(Pointer<Utf16>, Uint32),
      int Function(Pointer<Utf16>, int)
    >('WaitNamedPipeW');

final getLastError = _kernel32
    .lookupFunction<Uint32 Function(), int Function()>(
      'GetLastError',
      isLeaf: true,
    );

/// The status the system leaves in an `OVERLAPPED` while its operation runs.
const _statusPending = 0x103;

/// Whether the operation started with [overlapped] is still running. The
/// system keeps its state in the structure (`Internal`), which is what the
/// `HasOverlappedIoCompleted` macro reads.
///
/// This, and not `GetLastError() == ERROR_IO_PENDING`, tells a pending
/// operation from a failed one: the Dart runtime may call the Windows API
/// itself between the call and `getLastError()` (a garbage collection started
/// by another isolate is enough), and then the code read is 0. Under load that
/// happened about one request in five, and a read that was only pending was
/// taken for a broken connection. **Do not make any decision of the program
/// depend on `getLastError()`**; it is for the log.
bool overlappedPending(Pointer<Uint8> overlapped) =>
    overlapped.cast<IntPtr>()[0] == _statusPending;

/// Binds every function above now. A top-level binding is made on first use,
/// and looking the function up calls the Windows API itself: if that happens
/// between a failed call and `getLastError()`, the code read is 0. So each
/// isolate that uses these functions calls this first.
void resolveKernel32() {
  final bound = <Object>[
    createFileW,
    readFile,
    writeFile,
    pollOverlappedResult,
    waitOverlappedResult,
    cancelIoEx,
    closeHandle,
    createEventW,
    setEvent,
    resetEvent,
    waitForMultipleObjects,
    waitNamedPipeW,
    getLastError,
  ];
  // Reading the list is what made the bindings above; this call is the first
  // use of `getLastError` itself.
  if (bound.isNotEmpty) getLastError();
}

/// A zeroed `OVERLAPPED` whose event is [event]. Free it with [calloc].
Pointer<Uint8> newOverlapped(int event) {
  final overlapped = calloc<Uint8>(overlappedSize);
  overlapped.cast<IntPtr>()[_overlappedEventIndex] = event;
  return overlapped;
}

/// Withdraws an operation that may still be running on [handle] and waits
/// until the system is done with [overlapped] and its buffer. Call it before
/// freeing either, whenever an operation ended in a way that does not say for
/// sure that it finished: the system writes to that memory until it does.
void abandonOverlapped(
  int handle,
  Pointer<Uint8> overlapped,
  Pointer<Uint32> transferred,
) {
  cancelIoEx(handle, overlapped);
  waitOverlappedResult(handle, overlapped, transferred, 1);
}
