import 'dart:async';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:ultimate_alarm_clock/app/data/models/alarm_model.dart';
import 'package:ultimate_alarm_clock/app/data/models/user_model.dart';
import 'package:ultimate_alarm_clock/app/data/providers/firestore_provider.dart';
import 'package:ultimate_alarm_clock/app/data/providers/get_storage_provider.dart';
import 'package:ultimate_alarm_clock/app/data/providers/isar_provider.dart';
import 'package:ultimate_alarm_clock/app/modules/addOrUpdateAlarm/controllers/add_or_update_alarm_controller.dart';
import 'package:ultimate_alarm_clock/app/modules/home/controllers/home_controller.dart';
import 'package:ultimate_alarm_clock/app/modules/notifications/controllers/notifications_controller.dart';
import 'package:ultimate_alarm_clock/app/modules/settings/controllers/settings_controller.dart';
import 'package:ultimate_alarm_clock/app/modules/settings/controllers/theme_controller.dart';
import 'package:ultimate_alarm_clock/app/modules/splashScreen/controllers/splash_screen_controller.dart';
import 'package:timezone/timezone.dart' as tz;
import 'package:ultimate_alarm_clock/app/utils/timezone_utils.dart';
import 'package:ultimate_alarm_clock/app/utils/utils.dart';

class _TestGetStorageProvider extends GetStorageProvider {
  @override
  Future<GetStorageProvider> init() async => this;
}

class _TestThemeController extends ThemeController {
  @override
  // ignore: must_call_super
  void onInit() {}
}

// ignore: subtype_of_sealed_class
class _FakeDocumentSnapshot implements DocumentSnapshot<Map<String, dynamic>> {
  _FakeDocumentSnapshot(this._id, this._data);

  final String _id;
  final Map<String, dynamic> _data;

  @override
  String get id => _id;

  @override
  bool get exists => true;

