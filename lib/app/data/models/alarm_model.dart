import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart' as firestore;
import 'package:flutter/material.dart';
import 'package:isar/isar.dart';
import 'package:ultimate_alarm_clock/app/data/models/user_model.dart';
import 'package:ultimate_alarm_clock/app/utils/timezone_utils.dart';
import 'package:ultimate_alarm_clock/app/utils/utils.dart';

part 'alarm_model.g.dart';

@collection
class AlarmModel {
  Id isarId = Isar.autoIncrement;

  String? firestoreId;
  late String alarmTime;
  late String alarmID;
  late bool isEnabled;
  late bool isLocationEnabled;
  late int locationConditionType; 
  late bool isSharedAlarmEnabled;
  late bool isWeatherEnabled;
  late int weatherConditionType; 
  late int activityConditionType;
  late bool isMathsEnabled;
  late bool isShakeEnabled;
  late bool isQrEnabled;
  late bool isPedometerEnabled;
  late int intervalToAlarm;
  late bool isActivityEnabled;
  late String location;
  late int activityInterval;
  late int minutesSinceMidnight;
  late List<bool> days;
  late List<int> weatherTypes;
  late int shakeTimes;
  late int numberOfSteps;
  late int numMathsQuestions;
  late int mathsDifficulty;
  late String qrValue;
  List<String>? sharedUserIds;
  late String ownerId;
  late String ownerName;
  late String lastEditedUserId;
  late bool mutexLock;
  String? mainAlarmTime;
  late String label;
  late bool isOneTime;
  late int snoozeDuration;
  late int maxSnoozeCount;
  late int gradient;
  late String ringtoneName;
  late String note;
  late bool deleteAfterGoesOff;
  late bool showMotivationalQuote;
  late double volMax;
  late double volMin;
  late int activityMonitor;
  late String alarmDate;
  late bool ringOn;
  late String profile;
  late bool isGuardian;
  late int guardianTimer;
  late String guardian;
  late bool isCall;
  late bool isSunriseEnabled;
  late int sunriseDuration;
  late double sunriseIntensity;
  late int sunriseColorScheme;
  late String timezoneId;
  late bool isTimezoneEnabled;
  late int targetTimezoneOffset;
  late int smartControlCombinationType;
  String? targetAlarmTime;
  String? targetAlarmDate;
  @ignore
  String? mainTargetAlarmTime;
  @ignore
  String? mainTargetAlarmDate;
  @ignore
  String? mainAlarmDate;
  @ignore
  bool? mainRingOn;
  @ignore
  DateTime? targetShiftedInstant;
  @ignore
  int memberOffsetMinutes = 0;
  @ignore
  bool memberOffsetBefore = true;
  @ignore
  List<Map>? offsetDetails;
  @ignore
  int? scheduleVersion;

  AlarmModel(
      {this.firestoreId,
      required this.alarmTime,
      required this.alarmID,
      this.sharedUserIds = const [],
      required this.ownerId,
      required this.ownerName,
      required this.lastEditedUserId,
      required this.mutexLock,
      this.isEnabled = true,
      required this.days,
      required this.intervalToAlarm,
      required this.isActivityEnabled,
      required this.minutesSinceMidnight,
      required this.isLocationEnabled,
      required this.locationConditionType,
      required this.isSharedAlarmEnabled,
      required this.isWeatherEnabled,
      required this.weatherConditionType,
      required this.activityConditionType,
      required this.location,
      required this.weatherTypes,
      required this.isMathsEnabled,
      required this.mathsDifficulty,
      required this.numMathsQuestions,
      required this.isShakeEnabled,
      required this.shakeTimes,
      required this.isQrEnabled,
      required this.qrValue,
      required this.isPedometerEnabled,
      required this.numberOfSteps,
      required this.activityInterval,
      this.offsetDetails = const [{}],
      required this.mainAlarmTime,
      this.mainAlarmDate,
      this.mainRingOn,
      required this.label,
      required this.isOneTime,
      required this.snoozeDuration,
      this.maxSnoozeCount = 3,
      required this.gradient,
      required this.ringtoneName,
      required this.note,
      required this.deleteAfterGoesOff,
      required this.showMotivationalQuote,
      required this.volMax,
      required this.volMin,
      required this.activityMonitor,
      required this.ringOn,
      required this.alarmDate,
      required this.profile,
      required this.isGuardian,
      required this.guardianTimer,
      required this.guardian,
      required this.isCall,
      required this.isSunriseEnabled,
      required this.sunriseDuration,
      required this.sunriseIntensity,
      required this.sunriseColorScheme,
      this.timezoneId = '',
      this.isTimezoneEnabled = false,
      this.targetTimezoneOffset = 0,
      this.smartControlCombinationType = 0,
      this.targetAlarmTime,
      this.targetAlarmDate,
      this.mainTargetAlarmTime,
      this.mainTargetAlarmDate,
      this.targetShiftedInstant,
      this.scheduleVersion});

