import 'package:flutter/material.dart';
import 'package:timezone/timezone.dart' as tz;
import 'package:timezone/data/latest.dart' as tz_data;
import 'package:intl/intl.dart';

class TimezoneData {
  final String id;
  final String displayName;
  final String formattedOffset;
  final int offsetInMinutes;

  const TimezoneData({
    required this.id,
    required this.displayName,
    required this.formattedOffset,
    required this.offsetInMinutes,
  });
}

class TimezoneUtils {
  static bool _initialized = false;

  static void _ensureInitialized() {
    if (!_initialized) {
      tz_data.initializeTimeZones();
      _initialized = true;
    }
  }

  static void ensureInitialized() {
    _ensureInitialized();
  }

  static Future<void> init() async {
    _ensureInitialized();
  }

  static bool parseIsOffsetBefore(dynamic raw, {bool fallback = true}) {
    if (raw is bool) return raw;
    if (raw is int) return raw == 1;
    if (raw is num) return raw.toInt() == 1;
    return fallback;
  }

  static TimeOfDay? parseTargetTimeOfDay(String? raw) {
    final trimmed = raw?.trim() ?? '';
    final parts = trimmed.split(':');
    if (parts.length != 2) return null;
    final hour = int.tryParse(parts[0].trim());
    final minute = int.tryParse(parts[1].trim());
    if (hour == null ||
        minute == null ||
        hour < 0 ||
        hour >= 24 ||
        minute < 0 ||
        minute >= 60) {
      return null;
    }
    return TimeOfDay(hour: hour, minute: minute);
  }

  static String? normalizeTargetTimeString(String? raw) {
    final parsed = parseTargetTimeOfDay(raw);
    if (parsed == null) return null;
    return '${parsed.hour.toString().padLeft(2, '0')}:${parsed.minute.toString().padLeft(2, '0')}';
  }

  static List<TimezoneData> getCommonTimezones() {
    final commonTimezones = [
      'UTC',
      'America/New_York',
      'America/Chicago',
      'America/Denver',
      'America/Los_Angeles',
      'America/Toronto',
      'America/Vancouver',
      'Europe/London',
      'Europe/Paris',
      'Europe/Berlin',
      'Europe/Rome',
      'Europe/Madrid',
      'Europe/Amsterdam',
      'Europe/Zurich',
      'Europe/Stockholm',
      'Europe/Moscow',
      'Asia/Tokyo',
      'Asia/Seoul',
      'Asia/Shanghai',
      'Asia/Hong_Kong',
      'Asia/Singapore',
      'Asia/Bangkok',
      'Asia/Kolkata',
      'Asia/Dubai',
      'Australia/Sydney',
      'Australia/Melbourne',
      'Australia/Perth',
      'Pacific/Auckland',
      'America/Sao_Paulo',
      'America/Mexico_City',
      'Africa/Cairo',
      'Africa/Johannesburg',
      'Asia/Manila',
      'Asia/Jakarta',
      'Asia/Karachi',
      'America/Argentina/Buenos_Aires',
    ];

    return commonTimezones
        .map((id) => _createTimezoneData(id))
        .where((data) => data != null)
        .cast<TimezoneData>()
        .toList()
      ..sort((a, b) => a.offsetInMinutes.compareTo(b.offsetInMinutes));
  }

  static List<TimezoneData> getAllTimezones() {
    return tz.timeZoneDatabase.locations.keys
        .map((id) => _createTimezoneData(id))
        .where((data) => data != null)
        .cast<TimezoneData>()
        .toList()
      ..sort((a, b) => a.displayName.compareTo(b.displayName));
  }

  static TimezoneData? _createTimezoneData(String id) {
    try {
      final location = tz.getLocation(id);
      final now = tz.TZDateTime.now(location);
      final offsetInMinutes = now.timeZoneOffset.inMinutes;
      final formattedOffset = _formatOffset(offsetInMinutes);
      final displayName = _formatDisplayName(id, formattedOffset);

      return TimezoneData(
        id: id,
        displayName: displayName,
        formattedOffset: formattedOffset,
        offsetInMinutes: offsetInMinutes,
      );
    } catch (e) {
      return null;
    }
  }

  static String _formatOffset(int offsetInMinutes) {
    final hours = offsetInMinutes ~/ 60;
    final minutes = offsetInMinutes % 60;
    final sign = offsetInMinutes >= 0 ? '+' : '-';
    return 'UTC$sign${hours.abs().toString().padLeft(2, '0')}:${minutes.abs().toString().padLeft(2, '0')}';
  }

