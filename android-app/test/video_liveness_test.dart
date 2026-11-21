import 'package:flutter_test/flutter_test.dart';
import 'package:remotelink_android/core/video_liveness.dart';

void main() {
  test('does not mark cumulative counters as live without progress', () {
    final liveness = VideoLiveness();
    final now = DateTime.utc(2026, 11, 22);
    expect(liveness.update(0, now), isFalse);
    expect(liveness.live, isFalse);
    expect(liveness.update(-1, now), isFalse);
  });

  test('marks a new decoded frame live and detects a stall', () {
    final liveness = VideoLiveness(stallAfter: const Duration(seconds: 10));
    final start = DateTime.utc(2026, 11, 22, 12);
    expect(liveness.update(10, start), isTrue);
    expect(liveness.live, isTrue);
    expect(liveness.update(10, start.add(const Duration(seconds: 5))), isFalse);
    expect(liveness.live, isTrue);
    expect(
      liveness.update(10, start.add(const Duration(seconds: 11))),
      isFalse,
    );
    expect(liveness.live, isFalse);
    expect(liveness.stalled, isTrue);
    expect(liveness.update(11, start.add(const Duration(seconds: 12))), isTrue);
    expect(liveness.live, isTrue);
    expect(liveness.stalled, isFalse);
  });

  test('reset clears previous-frame state after a new share', () {
    final liveness = VideoLiveness();
    final now = DateTime.utc(2026, 11, 22);
    expect(liveness.update(5, now), isTrue);
    liveness.reset();
    expect(liveness.lastFrames, -1);
    expect(liveness.update(5, now.add(const Duration(seconds: 1))), isTrue);
  });

  test('seeding a cumulative counter does not mark the new share live', () {
    final liveness = VideoLiveness();
    final now = DateTime.utc(2026, 11, 22);
    liveness.seed(100);
    expect(liveness.update(100, now), isFalse);
    expect(liveness.live, isFalse);
    expect(liveness.update(101, now.add(const Duration(seconds: 1))), isTrue);
    expect(liveness.live, isTrue);
  });
}