  AlarmModel.fromDocumentSnapshot({
    required firestore.DocumentSnapshot documentSnapshot,
    required UserModel? user,
  }) {
    final rawData = documentSnapshot.data();
    final data = rawData is Map
        ? Map<String, dynamic>.from(rawData)
        : <String, dynamic>{};

    // Making sure the alarms work with the offsets
    isSharedAlarmEnabled = _asBool(data['isSharedAlarmEnabled'], false);
    offsetDetails = _asOffsetDetailsList(data['offsetDetails']);

    String? baseLocalTimeStr;
    if (isSharedAlarmEnabled && user != null) {
      final baseAlarmTime = _nonEmptyAlarmTime(data['alarmTime']);
      mainAlarmTime = _asString(data['mainAlarmTime'], baseAlarmTime);
      baseLocalTimeStr =
          (mainAlarmTime != null && mainAlarmTime!.isNotEmpty)
              ? mainAlarmTime!
              : baseAlarmTime;
      alarmTime = baseAlarmTime;
      minutesSinceMidnight = _safeMinutesSinceMidnight(
        data['minutesSinceMidnight'],
        baseAlarmTime,
      );

      if (offsetDetails != null) {
        final matchingOffsets = offsetDetails!
            .where((entry) => entry['userId'] == user.id)
            .toList();

        if (matchingOffsets.isNotEmpty) {
          final userOffset = matchingOffsets.first;
          final offsetDuration = _asInt(userOffset['offsetDuration'], 0);
          final offsettedTime = _asString(
            userOffset['offsettedTime'],
            baseAlarmTime,
          );
          final effectiveTime = _nonEmptyAlarmTime(
            offsetDuration != 0 ? offsettedTime : baseAlarmTime,
          );

          alarmTime = effectiveTime;
          minutesSinceMidnight = _safeMinutesSinceMidnight(
            null,
            effectiveTime,
          );
        }
      }
    } else {
      alarmTime = _nonEmptyAlarmTime(data['alarmTime']);
      minutesSinceMidnight = _safeMinutesSinceMidnight(
        data['minutesSinceMidnight'],
        alarmTime,
      );
      mainAlarmTime = data['mainAlarmTime'] != null
          ? _asString(data['mainAlarmTime'], alarmTime)
          : null;
    }

    snoozeDuration = _asInt(data['snoozeDuration'], 0);
    maxSnoozeCount = _asInt(data['maxSnoozeCount'], 3);
    gradient = _asInt(data['gradient'], 0);
    label = _asString(data['label'], '');
    isOneTime = _asBool(data['isOneTime'], false);
    firestoreId = documentSnapshot.id;
    alarmID = _asString(data['alarmID'], documentSnapshot.id);
    sharedUserIds = _asStringList(data['sharedUserIds']);
    lastEditedUserId = _asString(data['lastEditedUserId'], '');
    mutexLock = _asBool(data['mutexLock'], false);
    ownerId = _asString(data['ownerId'], '');
    ownerName = _asString(data['ownerName'], '');
    days = _asBoolList(data['days']);
    isEnabled = _asBool(data['isEnabled'], true);
    intervalToAlarm = _asInt(data['intervalToAlarm'], 0);
    isActivityEnabled = _asBool(data['isActivityEnabled'], false);
    activityInterval = _asInt(data['activityInterval'], 0);

    isLocationEnabled = _asBool(data['isLocationEnabled'], false);
    locationConditionType = _asInt(data['locationConditionType'], 2);
    isWeatherEnabled = _asBool(data['isWeatherEnabled'], false);
    weatherConditionType = _asInt(data['weatherConditionType'], 2);
    activityConditionType = _asInt(data['activityConditionType'], 2);
    weatherTypes = _asIntList(data['weatherTypes']);
    location = _asString(data['location'], '');
    isMathsEnabled = _asBool(data['isMathsEnabled'], false);
    mathsDifficulty = _asInt(data['mathsDifficulty'], 0);
    numMathsQuestions = _asInt(data['numMathsQuestions'], 0);
    isQrEnabled = _asBool(data['isQrEnabled'], false);
    qrValue = _asString(data['qrValue'], '');
    isShakeEnabled = _asBool(data['isShakeEnabled'], false);
    shakeTimes = _asInt(data['shakeTimes'], 0);
    isPedometerEnabled = _asBool(data['isPedometerEnabled'], false);
    numberOfSteps = _asInt(data['numberOfSteps'], 0);
    ringtoneName = _asString(data['ringtoneName'], 'Digital Alarm 1');
    note = _asString(data['note'], '');
    deleteAfterGoesOff = _asBool(data['deleteAfterGoesOff'], false);
    showMotivationalQuote = _asBool(data['showMotivationalQuote'], false);

    volMax = _asDouble(data['volMax'], 1.0);
    volMin = _asDouble(data['volMin'], 0.0);

    activityMonitor = _asInt(data['activityMonitor'], 0);
    alarmDate = _asString(data['alarmDate'], '');
    profile = _asString(data['profile'], 'Default');

    isGuardian = _asBool(data['isGuardian'], false);
    guardianTimer = _asInt(data['guardianTimer'], 0);
    guardian = _asString(data['guardian'], '');
    isCall = _asBool(data['isCall'], false);
    ringOn = _asBool(data['ringOn'], false);
    mainRingOn = isSharedAlarmEnabled ? ringOn : null;
    isSunriseEnabled = _asBool(data['isSunriseEnabled'], false);
    sunriseDuration = _asInt(data['sunriseDuration'], 30);
    sunriseIntensity = _asDouble(data['sunriseIntensity'], 1.0);
    sunriseColorScheme = _asInt(data['sunriseColorScheme'], 0);
    timezoneId = _asString(data['timezoneId'], '');
    isTimezoneEnabled = _asBool(data['isTimezoneEnabled'], false);
    targetTimezoneOffset = _asInt(data['targetTimezoneOffset'], 0);
    smartControlCombinationType =
        _asInt(data['smartControlCombinationType'], 0);
    scheduleVersion = _asNullableInt(data['scheduleVersion']);
    final normalizedTargetTime = TimezoneUtils.normalizeTargetTimeString(
      data['targetAlarmTime']?.toString(),
    );
    final rawTargetDate = data['targetAlarmDate']?.toString().trim();
    final hasExplicitMainDate = data.containsKey('mainAlarmDate') &&
        data['mainAlarmDate'] != null;
    mainAlarmDate = hasExplicitMainDate
        ? data['mainAlarmDate'].toString()
        : (isSharedAlarmEnabled ? alarmDate : null);
    mainTargetAlarmTime = normalizedTargetTime;
    mainTargetAlarmDate =
        (rawTargetDate != null && rawTargetDate.isNotEmpty) ? rawTargetDate : null;
    targetAlarmTime = mainTargetAlarmTime;
    targetAlarmDate = mainTargetAlarmDate;
    if (isSharedAlarmEnabled && user != null && offsetDetails != null) {
      final memberOffset = TimezoneUtils.extractMemberOffset(
        offsetDetails,
        user.id,
      );
      if (memberOffset != null && memberOffset.offsetDuration != 0) {
        memberOffsetMinutes = memberOffset.offsetDuration;
        memberOffsetBefore = memberOffset.isOffsetBefore;
        final baseLocalTod =
            TimezoneUtils.parseTargetTimeOfDay(baseLocalTimeStr);
        if (baseLocalTod != null) {
          final baseLocalDate =
              Utils.tryParseAlarmDate(mainAlarmDate ?? alarmDate);
          if (baseLocalDate != null) {
            final baseLocalDt = DateTime(
              baseLocalDate.year,
              baseLocalDate.month,
              baseLocalDate.day,
              baseLocalTod.hour,
              baseLocalTod.minute,
            );
            final shiftedLocalDt = memberOffset.isOffsetBefore
                ? baseLocalDt
                    .subtract(Duration(minutes: memberOffset.offsetDuration))
                : baseLocalDt
                    .add(Duration(minutes: memberOffset.offsetDuration));
            alarmDate = '${shiftedLocalDt.toString().substring(0, 10)} ';
            alarmTime = Utils.timeOfDayToString(
              TimeOfDay.fromDateTime(shiftedLocalDt),
            );
            minutesSinceMidnight =
                shiftedLocalDt.hour * 60 + shiftedLocalDt.minute;
          } else {
            final nominalBase = DateTime(
              2000,
              1,
              2,
              baseLocalTod.hour,
              baseLocalTod.minute,
            );
            final shiftedLocalDt = memberOffset.isOffsetBefore
                ? nominalBase
                    .subtract(Duration(minutes: memberOffset.offsetDuration))
                : nominalBase
                    .add(Duration(minutes: memberOffset.offsetDuration));
            alarmTime = Utils.timeOfDayToString(
              TimeOfDay.fromDateTime(shiftedLocalDt),
            );
            minutesSinceMidnight =
                shiftedLocalDt.hour * 60 + shiftedLocalDt.minute;
          }
        }
        if (isTimezoneEnabled &&
            timezoneId.isNotEmpty &&
            mainTargetAlarmTime != null) {
          final shifted = TimezoneUtils.shiftTargetWallClock(
            targetAlarmTime: mainTargetAlarmTime!,
            targetAlarmDate: mainTargetAlarmDate,
            timezoneId: timezoneId,
            offsetDuration: memberOffset.offsetDuration,
            isOffsetBefore: memberOffset.isOffsetBefore,
          );
          targetAlarmTime = shifted.targetAlarmTime;
          targetAlarmDate = shifted.targetAlarmDate;
          targetShiftedInstant =
              mainTargetAlarmDate != null ? shifted.shiftedInstant : null;
        }
      }
    }
  }