  static String _formatDisplayName(String id, String offset) {
    final parts = id.split('/');
    String cityName = parts.last.replaceAll('_', ' ');
    
    if (parts.length > 2) {
      final region = parts[parts.length - 2];
      cityName = '$cityName, $region';
    }
    
    return '$cityName ($offset)';
  }

  static String getDeviceTimezone() {
    try {
      final deviceTimezone = DateTime.now().timeZoneName;
      return deviceTimezone.isEmpty ? 'UTC' : deviceTimezone;
    } catch (e) {
      return 'UTC';
    }
  }

  static String resolveSystemTimezoneId({
    String? platformTimezoneId,
    DateTime? now,
  }) {
    _ensureInitialized();

    if (platformTimezoneId != null &&
        platformTimezoneId.isNotEmpty &&
        tz.timeZoneDatabase.locations.containsKey(platformTimezoneId)) {
      return platformTimezoneId;
    }

    try {
      final localName = tz.local.name;
      if (localName != 'UTC' &&
          tz.timeZoneDatabase.locations.containsKey(localName)) {
        return localName;
      }
    } catch (_) {}

    final probeNow = now ?? DateTime.now();
    if (probeNow.timeZoneOffset == Duration.zero &&
        probeNow.timeZoneName.toUpperCase() == 'UTC') {
      return 'UTC';
    }

    final preferredIds = <String>[
      'UTC',
      'America/New_York',
      'America/Chicago',
      'America/Denver',
      'America/Los_Angeles',
      'America/Toronto',
      'America/Vancouver',
      'Europe/London',
      'Europe/Paris',
      'Europe/Berlin',
      'Europe/Rome',
      'Europe/Madrid',
      'Europe/Amsterdam',
      'Europe/Zurich',
      'Europe/Stockholm',
      'Europe/Moscow',
      'Asia/Tokyo',
      'Asia/Seoul',
      'Asia/Shanghai',
      'Asia/Hong_Kong',
      'Asia/Singapore',
      'Asia/Bangkok',
      'Asia/Kolkata',
      'Asia/Dubai',
      'Australia/Sydney',
      'Australia/Melbourne',
      'Australia/Perth',
      'Pacific/Auckland',
      'America/Sao_Paulo',
      'America/Mexico_City',
      'Africa/Cairo',
      'Africa/Johannesburg',
      'Asia/Manila',
      'Asia/Jakarta',
      'Asia/Karachi',
      'America/Argentina/Buenos_Aires',
    ];
    final orderedCandidates = <String>{
      ...preferredIds,
      ...tz.timeZoneDatabase.locations.keys,
    };

    String? offsetOnlyMatch;
    for (final id in orderedCandidates) {
      final location = tz.timeZoneDatabase.locations[id];
      if (location == null) continue;
      final candidateTime = tz.TZDateTime.from(probeNow.toUtc(), location);
      if (candidateTime.timeZoneOffset == probeNow.timeZoneOffset) {
        if (candidateTime.timeZoneName == probeNow.timeZoneName) {
          return id;
        }
        offsetOnlyMatch ??= id;
      }
    }

    return offsetOnlyMatch ?? 'UTC';
  }

  static String getDeviceTimezoneId({
    String? platformTimezoneId,
    DateTime? now,
  }) {
    try {
      return resolveSystemTimezoneId(
        platformTimezoneId: platformTimezoneId,
        now: now,
      );
    } catch (e) {
      return 'UTC';
    }
  }

  // Debug method to test timezone conversion
  static String debugConversion(TimeOfDay localTime, String localTimezoneId, String targetTimezoneId) {
    try {
      final now = DateTime.now();
      final localLocation = tz.getLocation(localTimezoneId);
      final targetLocation = tz.getLocation(targetTimezoneId);
      
      final localDateTime = tz.TZDateTime(
        localLocation,
        now.year,
        now.month,
        now.day,
        localTime.hour,
        localTime.minute,
      );
      
      final targetDateTime = tz.TZDateTime.from(localDateTime, targetLocation);
      
      return 'Local: ${localDateTime.toString()} -> Target: ${targetDateTime.toString()}';
    } catch (e) {
      return 'Error: $e';
    }
  }

  static tz.TZDateTime convertTimeToTimezone(
    TimeOfDay time,
    DateTime date,
    String timezoneId,
  ) {
    try {
      final location = tz.getLocation(timezoneId);
      return tz.TZDateTime(
        location,
        date.year,
        date.month,
        date.day,
        time.hour,
        time.minute,
      );
    } catch (e) {
      return tz.TZDateTime.now(tz.local);
    }
  }

  static tz.TZDateTime convertBetweenTimezones(
    tz.TZDateTime dateTime,
    String targetTimezoneId,
  ) {
    try {
      final targetLocation = tz.getLocation(targetTimezoneId);
      return tz.TZDateTime.from(dateTime, targetLocation);
    } catch (e) {
      return dateTime;
    }
  }

