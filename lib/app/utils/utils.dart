import 'package:android_intent_plus/android_intent.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart';
import 'package:latlong2/latlong.dart';
import 'dart:math';

import 'package:telephony/telephony.dart';

import 'package:ultimate_alarm_clock/app/data/models/alarm_model.dart';
import 'package:ultimate_alarm_clock/app/data/models/quote_model.dart';
import 'package:ultimate_alarm_clock/app/data/models/timer_model.dart';
import 'package:ultimate_alarm_clock/app/data/providers/secure_storage_provider.dart';
import 'package:ultimate_alarm_clock/app/utils/quote_list.dart';

import '../data/models/profile_model.dart';
import '../data/providers/get_storage_provider.dart';
import 'constants.dart';
import 'package:timezone/timezone.dart' as tz;
import 'package:ultimate_alarm_clock/app/utils/timezone_utils.dart';

// Cache class for time until alarm calculations
class _TimeUntilAlarmCache {
  final DateTime nextAlarmTime;
  final DateTime timestamp;

  _TimeUntilAlarmCache({
    required this.nextAlarmTime,
    required this.timestamp,
  });
}

class Utils {
  static String timeOfDayToString(TimeOfDay time) {
    final hours = time.hour.toString().padLeft(2, '0');
    final minutes = time.minute.toString().padLeft(2, '0');
    return '$hours:$minutes';
  }

  static final storage = Get.find<GetStorageProvider>();

  static AlarmModel alarmModelInit = AlarmModel(
    volMax: 1.0,
    volMin: 0.0,
    snoozeDuration: 0,
    maxSnoozeCount: 3,
    gradient: 0,
    label: '',
    isOneTime: true,
    deleteAfterGoesOff: false,
    offsetDetails: [{}],
    lastEditedUserId: '',
    mutexLock: false,
    ownerName: '',
    ownerId: '',
    activityInterval: 0,
    isMathsEnabled: false,
    numMathsQuestions: 0,
    mathsDifficulty: 0,
    qrValue: '',
    isQrEnabled: false,
    isShakeEnabled: false,
    shakeTimes: 0,
    isPedometerEnabled: false,
    numberOfSteps: 0,
    days: [false, false, false, false, false, false, false],
    weatherTypes: [],
    isWeatherEnabled: false,
    weatherConditionType: 0,
    activityConditionType: 0, 
    isEnabled: false,
    isActivityEnabled: false,
    isLocationEnabled: false,
    locationConditionType: 0, 
    isSharedAlarmEnabled: false,
    intervalToAlarm: 0,
    location: '0.0,0.0',
    minutesSinceMidnight: Utils.timeOfDayToInt(TimeOfDay.now()),
    ringtoneName: 'Digital Alarm 1',
    note: '',
    showMotivationalQuote: false,
    activityMonitor: 0,
    profile: 'Default',
    alarmDate: DateTime.now().toString().substring(0, 11),
    alarmTime: '',
    alarmID: '',
    mainAlarmTime: '',
    isGuardian: false,
    guardianTimer: 0,
    guardian: '',
    isCall: false,
    ringOn: false,
    isSunriseEnabled: false,
    sunriseDuration: 30,
    sunriseIntensity: 1.0,
    sunriseColorScheme: 0,
  );

  static String formatDateTimeToHHMMSS(DateTime dateTime) {
    // Extract hours, minutes, and seconds from the DateTime
    int hours = dateTime.hour;
    int minutes = dateTime.minute;
    int seconds = dateTime.second;

    // Format each component to have two digits
    String formattedHours = hours.toString().padLeft(2, '0');
    String formattedMinutes = minutes.toString().padLeft(2, '0');
    String formattedSeconds = seconds.toString().padLeft(2, '0');

    // Concatenate the components with ':' separator
    return '$formattedHours:$formattedMinutes:$formattedSeconds';
  }

  static TimeOfDay stringToTimeOfDay(String time) {
    final parts = time.split(':');
    final hour = int.parse(parts[0]);
    final minute = int.parse(parts[1]);
    return TimeOfDay(hour: hour, minute: minute);
  }

  static TimeOfDay? tryParseTimeOfDay(
    String? raw, {
    bool allowSeconds = true,
  }) {
    final trimmed = raw?.trim() ?? '';
    if (trimmed.isEmpty) {
      return null;
    }
    final parts = trimmed.split(':');
    if (parts.length != 2 && !(allowSeconds && parts.length == 3)) {
      return null;
    }
    final hour = int.tryParse(parts[0].trim());
    final minute = int.tryParse(parts[1].trim());
    final second = parts.length == 3 ? int.tryParse(parts[2].trim()) : 0;
    if (hour == null ||
        minute == null ||
        second == null ||
        hour < 0 ||
        hour >= 24 ||
        minute < 0 ||
        minute >= 60 ||
        second < 0 ||
        second >= 60) {
      return null;
    }
    return TimeOfDay(hour: hour, minute: minute);
  }

  static DateTime stringToDate(String date){
    final parts = date.split('-');
    final day = int.parse(parts[2]);
    final month = int.parse(parts[1]);
    final year = int.parse(parts[0]);
    return DateTime(year,month,day);
  }

  static DateTime? tryParseAlarmDate(String date) {
    final trimmed = date.trim();
    if (trimmed.isEmpty) {
      return null;
    }

    final dateToken = trimmed.split(RegExp(r'[\sT]+')).first;
    final parts = dateToken.split('-');
    if (parts.length == 3) {
      final year = int.tryParse(parts[0]);
      final month = int.tryParse(parts[1]);
      final day = int.tryParse(parts[2]);
      if (year != null &&
          month != null &&
          day != null &&
          month >= 1 &&
          month <= 12 &&
          day >= 1 &&
          day <= 31) {
        final candidate = DateTime(year, month, day);
        if (candidate.year == year &&
            candidate.month == month &&
            candidate.day == day) {
          return candidate;
        }
      }
      return null;
    }

    final parsedIso = DateTime.tryParse(trimmed);
    if (parsedIso != null) {
      return DateTime(parsedIso.year, parsedIso.month, parsedIso.day);
    }

    return null;
  }

  static DateTime? stringToDateTime(String timeString) {
    try {
      final parts = timeString.split(':');
      if (parts.length == 3) {
        final hours = int.parse(parts[0]);
        final minutes = int.parse(parts[1]);
        final seconds = int.parse(parts[2]);

        // Create a DateTime object with today's date and the provided time
        final now = DateTime.now();
        return DateTime(now.year, now.month, now.day, hours, minutes, seconds);
      }
    } catch (e) {
      // Handle parsing errors if any
      debugPrint(e.toString());
    }

    // Return null or some default value in case of an error
    return null;
  }

  static DateTime timeOfDayToDateTime(TimeOfDay time) {
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day, time.hour, time.minute);
  }

  static int timeOfDayToInt(TimeOfDay time) {
    return time.hour * 60 + time.minute;
  }

  static DateTime calculateOffsetAlarmTime(
    DateTime eventTime,
    bool isOffsetBefore,
    int offsetDuration,
  ) {
    if (isOffsetBefore) {
      return eventTime.subtract(Duration(minutes: offsetDuration));
    } else {
      return eventTime.add(Duration(minutes: offsetDuration));
    }
  }