  factory AlarmModel.fromMapSQFlite(Map<String, dynamic> map) {
    final rawFirestoreId = map['firestoreId']?.toString();
    return AlarmModel(
      firestoreId: (rawFirestoreId != null && rawFirestoreId.isNotEmpty)
          ? rawFirestoreId
          : null,
      alarmTime: map['alarmTime'],
      alarmID: map['alarmID'],
      isEnabled: map['isEnabled'] == 1,
      isLocationEnabled: map['isLocationEnabled'] == 1,
      locationConditionType: map['locationConditionType'] ?? 2, 
      isSharedAlarmEnabled: map['isSharedAlarmEnabled'] == 1,
      isWeatherEnabled: map['isWeatherEnabled'] == 1,
      weatherConditionType: map['weatherConditionType'] ?? 2, 
      activityConditionType: map['activityConditionType'] ?? 2, 
      location: map['location'],
      activityInterval: map['activityInterval'],
      minutesSinceMidnight: map['minutesSinceMidnight'],
      days: decodeSqlDays(map['days']?.toString() ?? '0000000'),
      weatherTypes: List<int>.from(jsonDecode(map['weatherTypes'])),
      isMathsEnabled: map['isMathsEnabled'] == 1,
      mathsDifficulty: map['mathsDifficulty'],
      numMathsQuestions: map['numMathsQuestions'],
      isShakeEnabled: map['isShakeEnabled'] == 1,
      shakeTimes: map['shakeTimes'],
      isQrEnabled: map['isQrEnabled'] == 1,
      qrValue: map['qrValue'],
      isPedometerEnabled: map['isPedometerEnabled'] == 1,
      numberOfSteps: map['numberOfSteps'],
      intervalToAlarm: map['intervalToAlarm'],
      isActivityEnabled: map['isActivityEnabled'] == 1,
      sharedUserIds: map['sharedUserIds'] != null
          ? List<String>.from(jsonDecode(map['sharedUserIds']))
          : null,
      ownerId: map['ownerId'],
      ownerName: map['ownerName'],
      lastEditedUserId: map['lastEditedUserId'],
      mutexLock: map['mutexLock'] == 1,
      mainAlarmTime: map['mainAlarmTime'],
      label: map['label'],
      isOneTime: map['isOneTime'] == 1,
      snoozeDuration: map['snoozeDuration'],
      maxSnoozeCount: map['maxSnoozeCount'] ?? 3,
      gradient: map['gradient'],
      ringtoneName: map['ringtoneName'],
      note: map['note'],
      deleteAfterGoesOff: map['deleteAfterGoesOff'] == 1,
      showMotivationalQuote: map['showMotivationalQuote'] == 1,
      volMin: map['volMin'],
      volMax: map['volMax'],
      activityMonitor: map['activityMonitor'],
      alarmDate: map['alarmDate'],
      profile: map['profile'],
      isGuardian: map['isGuardian'] == 1,
      guardianTimer: map['guardianTimer'],
      guardian: map['guardian'],
      isCall: map['isCall'] == 1,
      ringOn: map['ringOn'] == 1,
      isSunriseEnabled: map['isSunriseEnabled'] == 1,
      sunriseDuration: map['sunriseDuration'] ?? 30,
      sunriseIntensity: map['sunriseIntensity'] ?? 1.0,
      sunriseColorScheme: map['sunriseColorScheme'] ?? 0,
      timezoneId: map['timezoneId'] ?? '',
      isTimezoneEnabled: map['isTimezoneEnabled'] == 1,
      targetTimezoneOffset: map['targetTimezoneOffset'] ?? 0,
      smartControlCombinationType: map['smartControlCombinationType'] ?? 0,
      targetAlarmTime: TimezoneUtils.normalizeTargetTimeString(
        map['targetAlarmTime']?.toString(),
      ),
      targetAlarmDate: map['targetAlarmDate']?.toString(),
    );
  }