  static TimeOfDay tzDateTimeToTimeOfDay(tz.TZDateTime dateTime) {
    return TimeOfDay(hour: dateTime.hour, minute: dateTime.minute);
  }

  static int calculateTimezoneOffset(String timezoneId) {
    try {
      final location = tz.getLocation(timezoneId);
      final now = tz.TZDateTime.now(location);
      return now.timeZoneOffset.inMinutes;
    } catch (e) {
      return 0;
    }
  }

  static Duration getTimeDifference(String timezone1, String timezone2) {
    try {
      final location1 = tz.getLocation(timezone1);
      final location2 = tz.getLocation(timezone2);
      final now = DateTime.now();
      final time1 = tz.TZDateTime.from(now, location1);
      final time2 = tz.TZDateTime.from(now, location2);
      return time1.difference(time2);
    } catch (e) {
      return Duration.zero;
    }
  }

  static String formatTimezoneAwareTime(
    TimeOfDay time,
    String timezoneId, {
    bool use24HourFormat = false,
  }) {
    try {
      final location = tz.getLocation(timezoneId);
      final now = DateTime.now();
      final tzDateTime = tz.TZDateTime(
        location,
        now.year,
        now.month,
        now.day,
        time.hour,
        time.minute,
      );

      if (use24HourFormat) {
        return DateFormat('HH:mm').format(tzDateTime);
      } else {
        return DateFormat('h:mm a').format(tzDateTime);
      }
    } catch (e) {
      if (use24HourFormat) {
        final hourStr = time.hour.toString().padLeft(2, '0');
        final minuteStr = time.minute.toString().padLeft(2, '0');
        return '$hourStr:$minuteStr';
      } else {
        final hourStr = time.hour.toString().padLeft(2, '0');
        final minuteStr = time.minute.toString().padLeft(2, '0');
        final formattedTime = '$hourStr:$minuteStr';
        return time.hour < 12 ? '$formattedTime AM' : '$formattedTime PM';
      }
    }
  }

  static String getTimezoneAbbreviation(String timezoneId) {
    try {
      final location = tz.getLocation(timezoneId);
      final now = tz.TZDateTime.now(location);
      return now.timeZoneName;
    } catch (e) {
      return timezoneId.split('/').last.replaceAll('_', ' ');
    }
  }

  static bool isDaylightSavingTime(String timezoneId) {
    try {
      final location = tz.getLocation(timezoneId);
      final now = tz.TZDateTime.now(location);
      final winter = tz.TZDateTime(location, now.year, 1, 1);
      return now.timeZoneOffset != winter.timeZoneOffset;
    } catch (e) {
      return false;
    }
  }

  static List<TimezoneData> searchTimezones(String query) {
    if (query.isEmpty) return getCommonTimezones();

    final allTimezones = getAllTimezones();
    final queryLower = query.toLowerCase();

    return allTimezones
        .where((timezone) =>
            timezone.displayName.toLowerCase().contains(queryLower) ||
            timezone.id.toLowerCase().contains(queryLower) ||
            timezone.formattedOffset.contains(query))
        .toList();
  }

  static DateTime? getNextAlarmTime(
    TimeOfDay alarmTime,
    List<bool> selectedDays,
    String timezoneId,
  ) {
    try {
      final location = tz.getLocation(timezoneId);
      final now = tz.TZDateTime.now(location);
      
      DateTime nextAlarm = DateTime(
        now.year,
        now.month,
        now.day,
        alarmTime.hour,
        alarmTime.minute,
      );

      if (selectedDays.any((day) => day)) {
        for (int i = 0; i < 7; i++) {
          final candidateAlarm = nextAlarm.add(Duration(days: i));
          final dayOfWeek = (candidateAlarm.weekday - 1) % 7;
          
          if (selectedDays[dayOfWeek]) {
            if (i == 0) {
              if (candidateAlarm.isAfter(now.toLocal())) {
                return candidateAlarm;
              }
            } else {
              return candidateAlarm;
            }
          }
        }
      } else {
        if (nextAlarm.isAfter(now.toLocal())) {
          return nextAlarm;
        } else {
          return nextAlarm.add(const Duration(days: 1));
        }
      }

      return null;
    } catch (e) {
      return null;
    }
  }

