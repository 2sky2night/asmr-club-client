import 'package:asmr_club_client/providers/sleep_timer_provider.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('SleepTimerProvider', () {
    test('starts a timer and reports remaining time from the end time', () {
      var now = DateTime(2027, 1, 1, 12);
      final timer = SleepTimerProvider(
        onExpire: () async {},
        now: () => now,
        tickInterval: const Duration(hours: 1),
      );
      addTearDown(timer.dispose);

      expect(timer.isActive, isFalse);
      expect(timer.remaining, Duration.zero);
      expect(timer.start(const Duration(hours: 2)), isTrue);
      expect(timer.isActive, isTrue);
      expect(timer.endsAt, DateTime(2027, 1, 1, 14));
      expect(timer.remaining, const Duration(hours: 2));

      now = now.add(const Duration(minutes: 30));
      expect(timer.remaining, const Duration(hours: 1, minutes: 30));
    });

    test('rejects a second timer while one is active', () {
      final timer = SleepTimerProvider(
        onExpire: () async {},
        tickInterval: const Duration(hours: 1),
      );
      addTearDown(timer.dispose);

      expect(timer.start(const Duration(hours: 1)), isTrue);
      final firstEndsAt = timer.endsAt;
      expect(timer.start(const Duration(hours: 5)), isFalse);
      expect(timer.endsAt, firstEndsAt);
    });

    test('rejects non-positive durations', () {
      final timer = SleepTimerProvider(
        onExpire: () async {},
        tickInterval: const Duration(hours: 1),
      );
      addTearDown(timer.dispose);

      expect(timer.start(Duration.zero), isFalse);
      expect(timer.start(const Duration(hours: -1)), isFalse);
      expect(timer.isActive, isFalse);
    });

    test('cancel resets state and prevents expiration callback', () async {
      var expired = 0;
      final timer = SleepTimerProvider(
        onExpire: () async {
          expired++;
        },
        tickInterval: const Duration(milliseconds: 5),
      );
      addTearDown(timer.dispose);

      timer.start(const Duration(milliseconds: 10));
      timer.cancel();
      expect(timer.isActive, isFalse);
      expect(timer.endsAt, isNull);
      expect(timer.remaining, Duration.zero);

      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(expired, 0);
    });

    test('expires once, clears state and invokes onExpire', () async {
      var expired = 0;
      final timer = SleepTimerProvider(
        onExpire: () async {
          expired++;
        },
        tickInterval: const Duration(milliseconds: 5),
      );
      addTearDown(timer.dispose);

      timer.start(const Duration(milliseconds: 10));
      await Future<void>.delayed(const Duration(milliseconds: 60));

      expect(expired, 1);
      expect(timer.isActive, isFalse);
      expect(timer.remaining, Duration.zero);

      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(expired, 1);
    });

    test('formats remaining time as HH:MM:SS', () {
      expect(
        SleepTimerProvider.formatRemaining(const Duration(hours: 1)),
        '01:00:00',
      );
      expect(
        SleepTimerProvider.formatRemaining(
          const Duration(hours: 99, minutes: 59, seconds: 59),
        ),
        '99:59:59',
      );
      expect(
        SleepTimerProvider.formatRemaining(
          const Duration(seconds: 1, milliseconds: 200),
        ),
        '00:00:02',
      );
      expect(SleepTimerProvider.formatRemaining(Duration.zero), '00:00:00');
    });

    test('parses hour and minute units within range', () {
      expect(SleepTimerProvider.parseHours('1'), 1);
      expect(SleepTimerProvider.parseHours(' 99 '), 99);
      expect(SleepTimerProvider.parseHours('0'), 0);
      expect(SleepTimerProvider.parseHours('100'), isNull);
      expect(SleepTimerProvider.parseHours(''), 0);
      expect(SleepTimerProvider.parseHours('1.5'), isNull);
      expect(SleepTimerProvider.parseHours('abc'), isNull);
      expect(SleepTimerProvider.parseHours('-2'), isNull);

      expect(SleepTimerProvider.parseMinutes('30'), 30);
      expect(SleepTimerProvider.parseMinutes('59'), 59);
      expect(SleepTimerProvider.parseMinutes('0'), 0);
      expect(SleepTimerProvider.parseMinutes('60'), isNull);
      expect(SleepTimerProvider.parseMinutes(''), 0);
    });

    test('parses combined hours and minutes into a duration', () {
      expect(
        SleepTimerProvider.parseDuration(hours: '1', minutes: '30'),
        const Duration(hours: 1, minutes: 30),
      );
      expect(
        SleepTimerProvider.parseDuration(hours: '', minutes: '30'),
        const Duration(minutes: 30),
      );
      expect(
        SleepTimerProvider.parseDuration(hours: '99', minutes: '0'),
        const Duration(hours: 99),
      );
      expect(SleepTimerProvider.parseDuration(hours: '', minutes: ''), isNull);
      expect(
        SleepTimerProvider.parseDuration(hours: '0', minutes: '0'),
        isNull,
      );
      expect(
        SleepTimerProvider.parseDuration(hours: '99', minutes: '1'),
        isNull,
      );
      expect(
        SleepTimerProvider.parseDuration(hours: '1', minutes: '60'),
        isNull,
      );
    });
  });
}