  Map<String, dynamic> toSQFliteMap() {
    return {
      'firestoreId': firestoreId,
      'alarmTime': alarmTime,
      'alarmID': alarmID,
      'isEnabled': isEnabled ? 1 : 0,
      'isLocationEnabled': isLocationEnabled ? 1 : 0,
      'locationConditionType': locationConditionType,
      'isSharedAlarmEnabled': isSharedAlarmEnabled ? 1 : 0,
      'isWeatherEnabled': isWeatherEnabled ? 1 : 0,
      'weatherConditionType': weatherConditionType,
      'activityConditionType': activityConditionType,
      'location': location,
      'activityInterval': activityInterval,
      'minutesSinceMidnight': minutesSinceMidnight,
      'days': boolListToString(days),
      'weatherTypes': jsonEncode(weatherTypes),
      'isMathsEnabled': isMathsEnabled ? 1 : 0,
      'mathsDifficulty': mathsDifficulty,
      'numMathsQuestions': numMathsQuestions,
      'isShakeEnabled': isShakeEnabled ? 1 : 0,
      'shakeTimes': shakeTimes,
      'isQrEnabled': isQrEnabled ? 1 : 0,
      'qrValue': qrValue,
      'isPedometerEnabled': isPedometerEnabled ? 1 : 0,
      'numberOfSteps': numberOfSteps,
      'intervalToAlarm': intervalToAlarm,
      'isActivityEnabled': isActivityEnabled ? 1 : 0,
      'sharedUserIds': sharedUserIds != null ? jsonEncode(sharedUserIds) : null,
      'ownerId': ownerId,
      'ownerName': ownerName,
      'lastEditedUserId': lastEditedUserId,
      'mutexLock': mutexLock ? 1 : 0,
      'mainAlarmTime': mainAlarmTime,
      'label': label,
      'isOneTime': isOneTime ? 1 : 0,
      'snoozeDuration': snoozeDuration,
      'maxSnoozeCount': maxSnoozeCount,
      'gradient': gradient,
      'ringtoneName': ringtoneName,
      'note': note,
      'deleteAfterGoesOff': deleteAfterGoesOff ? 1 : 0,
      'showMotivationalQuote': showMotivationalQuote ? 1 : 0,
      'volMin': volMin,
      'volMax': volMax,
      'activityMonitor': activityMonitor,
      'alarmDate': alarmDate,
      'ringOn': ringOn ? 1 : 0,
      'profile': profile,
      'isGuardian': isGuardian ? 1 : 0,
      'guardianTimer': guardianTimer,
      'guardian': guardian,
      'isCall': isCall ? 1 : 0,
      'isSunriseEnabled': isSunriseEnabled ? 1 : 0,
      'sunriseDuration': sunriseDuration,
      'sunriseIntensity': sunriseIntensity,
      'sunriseColorScheme': sunriseColorScheme,
      'timezoneId': timezoneId,
      'isTimezoneEnabled': isTimezoneEnabled ? 1 : 0,
      'targetTimezoneOffset': targetTimezoneOffset,
      'smartControlCombinationType': smartControlCombinationType,
      'targetAlarmTime': targetAlarmTime,
      'targetAlarmDate': targetAlarmDate,
    };
  }