  static String formatAlarmTime(
    TimeOfDay time,
    String timezoneId,
    String deviceTimezoneId,
  ) {
    try {
      final targetLocation = tz.getLocation(timezoneId);
      final deviceLocation = tz.getLocation(deviceTimezoneId);
      
      final now = DateTime.now();
      final targetTime = tz.TZDateTime(
        targetLocation,
        now.year,
        now.month,
        now.day,
        time.hour,
        time.minute,
      );
      
      final deviceTime = tz.TZDateTime.from(targetTime, deviceLocation);

      final targetFormatted = DateFormat('h:mm a').format(targetTime);
      final deviceFormatted = DateFormat('h:mm a').format(deviceTime);

      if (timezoneId == deviceTimezoneId) {
        return targetFormatted;
      }

      final targetAbbr = getTimezoneAbbreviation(timezoneId);
      final deviceAbbr = getTimezoneAbbreviation(deviceTimezoneId);

      return '$targetFormatted $targetAbbr ' +
          '(Local: $deviceFormatted $deviceAbbr)';
    } catch (e) {
      final hourStr = time.hour.toString().padLeft(2, '0');
      final minuteStr = time.minute.toString().padLeft(2, '0');
      final formattedTime = '$hourStr:$minuteStr';
      return time.hour < 12 ? '$formattedTime AM' : '$formattedTime PM';
    }
  }

  static tz.TZDateTime _convertWallClockToTzDateTime({
    required DateTime date,
    required TimeOfDay time,
    required String fromTimezoneId,
    required String toTimezoneId,
  }) {
    _ensureInitialized();
    final fromLocation = tz.getLocation(fromTimezoneId);
    final toLocation = tz.getLocation(toTimezoneId);

    final sourceTZDateTime = tz.TZDateTime(
      fromLocation,
      date.year,
      date.month,
      date.day,
      time.hour,
      time.minute,
    );

    return tz.TZDateTime.from(sourceTZDateTime, toLocation);
  }

  static DateTime _wallClockDateTime(
    int year,
    int month,
    int day,
    int hour,
    int minute,
  ) {
    final candidate = DateTime(year, month, day, hour, minute);
    if (candidate.year != year ||
        candidate.month != month ||
        candidate.day != day ||
        candidate.hour != hour ||
        candidate.minute != minute) {
      return DateTime.utc(year, month, day, hour, minute);
    }
    return candidate;
  }

  static DateTime _convertWallClockBetweenTimezones({
    required DateTime date,
    required TimeOfDay time,
    required String fromTimezoneId,
    required String toTimezoneId,
  }) {
    final targetTZDateTime = _convertWallClockToTzDateTime(
      date: date,
      time: time,
      fromTimezoneId: fromTimezoneId,
      toTimezoneId: toTimezoneId,
    );

    return _wallClockDateTime(
      targetTZDateTime.year,
      targetTZDateTime.month,
      targetTZDateTime.day,
      targetTZDateTime.hour,
      targetTZDateTime.minute,
    );
  }

  /// Converts a [targetDate] and [targetTime] wall-clock schedule in
  /// [targetTimezoneId] into the equivalent wall-clock [DateTime] in
  /// [localTimezoneId].
  static DateTime convertTargetDateTimeToLocal({
    required DateTime targetDate,
    required TimeOfDay targetTime,
    required String targetTimezoneId,
    required String localTimezoneId,
  }) {
    return _convertWallClockBetweenTimezones(
      date: targetDate,
      time: targetTime,
      fromTimezoneId: targetTimezoneId,
      toTimezoneId: localTimezoneId,
    );
  }

  /// Converts a [localDate] and [localTime] wall-clock schedule in
  /// [localTimezoneId] back into [targetTimezoneId].
  static DateTime convertLocalDateTimeToTarget({
    required DateTime localDate,
    required TimeOfDay localTime,
    required String localTimezoneId,
    required String targetTimezoneId,
  }) {
    return _convertWallClockBetweenTimezones(
      date: localDate,
      time: localTime,
      fromTimezoneId: localTimezoneId,
      toTimezoneId: targetTimezoneId,
    );
  }

