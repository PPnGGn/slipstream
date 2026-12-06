import 'dart:io';
import 'dart:math' show min;

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:injectable/injectable.dart';
import 'package:slipstream/core/models/vpn_server/vpn_server.dart';
import 'package:slipstream/features/ping/data/ping_gate.dart';
import 'package:slipstream/features/ping/data/ping_settings_store.dart';
import 'package:slipstream/features/ping/data/ping_target_resolver.dart';
import 'package:slipstream/features/ping/domain/entities/ping_round_result.dart';
import 'package:slipstream/features/ping/domain/entities/ping_target.dart';
import 'package:slipstream/features/ping/domain/usecases/measure_ping_use_case.dart';
import 'package:slipstream/features/ping/presentation/ping_entry.dart';

/// Whole-screen ping state: one entry per server id, plus the display
/// settings that the badge and list sorting react to.
class PingViewState {
  const PingViewState({
    this.entries = const {},
    this.displayMode = PingDisplayMode.numbers,
    this.sortByPing = true,
    this.isRunning = false,
  });

  final Map<String, PingEntry> entries;
  final PingDisplayMode displayMode;
  final bool sortByPing;

  /// True while any round of the latest run is still in flight.
  /// The list keeps its order during a run and re-sorts when this
  /// flips to false (spec: sort once, after all rounds finish).
  final bool isRunning;

  PingViewState copyWith({
    Map<String, PingEntry>? entries,
    PingDisplayMode? displayMode,
    bool? sortByPing,
    bool? isRunning,
  }) => PingViewState(
    entries: entries ?? this.entries,
    displayMode: displayMode ?? this.displayMode,
    sortByPing: sortByPing ?? this.sortByPing,
    isRunning: isRunning ?? this.isRunning,
  );
}

/// One cubit for the whole server list screen (spec: not per-card).
/// Runs a fixed-size worker pool over all resolved targets.
///
/// Runs may overlap (app-start ping, pull-to-refresh, a refreshed
/// subscription). Each server belongs to the latest run that includes it:
/// an older run drops its results for that server and skips it if it has
/// not started it yet, but keeps measuring the rest of its own servers —
/// nothing is left stuck as a pulsing placeholder.
@lazySingleton
class PingCubit extends Cubit<PingViewState> {
  PingCubit(this._measure, this._resolver, this._settings, this._gate)
    : super(
        PingViewState(
          displayMode: _settings.loadDisplayMode(),
          sortByPing: _settings.loadSortByPing(),
        ),
      );

  /// Spec: 5-10 concurrent probes; keeps 50+ servers from opening all
  /// sockets at once. Each round is now at most 3 short attempts (see
  /// MeasurePingUseCase), so a worker pool pulling from a shared queue
  /// keeps every slot busy instead of waiting for the slowest server
  /// in a fixed batch before starting the next one.
  static const maxConcurrentPings = 8;

  final MeasurePingUseCase _measure;
  final PingTargetResolver _resolver;
  final PingSettingsStore _settings;
  final PingGate _gate;

  var _lastRunId = 0;
  var _activeRuns = 0;

  /// Server id -> the run whose results its entry takes.
  final _owners = <String, int>{};

  /// The single pipeline for every trigger; callers only differ in which
  /// server list they pass (spec: one method, param = ids).
  Future<void> runForServers(List<VpnServer> servers) async {
    // No run at all while a ping would only measure our own tunnel (see
    // PingGate): the numbers already on the screen stay.
    if (!_gate.allowed) return;
    final runId = ++_lastRunId;
    final before = state.entries;

    final targets = <MapEntry<VpnServer, PingTarget>>[];
    for (final server in servers) {
      final target = _resolver.resolve(server);
      if (target != null) targets.add(MapEntry(server, target));
    }
    if (targets.isEmpty) return;

    for (final t in targets) {
      _owners[t.key.id] = runId;
    }
    _activeRuns++;
    emit(
      state.copyWith(
        isRunning: true,
        entries: {
          ...state.entries,
          for (final t in targets)
            t.key.id: t.value.probe == PingProbe.none
                ? const PingEntry.unsupported()
                : const PingEntry.queued(),
        },
      ),
    );

    // mKCP servers never enter the work queue: there's no probe for
    // them, so they'd just sit as "unsupported" forever if they did.
    final queue = [
      for (final t in targets)
        if (t.value.probe != PingProbe.none) t,
    ];

    // Each worker walks a disjoint stride (0, N, 2N, ...) instead of
    // pulling from a shared cursor — nothing to coordinate, so there's
    // no race to get wrong.
    final workerCount = min(maxConcurrentPings, queue.length);
    final dnsCache = <String, Future<List<InternetAddress>>>{};

    Future<void> worker(int start) async {
      var index = start;
      while (index < queue.length) {
        if (isClosed) return;
        // The tunnel came up since the run began: the rest would be false.
        if (!_gate.allowed) return;
        final target = queue[index];
        if (_owners[target.key.id] == runId) {
          await _runRound(runId, target, dnsCache, before);
        }
        index += workerCount;
      }
    }

    try {
      await Future.wait(List.generate(workerCount, worker));
    } finally {
      _activeRuns--;
      // A server this run did not get to (or whose answer was dropped) must
      // not stay a pulsing placeholder: back to what it showed before.
      if (!isClosed) {
        for (final t in targets) {
          final entry = state.entries[t.key.id];
          if (_owners[t.key.id] == runId &&
              (entry?.status == PingRunStatus.queued ||
                  entry?.status == PingRunStatus.measuring)) {
            _restoreEntry(t.key.id, before);
          }
        }
      }
      _owners.removeWhere((_, owner) => owner == runId);
    }

    if (!isClosed) emit(state.copyWith(isRunning: _activeRuns > 0));
  }

  Future<void> _runRound(
    int runId,
    MapEntry<VpnServer, PingTarget> target,
    Map<String, Future<List<InternetAddress>>> dnsCache,
    Map<String, PingEntry> before,
  ) async {
    final server = target.key;
    _patchEntry(runId, server.id, const PingEntry.measuring());

    final result = await _measure.measure(target.value, dnsCache: dnsCache);
    // The tunnel came up while the probe was out: its answer is the tunnel's.
    if (!_gate.allowed) {
      if (_owners[server.id] == runId) _restoreEntry(server.id, before);
      return;
    }
    _patchEntry(
      runId,
      server.id,
      PingEntry(
        status: result.status == PingRoundStatus.unreachable
            ? PingRunStatus.dead
            : PingRunStatus.measured,
        latencyMs: result.latencyMs,
        attemptCount: result.attemptCount,
        successCount: result.successCount,
        failureReason: result.failureReason,
      ),
    );
  }

  /// Puts the entry of [serverId] back to what [before] had (or removes it).
  void _restoreEntry(String serverId, Map<String, PingEntry> before) {
    if (isClosed) return;
    final entries = {...state.entries};
    final earlier = before[serverId];
    if (earlier == null) {
      entries.remove(serverId);
    } else {
      entries[serverId] = earlier;
    }
    emit(state.copyWith(entries: entries));
  }

  void _patchEntry(int runId, String serverId, PingEntry entry) {
    if (_owners[serverId] != runId || isClosed) return;
    emit(state.copyWith(entries: {...state.entries, serverId: entry}));
  }

  void setDisplayMode(PingDisplayMode mode) {
    _settings.saveDisplayMode(mode);
    emit(state.copyWith(displayMode: mode));
  }

  void setSortByPing(bool enabled) {
    _settings.saveSortByPing(enabled);
    emit(state.copyWith(sortByPing: enabled));
  }
}