  AlarmModel.fromMap(Map<String, dynamic> alarmData) {
    final data = Map<String, dynamic>.from(alarmData);
    // Making sure the alarms work with the offsets
    snoozeDuration = _asInt(data['snoozeDuration'], 0);
    maxSnoozeCount = _asInt(data['maxSnoozeCount'], 3);
    gradient = _asInt(data['gradient'], 0);
    isSharedAlarmEnabled = _asBool(data['isSharedAlarmEnabled'], false);
    alarmTime = _nonEmptyAlarmTime(data['alarmTime']);
    minutesSinceMidnight = _safeMinutesSinceMidnight(
      data['minutesSinceMidnight'],
      alarmTime,
    );
    mainAlarmTime = data['mainAlarmTime'] != null
        ? _asString(data['mainAlarmTime'], alarmTime)
        : (isSharedAlarmEnabled ? alarmTime : null);
    offsetDetails = _asOffsetDetailsList(data['offsetDetails']);
    firestoreId = data['firestoreId'] is String
        ? data['firestoreId'] as String
        : null;
    alarmID = _asString(data['alarmID'], '');
    sharedUserIds = _asStringList(data['sharedUserIds']);
    lastEditedUserId = _asString(data['lastEditedUserId'], '');
    mutexLock = _asBool(data['mutexLock'], false);
    ownerId = _asString(data['ownerId'], '');
    ownerName = _asString(data['ownerName'], '');
    days = _asBoolList(data['days']);
    isEnabled = _asBool(data['isEnabled'], true);
    intervalToAlarm = _asInt(data['intervalToAlarm'], 0);
    isActivityEnabled = _asBool(data['isActivityEnabled'], false);
    activityInterval = _asInt(data['activityInterval'], 0);

    isLocationEnabled = _asBool(data['isLocationEnabled'], false);
    locationConditionType = _asInt(data['locationConditionType'], 2);
    isWeatherEnabled = _asBool(data['isWeatherEnabled'], false);
    weatherConditionType = _asInt(data['weatherConditionType'], 2);
    activityConditionType = _asInt(data['activityConditionType'], 2);
    weatherTypes = _asIntList(data['weatherTypes']);
    location = _asString(data['location'], '');

    isMathsEnabled = _asBool(data['isMathsEnabled'], false);
    mathsDifficulty = _asInt(data['mathsDifficulty'], 0);
    numMathsQuestions = _asInt(data['numMathsQuestions'], 0);
    isQrEnabled = _asBool(data['isQrEnabled'], false);
    qrValue = _asString(data['qrValue'], '');
    isShakeEnabled = _asBool(data['isShakeEnabled'], false);
    shakeTimes = _asInt(data['shakeTimes'], 0);
    isPedometerEnabled = _asBool(data['isPedometerEnabled'], false);
    numberOfSteps = _asInt(data['numberOfSteps'], 0);
    label = _asString(data['label'], '');
    isOneTime = _asBool(data['isOneTime'], false);
    ringtoneName = _asString(data['ringtoneName'], 'Digital Alarm 1');
    note = _asString(data['note'], '');
    deleteAfterGoesOff = _asBool(data['deleteAfterGoesOff'], false);
    showMotivationalQuote = _asBool(data['showMotivationalQuote'], false);

    volMin = _asDouble(data['volMin'], 0.0);
    volMax = _asDouble(data['volMax'], 1.0);

    activityMonitor = _asInt(data['activityMonitor'], 0);
    alarmDate = _asString(data['alarmDate'], '');
    final hasMapMainDate =
        data.containsKey('mainAlarmDate') && data['mainAlarmDate'] != null;
    mainAlarmDate = hasMapMainDate
        ? data['mainAlarmDate'].toString()
        : (isSharedAlarmEnabled ? alarmDate : null);
    profile = _asString(data['profile'], 'Default');

    isGuardian = _asBool(data['isGuardian'], false);
    guardianTimer = _asInt(data['guardianTimer'], 0);
    guardian = _asString(data['guardian'], '');
    isCall = _asBool(data['isCall'], false);
    ringOn = _asBool(data['ringOn'], false);
    mainRingOn = data['mainRingOn'] != null
        ? _asBool(data['mainRingOn'], ringOn)
        : (isSharedAlarmEnabled ? ringOn : null);
    isSunriseEnabled = _asBool(data['isSunriseEnabled'], false);
    sunriseDuration = _asInt(data['sunriseDuration'], 30);
    sunriseIntensity = _asDouble(data['sunriseIntensity'], 1.0);
    sunriseColorScheme = _asInt(data['sunriseColorScheme'], 0);
    timezoneId = _asString(data['timezoneId'], '');
    isTimezoneEnabled = _asBool(data['isTimezoneEnabled'], false);
    targetTimezoneOffset = _asInt(data['targetTimezoneOffset'], 0);
    smartControlCombinationType =
        _asInt(data['smartControlCombinationType'], 0);
    scheduleVersion = _asNullableInt(data['scheduleVersion']);
    final mapTargetTime = TimezoneUtils.normalizeTargetTimeString(
      data['targetAlarmTime']?.toString(),
    );
    final mapTargetDate = data['targetAlarmDate']?.toString().trim();
    mainTargetAlarmTime = mapTargetTime;
    mainTargetAlarmDate =
        (mapTargetDate != null && mapTargetDate.isNotEmpty) ? mapTargetDate : null;
    targetAlarmTime = mainTargetAlarmTime;
    targetAlarmDate = mainTargetAlarmDate;
  }