  /// Resolves the effective local [DateTime], calendar date, and future-date
  /// flag for an alarm, keeping `alarmDate` and `ringOn` aligned when timezone
  /// conversion crosses midnight.
  static ({DateTime dateTime, DateTime date, bool ringOn})
      resolveEffectiveSchedule({
    required DateTime selectedTime,
    required DateTime selectedDate,
    required bool isFutureDate,
    required bool isTimezoneEnabled,
    required String targetTimezoneId,
    required String localTimezoneId,
    DateTime? explicitTime,
    DateTime? now,
  }) {
    final currentNow = now ?? DateTime.now();
    final todayOnly = DateTime(
      currentNow.year,
      currentNow.month,
      currentNow.day,
    );
    final nowMinute = DateTime(
      currentNow.year,
      currentNow.month,
      currentNow.day,
      currentNow.hour,
      currentNow.minute,
    );
    final selectedDateOnly = DateTime(
      selectedDate.year,
      selectedDate.month,
      selectedDate.day,
    );

    if (explicitTime != null) {
      return (
        dateTime: explicitTime,
        date: selectedDateOnly,
        ringOn: isFutureDate,
      );
    }

    if (isTimezoneEnabled &&
        targetTimezoneId.isNotEmpty &&
        localTimezoneId.isNotEmpty) {
      try {
        final converted = convertTargetDateTimeToLocal(
          targetDate: selectedDate,
          targetTime: TimeOfDay.fromDateTime(selectedTime),
          targetTimezoneId: targetTimezoneId,
          localTimezoneId: localTimezoneId,
        );
        final convertedDateOnly = DateTime(
          converted.year,
          converted.month,
          converted.day,
        );
        final resolvedRingOn = convertedDateOnly.isAfter(todayOnly) ||
            (isFutureDate && !converted.isBefore(nowMinute));
        return (
          dateTime: converted,
          date: convertedDateOnly,
          ringOn: resolvedRingOn,
        );
      } catch (e) {
        debugPrint('Error in timezone conversion for scheduling: $e');
      }
    }

    return (
      dateTime: selectedTime,
      date: selectedDateOnly,
      ringOn: isFutureDate,
    );
  }

  /// Extracts the saved offset settings for [userId] from [offsetDetails].
  static ({int offsetDuration, bool isOffsetBefore})? extractMemberOffset(
    List<Map>? offsetDetails,
    String userId,
  ) {
    if (offsetDetails == null || userId.isEmpty) {
      return null;
    }
    for (final entry in offsetDetails) {
      if (entry['userId']?.toString() != userId) {
        continue;
      }
      final rawDuration = entry['offsetDuration'];
      final duration = rawDuration is num
          ? rawDuration.toInt()
          : int.tryParse(rawDuration?.toString() ?? '') ?? 0;
      final isBefore = parseIsOffsetBefore(entry['isOffsetBefore']);
      return (offsetDuration: duration, isOffsetBefore: isBefore);
    }
    return null;
  }

  /// Resolves the effective local occurrence plus optional shared-alarm offset,
  /// deriving the persisted `alarmDate` and `ringOn` from the offset occurrence
  /// when an offset shifts across midnight or into/out of the pending window.
  static ({
    DateTime baseDateTime,
    DateTime baseDate,
    bool baseRingOn,
    DateTime effectiveDateTime,
    DateTime date,
    bool ringOn,
  }) resolveScheduleWithOffset({
    required DateTime selectedTime,
    required DateTime selectedDate,
    required bool isFutureDate,
    required bool isTimezoneEnabled,
    required String targetTimezoneId,
    required String localTimezoneId,
    required bool applyOffset,
    required int offsetDuration,
    required bool isOffsetBefore,
    DateTime? explicitTime,
    DateTime? now,
  }) {
    final currentNow = now ?? DateTime.now();
    final todayOnly = DateTime(
      currentNow.year,
      currentNow.month,
      currentNow.day,
    );
    final nowMinute = DateTime(
      currentNow.year,
      currentNow.month,
      currentNow.day,
      currentNow.hour,
      currentNow.minute,
    );
    final base = resolveEffectiveSchedule(
      selectedTime: selectedTime,
      selectedDate: selectedDate,
      isFutureDate: isFutureDate,
      isTimezoneEnabled: isTimezoneEnabled,
      targetTimezoneId: targetTimezoneId,
      localTimezoneId: localTimezoneId,
      explicitTime: explicitTime,
      now: currentNow,
    );
    final baseOnDate = DateTime(
      base.date.year,
      base.date.month,
      base.date.day,
      base.dateTime.hour,
      base.dateTime.minute,
    );

    if (!applyOffset || offsetDuration == 0) {
      return (
        baseDateTime: baseOnDate,
        baseDate: base.date,
        baseRingOn: base.ringOn,
        effectiveDateTime: baseOnDate,
        date: base.date,
        ringOn: base.ringOn,
      );
    }

    final offsetDateTime = isOffsetBefore
        ? baseOnDate.subtract(Duration(minutes: offsetDuration))
        : baseOnDate.add(Duration(minutes: offsetDuration));
    final offsetDateOnly = DateTime(
      offsetDateTime.year,
      offsetDateTime.month,
      offsetDateTime.day,
    );
    final explicitDateIntent = isFutureDate || base.ringOn;
    final resolvedRingOn = offsetDateOnly.isAfter(todayOnly) ||
        (explicitDateIntent && !offsetDateTime.isBefore(nowMinute));
    return (
      baseDateTime: baseOnDate,
      baseDate: base.date,
      baseRingOn: base.ringOn,
      effectiveDateTime: offsetDateTime,
      date: offsetDateOnly,
      ringOn: resolvedRingOn,
    );
  }