  @override
  Map<String, dynamic>? data() => _data;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TestHomeController extends HomeController {
  @override
  // ignore: must_call_super
  void onInit() {}
}

class _TestSettingsController extends SettingsController {
  @override
  // ignore: must_call_super
  void onInit() {}
}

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
      'preserves ringOn when shared after-offset pushes past base time ahead of now',
      () {
        // June 9 02:30 UTC converts to June 8 22:30 in New York; at 23:00 local,
        // the base alone passed, but a +60m after-offset puts it at 23:30 ahead of now.
        final pendingAfterOffset = TimezoneUtils.resolveScheduleWithOffset(
          selectedTime: DateTime(2026, 6, 9, 2, 30),
          selectedDate: DateTime(2026, 6, 9),
          isFutureDate: true,
          isTimezoneEnabled: true,
          targetTimezoneId: 'UTC',
          localTimezoneId: 'America/New_York',
          applyOffset: true,
          offsetDuration: 60,
          isOffsetBefore: false,
          now: DateTime(2026, 6, 8, 23, 0),
        );
        expect(pendingAfterOffset.baseDateTime, DateTime(2026, 6, 8, 22, 30));
        expect(
          pendingAfterOffset.effectiveDateTime,
          DateTime(2026, 6, 8, 23, 30),
        );
        expect(pendingAfterOffset.date, DateTime(2026, 6, 8));
        expect(pendingAfterOffset.ringOn, isTrue);

        final tuesdayOnlyWithMondayOverride = _buildAlarm(
          id: 'ny-shared-offset-pending',
          hour: pendingAfterOffset.effectiveDateTime.hour,
          minute: pendingAfterOffset.effectiveDateTime.minute,
          days: [false, true, false, false, false, false, false],
          alarmDate: pendingAfterOffset.date.toString().substring(0, 11),
          ringOn: pendingAfterOffset.ringOn,
        );
        expect(
          Utils.getNextOccurrenceDateTime(
            tuesdayOnlyWithMondayOverride,
            now: DateTime(2026, 6, 8, 23, 0),
            treatCurrentMinuteAsPassed: true,
          ),
          DateTime(2026, 6, 8, 23, 30),
        );

        // +15m leaves effective occurrence at 22:45 (still past 23:00) -> falls through.
        final stillPassed = TimezoneUtils.resolveScheduleWithOffset(
          selectedTime: DateTime(2026, 6, 9, 2, 30),
          selectedDate: DateTime(2026, 6, 9),
          isFutureDate: true,
          isTimezoneEnabled: true,
          targetTimezoneId: 'UTC',
          localTimezoneId: 'America/New_York',
          applyOffset: true,
          offsetDuration: 15,
          isOffsetBefore: false,
          now: DateTime(2026, 6, 8, 23, 0),
        );
        expect(stillPassed.ringOn, isFalse);
      },
    );

    test(
      'restores base date for shared midnight-rollover alarms with timezone conversion off',
      () {
        final saved = TimezoneUtils.resolveScheduleWithOffset(
          selectedTime: DateTime(2026, 6, 8, 23, 45),
          selectedDate: DateTime(2026, 6, 8),
          isFutureDate: false,
          isTimezoneEnabled: false,
          targetTimezoneId: '',
          localTimezoneId: '',
          applyOffset: true,
          offsetDuration: 30,
          isOffsetBefore: false,
          now: DateTime(2026, 6, 8, 21, 0),
        );
        expect(saved.effectiveDateTime, DateTime(2026, 6, 9, 0, 15));
        expect(saved.date, DateTime(2026, 6, 9));
        expect(saved.ringOn, isTrue);

        final restored = TimezoneUtils.restoreEditorScheduleFromLocal(
          storedAlarmDate: saved.date,
          storedAlarmTime: TimeOfDay.fromDateTime(saved.effectiveDateTime),
          storedMainAlarmTime: TimeOfDay.fromDateTime(saved.baseDateTime),
          isSharedAlarmEnabled: true,
          offsetDuration: 30,
          isOffsetBefore: false,
          storedRingOn: saved.ringOn,
          isTimezoneEnabled: false,
          targetTimezoneId: '',
          localTimezoneId: '',
          now: DateTime(2026, 6, 8, 21, 0),
        );
        expect(restored.selectedDate, DateTime(2026, 6, 8));
        expect(restored.selectedTime.hour, 23);
        expect(restored.selectedTime.minute, 45);
        expect(restored.isFutureDate, isTrue);

        final resaved = TimezoneUtils.resolveScheduleWithOffset(
          selectedTime: restored.selectedTime,
          selectedDate: restored.selectedDate,
          isFutureDate: restored.isFutureDate,
          isTimezoneEnabled: false,
          targetTimezoneId: '',
          localTimezoneId: '',
          applyOffset: true,
          offsetDuration: 30,
          isOffsetBefore: false,
          now: DateTime(2026, 6, 8, 21, 0),
        );
        expect(resaved.effectiveDateTime, DateTime(2026, 6, 9, 0, 15));
        expect(resaved.date, DateTime(2026, 6, 9));
        expect(resaved.ringOn, isTrue);
      },
    );

    test(
      'preserves pending ringOn when reopening between base time and offset time and re-saving',
      () {
        final monday = DateTime(2026, 12, 7); // Monday
        final saved = TimezoneUtils.resolveScheduleWithOffset(
          selectedTime: DateTime(2026, 12, 7, 10, 10),
          selectedDate: monday,
          isFutureDate: true,
          isTimezoneEnabled: false,
          targetTimezoneId: '',
          localTimezoneId: '',
          applyOffset: true,
          offsetDuration: 30,
          isOffsetBefore: false,
          now: DateTime(2026, 12, 7, 9, 0),
        );
        expect(saved.effectiveDateTime, DateTime(2026, 12, 7, 10, 40));
        expect(saved.ringOn, isTrue);

        // Reopen at 10:20 (after 10:10 base, before 10:40 effective).
        final reopened = TimezoneUtils.restoreEditorScheduleFromLocal(
          storedAlarmDate: saved.date,
          storedAlarmTime: TimeOfDay.fromDateTime(saved.effectiveDateTime),
          storedMainAlarmTime: TimeOfDay.fromDateTime(saved.baseDateTime),
          isSharedAlarmEnabled: true,
          offsetDuration: 30,
          isOffsetBefore: false,
          storedRingOn: saved.ringOn,
          isTimezoneEnabled: false,
          targetTimezoneId: '',
          localTimezoneId: '',
          now: DateTime(2026, 12, 7, 10, 20),
        );
        expect(reopened.isFutureDate, isTrue);
        expect(reopened.selectedDate, DateTime(2026, 12, 7));
        expect(reopened.selectedTime.hour, 10);
        expect(reopened.selectedTime.minute, 10);

        final resaved = TimezoneUtils.resolveScheduleWithOffset(
          selectedTime: reopened.selectedTime,
          selectedDate: reopened.selectedDate,
          isFutureDate: reopened.isFutureDate,
          isTimezoneEnabled: false,
          targetTimezoneId: '',
          localTimezoneId: '',
          applyOffset: true,
          offsetDuration: 30,
          isOffsetBefore: false,
          now: DateTime(2026, 12, 7, 10, 20),
        );
        expect(resaved.ringOn, isTrue);
        expect(resaved.effectiveDateTime, DateTime(2026, 12, 7, 10, 40));

        // Tuesday-only repeat must still ring Monday 10:40 rather than skipping to Tuesday.
        final tuesdayRepeatAlarm = _buildAlarm(
          id: 'between-base-and-offset',
          hour: resaved.effectiveDateTime.hour,
          minute: resaved.effectiveDateTime.minute,
          days: [false, true, false, false, false, false, false],
          alarmDate: resaved.date.toString().substring(0, 11),
          ringOn: resaved.ringOn,
        );
        expect(
          Utils.getNextOccurrenceDateTime(
            tuesdayRepeatAlarm,
            now: DateTime(2026, 12, 7, 10, 20),
            treatCurrentMinuteAsPassed: true,
          ),
          DateTime(2026, 12, 7, 10, 40),
        );
      },
    );

    test(
      'shared alarm decoder + editor controller preserves 30-min offset and midnight occurrence on label-only Update and ignores late init over user edits',
      () async {
        TestWidgetsFlutterBinding.ensureInitialized();
        Get.reset();
        final previousTzLocal = tz.local;
        final completer = Completer<String?>();
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          const MethodChannel('ulticlock'),
          (call) async {
            if (call.method == 'getDeviceTimezone') {
              return completer.future;
            }
            return null;
          },
        );

        try {
          Get.put<GetStorageProvider>(_TestGetStorageProvider());
          Get.put<ThemeController>(_TestThemeController());
          final home = Get.put<HomeController>(_TestHomeController());
          Get.put<SettingsController>(_TestSettingsController());

          home.userModel.value = UserModel(
            id: 'member-b',
            fullName: 'Member B',
            firstName: 'Member',
            lastName: 'B',
            email: 'b@example.com',
          );

          // Simulate decoded shared alarm record (e.g. from Firestore map/snapshot)
          // where Monday 23:45 IST + 30m after-offset stored Tuesday 00:15 for member-b.
          final decodedShared = AlarmModel.fromMap({
            'firestoreId': 'shared-doc-1',
            'alarmID': 'shared-local-1',
            'ownerId': 'owner-a',
            'ownerName': 'Owner A',
            'lastEditedUserId': 'owner-a',
            'mutexLock': true,
            'isSharedAlarmEnabled': true,
            'sharedUserIds': ['member-b'],
            'mainAlarmTime': '23:45',
            'alarmTime': '00:15',
            'minutesSinceMidnight': 15,
            'days': [true, false, false, false, false, false, false],
            'alarmDate': '2026-06-09 ',
            'ringOn': true,
            'isTimezoneEnabled': false,
            'timezoneId': '',
            'label': 'Original Label',
            'offsetDetails': {
              'member-b': {
                'offsetDuration': 30,
                'isOffsetBefore': false,
                'offsettedTime': '00:15',
              },
            },
          });

          // Simulate AlarmModel.fromDocumentSnapshot member projection
          final memberOffset = TimezoneUtils.extractMemberOffset(
            decodedShared.offsetDetails,
            'member-b',
          );
          expect(memberOffset, isNotNull);
          expect(memberOffset!.offsetDuration, 30);
          expect(memberOffset.isOffsetBefore, isFalse);

          Get.testMode = true;
          // 1. Test label-only Update with timezone conversion off
          final controller = AddOrUpdateAlarmController();
          controller.alarmRecord.value = decodedShared;
          controller.userModel.value = home.userModel.value;
          controller.userId.value = 'member-b';
          controller.isSharedAlarmEnabled.value = true;
          controller.loadSharedScheduleFromAlarm(decodedShared);
          expect(controller.offsetDuration.value, 30);
          expect(controller.isOffsetBefore.value, isFalse);

          controller.label.value = 'Updated Label Only';
          controller.repeatDays.assignAll(decodedShared.days);
          controller.applyStoredScheduleRestoration(
            localTimezoneId: '',
            now: DateTime(2026, 6, 8, 21, 0),
          );
          expect(controller.selectedDate.value, DateTime(2026, 6, 8));
          expect(controller.selectedTime.value.hour, 23);
          expect(controller.selectedTime.value.minute, 45);
          expect(controller.isFutureDate.value, isTrue);

          final updated = controller.updatedAlarmModel(
            now: DateTime(2026, 6, 8, 21, 0),
          );
          final updatedMemberOffset = TimezoneUtils.extractMemberOffset(
            updated.offsetDetails,
            'member-b',
          );
          expect(updated.label, 'Updated Label Only');
          expect(updatedMemberOffset?.offsetDuration, 30);
          expect(updatedMemberOffset?.isOffsetBefore, isFalse);
          expect(updated.mainAlarmTime, '23:45');
          expect(updated.alarmTime, '23:45');
          expect(updated.alarmDate.trim(), '2026-06-09');
          expect(updated.ringOn, isTrue);

          final memberEntry = updated.offsetDetails!.firstWhere(
            (e) => e['userId'] == 'member-b',
          );
          expect(memberEntry['offsettedTime'], '00:15');

          // 2. Test late initializeTimezone() restores unedited schedule cleanly
          // and never overwrites a user edit made while getDeviceTimezone is pending
          final restoreCompleter = Completer<String?>();
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(
            const MethodChannel('ulticlock'),
            (call) async {
              if (call.method == 'getDeviceTimezone') {
                return restoreCompleter.future;
              }
              return null;
            },
          );

          final uneditedController = AddOrUpdateAlarmController();
          uneditedController.alarmRecord.value = AlarmModel.fromMap({
            'alarmID': 'tz-unedited',
            'alarmTime': '13:30',
            'mainAlarmTime': '13:30',
            'minutesSinceMidnight': 810,
            'days': List<bool>.filled(7, false),
            'alarmDate': '2026-06-08 ',
            'ringOn': false,
            'isTimezoneEnabled': true,
            'timezoneId': 'UTC',
          });
          uneditedController.isTimezoneEnabled.value = true;
          uneditedController.selectedTimezoneId.value = 'UTC';
          uneditedController.selectedDate.value = DateTime(2026, 6, 8);
          uneditedController.selectedTime.value = DateTime(2026, 6, 8, 13, 30);
          uneditedController.initialValues['selectedTime'] =
              uneditedController.selectedTime.value;
          uneditedController.initialValues['selectedDate'] =
              uneditedController.selectedDate.value;
          uneditedController.addListeners();

          final uneditedFuture = uneditedController.initializeTimezone(
            isExistingAlarm: true,
          );
          restoreCompleter.complete('Asia/Kolkata');
          await uneditedFuture;
          await Future<void>.delayed(Duration.zero);

          expect(uneditedController.selectedTime.value.hour, 8);
          expect(uneditedController.selectedTime.value.minute, 0);
          expect(uneditedController.changedFields['selectedTime'], isFalse);
          expect(uneditedController.changedFields['selectedDate'], isFalse);
          expect(uneditedController.isScheduleReady.value, isTrue);

          final lateEditCompleter = Completer<String?>();
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(
            const MethodChannel('ulticlock'),
            (call) async {
              if (call.method == 'getDeviceTimezone') {
                return lateEditCompleter.future;
              }
              return null;
            },
          );

          final tzController = AddOrUpdateAlarmController();
          tzController.alarmRecord.value = AlarmModel.fromMap({
            'alarmID': 'tz-late-edit',
            'alarmTime': '13:30',
            'mainAlarmTime': '13:30',
            'minutesSinceMidnight': 810,
            'days': List<bool>.filled(7, false),
            'alarmDate': '2026-06-08 ',
            'ringOn': false,
            'isTimezoneEnabled': true,
            'timezoneId': 'UTC',
          });
          tzController.isTimezoneEnabled.value = true;
          tzController.selectedTimezoneId.value = 'UTC';
          tzController.selectedDate.value = DateTime(2026, 6, 8);
          tzController.selectedTime.value = DateTime(2026, 6, 8, 13, 30);
          tzController.initialValues['selectedTime'] =
              tzController.selectedTime.value;
          tzController.initialValues['selectedDate'] =
              tzController.selectedDate.value;
          tzController.addListeners();

          final initFuture = tzController.initializeTimezone(
            isExistingAlarm: true,
          );
          final userEditedTime = DateTime(2026, 6, 8, 9, 45);
          tzController.selectedTime.value = userEditedTime;
          await Future<void>.delayed(Duration.zero);
          lateEditCompleter.complete('Asia/Kolkata');
          await initFuture;

          expect(tzController.selectedTime.value, userEditedTime);
          expect(tzController.changedFields['selectedTime'], isTrue);
          expect(tzController.isScheduleReady.value, isTrue);
        } finally {
          tz.setLocalLocation(previousTzLocal);
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(const MethodChannel('ulticlock'), null);
          Get.reset();
        }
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

    test(
      'rejects retries when timezone settings or any shared member offset changes',
      () {
        final londonDeviceSnapshot = AlarmModel.fromMap({
          'alarmID': 'tz-edit-check',
          'alarmTime': '08:00',
          'mainAlarmTime': '08:00',
          'minutesSinceMidnight': 480,
          'days': [true, false, false, false, false, false, false],
          'alarmDate': '2026-12-07 ',
          'ringOn': true,
          'isTimezoneEnabled': false,
          'timezoneId': 'Europe/London',
        });
        final switchedToUtcWinter = AlarmModel.fromMap({
          'alarmID': 'tz-edit-check',
          'alarmTime': '08:00',
          'mainAlarmTime': '08:00',
          'minutesSinceMidnight': 480,
          'days': [true, false, false, false, false, false, false],
          'alarmDate': '2026-12-07 ',
          'ringOn': true,
          'isTimezoneEnabled': true,
          'timezoneId': 'UTC',
        });
        expect(
          Utils.hasMatchingAlarmSchedule(
            switchedToUtcWinter,
            londonDeviceSnapshot,
          ),
          isFalse,
        );

        final sharedA = AlarmModel.fromMap({
          'firestoreId': 'shared-1',
          'alarmID': 'shared-1',
          'alarmTime': '08:00',
          'mainAlarmTime': '08:00',
          'minutesSinceMidnight': 480,
          'days': List<bool>.filled(7, false),
          'isSharedAlarmEnabled': true,
          'offsetDetails': {
            'user-a': {
              'offsetDuration': 0,
              'isOffsetBefore': true,
              'offsettedTime': '08:00',
            },
            'user-b': {
              'offsetDuration': 15,
              'isOffsetBefore': false,
              'offsettedTime': '08:15',
            },
          },
        });
        final sharedReorderedSameOffsets = AlarmModel.fromMap({
          'firestoreId': 'shared-1',
          'alarmID': 'shared-1',
          'alarmTime': '08:00',
          'mainAlarmTime': '08:00',
          'minutesSinceMidnight': 480,
          'days': List<bool>.filled(7, false),
          'isSharedAlarmEnabled': true,
          'offsetDetails': [
            {
              'userId': 'user-b',
              'offsetDuration': 15,
              'isOffsetBefore': false,
              'offsettedTime': '08:15',
            },
            {
              'userId': 'user-a',
              'offsetDuration': 0,
              'isOffsetBefore': true,
              'offsettedTime': '08:00',
            },
          ],
        });
        final sharedMemberBEditedOffset = AlarmModel.fromMap({
          'firestoreId': 'shared-1',
          'alarmID': 'shared-1',
          'alarmTime': '08:00',
          'mainAlarmTime': '08:00',
          'minutesSinceMidnight': 480,
          'days': List<bool>.filled(7, false),
          'isSharedAlarmEnabled': true,
          'offsetDetails': {
            'user-a': {
              'offsetDuration': 0,
              'isOffsetBefore': true,
              'offsettedTime': '08:00',
            },
            'user-b': {
              'offsetDuration': 30,
              'isOffsetBefore': false,
              'offsettedTime': '08:30',
            },
          },
        });

        expect(
          Utils.hasMatchingAlarmSchedule(sharedReorderedSameOffsets, sharedA),
          isTrue,
        );
        expect(
          Utils.hasMatchingAlarmSchedule(sharedMemberBEditedOffset, sharedA),
          isFalse,
        );
      },
    );
  });

  group('SQLite reconciliation & ignored shared candidate selection', () {
    test(
      'IsarDb.reconcileLocalAlarmSqliteDisable distinguishes absent/disabled rows from mismatched enabled edits',
      () async {
        final snapshot = _buildAlarm(
          id: 'local-sqlite-1',
          hour: 8,
          minute: 0,
          days: List<bool>.filled(7, false),
          alarmDate: '2026-12-07 ',
          ringOn: true,
          isEnabled: false,
        );

        // 1. Absent SQLite row counts as committed (nothing eligible to ring)
        final absentResult = await IsarDb.reconcileLocalAlarmSqliteDisable(
          expectedSnapshot: snapshot,
          updateMatchingRow: () async => 0,
          queryRowsByAlarmId: () async => [],
          readCurrentIsarAlarm: () async => snapshot,
          reconcileMirrorRow: (_) async => 0,
        );
        expect(absentResult.sqliteCommitted, isTrue);
        expect(absentResult.conflicted, isFalse);

        // 2. Enabled SQLite row with stale schedule + matching disabled Isar -> reconciles mirror
        var reconciledToTime = '';
        var sqliteRows = <Map<String, Object?>>[
          {'isEnabled': 1, 'minutesSinceMidnight': 420},
        ];
        final staleMirrorResult = await IsarDb.reconcileLocalAlarmSqliteDisable(
          expectedSnapshot: snapshot,
          updateMatchingRow: () async => 0,
          queryRowsByAlarmId: () async => sqliteRows,
          readCurrentIsarAlarm: () async => snapshot,
          reconcileMirrorRow: (liveIsar) async {
            reconciledToTime = liveIsar.alarmTime;
            sqliteRows = [
              {'isEnabled': 0, 'minutesSinceMidnight': 480},
            ];
            return 1;
          },
        );
        expect(staleMirrorResult.sqliteCommitted, isTrue);
        expect(staleMirrorResult.conflicted, isFalse);
        expect(reconciledToTime, '08:00');

        // 3. Enabled SQLite row with newer Isar edit -> reports conflict without overwriting
        final newerIsarEdit = _buildAlarm(
          id: 'local-sqlite-1',
          hour: 9,
          minute: 0,
          days: List<bool>.filled(7, false),
          alarmDate: '2026-12-07 ',
          ringOn: true,
          isEnabled: true,
        );
        var overwrote = false;
        final conflictResult = await IsarDb.reconcileLocalAlarmSqliteDisable(
          expectedSnapshot: snapshot,
          updateMatchingRow: () async => 0,
          queryRowsByAlarmId: () async => [
            {'isEnabled': 1, 'minutesSinceMidnight': 540},
          ],
          readCurrentIsarAlarm: () async => newerIsarEdit,
          reconcileMirrorRow: (_) async {
            overwrote = true;
            return 1;
          },
        );
        expect(conflictResult.sqliteCommitted, isFalse);
        expect(conflictResult.conflicted, isTrue);
        expect(overwrote, isFalse);
      },
    );

    test(
      'FirestoreDb.reconcileSharedAlarmSqliteDisable refuses mismatch overwrite before Firestore confirms and reconciles after',
      () async {
        var rows = <Map<String, Object?>>[
          {'isEnabled': 1},
        ];
        var reconciled = false;

        final beforeFirestoreConfirm =
            await FirestoreDb.reconcileSharedAlarmSqliteDisable(
          allowScheduleMismatchReconcile: false,
          updateMatchingRows: () async => 0,
          queryEnabledRows: () async => rows,
          reconcileMismatchedRows: () async {
            reconciled = true;
            return 1;
          },
        );
        expect(beforeFirestoreConfirm.sqliteCommitted, isFalse);
        expect(reconciled, isFalse);

        final afterFirestoreConfirm =
            await FirestoreDb.reconcileSharedAlarmSqliteDisable(
          allowScheduleMismatchReconcile: true,
          updateMatchingRows: () async => 0,
          queryEnabledRows: () async => rows,
          reconcileMismatchedRows: () async {
            reconciled = true;
            rows = [];
            return 1;
          },
        );
        expect(afterFirestoreConfirm.sqliteCommitted, isTrue);
        expect(reconciled, isTrue);

        // Re-enabling the same schedule before SQLite cleanup aborts without touching matching rows
        var touchedMatchingRows = false;
        final reEnabledSameSchedule =
            await FirestoreDb.reconcileSharedAlarmSqliteDisable(
          allowScheduleMismatchReconcile: true,
          confirmRemoteStillHandled: () async => false,
          updateMatchingRows: () async {
            touchedMatchingRows = true;
            return 1;
          },
          queryEnabledRows: () async => [
            {'isEnabled': 1},
          ],
          reconcileMismatchedRows: () async => 1,
        );
        expect(reEnabledSameSchedule.conflicted, isTrue);
        expect(reEnabledSameSchedule.sqliteCommitted, isFalse);
        expect(touchedMatchingRows, isFalse);
      },
    );

    test(
      'IsarDb.serializedAlarmWrite prevents delayed repair from interleaving with re-enable update',
      () async {
        final order = <String>[];
        final firstEntered = Completer<void>();
        final allowFirstFinish = Completer<void>();

        final first = IsarDb.serializedAlarmWrite('alarm-sync-1', () async {
          order.add('repair-start');
          firstEntered.complete();
          await allowFirstFinish.future;
          order.add('repair-end');
        });
        await firstEntered.future;

        final second = IsarDb.serializedAlarmWrite('alarm-sync-1', () async {
          order.add('update-re-enable');
        });

        await Future<void>.delayed(const Duration(milliseconds: 10));
        expect(order, ['repair-start']);

        allowFirstFinish.complete();
        await Future.wait([first, second]);
        expect(order, ['repair-start', 'repair-end', 'update-re-enable']);
      },
    );

    test(
      'HomeController.selectNextEligibleSharedAlarmCandidate skips ignored shared alarm A and schedules B',
      () async {
        final alarmA = _buildAlarm(
          id: 'shared-a',
          firestoreId: 'shared-a',
          hour: 8,
          minute: 0,
          days: List<bool>.filled(7, false),
        )..isSharedAlarmEnabled = true;
        final alarmB = _buildAlarm(
          id: 'shared-b',
          firestoreId: 'shared-b',
          hour: 9,
          minute: 0,
          days: List<bool>.filled(7, false),
        )..isSharedAlarmEnabled = true;

        final allShared = [alarmA, alarmB];
        final selected =
            await HomeController.selectNextEligibleSharedAlarmCandidate(
          initialExcludedIds: const {},
          fetchCandidate: (excludedIds) async {
            final eligible = allShared
                .where((a) => !excludedIds.contains(a.firestoreId))
                .toList();
            if (eligible.isEmpty) {
              return _buildAlarm(
                id: 'none',
                hour: 0,
                minute: 0,
                days: List<bool>.filled(7, false),
                isEnabled: false,
                minutesSinceMidnightOverride: -1,
              );
            }
            return eligible.first;
          },
          isBlocked: (candidate) async => candidate.firestoreId == 'shared-a',
        );

        expect(selected, isNotNull);
        expect(selected!.firestoreId, 'shared-b');
      },
    );

    test(
      'FirestoreDb.evaluateSharedDocMutation keeps shared one-time alarm active for other recipients until all dismiss and aborts on member offset edits',
      () {
        final owner = UserModel(
          id: 'owner-a',
          fullName: 'Owner A',
          firstName: 'Owner',
          lastName: 'A',
          email: 'a@example.com',
        );
        final memberB = UserModel(
          id: 'member-b',
          fullName: 'Member B',
          firstName: 'Member',
          lastName: 'B',
          email: 'b@example.com',
        );
        final rawDoc = <String, dynamic>{
          'ownerId': 'owner-a',
          'sharedUserIds': ['member-b'],
          'isEnabled': true,
          'alarmTime': '08:00',
          'mainAlarmTime': '08:00',
          'minutesSinceMidnight': 480,
          'days': List<bool>.filled(7, false),
          'isSharedAlarmEnabled': true,
          'label': 'Shared Morning',
          'offsetDetails': {
            'owner-a': {
              'offsetDuration': 0,
              'isOffsetBefore': true,
              'offsettedTime': '08:00',
            },
            'member-b': {
              'offsetDuration': 30,
              'isOffsetBefore': false,
              'offsettedTime': '08:30',
            },
          },
        };
        final liveForOwner = AlarmModel.fromMap({
          ...rawDoc,
          'firestoreId': 'shared-doc-9',
          'alarmID': 'shared-doc-9',
        });

        // 1. Owner ignores one-time shared alarm -> adds owner-a to dismissedByUsers without disabling globally
        final ownerIgnore = FirestoreDb.evaluateSharedDocMutation(
          docExists: true,
          rawData: rawDoc,
          liveAlarm: liveForOwner,
          expectedSnapshot: liveForOwner,
          user: owner,
          perUserDismissOnly: true,
        );
        expect(ownerIgnore.committed, isTrue);
        expect(ownerIgnore.conflicted, isFalse);
        expect(ownerIgnore.deleteDocument, isFalse);
        expect(ownerIgnore.updateFields, isNotNull);
        expect(ownerIgnore.updateFields!.containsKey('isEnabled'), isFalse);
        expect(
          ownerIgnore.updateFields!['dismissedByUsers'],
          equals(FieldValue.arrayUnion(['owner-a'])),
        );
        expect(
          ownerIgnore.updateFields!['dismissalScheduleRevision'],
          isA<String>()
              .having((s) => s.isNotEmpty, 'non-empty revision', isTrue),
        );

        // 2. Dismissed filter excludes owner-a while keeping member-b active
        final afterOwnerDismissRaw = <String, dynamic>{
          ...rawDoc,
          'dismissedByUsers': ['owner-a'],
          'dismissalScheduleRevision':
              ownerIgnore.updateFields!['dismissalScheduleRevision'],
        };
        expect(
          FirestoreDb.isRawDataDismissedByUser(afterOwnerDismissRaw, 'owner-a'),
          isTrue,
        );
        expect(
          FirestoreDb.isRawDataDismissedByUser(
            afterOwnerDismissRaw,
            'member-b',
          ),
          isFalse,
        );

        // 3. Last recipient ignoring deletes the shared alarm atomically
        final memberSnapshot = AlarmModel.fromMap({
          ...rawDoc,
          'firestoreId': 'shared-doc-9',
          'alarmID': 'shared-doc-9',
          'alarmTime': '08:30',
          'minutesSinceMidnight': 510,
        });
        final lastRecipientIgnore = FirestoreDb.evaluateSharedDocMutation(
          docExists: true,
          rawData: afterOwnerDismissRaw,
          liveAlarm: memberSnapshot,
          expectedSnapshot: memberSnapshot,
          user: memberB,
          perUserDismissOnly: true,
        );
        expect(lastRecipientIgnore.committed, isTrue);
        expect(lastRecipientIgnore.deleteDocument, isTrue);

        // 4. Member B edits their offset -> owner A's pending ignore/disable aborts as conflicted
        final liveAfterBEdit = AlarmModel.fromMap({
          ...rawDoc,
          'firestoreId': 'shared-doc-9',
          'alarmID': 'shared-doc-9',
          'offsetDetails': {
            'owner-a': {
              'offsetDuration': 0,
              'isOffsetBefore': true,
              'offsettedTime': '08:00',
            },
            'member-b': {
              'offsetDuration': 45,
              'isOffsetBefore': false,
              'offsettedTime': '08:45',
            },
          },
        });
        final conflicted = FirestoreDb.evaluateSharedDocMutation(
          docExists: true,
          rawData: rawDoc,
          liveAlarm: liveAfterBEdit,
          expectedSnapshot: liveForOwner,
          user: owner,
          perUserDismissOnly: true,
        );
        expect(conflicted.committed, isFalse);
        expect(conflicted.conflicted, isTrue);

        // 5. Explicit group-wide disable still sets isEnabled: false when unchanged
        final globalDisable = FirestoreDb.evaluateSharedDocMutation(
          docExists: true,
          rawData: rawDoc,
          liveAlarm: liveForOwner,
          expectedSnapshot: liveForOwner,
          user: owner,
          perUserDismissOnly: false,
        );
        expect(globalDisable.committed, isTrue);
        expect(globalDisable.updateFields, {'isEnabled': false});
      },
    );

    test(
      'Timezone DST & fallback fixes: target repeating DST constancy, fallback disambiguation, gap wall-clock preservation, and readiness gate',
      () async {
        // 1. Repeating target-zone alarm keeps 08:00 UTC across device DST (NY winter EST vs summer EDT)
        final dailyUtc0800 = _buildAlarm(
          id: 'utc-0800-daily',
          hour: 3,
          minute: 0,
          days: List<bool>.filled(7, true),
        )
          ..isTimezoneEnabled = true
          ..timezoneId = 'UTC'
          ..targetAlarmTime = '08:00'
          ..targetAlarmDate = '';

        final winterOccurrence = Utils.getNextOccurrenceDateTime(
          dailyUtc0800,
          now: DateTime(2026, 1, 15, 2, 0),
          localTimezoneId: 'America/New_York',
        );
        expect(winterOccurrence.year, 2026);
        expect(winterOccurrence.month, 1);
        expect(winterOccurrence.day, 15);
        expect(winterOccurrence.hour, 3);
        expect(winterOccurrence.minute, 0);
        expect(
          winterOccurrence.millisecondsSinceEpoch,
          DateTime.utc(2026, 1, 15, 8, 0).millisecondsSinceEpoch,
        );

        final summerOccurrence = Utils.getNextOccurrenceDateTime(
          dailyUtc0800,
          now: DateTime(2026, 7, 15, 2, 0),
          localTimezoneId: 'America/New_York',
        );
        expect(summerOccurrence.year, 2026);
        expect(summerOccurrence.month, 7);
        expect(summerOccurrence.day, 15);
        expect(summerOccurrence.hour, 4);
        expect(summerOccurrence.minute, 0);
        expect(
          summerOccurrence.millisecondsSinceEpoch,
          DateTime.utc(2026, 7, 15, 8, 0).millisecondsSinceEpoch,
        );

        // 2. Fall-back repeated local hour (Nov 1, 2026 in NY: 05:30 UTC vs 06:30 UTC both = 01:30 local)
        final nov1Early = _buildAlarm(
          id: 'nov1-0530',
          hour: 1,
          minute: 30,
          days: List<bool>.filled(7, false),
          alarmDate: '2026-11-01 ',
          ringOn: true,
        )
          ..isTimezoneEnabled = true
          ..timezoneId = 'UTC'
          ..targetAlarmTime = '05:30'
          ..targetAlarmDate = '2026-11-01';

        final nov1Late = _buildAlarm(
          id: 'nov1-0630',
          hour: 1,
          minute: 30,
          days: List<bool>.filled(7, false),
          alarmDate: '2026-11-01 ',
          ringOn: true,
        )
          ..isTimezoneEnabled = true
          ..timezoneId = 'UTC'
          ..targetAlarmTime = '06:30'
          ..targetAlarmDate = '2026-11-01';

        expect(Utils.hasMatchingAlarmSchedule(nov1Early, nov1Late), isFalse);

        final fixedNov1Before = DateTime(2026, 11, 1, 1, 0);
        final earlyInstant = Utils.getNextOccurrenceDateTime(
          nov1Early,
          now: fixedNov1Before,
          localTimezoneId: 'UTC',
        );
        final lateInstant = Utils.getNextOccurrenceDateTime(
          nov1Late,
          now: fixedNov1Before,
          localTimezoneId: 'UTC',
        );
        expect(
          earlyInstant.millisecondsSinceEpoch,
          DateTime.utc(2026, 11, 1, 5, 30).millisecondsSinceEpoch,
        );
        expect(
          lateInstant.millisecondsSinceEpoch,
          DateTime.utc(2026, 11, 1, 6, 30).millisecondsSinceEpoch,
        );
        expect(lateInstant.difference(earlyInstant), const Duration(hours: 1));
        expect(
          Utils.getMinutesUntilNextOccurrence(
            nov1Early,
            now: fixedNov1Before,
            localTimezoneId: 'America/New_York',
          ),
          30,
        );
        expect(
          Utils.getMinutesUntilNextOccurrence(
            nov1Late,
            now: fixedNov1Before,
            localTimezoneId: 'America/New_York',
          ),
          90,
        );

        final restoredEarly = TimezoneUtils.restoreEditorScheduleFromTarget(
          storedTargetTime: const TimeOfDay(hour: 5, minute: 30),
          storedTargetDate: DateTime(2026, 11, 1),
          storedRingOn: true,
          targetTimezoneId: 'UTC',
          localTimezoneId: 'America/New_York',
          now: DateTime(2026, 11, 1, 1, 0),
        );
        final restoredLate = TimezoneUtils.restoreEditorScheduleFromTarget(
          storedTargetTime: const TimeOfDay(hour: 6, minute: 30),
          storedTargetDate: DateTime(2026, 11, 1),
          storedRingOn: true,
          targetTimezoneId: 'UTC',
          localTimezoneId: 'America/New_York',
          now: DateTime(2026, 11, 1, 1, 0),
        );
        expect(restoredEarly.selectedTime.hour, 5);
        expect(restoredEarly.selectedTime.minute, 30);
        expect(restoredLate.selectedTime.hour, 6);
        expect(restoredLate.selectedTime.minute, 30);

        // 3. Spring-forward gap wall clock preservation is verified in a dedicated TZ=America/New_York process test below.

        // 4. Unified parseIsOffsetBefore handles bool and int consistently
        expect(TimezoneUtils.parseIsOffsetBefore(0), isFalse);
        expect(TimezoneUtils.parseIsOffsetBefore(1), isTrue);
        expect(TimezoneUtils.parseIsOffsetBefore(false), isFalse);

        // 5. New controller keeps isScheduleReady = false until initializeTimezone completes
        Get.reset();
        Get.testMode = true;
        Get.put<GetStorageProvider>(_TestGetStorageProvider());
        Get.put<ThemeController>(_TestThemeController());
        Get.put<HomeController>(_TestHomeController());
        Get.put<SettingsController>(_TestSettingsController());
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
          const MethodChannel('ulticlock'),
          (call) async =>
              call.method == 'getDeviceTimezone' ? 'Asia/Kolkata' : null,
        );
        try {
          final newController = AddOrUpdateAlarmController();
          expect(newController.isScheduleReady.value, isFalse);
          await newController.initializeTimezone();
          expect(newController.isScheduleReady.value, isTrue);
        } finally {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(const MethodChannel('ulticlock'), null);
          Get.reset();
        }
      },
    );

    test(
      'Persistence & trigger guards: buildSharedUpdatePayload resets dismissals on schedule change, post-commit SQLite swallows failure, executeLocalDisableRetry tracks isarCommitted, and isScheduledTriggerValid blocks stale triggers',
      () async {
        // 1. buildSharedUpdatePayload clears dismissedByUsers on schedule edit but preserves on label edit
        final baseAlarm = _buildAlarm(
          id: 'shared-rev-1',
          firestoreId: 'shared-rev-1',
          hour: 8,
          minute: 0,
          days: List<bool>.filled(7, false),
        )
          ..label = 'Original'
          ..isSharedAlarmEnabled = true;
        final liveDoc = {
          ...AlarmModel.toMap(baseAlarm),
          'dismissedByUsers': ['owner-a'],
          'dismissalScheduleRevision': Utils.scheduleRevisionKey(baseAlarm),
        };

        final labelOnlyEdit = AlarmModel.fromMap(AlarmModel.toMap(baseAlarm))
          ..label = 'Renamed';
        final labelPayload = FirestoreDb.buildSharedUpdatePayload(
          liveData: liveDoc,
          alarmRecord: labelOnlyEdit,
        );
        expect(labelPayload['dismissedByUsers'], ['owner-a']);

        final scheduleEdit = AlarmModel.fromMap(AlarmModel.toMap(baseAlarm))
          ..alarmTime = '08:30'
          ..minutesSinceMidnight = 510;
        final schedulePayload = FirestoreDb.buildSharedUpdatePayload(
          liveData: liveDoc,
          alarmRecord: scheduleEdit,
        );
        expect(schedulePayload['dismissedByUsers'], isEmpty);

        // Stale dismissalScheduleRevision in rawData no longer suppresses user
        final mismatchedLiveRaw = {
          ...AlarmModel.toMap(scheduleEdit),
          'dismissedByUsers': ['owner-a'],
          'dismissalScheduleRevision': Utils.scheduleRevisionKey(baseAlarm),
        };
        expect(
          FirestoreDb.isRawDataDismissedByUser(mismatchedLiveRaw, 'owner-a'),
          isFalse,
        );

        // 2. Post-commit SQLite sync absorbs mirror failure cleanly
        final syncSucceeded = await FirestoreDb.runPostCommitSqliteSync(
          () async => throw StateError('sqlite locked'),
        );
        expect(syncSucceeded, isFalse);

        // 3. executeLocalDisableRetry preserves isarCommitted when SQLite fails after Isar commits
        final partialOutcome = await IsarDb.executeLocalDisableRetry(
          repairSqliteOnly: false,
          prepareIsarDisabled: () async => true,
          disableSqlite: () async => throw StateError('sqlite busy'),
        );
        expect(partialOutcome.isarCommitted, isTrue);
        expect(partialOutcome.persisted, isFalse);
        expect(partialOutcome.conflicted, isFalse);

        final repairedOutcome = await IsarDb.executeLocalDisableRetry(
          repairSqliteOnly: partialOutcome.isarCommitted,
          prepareIsarDisabled: () async => true,
          disableSqlite: () async => (sqliteCommitted: true, conflicted: false),
        );
        expect(repairedOutcome.persisted, isTrue);
        expect(repairedOutcome.conflicted, isFalse);

        // 4. isScheduledTriggerValid allows matching weekday/date and blocks wrong-day trigger
        final thursday0800 = _buildAlarm(
          id: 'thu-0800',
          hour: 8,
          minute: 0,
          days: [false, false, false, true, false, false, false],
        );
        final thursdayMs = DateTime(2026, 12, 10, 8, 0).millisecondsSinceEpoch;
        final tuesdayMs = DateTime(2026, 12, 8, 8, 0).millisecondsSinceEpoch;
        expect(
          Utils.isScheduledTriggerValid(
            thursday0800,
            scheduledTriggerAtMs: thursdayMs,
          ),
          isTrue,
        );
        expect(
          Utils.isScheduledTriggerValid(
            thursday0800,
            scheduledTriggerAtMs: tuesdayMs,
          ),
          isFalse,
        );

        // 5. executeSharedMirrorRepair retries SQLite safely and aborts on newer edits
        var generation = 1;
        final failedRepair = await FirestoreDb.executeSharedMirrorRepair(
          expectedGeneration: 1,
          currentGeneration: () => generation,
          isRemoteMatching: () async => true,
          writeSqlite: () async => throw StateError('sqlite locked'),
        );
        expect(failedRepair.persisted, isFalse);
        expect(failedRepair.conflicted, isFalse);

        final succeededRepair = await FirestoreDb.executeSharedMirrorRepair(
          expectedGeneration: 1,
          currentGeneration: () => generation,
          isRemoteMatching: () async => true,
          writeSqlite: () async {},
        );
        expect(succeededRepair.persisted, isTrue);
        expect(succeededRepair.conflicted, isFalse);

        generation = 2;
        final localConflictRepair = await FirestoreDb.executeSharedMirrorRepair(
          expectedGeneration: 1,
          currentGeneration: () => generation,
          isRemoteMatching: () async => true,
          writeSqlite: () async {},
        );
        expect(localConflictRepair.persisted, isFalse);
        expect(localConflictRepair.conflicted, isTrue);

        final remoteConflictRepair = await FirestoreDb.executeSharedMirrorRepair(
          expectedGeneration: 2,
          currentGeneration: () => generation,
          isRemoteMatching: () async => false,
          writeSqlite: () async {},
        );
        expect(remoteConflictRepair.persisted, isFalse);
        expect(remoteConflictRepair.conflicted, isTrue);

        // 6. evaluateNativeIgnoredEvent retains failed lookups and blocks stale dismissals
        final offlineDecision = HomeController.evaluateNativeIgnoredEvent(
          target: null,
          scheduledTriggerAtMs: thursdayMs,
        );
        expect(offlineDecision.shouldDismiss, isFalse);
        expect(offlineDecision.shouldAcknowledge, isFalse);

        final staleEventDecision = HomeController.evaluateNativeIgnoredEvent(
          target: thursday0800,
          scheduledTriggerAtMs: tuesdayMs,
        );
        expect(staleEventDecision.shouldDismiss, isFalse);
        expect(staleEventDecision.shouldAcknowledge, isTrue);

        final matchingEventDecision = HomeController.evaluateNativeIgnoredEvent(
          target: thursday0800,
          scheduledTriggerAtMs: thursdayMs,
        );
        expect(matchingEventDecision.shouldDismiss, isTrue);

        final unstampedDecision = HomeController.evaluateNativeIgnoredEvent(
          target: thursday0800,
          scheduledTriggerAtMs: null,
        );
        expect(unstampedDecision.shouldDismiss, isFalse);
        expect(unstampedDecision.shouldAcknowledge, isTrue);
      },
    );

    test(
      'Final review guards: malformed targetAlarmTime rejection, membership/member-offset dismissal preservation, SQLite diagnostic filter, offset repeat mask, repeated target hour offset, equal elapsed ranking, and late tolerance',
      () {
        // 1. Malformed targetAlarmTime is rejected rather than crashing restoration
        final malformed = AlarmModel.fromMap({
          'alarmID': 'malformed-target',
          'alarmTime': '08:00',
          'minutesSinceMidnight': 480,
          'days': List<bool>.filled(7, false),
          'isTimezoneEnabled': true,
          'timezoneId': 'UTC',
          'targetAlarmTime': 'unknown',
        });
        expect(malformed.targetAlarmTime, isNull);
        expect(malformed.mainTargetAlarmTime, isNull);

        // 2. Adding a shared participant or updating with member offset preserves dismissals
        final sharedBase = _buildAlarm(
          id: 'shared-dismiss-keep',
          firestoreId: 'shared-dismiss-keep',
          hour: 8,
          minute: 0,
          days: List<bool>.filled(7, false),
        )..isSharedAlarmEnabled = true;
        final initialRevision = Utils.scheduleRevisionKey(
          sharedBase,
          includeMemberOffsets: false,
        );
        final afterInviteDoc = {
          ...AlarmModel.toMap(sharedBase),
          'sharedUserIds': ['member-b', 'member-c'],
          'offsetDetails': {
            'member-b': {
              'offsetDuration': 30,
              'isOffsetBefore': false,
              'offsettedTime': '08:30',
            },
            'member-c': {
              'offsetDuration': 0,
              'isOffsetBefore': true,
              'offsettedTime': '08:00',
            },
          },
          'dismissedByUsers': ['member-b'],
          'dismissalScheduleRevision': initialRevision,
        };
        expect(
          FirestoreDb.isRawDataDismissedByUser(afterInviteDoc, 'member-b'),
          isTrue,
        );

        final memberToggled = AlarmModel.fromMap(AlarmModel.toMap(sharedBase))
          ..alarmTime = '08:30'
          ..minutesSinceMidnight = 510
          ..mainAlarmTime = '08:00'
          ..memberOffsetMinutes = 30
          ..memberOffsetBefore = false
          ..isEnabled = false;
        final togglePayload = FirestoreDb.buildSharedUpdatePayload(
          liveData: afterInviteDoc,
          alarmRecord: memberToggled,
        );
        expect(togglePayload['alarmTime'], '08:00');
        expect(togglePayload['minutesSinceMidnight'], 480);
        expect(togglePayload['dismissedByUsers'], ['member-b']);

        // 3. hasMissingOptionalAlarmColumnError ignores non-column constraint errors
        expect(
          IsarDb.hasMissingOptionalAlarmColumnError(
            StateError('DatabaseException(UNIQUE constraint failed: alarms.alarmID, INSERT ... maxSnoozeCount)'),
          ),
          isFalse,
        );
        expect(
          IsarDb.hasMissingOptionalAlarmColumnError(
            StateError('DatabaseException(no such column: maxSnoozeCount)'),
          ),
          isTrue,
        );

        // 4. restoreEditorScheduleFromTarget preserves pending override for after-offset and rejects missing date
        final pendingAfterOffset = TimezoneUtils.restoreEditorScheduleFromTarget(
          storedTargetTime: const TimeOfDay(hour: 8, minute: 0),
          storedTargetDate: DateTime(2026, 12, 7),
          storedRingOn: true,
          targetTimezoneId: 'UTC',
          localTimezoneId: 'UTC',
          offsetDuration: 60,
          isOffsetBefore: false,
          now: DateTime(2026, 12, 7, 8, 15),
        );
        expect(pendingAfterOffset.isFutureDate, isTrue);

        final missingTargetDate = TimezoneUtils.restoreEditorScheduleFromTarget(
          storedTargetTime: const TimeOfDay(hour: 23, minute: 30),
          storedTargetDate: null,
          storedRingOn: true,
          targetTimezoneId: 'Asia/Kolkata',
          localTimezoneId: 'America/Los_Angeles',
          now: DateTime(2026, 12, 6, 23, 0),
        );
        expect(missingTargetDate.isFutureDate, isFalse);

        // 5. Repeat-day mask applies BEFORE member offset (Friday 00:15 UTC - 30m -> Thursday 23:45 UTC)
        final friday0015Member = _buildAlarm(
          id: 'fri-0015-offset',
          hour: 23,
          minute: 45,
          days: [false, false, false, false, true, false, false], // Fri only
        )
          ..isSharedAlarmEnabled = true
          ..isTimezoneEnabled = true
          ..timezoneId = 'UTC'
          ..targetAlarmTime = '23:45'
          ..mainTargetAlarmTime = '00:15'
          ..memberOffsetMinutes = 30
          ..memberOffsetBefore = true;
        final thu2300Utc = DateTime(2026, 12, 10, 23, 0); // Thursday
        final nextMemberOcc = Utils.getNextOccurrenceDateTime(
          friday0015Member,
          now: thu2300Utc,
          localTimezoneId: 'UTC',
        );
        expect(
          nextMemberOcc.millisecondsSinceEpoch,
          DateTime.utc(2026, 12, 10, 23, 45).millisecondsSinceEpoch,
        );
        expect(nextMemberOcc.hour, 23);
        expect(nextMemberOcc.minute, 45);

        // 6. Target-zone offset landing in repeated NY hour preserves distinct instants (01:45 EDT vs 01:45 EST)
        final earlyShifted = TimezoneUtils.shiftTargetWallClock(
          targetAlarmTime: '00:15',
          targetAlarmDate: '2026-11-01',
          timezoneId: 'America/New_York',
          offsetDuration: 90,
          isOffsetBefore: false,
        );
        final lateShifted = TimezoneUtils.shiftTargetWallClock(
          targetAlarmTime: '02:15',
          targetAlarmDate: '2026-11-01',
          timezoneId: 'America/New_York',
          offsetDuration: 30,
          isOffsetBefore: true,
        );
        expect(earlyShifted.targetAlarmTime, '01:45');
        expect(lateShifted.targetAlarmTime, '01:45');
        expect(earlyShifted.targetAlarmDate, '2026-11-01');
        expect(lateShifted.targetAlarmDate, '2026-11-01');
        expect(
          earlyShifted.shiftedInstant,
          DateTime.utc(2026, 11, 1, 5, 45),
        );
        expect(
          lateShifted.shiftedInstant,
          DateTime.utc(2026, 11, 1, 6, 45),
        );

        final nyFallBackOffset = _buildAlarm(
          id: 'ny-fallback-offset',
          hour: 1,
          minute: 45,
          days: List<bool>.filled(7, false),
          alarmDate: '2026-11-01 ',
          ringOn: true,
        )
          ..isSharedAlarmEnabled = true
          ..isTimezoneEnabled = true
          ..timezoneId = 'America/New_York'
          ..targetAlarmTime = earlyShifted.targetAlarmTime
          ..targetAlarmDate = earlyShifted.targetAlarmDate
          ..mainTargetAlarmTime = '00:15'
          ..mainTargetAlarmDate = '2026-11-01'
          ..memberOffsetMinutes = 90
          ..memberOffsetBefore = false
          ..targetShiftedInstant = earlyShifted.shiftedInstant;
        expect(
          Utils.getMinutesUntilNextOccurrence(
            nyFallBackOffset,
            now: DateTime(2026, 11, 1, 5, 15),
            localTimezoneId: 'UTC',
          ),
          30,
        );

        final nySecondFallBackOffset = _buildAlarm(
          id: 'ny-second-fallback-offset',
          hour: 1,
          minute: 45,
          days: List<bool>.filled(7, false),
          alarmDate: '2026-11-01 ',
          ringOn: true,
        )
          ..isSharedAlarmEnabled = true
          ..isTimezoneEnabled = true
          ..timezoneId = 'America/New_York'
          ..targetAlarmTime = lateShifted.targetAlarmTime
          ..targetAlarmDate = lateShifted.targetAlarmDate
          ..targetShiftedInstant = lateShifted.shiftedInstant;
        expect(
          Utils.getMinutesUntilNextOccurrence(
            nySecondFallBackOffset,
            now: DateTime(2026, 11, 1, 5, 15),
            localTimezoneId: 'UTC',
          ),
          90,
        );

        final nyRepeatingMember = _buildAlarm(
          id: 'ny-repeating-fallback',
          hour: 1,
          minute: 45,
          days: List<bool>.filled(7, true),
        )
          ..isSharedAlarmEnabled = true
          ..isTimezoneEnabled = true
          ..timezoneId = 'America/New_York'
          ..targetAlarmTime = '01:45'
          ..mainTargetAlarmTime = '02:15'
          ..memberOffsetMinutes = 30
          ..memberOffsetBefore = true;
        expect(
          Utils.getMinutesUntilNextOccurrence(
            nyRepeatingMember,
            now: DateTime(2026, 11, 1, 5, 15),
            localTimezoneId: 'UTC',
          ),
          90,
        );

        // 7. Local and target-zone alarms rank by identical elapsed minutes across spring-forward gap
        final local0305Ny = _buildAlarm(
          id: 'local-0305-ny',
          hour: 3,
          minute: 5,
          days: List<bool>.filled(7, false),
          alarmDate: '2027-03-14 ',
          ringOn: true,
        );
        final target0715Utc = _buildAlarm(
          id: 'target-0715-utc',
          hour: 3,
          minute: 15,
          days: List<bool>.filled(7, false),
          alarmDate: '2027-03-14 ',
          ringOn: true,
        )
          ..isTimezoneEnabled = true
          ..timezoneId = 'UTC'
          ..targetAlarmTime = '07:15'
          ..targetAlarmDate = '2027-03-14';
        final nySpringNow = DateTime(2027, 3, 14, 1, 55);
        expect(
          Utils.getMinutesUntilNextOccurrence(
            local0305Ny,
            now: nySpringNow,
            localTimezoneId: 'America/New_York',
          ),
          10,
        );
        expect(
          Utils.getMinutesUntilNextOccurrence(
            target0715Utc,
            now: nySpringNow,
            localTimezoneId: 'America/New_York',
          ),
          20,
        );

        // 8. Late trigger within tolerance (3 min late) passes isScheduledTriggerValid
        final thursday0800Check = _buildAlarm(
          id: 'thu-0800-late',
          hour: 8,
          minute: 0,
          days: [false, false, false, true, false, false, false],
        );
        final lateTriggerMs =
            DateTime(2026, 12, 10, 8, 3).millisecondsSinceEpoch;
        expect(
          Utils.isScheduledTriggerValid(
            thursday0800Check,
            scheduledTriggerAtMs: lateTriggerMs,
          ),
          isTrue,
        );
      },
    );

    test(
      'DST-gap restoration preserves picker time under host America/New_York TZ',
      () {
        // Windows Dart SDK ignores TZ env vars and reads OS Win32 timezone settings;
        // enforce the host TZ subprocess check on POSIX hosts and in dedicated Ubuntu CI.
        if (!Platform.isWindows &&
            Platform.environment['TZ'] != 'America/New_York') {
          var dir = File(Platform.resolvedExecutable).parent;
          var flutterExe = 'flutter';
          for (var i = 0; i < 8; i++) {
            final candidate = File(
              '${dir.path}${Platform.pathSeparator}bin${Platform.pathSeparator}flutter',
            );
            if (candidate.existsSync()) {
              flutterExe = candidate.path;
              break;
            }
            dir = dir.parent;
          }
          final result = Process.runSync(
            flutterExe,
            [
              'test',
              '--plain-name',
              'DST-gap restoration preserves picker time under host America/New_York TZ',
              'test/alarm_scheduling_test.dart',
            ],
            environment: {'TZ': 'America/New_York'},
          );
          expect(
            result.exitCode,
            0,
            reason: 'Subprocess failed:\n${result.stdout}\n${result.stderr}',
          );
          return;
        }

        if (!Platform.isWindows) {
          // Proof that POSIX host plain DateTime cannot represent 02:30 during NY spring-forward gap.
          final plainGap = DateTime(2027, 3, 14, 2, 30);
          expect(plainGap.hour, isNot(2));
        }

        final springTarget = TimezoneUtils.convertLocalDateTimeToTarget(
          localDate: DateTime(2027, 3, 14),
          localTime: const TimeOfDay(hour: 2, minute: 30),
          localTimezoneId: 'America/New_York',
          targetTimezoneId: 'UTC',
        );
        expect(springTarget.year, 2027);
        expect(springTarget.month, 3);
        expect(springTarget.day, 14);
        expect(springTarget.hour, 7);
        expect(springTarget.minute, 30);

        final restoredGapTarget = TimezoneUtils.restoreEditorScheduleFromTarget(
          storedTargetTime: const TimeOfDay(hour: 2, minute: 30),
          storedTargetDate: DateTime(2027, 3, 14),
          storedRingOn: true,
          targetTimezoneId: 'UTC',
          localTimezoneId: 'America/New_York',
          now: DateTime(2027, 3, 13, 12, 0),
        );
        expect(restoredGapTarget.selectedDate, DateTime(2027, 3, 14));
        expect(restoredGapTarget.selectedTime.hour, 2);
        expect(restoredGapTarget.selectedTime.minute, 30);

        final restoredGapLocal = TimezoneUtils.restoreEditorScheduleFromLocal(
          storedAlarmDate: DateTime(2027, 3, 13),
          storedAlarmTime: const TimeOfDay(hour: 21, minute: 30),
          storedMainAlarmTime: const TimeOfDay(hour: 21, minute: 30),
          isSharedAlarmEnabled: false,
          offsetDuration: 0,
          isOffsetBefore: true,
          storedRingOn: true,
          isTimezoneEnabled: true,
          targetTimezoneId: 'UTC',
          localTimezoneId: 'America/New_York',
          now: DateTime(2027, 3, 13, 12, 0),
        );
        expect(restoredGapLocal.selectedDate, DateTime(2027, 3, 14));
        expect(restoredGapLocal.selectedTime.hour, 2);
        expect(restoredGapLocal.selectedTime.minute, 30);
      },
    );

    test(
      'CodeRabbit follow-up regressions: member Firestore repair matching, repeating native args, SQLite replay guard, ambiguous fall-back truncation, spring-forward +1440m lookback, past dated before-offset, and dated local effective date',
      () async {
        // 1. Canonical Firestore mirror comparison matches member offset-adjusted record
        final memberToggled = _buildAlarm(
          id: 'member-toggle-1',
          firestoreId: 'shared-member-1',
          hour: 8,
          minute: 30,
          days: [true, false, false, false, false, false, false],
        )
          ..isEnabled = false
          ..isSharedAlarmEnabled = true
          ..mainAlarmTime = '08:00'
          ..memberOffsetMinutes = 30
          ..memberOffsetBefore = false
          ..offsetDetails = [
            {
              'userId': 'member-u1',
              'offsetDuration': 30,
              'isOffsetBefore': false,
              'offsettedTime': '08:30',
            }
          ];
        final committedRemoteDoc = FirestoreDb.buildSharedUpdatePayload(
          liveData: null,
          alarmRecord: memberToggled,
        );
        expect(
          FirestoreDb.matchesRemoteSharedAlarmDocument(
            committedRemoteDoc,
            memberToggled,
          ),
          isTrue,
        );

        // 2. Repeating shared alarm native/cache args preserve main time + member offset
        final repeatingCrossMidnight = _buildAlarm(
          id: 'rep-cross-midnight',
          firestoreId: 'rep-cross-midnight',
          hour: 1,
          minute: 30,
          days: [true, false, false, false, false, false, false], // Mon
        )
          ..isSharedAlarmEnabled = true
          ..isTimezoneEnabled = true
          ..timezoneId = 'UTC'
          ..mainAlarmTime = '23:30'
          ..mainTargetAlarmTime = '23:30'
          ..targetAlarmTime = '01:30'
          ..memberOffsetMinutes = 120
          ..memberOffsetBefore = false;
        final cacheArgs = HomeController.buildSharedCacheArguments(
          repeatingCrossMidnight,
          3600000,
          scheduledTriggerAtMs: 1700000000000,
        );
        expect(cacheArgs['targetAlarmTime'], '23:30');
        expect(cacheArgs['mainAlarmTime'], '23:30');
        expect(cacheArgs['memberOffsetMinutes'], 120);
        expect(cacheArgs['memberOffsetBefore'], isFalse);
        expect(cacheArgs['scheduledTriggerAtMs'], 1700000000000);

        // 3. Replayed ignore event does NOT acknowledge while SQLite repair fails after Isar disabled
        final halfDisabledLocal = _buildAlarm(
          id: 'half-disabled-1',
          hour: 8,
          minute: 0,
          days: List<bool>.filled(7, false),
          alarmDate: '2026-12-07 ',
          ringOn: true,
        )..isEnabled = false;
        final triggerMs = DateTime(2026, 12, 7, 8, 0).millisecondsSinceEpoch;
        var scheduledRetry = false;
        final ackWhenRepairFails =
            await HomeController.reconcilePendingLocalDisableReplay(
          alarmId: 'half-disabled-1',
          scheduledTriggerAtMs: triggerMs,
          hasEnabledSqliteRow: (_) async => true,
          findLocalAlarm: (_) async => halfDisabledLocal,
          retryRepairSqlite: (_) async =>
              (isarCommitted: true, persisted: false, conflicted: false),
          scheduleSqliteRetry: (_) {
            scheduledRetry = true;
          },
        );
        expect(ackWhenRepairFails, isFalse);
        expect(scheduledRetry, isTrue);

        final ackAfterRepairSucceeds =
            await HomeController.reconcilePendingLocalDisableReplay(
          alarmId: 'half-disabled-1',
          scheduledTriggerAtMs: triggerMs,
          hasEnabledSqliteRow: (_) async => true,
          findLocalAlarm: (_) async => halfDisabledLocal,
          retryRepairSqlite: (_) async =>
              (isarCommitted: true, persisted: true, conflicted: false),
          scheduleSqliteRetry: (_) {},
        );
        expect(ackAfterRepairSucceeds, isTrue);

        // 4. Epoch-preserving minute handling on Nov 1, 2026 fall-back (05:30 UTC vs 06:30 UTC)
        final first0130Ny = tz.TZDateTime.fromMillisecondsSinceEpoch(
          tz.getLocation('America/New_York'),
          DateTime.utc(2026, 11, 1, 5, 30, 45).millisecondsSinceEpoch,
        );
        final second0130Ny = tz.TZDateTime.fromMillisecondsSinceEpoch(
          tz.getLocation('America/New_York'),
          DateTime.utc(2026, 11, 1, 6, 30, 45).millisecondsSinceEpoch,
        );
        final restoredFirst = TimezoneUtils.restoreEditorScheduleFromTarget(
          storedTargetTime: const TimeOfDay(hour: 4, minute: 15),
          storedTargetDate: DateTime(2026, 11, 1),
          storedRingOn: true,
          targetTimezoneId: 'UTC',
          localTimezoneId: 'America/New_York',
          offsetDuration: 90,
          isOffsetBefore: false,
          now: first0130Ny,
        );
        final restoredSecond = TimezoneUtils.restoreEditorScheduleFromTarget(
          storedTargetTime: const TimeOfDay(hour: 4, minute: 15),
          storedTargetDate: DateTime(2026, 11, 1),
          storedRingOn: true,
          targetTimezoneId: 'UTC',
          localTimezoneId: 'America/New_York',
          offsetDuration: 90,
          isOffsetBefore: false,
          now: second0130Ny,
        );
        expect(restoredFirst.isFutureDate, isTrue);
        expect(restoredSecond.isFutureDate, isFalse);

        final fallBackTargetMember = _buildAlarm(
          id: 'fallback-target-distinguish',
          hour: 1,
          minute: 45,
          days: List<bool>.filled(7, true),
        )
          ..isSharedAlarmEnabled = true
          ..isTimezoneEnabled = true
          ..timezoneId = 'UTC'
          ..mainTargetAlarmTime = '04:15'
          ..mainTargetAlarmDate = '2026-11-01'
          ..targetAlarmTime = '05:45'
          ..targetAlarmDate = '2026-11-01'
          ..ringOn = true
          ..memberOffsetMinutes = 90
          ..memberOffsetBefore = false;
        expect(
          Utils.getMinutesUntilNextOccurrence(
            fallBackTargetMember,
            now: first0130Ny,
            localTimezoneId: 'America/New_York',
          ),
          15,
        );

        // 5. Future-dated repeat with past shifted member time advances instead of returning past trigger
        final pastShiftedRepeat = _buildAlarm(
          id: 'past-shifted-dated-repeat',
          hour: 23,
          minute: 45,
          days: [false, false, false, false, true, false, false], // Fri
          ringOn: true,
        )
          ..isSharedAlarmEnabled = true
          ..isTimezoneEnabled = true
          ..timezoneId = 'UTC'
          ..mainTargetAlarmTime = '00:15'
          ..mainTargetAlarmDate = '2026-12-11' // Fri
          ..targetAlarmTime = '23:45'
          ..targetAlarmDate = '2026-12-10'
          ..memberOffsetMinutes = 30
          ..memberOffsetBefore = true;
        final thu2355Utc = DateTime.utc(2026, 12, 10, 23, 55);
        final nextAfterPastDated = Utils.getNextOccurrenceDateTime(
          pastShiftedRepeat,
          now: thu2355Utc,
          localTimezoneId: 'UTC',
        );
        expect(
          nextAfterPastDated.millisecondsSinceEpoch,
          DateTime.utc(2026, 12, 17, 23, 45).millisecondsSinceEpoch,
        );

        // 6. Saturday 23:30 + 1440m across 23h spring-forward Sunday lands on Monday 00:30
        final spring1440Member = _buildAlarm(
          id: 'spring-1440-after',
          hour: 0,
          minute: 30,
          days: [false, false, false, false, false, true, false], // Sat
        )
          ..isSharedAlarmEnabled = true
          ..isTimezoneEnabled = true
          ..timezoneId = 'America/New_York'
          ..mainTargetAlarmTime = '23:30'
          ..targetAlarmTime = '00:30'
          ..memberOffsetMinutes = 1440
          ..memberOffsetBefore = false;
        final mon0015Ny = DateTime.utc(2027, 3, 15, 4, 15); // Mon 00:15 EDT
        final mon0030Ny = Utils.getNextOccurrenceDateTime(
          spring1440Member,
          now: mon0015Ny,
          localTimezoneId: 'America/New_York',
        );
        expect(
          mon0030Ny.millisecondsSinceEpoch,
          DateTime.utc(2027, 3, 15, 4, 30).millisecondsSinceEpoch,
        );

        // 7. Dated local shared alarm uses stored effective alarmDate + member time (not base+offset twice)
        final datedLocalMember = _buildAlarm(
          id: 'dated-local-member',
          hour: 0,
          minute: 15,
          days: List<bool>.filled(7, false),
          alarmDate: '2026-06-09 ',
          ringOn: true,
        )
          ..isSharedAlarmEnabled = true
          ..mainAlarmTime = '23:45'
          ..memberOffsetMinutes = 30
          ..memberOffsetBefore = false;
        final nextLocalMember = Utils.getNextOccurrenceDateTime(
          datedLocalMember,
          now: DateTime(2026, 6, 8, 23, 50),
          localTimezoneId: 'UTC',
        );
        expect(nextLocalMember.year, 2026);
        expect(nextLocalMember.month, 6);
        expect(nextLocalMember.day, 9);
        expect(nextLocalMember.hour, 0);
        expect(nextLocalMember.minute, 15);
        expect(
          Utils.isScheduledTriggerValid(
            datedLocalMember,
            scheduledTriggerAtMs:
                DateTime(2026, 6, 9, 0, 15).millisecondsSinceEpoch,
          ),
          isTrue,
        );

        // 8. getNextOccurrenceDateTime preserves distinct epoch instants under localTimezoneId
        final first0130Alarm = _buildAlarm(
          id: 'ny-first-0130',
          hour: 1,
          minute: 30,
          days: List<bool>.filled(7, false),
          alarmDate: '2026-11-01 ',
          ringOn: true,
        )
          ..isTimezoneEnabled = true
          ..timezoneId = 'UTC'
          ..targetAlarmTime = '05:30'
          ..targetAlarmDate = '2026-11-01';
        final second0130Alarm = _buildAlarm(
          id: 'ny-second-0130',
          hour: 1,
          minute: 30,
          days: List<bool>.filled(7, false),
          alarmDate: '2026-11-01 ',
          ringOn: true,
        )
          ..isTimezoneEnabled = true
          ..timezoneId = 'UTC'
          ..targetAlarmTime = '06:30'
          ..targetAlarmDate = '2026-11-01';
        final nyMidnight = DateTime.utc(2026, 11, 1, 4, 0);
        final resolvedFirst = Utils.getNextOccurrenceDateTime(
          first0130Alarm,
          now: nyMidnight,
          localTimezoneId: 'America/New_York',
        );
        final resolvedSecond = Utils.getNextOccurrenceDateTime(
          second0130Alarm,
          now: nyMidnight,
          localTimezoneId: 'America/New_York',
        );
        expect(resolvedFirst.hour, 1);
        expect(resolvedSecond.hour, 1);
        expect(
          resolvedSecond.millisecondsSinceEpoch -
              resolvedFirst.millisecondsSinceEpoch,
          const Duration(hours: 1).inMilliseconds,
        );

        // 9. timeUntilNextOccurrence preserves epoch on BOTH Nov 1 NY fall-back instants
        expect(
          Utils.timeUntilNextOccurrence(
            fallBackTargetMember,
            now: first0130Ny,
            localTimezoneId: 'America/New_York',
          ),
          '15 minutes',
        );
        expect(
          Utils.timeUntilNextOccurrence(
            fallBackTargetMember,
            now: second0130Ny,
            localTimezoneId: 'America/New_York',
          ),
          '23 hours 15 minutes',
        );

        // 10. Mirror repair rejects re-enabling a shared alarm dismissed by current recipient
        final dismissedRemoteDoc = {
          ...committedRemoteDoc,
          'isEnabled': true,
          'dismissedByUsers': ['member-u1'],
          'dismissalScheduleRevision': Utils.scheduleRevisionKey(
            memberToggled,
            includeMemberOffsets: false,
          ),
        };
        final mirrorEnableAttempt = AlarmModel.fromMap(
          AlarmModel.toMap(memberToggled),
        )
          ..firestoreId = 'shared-member-1'
          ..isEnabled = true
          ..mainAlarmTime = '08:00'
          ..memberOffsetMinutes = 30
          ..memberOffsetBefore = false
          ..offsetDetails = memberToggled.offsetDetails;
        expect(
          FirestoreDb.matchesRemoteSharedAlarmDocument(
            dismissedRemoteDoc,
            mirrorEnableAttempt,
            currentUserId: 'member-u1',
          ),
          isFalse,
        );
        expect(
          FirestoreDb.matchesRemoteSharedAlarmDocument(
            dismissedRemoteDoc,
            mirrorEnableAttempt,
            currentUserId: 'other-user-2',
          ),
          isTrue,
        );

        // 11. Replayed shared ignore repairs SQLite before acknowledging
        final sharedDismissedRemote = _buildAlarm(
          id: 'shared-replay-id',
          firestoreId: 'shared-replay-doc',
          hour: 8,
          minute: 0,
          days: List<bool>.filled(7, false),
          alarmDate: '2026-12-07 ',
          ringOn: true,
        )
          ..isEnabled = true
          ..isSharedAlarmEnabled = true;
        final sharedTriggerMs = DateTime(2026, 12, 7, 8, 0).millisecondsSinceEpoch;
        var scheduledSharedSqliteRetry = false;
        final ackSharedBeforeRepair =
            await HomeController.reconcilePendingSharedDisableReplay(
          alarmId: 'shared-replay-doc',
          scheduledTriggerAtMs: sharedTriggerMs,
          hasEnabledSqliteRow: (_) async => true,
          findRemoteSharedAlarm: (_) async =>
              (alarm: sharedDismissedRemote, isDismissedForUser: true),
          retryRepairSqlite: (_) async => (
            firestoreCommitted: true,
            sqliteCommitted: false,
            persisted: false,
            conflicted: false,
          ),
          scheduleSqliteRetry: (_) {
            scheduledSharedSqliteRetry = true;
          },
        );
        expect(ackSharedBeforeRepair, isFalse);
        expect(scheduledSharedSqliteRetry, isTrue);

        var clearedSharedCacheAfterRepair = false;
        final ackSharedAfterRepair =
            await HomeController.reconcilePendingSharedDisableReplay(
          alarmId: 'shared-replay-doc',
          scheduledTriggerAtMs: sharedTriggerMs,
          hasEnabledSqliteRow: (_) async => true,
          findRemoteSharedAlarm: (_) async =>
              (alarm: sharedDismissedRemote, isDismissedForUser: true),
          retryRepairSqlite: (_) async => (
            firestoreCommitted: true,
            sqliteCommitted: true,
            persisted: true,
            conflicted: false,
          ),
          scheduleSqliteRetry: (_) {},
          onRepaired: (_) async {
            clearedSharedCacheAfterRepair = true;
          },
        );
        expect(ackSharedAfterRepair, isTrue);
        expect(clearedSharedCacheAfterRepair, isTrue);

        // 12. AlarmModel.fromDocumentSnapshot derives member's shifted alarmDate + alarmTime together
        final ownerDocSnapshot = _FakeDocumentSnapshot('shared-june8-doc', {
          'alarmID': 'shared-june8-local',
          'ownerId': 'owner-1',
          'ownerName': 'Owner',
          'lastEditedUserId': 'owner-1',
          'mutexLock': true,
          'isEnabled': true,
          'isSharedAlarmEnabled': true,
          'sharedUserIds': ['member-june8'],
          'days': List<bool>.filled(7, false),
          'alarmTime': '23:45',
          'mainAlarmTime': '23:45',
          'minutesSinceMidnight': 23 * 60 + 45,
          'alarmDate': '2027-06-08 ',
          'ringOn': true,
          'isTimezoneEnabled': false,
          'timezoneId': '',
          'offsetDetails': {
            'member-june8': {
              'offsetDuration': 30,
              'isOffsetBefore': false,
              'offsettedTime': '00:15',
            },
          },
        });
        final memberJune8Model = AlarmModel.fromDocumentSnapshot(
          documentSnapshot: ownerDocSnapshot,
          user: UserModel(
            id: 'member-june8',
            fullName: 'Member',
            firstName: 'Member',
            lastName: '',
            email: 'm@example.com',
          ),
        );
        expect(memberJune8Model.alarmTime, '00:15');
        expect(memberJune8Model.alarmDate.trim(), '2027-06-09');
        expect(memberJune8Model.mainAlarmDate?.trim(), '2027-06-08');
        expect(AlarmModel.toMap(memberJune8Model)['alarmDate'].toString().trim(), '2027-06-08');

        final nextFromJune7 = Utils.getNextOccurrenceDateTime(
          memberJune8Model,
          now: DateTime(2027, 6, 7, 12, 0),
        );
        expect(nextFromJune7, DateTime(2027, 6, 9, 0, 15));

        final actualJune8MidnightAlarm = _buildAlarm(
          id: 'actual-june8-0000',
          hour: 0,
          minute: 0,
          days: List<bool>.filled(7, false),
          alarmDate: '2027-06-08 ',
          ringOn: true,
        );
        final actualJune9MorningAlarm = _buildAlarm(
          id: 'actual-june9-0900',
          hour: 9,
          minute: 0,
          days: List<bool>.filled(7, false),
          alarmDate: '2027-06-09 ',
          ringOn: true,
        );
        final selectedEarlyMorning = Utils.selectLatestAlarm(
          [memberJune8Model, actualJune8MidnightAlarm],
          _buildAlarm(
            id: 'fallback-empty',
            hour: 0,
            minute: 0,
            days: List<bool>.filled(7, false),
          )..isEnabled = false,
          wantNextAlarm: false,
          now: DateTime(2027, 6, 8, 0, 20),
        );
        expect(selectedEarlyMorning.alarmID, 'actual-june8-0000');

        final selectedRealMorning = Utils.selectLatestAlarm(
          [memberJune8Model, actualJune9MorningAlarm],
          _buildAlarm(
            id: 'fallback-empty-2',
            hour: 0,
            minute: 0,
            days: List<bool>.filled(7, false),
          )..isEnabled = false,
          wantNextAlarm: false,
          now: DateTime(2027, 6, 9, 0, 20),
        );
        expect(selectedRealMorning.alarmID, 'shared-june8-local');

        // 13. Non-member local fallback converts UTC/epoch `now` into localTimezoneId across midnight
        final kolkataDaily = _buildAlarm(
          id: 'kolkata-daily-0600',
          hour: 6,
          minute: 0,
          days: List<bool>.filled(7, true),
        );
        // 02:00 UTC = 07:30 IST (already past 06:00 IST on Dec 7 -> next Dec 8 06:00 IST = +1350m)
        final kolkataMins = Utils.getMinutesUntilNextOccurrence(
          kolkataDaily,
          now: DateTime.utc(2026, 12, 7, 2, 0),
          localTimezoneId: 'Asia/Kolkata',
        );
        expect(kolkataMins, 1350);

        // 14. Rolled-over repeat-free alarm (ringOn: false) is found by selectLatestAlarm lookback
        final rolledOverOneTime = _buildAlarm(
          id: 'rolled-one-time',
          hour: 8,
          minute: 0,
          days: List<bool>.filled(7, false),
          alarmDate: '2026-12-07 ',
          ringOn: false,
        );
        final laterMorning = _buildAlarm(
          id: 'later-0900',
          hour: 9,
          minute: 0,
          days: List<bool>.filled(7, false),
        );
        final matchedRolledOver = Utils.selectLatestAlarm(
          [rolledOverOneTime, laterMorning],
          _buildAlarm(
            id: 'fallback',
            hour: 0,
            minute: 0,
            days: List<bool>.filled(7, false),
          ),
          wantNextAlarm: false,
          now: DateTime(2026, 12, 8, 8, 5),
        );
        expect(matchedRolledOver.alarmID, 'rolled-one-time');

        // 15. Native FCM reschedule alignment forces re-arm when nativeResyncPending is true
        final thu1000 = DateTime(2026, 12, 10, 10, 0);
        expect(
          HomeController.shouldSkipSharedSchedule(
            trackedId: 'shared-thu-1',
            trackedTime: const TimeOfDay(hour: 10, minute: 0),
            trackedOccurrence: thu1000,
            trackedIsShared: true,
            targetId: 'shared-thu-1',
            targetTime: const TimeOfDay(hour: 10, minute: 0),
            nextOccurrence: thu1000,
            nativeResyncPending: false,
          ),
          isTrue,
        );
        expect(
          HomeController.shouldSkipSharedSchedule(
            trackedId: 'shared-thu-1',
            trackedTime: const TimeOfDay(hour: 10, minute: 0),
            trackedOccurrence: thu1000,
            trackedIsShared: true,
            targetId: 'shared-thu-1',
            targetTime: const TimeOfDay(hour: 10, minute: 0),
            nextOccurrence: thu1000,
            nativeResyncPending: true,
          ),
          isFalse,
        );
      },
    );
  });

  group('Spring-forward multi-day member offset lookback', () {
    test(
      'selectLatestAlarm finds dayOffset -2 occurrence across NY spring-forward without altering wantNextAlarm true',
      () {
        final memberUser = UserModel(
          id: 'member-dst',
          fullName: 'Member DST',
          firstName: 'Member',
          lastName: 'DST',
          email: 'member@example.com',
        );

        // Base Saturday 23:15 EST in America/New_York + 1440m AFTER crosses
        // 2026-03-08 02:00 spring-forward and rings Monday 2026-03-09 00:15 EDT.
        final satPlus1440 = AlarmModel.fromDocumentSnapshot(
          documentSnapshot: _FakeDocumentSnapshot('doc-ny-sat-plus-1440', {
            'alarmID': 'ny-sat-plus-1440',
            'ownerId': 'owner-1',
            'ownerName': 'Owner',
            'alarmTime': '23:15',
            'mainAlarmTime': '23:15',
            'days': [false, false, false, false, false, true, false], // Saturday
            'isEnabled': true,
            'isSharedAlarmEnabled': true,
            'isTimezoneEnabled': true,
            'timezoneId': 'America/New_York',
            'targetAlarmTime': '23:15',
            'alarmDate': '',
            'ringOn': false,
            'offsetDetails': {
              'member-dst': {
                'offsetDuration': 1440,
                'isOffsetBefore': false,
                'offsettedTime': '00:15',
              },
            },
          }),
          user: memberUser,
        );

        // Decoy fires on Monday at 01:00 EDT (30m AFTER mon0030Edt), so if
        // recent-occurrence lookback misses satPlus1440, upcoming order (30m vs
        // 7d) picks this decoy instead of ny-sat-plus-1440.
        final mon0100Decoy = AlarmModel.fromMap({
          'alarmID': 'ny-mon-decoy',
          'alarmTime': '01:00',
          'mainAlarmTime': '01:00',
          'minutesSinceMidnight': 60,
          'days': [true, false, false, false, false, false, false], // Monday
          'isEnabled': true,
          'isTimezoneEnabled': true,
          'timezoneId': 'America/New_York',
          'targetAlarmTime': '01:00',
        });

        // Base Monday 00:15 EDT - 1440m BEFORE rings Saturday 2026-03-07 23:15 EST.
        final monMinus1440 = AlarmModel.fromDocumentSnapshot(
          documentSnapshot: _FakeDocumentSnapshot('doc-ny-mon-minus-1440', {
            'alarmID': 'ny-mon-minus-1440',
            'ownerId': 'owner-1',
            'ownerName': 'Owner',
            'alarmTime': '00:15',
            'mainAlarmTime': '00:15',
            'days': [true, false, false, false, false, false, false], // Monday
            'isEnabled': true,
            'isSharedAlarmEnabled': true,
            'isTimezoneEnabled': true,
            'timezoneId': 'America/New_York',
            'targetAlarmTime': '00:15',
            'alarmDate': '',
            'ringOn': false,
            'offsetDetails': {
              'member-dst': {
                'offsetDuration': 1440,
                'isOffsetBefore': true,
                'offsettedTime': '23:15',
              },
            },
          }),
          user: memberUser,
        );

        // Decoy fires Saturday at 23:55 EST (25m AFTER sat2330Est), beating 7d upcoming order.
        final sat2355Decoy = AlarmModel.fromMap({
          'alarmID': 'ny-sat-decoy',
          'alarmTime': '23:55',
          'mainAlarmTime': '23:55',
          'minutesSinceMidnight': 23 * 60 + 55,
          'days': [false, false, false, false, false, true, false], // Saturday
          'isEnabled': true,
          'isTimezoneEnabled': true,
          'timezoneId': 'America/New_York',
          'targetAlarmTime': '23:55',
        });

        final fallbackRecord = _buildAlarm(
          id: 'fallback',
          hour: 0,
          minute: 0,
          days: List<bool>.filled(7, false),
          isEnabled: false,
        )..minutesSinceMidnight = -1;

        final mon0030Edt = DateTime.utc(2026, 3, 9, 4, 30).toLocal();
        final recentPositive = Utils.selectLatestAlarm(
          [mon0100Decoy, satPlus1440],
          fallbackRecord,
          wantNextAlarm: false,
          now: mon0030Edt,
        );
        expect(recentPositive.firestoreId, 'doc-ny-sat-plus-1440');
        expect(recentPositive.mainTargetAlarmTime, '23:15');

        // Forward trigger before Monday 00:15 EDT (at 00:00 EDT = 04:00 UTC) resolves to exact instant.
        final mon0000Edt = DateTime.utc(2026, 3, 9, 4, 0).toLocal();
        final nextPositiveTrigger = Utils.getNextOccurrenceDateTime(
          satPlus1440,
          now: mon0000Edt,
          treatCurrentMinuteAsPassed: true,
        );
        expect(
          nextPositiveTrigger.toUtc(),
          DateTime.utc(2026, 3, 9, 4, 15),
        );

        // At Saturday 2026-03-07 23:30 EST (2026-03-08 04:30 UTC), Monday 00:15 EDT - 1440m
        // fired 15m ago (Saturday 23:15 EST), beating Saturday 23:55 EST upcoming fallback.
        final sat2330Est = DateTime.utc(2026, 3, 8, 4, 30).toLocal();
        final recentNegative = Utils.selectLatestAlarm(
          [sat2355Decoy, monMinus1440],
          fallbackRecord,
          wantNextAlarm: false,
          now: sat2330Est,
        );
        expect(recentNegative.firestoreId, 'doc-ny-mon-minus-1440');
        expect(recentNegative.mainTargetAlarmTime, '00:15');

        final sat2300Est = DateTime.utc(2026, 3, 8, 4, 0).toLocal();
        final nextNegativeTrigger = Utils.getNextOccurrenceDateTime(
          monMinus1440,
          now: sat2300Est,
          treatCurrentMinuteAsPassed: true,
        );
        expect(
          nextNegativeTrigger.toUtc(),
          DateTime.utc(2026, 3, 8, 4, 15),
        );
      },
    );
  });

  group('Shared cross-midnight editor round-trip', () {
    test(
      'preserves base non-ringOn state across restoreEditorScheduleFromLocal and persistence',
      () {
        TestWidgetsFlutterBinding.ensureInitialized();
        const secureStorageChannel = MethodChannel(
          'plugins.it_nomads.com/flutter_secure_storage',
        );
        const prefsChannel = MethodChannel(
          'plugins.flutter.io/shared_preferences',
        );
        const ulticlockChannel = MethodChannel('ulticlock');
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(
          secureStorageChannel,
          (_) async => null,
        );
        messenger.setMockMethodCallHandler(
          prefsChannel,
          (call) async => call.method == 'getAll' ? <String, dynamic>{} : true,
        );
        messenger.setMockMethodCallHandler(
          ulticlockChannel,
          (_) async => null,
        );
        Get.testMode = true;
        Get.put(GetStorageProvider());
        Get.put(ThemeController());
        Get.put<HomeController>(_StubHomeController());
        Get.put<SettingsController>(_StubSettingsController());
        try {
          final mondayMorning = DateTime(2026, 12, 7, 10, 0);
          // Member has +30m offset on a 23:45 non-ringOn shared alarm: member occurrence
          // shifts to 00:15 next day (2026-12-08) while base alarmDate is empty and mainRingOn=false.
          final restored = TimezoneUtils.restoreEditorScheduleFromLocal(
            storedAlarmTime: const TimeOfDay(hour: 0, minute: 15),
            storedMainAlarmTime: const TimeOfDay(hour: 23, minute: 45),
            storedAlarmDate: DateTime(2026, 12, 8),
            storedMainAlarmDate: null,
            storedRingOn: false,
            isTimezoneEnabled: false,
            targetTimezoneId: '',
            localTimezoneId: '',
            isSharedAlarmEnabled: true,
            offsetDuration: 30,
            isOffsetBefore: false,
            now: mondayMorning,
          );

          expect(restored.isFutureDate, isFalse);

          final controller = AddOrUpdateAlarmController();
          controller.alarmRecord.value = AlarmModel.fromMap({
            'alarmID': 'shared-cross-midnight-roundtrip',
            'ownerId': 'owner-1',
            'ownerName': 'Owner',
            'alarmTime': '00:15',
            'mainAlarmTime': '23:45',
            'minutesSinceMidnight': 15,
            'alarmDate': '2026-12-08',
            'mainAlarmDate': '',
            'ringOn': false,
            'mainRingOn': false,
            'days': List<bool>.filled(7, false),
            'isEnabled': true,
            'isSharedAlarmEnabled': true,
            'offsetDetails': {
              'member-b': {
                'offsetDuration': 30,
                'isOffsetBefore': false,
                'offsettedTime': '00:15',
              },
            },
          });
          controller.isSharedAlarmEnabled.value = true;
          controller.offsetDuration.value = 30;
          controller.isOffsetBefore.value = false;
          controller.repeatDays.assignAll(List<bool>.filled(7, false));
          controller.applyStoredScheduleRestoration(
            localTimezoneId: '',
            now: mondayMorning,
          );

          expect(controller.isFutureDate.value, isFalse);

          final persistence = controller.resolvePersistenceSchedule(
            now: mondayMorning,
          );

          expect(persistence.baseRingOn, isFalse);
          expect(persistence.baseDate, DateTime(2026, 12, 7));

          final updated = controller.updatedAlarmModel(now: mondayMorning);

          expect(updated.ringOn, isFalse);
          expect(updated.mainRingOn, isFalse);
          expect(updated.alarmDate.trim(), '2026-12-07');
          expect(updated.mainAlarmDate?.trim(), '2026-12-07');

          final payload = AlarmModel.toMap(updated);
          expect(payload['ringOn'], isFalse);
          expect(payload['mainRingOn'], isFalse);
          expect(payload['alarmDate'].toString().trim(), '2026-12-07');
          expect(payload['mainAlarmDate'].toString().trim(), '2026-12-07');
        } finally {
          Get.reset();
          messenger.setMockMethodCallHandler(ulticlockChannel, null);
          messenger.setMockMethodCallHandler(prefsChannel, null);
          messenger.setMockMethodCallHandler(secureStorageChannel, null);
        }
      },
    );
  });

  group('reconcilePendingSharedDisableReplay missing remote doc', () {
    test(
      'repairs enabled SQLite mirror row when Firestore document was already deleted',
      () async {
        final localRow = AlarmModel.fromMap({
          'alarmID': 'shared-deleted-remote',
          'firestoreId': '',
          'alarmTime': '10:00',
          'mainAlarmTime': '10:00',
          'minutesSinceMidnight': 600,
          'days': List<bool>.filled(7, false),
          'alarmDate': '2026-12-07 ',
          'ringOn': true,
          'isEnabled': true,
          'isSharedAlarmEnabled': true,
        });
        final triggerMs = DateTime(2026, 12, 7, 10, 0).millisecondsSinceEpoch;
        AlarmModel? repairedRow;
        AlarmModel? scheduledRetryRow;

        final acked = await HomeController.reconcilePendingSharedDisableReplay(
          alarmId: 'shared-deleted-remote',
          scheduledTriggerAtMs: triggerMs,
          hasEnabledSqliteRow: (_) async => true,
          findRemoteSharedAlarm: (_) async => null,
          findEnabledSqliteAlarm: (_) async => localRow,
          retryRepairSqlite: (row) async => (
            firestoreCommitted: true,
            sqliteCommitted: true,
            persisted: true,
            conflicted: false,
          ),
          scheduleSqliteRetry: (row) => scheduledRetryRow = row,
          onRepaired: (row) async => repairedRow = row,
        );

        expect(acked, isTrue);
        expect(repairedRow?.alarmID, 'shared-deleted-remote');
        expect(scheduledRetryRow, isNull);
      },
    );

    test(
      'skips SQLite repair when a newer schedule owns the row for a deleted remote doc',
      () async {
        final newerLocalRow = AlarmModel.fromMap({
          'alarmID': 'shared-reused-id',
          'firestoreId': 'new-fs-doc',
          'alarmTime': '11:30',
          'mainAlarmTime': '11:30',
          'minutesSinceMidnight': 690,
          'days': List<bool>.filled(7, false),
          'alarmDate': '2026-12-08 ',
          'ringOn': true,
          'isEnabled': true,
          'isSharedAlarmEnabled': true,
        });
        final oldTriggerMs = DateTime(2026, 12, 7, 10, 0).millisecondsSinceEpoch;
        var retryCalled = false;
        var repairedCalled = false;

        final acked = await HomeController.reconcilePendingSharedDisableReplay(
          alarmId: 'shared-reused-id',
          scheduledTriggerAtMs: oldTriggerMs,
          hasEnabledSqliteRow: (_) async => true,
          findRemoteSharedAlarm: (_) async => null,
          findEnabledSqliteAlarm: (_) async => newerLocalRow,
          retryRepairSqlite: (row) async {
            retryCalled = true;
            return (
              firestoreCommitted: true,
              sqliteCommitted: true,
              persisted: true,
              conflicted: false,
            );
          },
          scheduleSqliteRetry: (_) {},
          onRepaired: (_) async => repairedCalled = true,
        );

        expect(acked, isTrue);
        expect(retryCalled, isFalse);
        expect(repairedCalled, isFalse);
      },
    );

    test(
      'retains pending replay event when missing-doc SQLite repair fails',
      () async {
        final localRow = AlarmModel.fromMap({
          'alarmID': 'shared-retry-needed',
          'firestoreId': '',
          'alarmTime': '10:00',
          'mainAlarmTime': '10:00',
          'minutesSinceMidnight': 600,
          'days': List<bool>.filled(7, false),
          'alarmDate': '2026-12-07 ',
          'ringOn': true,
          'isEnabled': true,
          'isSharedAlarmEnabled': true,
        });
        final triggerMs = DateTime(2026, 12, 7, 10, 0).millisecondsSinceEpoch;
        var scheduledRetryCalled = false;
        var repairedCalled = false;

        final acked = await HomeController.reconcilePendingSharedDisableReplay(
          alarmId: 'shared-retry-needed',
          scheduledTriggerAtMs: triggerMs,
          hasEnabledSqliteRow: (_) async => true,
          findRemoteSharedAlarm: (_) async => null,
          findEnabledSqliteAlarm: (_) async => localRow,
          retryRepairSqlite: (row) async => (
            firestoreCommitted: true,
            sqliteCommitted: false,
            persisted: false,
            conflicted: false,
          ),
          scheduleSqliteRetry: (_) => scheduledRetryCalled = true,
          onRepaired: (_) async => repairedCalled = true,
        );

        expect(acked, isFalse);
        expect(scheduledRetryCalled, isTrue);
        expect(repairedCalled, isFalse);
      },
    );
  });

  group('HomeController native resync and scheduleAlarmIfNeeded outcomes', () {
    test('parseNativeSharedResync and parseScheduleAlarmOutcome decode native maps', () {
      expect(
        HomeController.parseNativeSharedResync({
          'needsResync': true,
          'status': 'newer_native_schedule',
          'hasNewerNativeSchedule': true,
          'missingNativeTimer': false,
        }),
        (
          needsResync: true,
          hasNewerNativeSchedule: true,
          missingNativeTimer: false,
        ),
      );
      expect(
        HomeController.parseNativeSharedResync({
          'needsResync': true,
          'status': 'missing_native_timer',
          'hasNewerNativeSchedule': false,
          'missingNativeTimer': true,
        }),
        (
          needsResync: true,
          hasNewerNativeSchedule: false,
          missingNativeTimer: true,
        ),
      );

      expect(
        HomeController.parseScheduleAlarmOutcome({'status': 'stale_discarded'}),
        (
          isArmed: false,
          isStaleDiscarded: true,
          isBlockedNewerNative: false,
          isFailed: false,
        ),
      );
      expect(
        HomeController.parseScheduleAlarmOutcome({'status': 'blocked_newer_native'}),
        (
          isArmed: false,
          isStaleDiscarded: false,
          isBlockedNewerNative: true,
          isFailed: false,
        ),
      );
      expect(
        HomeController.parseScheduleAlarmOutcome({'status': 'already_scheduled'}),
        (
          isArmed: true,
          isStaleDiscarded: false,
          isBlockedNewerNative: false,
          isFailed: false,
        ),
      );
      expect(
        HomeController.parseScheduleAlarmOutcome({'status': 'scheduled'}),
        (
          isArmed: true,
          isStaleDiscarded: false,
          isBlockedNewerNative: false,
          isFailed: false,
        ),
      );
    });

    test(
      'scheduleAlarmIfNeeded refuses overwrite on newer native schedule and skips tracking for stale or blocked outcomes',
      () async {
        TestWidgetsFlutterBinding.ensureInitialized();
        const secureStorageChannel = MethodChannel(
          'plugins.it_nomads.com/flutter_secure_storage',
        );
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(
          secureStorageChannel,
          (_) async => null,
        );
        const prefsChannel = MethodChannel(
          'plugins.flutter.io/shared_preferences',
        );
        messenger.setMockMethodCallHandler(
          prefsChannel,
          (call) async => call.method == 'getAll' ? <String, dynamic>{} : true,
        );
        Get.testMode = true;
        Get.put(GetStorageProvider());
        Get.put(ThemeController());
        const channel = MethodChannel('ulticlock');
        final futureDt = DateTime.now().add(const Duration(hours: 2));
        final hh = futureDt.hour.toString().padLeft(2, '0');
        final mm = futureDt.minute.toString().padLeft(2, '0');
        final futureDate =
            '${futureDt.year}-${futureDt.month.toString().padLeft(2, '0')}-${futureDt.day.toString().padLeft(2, '0')}';

        AlarmModel makeSharedAlarm(String id) => AlarmModel.fromMap({
          'alarmID': id,
          'firestoreId': 'fs-$id',
          'alarmTime': '$hh:$mm',
          'mainAlarmTime': '$hh:$mm',
          'minutesSinceMidnight': futureDt.hour * 60 + futureDt.minute,
          'days': List<bool>.filled(7, false),
          'alarmDate': futureDate,
          'mainAlarmDate': futureDate,
          'ringOn': true,
          'mainRingOn': true,
          'isEnabled': true,
          'isSharedAlarmEnabled': true,
        });

        try {
          // 1. Newer native schedule present -> do not invoke scheduleAlarm.
          var scheduleCalls = 0;
          messenger.setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'hasPendingNativeSharedResync') {
              return {
                'needsResync': true,
                'status': 'newer_native_schedule',
                'hasNewerNativeSchedule': true,
                'missingNativeTimer': false,
              };
            }
            if (call.method == 'scheduleAlarm') {
              scheduleCalls++;
              return {'status': 'scheduled'};
            }
            return null;
          });

          final blockedByResyncController = HomeController();
          await blockedByResyncController.scheduleAlarmIfNeeded(
            makeSharedAlarm('shared-newer-native'),
            true,
          );
          expect(scheduleCalls, 0);

          // 2. stale_discarded & blocked_newer_native must NOT record dedup tracking.
          for (final nonArmedStatus in [
            'stale_discarded',
            'blocked_newer_native',
          ]) {
            var count = 0;
            messenger.setMockMethodCallHandler(channel, (call) async {
              if (call.method == 'hasPendingNativeSharedResync') {
                return false;
              }
              if (call.method == 'scheduleAlarm') {
                count++;
                return {'status': nonArmedStatus};
              }
              return null;
            });

            final controller = HomeController();
            final alarm = makeSharedAlarm('shared-$nonArmedStatus');
            await controller.scheduleAlarmIfNeeded(alarm, true);
            await controller.scheduleAlarmIfNeeded(alarm, true);
            expect(count, 2, reason: '$nonArmedStatus should not be cached/tracked');
          }

          // 3. scheduled & already_scheduled MUST record tracking and dedup repeat calls.
          for (final armedStatus in ['scheduled', 'already_scheduled']) {
            var count = 0;
            messenger.setMockMethodCallHandler(channel, (call) async {
              if (call.method == 'hasPendingNativeSharedResync') {
                return false;
              }
              if (call.method == 'scheduleAlarm') {
                count++;
                return {'status': armedStatus};
              }
              return null;
            });

            final controller = HomeController();
            final alarm = makeSharedAlarm('shared-$armedStatus');
            await controller.scheduleAlarmIfNeeded(alarm, true);
            await controller.scheduleAlarmIfNeeded(alarm, true);
            expect(count, 1, reason: '$armedStatus should preserve dedup tracking');
          }
        } finally {
          messenger.setMockMethodCallHandler(channel, null);
          messenger.setMockMethodCallHandler(prefsChannel, null);
          messenger.setMockMethodCallHandler(secureStorageChannel, null);
          Get.reset();
        }
      },
    );
  });

  group('PR #3 review regression guards', () {
    test(
      'undated shared before-offset crossing midnight backward keeps isFutureDate false while restoring picker',
      () {
        final mondayMorning = DateTime(2026, 12, 7, 10, 0);
        // Wednesday-only 00:15 base with 30-min before-offset => member clock 23:45, no stored dates.
        final restored = TimezoneUtils.restoreEditorScheduleFromLocal(
          storedAlarmDate: null,
          storedAlarmTime: const TimeOfDay(hour: 23, minute: 45),
          storedMainAlarmTime: const TimeOfDay(hour: 0, minute: 15),
          storedMainAlarmDate: null,
          isSharedAlarmEnabled: true,
          offsetDuration: 30,
          isOffsetBefore: true,
          storedRingOn: false,
          isTimezoneEnabled: false,
          targetTimezoneId: '',
          localTimezoneId: '',
          now: mondayMorning,
        );

        expect(restored.isFutureDate, isFalse);
        expect(restored.selectedDate, DateTime(2026, 12, 8));
        expect(restored.selectedTime.hour, 0);
        expect(restored.selectedTime.minute, 15);
      },
    );

    test(
      'explicit Ring On date with pending after-offset preserves ringOn/mainRingOn while malformed base time restores target',
      () {
        TestWidgetsFlutterBinding.ensureInitialized();
        const secureStorageChannel = MethodChannel(
          'plugins.it_nomads.com/flutter_secure_storage',
        );
        const prefsChannel = MethodChannel(
          'plugins.flutter.io/shared_preferences',
        );
        const ulticlockChannel = MethodChannel('ulticlock');
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(secureStorageChannel, (_) async => null);
        messenger.setMockMethodCallHandler(
          prefsChannel,
          (call) async => call.method == 'getAll' ? <String, dynamic>{} : true,
        );
        messenger.setMockMethodCallHandler(ulticlockChannel, (_) async => null);
        Get.testMode = true;
        Get.put(GetStorageProvider());
        Get.put(ThemeController());
        Get.put<HomeController>(_StubHomeController());
        Get.put<SettingsController>(_StubSettingsController());
        try {
          // 1. Explicit Ring On intent preserved independently of passed base occurrence
          final controller = AddOrUpdateAlarmController();
          controller.isSharedAlarmEnabled.value = true;
          controller.userId.value = 'member-after';
          controller.userModel.value = UserModel(
            id: 'member-after',
            fullName: 'After Member',
            firstName: 'After',
            lastName: 'Member',
            email: 'after@example.com',
          );
          controller.deviceTimezoneId.value = 'America/New_York';
          controller.isTimezoneEnabled.value = true;
          controller.selectedTimezoneId.value = 'UTC';
          controller.selectedDate.value = DateTime(2026, 6, 9);
          controller.selectedTime.value = DateTime(2026, 6, 9, 2, 30);
          controller.isFutureDate.value = true;
          controller.offsetDuration.value = 60;
          controller.isOffsetBefore.value = false;
          controller.repeatDays.assignAll([
            false,
            false,
            true,
            false,
            false,
            false,
            false,
          ]);

          final savedWithExplicitDate = controller.updatedAlarmModel(
            now: DateTime.utc(2026, 6, 9, 3, 0).toLocal(), // June 8 23:00 EDT
          );
          expect(savedWithExplicitDate.ringOn, isTrue);
          expect(savedWithExplicitDate.mainRingOn, isTrue);

          // Undated offset rollover still leaves group Ring On false
          controller.isTimezoneEnabled.value = false;
          controller.isFutureDate.value = false;
          controller.selectedDate.value = DateTime(2026, 6, 8);
          controller.selectedTime.value = DateTime(2026, 6, 8, 23, 30);
          final savedUndatedRollover = controller.updatedAlarmModel(
            now: DateTime(2026, 6, 8, 12, 0),
          );
          expect(savedUndatedRollover.ringOn, isFalse);
          expect(savedUndatedRollover.mainRingOn, isFalse);

          // 2. Malformed mainAlarmTime + alarmTime restores direct target schedule cleanly
          final malformedController = AddOrUpdateAlarmController();
          malformedController.isSharedAlarmEnabled.value = true;
          malformedController.alarmRecord.value = AlarmModel.fromMap({
            'alarmID': 'shared-malformed-base',
            'ownerId': 'owner-1',
            'ownerName': 'Owner',
            'alarmTime': 'bad-local',
            'mainAlarmTime': 'bad-time',
            'isTimezoneEnabled': true,
            'timezoneId': 'America/New_York',
            'targetAlarmTime': '14:30',
            'targetAlarmDate': '2026-12-10',
            'alarmDate': '',
            'ringOn': false,
            'days': List<bool>.filled(7, false),
            'isEnabled': true,
            'isSharedAlarmEnabled': true,
          });
          malformedController.isTimezoneEnabled.value = true;
          malformedController.selectedTimezoneId.value = 'America/New_York';
          malformedController.loadSharedScheduleFromAlarm(
            malformedController.alarmRecord.value,
          );
          malformedController.applyStoredScheduleRestoration(
            localTimezoneId: 'UTC',
            now: DateTime(2026, 12, 8, 10, 0),
          );
          expect(malformedController.selectedTime.value.hour, 14);
          expect(malformedController.selectedTime.value.minute, 30);
        } finally {
          messenger.setMockMethodCallHandler(secureStorageChannel, null);
          messenger.setMockMethodCallHandler(prefsChannel, null);
          messenger.setMockMethodCallHandler(ulticlockChannel, null);
          Get.reset();
        }
      },
    );

    test(
      'pending local ignore exclusion hides ignored schedule and allows edited schedule for same alarmID',
      () {
        TestWidgetsFlutterBinding.ensureInitialized();
        const secureStorageChannel = MethodChannel(
          'plugins.it_nomads.com/flutter_secure_storage',
        );
        const prefsChannel = MethodChannel(
          'plugins.flutter.io/shared_preferences',
        );
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(
          secureStorageChannel,
          (_) async => null,
        );
        messenger.setMockMethodCallHandler(
          prefsChannel,
          (call) async => call.method == 'getAll' ? <String, dynamic>{} : true,
        );
        Get.testMode = true;
        Get.put<GetStorageProvider>(_TestGetStorageProvider());
        Get.put<ThemeController>(_TestThemeController());
        try {
          final homeController = HomeController();
          final original = _buildAlarm(
            id: 'local-1',
            hour: 7,
            minute: 30,
            days: List<bool>.filled(7, false),
          );
          final backup = _buildAlarm(
            id: 'local-2',
            hour: 8,
            minute: 30,
            days: List<bool>.filled(7, false),
          );
          final fallback = _buildAlarm(
            id: 'fallback',
            hour: 0,
            minute: 0,
            days: List<bool>.filled(7, false),
            isEnabled: false,
          )..minutesSinceMidnight = -1;

          homeController.markPendingIgnoredLocalAlarm(original);
          final selected = Utils.selectLatestAlarm(
            [original, backup],
            fallback,
            wantNextAlarm: true,
            isExcluded: homeController.isIgnoredLocalAlarmBlocked,
            now: DateTime(2026, 12, 8, 6, 0),
          );
          expect(selected.alarmID, 'local-2');

          final edited = _buildAlarm(
            id: 'local-1',
            hour: 7,
            minute: 45,
            days: List<bool>.filled(7, false),
          );
          final selectedAfterEdit = Utils.selectLatestAlarm(
            [edited, backup],
            fallback,
            wantNextAlarm: true,
            isExcluded: homeController.isIgnoredLocalAlarmBlocked,
            now: DateTime(2026, 12, 8, 6, 0),
          );
          expect(selectedAfterEdit.alarmID, 'local-1');
        } finally {
          messenger.setMockMethodCallHandler(prefsChannel, null);
          messenger.setMockMethodCallHandler(secureStorageChannel, null);
          Get.reset();
        }
      },
    );

    test(
      'SplashScreenController.shouldSkipStaleTrigger guards stamped local triggers without skipping late unchanged triggers',
      () {
        final editedLocal = _buildAlarm(
          id: 'local-edited',
          hour: 9,
          minute: 0,
          days: List<bool>.filled(7, false),
        );
        final now = DateTime.now();
        final today0800 = DateTime(now.year, now.month, now.day, 8, 0);
        final next0900 = Utils.getNextOccurrenceDateTime(
          editedLocal,
          now: now.subtract(const Duration(minutes: 1)),
          treatCurrentMinuteAsPassed: false,
        );

        expect(
          SplashScreenController.shouldSkipStaleTrigger(
            alarm: editedLocal,
            scheduledTriggerAtMs: today0800.millisecondsSinceEpoch,
          ),
          isTrue,
        );
        expect(
          SplashScreenController.shouldSkipStaleTrigger(
            alarm: editedLocal,
            scheduledTriggerAtMs: next0900.millisecondsSinceEpoch,
          ),
          isFalse,
        );
      },
    );

    test(
      'NotificationsController.scheduleAlarmWithChannel treats stale_discarded separately from acceptance',
      () async {
        final sharedAlarm = AlarmModel.fromMap({
          'firestoreId': 'shared-accept-1',
          'alarmID': 'local-accept-1',
          'ownerId': 'owner-1',
          'ownerName': 'Owner',
          'alarmTime': '09:00',
          'mainAlarmTime': '09:00',
          'minutesSinceMidnight': 540,
          'days': List<bool>.filled(7, false),
          'isEnabled': true,
          'isSharedAlarmEnabled': true,
        });
        var cacheUpdates = 0;
        var trackingUpdates = 0;
        var refreshRequests = 0;

        final result = await NotificationsController.scheduleAlarmWithChannel(
          alarm: sharedAlarm,
          intervalToAlarm: 60000,
          nextOccurrence: DateTime(2026, 12, 8, 9, 0),
          invokeScheduleAlarm: (_) async => {'status': 'stale_discarded'},
          updateCache: (_, __, ___) async {
            cacheUpdates++;
          },
          updateTracking: ({
            required String alarmId,
            required TimeOfDay alarmTime,
            required DateTime occurrence,
          }) {
            trackingUpdates++;
          },
          requestRefresh: () async {
            refreshRequests++;
          },
        );

        expect(result.scheduled, isFalse);
        expect(result.staleDiscarded, isTrue);
        expect(cacheUpdates, 0);
        expect(trackingUpdates, 0);
        expect(refreshRequests, 1);
      },
    );

    test(
      'undated repeating Wednesday 00:15 shared before-offset survives two save/reopen cycles without Ring On promotion',
      () {
        final mondayMorning = DateTime(2026, 12, 7, 10, 0);
        final cycle1Restore = TimezoneUtils.restoreEditorScheduleFromLocal(
          storedAlarmDate: Utils.tryParseAlarmDate(''),
          storedAlarmTime: const TimeOfDay(hour: 23, minute: 45),
          storedMainAlarmTime: const TimeOfDay(hour: 0, minute: 15),
          storedMainAlarmDate: Utils.tryParseAlarmDate(''),
          isSharedAlarmEnabled: true,
          offsetDuration: 30,
          isOffsetBefore: true,
          storedRingOn: false,
          isTimezoneEnabled: false,
          targetTimezoneId: '',
          localTimezoneId: '',
          now: mondayMorning,
        );
        expect(cycle1Restore.isFutureDate, isFalse);
        expect(cycle1Restore.selectedDate, DateTime(2026, 12, 8));

        final cycle1Persisted =
            AddOrUpdateAlarmController.resolvePersistedSharedDates(
          isSharedAlarmEnabled: true,
          hasRepeatDays: true,
          sharedRingOn: cycle1Restore.isFutureDate,
          baseDate: DateTime(2026, 12, 8),
          effectiveDate: DateTime(2026, 12, 7),
        );
        expect(cycle1Persisted.alarmDate, '');
        expect(cycle1Persisted.mainAlarmDate, '');

        // Second reopen later the same Monday must still preserve undated repeating state.
        final cycle2Restore = TimezoneUtils.restoreEditorScheduleFromLocal(
          storedAlarmDate: Utils.tryParseAlarmDate(cycle1Persisted.alarmDate),
          storedAlarmTime: const TimeOfDay(hour: 23, minute: 45),
          storedMainAlarmTime: const TimeOfDay(hour: 0, minute: 15),
          storedMainAlarmDate:
              Utils.tryParseAlarmDate(cycle1Persisted.mainAlarmDate ?? ''),
          isSharedAlarmEnabled: true,
          offsetDuration: 30,
          isOffsetBefore: true,
          storedRingOn: false,
          isTimezoneEnabled: false,
          targetTimezoneId: '',
          localTimezoneId: '',
          now: mondayMorning.add(const Duration(hours: 2)),
        );
        expect(cycle2Restore.isFutureDate, isFalse);
        expect(cycle2Restore.selectedDate, DateTime(2026, 12, 8));

        final cycle2Persisted =
            AddOrUpdateAlarmController.resolvePersistedSharedDates(
          isSharedAlarmEnabled: true,
          hasRepeatDays: true,
          sharedRingOn: cycle2Restore.isFutureDate,
          baseDate: DateTime(2026, 12, 8),
          effectiveDate: DateTime(2026, 12, 7),
        );
        expect(cycle2Persisted.alarmDate, '');
        expect(cycle2Persisted.mainAlarmDate, '');

        // Explicit Tuesday Ring On override remains preserved across save.
        final explicitRingRestore = TimezoneUtils.restoreEditorScheduleFromLocal(
          storedAlarmDate: DateTime(2026, 12, 7),
          storedAlarmTime: const TimeOfDay(hour: 23, minute: 45),
          storedMainAlarmTime: const TimeOfDay(hour: 0, minute: 15),
          storedMainAlarmDate: DateTime(2026, 12, 8),
          isSharedAlarmEnabled: true,
          offsetDuration: 30,
          isOffsetBefore: true,
          storedRingOn: true,
          isTimezoneEnabled: false,
          targetTimezoneId: '',
          localTimezoneId: '',
          now: mondayMorning,
        );
        expect(explicitRingRestore.isFutureDate, isTrue);
        expect(explicitRingRestore.selectedDate, DateTime(2026, 12, 8));

        final explicitPersisted =
            AddOrUpdateAlarmController.resolvePersistedSharedDates(
          isSharedAlarmEnabled: true,
          hasRepeatDays: true,
          sharedRingOn: explicitRingRestore.isFutureDate,
          baseDate: DateTime(2026, 12, 8),
          effectiveDate: DateTime(2026, 12, 7),
        );
        expect(explicitPersisted.alarmDate, '2026-12-07 ');
        expect(explicitPersisted.mainAlarmDate, '2026-12-08 ');
      },
    );

    test(
      'same-day shared Ring On override restores pending override when member clock already passed',
      () {
        // Monday 10:50 base alarm with 60-min before-offset => member rings 09:50.
        // Reopening at 10:20 before 10:50 must preserve the pending same-day override.
        final monday1020 = DateTime(2026, 12, 7, 10, 20);
        final restored = TimezoneUtils.restoreEditorScheduleFromLocal(
          storedAlarmDate: DateTime(2026, 12, 7),
          storedAlarmTime: const TimeOfDay(hour: 9, minute: 50),
          storedMainAlarmTime: const TimeOfDay(hour: 10, minute: 50),
          storedMainAlarmDate: DateTime(2026, 12, 7),
          isSharedAlarmEnabled: true,
          offsetDuration: 60,
          isOffsetBefore: true,
          storedRingOn: true,
          isTimezoneEnabled: false,
          targetTimezoneId: '',
          localTimezoneId: '',
          now: monday1020,
        );
        expect(restored.isFutureDate, isTrue);
        expect(restored.selectedDate, DateTime(2026, 12, 7));
        expect(restored.selectedTime.hour, 10);
        expect(restored.selectedTime.minute, 50);
      },
    );

    test(
      'AddOrUpdateAlarmController.resolveInitialTimeForRecord handles malformed alarmTime and seconds format',
      () {
        final malformed = AlarmModel.fromMap({
          'alarmID': 'malformed-init',
          'alarmTime': 'not-a-time',
          'mainAlarmTime': 'bad',
          'targetAlarmTime': '14:35',
          'isTimezoneEnabled': true,
          'timezoneId': 'America/New_York',
        });
        expect(
          AddOrUpdateAlarmController.resolveInitialTimeForRecord(malformed),
          const TimeOfDay(hour: 14, minute: 35),
        );

        final calendarEventAlarm = AlarmModel.fromMap({
          'alarmID': 'calendar-seconds',
          'alarmTime': '15:30:00',
          'mainAlarmTime': '09:00',
          'days': List<bool>.filled(7, false),
          'isEnabled': true,
          'isSharedAlarmEnabled': false,
        });
        expect(
          AddOrUpdateAlarmController.resolveInitialTimeForRecord(
            calendarEventAlarm,
          ),
          const TimeOfDay(hour: 15, minute: 30),
        );

        TestWidgetsFlutterBinding.ensureInitialized();
        const secureStorageChannel = MethodChannel(
          'plugins.it_nomads.com/flutter_secure_storage',
        );
        const prefsChannel = MethodChannel(
          'plugins.flutter.io/shared_preferences',
        );
        const ulticlockChannel = MethodChannel('ulticlock');
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(secureStorageChannel, (_) async => null);
        messenger.setMockMethodCallHandler(
          prefsChannel,
          (call) async => call.method == 'getAll' ? <String, dynamic>{} : true,
        );
        messenger.setMockMethodCallHandler(ulticlockChannel, (_) async => null);
        Get.testMode = true;
        Get.put(GetStorageProvider());
        Get.put(ThemeController());
        Get.put<HomeController>(_StubHomeController());
        Get.put<SettingsController>(_StubSettingsController());
        try {
          final controller = AddOrUpdateAlarmController();
          controller.alarmRecord.value = calendarEventAlarm;
          controller.applyStoredScheduleRestoration(
            localTimezoneId: 'UTC',
            now: DateTime(2026, 12, 8, 8, 0),
          );
          expect(controller.selectedTime.value.hour, 15);
          expect(controller.selectedTime.value.minute, 30);
        } finally {
          messenger.setMockMethodCallHandler(secureStorageChannel, null);
          messenger.setMockMethodCallHandler(prefsChannel, null);
          messenger.setMockMethodCallHandler(ulticlockChannel, null);
          Get.reset();
        }
      },
    );

    test(
      'IsarDb.executeLocalDisableRetry tracks isarCommitted atomically and aborts on mutationGeneration mismatch',
      () async {
        // Pre-commit Isar failure must not report isarCommitted == true.
        final preCommitFail = await IsarDb.executeLocalDisableRetry(
          repairSqliteOnly: false,
          prepareIsarDisabled: () async => throw StateError('Isar txn aborted'),
          disableSqlite: () async => (sqliteCommitted: true, conflicted: false),
        );
        expect(preCommitFail.isarCommitted, isFalse);
        expect(preCommitFail.persisted, isFalse);
        expect(preCommitFail.conflicted, isFalse);

        // Post-commit SQLite failure preserves isarCommitted == true for retry.
        final postCommitFail = await IsarDb.executeLocalDisableRetry(
          repairSqliteOnly: false,
          prepareIsarDisabled: () async => true,
          disableSqlite: () async => throw StateError('SQLite locked'),
        );
        expect(postCommitFail.isarCommitted, isTrue);
        expect(postCommitFail.persisted, isFalse);
        expect(postCommitFail.conflicted, isFalse);

        // Concurrent user mutation bumps generation and aborts retry cleanly.
        const alarmId = 'local-gen-guard';
        final capturedGen = IsarDb.bumpLocalMutationGeneration(alarmId);
        IsarDb.bumpLocalMutationGeneration(alarmId);
        var touchedIsar = false;
        var touchedSqlite = false;
        final staleRetry = await IsarDb.executeLocalDisableRetry(
          repairSqliteOnly: true,
          expectedMutationGeneration: capturedGen,
          currentMutationGeneration: () =>
              IsarDb.currentLocalMutationGeneration(alarmId),
          prepareIsarDisabled: () async {
            touchedIsar = true;
            return true;
          },
          disableSqlite: () async {
            touchedSqlite = true;
            return (sqliteCommitted: true, conflicted: false);
          },
        );
        expect(staleRetry.isarCommitted, isFalse);
        expect(staleRetry.persisted, isFalse);
        expect(staleRetry.conflicted, isTrue);
        expect(touchedIsar, isFalse);
        expect(touchedSqlite, isFalse);
      },
    );

    test(
      'HomeController forwards scheduleVersion and guards pending local ignore clear and stale cache clear',
      () async {
        TestWidgetsFlutterBinding.ensureInitialized();
        const ulticlockChannel = MethodChannel('ulticlock');
        const secureStorageChannel = MethodChannel(
          'plugins.it_nomads.com/flutter_secure_storage',
        );
        const prefsChannel = MethodChannel(
          'plugins.flutter.io/shared_preferences',
        );
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        final resyncCalls = <Map<dynamic, dynamic>>[];
        final scheduleCalls = <Map<dynamic, dynamic>>[];
        final clearCalls = <Map<dynamic, dynamic>>[];
        messenger.setMockMethodCallHandler(secureStorageChannel, (_) async => null);
        messenger.setMockMethodCallHandler(
          prefsChannel,
          (call) async => call.method == 'getAll' ? <String, dynamic>{} : true,
        );
        messenger.setMockMethodCallHandler(ulticlockChannel, (call) async {
          if (call.method == 'hasPendingNativeSharedResync') {
            resyncCalls.add(Map<dynamic, dynamic>.from(call.arguments as Map));
            return {'needsResync': false, 'hasNewerNativeSchedule': false};
          }
          if (call.method == 'scheduleAlarm') {
            scheduleCalls.add(Map<dynamic, dynamic>.from(call.arguments as Map));
            return {'status': 'scheduled'};
          }
          if (call.method == 'clearSharedAlarmCache') {
            clearCalls.add(Map<dynamic, dynamic>.from(call.arguments as Map));
            return true;
          }
          return null;
        });

        Get.testMode = true;
        Get.put<GetStorageProvider>(_TestGetStorageProvider());
        Get.put<ThemeController>(_TestThemeController());
        try {
          final futureDt = DateTime.now().add(const Duration(minutes: 30));
          final hh = futureDt.hour.toString().padLeft(2, '0');
          final mm = futureDt.minute.toString().padLeft(2, '0');
          final sharedAlarm = AlarmModel.fromMap({
            'alarmID': 'local-shared-1',
            'firestoreId': 'fs-shared-ver-1',
            'alarmTime': '$hh:$mm',
            'mainAlarmTime': '$hh:$mm',
            'minutesSinceMidnight': futureDt.hour * 60 + futureDt.minute,
            'days': List<bool>.filled(7, false),
            'alarmDate':
                '${futureDt.year}-${futureDt.month.toString().padLeft(2, '0')}-${futureDt.day.toString().padLeft(2, '0')}',
            'ringOn': true,
            'mainRingOn': true,
            'isEnabled': true,
            'isSharedAlarmEnabled': true,
            'scheduleVersion': 7,
          });

          final cacheArgs = HomeController.buildSharedCacheArguments(
            sharedAlarm,
            1800000,
          );
          expect(cacheArgs['scheduleVersion'], 7);

          final home = HomeController();
          await home.scheduleAlarmIfNeeded(
            sharedAlarm,
            true,
            authoritativeFetchFcmArmGen: 2,
            authoritativeFetchGeneration: 5,
          );
          expect(resyncCalls, hasLength(1));
          expect(resyncCalls.single['scheduleVersion'], 7);
          expect(scheduleCalls, hasLength(1));
          expect(scheduleCalls.single['scheduleVersion'], 7);

          await home.clearSharedAlarmCache(
            alarmId: 'fs-shared-ver-1',
            expectedCacheGeneration: 3,
            authoritativeFetchGeneration: 5,
            expectedScheduleVersion: 7,
          );
          expect(clearCalls, hasLength(1));
          expect(clearCalls.single['expectedScheduleVersion'], 7);
          expect(clearCalls.single['expectedCacheGeneration'], 3);
          expect(clearCalls.single['authoritativeFetchGeneration'], 5);

          // Pending ignore clear must keep exclusion if alarm was edited meanwhile.
          final originalLocal = _buildAlarm(
            id: 'local-edit-race',
            hour: 7,
            minute: 30,
            days: List<bool>.filled(7, false),
          );
          final editedLocal = _buildAlarm(
            id: 'local-edit-race',
            hour: 8,
            minute: 15,
            days: List<bool>.filled(7, false),
          );
          home.markPendingIgnoredLocalAlarm(editedLocal);
          expect(
            home.clearPendingIgnoredLocalAlarmIfMatching(originalLocal),
            isFalse,
          );
          expect(home.isIgnoredLocalAlarmBlocked(editedLocal), isTrue);
          expect(
            home.clearPendingIgnoredLocalAlarmIfMatching(editedLocal),
            isTrue,
          );
          expect(home.isIgnoredLocalAlarmBlocked(editedLocal), isFalse);
        } finally {
          messenger.setMockMethodCallHandler(ulticlockChannel, null);
          messenger.setMockMethodCallHandler(prefsChannel, null);
          messenger.setMockMethodCallHandler(secureStorageChannel, null);
          Get.reset();
        }
      },
    );

    test(
      'NotificationsController handles thrown scheduleAlarm failures and retries removeItem without double acceptance',
      () async {
        final sharedAlarm = AlarmModel.fromMap({
          'firestoreId': 'shared-accept-err',
          'alarmID': 'local-accept-err',
          'ownerId': 'owner-1',
          'ownerName': 'Owner',
          'alarmTime': '09:00',
          'mainAlarmTime': '09:00',
          'minutesSinceMidnight': 540,
          'days': List<bool>.filled(7, false),
          'isEnabled': true,
          'isSharedAlarmEnabled': true,
        });
        var cacheUpdates = 0;
        var trackingUpdates = 0;
        var refreshRequests = 0;

        final failedResult = await NotificationsController.scheduleAlarmWithChannel(
          alarm: sharedAlarm,
          intervalToAlarm: 60000,
          nextOccurrence: DateTime(2026, 12, 8, 9, 0),
          invokeScheduleAlarm: (_) async => throw PlatformException(
            code: 'SCHEDULE_FAILED',
            message: 'Exact alarm permission denied',
          ),
          updateCache: (_, __, ___) async {
            cacheUpdates++;
          },
          updateTracking: ({
            required String alarmId,
            required TimeOfDay alarmTime,
            required DateTime occurrence,
          }) {
            trackingUpdates++;
          },
          requestRefresh: () async {
            refreshRequests++;
          },
        );
        expect(failedResult.scheduled, isFalse);
        expect(failedResult.staleDiscarded, isFalse);
        expect(cacheUpdates, 0);
        expect(trackingUpdates, 0);
        expect(refreshRequests, 1);

        TestWidgetsFlutterBinding.ensureInitialized();
        const secureStorageChannel = MethodChannel(
          'plugins.it_nomads.com/flutter_secure_storage',
        );
        const prefsChannel = MethodChannel(
          'plugins.flutter.io/shared_preferences',
        );
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(secureStorageChannel, (_) async => null);
        messenger.setMockMethodCallHandler(
          prefsChannel,
          (call) async => call.method == 'getAll' ? <String, dynamic>{} : true,
        );
        Get.testMode = true;
        Get.put<GetStorageProvider>(_TestGetStorageProvider());
        Get.put<ThemeController>(_TestThemeController());
        Get.put<HomeController>(_StubHomeController());
        try {
          final notifController = NotificationsController();
          final notification = <String, dynamic>{
            'owner': 'owner-1',
            'type': 'alarm',
            'AlarmName': 'Morning',
          };
          var acceptCalls = 0;
          var removeCalls = 0;

          final firstAttempt =
              await notifController.acceptOrRetryRemoveInvitation(
            notification: notification,
            isAlarm: true,
            acceptAlarmFn: (_, __) async {
              acceptCalls++;
              return const (
                accepted: true,
                scheduled: true,
                staleDiscarded: false,
                blockedNewerNative: false,
                scheduleError: null,
              );
            },
            removeItemFn: (_) async {
              removeCalls++;
              throw StateError('Transient Firestore remove failure');
            },
          );
          expect(firstAttempt.accepted, isTrue);
          expect(firstAttempt.alarmScheduled, isTrue);
          expect(firstAttempt.removed, isFalse);
          expect(firstAttempt.removeError, isNotNull);
          expect(acceptCalls, 1);
          expect(removeCalls, 1);

          final retryAttempt =
              await notifController.acceptOrRetryRemoveInvitation(
            notification: notification,
            isAlarm: true,
            acceptAlarmFn: (_, __) async {
              acceptCalls++;
              return const (
                accepted: true,
                scheduled: true,
                staleDiscarded: false,
                blockedNewerNative: false,
                scheduleError: null,
              );
            },
            removeItemFn: (_) async {
              removeCalls++;
            },
          );
          expect(retryAttempt.accepted, isTrue);
          expect(retryAttempt.alarmScheduled, isTrue);
          expect(retryAttempt.removed, isTrue);
          expect(retryAttempt.removeError, isNull);
          expect(acceptCalls, 1);
          expect(removeCalls, 2);
        } finally {
          messenger.setMockMethodCallHandler(secureStorageChannel, null);
          messenger.setMockMethodCallHandler(prefsChannel, null);
          Get.reset();
        }
      },
    );
  });
}

class _StubHomeController extends HomeController {
  @override
  void onInit() {}
}

class _StubSettingsController extends SettingsController {
  @override
  void onInit() {}
}
