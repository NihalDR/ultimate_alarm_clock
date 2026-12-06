import 'package:flutter_test/flutter_test.dart';
import 'package:ultimate_alarm_clock/app/data/models/alarm_model.dart';
import 'package:ultimate_alarm_clock/app/utils/utils.dart';

AlarmModel _buildAlarm({
  required String id,
  required int hour,
  required int minute,
  required List<bool> days,
  bool isEnabled = true,
  int? minutesSinceMidnightOverride,
}) {
  final hh = hour.toString().padLeft(2, '0');
  final mm = minute.toString().padLeft(2, '0');
  return AlarmModel.fromMap({
    'alarmID': id,
    'alarmTime': '$hh:$mm',
    'minutesSinceMidnight':
        minutesSinceMidnightOverride ?? (hour * 60 + minute),
    'days': days,
    'isEnabled': isEnabled,
  });
}

void main() {
  // 2026-12-07 is a Monday (weekday == 1).
  final monday1000 = DateTime(2026, 12, 7, 10, 0);

  group('Utils.getMinutesUntilNextOccurrence', () {
    test('passed single-day repeating alarm today wraps 7 days ahead', () {
      final monday0800 = _buildAlarm(
        id: 'mon-0800',
        hour: 8,
        minute: 0,
        days: [true, false, false, false, false, false, false],
      );

      final minutes = Utils.getMinutesUntilNextOccurrence(
        monday0800,
        now: monday1000,
      );

      expect(minutes, 7 * Duration.minutesPerDay - 120);
    });

    test('passed multi-day repeating alarm today picks next active day', () {
      final monWed0800 = _buildAlarm(
        id: 'mon-wed-0800',
        hour: 8,
        minute: 0,
        days: [true, false, true, false, false, false, false],
      );

      final minutes = Utils.getMinutesUntilNextOccurrence(
        monWed0800,
        now: monday1000,
      );

      expect(minutes, 2 * Duration.minutesPerDay - 120);
    });

    test('upcoming repeating alarm later today uses day offset 0', () {
      final monday1100 = _buildAlarm(
        id: 'mon-1100',
        hour: 11,
        minute: 0,
        days: [true, false, false, false, false, false, false],
      );

      final minutes = Utils.getMinutesUntilNextOccurrence(
        monday1100,
        now: monday1000,
      );

      expect(minutes, 60);
    });

    test('wraps properly across all 7 weekdays when active day is earlier', () {
      final mondayOnly0900 = _buildAlarm(
        id: 'mon-0900',
        hour: 9,
        minute: 0,
        days: [true, false, false, false, false, false, false],
      );

      // Check Tue (1) .. Sun (6) at 10:00 -> days until Monday = 7 - dayOffset.
      for (int offset = 1; offset < 7; offset++) {
        final current = DateTime(2026, 12, 7 + offset, 10, 0);
        final expectedDays = 7 - offset;
        final minutes = Utils.getMinutesUntilNextOccurrence(
          mondayOnly0900,
          now: current,
        );

        expect(
          minutes,
          expectedDays * Duration.minutesPerDay - 60,
          reason: 'Failed wrap calculation for weekday ${current.weekday}',
        );
      }
    });

    test('handles one-time, daily, and empty day lists consistently', () {
      final oneTimeFuture = _buildAlarm(
        id: 'once-1030',
        hour: 10,
        minute: 30,
        days: List<bool>.filled(7, false),
      );
      final oneTimePast = _buildAlarm(
        id: 'once-0930',
        hour: 9,
        minute: 30,
        days: List<bool>.filled(7, false),
      );
      final dailyPast = _buildAlarm(
        id: 'daily-0930',
        hour: 9,
        minute: 30,
        days: List<bool>.filled(7, true),
      );
      final emptyDays = _buildAlarm(
        id: 'empty-days-0930',
        hour: 9,
        minute: 30,
        days: [],
      );

      expect(
        Utils.getMinutesUntilNextOccurrence(oneTimeFuture, now: monday1000),
        30,
      );
      expect(
        Utils.getMinutesUntilNextOccurrence(oneTimePast, now: monday1000),
        Duration.minutesPerDay - 30,
      );
      expect(
        Utils.getMinutesUntilNextOccurrence(dailyPast, now: monday1000),
        Duration.minutesPerDay - 30,
      );
      expect(
        Utils.getMinutesUntilNextOccurrence(emptyDays, now: monday1000),
        Duration.minutesPerDay - 30,
      );
    });

    test('exact current minute obeys treatCurrentMinuteAsPassed flag', () {
      final mon1000 = _buildAlarm(
        id: 'mon-1000',
        hour: 10,
        minute: 0,
        days: [true, false, false, false, false, false, false],
      );
      final monWed1000 = _buildAlarm(
        id: 'mon-wed-1000',
        hour: 10,
        minute: 0,
        days: [true, false, true, false, false, false, false],
      );
      final oneTime1000 = _buildAlarm(
        id: 'once-1000',
        hour: 10,
        minute: 0,
        days: List<bool>.filled(7, false),
      );

      expect(
        Utils.getMinutesUntilNextOccurrence(
          mon1000,
          now: monday1000,
          treatCurrentMinuteAsPassed: false,
        ),
        0,
      );
      expect(
        Utils.getMinutesUntilNextOccurrence(
          mon1000,
          now: monday1000,
          treatCurrentMinuteAsPassed: true,
        ),
        7 * Duration.minutesPerDay - 1,
      );
      expect(
        Utils.getMinutesUntilNextOccurrence(
          monWed1000,
          now: monday1000,
          treatCurrentMinuteAsPassed: true,
        ),
        2 * Duration.minutesPerDay - 1,
      );
      expect(
        Utils.getMinutesUntilNextOccurrence(
          oneTime1000,
          now: monday1000,
          treatCurrentMinuteAsPassed: true,
        ),
        Duration.minutesPerDay - 1,
      );
    });

    test('handles 23:59 midnight boundary without overflow', () {
      final monday2359 = DateTime(2026, 12, 7, 23, 59);
      final tuesday0000 = _buildAlarm(
        id: 'tue-0000',
        hour: 0,
        minute: 0,
        days: [false, true, false, false, false, false, false],
      );
      final monday0000 = _buildAlarm(
        id: 'mon-0000',
        hour: 0,
        minute: 0,
        days: [true, false, false, false, false, false, false],
      );
      final monday2359Alarm = _buildAlarm(
        id: 'mon-2359',
        hour: 23,
        minute: 59,
        days: [true, false, false, false, false, false, false],
      );

      final tueMinutes = Utils.getMinutesUntilNextOccurrence(
        tuesday0000,
        now: monday2359,
        treatCurrentMinuteAsPassed: true,
      );
      final nextMon0000Minutes = Utils.getMinutesUntilNextOccurrence(
        monday0000,
        now: monday2359,
        treatCurrentMinuteAsPassed: true,
      );
      final nextMon2359Minutes = Utils.getMinutesUntilNextOccurrence(
        monday2359Alarm,
        now: monday2359,
        treatCurrentMinuteAsPassed: true,
      );

      expect(tueMinutes, 0);
      expect(nextMon0000Minutes, 6 * Duration.minutesPerDay);
      expect(nextMon2359Minutes, 7 * Duration.minutesPerDay - 1);
      expect(tueMinutes < nextMon0000Minutes, isTrue);
      expect(nextMon0000Minutes < nextMon2359Minutes, isTrue);
    });
  });

  group('Utils.getFirstScheduledAlarm', () {
    test('upcoming one-time alarm beats passed repeating alarm today', () {
      final passedMon0800 = _buildAlarm(
        id: 'passed-mon',
        hour: 8,
        minute: 0,
        days: [true, false, false, false, false, false, false],
      );
      final upcomingOnce1100 = _buildAlarm(
        id: 'upcoming-once',
        hour: 11,
        minute: 0,
        days: List<bool>.filled(7, false),
      );

      final first = Utils.getFirstScheduledAlarm(
        passedMon0800,
        upcomingOnce1100,
        now: monday1000,
      );

      expect(first.alarmID, 'upcoming-once');
    });

    test('upcoming repeating alarm beats passed repeating alarm today', () {
      final passedMon0800 = _buildAlarm(
        id: 'passed-mon',
        hour: 8,
        minute: 0,
        days: [true, false, false, false, false, false, false],
      );
      final upcomingMon1100 = _buildAlarm(
        id: 'upcoming-mon',
        hour: 11,
        minute: 0,
        days: [true, false, false, false, false, false, false],
      );

      final first = Utils.getFirstScheduledAlarm(
        passedMon0800,
        upcomingMon1100,
        now: monday1000,
      );

      expect(first.alarmID, 'upcoming-mon');
    });

    test('passed alarm today compares actual next weekday vs tomorrow', () {
      final passedMon0800 = _buildAlarm(
        id: 'passed-mon',
        hour: 8,
        minute: 0,
        days: [true, false, false, false, false, false, false],
      );
      final tuesday0700 = _buildAlarm(
        id: 'tue-0700',
        hour: 7,
        minute: 0,
        days: [false, true, false, false, false, false, false],
      );

      final first = Utils.getFirstScheduledAlarm(
        passedMon0800,
        tuesday0700,
        now: monday1000,
      );

      expect(first.alarmID, 'tue-0700');
    });

    test('multi-day alarm ringing in 2 days beats 7-day passed alarm', () {
      final passedMon0800 = _buildAlarm(
        id: 'mon-only',
        hour: 8,
        minute: 0,
        days: [true, false, false, false, false, false, false],
      );
      final monThu0800 = _buildAlarm(
        id: 'mon-thu',
        hour: 8,
        minute: 0,
        days: [true, false, false, true, false, false, false],
      );

      final first = Utils.getFirstScheduledAlarm(
        passedMon0800,
        monThu0800,
        now: monday1000,
      );

      expect(first.alarmID, 'mon-thu');
    });

    test('earlier-in-week active day beats later wrap-around day', () {
      final wednesday1000 = DateTime(2026, 12, 9, 10, 0);
      final monday0800 = _buildAlarm(
        id: 'mon-0800',
        hour: 8,
        minute: 0,
        days: [true, false, false, false, false, false, false],
      );
      final tuesday0800 = _buildAlarm(
        id: 'tue-0800',
        hour: 8,
        minute: 0,
        days: [false, true, false, false, false, false, false],
      );

      final first = Utils.getFirstScheduledAlarm(
        tuesday0800,
        monday0800,
        now: wednesday1000,
      );

      expect(first.alarmID, 'mon-0800');
    });

    test('selects earliest alarm across all 7 weekdays', () {
      for (int dayOffset = 0; dayOffset < 7; dayOffset++) {
        final now = DateTime(2026, 12, 7 + dayOffset, 10, 0);
        final nextDayIndex = (dayOffset + 1) % 7;
        final twoDaysIndex = (dayOffset + 2) % 7;

        final passedTodayDays = List<bool>.filled(7, false);
        passedTodayDays[dayOffset] = true;

        final tomorrowDays = List<bool>.filled(7, false);
        tomorrowDays[nextDayIndex] = true;

        final twoDaysLaterDays = List<bool>.filled(7, false);
        twoDaysLaterDays[twoDaysIndex] = true;

        final passedToday = _buildAlarm(
          id: 'passed-today',
          hour: 8,
          minute: 0,
          days: passedTodayDays,
        );
        final tomorrow = _buildAlarm(
          id: 'tomorrow',
          hour: 9,
          minute: 0,
          days: tomorrowDays,
        );
        final twoDaysLater = _buildAlarm(
          id: 'two-days-later',
          hour: 7,
          minute: 0,
          days: twoDaysLaterDays,
        );

        expect(
          Utils.getFirstScheduledAlarm(
            passedToday,
            tomorrow,
            now: now,
          ).alarmID,
          'tomorrow',
        );
        expect(
          Utils.getFirstScheduledAlarm(
            twoDaysLater,
            tomorrow,
            now: now,
          ).alarmID,
          'tomorrow',
        );
      }
    });

    test('respects isEnabled and empty-DB sentinel (-1)', () {
      final disabledEarlier = _buildAlarm(
        id: 'disabled',
        hour: 10,
        minute: 5,
        days: List<bool>.filled(7, false),
        isEnabled: false,
      );
      final enabledLater = _buildAlarm(
        id: 'enabled',
        hour: 12,
        minute: 0,
        days: List<bool>.filled(7, false),
      );
      final emptySentinel = _buildAlarm(
        id: 'sentinel',
        hour: 0,
        minute: 0,
        days: List<bool>.filled(7, false),
        minutesSinceMidnightOverride: -1,
      );

      expect(
        Utils.getFirstScheduledAlarm(
          disabledEarlier,
          enabledLater,
          now: monday1000,
        ).alarmID,
        'enabled',
      );
      expect(
        Utils.getFirstScheduledAlarm(
          emptySentinel,
          enabledLater,
          now: monday1000,
        ).alarmID,
        'enabled',
      );
      expect(
        Utils.getFirstScheduledAlarm(
          enabledLater,
          emptySentinel,
          now: monday1000,
        ).alarmID,
        'enabled',
      );
    });
  });

  group('Upcoming alarm ordering', () {
    test('sorts enabled alarms strictly by next occurrence', () {
      final alarms = [
        _buildAlarm(
          id: 'passed-mon-only',
          hour: 8,
          minute: 0,
          days: [true, false, false, false, false, false, false],
        ),
        _buildAlarm(
          id: 'disabled-1015',
          hour: 10,
          minute: 15,
          days: List<bool>.filled(7, false),
          isEnabled: false,
        ),
        _buildAlarm(
          id: 'passed-mon-wed',
          hour: 8,
          minute: 0,
          days: [true, false, true, false, false, false, false],
        ),
        _buildAlarm(
          id: 'upcoming-mon-1100',
          hour: 11,
          minute: 0,
          days: [true, false, false, false, false, false, false],
        ),
        _buildAlarm(
          id: 'exact-once-1000',
          hour: 10,
          minute: 0,
          days: List<bool>.filled(7, false),
        ),
      ];

      alarms.sort((a, b) {
        if (a.isEnabled != b.isEnabled) {
          return a.isEnabled ? -1 : 1;
        }
        final aUpcoming = Utils.getMinutesUntilNextOccurrence(
          a,
          now: monday1000,
          treatCurrentMinuteAsPassed: true,
        );
        final bUpcoming = Utils.getMinutesUntilNextOccurrence(
          b,
          now: monday1000,
          treatCurrentMinuteAsPassed: true,
        );
        return aUpcoming.compareTo(bUpcoming);
      });

      expect(
        alarms.map((a) => a.alarmID).toList(),
        [
          'upcoming-mon-1100',
          'exact-once-1000',
          'passed-mon-wed',
          'passed-mon-only',
          'disabled-1015',
        ],
      );
    });
  });
}