  /// Restores editor schedule fields (`selectedDate`, `selectedTime`,
  /// `isFutureDate`) from persisted local scheduling fields so opening and
  /// re-saving shared or timezone-enabled alarms never shifts dates or double-converts.
  static ({DateTime selectedDate, DateTime selectedTime, bool isFutureDate})
      restoreEditorScheduleFromLocal({
    required DateTime? storedAlarmDate,
    required TimeOfDay storedAlarmTime,
    TimeOfDay? storedMainAlarmTime,
    DateTime? storedMainAlarmDate,
    required bool isSharedAlarmEnabled,
    required int offsetDuration,
    required bool isOffsetBefore,
    required bool storedRingOn,
    required bool isTimezoneEnabled,
    required String targetTimezoneId,
    required String localTimezoneId,
    DateTime? now,
  }) {
    final currentNow = now ?? DateTime.now();
    final todayOnly = DateTime(
      currentNow.year,
      currentNow.month,
      currentNow.day,
    );
    final nowMinute = DateTime(
      currentNow.year,
      currentNow.month,
      currentNow.day,
      currentNow.hour,
      currentNow.minute,
    );
    final localDateOnly = storedAlarmDate != null
        ? DateTime(
            storedAlarmDate.year,
            storedAlarmDate.month,
            storedAlarmDate.day,
          )
        : todayOnly;
    final storedEffectiveLocal = DateTime(
      localDateOnly.year,
      localDateOnly.month,
      localDateOnly.day,
      storedAlarmTime.hour,
      storedAlarmTime.minute,
    );

    DateTime baseLocalDateTime;
    if (isSharedAlarmEnabled) {
      if (offsetDuration > 0) {
        final unoffset = isOffsetBefore
            ? storedEffectiveLocal.add(Duration(minutes: offsetDuration))
            : storedEffectiveLocal.subtract(Duration(minutes: offsetDuration));
        if (storedMainAlarmTime == null ||
            (unoffset.hour == storedMainAlarmTime.hour &&
                unoffset.minute == storedMainAlarmTime.minute)) {
          baseLocalDateTime = unoffset;
        } else {
          final fallbackMainDate = storedMainAlarmDate != null
              ? DateTime(
                  storedMainAlarmDate.year,
                  storedMainAlarmDate.month,
                  storedMainAlarmDate.day,
                )
              : localDateOnly;
          baseLocalDateTime = DateTime(
            fallbackMainDate.year,
            fallbackMainDate.month,
            fallbackMainDate.day,
            storedMainAlarmTime.hour,
            storedMainAlarmTime.minute,
          );
        }
      } else {
        final mainTime = storedMainAlarmTime ?? storedAlarmTime;
        final fallbackMainDate = storedMainAlarmDate != null
            ? DateTime(
                storedMainAlarmDate.year,
                storedMainAlarmDate.month,
                storedMainAlarmDate.day,
              )
            : localDateOnly;
        baseLocalDateTime = DateTime(
          fallbackMainDate.year,
          fallbackMainDate.month,
          fallbackMainDate.day,
          mainTime.hour,
          mainTime.minute,
        );
      }
    } else {
      baseLocalDateTime = storedEffectiveLocal;
    }

    final baseDateOnly = DateTime(
      baseLocalDateTime.year,
      baseLocalDateTime.month,
      baseLocalDateTime.day,
    );
    final hasExplicitStoredDate =
        storedMainAlarmDate != null || storedAlarmDate != null;
    final storedMainDateOnly = storedMainAlarmDate != null
        ? DateTime(
            storedMainAlarmDate.year,
            storedMainAlarmDate.month,
            storedMainAlarmDate.day,
          )
        : null;
    final hasExplicitMainDate = isSharedAlarmEnabled &&
        storedRingOn &&
        storedMainDateOnly != null &&
        !storedMainDateOnly.isBefore(todayOnly);
    final hasPendingStoredOverride = isSharedAlarmEnabled
        ? (hasExplicitMainDate ||
            (storedRingOn &&
                (!baseLocalDateTime.isBefore(nowMinute) ||
                    !storedEffectiveLocal.isBefore(nowMinute))))
        : (localDateOnly.isAfter(todayOnly) ||
            (storedRingOn && !storedEffectiveLocal.isBefore(nowMinute)));
    final restoredLocalDate =
        (!hasExplicitStoredDate && baseDateOnly.isBefore(todayOnly))
            ? todayOnly
            : baseDateOnly;

    if (!isTimezoneEnabled ||
        targetTimezoneId.isEmpty ||
        localTimezoneId.isEmpty) {
      return (
        selectedDate: restoredLocalDate,
        selectedTime: baseLocalDateTime,
        isFutureDate: hasPendingStoredOverride,
      );
    }

    try {
      final restoredTarget = convertLocalDateTimeToTarget(
        localDate: baseLocalDateTime,
        localTime: TimeOfDay.fromDateTime(baseLocalDateTime),
        localTimezoneId: localTimezoneId,
        targetTimezoneId: targetTimezoneId,
      );
      final restoredDateOnly = DateTime(
        restoredTarget.year,
        restoredTarget.month,
        restoredTarget.day,
      );
      return (
        selectedDate: restoredDateOnly,
        selectedTime: restoredTarget,
        isFutureDate: hasPendingStoredOverride,
      );
    } catch (e) {
      debugPrint('Error restoring target timezone schedule: $e');
      return (
        selectedDate: restoredLocalDate,
        selectedTime: baseLocalDateTime,
        isFutureDate: hasPendingStoredOverride,
      );
    }
  }

