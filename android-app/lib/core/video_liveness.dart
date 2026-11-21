/// Tracks monotonically increasing decoded-frame counters for the optional
/// desktop video. A renderer callback is preferred, but it can be missed; a
/// counter increase is a safe fallback, while an unchanged counter can mark a
/// stalled stream without tearing down control.
class VideoLiveness {
  VideoLiveness({this.stallAfter = const Duration(seconds: 10)});

  final Duration stallAfter;

  int _lastFrames = -1;
  DateTime? _lastProgress;
  bool _live = false;
  bool _stalled = false;

  int get lastFrames => _lastFrames;
  bool get live => _live;
  bool get stalled => _stalled;

  /// Returns true only when a new decoded frame is observed. It never treats a
  /// cumulative counter by itself as live.
  bool update(int framesDecoded, DateTime now) {
    if (framesDecoded <= 0 || framesDecoded == _lastFrames) {
      if (_live &&
          _lastProgress != null &&
          now.difference(_lastProgress!) > stallAfter) {
        _live = false;
        _stalled = true;
      }
      return false;
    }
    _lastFrames = framesDecoded;
    _lastProgress = now;
    _live = true;
    _stalled = false;
    return true;
  }

  void reset() {
    _lastFrames = -1;
    _lastProgress = null;
    _live = false;
    _stalled = false;
  }

  /// Establishes a baseline without treating a cumulative counter from an
  /// earlier share as a live frame.
  void seed(int framesDecoded) {
    _lastFrames = framesDecoded;
    _lastProgress = null;
    _live = false;
    _stalled = false;
  }
}
