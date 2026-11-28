/// Idle time before the app lock screen appears (R1.8).
enum LockTimeout {
  immediately(0, 'Immediately'),
  seconds30(30, '30 seconds'),
  minute1(60, '1 minute'),
  minutes5(300, '5 minutes');

  const LockTimeout(this.seconds, this.label);

  final int seconds;
  final String label;

  static const LockTimeout defaultValue = LockTimeout.minute1;

  static LockTimeout fromSeconds(int seconds) => values.firstWhere(
    (t) => t.seconds == seconds,
    orElse: () => defaultValue,
  );
}

/// PIN lockout policy (R1.6).
abstract final class PinLockout {
  static const int maxFailedAttempts = 5;
  static const Duration baseDuration = Duration(seconds: 30);
  static const Duration maxDuration = Duration(minutes: 15);

  /// Lock time for a given lockout level (1-based): 30 s, 60 s, 120 s ... capped.
  static Duration durationForLevel(int level) {
    if (level < 1) return Duration.zero;
    final shift = level - 1 > 16 ? 16 : level - 1;
    final candidate = baseDuration * (1 << shift);
    return candidate > maxDuration ? maxDuration : candidate;
  }
}