  /// Resolves the target-zone time/date fields to persist alongside converted
  /// local fields so repeating alarms keep their target clock across device DST
  /// changes and ambiguous local fall-back hours stay distinct.
  static ({String? targetAlarmTime, String? targetAlarmDate})
      resolveTargetStorageFields({
    required DateTime selectedTime,
    required DateTime selectedDate,
    required bool isFutureDate,
    required bool isTimezoneEnabled,
    required String targetTimezoneId,
    required bool ringOn,
  }) {
    if (!isTimezoneEnabled || targetTimezoneId.isEmpty) {
      return (targetAlarmTime: null, targetAlarmDate: null);
    }
    final formattedTime =
        '${selectedTime.hour.toString().padLeft(2, '0')}:${selectedTime.minute.toString().padLeft(2, '0')}';
    final formattedDate = (isFutureDate || ringOn)
        ? '${selectedDate.year.toString().padLeft(4, '0')}-${selectedDate.month.toString().padLeft(2, '0')}-${selectedDate.day.toString().padLeft(2, '0')}'
        : '';
    return (
      targetAlarmTime: formattedTime,
      targetAlarmDate: formattedDate,
    );
  }

  /// Restores editor fields directly from persisted target-zone fields when
  /// available, avoiding lossy reverse conversion across local DST fall-back
  /// repeated hours.
  static ({DateTime selectedDate, DateTime selectedTime, bool isFutureDate})
      restoreEditorScheduleFromTarget({
    required TimeOfDay storedTargetTime,
    required DateTime? storedTargetDate,
    required bool storedRingOn,
    required String targetTimezoneId,
    required String localTimezoneId,
    int offsetDuration = 0,
    bool isOffsetBefore = true,
    DateTime? now,
  }) {
    _ensureInitialized();
    final currentNow = now ?? DateTime.now();
    final treatNowAsEpoch = now == null || now is tz.TZDateTime || now.isUtc;
    DateTime targetTodayOnly;
    tz.TZDateTime targetNowMinute;
    try {
      final targetLocation = tz.getLocation(targetTimezoneId);
      if (!treatNowAsEpoch && localTimezoneId.isNotEmpty) {
        final localLocation = tz.getLocation(localTimezoneId);
        final localNow = tz.TZDateTime(
          localLocation,
          currentNow.year,
          currentNow.month,
          currentNow.day,
          currentNow.hour,
          currentNow.minute,
        );
        targetNowMinute = tz.TZDateTime.from(localNow, targetLocation);
      } else {
        final rawTargetNow = tz.TZDateTime.fromMillisecondsSinceEpoch(
          targetLocation,
          currentNow.millisecondsSinceEpoch,
        );
        final truncatedMs = rawTargetNow.millisecondsSinceEpoch -
            (rawTargetNow.second * 1000) -
            rawTargetNow.millisecond;
        targetNowMinute = tz.TZDateTime.fromMillisecondsSinceEpoch(
          targetLocation,
          truncatedMs,
        );
      }
      targetTodayOnly = DateTime(
        targetNowMinute.year,
        targetNowMinute.month,
        targetNowMinute.day,
      );
      final resolvedTargetDate = storedTargetDate != null
          ? DateTime(
              storedTargetDate.year,
              storedTargetDate.month,
              storedTargetDate.day,
            )
          : targetTodayOnly;
      final targetScheduledTz = tz.TZDateTime(
        targetLocation,
        resolvedTargetDate.year,
        resolvedTargetDate.month,
        resolvedTargetDate.day,
        storedTargetTime.hour,
        storedTargetTime.minute,
      );
      final effectiveTargetTz = offsetDuration > 0
          ? (isOffsetBefore
              ? targetScheduledTz.subtract(Duration(minutes: offsetDuration))
              : targetScheduledTz.add(Duration(minutes: offsetDuration)))
          : targetScheduledTz;
      final hasPendingOverride = storedTargetDate != null &&
          (resolvedTargetDate.isAfter(targetTodayOnly) ||
              (storedRingOn &&
                  (!targetScheduledTz.isBefore(targetNowMinute) ||
                      !effectiveTargetTz.isBefore(targetNowMinute))));
      return (
        selectedDate: resolvedTargetDate,
        selectedTime: _wallClockDateTime(
          resolvedTargetDate.year,
          resolvedTargetDate.month,
          resolvedTargetDate.day,
          storedTargetTime.hour,
          storedTargetTime.minute,
        ),
        isFutureDate: hasPendingOverride,
      );
    } catch (e) {
      debugPrint('Error restoring direct target schedule: $e');
      final fallbackDate = storedTargetDate ??
          DateTime(currentNow.year, currentNow.month, currentNow.day);
      return (
        selectedDate: DateTime(
          fallbackDate.year,
          fallbackDate.month,
          fallbackDate.day,
        ),
        selectedTime: _wallClockDateTime(
          fallbackDate.year,
          fallbackDate.month,
          fallbackDate.day,
          storedTargetTime.hour,
          storedTargetTime.minute,
        ),
        isFutureDate: storedRingOn,
      );
    }
  }