  AlarmModel.fromJson(String alarmData, UserModel? user)
      : this.fromMap(jsonDecode(alarmData) as Map<String, dynamic>);

  static String toJson(AlarmModel alarmRecord) {
    return jsonEncode(AlarmModel.toMap(alarmRecord));
  }

  static Map<String, dynamic> toMap(AlarmModel alarmRecord) {
    final alarmMap = <String, dynamic>{
      'firestoreId': alarmRecord.firestoreId,
      'alarmID': alarmRecord.alarmID,
      'ownerId': alarmRecord.ownerId,
      'lastEditedUserId': alarmRecord.lastEditedUserId,
      'mutexLock': alarmRecord.mutexLock,
      'isOneTime': alarmRecord.isOneTime,
      'label': alarmRecord.label,
      'ownerName': alarmRecord.ownerName,
      'sharedUserIds': alarmRecord.sharedUserIds,
      'days': alarmRecord.days,
      'alarmTime': alarmRecord.alarmTime,
      'intervalToAlarm': alarmRecord.intervalToAlarm,
      'isEnabled': alarmRecord.isEnabled,
      'isActivityEnabled': alarmRecord.isActivityEnabled,
      'weatherTypes': alarmRecord.weatherTypes,
      'isWeatherEnabled': alarmRecord.isWeatherEnabled,
      'weatherConditionType': alarmRecord.weatherConditionType,
      'activityConditionType': alarmRecord.activityConditionType,
      'activityInterval': alarmRecord.activityInterval,
      'minutesSinceMidnight': alarmRecord.minutesSinceMidnight,
      'isLocationEnabled': alarmRecord.isLocationEnabled,
      'locationConditionType': alarmRecord.locationConditionType,
      'location': alarmRecord.location,
      'isSharedAlarmEnabled': alarmRecord.isSharedAlarmEnabled,
      'isMathsEnabled': alarmRecord.isMathsEnabled,
      'mathsDifficulty': alarmRecord.mathsDifficulty,
      'numMathsQuestions': alarmRecord.numMathsQuestions,
      'isQrEnabled': alarmRecord.isQrEnabled,
      'qrValue': alarmRecord.qrValue,
      'isShakeEnabled': alarmRecord.isShakeEnabled,
      'shakeTimes': alarmRecord.shakeTimes,
      'isPedometerEnabled': alarmRecord.isPedometerEnabled,
      'numberOfSteps': alarmRecord.numberOfSteps,
      'snoozeDuration': alarmRecord.snoozeDuration,
      'maxSnoozeCount': alarmRecord.maxSnoozeCount,
      'gradient': alarmRecord.gradient,
      'ringtoneName': alarmRecord.ringtoneName,
      'note': alarmRecord.note,
      'deleteAfterGoesOff': alarmRecord.deleteAfterGoesOff,
      'showMotivationalQuote': alarmRecord.showMotivationalQuote,
      'volMin': alarmRecord.volMin,
      'volMax': alarmRecord.volMax,
      'activityMonitor': alarmRecord.activityMonitor,
      'alarmDate': (alarmRecord.isSharedAlarmEnabled &&
              alarmRecord.mainAlarmDate != null)
          ? alarmRecord.mainAlarmDate!
          : alarmRecord.alarmDate,
      'profile': alarmRecord.profile,
      'isGuardian': alarmRecord.isGuardian,
      'guardianTimer': alarmRecord.guardianTimer,
      'guardian': alarmRecord.guardian,
      'isCall': alarmRecord.isCall,
      'ringOn': alarmRecord.isSharedAlarmEnabled
          ? (alarmRecord.mainRingOn ?? alarmRecord.ringOn)
          : alarmRecord.ringOn,
      'isSunriseEnabled': alarmRecord.isSunriseEnabled,
      'sunriseDuration': alarmRecord.sunriseDuration,
      'sunriseIntensity': alarmRecord.sunriseIntensity,
      'sunriseColorScheme': alarmRecord.sunriseColorScheme,
      'timezoneId': alarmRecord.timezoneId,
      'isTimezoneEnabled': alarmRecord.isTimezoneEnabled,
      'targetTimezoneOffset': alarmRecord.targetTimezoneOffset,
      'smartControlCombinationType': alarmRecord.smartControlCombinationType,
      'targetAlarmTime':
          alarmRecord.mainTargetAlarmTime ?? alarmRecord.targetAlarmTime,
      'targetAlarmDate':
          alarmRecord.mainTargetAlarmDate ?? alarmRecord.targetAlarmDate,
    };

    if (alarmRecord.isSharedAlarmEnabled) {
      alarmMap['mainAlarmTime'] = alarmRecord.mainAlarmTime;
      final baseDate = alarmRecord.mainAlarmDate ?? alarmRecord.alarmDate;
      alarmMap['mainAlarmDate'] = baseDate;
      alarmMap['mainRingOn'] = alarmRecord.mainRingOn ?? alarmRecord.ringOn;
      alarmMap['offsetDetails'] = alarmRecord.offsetDetails;
    }
    return alarmMap;
  }

