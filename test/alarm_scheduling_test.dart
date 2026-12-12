import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ultimate_alarm_clock/app/data/models/alarm_model.dart';
import 'package:ultimate_alarm_clock/app/modules/addOrUpdateAlarm/controllers/add_or_update_alarm_controller.dart';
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
  int personalOffsetMinutes = 0,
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
  })
    ..personalOffsetMinutes = personalOffsetMinutes;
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
          [mon2359Shared, tue0030Shared],
          fallback,
          wantNextAlarm: false,
          triggeredAlarmId: 'shared-mon-2359',
          now: tuesday0001,
        ).firestoreId,
        'shared-mon-2359',
      );
      expect(
        Utils.selectLatestAlarm(
          [mon2359Shared, tue0030Shared],
          fallback,
          wantNextAlarm: false,
          now: tuesday0001,
        ).firestoreId,
        'shared-mon-2359',
      );
    });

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

    test(
      'returns disabled sentinel when triggeredAlarmId is missing or disabled',
      () {
        final otherAlarm = _buildAlarm(
          id: 'other-1100',
          hour: 11,
          minute: 0,
          days: List<bool>.filled(7, false),
        );
        final disabledTriggered = _buildAlarm(
          id: 'triggered-off',
          hour: 10,
          minute: 0,
          days: List<bool>.filled(7, false),
          isEnabled: false,
        );
        final fallback = _buildAlarm(
          id: 'fallback',
          hour: 8,
          minute: 0,
          days: List<bool>.filled(7, false),
        );

        final missingResult = Utils.selectLatestAlarm(
          [otherAlarm],
          fallback,
          wantNextAlarm: false,
          triggeredAlarmId: 'deleted-id',
          now: DateTime(2026, 12, 7, 10, 5),
        );
        expect(missingResult.minutesSinceMidnight, -1);
        expect(missingResult.isEnabled, isFalse);

        final disabledFallback = _buildAlarm(
          id: 'disabled-fallback',
          hour: 8,
          minute: 0,
          days: List<bool>.filled(7, false),
        );
        final disabledResult = Utils.selectLatestAlarm(
          [disabledTriggered, otherAlarm],
          disabledFallback,
          wantNextAlarm: false,
          triggeredAlarmId: 'triggered-off',
          now: DateTime(2026, 12, 7, 10, 5),
        );
        expect(disabledResult.minutesSinceMidnight, -1);
        expect(disabledResult.isEnabled, isFalse);
      },
    );

    test(
      'handles midnight (00:00) alarms and DST lookback safely',
      () {
        final midnightAlarm = _buildAlarm(
          id: 'midnight-0000',
          hour: 0,
          minute: 0,
          days: List<bool>.filled(7, false),
        );
        final morningAlarm = _buildAlarm(
          id: 'morning-0600',
          hour: 6,
          minute: 0,
          days: List<bool>.filled(7, false),
        );
        final lateNight = DateTime(2026, 12, 7, 23, 30);

        expect(midnightAlarm.minutesSinceMidnight, 0);
        expect(
          Utils.getFirstScheduledAlarm(
            midnightAlarm,
            morningAlarm,
            now: lateNight,
            treatCurrentMinuteAsPassed: true,
          ).alarmID,
          'midnight-0000',
        );
        expect(
          Utils.timeUntilAlarm(
            const TimeOfDay(hour: 0, minute: 0),
            midnightAlarm.days,
            null,
            false,
            lateNight,
          ),
          '30 minutes',
        );

        // Verify DST spring-forward independently from wall-clock offset shift:
        // in America/New_York 01:30 -> 03:20 is 50 elapsed minutes (within 60m),
        // whereas in non-DST timezones it is 110 elapsed minutes (> 60m).
        final springAlarm = _buildAlarm(
          id: 'spring-0130',
          hour: 1,
          minute: 30,
          days: List<bool>.filled(7, false),
        );
        final spring0320 = DateTime(2026, 3, 8, 3, 20);
        final springFallback = _buildAlarm(
          id: 'fallback',
          hour: 0,
          minute: 0,
          days: List<bool>.filled(7, false),
        );
        final isSpringForwardHost =
            DateTime(2026, 3, 8, 3, 0).timeZoneOffset >
                DateTime(2026, 3, 8, 1, 0).timeZoneOffset;
        final expectedId =
            isSpringForwardHost ? 'spring-0130' : 'morning-0600';
        expect(
          Utils.selectLatestAlarm(
            [springAlarm, morningAlarm],
            springFallback,
            wantNextAlarm: false,
            now: spring0320,
          ).alarmID,
          expectedId,
        );
      },
    );

    test(
      'filters disabled or sentinel alarms and supports legacy empty ID',
      () {
        final sentinel = _buildAlarm(
          id: 'sentinel',
          hour: 0,
          minute: 0,
          days: List<bool>.filled(7, false),
        )..minutesSinceMidnight = -1;
        final disabled = _buildAlarm(
          id: 'disabled',
          hour: 9,
          minute: 59,
          days: List<bool>.filled(7, false),
          isEnabled: false,
        );
        final validRecent = _buildAlarm(
          id: 'valid-0955',
          hour: 9,
          minute: 55,
          days: [true, false, false, false, false, false, false],
        );
        final fallback = _buildAlarm(
          id: 'fallback',
          hour: 8,
          minute: 0,
          days: List<bool>.filled(7, false),
        );
        final monday1000 = DateTime(2026, 12, 7, 10, 0);

        expect(
          Utils.selectLatestAlarm(
            [sentinel, disabled, validRecent],
            fallback,
            wantNextAlarm: false,
            triggeredAlarmId: '',
            now: monday1000,
          ).alarmID,
          'valid-0955',
        );

        final allInactive = Utils.selectLatestAlarm(
          [sentinel, disabled],
          fallback,
          wantNextAlarm: false,
          now: monday1000,
        );
        expect(allInactive.minutesSinceMidnight, -1);
        expect(allInactive.isEnabled, isFalse);
      },
    );

    test(
      'ringOn future alarmDate overrides weekday repeat and handles seconds',
      () {
        final monday1000Seconds = DateTime(2026, 12, 7, 10, 0, 45);
        final futureRingOnOverTueRepeat = _buildAlarm(
          id: 'fri-ringon',
          hour: 10,
          minute: 1,
          days: [false, true, false, false, false, false, false],
          alarmDate: '2026-12-11',
          ringOn: true,
        );

        expect(
          Utils.getNextOccurrenceDateTime(
            futureRingOnOverTueRepeat,
            now: monday1000Seconds,
            treatCurrentMinuteAsPassed: true,
          ),
          DateTime(2026, 12, 11, 10, 1),
        );

        final oneMinuteAway = _buildAlarm(
          id: 'one-min',
          hour: 10,
          minute: 1,
          days: List<bool>.filled(7, false),
        );
        expect(
          Utils.timeUntilNextOccurrence(
            oneMinuteAway,
            now: DateTime(2026, 12, 7, 10, 0, 30),
            treatCurrentMinuteAsPassed: true,
          ),
          'less than 1 minute',
        );

        // Cache coherence and key differentiation via deterministic clock.
        Utils.clearTimeUntilAlarmCache();
        addTearDown(() => Utils.setClockForTesting(null));
        var fakeNow = DateTime(2026, 12, 7, 23, 58, 0);
        Utils.setClockForTesting(() => fakeNow);

        const futureTime = TimeOfDay(hour: 23, minute: 59);
        final days = List<bool>.filled(7, false);
        final futureDate = fakeNow.add(const Duration(days: 2));
        final first = Utils.timeUntilAlarm(futureTime, days);
        fakeNow = DateTime(2026, 12, 7, 23, 58, 30);
        final cached = Utils.timeUntilAlarm(futureTime, days);
        fakeNow = DateTime(2026, 12, 7, 23, 59, 0);
        final rolledOver = Utils.timeUntilAlarm(futureTime, days);
        final futureDated = Utils.timeUntilAlarm(
          futureTime,
          days,
          futureDate,
          true,
        );
        expect(first, '1 minute');
        expect(cached, 'less than 1 minute');
        expect(rolledOver, '1 day');
        expect(futureDated, '2 days');
        final tuesday = List<bool>.filled(7, false)..[1] = true;
        expect(Utils.timeUntilAlarm(futureTime, tuesday, futureDate, false),
            '1 day');
        expect(Utils.timeUntilAlarm(futureTime, tuesday, futureDate, true),
            '2 days');
      },
    );

    test(
      'rejects upcoming occurrences whose difference truncates to 0 minutes',
      () {
        final fired0955 = _buildAlarm(
          id: 'fired-0955',
          hour: 9,
          minute: 55,
          days: List<bool>.filled(7, false),
        );
        final upcoming1000 = _buildAlarm(
          id: 'upcoming-1000',
          hour: 10,
          minute: 0,
          days: List<bool>.filled(7, false),
        );
        final fallback = _buildAlarm(
          id: 'fallback',
          hour: 8,
          minute: 0,
          days: List<bool>.filled(7, false),
        );

        // At 09:59:30, 10:00 is still 30s away; fired 09:55 must win.
        expect(
          Utils.selectLatestAlarm(
            [fired0955, upcoming1000],
            fallback,
            wantNextAlarm: false,
            now: DateTime(2026, 12, 7, 9, 59, 30),
          ).alarmID,
          'fired-0955',
        );

        // At 10:00:00, 10:00 has arrived (0s elapsed) and must win.
        expect(
          Utils.selectLatestAlarm(
            [fired0955, upcoming1000],
            fallback,
            wantNextAlarm: false,
            now: DateTime(2026, 12, 7, 10, 0, 0),
          ).alarmID,
          'upcoming-1000',
        );
      },
    );

    test(
      'applies midnight-crossing shared offset to Ring On and repeat schedules',
      () {
        final sunday2300 = DateTime(2026, 12, 6, 23, 0);
        final sunday2355 = DateTime(2026, 12, 6, 23, 55);

        final sharedRingOn = _buildAlarm(
          id: 'shared-ringon',
          hour: 23,
          minute: 50,
          days: List<bool>.filled(7, false),
          alarmDate: '2026-12-07',
          ringOn: true,
          personalOffsetMinutes: -20,
        );
        expect(
          Utils.getNextOccurrenceDateTime(
            sharedRingOn,
            now: sunday2300,
            treatCurrentMinuteAsPassed: true,
          ),
          DateTime(2026, 12, 6, 23, 50),
        );
        final lookbackFallback = _buildAlarm(
          id: 'fallback',
          hour: 8,
          minute: 0,
          days: List<bool>.filled(7, false),
        );
        expect(
          Utils.selectLatestAlarm(
            [
              sharedRingOn,
              _buildAlarm(
                id: 'upcoming',
                hour: 23,
                minute: 56,
                days: List<bool>.filled(7, false),
              ),
            ],
            lookbackFallback,
            wantNextAlarm: false,
            now: sunday2355,
          ).alarmID,
          'shared-ringon',
        );

        final sharedMondayRepeat = _buildAlarm(
          id: 'shared-mon-repeat',
          hour: 23,
          minute: 50,
          days: [true, false, false, false, false, false, false],
          personalOffsetMinutes: -20,
        );
        expect(
          Utils.getNextOccurrenceDateTime(
            sharedMondayRepeat,
            now: sunday2300,
            treatCurrentMinuteAsPassed: true,
          ),
          DateTime(2026, 12, 6, 23, 50),
        );
        expect(
          Utils.getNextOccurrenceDateTime(
            sharedMondayRepeat,
            now: sunday2355,
            treatCurrentMinuteAsPassed: true,
          ),
          DateTime(2026, 12, 13, 23, 50),
        );
      },
    );

    test('shared offsets use wall time across spring forward', () {
      final member = _buildAlarm(
        id: 'before-0310',
        hour: 1,
        minute: 40,
        days: List<bool>.filled(7, true),
        personalOffsetMinutes: -90,
      );
      expect(Utils.getNextOccurrenceDateTime(member, now: DateTime(2026, 3, 8)),
          DateTime(2026, 3, 8, 1, 40));
    });

    test(
      'compares shifted DST spring-forward instants consistently with native',
      () {
        final daily0230 = _buildAlarm(
          id: 'daily-0230',
          hour: 2,
          minute: 30,
          days: List<bool>.filled(7, false),
        );
        final march8At0305 = DateTime(2026, 3, 8, 3, 5);
        final isSpringForwardHost =
            DateTime(2026, 3, 8, 3, 0).timeZoneOffset >
                DateTime(2026, 3, 8, 1, 0).timeZoneOffset;

        final next = Utils.getNextOccurrenceDateTime(
          daily0230,
          now: march8At0305,
          treatCurrentMinuteAsPassed: true,
        );
        if (isSpringForwardHost) {
          expect(next, DateTime(2026, 3, 8, 2, 30));
          expect(next.difference(march8At0305), const Duration(minutes: 25));
        } else {
          expect(next, DateTime(2026, 3, 9, 2, 30));
        }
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

  group('AddOrUpdateAlarmController.resolveInitialIsFutureDate', () {
    test(
      'does not promote stale future alarmDate on repeating alarms when '
      'ringOn is false',
      () {
      expect(
        AddOrUpdateAlarmController.resolveInitialIsFutureDate(
          ringOn: false,
          days: [true, false, false, false, false, false, false],
          selectedDate: DateTime(2026, 12, 11),
          now: monday1000,
        ),
        isFalse,
      );
      expect(
        AddOrUpdateAlarmController.resolveInitialIsFutureDate(
          ringOn: false,
          days: List<bool>.filled(7, false),
          selectedDate: DateTime(2026, 12, 11),
          now: monday1000,
        ),
        isTrue,
      );
      expect(
        AddOrUpdateAlarmController.resolveInitialIsFutureDate(
          ringOn: true,
          days: [true, false, false, false, false, false, false],
          selectedDate: DateTime(2026, 12, 7),
          now: monday1000,
        ),
        isTrue,
      );
      expect(
        AddOrUpdateAlarmController.resolveInitialIsFutureDate(
          ringOn: true,
          days: [true, false, false, false, false, false, false],
          selectedDate: DateTime(2026, 12, 6),
          now: monday1000,
        ),
        isFalse,
      );
    });
  });
}