  /// Shifts a persisted target-zone time/date by [offsetDuration] minutes in
  /// [timezoneId] so shared-alarm member offsets preserve target-zone DST rules.
  static ({
    String targetAlarmTime,
    String? targetAlarmDate,
    DateTime? shiftedInstant,
  }) shiftTargetWallClock({
    required String targetAlarmTime,
    String? targetAlarmDate,
    required String timezoneId,
    required int offsetDuration,
    required bool isOffsetBefore,
  }) {
    if (offsetDuration == 0 || timezoneId.isEmpty) {
      return (
        targetAlarmTime: targetAlarmTime,
        targetAlarmDate: targetAlarmDate,
        shiftedInstant: null,
      );
    }
    final parsedTime = parseTargetTimeOfDay(targetAlarmTime);
    if (parsedTime == null) {
      return (
        targetAlarmTime: targetAlarmTime,
        targetAlarmDate: targetAlarmDate,
        shiftedInstant: null,
      );
    }
    final hour = parsedTime.hour;
    final minute = parsedTime.minute;
    try {
      _ensureInitialized();
      final location = tz.getLocation(timezoneId);
      DateTime baseDate;
      final dateStr = targetAlarmDate?.trim() ?? '';
      final dateParts = dateStr.split('-');
      final hasExplicitDate = dateParts.length == 3 &&
          int.tryParse(dateParts[0]) != null &&
          int.tryParse(dateParts[1]) != null &&
          int.tryParse(dateParts[2]) != null;
      if (hasExplicitDate) {
        baseDate = DateTime(
          int.parse(dateParts[0]),
          int.parse(dateParts[1]),
          int.parse(dateParts[2]),
        );
      } else {
        final nowTz = tz.TZDateTime.now(location);
        baseDate = DateTime(nowTz.year, nowTz.month, nowTz.day);
      }
      final baseTz = tz.TZDateTime(
        location,
        baseDate.year,
        baseDate.month,
        baseDate.day,
        hour,
        minute,
      );
      final delta = Duration(minutes: offsetDuration);
      final shifted =
          isOffsetBefore ? baseTz.subtract(delta) : baseTz.add(delta);
      final shiftedTime =
          '${shifted.hour.toString().padLeft(2, '0')}:${shifted.minute.toString().padLeft(2, '0')}';
      final shiftedDate = hasExplicitDate
          ? '${shifted.year.toString().padLeft(4, '0')}-${shifted.month.toString().padLeft(2, '0')}-${shifted.day.toString().padLeft(2, '0')}'
          : targetAlarmDate;
      return (
        targetAlarmTime: shiftedTime,
        targetAlarmDate: shiftedDate,
        shiftedInstant: DateTime.fromMillisecondsSinceEpoch(
          shifted.millisecondsSinceEpoch,
          isUtc: true,
        ),
      );
    } catch (e) {
      debugPrint('Error shifting target wall clock: $e');
      return (
        targetAlarmTime: targetAlarmTime,
        targetAlarmDate: targetAlarmDate,
        shiftedInstant: null,
      );
    }
  }
}