  String boolListToString(List<bool> boolList) {
    // Rotate the list to start with Sunday
    var rotatedList =
        [boolList.last] + boolList.sublist(0, boolList.length - 1);
    // Convert the list of bools to a string of 1s and 0s
    return rotatedList.map((b) => b ? '1' : '0').join();
  }

  static List<bool> decodeSqlDays(String s) {
    if (s.length != 7) {
      return List<bool>.filled(7, false);
    }
    // Rotate the Sunday-first SQLite mask to start with Monday
    final rotatedString = s.substring(1) + s[0];
    return rotatedString.split('').map((c) => c == '1').toList();
  }

  List<bool> stringToBoolList(String s) {
    return decodeSqlDays(s);
  }

  static bool _asBool(dynamic value, bool fallback) {
    if (value is bool) return value;
    if (value is int) return value == 1;
    return fallback;
  }

  static int _asInt(dynamic value, int fallback) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    return fallback;
  }

  static int? _asNullableInt(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value.trim());
    return null;
  }

  static double _asDouble(dynamic value, double fallback) {
    if (value is double) return value;
    if (value is num) return value.toDouble();
    return fallback;
  }

  static String _asString(dynamic value, String fallback) {
    if (value is String) return value;
    return fallback;
  }

  static String _nonEmptyAlarmTime(dynamic value) {
    final candidate = _asString(value, '00:00').trim();
    return candidate.isEmpty ? '00:00' : candidate;
  }

  static int _safeMinutesSinceMidnight(dynamic value, String alarmTime) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    final parts = alarmTime.split(':');
    if (parts.length == 2) {
      final hour = int.tryParse(parts[0].trim());
      final minute = int.tryParse(parts[1].trim());
      if (hour != null &&
          minute != null &&
          hour >= 0 &&
          hour < 24 &&
          minute >= 0 &&
          minute < 60) {
        return hour * 60 + minute;
      }
    }
    return 0;
  }

  static List<String> _asStringList(dynamic value) {
    if (value is List) {
      return value.whereType<String>().toList();
    }
    return [];
  }

  static List<bool> _asBoolList(dynamic value) {
    if (value is List) {
      return value
          .map((item) => _asBool(item, false))
          .toList()
          .cast<bool>();
    }
    return List<bool>.filled(7, false);
  }

  static List<int> _asIntList(dynamic value) {
    if (value is List) {
      return value.map((item) => _asInt(item, 0)).toList().cast<int>();
    }
    return [];
  }

  static List<Map>? _asOffsetDetailsList(dynamic value) {
    if (value is Map) {
      final offsetDetailsMap = Map<String, dynamic>.from(value);
      return offsetDetailsMap.entries
          .where((entry) => entry.value is Map)
          .map((entry) {
        final offsetEntry = Map<String, dynamic>.from(entry.value as Map);
        offsetEntry['userId'] = entry.key;
        return offsetEntry;
      }).toList();
    }
    if (value is List) {
      return value
          .whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item))
          .toList();
    }
    return null;
  }
}