// Adding an extra day since this function is used for scheduling service
  static int getMillisecondsToTimer(DateTime now, DateTime timerTime) {
    int milliseconds = timerTime.difference(now).inMilliseconds;
    return milliseconds;
  }

  static int getMillisecondsToAlarm(DateTime now, DateTime alarmTime) {
    if (alarmTime.isBefore(now)) {
      alarmTime = alarmTime.add(const Duration(days: 1));
    }

    int milliseconds = alarmTime.difference(now).inMilliseconds;
    return milliseconds;
  }

  static int getMinutesToAlarm(DateTime now, DateTime alarmTime) {
    if (alarmTime.isBefore(now)) {
      alarmTime = alarmTime.add(const Duration(days: 1));
    }

    int minutes = alarmTime.difference(now).inMinutes;
    return minutes;
  }

  static String formatMilliseconds(int milliseconds) {
    final Duration duration = Duration(milliseconds: milliseconds);
    final int seconds = duration.inSeconds;
    final int minutes = duration.inMinutes;
    final int hours = duration.inHours;

    if (seconds < 10) {
      return '$seconds';
    } else if (seconds < 60) {
      return '$seconds';
    } else if (minutes < 10) {
      return "$minutes:${seconds % 60 < 10 ? '0' : ''}${seconds % 60}";
    } else if (minutes < 60) {
      return "$minutes:${seconds % 60 < 10 ? '0' : ''}${seconds % 60}";
    } else if (hours < 10) {
      return "$hours:${minutes % 60 < 10 ? '0' : ''}${minutes % 60}:${seconds % 60 < 10 ? '0' : ''}${seconds % 60}";
    } else {
      return "$hours:${minutes % 60 < 10 ? '0' : ''}${minutes % 60}:${seconds % 60 < 10 ? '0' : ''}${seconds % 60}";
    }
  }

  static List<String> convertTo12HourFormat(String time) {
    int hour = int.parse(time.substring(0, 2));
    String minute = time.substring(3);
    String period = hour >= 12 ? 'PM' : 'AM';
    hour = hour % 12;
    if (hour == 0) {
      hour = 12;
    }

    return ['$hour:$minute', period];
  }

  static List<String> split24HourFormat(String time) {
    String hour = time.substring(0, 2);
    String minute = time.substring(3);
    return ['$hour:$minute', ''];
  }

  static String getFormattedDate(DateTime now) {
    final formattedDate = DateFormat('EEE, MMMM d').format(now);
    int day = now.day;
    String daySuffix = '';
    if (day >= 11 && day <= 13) {
      daySuffix = 'th';
    }
    else{
      switch (day % 10) {
        case 1:
          daySuffix = 'st';
          break;
        case 2:
          daySuffix = 'nd';
          break;
        case 3:
          daySuffix = 'rd';
          break;
        default:
          daySuffix = 'th';
      }
    }

    return '$formattedDate$daySuffix';
  }

  static GeoPoint latLngToGeoPoint(LatLng latLng) {
    return GeoPoint(latLng.latitude, latLng.longitude);
  }

  static LatLng geoPointToLatLng(GeoPoint geoPoint) {
    return LatLng(geoPoint.latitude, geoPoint.longitude);
  }

  static String geoPointToString(GeoPoint geoPoint) {
    return '${geoPoint.latitude},${geoPoint.longitude}';
  }

  static LatLng stringToLatLng(String loc) {
    List<String> latLng = loc.split(',');
    return LatLng(double.parse(latLng[0]), double.parse(latLng[1]));
  }

  static GeoPoint stringToGeoPoint(String string) {
    List<String> latLng = string.split(',');
    return GeoPoint(double.parse(latLng[0]), double.parse(latLng[1]));
  }

  static bool isWithinRadius(LatLng source, LatLng destination, double radius) {
    var R = 6371e3;
    var dLat = deg2rad(destination.latitude - source.latitude);
    var dLon = deg2rad(destination.longitude - source.longitude);
    var lat1 = deg2rad(source.latitude);
    var lat2 = deg2rad(destination.latitude);

    var a = sin(dLat / 2) * sin(dLat / 2) +
        sin(dLon / 2) * sin(dLon / 2) * cos(lat1) * cos(lat2);
    var c = 2 * atan2(sqrt(a), sqrt(1 - a));

    var d = R * c;

    return d <= radius;
  }

  static double deg2rad(deg) {
    return deg * (pi / 180);
  }

  // Cache for timeUntilAlarm calculations
  static Map<String, _TimeUntilAlarmCache> _timeUntilAlarmCache = {};

  // Method to clear the time calculation cache
  static void clearTimeUntilAlarmCache() {
    _timeUntilAlarmCache.clear();
  }

  static String timeUntilAlarm(
    TimeOfDay alarmTime,
    List<bool> days, [
    DateTime? alarmDate,
    bool ringOn = false,
    DateTime? nowOverride,
  ]) {
    final now = nowOverride ?? DateTime.now();

    // Create cache key based on alarm parameters
    final alarmDateKey = alarmDate != null
        ? '${alarmDate.year}-${alarmDate.month}-${alarmDate.day}'
        : 'none';
    final cacheKey = '${alarmTime.hour}:${alarmTime.minute}_'
        '${days.join('')}_${alarmDateKey}_$ringOn';

    // Check if we have cached data and if it's still valid (less than 1 minute old)
    if (nowOverride == null && _timeUntilAlarmCache.containsKey(cacheKey)) {
      final cachedData = _timeUntilAlarmCache[cacheKey]!;
      if (now.difference(cachedData.timestamp).inSeconds < 60 &&
          now.isBefore(cachedData.nextAlarmTime)) {
        // Recalculate only the duration from the cached next alarm time
        final duration = cachedData.nextAlarmTime.difference(now);
        return _formatDuration(duration);
      }
    }

    final todayAlarm = DateTime(
      now.year,
      now.month,
      now.day,
      alarmTime.hour,
      alarmTime.minute,
    );

    DateTime nextAlarmTime;

    // Date-specific alarm takes precedence when set in the future (with ringOn
    // or without repeat days), or when marked with ringOn for later today.
    final hasRepeatDays = days.any((day) => day);
    if (alarmDate != null) {
      final dateOnly = DateTime(alarmDate.year, alarmDate.month, alarmDate.day);
      final todayOnly = DateTime(now.year, now.month, now.day);
      if ((dateOnly.isAfter(todayOnly) && (ringOn || !hasRepeatDays)) ||
          (ringOn &&
              dateOnly.isAtSameMomentAs(todayOnly) &&
              now.isBefore(todayAlarm))) {
        nextAlarmTime = DateTime(
          alarmDate.year,
          alarmDate.month,
          alarmDate.day,
          alarmTime.hour,
          alarmTime.minute,
        );

        if (nowOverride == null) {
          _timeUntilAlarmCache[cacheKey] = _TimeUntilAlarmCache(
            nextAlarmTime: nextAlarmTime,
            timestamp: now,
          );
        }

        return _formatDuration(nextAlarmTime.difference(now));
      }
    }

    // Optimized alarm calculation
    final tomorrowAlarm = DateTime(
      now.year,
      now.month,
      now.day + 1,
      alarmTime.hour,
      alarmTime.minute,
    );
    if (days.every((day) => !day)) {
      // One-time alarm
      nextAlarmTime = now.isBefore(todayAlarm) ? todayAlarm : tomorrowAlarm;
    } else if (days.every((day) => day)) {
      // Daily alarm
      nextAlarmTime = now.isBefore(todayAlarm) ? todayAlarm : tomorrowAlarm;
    } else {
      // Weekly alarm - optimized logic
      final currentDayIndex = now.weekday - 1;
      
      if (days[currentDayIndex] && now.isBefore(todayAlarm)) {
        // Today is a repeat day and alarm hasn't passed
        nextAlarmTime = todayAlarm;
      } else {
        // Find next occurrence - improved algorithm
        int daysToAdd = 1;
        bool found = false;

        for (int i = 1; i <= 7; i++) {
          int nextDayIndex = (currentDayIndex + i) % 7;
          if (days[nextDayIndex]) {
            daysToAdd = i;
            found = true;
            break;
          }
        }
        
        if (!found) {
          return 'No upcoming alarms';
        }
        
        nextAlarmTime = DateTime(
          now.year,
          now.month,
          now.day + daysToAdd,
          alarmTime.hour,
          alarmTime.minute,
        );
      }
    }

    // Cache the result when using wall-clock time
    if (nowOverride == null) {
      _timeUntilAlarmCache[cacheKey] = _TimeUntilAlarmCache(
        nextAlarmTime: nextAlarmTime,
        timestamp: now,
      );
    }

    final duration = nextAlarmTime.difference(now);
    return _formatDuration(duration);
  }

  // Optimized duration formatting with caching
  static String _formatDuration(Duration duration) {
    if (duration.inMinutes < 1) {
      return 'less than 1 minute';
    } else if (duration.inHours < 1) {
      final minutes = duration.inMinutes;
      return minutes == 1 ? '$minutes minute' : '$minutes minutes';
    } else if (duration.inHours < 24) {
      final hours = duration.inHours;
      final minutes = duration.inMinutes % 60;
      
      if (minutes == 0) {
        return hours == 1 ? '$hours hour' : '$hours hours';
      } else {
        if (hours == 1) {
        return minutes == 1
            ? '$hours hour $minutes minute'
            : '$hours hour $minutes minutes';
      } else {
          return minutes == 1
              ? '$hours hours $minutes minute'
              : '$hours hours $minutes minutes';
      }
      }
    } else {
      final days = duration.inDays;
      final hours = duration.inHours % 24;
      
      if (hours == 0) {
        return days == 1 ? '$days day' : '$days days';
      } else {
        if (days == 1) {
          return hours == 1
              ? '$days day $hours hour'
              : '$days day $hours hours';
        } else {
          return hours == 1
              ? '$days days $hours hour'
              : '$days days $hours hours';
        }
      }
    }
  }

  static String getRepeatDays(List<bool> days) {
    List dayAbbreviations = [
      'Mon'.tr,
      'Tue'.tr,
      'Wed'.tr,
      'Thur'.tr,
      'Fri'.tr,
      'Sat'.tr,
      'Sun'.tr,
    ];
    int weekdayCount = 0;
    int weekendCount = 0;
    List<String> selectedDays = [];

    for (int i = 0; i < days.length; i++) {
      if (days[i]) {
        if (i < 5) {
          weekdayCount++;
        } else {
          weekendCount++;
        }
        selectedDays.add(dayAbbreviations[i]);
      }
    }

    if (weekdayCount + weekendCount == 7) {
      return 'Everyday'.tr;
    } else if (weekdayCount == 5 && weekendCount == 0) {
      return 'Weekdays'.tr;
    } else if (weekendCount == 2 && weekdayCount == 0) {
      return 'Weekends'.tr;
    } else if (selectedDays.isEmpty) {
      return 'Never'.tr;
    } else {
      return selectedDays.join(', ');
    }
  }

  static int _daysUntilNextOccurrence(
    AlarmModel alarm,
    DateTime currentTime, {
    required bool treatCurrentMinuteAsPassed,
  }) {
    final currentMinutes = currentTime.hour * 60 + currentTime.minute;
    final diff = alarm.minutesSinceMidnight - currentMinutes;
    final canTriggerInCurrentMinute = !treatCurrentMinuteAsPassed;
    final hasRepeatDays = alarm.days.any((day) => day);

    // Date-specific alarms (set via Ring On or an undated repeat-free future
    // alarmDate) take precedence before applying daily/weekly wraparound.
    final parsedDate = tryParseAlarmDate(alarm.alarmDate);
    if (parsedDate != null) {
      final todayUtc = DateTime.utc(
        currentTime.year,
        currentTime.month,
        currentTime.day,
      );
      final alarmDateUtc = DateTime.utc(
        parsedDate.year,
        parsedDate.month,
        parsedDate.day,
      );
      final dateDaysDiff = alarmDateUtc.difference(todayUtc).inDays;

      if (dateDaysDiff > 0 && (alarm.ringOn || !hasRepeatDays)) {
        return dateDaysDiff;
      }

      if (dateDaysDiff == 0 && alarm.ringOn) {
        if (diff > 0 || (diff == 0 && canTriggerInCurrentMinute)) {
          return 0;
        }
      }
    }

    // One-time or daily alarm
    if (!hasRepeatDays || alarm.days.every((day) => day)) {
      if (diff > 0 || (diff == 0 && canTriggerInCurrentMinute)) {
        return 0;
      }
      return 1;
    }

    final currentDay = currentTime.weekday - 1; // Monday is 0
    final dayCount = alarm.days.length;

    // Walk from today through the same weekday next week so an alarm that has
    // already passed today advances to its next enabled repeat day.
    for (int i = 0; i <= dayCount; i++) {
      final dayIndex = (currentDay + i) % dayCount;
      if (alarm.days[dayIndex]) {
        final candidate = i * Duration.minutesPerDay + diff;
        if (candidate > 0 || (candidate == 0 && canTriggerInCurrentMinute)) {
          return i;
        }
      }
    }

    return 1;
  }

  static tz.TZDateTime _applyMemberOffsetTz(
    tz.TZDateTime base,
    AlarmModel alarm,
  ) {
    if (alarm.memberOffsetMinutes == 0) return base;
    final delta = Duration(minutes: alarm.memberOffsetMinutes);
    return alarm.memberOffsetBefore ? base.subtract(delta) : base.add(delta);
  }

  static DateTime _applyMemberOffsetLocal(DateTime base, AlarmModel alarm) {
    if (alarm.memberOffsetMinutes == 0) return base;
    final delta = Duration(minutes: alarm.memberOffsetMinutes);
    return alarm.memberOffsetBefore ? base.subtract(delta) : base.add(delta);
  }

  static ({int hour, int minute, String? dateRaw})? _parseTargetScheduleBase(
    AlarmModel alarm,
  ) {
    if (!alarm.isTimezoneEnabled || alarm.timezoneId.isEmpty) {
      return null;
    }
    final useMainBase =
        alarm.memberOffsetMinutes != 0 && alarm.mainTargetAlarmTime != null;
    final raw = useMainBase
        ? alarm.mainTargetAlarmTime!
        : (alarm.targetAlarmTime ?? '');
    final parsed = TimezoneUtils.parseTargetTimeOfDay(raw);
    if (parsed == null) {
      return null;
    }
    final dateRaw = useMainBase
        ? (alarm.mainTargetAlarmDate ?? alarm.targetAlarmDate)
        : alarm.targetAlarmDate;
    return (hour: parsed.hour, minute: parsed.minute, dateRaw: dateRaw);
  }

  static tz.TZDateTime _truncateTzToMinute(
    tz.Location location,
    tz.TZDateTime instant,
  ) {
    final truncatedMs = instant.millisecondsSinceEpoch -
        (instant.second * 1000) -
        instant.millisecond;
    return tz.TZDateTime.fromMillisecondsSinceEpoch(location, truncatedMs);
  }

  static DateTime _truncateLocalToMinute(DateTime instant) {
    final truncatedMs = instant.millisecondsSinceEpoch -
        (instant.second * 1000) -
        instant.millisecond;
    return DateTime.fromMillisecondsSinceEpoch(
      truncatedMs,
      isUtc: instant.isUtc,
    );
  }

  static tz.TZDateTime _toTargetTzNow(
    tz.Location targetLocation,
    DateTime currentTime, {
    String? localTimezoneId,
    bool interpretAsWallClock = false,
  }) {
    if (interpretAsWallClock &&
        localTimezoneId != null &&
        localTimezoneId.isNotEmpty) {
      final localLocation = tz.getLocation(localTimezoneId);
      final localNow = tz.TZDateTime(
        localLocation,
        currentTime.year,
        currentTime.month,
        currentTime.day,
        currentTime.hour,
        currentTime.minute,
        currentTime.second,
        currentTime.millisecond,
      );
      return tz.TZDateTime.from(localNow, targetLocation);
    }
    return tz.TZDateTime.fromMillisecondsSinceEpoch(
      targetLocation,
      currentTime.millisecondsSinceEpoch,
    );
  }

  static tz.TZDateTime _nextTargetZoneOccurrence(
    AlarmModel alarm,
    tz.Location targetLocation,
    tz.TZDateTime targetNow,
    int hour,
    int minute, {
    String? targetDateRaw,
    required bool treatCurrentMinuteAsPassed,
  }) {
    final targetNowMinute = _truncateTzToMinute(targetLocation, targetNow);
    bool isEligible(tz.TZDateTime candidate) => treatCurrentMinuteAsPassed
        ? candidate.isAfter(targetNowMinute)
        : !candidate.isBefore(targetNowMinute);

    final targetToday = DateTime(
      targetNow.year,
      targetNow.month,
      targetNow.day,
    );
    final hasRepeatDays = alarm.days.any((day) => day);
    final parsedTargetDate =
        tryParseAlarmDate(targetDateRaw ?? alarm.targetAlarmDate ?? '');

    if (parsedTargetDate != null) {
      final targetDateUtc = DateTime.utc(
        parsedTargetDate.year,
        parsedTargetDate.month,
        parsedTargetDate.day,
      );
      final targetTodayUtc = DateTime.utc(
        targetToday.year,
        targetToday.month,
        targetToday.day,
      );
      final dateDaysDiff = targetDateUtc.difference(targetTodayUtc).inDays;
      final hasExplicitOffsetInstant = alarm.targetShiftedInstant != null &&
          (alarm.mainTargetAlarmTime == null ||
              alarm.mainTargetAlarmTime!.isEmpty);
      final shiftedDated = hasExplicitOffsetInstant
          ? tz.TZDateTime.fromMillisecondsSinceEpoch(
              targetLocation,
              alarm.targetShiftedInstant!.millisecondsSinceEpoch,
            )
          : _applyMemberOffsetTz(
              tz.TZDateTime(
                targetLocation,
                parsedTargetDate.year,
                parsedTargetDate.month,
                parsedTargetDate.day,
                hour,
                minute,
              ),
              alarm,
            );
      if ((dateDaysDiff > 0 && (alarm.ringOn || !hasRepeatDays)) ||
          alarm.ringOn) {
        if (isEligible(shiftedDated)) {
          return shiftedDated;
        }
      }
    }

    final dayCount = alarm.days.length;
    final maxDayShift = alarm.memberOffsetMinutes > 0
        ? (alarm.memberOffsetMinutes + 1439) ~/ 1440 + 1
        : 0;
    final startOffset = (alarm.memberOffsetMinutes > 0 && !alarm.memberOffsetBefore)
        ? -maxDayShift
        : 0;
    final endOffset = (alarm.memberOffsetMinutes > 0 && alarm.memberOffsetBefore)
        ? dayCount + maxDayShift
        : dayCount + 1;

    if (!hasRepeatDays || alarm.days.every((day) => day)) {
      for (int offset = startOffset; offset <= 2 + maxDayShift; offset++) {
        final candidate = _applyMemberOffsetTz(
          tz.TZDateTime(
            targetLocation,
            targetToday.year,
            targetToday.month,
            targetToday.day + offset,
            hour,
            minute,
          ),
          alarm,
        );
        if (isEligible(candidate)) {
          return candidate;
        }
      }
    }

    for (int i = startOffset; i <= endOffset; i++) {
      final candidateDate = DateTime(
        targetToday.year,
        targetToday.month,
        targetToday.day + i,
      );
      final dayIndex = candidateDate.weekday - 1;
      if (dayIndex >= 0 && dayIndex < dayCount && alarm.days[dayIndex]) {
        final candidate = _applyMemberOffsetTz(
          tz.TZDateTime(
            targetLocation,
            candidateDate.year,
            candidateDate.month,
            candidateDate.day,
            hour,
            minute,
          ),
          alarm,
        );
        if (isEligible(candidate)) {
          return candidate;
        }
      }
    }

    return _applyMemberOffsetTz(
      tz.TZDateTime(
        targetLocation,
        targetToday.year,
        targetToday.month,
        targetToday.day + 1,
        hour,
        minute,
      ),
      alarm,
    );
  }

  static DateTime _nextLocalOccurrenceDateTime(
    AlarmModel alarm,
    DateTime currentTime, {
    required bool treatCurrentMinuteAsPassed,
    String? localTimezoneId,
    bool interpretNowAsWallClock = false,
  }) {
    if (alarm.memberOffsetMinutes != 0 &&
        alarm.mainAlarmTime != null &&
        alarm.mainAlarmTime!.isNotEmpty) {
      final mainTime = stringToTimeOfDay(alarm.mainAlarmTime!);
      final hasLocalTz =
          localTimezoneId != null && localTimezoneId.isNotEmpty;
      final DateTime nowMinute;
      final DateTime referenceDate;
      if (hasLocalTz) {
        final localLocation = tz.getLocation(localTimezoneId);
        if (interpretNowAsWallClock) {
          nowMinute = tz.TZDateTime(
            localLocation,
            currentTime.year,
            currentTime.month,
            currentTime.day,
            currentTime.hour,
            currentTime.minute,
          );
        } else {
          nowMinute = _truncateTzToMinute(
            localLocation,
            tz.TZDateTime.fromMillisecondsSinceEpoch(
              localLocation,
              currentTime.millisecondsSinceEpoch,
            ),
          );
        }
        referenceDate = nowMinute;
      } else {
        nowMinute = interpretNowAsWallClock
            ? DateTime(
                currentTime.year,
                currentTime.month,
                currentTime.day,
                currentTime.hour,
                currentTime.minute,
              )
            : _truncateLocalToMinute(currentTime);
        referenceDate = nowMinute;
      }
      bool isEligible(DateTime candidate) => treatCurrentMinuteAsPassed
          ? candidate.isAfter(nowMinute)
          : !candidate.isBefore(nowMinute);

      DateTime buildLocal(int year, int month, int day) {
        if (hasLocalTz) {
          return tz.TZDateTime(
            tz.getLocation(localTimezoneId),
            year,
            month,
            day,
            mainTime.hour,
            mainTime.minute,
          );
        }
        return DateTime(year, month, day, mainTime.hour, mainTime.minute);
      }

      final hasRepeatDays = alarm.days.any((day) => day);
      final parsedDate = tryParseAlarmDate(alarm.alarmDate);
      if (parsedDate != null) {
        final todayUtc = DateTime.utc(
          referenceDate.year,
          referenceDate.month,
          referenceDate.day,
        );
        // For local shared-alarm dated overrides, alarmDate and alarmTime already
        // hold the member's shifted effective date and wall-clock time.
        final datedHour = alarm.minutesSinceMidnight >= 0
            ? alarm.minutesSinceMidnight ~/ 60
            : mainTime.hour;
        final datedMinute = alarm.minutesSinceMidnight >= 0
            ? alarm.minutesSinceMidnight % 60
            : mainTime.minute;
        var datedOccurrence = hasLocalTz
            ? tz.TZDateTime(
                tz.getLocation(localTimezoneId),
                parsedDate.year,
                parsedDate.month,
                parsedDate.day,
                datedHour,
                datedMinute,
              )
            : DateTime(
                parsedDate.year,
                parsedDate.month,
                parsedDate.day,
                datedHour,
                datedMinute,
              );
        final unshiftedLocalDatedBase = alarm.memberOffsetMinutes != 0 &&
            alarm.mainAlarmDate != null &&
            alarm.mainAlarmDate!.isNotEmpty &&
            alarm.alarmDate == alarm.mainAlarmDate &&
            alarm.alarmTime == alarm.mainAlarmTime!;
        if (unshiftedLocalDatedBase) {
          datedOccurrence = _applyMemberOffsetLocal(datedOccurrence, alarm);
        }
        final datedDayUtc = DateTime.utc(
          datedOccurrence.year,
          datedOccurrence.month,
          datedOccurrence.day,
        );
        final effectiveDateDaysDiff = datedDayUtc.difference(todayUtc).inDays;
        if ((effectiveDateDaysDiff > 0 && (alarm.ringOn || !hasRepeatDays)) ||
            alarm.ringOn) {
          if (isEligible(datedOccurrence)) {
            return datedOccurrence;
          }
        }
      }

      final maxDayShift = alarm.memberOffsetMinutes > 0
          ? (alarm.memberOffsetMinutes + 1439) ~/ 1440 + 1
          : 0;
      final startOffset =
          (alarm.memberOffsetMinutes > 0 && !alarm.memberOffsetBefore)
              ? -maxDayShift
              : 0;
      final dayCount = alarm.days.length;
      final endOffset =
          (alarm.memberOffsetMinutes > 0 && alarm.memberOffsetBefore)
              ? dayCount + maxDayShift
              : dayCount + 1;

      if (!hasRepeatDays || alarm.days.every((day) => day)) {
        for (int offset = startOffset; offset <= 2 + maxDayShift; offset++) {
          final shifted = _applyMemberOffsetLocal(
            buildLocal(
              referenceDate.year,
              referenceDate.month,
              referenceDate.day + offset,
            ),
            alarm,
          );
          if (isEligible(shifted)) {
            return shifted;
          }
        }
      }

      for (int i = startOffset; i <= endOffset; i++) {
        final candidateDate = DateTime(
          referenceDate.year,
          referenceDate.month,
          referenceDate.day + i,
        );
        final dayIndex = candidateDate.weekday - 1;
        if (dayIndex >= 0 && dayIndex < dayCount && alarm.days[dayIndex]) {
          final shifted = _applyMemberOffsetLocal(
            buildLocal(
              candidateDate.year,
              candidateDate.month,
              candidateDate.day,
            ),
            alarm,
          );
          if (isEligible(shifted)) {
            return shifted;
          }
        }
      }
    }

    final localNow = (localTimezoneId != null &&
            localTimezoneId.isNotEmpty &&
            !interpretNowAsWallClock)
        ? tz.TZDateTime.fromMillisecondsSinceEpoch(
            tz.getLocation(localTimezoneId),
            currentTime.millisecondsSinceEpoch,
          )
        : currentTime;
    final daysUntil = _daysUntilNextOccurrence(
      alarm,
      localNow,
      treatCurrentMinuteAsPassed: treatCurrentMinuteAsPassed,
    );
    final normalizedMinutes =
        alarm.minutesSinceMidnight >= 0 ? alarm.minutesSinceMidnight : 0;
    if (localTimezoneId != null && localTimezoneId.isNotEmpty) {
      return tz.TZDateTime(
        tz.getLocation(localTimezoneId),
        localNow.year,
        localNow.month,
        localNow.day + daysUntil,
        normalizedMinutes ~/ 60,
        normalizedMinutes % 60,
      );
    }
    return DateTime(
      localNow.year,
      localNow.month,
      localNow.day + daysUntil,
      normalizedMinutes ~/ 60,
      normalizedMinutes % 60,
    );
  }

  /// Returns the number of minutes until [alarm] next rings relative to [now].
  ///
  /// When [treatCurrentMinuteAsPassed] is `true`, an alarm matching the current
  /// minute is deferred to its next occurrence instead of returning `0`.
  static int getMinutesUntilNextOccurrence(
    AlarmModel alarm, {
    DateTime? now,
    bool treatCurrentMinuteAsPassed = false,
    String? localTimezoneId,
  }) {
    final currentTime = now ?? DateTime.now();
    final interpretAsWallClock =
        now != null && now is! tz.TZDateTime && !now.isUtc;
    return _getMinutesUntilNextOccurrence(
      alarm,
      currentTime: currentTime,
      interpretAsWallClock: interpretAsWallClock,
      treatCurrentMinuteAsPassed: treatCurrentMinuteAsPassed,
      localTimezoneId: localTimezoneId,
    );
  }

  static int _getMinutesUntilNextOccurrence(
    AlarmModel alarm, {
    required DateTime currentTime,
    required bool interpretAsWallClock,
    bool treatCurrentMinuteAsPassed = false,
    String? localTimezoneId,
  }) {
    final targetBase = _parseTargetScheduleBase(alarm);
    if (targetBase != null) {
      try {
        TimezoneUtils.ensureInitialized();
        final targetLocation = tz.getLocation(alarm.timezoneId);
        final targetNow = _toTargetTzNow(
          targetLocation,
          currentTime,
          localTimezoneId: localTimezoneId,
          interpretAsWallClock: interpretAsWallClock,
        );
        final nextTarget = _nextTargetZoneOccurrence(
          alarm,
          targetLocation,
          targetNow,
          targetBase.hour,
          targetBase.minute,
          targetDateRaw: targetBase.dateRaw,
          treatCurrentMinuteAsPassed: treatCurrentMinuteAsPassed,
        );
        final targetNowMinute = _truncateTzToMinute(targetLocation, targetNow);
        return nextTarget.difference(targetNowMinute).inMinutes;
      } catch (e) {
        debugPrint('Error resolving target-zone minutes for alarm: $e');
      }
    }

    if (localTimezoneId != null && localTimezoneId.isNotEmpty) {
      TimezoneUtils.ensureInitialized();
    }
    final localOccurrence = _nextLocalOccurrenceDateTime(
      alarm,
      currentTime,
      treatCurrentMinuteAsPassed: treatCurrentMinuteAsPassed,
      localTimezoneId: localTimezoneId,
      interpretNowAsWallClock: interpretAsWallClock,
    );
    final DateTime localNowMinute;
    if (localTimezoneId != null && localTimezoneId.isNotEmpty) {
      final localLocation = tz.getLocation(localTimezoneId);
      localNowMinute = interpretAsWallClock
          ? tz.TZDateTime(
              localLocation,
              currentTime.year,
              currentTime.month,
              currentTime.day,
              currentTime.hour,
              currentTime.minute,
            )
          : _truncateTzToMinute(
              localLocation,
              tz.TZDateTime.fromMillisecondsSinceEpoch(
                localLocation,
                currentTime.millisecondsSinceEpoch,
              ),
            );
    } else {
      localNowMinute = interpretAsWallClock
          ? DateTime(
              currentTime.year,
              currentTime.month,
              currentTime.day,
              currentTime.hour,
              currentTime.minute,
            )
          : _truncateLocalToMinute(currentTime);
    }
    return localOccurrence.difference(localNowMinute).inMinutes;
  }

  /// Returns the local [DateTime] of [alarm]'s next scheduled occurrence.
  static DateTime getNextOccurrenceDateTime(
    AlarmModel alarm, {
    DateTime? now,
    bool treatCurrentMinuteAsPassed = false,
    String? localTimezoneId,
  }) {
    final currentTime = now ?? DateTime.now();
    final interpretAsWallClock =
        now != null && now is! tz.TZDateTime && !now.isUtc;
    return _getNextOccurrenceDateTime(
      alarm,
      currentTime: currentTime,
      interpretAsWallClock: interpretAsWallClock,
      treatCurrentMinuteAsPassed: treatCurrentMinuteAsPassed,
      localTimezoneId: localTimezoneId,
    );
  }

  static DateTime _getNextOccurrenceDateTime(
    AlarmModel alarm, {
    required DateTime currentTime,
    required bool interpretAsWallClock,
    bool treatCurrentMinuteAsPassed = false,
    String? localTimezoneId,
  }) {
    final targetBase = _parseTargetScheduleBase(alarm);
    if (targetBase != null) {
      try {
        TimezoneUtils.ensureInitialized();
        final targetLocation = tz.getLocation(alarm.timezoneId);
        final targetNow = _toTargetTzNow(
          targetLocation,
          currentTime,
          localTimezoneId: localTimezoneId,
          interpretAsWallClock: interpretAsWallClock,
        );
        final nextTarget = _nextTargetZoneOccurrence(
          alarm,
          targetLocation,
          targetNow,
          targetBase.hour,
          targetBase.minute,
          targetDateRaw: targetBase.dateRaw,
          treatCurrentMinuteAsPassed: treatCurrentMinuteAsPassed,
        );
        if (localTimezoneId != null && localTimezoneId.isNotEmpty) {
          final localLocation = tz.getLocation(localTimezoneId);
          return tz.TZDateTime.from(nextTarget, localLocation);
        }
        return DateTime.fromMillisecondsSinceEpoch(
          nextTarget.millisecondsSinceEpoch,
        );
      } catch (e) {
        debugPrint('Error resolving target-zone next occurrence: $e');
      }
    }

    if (localTimezoneId != null && localTimezoneId.isNotEmpty) {
      TimezoneUtils.ensureInitialized();
    }
    final resolved = _nextLocalOccurrenceDateTime(
      alarm,
      currentTime,
      treatCurrentMinuteAsPassed: treatCurrentMinuteAsPassed,
      localTimezoneId: localTimezoneId,
      interpretNowAsWallClock: interpretAsWallClock,
    );
    if (resolved is tz.TZDateTime) {
      return resolved;
    }
    return DateTime(
      resolved.year,
      resolved.month,
      resolved.day,
      resolved.hour,
      resolved.minute,
    );
  }

  /// Returns the formatted countdown string until [alarm]'s next occurrence.
  ///
  /// Uses [getNextOccurrenceDateTime] so the countdown always matches the
  /// occurrence selected for sorting and native scheduling.
  static String timeUntilNextOccurrence(
    AlarmModel alarm, {
    DateTime? now,
    bool treatCurrentMinuteAsPassed = false,
    String? localTimezoneId,
  }) {
    final currentTime = now ?? DateTime.now();
    final interpretAsWallClock =
        now != null && now is! tz.TZDateTime && !now.isUtc;
    if (localTimezoneId != null && localTimezoneId.isNotEmpty) {
      final mins = _getMinutesUntilNextOccurrence(
        alarm,
        currentTime: currentTime,
        interpretAsWallClock: interpretAsWallClock,
        treatCurrentMinuteAsPassed: treatCurrentMinuteAsPassed,
        localTimezoneId: localTimezoneId,
      );
      return _formatDuration(
        mins < 0 ? Duration.zero : Duration(minutes: mins),
      );
    }
    final nextOccurrence = _getNextOccurrenceDateTime(
      alarm,
      currentTime: currentTime,
      interpretAsWallClock: interpretAsWallClock,
      treatCurrentMinuteAsPassed: treatCurrentMinuteAsPassed,
    );
    final difference = nextOccurrence.difference(currentTime);
    return _formatDuration(
      difference.isNegative ? Duration.zero : difference,
    );
  }

  /// Verifies that a native-fired alarm timestamp belongs to an actual
  /// occurrence of [alarm] so stale pre-reboot weekday caches never fire early.
  static bool isScheduledTriggerValid(
    AlarmModel alarm, {
    required int scheduledTriggerAtMs,
    Duration tolerance = const Duration(minutes: 5),
    bool requireEnabled = true,
  }) {
    if (scheduledTriggerAtMs <= 0 ||
        (requireEnabled && !alarm.isEnabled) ||
        alarm.minutesSinceMidnight < 0) {
      return false;
    }
    final scheduledAt = DateTime.fromMillisecondsSinceEpoch(scheduledTriggerAtMs);
    final expected = getNextOccurrenceDateTime(
      alarm,
      now: scheduledAt.subtract(tolerance),
      treatCurrentMinuteAsPassed: false,
    );
    return (expected.difference(scheduledAt)).abs() <= tolerance;
  }

  static int? _minutesSinceRecentOccurrence(
    AlarmModel alarm,
    DateTime currentTime, {
    int maxLookbackMinutes = 60,
    String? localTimezoneId,
  }) {
    if (alarm.minutesSinceMidnight < 0) {
      return null;
    }

    final targetBase = _parseTargetScheduleBase(alarm);
    if (targetBase != null) {
      try {
        TimezoneUtils.ensureInitialized();
        final targetLocation = tz.getLocation(alarm.timezoneId);
        final targetNow = _toTargetTzNow(
          targetLocation,
          currentTime,
          localTimezoneId: localTimezoneId,
        );
        final hasRepeatDays = alarm.days.any((day) => day);
        final parsedTargetDate = tryParseAlarmDate(
          targetBase.dateRaw ?? alarm.targetAlarmDate ?? '',
        );
        if (alarm.targetShiftedInstant != null &&
            (alarm.mainTargetAlarmTime == null ||
                alarm.mainTargetAlarmTime!.isEmpty) &&
            parsedTargetDate != null &&
            (alarm.ringOn || !hasRepeatDays)) {
          final explicitInstant = tz.TZDateTime.fromMillisecondsSinceEpoch(
            targetLocation,
            alarm.targetShiftedInstant!.millisecondsSinceEpoch,
          );
          if (!targetNow.isBefore(explicitInstant)) {
            final elapsed = targetNow.difference(explicitInstant).inMinutes;
            if (elapsed <= maxLookbackMinutes) {
              return elapsed;
            }
          }
          return null;
        }

        final scanDays = alarm.memberOffsetMinutes > 0
            ? ((alarm.memberOffsetMinutes + 1439) ~/ 1440 + 1).clamp(2, 7)
            : 2;
        for (int dayOffset = -scanDays; dayOffset <= scanDays; dayOffset++) {
          final candidateDate = DateTime(
            targetNow.year,
            targetNow.month,
            targetNow.day - dayOffset,
          );
          final baseOccurrence = tz.TZDateTime(
            targetLocation,
            candidateDate.year,
            candidateDate.month,
            candidateDate.day,
            targetBase.hour,
            targetBase.minute,
          );
          final candidateOccurrence =
              _applyMemberOffsetTz(baseOccurrence, alarm);
          if (targetNow.isBefore(candidateOccurrence)) {
            continue;
          }
          final elapsed = targetNow.difference(candidateOccurrence).inMinutes;
          if (elapsed > maxLookbackMinutes) {
            continue;
          }

          bool isRingOnDateMatch = false;
          if (parsedTargetDate != null) {
            final candidateUtc = DateTime.utc(
              candidateDate.year,
              candidateDate.month,
              candidateDate.day,
            );
            final parsedUtc = DateTime.utc(
              parsedTargetDate.year,
              parsedTargetDate.month,
              parsedTargetDate.day,
            );
            if ((alarm.ringOn || !hasRepeatDays) &&
                parsedUtc.isAfter(candidateUtc)) {
              continue;
            }
            isRingOnDateMatch = alarm.ringOn && candidateUtc == parsedUtc;
          }

          if (hasRepeatDays && !isRingOnDateMatch) {
            final dayIndex = candidateDate.weekday - 1;
            if (dayIndex < 0 ||
                dayIndex >= alarm.days.length ||
                !alarm.days[dayIndex]) {
              continue;
            }
          }

          return elapsed;
        }
        return null;
      } catch (e) {
        debugPrint('Error checking recent target-zone occurrence: $e');
      }
    }

    final hasRepeatDays = alarm.days.any((day) => day);
    final parsedDate = tryParseAlarmDate(alarm.alarmDate);
    final useMainLocal = alarm.memberOffsetMinutes != 0 &&
        alarm.mainAlarmTime != null &&
        alarm.mainAlarmTime!.isNotEmpty;

    if (parsedDate != null && (alarm.ringOn || !hasRepeatDays)) {
      final datedHour = alarm.minutesSinceMidnight >= 0
          ? alarm.minutesSinceMidnight ~/ 60
          : 0;
      final datedMinute = alarm.minutesSinceMidnight >= 0
          ? alarm.minutesSinceMidnight % 60
          : 0;
      var datedOccurrence = DateTime(
        parsedDate.year,
        parsedDate.month,
        parsedDate.day,
        datedHour,
        datedMinute,
      );
      final unshiftedLocalDatedBase = useMainLocal &&
          alarm.mainAlarmDate != null &&
          alarm.mainAlarmDate!.isNotEmpty &&
          alarm.alarmDate == alarm.mainAlarmDate &&
          alarm.alarmTime == alarm.mainAlarmTime!;
      if (unshiftedLocalDatedBase) {
        datedOccurrence = _applyMemberOffsetLocal(datedOccurrence, alarm);
      }
      if (!currentTime.isBefore(datedOccurrence)) {
        final elapsed = currentTime.difference(datedOccurrence).inMinutes;
        if (elapsed <= maxLookbackMinutes) {
          return elapsed;
        }
      }
    }

    final baseLocalTime = useMainLocal
        ? stringToTimeOfDay(alarm.mainAlarmTime!)
        : TimeOfDay(
            hour: alarm.minutesSinceMidnight >= 0
                ? alarm.minutesSinceMidnight ~/ 60
                : 0,
            minute: alarm.minutesSinceMidnight >= 0
                ? alarm.minutesSinceMidnight % 60
                : 0,
          );

    final scanDays = alarm.memberOffsetMinutes > 0
        ? ((alarm.memberOffsetMinutes + 1439) ~/ 1440 + 1).clamp(2, 7)
        : 2;
    for (int dayOffset = -scanDays; dayOffset <= scanDays; dayOffset++) {
      final candidateDate = DateTime(
        currentTime.year,
        currentTime.month,
        currentTime.day - dayOffset,
      );
      final baseOccurrence = DateTime(
        candidateDate.year,
        candidateDate.month,
        candidateDate.day,
        baseLocalTime.hour,
        baseLocalTime.minute,
      );
      final candidateOccurrence =
          _applyMemberOffsetLocal(baseOccurrence, alarm);
      if (currentTime.isBefore(candidateOccurrence)) {
        continue;
      }
      final elapsed = currentTime.difference(candidateOccurrence).inMinutes;
      if (elapsed > maxLookbackMinutes) {
        continue;
      }

      bool isRingOnDateMatch = false;
      if (parsedDate != null) {
        final effectiveCandidateUtc = DateTime.utc(
          candidateOccurrence.year,
          candidateOccurrence.month,
          candidateOccurrence.day,
        );
        final parsedUtc = DateTime.utc(
          parsedDate.year,
          parsedDate.month,
          parsedDate.day,
        );
        if ((alarm.ringOn || !hasRepeatDays) &&
            parsedUtc.isAfter(effectiveCandidateUtc)) {
          continue;
        }
        isRingOnDateMatch = alarm.ringOn && effectiveCandidateUtc == parsedUtc;
      }

      if (hasRepeatDays && !isRingOnDateMatch) {
        final dayIndex = candidateDate.weekday - 1;
        if (dayIndex >= alarm.days.length || !alarm.days[dayIndex]) {
          continue;
        }
      }

      return elapsed;
    }

    return null;
  }

  static List<String> _canonicalOffsetDetails(List<Map>? offsetDetails) {
    if (offsetDetails == null || offsetDetails.isEmpty) {
      return const [];
    }
    final normalized = <String>[];
    for (final entry in offsetDetails) {
      if (entry.isEmpty) continue;
      final userId = entry['userId']?.toString() ?? '';
      if (userId.isEmpty &&
          !entry.containsKey('offsetDuration') &&
          !entry.containsKey('offsettedTime') &&
          !entry.containsKey('isOffsetBefore')) {
        continue;
      }
      final duration = entry['offsetDuration'] is num
          ? (entry['offsetDuration'] as num).toInt()
          : 0;
      final isBefore = TimezoneUtils.parseIsOffsetBefore(
        entry['isOffsetBefore'],
      );
      final offsettedTime = entry['offsettedTime']?.toString() ?? '';
      normalized.add('$userId|$duration|$isBefore|$offsettedTime');
    }
    normalized.sort();
    return normalized;
  }

  static String scheduleRevisionKey(
    AlarmModel alarm, {
    bool includeMemberOffsets = true,
  }) {
    final daysMask = alarm.days.map((d) => d ? '1' : '0').join();
    final offsets = (includeMemberOffsets && alarm.isSharedAlarmEnabled)
        ? _canonicalOffsetDetails(alarm.offsetDetails).join(';')
        : '';
    final effectiveMainTime =
        (alarm.mainAlarmTime != null && alarm.mainAlarmTime!.isNotEmpty)
            ? alarm.mainAlarmTime!
            : (alarm.isSharedAlarmEnabled ? alarm.alarmTime : '');
    final effectiveMainDate =
        (alarm.mainAlarmDate != null && alarm.mainAlarmDate!.isNotEmpty)
            ? alarm.mainAlarmDate!
            : alarm.alarmDate;
    final effectiveAlarmTime = (!includeMemberOffsets &&
            alarm.memberOffsetMinutes != 0 &&
            effectiveMainTime.isNotEmpty)
        ? effectiveMainTime
        : alarm.alarmTime;
    final parsedEffectiveMainTime = (!includeMemberOffsets &&
            alarm.memberOffsetMinutes != 0 &&
            effectiveMainTime.isNotEmpty)
        ? TimezoneUtils.parseTargetTimeOfDay(effectiveMainTime)
        : null;
    final effectiveAlarmMinutes = parsedEffectiveMainTime != null
        ? timeOfDayToInt(parsedEffectiveMainTime)
        : alarm.minutesSinceMidnight;
    final effectiveAlarmDate = (!includeMemberOffsets &&
            alarm.memberOffsetMinutes != 0)
        ? effectiveMainDate
        : alarm.alarmDate;
    final effectiveRingOn = includeMemberOffsets
        ? alarm.ringOn
        : (alarm.mainRingOn ?? alarm.ringOn);
    final effectiveTargetTime = includeMemberOffsets
        ? (alarm.targetAlarmTime ?? '')
        : (alarm.mainTargetAlarmTime ?? alarm.targetAlarmTime ?? '');
    final effectiveTargetDate = includeMemberOffsets
        ? (alarm.targetAlarmDate ?? '')
        : (alarm.mainTargetAlarmDate ?? alarm.targetAlarmDate ?? '');
    return [
      effectiveAlarmTime,
      effectiveAlarmMinutes,
      effectiveAlarmDate,
      effectiveRingOn,
      alarm.isSharedAlarmEnabled,
      alarm.isTimezoneEnabled,
      alarm.timezoneId,
      alarm.targetTimezoneOffset,
      effectiveTargetTime,
      effectiveTargetDate,
      effectiveMainTime,
      daysMask,
      if (includeMemberOffsets) offsets,
    ].join('|');
  }

  /// Returns whether [a] and [b] represent the same schedule-defining fields
  /// (including timezone settings and all shared-member offsets) so deferred
  /// retries and stale-refresh guards never overwrite newer edits.
  static bool hasMatchingAlarmSchedule(AlarmModel a, AlarmModel b) {
    if (a.alarmTime != b.alarmTime ||
        a.minutesSinceMidnight != b.minutesSinceMidnight ||
        a.alarmDate != b.alarmDate ||
        a.ringOn != b.ringOn ||
        a.isSharedAlarmEnabled != b.isSharedAlarmEnabled ||
        a.isTimezoneEnabled != b.isTimezoneEnabled ||
        a.timezoneId != b.timezoneId ||
        a.targetTimezoneOffset != b.targetTimezoneOffset ||
        (a.targetAlarmTime ?? '') != (b.targetAlarmTime ?? '') ||
        (a.targetAlarmDate ?? '') != (b.targetAlarmDate ?? '') ||
        (a.mainAlarmTime ?? '') != (b.mainAlarmTime ?? '') ||
        a.days.length != b.days.length) {
      return false;
    }
    for (int i = 0; i < a.days.length; i++) {
      if (a.days[i] != b.days[i]) {
        return false;
      }
    }
    if (a.isSharedAlarmEnabled) {
      final aOffsets = _canonicalOffsetDetails(a.offsetDetails);
      final bOffsets = _canonicalOffsetDetails(b.offsetDetails);
      if (aOffsets.length != bOffsets.length) {
        return false;
      }
      for (int i = 0; i < aOffsets.length; i++) {
        if (aOffsets[i] != bOffsets[i]) {
          return false;
        }
      }
    }
    return true;
  }

  /// Selects the next scheduled alarm ([wantNextAlarm] = `true`) or the
  /// currently ringing alarm ([wantNextAlarm] = `false`) from [alarms].
  ///
  /// When resolving the currently ringing alarm, [triggeredAlarmId] takes
  /// precedence so delayed startups still match the fired alarm even after its
  /// trigger minute has passed.
  static AlarmModel selectLatestAlarm(
    List<AlarmModel> alarms,
    AlarmModel fallbackRecord, {
    required bool wantNextAlarm,
    String? triggeredAlarmId,
    String? excludedAlarmId,
    bool Function(AlarmModel)? isExcluded,
    DateTime? now,
  }) {
    if (excludedAlarmId != null && excludedAlarmId.isNotEmpty) {
      alarms = alarms
          .where(
            (alarm) =>
                alarm.alarmID != excludedAlarmId &&
                alarm.firestoreId != excludedAlarmId,
          )
          .toList();
    }
    if (isExcluded != null) {
      alarms = alarms.where((alarm) => !isExcluded(alarm)).toList();
    }

    if (alarms.isEmpty) {
      fallbackRecord
        ..minutesSinceMidnight = -1
        ..isEnabled = false;
      return fallbackRecord;
    }

    final currentTime = now ?? DateTime.now();

    if (!wantNextAlarm &&
        triggeredAlarmId != null &&
        triggeredAlarmId.isNotEmpty) {
      for (final alarm in alarms) {
        if ((alarm.alarmID == triggeredAlarmId ||
                alarm.firestoreId == triggeredAlarmId) &&
            alarm.isEnabled) {
          return alarm;
        }
      }
      fallbackRecord
        ..minutesSinceMidnight = -1
        ..isEnabled = false;
      return fallbackRecord;
    }

    if (!wantNextAlarm) {
      AlarmModel? mostRecentTriggered;
      int? smallestElapsed;
      for (final alarm in alarms) {
        final elapsed = _minutesSinceRecentOccurrence(alarm, currentTime);
        if (elapsed != null &&
            (smallestElapsed == null || elapsed < smallestElapsed)) {
          smallestElapsed = elapsed;
          mostRecentTriggered = alarm;
        }
      }
      if (mostRecentTriggered != null) {
        return mostRecentTriggered;
      }
    }

    return alarms.reduce((a, b) {
      final aTimeUntilNextAlarm = getMinutesUntilNextOccurrence(
        a,
        now: currentTime,
        treatCurrentMinuteAsPassed: wantNextAlarm,
      );
      final bTimeUntilNextAlarm = getMinutesUntilNextOccurrence(
        b,
        now: currentTime,
        treatCurrentMinuteAsPassed: wantNextAlarm,
      );

      return aTimeUntilNextAlarm < bTimeUntilNextAlarm ? a : b;
    });
  }

  static AlarmModel getFirstScheduledAlarm(
    AlarmModel alarm1,
    AlarmModel alarm2, {
    DateTime? now,
    bool treatCurrentMinuteAsPassed = false,
  }) {
    final alarm1HasTime = alarm1.minutesSinceMidnight >= 0;
    final alarm2HasTime = alarm2.minutesSinceMidnight >= 0;
    if (alarm1HasTime != alarm2HasTime) {
      return alarm1HasTime ? alarm1 : alarm2;
    }
    if (!alarm1HasTime && !alarm2HasTime) {
      return alarm1;
    }

    // Compare the isEnabled property for each alarm
    if (alarm1.isEnabled != alarm2.isEnabled) {
      return alarm1.isEnabled ? alarm1 : alarm2;
    }

    final currentTime = now ?? DateTime.now();

    // Compare the time until the next occurrence for each alarm
    return getMinutesUntilNextOccurrence(
              alarm1,
              now: currentTime,
              treatCurrentMinuteAsPassed: treatCurrentMinuteAsPassed,
            ) <
            getMinutesUntilNextOccurrence(
              alarm2,
              now: currentTime,
              treatCurrentMinuteAsPassed: treatCurrentMinuteAsPassed,
            )
        ? alarm1
        : alarm2;
  }

  // Utility function to create a dummy model to pass to functions
  static Future<TimerModel> genFakeTimerModel() async {
    return TimerModel(
      timerValue: 0,
      timeElapsed: 0,
      startedOn: '',
      ringtoneName: '',
      timerName: '',
    );
  }

  static ProfileModel genDefaultProfileModel() {
    return ProfileModel(
      volMax: 1.0,
      volMin: 0.0,
      snoozeDuration: 0,
      gradient: 0,
      label: '',
      isOneTime: true,
      deleteAfterGoesOff: false,
      offsetDetails: [{}],
      lastEditedUserId: '',
      mutexLock: false,
      ownerName: '',
      ownerId: '',
      activityInterval: 0,
      isMathsEnabled: false,
      numMathsQuestions: 0,
      mathsDifficulty: 0,
      qrValue: '',
      isQrEnabled: false,
      isShakeEnabled: false,
      shakeTimes: 0,
      isPedometerEnabled: false,
      numberOfSteps: 0,
      days: [false, false, false, false, false, false, false],
      weatherTypes: [],
      isWeatherEnabled: false,
      isEnabled: false,
      isActivityEnabled: false,
      isLocationEnabled: false,
      isSharedAlarmEnabled: false,
      intervalToAlarm: 0,
      location: '0.0,0.0',
      minutesSinceMidnight: Utils.timeOfDayToInt(TimeOfDay.now()),
      ringtoneName: 'Digital Alarm 1',
      note: '',
      showMotivationalQuote: false,
      activityMonitor: 0,
      profileName: 'Default',
      alarmDate: DateTime.now().toString().substring(0, 11),
      isGuardian: false,
      guardianTimer: 0,
      guardian: '',
      isCall: false,
      ringOn: false,
      isSunriseEnabled: false,
      sunriseDuration: 30,
      sunriseIntensity: 1.0,
      sunriseColorScheme: 0,
    );
  }

  static String getFormattedWeatherTypes(List weatherTypes) {
    if (weatherTypes.isEmpty) {
      return 'Off';
    }

    const allWeatherTypes = WeatherTypes.values;
    final hasAllTypes =
        allWeatherTypes.every((type) => weatherTypes.contains(type));

    if (hasAllTypes) {
      return 'All';
    }

    final formattedTypes = weatherTypes
        .map((type) => type.toString().split('.').last)
        .map((type) => type[0].toUpperCase() + type.substring(1))
        .toList();

    return formattedTypes.join(', ');
  }

  static List<int> getIntFromWeatherTypes(List<WeatherTypes> weatherTypes) {
    return weatherTypes.map((type) => type.index).toList();
  }

  static List<WeatherTypes> getWeatherTypesFromInt(List<int> positions) {
    return positions.map((position) => WeatherTypes.values[position]).toList();
  }

  static Difficulty getDifficulty(double value) {
    if (value <= 0.33) {
      return Difficulty.Easy;
    } else if (value <= 1.33) {
      return Difficulty.Medium;
    } else {
      return Difficulty.Hard;
    }
  }

  static String getDifficultyLabel(Difficulty difficulty) {
    switch (difficulty) {
      case Difficulty.Easy:
        return 'Easy';
      case Difficulty.Medium:
        return 'Medium';
      case Difficulty.Hard:
        return 'Hard';
      default:
        return '';
    }
  }

  static List generateMathProblem(Difficulty difficulty) {
    Random random = Random();
    int operand1, operand2, operand3 = 0;
    String operator;

    switch (difficulty) {
      case Difficulty.Easy:
        operand1 = random.nextInt(90) + 10;
        operand2 = random.nextInt(90) + 10;
        operator = '+';
        break;

      case Difficulty.Medium:
        operand1 = random.nextInt(90) + 10;
        operand2 = random.nextInt(90) + 10;
        operand3 = random.nextInt(90) + 10;
        operator = '+';
        break;

      case Difficulty.Hard:
        operand1 = random.nextInt(90) + 10;
        operand2 = random.nextInt(9) + 1;
        operand3 = random.nextInt(90) + 10;
        operator = '*';
        break;
    }

    String expression;
    int result;

    if (difficulty == Difficulty.Hard) {
      expression = '($operand1$operator$operand2)+$operand3 = ?';
      result = (operand1 * operand2) + operand3;
    } else if (difficulty == Difficulty.Easy) {
      expression = '$operand1 $operator $operand2 = ?';
      result = (operator == '+') ? operand1 + operand2 : operand1 * operand2;
    } else {
      expression = '$operand1 $operator $operand2 $operator $operand3 = ?';
      result = (operator == '+')
          ? operand1 + operand2 + operand3
          : operand1 * operand2 * operand3;
    }

    return [expression, result];
  }

  static bool isCurrentDayinList(List<bool> daysOfWeek) {
    // Get the current day of the week (0 for Monday, 1 for Tuesday, etc.)
    int currentDay = DateTime.now().weekday - 1;
    if (daysOfWeek[currentDay]) {
      return true;
    }
    // Check if all values in the list are false (one time alarm)
    bool allFalse = daysOfWeek.every((day) => day == false);
    if (allFalse) {
      return true;
    }
    return false;
  }

  static bool isChallengeEnabled(AlarmModel alarmRecord) {
    if (alarmRecord.isMathsEnabled ||
        alarmRecord.isQrEnabled ||
        alarmRecord.isShakeEnabled ||
        alarmRecord.isPedometerEnabled) {
      return true;
    }
    return false;
  }

  static bool isAutoDismissalEnabled(AlarmModel alarmRecord) {
    if (alarmRecord.isWeatherEnabled ||
        alarmRecord.isActivityEnabled ||
        alarmRecord.isLocationEnabled) {
      return true;
    }
    return false;
  }

  static void hapticFeedback() async {
    bool hapticFeedbackValue = await SecureStorageProvider()
        .readHapticFeedbackValue(key: 'haptic_feedback');

    if (hapticFeedbackValue) {
      // Trigger haptic feedback if it's enabled in settings
      SystemChannels.platform.invokeMethod<void>(
        'HapticFeedback.vibrate',
        'HapticFeedbackType.selectionClick',
      );
    }
  }

  static BoxDecoration getCustomTileBoxDecoration({required bool isLightMode}) {
    return BoxDecoration(
      borderRadius: const BorderRadius.all(
        Radius.circular(18),
      ),
      color: isLightMode
          ? kLightSecondaryBackgroundColor
          : ksecondaryBackgroundColor,
    );
  }

  static void showModal({
    required BuildContext context,
    required String title,
    required String description,
    required IconData iconData,
    required bool isLightMode,
  }) {
    Utils.hapticFeedback();
    showModalBottomSheet(
      context: context,
      backgroundColor: isLightMode
          ? kLightSecondaryBackgroundColor
          : ksecondaryBackgroundColor,
      isScrollControlled: true,
      builder: (context) {
        return Container(
          padding: const EdgeInsets.all(25.0),
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(context).size.height * 0.8,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  iconData,
                  color:
                      isLightMode ? kLightPrimaryTextColor : kprimaryTextColor,
                  size: MediaQuery.of(context).size.height * 0.08,
                ),
                const SizedBox(height: 20),
                Text(
                  title.tr,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.displayMedium,
                ),
                const SizedBox(height: 20),
                Text(
                  description.tr,
                  style: Theme.of(context).textTheme.bodyMedium,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 30),
                SizedBox(
                  width: MediaQuery.of(context).size.width,
                  child: TextButton(
                    style: ButtonStyle(
                      backgroundColor: MaterialStateProperty.all(
                        kprimaryColor,
                      ),
                    ),
                    onPressed: () {
                      Utils.hapticFeedback();
                      Get.back();
                    },
                    child: Text(
                      'Understood'.tr,
                      style: Theme.of(context).textTheme.displaySmall!.copyWith(
                            color: isLightMode
                                ? kLightPrimaryTextColor
                                : ksecondaryTextColor,
                          ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  static Quote getRandomQuote() {
    try {
      int randomIndex = Random.secure().nextInt(quoteList.length);
      return Quote.fromMap(quoteList[randomIndex]);
    } catch (e) {
      debugPrint(e.toString());
      return Quote(
        quote: 'The only way to do great work is to love what you do.',
        author: 'Steve Jobs',
      );
    }
  }

  static int calculateTimeDifference(DateTime targetDateTime) {
    targetDateTime = targetDateTime.toLocal();
    var currentTime = DateTime.now();
    currentTime = currentTime.subtract(
      Duration(
        milliseconds: currentTime.millisecond,
        microseconds: currentTime.microsecond,
      ),
    );
    final difference = targetDateTime.difference(currentTime);
    final milliseconds = difference.inHours * 60 * 60 * 1000 +
        difference.inMinutes * 60 * 1000 +
        difference.inSeconds * 1000;
    return milliseconds;
  }

  static int getDifferenceMillisFromNow(
    String datetimeString,
    int milliseconds,
  ) {
    try {
      final providedDatetime = DateTime.parse(datetimeString);
      final updatedDatetime =
          providedDatetime.add(Duration(milliseconds: milliseconds));
      final currentDatetime = DateTime.now();
      final difference = updatedDatetime.difference(currentDatetime);
      return difference.inMilliseconds;
    } catch (e) {
      return 0;
    }
  }

  static String formatDateTimeToStandard(DateTime dateTime) {
    dateTime = dateTime.toLocal();
    final formattedDate =
        '${dateTime.year}-${_twoDigits(dateTime.month)}-${_twoDigits(dateTime.day)}';
    final formattedTime =
        '${_twoDigits(dateTime.hour)}:${_twoDigits(dateTime.minute)}';
    return '$formattedDate ($formattedTime)';
  }

  static dialNumber(String phoneNo) async {
    await Permission.phone.isDenied.then((value) async {
      if (value) {
        Permission.phone.request();
      } else {
        AndroidIntent intent = AndroidIntent(
          action: 'android.intent.action.CALL',
          data: 'tel:$phoneNo',
        );
        await intent.launch();
      }
    });
  }

  static spotifyPlay(String url) async {
    AndroidIntent intent = const AndroidIntent(
      action: 'android.intent.action.VIEW',
      data: 'spotify:track:3Pzh926pXggbMe2ZpXyMV7',
    );
    await intent.launch();
  }

  static sendSMS(String phoneNo, String text) async {
    final Telephony telephony = Telephony.instance;
    await telephony.requestPhoneAndSmsPermissions.then((value) {
      if (value == true) {
        telephony.sendSms(to: phoneNo, message: text);
      }
    });
  }

  static String _twoDigits(int n) => n.toString().padLeft(2, '0');

  static String getInitials(String username) {
    // Split the username into parts
    List<String> parts = username.split(' ');

    // Get the first two letters of the first name
    String firstNameInitials = parts[0].substring(0, 1);

    // Check if there is a last name
    if (parts.length > 1) {
      // Get the first two letters of the last name
      String lastNameInitials = parts[1].substring(0, 1);
      return firstNameInitials + lastNameInitials;
    } else {
      // Return only the first two letters of the first name
      return parts[0].substring(0, 2);
    }
  }
  static double getFontSize(BuildContext context) {
    final width = MediaQuery.of(context).size.width;
    return width < 360 ? 14 : 30;
  }

  /// Get responsive font size for NumberPicker text styles
  /// Considers both app scaling factor and system text scale factor
  static double getResponsiveNumberPickerFontSize(
    BuildContext context, {
    required double baseSize,
    double? appScalingFactor,
  }) {
    final systemScaleFactor = MediaQuery.textScaleFactorOf(context);
    final effectiveAppScalingFactor = appScalingFactor ?? 1.0;
    
    // Combine app scaling with system accessibility scaling
    // Apply a reasonable limit to prevent excessive scaling
    final combinedScaleFactor = (effectiveAppScalingFactor * systemScaleFactor)
        .clamp(0.5, 2.5);
    
    return baseSize * combinedScaleFactor;
  }

  /// Get responsive TextStyle for NumberPicker selected text
  static TextStyle getResponsiveNumberPickerSelectedTextStyle(
    BuildContext context, {
    required double baseFontSize,
    required Color color,
    double? appScalingFactor,
    FontWeight fontWeight = FontWeight.bold,
  }) {
    return TextStyle(
      fontSize: getResponsiveNumberPickerFontSize(
        context,
        baseSize: baseFontSize,
        appScalingFactor: appScalingFactor,
      ),
      fontWeight: fontWeight,
      color: color,
    );
  }

  /// Get responsive TextStyle for NumberPicker unselected text
  static TextStyle getResponsiveNumberPickerTextStyle(
    BuildContext context, {
    required double baseFontSize,
    required Color color,
    double? appScalingFactor,
    FontWeight fontWeight = FontWeight.normal,
  }) {
    return TextStyle(
      fontSize: getResponsiveNumberPickerFontSize(
        context,
        baseSize: baseFontSize,
        appScalingFactor: appScalingFactor,
      ),
      fontWeight: fontWeight,
      color: color,
    );
  }

  /// Get responsive item width for NumberPicker
  /// Scales with both screen width and font scaling
  static double getResponsiveNumberPickerItemWidth(
    BuildContext context, {
    required double screenWidth,
    required double baseWidthFactor,
    double? appScalingFactor,
  }) {
    final systemScaleFactor = MediaQuery.textScaleFactorOf(context);
    final effectiveAppScalingFactor = appScalingFactor ?? 1.0;
    
    // Scale item width proportionally with font scaling
    final combinedScaleFactor = (effectiveAppScalingFactor * systemScaleFactor)
        .clamp(0.8, 2.0);
    
    return screenWidth * baseWidthFactor * combinedScaleFactor;
  }

  /// Get responsive item height for NumberPicker
  /// Scales with font scaling to prevent text cutoff
  static double getResponsiveNumberPickerItemHeight(
    BuildContext context, {
    required double baseFontSize,
    double? appScalingFactor,
  }) {
    final systemScaleFactor = MediaQuery.textScaleFactorOf(context);
    final effectiveAppScalingFactor = appScalingFactor ?? 1.0;
    
    // Scale item height proportionally with font scaling
    final combinedScaleFactor = (effectiveAppScalingFactor * systemScaleFactor)
        .clamp(0.5, 2.5);
    
    // Calculate height based on font size with padding
    final scaledFontSize = baseFontSize * combinedScaleFactor;
    
    // Add padding around the text (1.8x font size gives good spacing)
    return scaledFontSize * 1.8;
  }
}
