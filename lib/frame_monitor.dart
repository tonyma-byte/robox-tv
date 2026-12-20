import 'dart:developer' show Timeline;
import 'dart:ui' show FramePhase, FrameTiming;
import 'package:flutter/scheduler.dart';
import 'catalog.dart' show tv;

/// Device-local diagnostic sampling. Flutter frame times describe UI work;
/// Media3 reports video decoder drops and network stalls independently.
class FrameMonitor {
  final int budget;
  final List<({int time, String kind})> _changes = [];
  String _last = 'other';
  FrameMonitor(double refreshRate)
    : budget = (1000000 / (refreshRate > 0 ? refreshRate : 60)).round() {
    SchedulerBinding.instance.addTimingsCallback(collect);
  }
  void dispose() => SchedulerBinding.instance.removeTimingsCallback(collect);
  void mark(String kind) {
    final now = Timeline.now;
    if (_changes.isNotEmpty && _changes.last.time > now) _changes.removeLast();
    _changes.add((time: now, kind: kind));
    if (kind == 'scroll') _changes.add((time: now + 280000, kind: 'other'));
    if (_changes.length > 160) _changes.removeRange(0, 80);
  }

  void collect(List<FrameTiming> frames) {
    final groups = <String, List<FrameTiming>>{};
    for (final frame in frames) {
      final time = frame.timestampInMicroseconds(FramePhase.buildStart);
      while (_changes.isNotEmpty && _changes.first.time <= time) {
        _last = _changes.removeAt(0).kind;
      }
      (groups[_last] ??= []).add(frame);
    }
    for (final entry in groups.entries) {
      final rows = entry.value;
      int p95(Iterable<int> times) =>
          (times.toList()..sort())[(rows.length * .95).ceil() - 1];
      tv.invokeMethod('frames', {
        'kind': entry.key,
        'count': rows.length,
        'budgetUs': budget,
        'overBudget': rows
            .where(
              (f) =>
                  f.buildDuration.inMicroseconds > budget ||
                  f.rasterDuration.inMicroseconds > budget,
            )
            .length,
        'p95BuildUs': p95(rows.map((f) => f.buildDuration.inMicroseconds)),
        'p95RasterUs': p95(rows.map((f) => f.rasterDuration.inMicroseconds)),
      });
    }
  }
}
