import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ultimate_alarm_clock/app/data/models/alarm_model.dart';
import 'package:ultimate_alarm_clock/app/utils/timezone_utils.dart';
import 'package:ultimate_alarm_clock/app/utils/utils.dart';

AlarmModel _buildAlarm({
  required String id,
  required int hour,
  required int minute,
  required List<bool> days,
  bool isEnabled = true,
  String alarmDate = '',
  bool ringOn = false,
  String? firestoreId,
  int? minutesSinceMidnightOverride,
}) {
  final hh = hour.toString().padLeft(2, '0');
  final mm = minute.toString().padLeft(2, '0');
  return AlarmModel.fromMap({
    'alarmID': id,
    'firestoreId': firestoreId,
    'alarmTime': '$hh:$mm',
    'minutesSinceMidnight':
        minutesSinceMidnightOverride ?? (hour * 60 + minute),
    'days': days,
    'isEnabled': isEnabled,
    'alarmDate': alarmDate,
    'ringOn': ringOn,
  });
}

void main() {
  // 2026-12-07 is a Monday (weekday == 1).
  final monday1000 = DateTime(2026, 12, 7, 10, 0);

  group('Utils.tryParseAlarmDate', () {
    test('parses standard and trailing-space alarm dates safely', () {
      expect(Utils.tryParseAlarmDate('2026-12-11 '), DateTime(2026, 12, 11));
      expect(Utils.tryParseAlarmDate('2026-12-11'), DateTime(2026, 12, 11));
      expect(Utils.tryParseAlarmDate(''), isNull);
      expect(Utils.tryParseAlarmDate('   '), isNull);
      expect(Utils.tryParseAlarmDate('invalid-date'), isNull);
      expect(Utils.tryParseAlarmDate('2026-02-30'), isNull);
    });
  });

  group('Utils.getMinutesUntilNextOccurrence', () {
    test(
      'keeps full minutes when treatCurrentMinuteAsPassed is true',
      () {
      final monday1100 = _buildAlarm(
        id: 'mon-1100',
        hour: 11,
        minute: 0,
        days: [true, false, false, false, false, false, false],
      );
      final tuesday0000 = _buildAlarm(
        id: 'tue-0000',
        hour: 0,
        minute: 0,
        days: [false, true, false, false, false, false, false],
      );

      expect(
        Utils.getMinutesUntilNextOccurrence(
          monday1100,
          now: monday1000,
          treatCurrentMinuteAsPassed: true,
        ),
        60,
      );
      expect(
        Utils.getMinutesUntilNextOccurrence(
          tuesday0000,
          now: DateTime(2026, 12, 7, 23, 59),
          treatCurrentMinuteAsPassed: true,
        ),
        1,
      );
    });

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
        7 * Duration.minutesPerDay,
      );
      expect(
        Utils.getMinutesUntilNextOccurrence(
          monWed1000,
          now: monday1000,
          treatCurrentMinuteAsPassed: true,
        ),
        2 * Duration.minutesPerDay,
      );
      expect(
        Utils.getMinutesUntilNextOccurrence(
          oneTime1000,
          now: monday1000,
          treatCurrentMinuteAsPassed: true,
        ),
        Duration.minutesPerDay,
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

      expect(tueMinutes, 1);
      expect(nextMon0000Minutes, 6 * Duration.minutesPerDay + 1);
      expect(nextMon2359Minutes, 7 * Duration.minutesPerDay);
      expect(tueMinutes < nextMon0000Minutes, isTrue);
      expect(nextMon0000Minutes < nextMon2359Minutes, isTrue);
    });

    test(
      'honors future alarmDate for ringOn and undated repeat-free alarms',
      () {
      // Friday 2026-12-11 (4 days after Monday 2026-12-07).
      final friday1100 = _buildAlarm(
        id: 'fri-1100',
        hour: 11,
        minute: 0,
        days: List<bool>.filled(7, false),
        alarmDate: '2026-12-11 ',
        ringOn: true,
      );
      final fridayNoFlag = _buildAlarm(
        id: 'fri-1100-no-flag',
        hour: 11,
        minute: 0,
        days: List<bool>.filled(7, false),
        alarmDate: '2026-12-11',
        ringOn: false,
      );
      final pastDateOneTime = _buildAlarm(
        id: 'past-date',
        hour: 11,
        minute: 0,
        days: List<bool>.filled(7, false),
        alarmDate: '2026-12-05 ',
        ringOn: false,
      );

      expect(
        Utils.getMinutesUntilNextOccurrence(friday1100, now: monday1000),
        4 * Duration.minutesPerDay + 60,
      );
      expect(
        Utils.getMinutesUntilNextOccurrence(fridayNoFlag, now: monday1000),
        4 * Duration.minutesPerDay + 60,
      );
      expect(
        Utils.getMinutesUntilNextOccurrence(pastDateOneTime, now: monday1000),
        60,
      );
    });

    test(
      'handles today ringOn future and already-passed without negatives',
      () {
      final todayRingOnUpcoming = _buildAlarm(
        id: 'today-upcoming',
        hour: 11,
        minute: 0,
        days: List<bool>.filled(7, false),
        alarmDate: '2026-12-07 ',
        ringOn: true,
      );
      final todayRingOnPassed = _buildAlarm(
        id: 'today-passed',
        hour: 9,
        minute: 0,
        days: List<bool>.filled(7, false),
        alarmDate: '2026-12-07 ',
        ringOn: true,
      );

      expect(
        Utils.getMinutesUntilNextOccurrence(
          todayRingOnUpcoming,
          now: monday1000,
        ),
        60,
      );
      expect(
        Utils.getMinutesUntilNextOccurrence(todayRingOnPassed, now: monday1000),
        Duration.minutesPerDay - 60,
      );
    });
  });

  group('Utils.getNextOccurrenceDateTime', () {
    test(
      'returns exact local DateTime for weekday and date-specific alarms',
      () {
        final thursday1100 = _buildAlarm(
          id: 'thu-1100',
          hour: 11,
          minute: 0,
          days: [false, false, false, true, false, false, false],
        );
        final friday1100 = _buildAlarm(
          id: 'fri-1100',
          hour: 11,
          minute: 0,
          days: List<bool>.filled(7, false),
          alarmDate: '2026-12-11 ',
          ringOn: true,
        );
        final monday1000WithSeconds = DateTime(2026, 12, 7, 10, 0, 30);
        final mon1000 = _buildAlarm(
          id: 'mon-1000',
          hour: 10,
          minute: 0,
          days: [true, false, false, false, false, false, false],
        );

        expect(
          Utils.getNextOccurrenceDateTime(thursday1100, now: monday1000),
          DateTime(2026, 12, 10, 11, 0),
        );
        expect(
          Utils.getNextOccurrenceDateTime(friday1100, now: monday1000),
          DateTime(2026, 12, 11, 11, 0),
        );
        expect(
          Utils.getNextOccurrenceDateTime(
            mon1000,
            now: monday1000WithSeconds,
            treatCurrentMinuteAsPassed: true,
          ),
          DateTime(2026, 12, 14, 10, 0),
        );
      },
    );
  });

  group('Utils.timeUntilNextOccurrence', () {
    test(
      'honors today ringOn date even when repeat days omit today',
      () {
        final todayRingOnWithTuesdayRepeat = _buildAlarm(
          id: 'today-ringon-tue',
          hour: 11,
          minute: 0,
          days: [false, true, false, false, false, false, false],
          alarmDate: '2026-12-07 ',
          ringOn: true,
        );

        expect(
          Utils.getNextOccurrenceDateTime(
            todayRingOnWithTuesdayRepeat,
            now: monday1000,
            treatCurrentMinuteAsPassed: true,
          ),
          DateTime(2026, 12, 7, 11, 0),
        );
        expect(
          Utils.timeUntilNextOccurrence(
            todayRingOnWithTuesdayRepeat,
            now: monday1000,
            treatCurrentMinuteAsPassed: true,
          ),
          '1 hour',
        );
        expect(
          Utils.timeUntilAlarm(
            const TimeOfDay(hour: 11, minute: 0),
            todayRingOnWithTuesdayRepeat.days,
            Utils.tryParseAlarmDate(todayRingOnWithTuesdayRepeat.alarmDate),
            todayRingOnWithTuesdayRepeat.ringOn,
            monday1000,
          ),
          '1 hour',
        );
        // Without ringOn, Monday's default alarmDate still defers to Tuesday.
        expect(
          Utils.timeUntilAlarm(
            const TimeOfDay(hour: 11, minute: 0),
            todayRingOnWithTuesdayRepeat.days,
            Utils.tryParseAlarmDate(todayRingOnWithTuesdayRepeat.alarmDate),
            false,
            monday1000,
          ),
          '1 day 1 hour',
        );
      },
    );

    test(
      'falls through to next active weekday once today ringOn has passed',
      () {
        final todayPassedRingOnWithTuesdayRepeat = _buildAlarm(
          id: 'today-passed-ringon-tue',
          hour: 9,
          minute: 0,
          days: [false, true, false, false, false, false, false],
          alarmDate: '2026-12-07 ',
          ringOn: true,
        );
        final exactCurrentRingOnWithTuesdayRepeat = _buildAlarm(
          id: 'today-exact-ringon-tue',
          hour: 10,
          minute: 0,
          days: [false, true, false, false, false, false, false],
          alarmDate: '2026-12-07 ',
          ringOn: true,
        );

        expect(
          Utils.getNextOccurrenceDateTime(
            todayPassedRingOnWithTuesdayRepeat,
            now: monday1000,
            treatCurrentMinuteAsPassed: true,
          ),
          DateTime(2026, 12, 8, 9, 0),
        );
        expect(
          Utils.timeUntilNextOccurrence(
            todayPassedRingOnWithTuesdayRepeat,
            now: monday1000,
            treatCurrentMinuteAsPassed: true,
          ),
          '23 hours',
        );
        expect(
          Utils.timeUntilNextOccurrence(
            exactCurrentRingOnWithTuesdayRepeat,
            now: monday1000,
            treatCurrentMinuteAsPassed: true,
          ),
          '1 day',
        );
      },
    );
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

    test(
      'Tuesday repeating alarm beats Friday date-specific alarm on Monday',
      () {
      final monTue0800 = _buildAlarm(
        id: 'mon-tue-0800',
        hour: 8,
        minute: 0,
        days: [true, true, false, false, false, false, false],
      );
      final friday1100 = _buildAlarm(
        id: 'fri-1100',
        hour: 11,
        minute: 0,
        days: List<bool>.filled(7, false),
        alarmDate: '2026-12-11 ',
        ringOn: true,
      );

      final first = Utils.getFirstScheduledAlarm(
        friday1100,
        monTue0800,
        now: monday1000,
        treatCurrentMinuteAsPassed: true,
      );

      expect(first.alarmID, 'mon-tue-0800');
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

    test(
      'respects isEnabled and empty-DB sentinel (-1) while keeping 00:00',
      () {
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
      final midnightValid = _buildAlarm(
        id: 'midnight',
        hour: 0,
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
          midnightValid,
          now: monday1000,
        ).alarmID,
        'midnight',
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

  group('Utils.selectLatestAlarm', () {
    test('keeps firing repeating alarm selected after trigger minute', () {
      final monday0800 = _buildAlarm(
        id: 'mon-0800',
        hour: 8,
        minute: 0,
        days: [true, false, false, false, false, false, false],
      );
      final once0900 = _buildAlarm(
        id: 'once-0900',
        hour: 9,
        minute: 0,
        days: List<bool>.filled(7, false),
      );
      final fallback = _buildAlarm(
        id: 'fallback',
        hour: 0,
        minute: 0,
        days: List<bool>.filled(7, false),
      );
      final monday0801 = DateTime(2026, 12, 7, 8, 1);

      expect(
        Utils.selectLatestAlarm(
          [monday0800, once0900],
          fallback,
          wantNextAlarm: false,
          triggeredAlarmId: 'mon-0800',
          now: monday0801,
        ).alarmID,
        'mon-0800',
      );

      // Even without triggeredAlarmId, recent-trigger lookback resolves 08:00.
      expect(
        Utils.selectLatestAlarm(
          [monday0800, once0900],
          fallback,
          wantNextAlarm: false,
          now: monday0801,
        ).alarmID,
        'mon-0800',
      );

      // Next-occurrence lookup still picks 09:00 over passed repeating 08:00.
      expect(
        Utils.selectLatestAlarm(
          [monday0800, once0900],
          fallback,
          wantNextAlarm: true,
          now: monday0801,
        ).alarmID,
        'once-0900',
      );
    });

    test(
      'matches shared alarms by firestoreId and crosses midnight safely',
      () {
      final mon2359Shared = _buildAlarm(
        id: '',
        firestoreId: 'shared-mon-2359',
        hour: 23,
        minute: 59,
        days: [true, false, false, false, false, false, false],
      );
      final tue0000Shared = _buildAlarm(
        id: '',
        firestoreId: 'shared-tue-0000',
        hour: 0,
        minute: 0,
        days: [false, true, false, false, false, false, false],
      );
      final tue0030Shared = _buildAlarm(
        id: '',
        firestoreId: 'shared-tue-0030',
        hour: 0,
        minute: 30,
        days: [false, true, false, false, false, false, false],
      );
      final fallback = _buildAlarm(
        id: 'fallback',
        hour: 0,
        minute: 0,
        days: List<bool>.filled(7, false),
      );
      final tuesday0001 = DateTime(2026, 12, 8, 0, 1);

      expect(
        Utils.selectLatestAlarm(
          [mon2359Shared, tue0000Shared, tue0030Shared],
          fallback,
          wantNextAlarm: false,
          triggeredAlarmId: 'shared-mon-2359',
          now: tuesday0001,
        ).firestoreId,
        'shared-mon-2359',
      );
      expect(
        Utils.selectLatestAlarm(
          [mon2359Shared, tue0000Shared, tue0030Shared],
          fallback,
          wantNextAlarm: false,
          now: tuesday0001,
        ).firestoreId,
        'shared-tue-0000',
      );
    });

    test(
      'returns disabled sentinel when triggeredAlarmId is disabled or missing',
      () {
        final disabledTriggered = _buildAlarm(
          id: 'triggered-disabled',
          hour: 10,
          minute: 0,
          days: List<bool>.filled(7, false),
          isEnabled: false,
        );
        final otherEnabled = _buildAlarm(
          id: 'other-enabled',
          hour: 10,
          minute: 5,
          days: [true, false, false, false, false, false, false],
        );
        final fallback = _buildAlarm(
          id: 'fallback',
          hour: 8,
          minute: 0,
          days: List<bool>.filled(7, false),
        );

        final disabledResult = Utils.selectLatestAlarm(
          [disabledTriggered, otherEnabled],
          fallback,
          wantNextAlarm: false,
          triggeredAlarmId: 'triggered-disabled',
          now: monday1000,
        );
        expect(disabledResult.minutesSinceMidnight, -1);
        expect(disabledResult.isEnabled, isFalse);

        final missingResult = Utils.selectLatestAlarm(
          [otherEnabled],
          _buildAlarm(
            id: 'fallback-2',
            hour: 8,
            minute: 0,
            days: List<bool>.filled(7, false),
          ),
          wantNextAlarm: false,
          triggeredAlarmId: 'missing-id',
          now: monday1000,
        );
        expect(missingResult.minutesSinceMidnight, -1);
        expect(missingResult.isEnabled, isFalse);
      },
    );

    test(
      'excludes failed disabled alarm from next-alarm scheduling lookup',
      () {
        final failedToDisable = _buildAlarm(
          id: 'local-1005',
          firestoreId: 'shared-1005',
          hour: 10,
          minute: 5,
          days: List<bool>.filled(7, false),
        );
        final nextUpcoming = _buildAlarm(
          id: 'local-1100',
          hour: 11,
          minute: 0,
          days: [true, false, false, false, false, false, false],
        );

        final selected = Utils.selectLatestAlarm(
          [failedToDisable, nextUpcoming],
          _buildAlarm(
            id: 'fallback',
            hour: 0,
            minute: 0,
            days: List<bool>.filled(7, false),
          ),
          wantNextAlarm: true,
          excludedAlarmId: 'shared-1005',
          now: monday1000,
        );
        expect(selected.alarmID, 'local-1100');

        final onlyExcluded = Utils.selectLatestAlarm(
          [failedToDisable],
          _buildAlarm(
            id: 'fallback-empty',
            hour: 8,
            minute: 0,
            days: List<bool>.filled(7, false),
          ),
          wantNextAlarm: true,
          excludedAlarmId: 'local-1005',
          now: monday1000,
        );
        expect(onlyExcluded.minutesSinceMidnight, -1);
        expect(onlyExcluded.isEnabled, isFalse);
      },
    );

    test(
      'enforces exact 60-minute lookback boundary across midnight',
      () {
        final mon2355 = _buildAlarm(
          id: 'mon-2355',
          hour: 23,
          minute: 55,
          days: [true, false, false, false, false, false, false],
        );
        final tue0200 = _buildAlarm(
          id: 'tue-0200',
          hour: 2,
          minute: 0,
          days: [false, true, false, false, false, false, false],
        );
        final fallback = _buildAlarm(
          id: 'fallback',
          hour: 0,
          minute: 0,
          days: List<bool>.filled(7, false),
        );

        expect(
          Utils.selectLatestAlarm(
            [mon2355, tue0200],
            fallback,
            wantNextAlarm: false,
            now: DateTime(2026, 12, 8, 0, 55),
          ).alarmID,
          'mon-2355',
        );
        expect(
          Utils.selectLatestAlarm(
            [mon2355, tue0200],
            fallback,
            wantNextAlarm: false,
            now: DateTime(2026, 12, 8, 0, 56),
          ).alarmID,
          'tue-0200',
        );
      },
    );

    test('marks fallback minutesSinceMidnight as -1 when list is empty', () {
      final fallback = _buildAlarm(
        id: 'fallback',
        hour: 10,
        minute: 0,
        days: List<bool>.filled(7, false),
      );

      final result = Utils.selectLatestAlarm(
        [],
        fallback,
        wantNextAlarm: true,
        now: monday1000,
      );

      expect(result.minutesSinceMidnight, -1);
    });

    test(
      'fallback lookback matches same-day ringOn and stale past-date repeats',
      () {
        final todayRingOnTueRepeat = _buildAlarm(
          id: 'today-ringon-tue',
          hour: 10,
          minute: 0,
          days: [false, true, false, false, false, false, false],
          alarmDate: '2026-12-07 ',
          ringOn: true,
        );
        final staleDateMondayRepeat = _buildAlarm(
          id: 'stale-ringon-mon',
          hour: 10,
          minute: 0,
          days: [true, false, false, false, false, false, false],
          alarmDate: '2026-11-30 ',
          ringOn: true,
        );
        final laterUpcoming = _buildAlarm(
          id: 'later-1100',
          hour: 11,
          minute: 0,
          days: List<bool>.filled(7, false),
        );
        final fallback = _buildAlarm(
          id: 'fallback',
          hour: 0,
          minute: 0,
          days: List<bool>.filled(7, false),
        );
        final monday1005 = DateTime(2026, 12, 7, 10, 5);

        expect(
          Utils.selectLatestAlarm(
            [todayRingOnTueRepeat, laterUpcoming],
            fallback,
            wantNextAlarm: false,
            now: monday1005,
          ).alarmID,
          'today-ringon-tue',
        );
        expect(
          Utils.selectLatestAlarm(
            [staleDateMondayRepeat, laterUpcoming],
            fallback,
            wantNextAlarm: false,
            now: monday1005,
          ).alarmID,
          'stale-ringon-mon',
        );
      },
    );
  });

  group('Upcoming alarm ordering', () {
    test(
      'sorts enabled alarms strictly by next occurrence including dates',
      () {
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
          id: 'friday-ring-on',
          hour: 11,
          minute: 0,
          days: List<bool>.filled(7, false),
          alarmDate: '2026-12-11 ',
          ringOn: true,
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
          'friday-ring-on',
          'passed-mon-only',
          'disabled-1015',
        ],
      );
    });
  });

  group('Timezone schedule resolution', () {
    setUpAll(() async {
      await TimezoneUtils.init();
    });

    test(
      'advances alarmDate and enables ringOn when timezone conversion crosses forward midnight',
      () {
        final schedule = TimezoneUtils.resolveEffectiveSchedule(
          selectedTime: DateTime(2026, 6, 8, 22, 0),
          selectedDate: DateTime(2026, 6, 8),
          isFutureDate: false,
          isTimezoneEnabled: true,
          targetTimezoneId: 'UTC',
          localTimezoneId: 'Asia/Kolkata',
          now: DateTime(2026, 6, 8, 21, 0),
        );

        expect(schedule.dateTime, DateTime(2026, 6, 9, 3, 30));
        expect(schedule.date, DateTime(2026, 6, 9));
        expect(schedule.ringOn, isTrue);
      },
    );

    test(
      'preserves ringOn when backward midnight shift leaves occurrence ahead today on non-matching repeat days',
      () {
        final schedule = TimezoneUtils.resolveEffectiveSchedule(
          selectedTime: DateTime(2026, 6, 9, 2, 30),
          selectedDate: DateTime(2026, 6, 9),
          isFutureDate: true,
          isTimezoneEnabled: true,
          targetTimezoneId: 'UTC',
          localTimezoneId: 'America/New_York',
          now: DateTime(2026, 6, 8, 21, 0),
        );

        expect(schedule.dateTime, DateTime(2026, 6, 8, 22, 30));
        expect(schedule.date, DateTime(2026, 6, 8));
        expect(schedule.ringOn, isTrue);

        final tuesdayOnlyAlarm = _buildAlarm(
          id: 'ny-backward-tue',
          hour: schedule.dateTime.hour,
          minute: schedule.dateTime.minute,
          days: [false, true, false, false, false, false, false],
          alarmDate: schedule.date.toString().substring(0, 11),
          ringOn: schedule.ringOn,
        );
        expect(
          Utils.getNextOccurrenceDateTime(
            tuesdayOnlyAlarm,
            now: DateTime(2026, 6, 8, 21, 0),
            treatCurrentMinuteAsPassed: true,
          ),
          DateTime(2026, 6, 8, 22, 30),
        );

        final passedSchedule = TimezoneUtils.resolveEffectiveSchedule(
          selectedTime: DateTime(2026, 6, 9, 2, 30),
          selectedDate: DateTime(2026, 6, 9),
          isFutureDate: true,
          isTimezoneEnabled: true,
          targetTimezoneId: 'UTC',
          localTimezoneId: 'America/New_York',
          now: DateTime(2026, 6, 8, 23, 0),
        );
        expect(passedSchedule.ringOn, isFalse);
      },
    );

    test(
      'round-trips saved local schedule through editor restore without double conversion on update',
      () {
        final saveSchedule = TimezoneUtils.resolveScheduleWithOffset(
          selectedTime: DateTime(2026, 6, 8, 22, 0),
          selectedDate: DateTime(2026, 6, 8),
          isFutureDate: false,
          isTimezoneEnabled: true,
          targetTimezoneId: 'UTC',
          localTimezoneId: 'Asia/Kolkata',
          applyOffset: false,
          offsetDuration: 0,
          isOffsetBefore: true,
          now: DateTime(2026, 6, 8, 21, 0),
        );
        expect(saveSchedule.baseDateTime, DateTime(2026, 6, 9, 3, 30));
        expect(saveSchedule.date, DateTime(2026, 6, 9));
        expect(saveSchedule.ringOn, isTrue);

        final reopened = TimezoneUtils.restoreEditorScheduleFromLocal(
          storedAlarmDate: saveSchedule.date,
          storedAlarmTime: TimeOfDay.fromDateTime(saveSchedule.baseDateTime),
          storedMainAlarmTime: null,
          isSharedAlarmEnabled: false,
          offsetDuration: 0,
          isOffsetBefore: true,
          storedRingOn: saveSchedule.ringOn,
          isTimezoneEnabled: true,
          targetTimezoneId: 'UTC',
          localTimezoneId: 'Asia/Kolkata',
          now: DateTime(2026, 6, 8, 21, 0),
        );
        expect(reopened.selectedDate, DateTime(2026, 6, 8));
        expect(reopened.selectedTime.hour, 22);
        expect(reopened.selectedTime.minute, 0);

        final updateSchedule = TimezoneUtils.resolveScheduleWithOffset(
          selectedTime: reopened.selectedTime,
          selectedDate: reopened.selectedDate,
          isFutureDate: reopened.isFutureDate,
          isTimezoneEnabled: true,
          targetTimezoneId: 'UTC',
          localTimezoneId: 'Asia/Kolkata',
          applyOffset: false,
          offsetDuration: 0,
          isOffsetBefore: true,
          now: DateTime(2026, 6, 8, 21, 0),
        );
        expect(updateSchedule.baseDateTime, saveSchedule.baseDateTime);
        expect(updateSchedule.date, saveSchedule.date);
        expect(updateSchedule.ringOn, saveSchedule.ringOn);
      },
    );

    test(
      'computes shared alarm offsets from converted occurrence and preserves midnight rollover across edit round-trip',
      () {
        final kolkataBase = TimezoneUtils.resolveScheduleWithOffset(
          selectedTime: DateTime(2026, 6, 8, 8, 0),
          selectedDate: DateTime(2026, 6, 8),
          isFutureDate: false,
          isTimezoneEnabled: true,
          targetTimezoneId: 'UTC',
          localTimezoneId: 'Asia/Kolkata',
          applyOffset: true,
          offsetDuration: 30,
          isOffsetBefore: false,
          now: DateTime(2026, 6, 8, 12, 0),
        );
        expect(kolkataBase.baseDateTime, DateTime(2026, 6, 8, 13, 30));
        expect(kolkataBase.effectiveDateTime, DateTime(2026, 6, 8, 14, 0));

        final midnightOffsetSave = TimezoneUtils.resolveScheduleWithOffset(
          selectedTime: DateTime(2026, 6, 8, 18, 15),
          selectedDate: DateTime(2026, 6, 8),
          isFutureDate: false,
          isTimezoneEnabled: true,
          targetTimezoneId: 'UTC',
          localTimezoneId: 'Asia/Kolkata',
          applyOffset: true,
          offsetDuration: 30,
          isOffsetBefore: false,
          now: DateTime(2026, 6, 8, 21, 0),
        );
        expect(midnightOffsetSave.baseDateTime, DateTime(2026, 6, 8, 23, 45));
        expect(midnightOffsetSave.effectiveDateTime, DateTime(2026, 6, 9, 0, 15));
        expect(midnightOffsetSave.date, DateTime(2026, 6, 9));
        expect(midnightOffsetSave.ringOn, isTrue);

        final reopenedShared = TimezoneUtils.restoreEditorScheduleFromLocal(
          storedAlarmDate: midnightOffsetSave.date,
          storedAlarmTime: TimeOfDay.fromDateTime(
            midnightOffsetSave.effectiveDateTime,
          ),
          storedMainAlarmTime: TimeOfDay.fromDateTime(
            midnightOffsetSave.baseDateTime,
          ),
          isSharedAlarmEnabled: true,
          offsetDuration: 30,
          isOffsetBefore: false,
          storedRingOn: midnightOffsetSave.ringOn,
          isTimezoneEnabled: true,
          targetTimezoneId: 'UTC',
          localTimezoneId: 'Asia/Kolkata',
          now: DateTime(2026, 6, 8, 21, 0),
        );
        expect(reopenedShared.selectedDate, DateTime(2026, 6, 8));
        expect(reopenedShared.selectedTime.hour, 18);
        expect(reopenedShared.selectedTime.minute, 15);
      },
    );

    test(
      'validates system timezone IDs without forcing hardcoded fallback',
      () {
        expect(
          TimezoneUtils.resolveSystemTimezoneId(
            platformTimezoneId: 'America/New_York',
          ),
          'America/New_York',
        );
        expect(
          TimezoneUtils.resolveSystemTimezoneId(
            platformTimezoneId: 'Invalid/Zone',
            now: DateTime.utc(2026, 6, 8, 12, 0),
          ),
          'UTC',
        );
      },
    );

    test(
      'preserves date, time, and future flag when timezone conversion stays off',
      () {
        final schedule = TimezoneUtils.resolveEffectiveSchedule(
          selectedTime: DateTime(2026, 6, 8, 22, 0),
          selectedDate: DateTime(2026, 6, 10),
          isFutureDate: true,
          isTimezoneEnabled: false,
          targetTimezoneId: 'UTC',
          localTimezoneId: 'Asia/Kolkata',
          now: DateTime(2026, 6, 8, 21, 0),
        );

        expect(schedule.dateTime, DateTime(2026, 6, 8, 22, 0));
        expect(schedule.date, DateTime(2026, 6, 10));
        expect(schedule.ringOn, isTrue);
      },
    );
  });

  group('Retry schedule fingerprint comparison', () {
    test('detects schedule edits while ignoring isEnabled state changes', () {
      final snapshot = _buildAlarm(
        id: 'local-1',
        hour: 8,
        minute: 0,
        days: [true, false, false, false, false, false, false],
        alarmDate: '2026-12-07 ',
        ringOn: true,
        isEnabled: false,
      );
      final sameScheduleReEnabled = _buildAlarm(
        id: 'local-1',
        hour: 8,
        minute: 0,
        days: [true, false, false, false, false, false, false],
        alarmDate: '2026-12-07 ',
        ringOn: true,
        isEnabled: true,
      );
      final editedTime = _buildAlarm(
        id: 'local-1',
        hour: 9,
        minute: 0,
        days: [true, false, false, false, false, false, false],
        alarmDate: '2026-12-07 ',
        ringOn: true,
        isEnabled: true,
      );

      expect(
        Utils.hasMatchingAlarmSchedule(sameScheduleReEnabled, snapshot),
        isTrue,
      );
      expect(Utils.hasMatchingAlarmSchedule(editedTime, snapshot), isFalse);
    });
  });
}
